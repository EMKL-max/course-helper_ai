import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart' hide NotificationVisibility;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:disable_battery_optimization/disable_battery_optimization.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart' show SharePlus, ShareParams;
import 'dart:async';
import 'dart:convert';
import 'dart:io' show WebSocket, File, Directory, Platform;
import 'dart:typed_data';

import '../../api/course.dart';
import '../../api/image.dart';
import '../../api/api_service.dart';
import '../../llm/llm_client.dart';
import '../../llm/llm_config.dart';
import '../../llm/slide_ocr.dart';
import '../../models/presentation.dart';
import '../../session/account.dart';
import '../../platform.dart';
import '../../push/notification.dart';
import '../../utils/logger.dart';
import '../../utils/storage.dart';
import '../../utils/time.dart';
import '../../utils/pdf_builder.dart';
import '../../utils/zip_builder.dart';
import '../llm_settings.dart';
import '../widget/image_thumbnail.dart';

part 'connect.dart';
part 'timeline.dart';
part 'ppt_view.dart';
part 'ai_assistant.dart';

class PresentationPage extends StatefulWidget {
  final String lessonId;
  final String title;

  const PresentationPage({
    super.key,
    required this.lessonId,
    required this.title,
  });

  @override
  State<PresentationPage> createState() => _PresentationPageState();
}

enum _WsConnectionState {
  connecting,
  connected,
  reconnecting,
  disconnected,
  finished,
}

class _CachedPresentation {
  final String id;
  final String title;
  final List<Map<String, dynamic>> slides;

  const _CachedPresentation({
    required this.id,
    required this.title,
    required this.slides,
  });
}

abstract class _PresentationPageStateBase extends State<PresentationPage> {
  WebSocket? _ws;
  _WsConnectionState _wsState = _WsConnectionState.connecting;
  Timer? _wsReconnectTimer;
  int _wsReconnectAttempts = 0;
  DateTime? _lastWsMessageAt;
  bool _isPageDisposing = false;
  bool _isLessonFinished = false;
  final ScrollController _scrollController = ScrollController();
  final PageController _pageController = PageController();

  int _currentSlideIndex = 0; // 当前浏览的页码
  int _currentLessonSlideIndex = 0; // 课堂播放的页码
  int _totalCount = 0;
  List<Map<String, dynamic>> _slides = [];
  String? _currentPresentationId;
  String? _currentPresentationTitle;
  String? _livePresentationId; // 老师当前正在播放的课件 ID
  final Map<String, _CachedPresentation> _presentationCache = {};
  final List<String> _presentationOrder = [];
  final Map<String, String> _presentationTitles = {};
  final List<String> _unlockedProblemIds = [];

  bool get _isViewingLivePresentation =>
      _livePresentationId == null || _currentPresentationId == _livePresentationId;

  void _registerPresentationId(String? presentationId, {String? title}) {
    if (presentationId == null || presentationId.isEmpty) return;
    if (!_presentationOrder.contains(presentationId)) {
      _presentationOrder.add(presentationId);
    }
    if (title != null && title.trim().isNotEmpty) {
      _presentationTitles[presentationId] = title.trim();
    }
  }

