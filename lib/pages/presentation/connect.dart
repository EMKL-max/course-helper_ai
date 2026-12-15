part of 'presentation.dart';

@pragma('vm:entry-point')
void _startForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(_WebSocketKeepAliveHandler());
}

class _WebSocketKeepAliveHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

mixin _ConnectMixin on _PresentationPageStateBase {
  Future<void> _startForegroundService() async {
    // 请求忽略电池优化
    final pref = StorageManager.prefs;
    // 对于各个厂商的定制系统 无法获取到电池优化的状态
    final bool isBatteryOptimizationDisabled = pref.getBool('isBatteryOptimizationDisabled') ?? false;

    if (!isBatteryOptimizationDisabled) {
      bool? isAllDisabled = await DisableBatteryOptimization.isAllBatteryOptimizationDisabled;

      if (isAllDisabled != null && !isAllDisabled) {
        // 引导用户完成手机厂商的设置（自启动和电池优化）
        await DisableBatteryOptimization.showDisableAllOptimizationsSettings(
            "开启自启动",
            "请按步骤开启自启动，否则课程在后台会断开连接",
            "检测到系统有额外的电池优化",
            "请按步骤关闭额外的电池优化，以保证连接稳定"
        );
      } else {
        if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
          await FlutterForegroundTask.requestIgnoreBatteryOptimization();
        }
      }
      pref.setBool('isBatteryOptimizationDisabled', true);
    }

    // 初始化前台服务
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'websocket_service',
          channelName: 'WebSocket Background Service',
          channelDescription: 'Keep WebSocket connection alive'
      ),
      iosNotificationOptions: const IOSNotificationOptions(
          showNotification: false
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.repeat(5000),
          allowWifiLock: true
      ),
    );

    // 启动前台服务
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.restartService();
    } else {
      await FlutterForegroundTask.startService(
        notificationTitle: '课堂助手',
        notificationText: '正在保持 WebSocket 连接...',
        callback: _startForegroundCallback,
      );
    }
  }

  Future<void> _stopForegroundService() async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }

  Future<void> _connectWebSocket({bool isReconnect = false}) async {
    if (_isPageDisposing || _isLessonFinished) return;

    _wsReconnectTimer?.cancel();
    final previousWs = _ws;
    _ws = null;
    try {
      await previousWs?.close();
    } catch (_) {}

    if (mounted) {
      setState(() {
        _wsState = isReconnect
            ? _WsConnectionState.reconnecting
            : _WsConnectionState.connecting;
      });
    }

    try {
      final currentServerName = PlatformManager().currentServer.name;
      final lessonUrl = currentServerName == 'yuketang'
          ? 'wss://www.yuketang.cn/wsapp/'
          : 'wss://$currentServerName.yuketang.cn/wsapp/';

      final ws = await WebSocket.connect(lessonUrl).timeout(
        const Duration(seconds: 15),
      );
      if (_isPageDisposing || _isLessonFinished) {
        await ws.close();
        return;
      }

      // 注意：雨课堂 wsapp 服务端不兼容标准 RFC6455 Ping 帧（会返回 code=1002 断开），禁止设置 pingInterval
      _ws = ws;
      _wsReconnectAttempts = 0;

      if (mounted) {
        setState(() {
          _wsState = _WsConnectionState.connected;
        });
      }

      final helloData = {
        "op": "hello",
        "userid": AccountManager.currentSessionId,
        "role": "student",
        "auth": RCCourseApi().lessonToken,
        "lessonid": widget.lessonId
      };

      ws.add(jsonEncode(helloData));

      ws.listen(
        (message) {
          _handleMessage(message);
        },
        onError: (Object error) {
          logger.w('WebSocket 连接异常：$error');
          if (_ws == ws) {
            _ws = null;
            _scheduleReconnect();
          }
        },
        onDone: () {
          logger.i('WebSocket 连接已关闭（code=${ws.closeCode}）');
          if (_ws == ws) {
            _ws = null;
            _scheduleReconnect();
          }
        },
        cancelOnError: true,
      );
    } catch (e) {
      logger.e('WebSocket 连接失败：$e');
      _scheduleReconnect();
    }
  }

  Future<void> _syncOnResume() async {
    if (_isPageDisposing || _isLessonFinished) return;
    // 从后台/锁屏切回前台时，若连接已断开或超过 60 秒未收到消息，主动重连拉取最新课件状态
    final now = DateTime.now();
    final stale = _lastWsMessageAt != null &&
        now.difference(_lastWsMessageAt!).inSeconds >= 60;
    if (_ws == null || stale) {
      await _manualReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_isPageDisposing || _isLessonFinished || !mounted) return;

    _wsReconnectTimer?.cancel();
    _wsReconnectAttempts++;

    const delays = [2, 4, 8, 15, 30];
    final delaySec = delays[(_wsReconnectAttempts - 1).clamp(0, delays.length - 1).toInt()];

    setState(() {
      _wsState = _WsConnectionState.reconnecting;
    });

    _wsReconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (_isPageDisposing || _isLessonFinished || !mounted) return;
      _connectWebSocket(isReconnect: true);
    });
  }

  Future<void> _manualReconnect() async {
    if (_isLessonFinished) return;
    _wsReconnectAttempts = 0;
    await _connectWebSocket(isReconnect: true);
  }

  Widget _buildWsStatusAction() {
    Color dotColor;
    String label;
    String tooltip;

    switch (_wsState) {
      case _WsConnectionState.connected:
        dotColor = Colors.green;
        label = '已连接';
        tooltip = '课堂连接正常，点击可手动重连';
        break;
      case _WsConnectionState.connecting:
        dotColor = Colors.amber;
        label = '连接中';
        tooltip = '正在连接课堂';
        break;
      case _WsConnectionState.reconnecting:
        dotColor = Colors.orange;
        label = '重连中';
        tooltip = '连接断开，正在自动重连，点击立即重试';
        break;
      case _WsConnectionState.disconnected:
        dotColor = Colors.red;
        label = '已断开';
        tooltip = '连接已断开，点击重连';
        break;
      case _WsConnectionState.finished:
        dotColor = Colors.grey;
        label = '已下课';
        tooltip = '课堂已结束';
        break;
    }

    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: _isLessonFinished ? null : _manualReconnect,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _handleMessage(dynamic message) async {
    try {
      _lastWsMessageAt = DateTime.now();
      final data = jsonDecode(message);
      final op = data['op'];

      logger.d('WebSocket S2C：$message');

      final messageText = data['message'];

      switch (op) {
        case 'hello':
          if (messageText == 'lesson finished') {
            _isLessonFinished = true;
            _wsReconnectTimer?.cancel();
            if (mounted) {
              setState(() {
                _wsState = _WsConnectionState.finished;
              });
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('课堂已结束')),
                );
              }
            });
            return;
          }

          final presentationId = data['presentation'];
          final slideIndex = data['slideindex'];
          final timeline = data['timeline'] as List?;

          String? latestPresId;
          int? latestSlideIndex;
          if (timeline != null) {
            for (var event in timeline.reversed) {
              if (event['type'] == 'slide' && event['pres'] != null) {
                latestPresId = event['pres'];
                latestSlideIndex = event['si'];
                break;
              }
            }
          }

          if (timeline != null) {
            _registerPresentationsFromTimeline(timeline);
          }

          final targetPresId = latestPresId ?? presentationId;
          final targetSlideIndex = latestSlideIndex ?? slideIndex;

          if (targetPresId != null) {
            await _loadPresentation(
              targetPresId.toString(),
              isLive: true,
              initialSlideIndex:
                  targetSlideIndex is int && targetSlideIndex > 0
                      ? targetSlideIndex - 1
                      : 0,
            );
            if (targetSlideIndex != null && targetSlideIndex > 0) {
              _toSlide(targetSlideIndex, animate: false);
            }
          }

          if (timeline != null) {
            _addTimelineEvents(timeline);
          }

          setState(() {
            _isInitialized = true;
          });
          break;

        case 'unlockproblem':
          final problemData = data['problem'];
          if (problemData != null) {
            // WebSocket 消息中使用 'prob' 或 'sid' 作为题目ID
            final problemId = problemData['prob']?.toString();
            final limit = problemData['limit'];
            final dt = problemData['dt'];
            final int? limitSeconds = limit is num ? limit.toInt() : null;
            final int? problemDt = dt is num ? dt.toInt() : null;

            setState(() {
              if (problemId != null && !_unlockedProblemIds.contains(problemId)) {
                _unlockedProblemIds.add(problemId);
              }
              if (limitSeconds != null && limitSeconds > 0) {
                _countdownSeconds = limitSeconds;
              }
              if (_currentProblem != null && problemDt != null) {
                _currentProblem = _currentProblem!.copyWith(dt: problemDt);
              }
            });
            if (limitSeconds != null && limitSeconds > 0) {
              _startCountdown(limitSeconds);
            }
            _notifyProblemUnlocked(
              problemId: problemId,
              limitSeconds: limitSeconds,
              problemDt: problemDt,
            );
          }
          break;

        case 'showpresentation':
          final presentationId = data['presentation']?.toString();
          final slideIndex = data['slideindex'];
          final timeline = data['timeline'] as List?;
          // final shownow = data['shownow'] ?? false;

          if (timeline != null) {
            _registerPresentationsFromTimeline(timeline);
          }

          final switchedDeck = presentationId != null &&
              presentationId != _currentPresentationId &&
              _currentPresentationId != null;

          if (presentationId != null) {
            await _loadPresentation(
              presentationId,
              isLive: true,
              initialSlideIndex:
                  slideIndex is int && slideIndex > 0 ? slideIndex - 1 : 0,
            );
          }

          if (slideIndex != null) {
            _toSlide(slideIndex);
          }

          if (timeline != null) {
            _addTimelineEvents(timeline);
          }

          if (switchedDeck && _presentationOrder.length > 1 && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('老师已切换新课件，点击左上角页码可随时回看之前 PPT'),
              ),
            );
          }
          break;

        case 'slide':
        case 'slidenav':
          final slideIndex = op == 'slide' ?
          data['slideindex'] : data['slide']?['si'];
          if (slideIndex != null) {
            _toSlide(slideIndex);
          }
          break;

        case 'extendtime':
          // 延时
          final problemData = data['problem'];
          if (problemData != null) {
            final extend = problemData['extend'];
            if (extend != null && extend > 0) {
              setState(() {
                if (_countdownSeconds != null) {
                  _countdownSeconds = (_countdownSeconds! + extend).toInt();
                }
              });
            }
          }
          break;

        case 'callpaused':
          // 随机点名
          final eventData = data['event'];
          if (eventData != null) {
            final code = eventData['code'];
            final dt = eventData['dt'];
            if (code == 'RANDOM_PICK') {
              setState(() {
                _timeline.add(TimelineEvent(
                  type: 'randompick',
                  code: 'RANDOM_PICK',
                  title: eventData['title'],
                  timestamp: DateTime.fromMillisecondsSinceEpoch(dt)
                ));
              });
              _notifyRandomPick(data);
            }
          }
          break;

        case 'showfinished':
          // 幻灯片结束放映
          final eventData = data['event'];
          if (eventData != null) {
            final code = eventData['code'];
            final title = eventData['title'];
            final dt = eventData['dt'];

            if (code == 'SHOW_FINISH') {
              setState(() {
                _timeline.add(TimelineEvent(
                  type: 'event',
                  code: code,
                  title: title,
                  timestamp: DateTime.fromMillisecondsSinceEpoch(dt),
                ));
              });
            }
          }
          break;

        case 'lessonfinished':
          // 下课
          final eventData = data['event'];
          if (eventData != null) {
            final code = eventData['code'];
            final title = eventData['title'];
            final dt = eventData['dt'];

            if (code == 'LESSON_FINISH') {
              _isLessonFinished = true;
              _wsReconnectTimer?.cancel();
              setState(() {
                _wsState = _WsConnectionState.finished;
                _timeline.add(TimelineEvent(
                  type: 'event',
                  code: code,
                  title: title,
                  timestamp: DateTime.fromMillisecondsSinceEpoch(dt)
                ));
              });
            }
          }
          break;
        case 'notification':
          for (final notification in data['notifications']) {
            _handleNotification(notification['content'], notification['code']);
          }
      }
    } catch (e) {
      logger.e('解析消息失败：$e');
    }
  }

  void _notifyProblemUnlocked({
    String? problemId,
    int? limitSeconds,
    int? problemDt,
  }) {
    int? matchedSlideIndex;
    Problem? matchedProblem;
    String? matchedPresId = _currentPresentationId;

    if (problemId != null) {
      // 先查当前展示的课件，再查老师正在讲的课件缓存
      for (int i = 0; i < _slides.length; i++) {
        final p = _slides[i]['problem'] as Problem?;
        if (p != null && p.problemId == problemId) {
          matchedSlideIndex = i;
          matchedProblem = problemDt != null ? p.copyWith(dt: problemDt) : p;
          _slides[i]['problem'] = matchedProblem;
          matchedPresId = _currentPresentationId;
          break;
        }
      }
      if (matchedProblem == null && _livePresentationId != null) {
        final liveCache = _presentationCache[_livePresentationId!];
        if (liveCache != null) {
          for (int i = 0; i < liveCache.slides.length; i++) {
            final p = liveCache.slides[i]['problem'] as Problem?;
            if (p != null && p.problemId == problemId) {
              matchedSlideIndex = i;
              matchedProblem = problemDt != null ? p.copyWith(dt: problemDt) : p;
              liveCache.slides[i]['problem'] = matchedProblem;
              matchedPresId = liveCache.id;
              break;
            }
          }
        }
      }
    }
    matchedProblem ??= _currentProblem;

    String typeLabel = '课堂题目';
    if (matchedProblem != null) {
      try {
        typeLabel = _getProblemTypeLabel(matchedProblem.problemType);
      } catch (_) {}
    }

    final limitText = (limitSeconds != null && limitSeconds > 0)
        ? '限时 $limitSeconds 秒'
        : '不限时';
    final slideText = matchedSlideIndex != null ? '第 ${matchedSlideIndex + 1} 页' : null;
    final bodyPreview = matchedProblem?.body.trim() ?? '';
    final shortPreview = bodyPreview.length > 80
        ? '${bodyPreview.substring(0, 80)}...'
        : bodyPreview;

    // 1. 后台高优先级系统通知（切到后台或锁屏时也能及时提醒）
    final notifyParts = <String>[
      typeLabel,
      if (slideText != null) slideText,
      limitText,
    ];
    final notifyBody = shortPreview.isNotEmpty
        ? '${notifyParts.join(' · ')}\n$shortPreview'
        : notifyParts.join(' · ');

    NotificationService().show(
      title: '老师发布了新题目',
      body: notifyBody,
      androidDetails: const AndroidNotificationDetails(
        'problem_unlock_channel',
        '课堂题目提醒',
        channelDescription: '雨课堂老师发布新题目时的弹窗提醒',
        importance: Importance.max,
        priority: Priority.high,
      ),
    );

    // 2. 前台震动 + 弹窗提醒
    HapticFeedback.heavyImpact();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_isProblemDialogOpen) {
        Navigator.of(context, rootNavigator: false).maybePop();
      }
      final int currentToken = ++_problemDialogToken;
      _isProblemDialogOpen = true;

      final canUseAi = LlmConfigStorage.load().isConfigured;

      Future<void> goToProblem({bool triggerAi = false}) async {
        if (_isFullScreen) {
          await _toggleFullScreen();
        }
        if (!mounted) return;

        if (matchedPresId != null && matchedPresId != _currentPresentationId) {
          await _loadPresentation(
            matchedPresId,
            initialSlideIndex: matchedSlideIndex,
          );
        }
        if (!mounted) return;

        if (matchedSlideIndex != null) {
          _jumpToSlideIndex(matchedSlideIndex);
          setState(() {
            if (matchedProblem != null) {
              _currentProblem = matchedProblem;
            }
            _isProblemExpanded = true;
          });
        } else {
          setState(() {
            _isProblemExpanded = true;
          });
        }

        if (triggerAi && _currentProblem != null) {
          _analyzeCurrentProblem();
        }
      }

      showDialog<void>(
        context: context,
        builder: (dialogContext) {
          final colorScheme = Theme.of(dialogContext).colorScheme;
          return AlertDialog(
            icon: Icon(
              Icons.notifications_active,
              color: colorScheme.primary,
              size: 32,
            ),
            title: const Text('老师发布了新题目'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Chip(
                      label: Text(typeLabel),
                      visualDensity: VisualDensity.compact,
                    ),
                    Chip(
                      avatar: const Icon(Icons.timer_outlined, size: 16),
                      label: Text(limitText),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (slideText != null)
                      Chip(
                        label: Text(slideText),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                if (shortPreview.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    shortPreview,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, height: 1.45),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('稍后'),
              ),
              if (canUseAi)
                FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    goToProblem(triggerAi: true);
                  },
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  label: const Text('去作答并 AI 解析'),
                ),
              FilledButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  goToProblem();
                },
                child: const Text('立即作答'),
              ),
            ],
          );
        },
      ).whenComplete(() {
        if (_problemDialogToken == currentToken) {
          _isProblemDialogOpen = false;
        }
      });
    });
  }

  void _notifyRandomPick(dynamic data) {
    final uid = data['uid'].toString();
    if (!AccountManager.allAccounts.any((u) => u.uid == uid)) {
      return;
    }

    NotificationService().show(
      title: '随机点名',
      body: '你被选中了：${data['name']}',
      androidDetails: const AndroidNotificationDetails(
        'random_pick_channel',
        '随机点名',
        channelDescription: '雨课堂随机点名通知'
      )
    );
  }

  Future<void> _handleNotification(String content, String code) async {
    final event = TimelineEvent(
        type: 'notification',
        code: code,
        title: content,
        timestamp: DateTime.now()
    );
    setState(() {
      _timeline.add(event);
    });
    _scrollTimelineToBottom();

    if (code != 'location_checkin_need_sign') return;

    // 查询所有账号签到状态
    final allAccounts = AccountManager.allAccounts;
    final getResults = await ApiService.sendForEachUser(
      allAccounts,
          (user) async {
        final api = RCCourseApi(user);
        return await api.getCheckIn();
      },
    );

    int signedCount = 0;

    for (int i = 0; i < getResults.length; i++) {
      final result = getResults[i];
      final user = allAccounts[i];

      if (result == null) continue;
      if (!result['needLocationSignIn']) {
        signedCount++;
        continue;
      }

      // 使用返回的位置信息自动签到
      final Map<String, dynamic> session = result['session'];

      final api = RCCourseApi(user);
      final submitResult = await api.submitLocationCheckIn(
          widget.lessonId, session['centerLat'], session['centerLng'], session['locationName']
      );

      if (submitResult != null && submitResult['code'] == 0) {
        signedCount++;
      }
    }

    // 更新时间线签到状态
    final total = allAccounts.length;
    String subtitle;
    if (total == 0) {
      subtitle = '无账号';
    } else if (signedCount >= total) {
      subtitle = '已签到 ($signedCount/$total)';
    } else if (signedCount > 0) {
      subtitle = '部分已签到 $signedCount/$total';
    } else {
      subtitle = '未签到';
    }
    if (mounted) {
      setState(() {
        event.subtitle = subtitle;
      });
    }
  }
}