  void _registerPresentationsFromTimeline(List timeline) {
    // 先收集每个时间戳对应的 slide pres，再把 SHOW_PRESENTATION 的标题关联到对应课件 ID
    final Map<dynamic, String> dtToPres = {};
    String? lastPres;

    for (final event in timeline) {
      if (event is! Map) continue;
      final pres = event['pres']?.toString();
      if (pres != null && pres.isNotEmpty) {
        lastPres = pres;
        _registerPresentationId(pres);
        if (event['dt'] != null) {
          dtToPres[event['dt']] = pres;
        }
      }
    }

    String? nearestPres = lastPres;
    for (int i = 0; i < timeline.length; i++) {
      final event = timeline[i];
      if (event is! Map) continue;
      final pres = event['pres']?.toString();
      if (pres != null && pres.isNotEmpty) {
        nearestPres = pres;
      }

      final isPresentationTitle = event['type'] == 'event' &&
          (event['code'] == 'SHOW_PRESENTATION' ||
              event['code'] == 'START_PRESENTATION');
      if (!isPresentationTitle) continue;

      String? targetPres = pres;
      if ((targetPres == null || targetPres.isEmpty) && event['dt'] != null) {
        targetPres = dtToPres[event['dt']];
      }
      if (targetPres == null || targetPres.isEmpty) {
        // 向前后查找最近的 slide 事件获取 pres
        for (int offset = 1; offset <= 3; offset++) {
          if (i + offset < timeline.length && timeline[i + offset] is Map) {
            final nextPres = timeline[i + offset]['pres']?.toString();
            if (nextPres != null && nextPres.isNotEmpty) {
              targetPres = nextPres;
              break;
            }
          }
          if (i - offset >= 0 && timeline[i - offset] is Map) {
            final prevPres = timeline[i - offset]['pres']?.toString();
            if (prevPres != null && prevPres.isNotEmpty) {
              targetPres = prevPres;
              break;
            }
          }
        }
      }
      targetPres ??= nearestPres;

      String? title;
      final replace = event['replace'];
      if (replace is List && replace.isNotEmpty && replace.first != null) {
        title = replace.first.toString();
      } else {
        title = event['title']?.toString();
      }
      _registerPresentationId(targetPres, title: title);
    }
  }

  String _getPresentationDisplayTitle(String presentationId) {
    final cached = _presentationCache[presentationId];
    if (cached != null && cached.title.trim().isNotEmpty) {
      return cached.title.trim();
    }
    final known = _presentationTitles[presentationId];
    if (known != null && known.trim().isNotEmpty) {
      return known.trim();
    }
    final idx = _presentationOrder.indexOf(presentationId);
    return idx >= 0 ? '课件 ${idx + 1}' : '课件';
  }

  bool _isLoading = false;
  bool _isInitialized = false;
  final List<TimelineEvent> _timeline = [];

  Problem? _currentProblem;
  String? _timelineProblemId; // 从timeline点击的题目
  final Map<String, String> _textAnswersByProblem = {};
  final Map<String, TextEditingController> _shortAnswerControllers = {};
  final Map<String, List<TextEditingController>> _blankControllers = {};
  final Map<String, ProblemAnalysisResult> _problemAnalysisCache = {};
  final Map<String, String> _problemAnalysisErrors = {};
  final Map<String, String> _problemOcrTextCache = {};
  final Map<String, String> _problemSupplementText = {};
  String? _analyzingProblemId;
  String? _analyzingStatusText;
  CancelToken? _problemAnalysisCancelToken;
  bool _isProblemExpanded = true;
  bool _isProblemDialogOpen = false;
  int _problemDialogToken = 0;

  TextEditingController _getShortAnswerController(String problemId) {
    return _shortAnswerControllers.putIfAbsent(
      problemId,
      () => TextEditingController(text: _textAnswersByProblem[problemId] ?? ''),
    );
  }

  List<TextEditingController> _getBlankControllers(String problemId, int count) {
    final existing = _blankControllers[problemId];
    if (existing != null && existing.length == count) {
      return existing;
    }
    if (existing != null) {
      for (final controller in existing) {
        controller.dispose();
      }
    }
    final initialAnswers = _currentProblem?.problemId == problemId
        ? (_answer ?? const <String>[])
        : const <String>[];
    final controllers = List<TextEditingController>.generate(
      count,
      (i) => TextEditingController(
        text: i < initialAnswers.length ? initialAnswers[i] : '',
      ),
    );
    _blankControllers[problemId] = controllers;
    return controllers;
  }

  void _disposeAnswerControllers() {
    for (final controller in _shortAnswerControllers.values) {
      controller.dispose();
    }
    _shortAnswerControllers.clear();
    for (final list in _blankControllers.values) {
      for (final controller in list) {
        controller.dispose();
      }
    }
    _blankControllers.clear();
  }

  String? get _currentProblemId => _currentProblem?.problemId;

  List<String>? get _answer {
    final answers = _currentProblem?.answers;
    if (answers == null || answers.isEmpty) return null;
    return List<String>.from(answers);
  }

  set _answer(List<String>? value) {
    final problem = _currentProblem;
    if (problem == null) return;
    problem.answers
      ..clear()
      ..addAll(value ?? <String>[]);
  }

  String? get _textAnswer =>
      _currentProblemId == null ? null : _textAnswersByProblem[_currentProblemId];
  set _textAnswer(String? value) {
    final id = _currentProblemId;
    if (id == null) return;
    value == null ? _textAnswersByProblem.remove(id) : _textAnswersByProblem[id] = value;
  }

  // 图片选择相关
  final List<XFile> _selectedImages = [];
  static const int _maxImageCount = 9;
  final List<String> _uploadedImageUrls = []; // 已上传的图片 URL

  // 倒计时相关
  int? _countdownSeconds;
  Timer? _countdownTimer;

  // 全屏状态
  bool _isFullScreen = false;

  // 控件可见性
  bool _isControlsVisible = true;

  // 下载进度
  bool _isDownloading = false;
  int _downloadedCount = 0;
  int _downloadTotal = 0;

  void _jumpToSlideIndex(int targetIndex, {bool animate = true}) {
    if (targetIndex < 0 || targetIndex >= _slides.length) return;

    setState(() {
      _currentSlideIndex = targetIndex;
      _currentProblem = _slides[targetIndex]['problem'];
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageController.hasClients) return;

      if (animate) {
        _pageController.animateToPage(
          targetIndex,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeInOut,
        );
      } else {
        _pageController.jumpToPage(targetIndex);
      }
    });
  }

  Future<void> _returnToLiveSlide() async {
    if (_livePresentationId != null &&
        _livePresentationId != _currentPresentationId) {
      await _loadPresentation(
        _livePresentationId!,
        initialSlideIndex: _currentLessonSlideIndex,
      );
      return;
    }
    _jumpToSlideIndex(_currentLessonSlideIndex);
  }

  void _toSlide(int slideIndex, {bool animate = true}) {
    final targetIndex = slideIndex - 1;
    if (targetIndex < 0) return;

    // 如果当前正在回看旧课件，只更新老师最新页码，不强行打断回看
    if (!_isViewingLivePresentation) {
      setState(() {
        _currentLessonSlideIndex = targetIndex;
      });
      return;
    }

    setState(() {
      _currentLessonSlideIndex = targetIndex;
      _currentSlideIndex = targetIndex;
      if (targetIndex < _slides.length) {
        _currentProblem = _slides[targetIndex]['problem'];
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageController.hasClients) return;

      if (animate) {
        _pageController.animateToPage(
          targetIndex,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut
        );
      } else {
        _pageController.jumpToPage(targetIndex);
      }
    });
  }

  Future<void> _loadPresentation(
    String presentationId, {
    bool isLive = false,
    int? initialSlideIndex,
  }) async {
    _registerPresentationId(presentationId);
    if (isLive) {
      _livePresentationId = presentationId;
    }

    if (presentationId == _currentPresentationId) {
      if (initialSlideIndex != null &&
          initialSlideIndex >= 0 &&
          initialSlideIndex < _slides.length) {
        _jumpToSlideIndex(initialSlideIndex, animate: false);
      }
      return;
    }

    // 优先命中本地缓存，秒切历史课件
    final cached = _presentationCache[presentationId];
    if (cached != null) {
      final targetIndex = (initialSlideIndex ?? 0)
          .clamp(0, cached.slides.isEmpty ? 0 : cached.slides.length - 1)
          .toInt();
      setState(() {
        _slides = cached.slides;
        _totalCount = cached.slides.length;
        _currentPresentationId = cached.id;
        _currentPresentationTitle = cached.title;
        _currentSlideIndex = targetIndex;
        _currentProblem = cached.slides.isNotEmpty
            ? cached.slides[targetIndex]['problem'] as Problem?
            : null;
        _isLoading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pageController.hasClients) return;
        _pageController.jumpToPage(targetIndex);
      });
      return;
    }

    if (_isLoading) return;

    setState(() {
      _isLoading = true;
    });

    try {
      var pptData = await RCCourseApi().getPresentation(presentationId);
      if (pptData == null && !_isPageDisposing) {
        await Future.delayed(const Duration(seconds: 1));
        pptData = await RCCourseApi().getPresentation(presentationId);
      }
      if (pptData != null) {
        final presentation = Presentation.fromJson(pptData);
        final List<Map<String, dynamic>> slides = presentation.slides
            .map<Map<String, dynamic>>(
              (slide) => {
                'index': slide.index,
                'cover': slide.cover,
                'coverAlt': slide.coverAlt,
                'thumbnail': slide.thumbnail,
                'shapes': slide.shapes,
                'note': slide.note,
                'problem': slide.problem,
              },
            )
            .toList();

        final cachedItem = _CachedPresentation(
          id: presentationId,
          title: presentation.title,
          slides: slides,
        );
        _presentationCache[presentationId] = cachedItem;
        if (presentation.title.trim().isNotEmpty) {
          _presentationTitles[presentationId] = presentation.title.trim();
        }

        final targetIndex = (initialSlideIndex ?? 0)
            .clamp(0, slides.isEmpty ? 0 : slides.length - 1)
            .toInt();

        setState(() {
          _slides = slides;
          _totalCount = slides.length;
          _currentPresentationId = presentationId;
          _currentPresentationTitle = presentation.title;
          _currentSlideIndex = targetIndex;
          _currentProblem = slides.isNotEmpty
              ? slides[targetIndex]['problem'] as Problem?
              : null;
          _isLoading = false;
        });

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_pageController.hasClients) return;
          _pageController.jumpToPage(targetIndex);
        });
      } else if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    } catch (e) {
      logger.e('加载 PPT 失败：$e');
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _startCountdown(int seconds) {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }

      setState(() {
        if (_countdownSeconds != null && _countdownSeconds! > 0) {
          _countdownSeconds = _countdownSeconds! - 1;
        } else {
          timer.cancel();
        }
      });
    });
  }

  void _addTimelineEvents(List timeline) {
    // 预建 dt -> pres 映射，便于为 SHOW_PRESENTATION 事件补齐课件 ID
    final Map<dynamic, String> dtToPres = {};
    for (final item in timeline) {
      if (item is Map && item['pres'] != null && item['dt'] != null) {
        final p = item['pres'].toString();
        if (p.isNotEmpty) dtToPres[item['dt']] = p;
      }
    }

    for (int i = 0; i < timeline.length; i++) {
      final event = timeline[i];
      final type = event['type'];
      final code = event['code'];
      final title = event['title'];
      final dt = event['dt'];
      final si = event['si'];
      final total = event['total'];
      final limit = event['limit'];
      final prob = event['prob'];
      String? pres = event['pres']?.toString();

      if ((pres == null || pres.isEmpty) &&
          type == 'event' &&
          (code == 'SHOW_PRESENTATION' || code == 'START_PRESENTATION')) {
        pres = dtToPres[dt];
        if (pres == null || pres.isEmpty) {
          for (int offset = 1; offset <= 3; offset++) {
            if (i + offset < timeline.length && timeline[i + offset]['pres'] != null) {
              pres = timeline[i + offset]['pres'].toString();
              break;
            }
            if (i - offset >= 0 && timeline[i - offset]['pres'] != null) {
              pres = timeline[i - offset]['pres'].toString();
              break;
            }
          }
        }
      }

      if (type != null) {
        String eventType = type;
        String eventTitle = title ?? '';

        if (type == 'event' && code != null) {
          if (code == 'RANDOM_PICK') {
            eventType = 'randompick';
            eventTitle = title ?? '随机点名';
          }
        }

        if (eventType == 'slide') {
          continue;
        }

        final isDuplicate = _timeline.any(
          (e) =>
              e.type == eventType &&
              e.code == code &&
              e.problemId == prob &&
              e.timestamp.millisecondsSinceEpoch == dt,
        );
        if (isDuplicate) {
          continue;
        }

        setState(() {
          _timeline.add(TimelineEvent(
            type: eventType,
            code: code,
            title: eventTitle,
            slideIndex: si,
            total: total,
            limit: limit,
            timestamp: DateTime.fromMillisecondsSinceEpoch(dt),
            problemId: prob,
            presentationId: pres,
            problemDt: dt
          ));

          if (eventType == 'problem' && prob != null && !_unlockedProblemIds.contains(prob)) {
            _unlockedProblemIds.add(prob);
          }
        });
      }
    }

    _scrollTimelineToBottom();
  }

  /// 时间线滚动到底部
  void _scrollTimelineToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String _getProblemTypeLabel(int type) {
    return ProblemType.fromId(type).label;
  }

  String get _pptTitle =>
      _currentPresentationTitle?.isNotEmpty == true
          ? _currentPresentationTitle!
          : widget.title;

  Future<void> _analyzeCurrentProblem();

  Widget _buildProblemAiSection();

  Future<void> _toggleFullScreen();
}

class _PresentationPageState extends _PresentationPageStateBase
    with WidgetsBindingObserver, _ConnectMixin, _TimelineMixin, _PptViewMixin, _AiAssistantMixin {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialize();
    _startForegroundService();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncOnResume();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _isPageDisposing = true;
    _wsReconnectTimer?.cancel();
    // 发送离开课堂消息
    if (_ws != null) {
      final leaveData = {
        "op": "leavelesson",
        "lessonid": widget.lessonId
      };
      try {
        _ws?.add(jsonEncode(leaveData));
      } catch (_) {}
    }

    _countdownTimer?.cancel();
    _problemAnalysisCancelToken?.cancel('page_disposed');
    _disposeAnswerControllers();
    _ws?.close();
    _pageController.dispose();
    _scrollController.dispose();
    _stopForegroundService();

    // 恢复方向与系统栏
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    super.dispose();
  }

  Future<void> _initialize() async {
    await _checkToken();
    _connectWebSocket();
  }

  Future<void> _checkToken() async {
    final lessonToken = RCCourseApi().lessonToken;
    if (lessonToken == null) {
      final allAccounts = AccountManager.allAccounts;

      final results = await ApiService.sendForEachUser(
        allAccounts,
        (user) async {
          final api = RCCourseApi(user);
          return await api.checkIn(widget.lessonId);
        },
      );

      for (int i = 0; i < results.length; i++) {
        final result = results[i];
        final user = allAccounts[i];

        if (result != 0) {
          if (result == 50070){
            // 该课堂已开启动态二维码签到，请扫码签到进班
            if (mounted) {
              showDialog(
                context: context,
                builder: (BuildContext context) {
                  return AlertDialog(
                    content: const Text('请先扫描动态二维码'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('确定')
                      ),
                    ]
                  );
                },
              );
            }
            return;
          } else {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Uid${user.uid}签到错误：$result'))
              );
            }
          }
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isFullScreen,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _isFullScreen) {
          _toggleFullScreen();
        }
      },
      child: Scaffold(
        appBar: _isFullScreen ? null : AppBar(
        title: Text(widget.title),
        actions: [
          _buildWsStatusAction(),
          IconButton(
            icon: const Icon(Icons.auto_awesome),
            tooltip: 'AI 讲解当前页 PPT',
            onPressed: _slides.isEmpty ? null : _showSlideAiAssistant,
          ),
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: '大模型设置',
            onPressed: _openLlmSettings,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text(
                    '加载 PPT 中...',
                    style: TextStyle(color: Colors.grey),
                  ),
                ],
              ),
            )
          : !_isInitialized
              ? const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 16),
                      Text(
                        '等待课堂数据...',
                        style: TextStyle(color: Colors.grey),
                      ),
                    ],
                  ),
                )
              : _isFullScreen
                  ? ColoredBox(
                      color: Colors.black,
                      child: _buildFullScreenPPT(),
                    )
                  : Column(
                  children: [
                    _buildSlideViewer(),
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          children: [
                            if (_currentProblem != null)
                              _buildProblemPanel(),
                            _buildTimelineList(),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
      ),
    );
  }
}
