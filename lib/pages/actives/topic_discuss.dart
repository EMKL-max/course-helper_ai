import 'package:flutter/material.dart';
import 'dart:async';
import 'package:dio/dio.dart';

import '../../../api/topic_discuss.dart';
import '../../../api/api_service.dart';
import '../../llm/llm_client.dart';
import '../../llm/llm_config.dart';
import '../../../models/user.dart';
import '../../../models/active.dart';
import '../../../session/account.dart';
import '../../../utils/logger.dart';
import '../llm_settings.dart';
import '../widget/accounts_selector.dart';
import '../widget/avatar.dart';

class TopicDiscussPage extends StatefulWidget {
  final Active active;
  
  const TopicDiscussPage({super.key, required this.active});

  @override
  State<TopicDiscussPage> createState() => _TopicDiscussPageState();
}

class _TopicDiscussPageState extends State<TopicDiscussPage> {
  // 页面状态
  bool _isLoading = true;
  bool _isPosting = false;
  String? _errorMessage;
  
  // 批量评论状态
  int _totalCount = 0;
  final List<String> _failedAccounts = [];
  
  // 主题数据
  late final String _topicId = widget.active.extras!['topicId'] ?? '';
  Map<String, dynamic>? _topicData;
  late String _topicUuid;
  bool _canAnonymous = false;
  // List<Map<String, dynamic>> _replies = [];
  List<dynamic> _replies = [];

  // 账号选择
  List<User> _selectedAccounts = [];
  
  // 评论输入
  bool _isAnonymous = false;
  final TextEditingController _commentController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initialize();
  }
  
  Future<void> _initialize() async {
    await _loadTopicData();
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _loadTopicData() async {
    try {
      final currentUid = AccountManager.currentSessionId;
      if (currentUid == null) {
        setState(() {
          _errorMessage = '未登录';
          _isLoading = false;
        });
        return;
      }
      
      final api = TopicDiscussApi();
      final topicData = await api.getTopic(_topicId);
      if (topicData != null && topicData['result'] == 1) {
        _topicData = topicData['data'];
        _topicUuid = _topicData!['uuid'] ?? '';
        _canAnonymous = _topicData!['userAuth']['operationAuth']['canAnonymousAddReply'] == 1;
        final repliesData = await api.getReplies(_topicUuid);
        if (repliesData != null && repliesData['result'] == 1) {
          setState(() {
            _replies = repliesData['data']['list'];
            _isLoading = false;
          });
        } else {
          setState(() {
            _replies = [];
            _isLoading = false;
          });
        }
      } else {
        setState(() {
          _errorMessage = '获取主题数据失败';
          _isLoading = false;
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = '加载数据出错: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _postCommentForAllAccounts() async {
    if (_commentController.text.trim().isEmpty) {
      return;
    }
    if (_selectedAccounts.isEmpty) {
      // 显示提示
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请选择至少一个账号')),
        );
      }
      return;
    }
    setState(() {
      _isPosting = true;
      _totalCount = _selectedAccounts.length;
      _failedAccounts.clear();
    });

    try {
      final results = await ApiService.sendForEachUser<Map<String, dynamic>>(
        _selectedAccounts,
        (user) async {
          final api = TopicDiscussApi(user);
          return await api.addReply(
            _commentController.text.trim(),
            _isAnonymous,
            _topicUuid,
          );
        },
      );

      // 处理结果
      for (int i = 0; i < _selectedAccounts.length; i++) {
        final account = _selectedAccounts[i];
        final result = results[i];
        
        if (result == null || result['result'] != 1) {
          _failedAccounts.add('${account.name}: ${result?['errorMsg'] ?? '发布失败'}');
        }
      }
      
      // 重新加载评论
      await _reloadComments();
      
      _showMultiPostResult();
    } finally {
      // 确保状态总是能被重置
      if (mounted) {
        setState(() {
          _isPosting = false;
        });
      }
    }
  }

  Future<void> _reloadComments() async {
    try {
      final api = TopicDiscussApi();
      final repliesData = await api.getReplies(_topicUuid);
      if (repliesData != null && repliesData['result'] == 1) {
        setState(() {
          _replies = repliesData['data']['list'];
        });
      }
    } catch (e) {
      logger.e('重新加载评论失败: $e');
    }
  }

  void _showMultiPostResult() {
    if (!mounted) return;

    final successCount = _totalCount - _failedAccounts.length;
    String message = '评论发布完成！\n成功: $successCount/$_totalCount';
    if (_failedAccounts.isNotEmpty) {
      message += '\n\n失败账号:\n${_failedAccounts.join('\n')}';
    }

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          successCount == _totalCount ? '全部发布成功' : '部分失败',
          style: TextStyle(
            color: successCount == _totalCount 
                ? Theme.of(context).colorScheme.primary 
                : Theme.of(context).colorScheme.error,
          ),
        ),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Widget _buildTopicHeader() {
    if (_topicData == null) return const SizedBox.shrink();
    
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AvatarWidget(
                  key: ValueKey(_topicData!['photo']),
                  imageUrl: _topicData!['photo'],
                  isLoading: _isLoading,
                  size: 60,
                  borderRadius: 8,
                  iconSize: 40,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _topicData!['createrName'] ?? '未知发布者',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  _topicData!['ftime'],
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 15),
            if (_topicData!['title'] != null)
              Text(
                _topicData!['title'],
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            const SizedBox(height: 10),
            SelectableText(
              _topicData!['text_content'] ?? '',
              style: TextStyle(fontSize: 16),
            ),
            // TODO [img_data]
          ],
        ),
      ),
    );
  }

  Widget _buildReplyItem(Map<String, dynamic> reply) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AvatarWidget(
                  key: ValueKey(reply['photo']),
                  imageUrl: reply['photo'],
                  size: 48,
                  borderRadius: 8,
                  iconSize: 32,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        reply['creater_name'],
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                Text(
                  reply['ftime'],
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SelectableText(
              reply['content'] ?? '',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
            ),
          ],
        ),
      ),
    );
  }

  /*
  Widget _buildProgressCard() {
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            LinearProgressIndicator(
              value: _totalCount > 0 ? _postedCount / _totalCount : 0,
              backgroundColor: Theme.of(context).dividerColor,
              valueColor: AlwaysStoppedAnimation(Theme.of(context).colorScheme.primary),
            ),
            const SizedBox(height: 10),
            Text(
              '发布进度: $_postedCount/$_totalCount',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
            if (_failedAccounts.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '失败: ${_failedAccounts.length}',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
  */

  Future<void> _showAiDraftSheet() async {
    if (_topicData == null) return;

    if (!LlmConfigStorage.load().isConfigured) {
      final go = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('未配置大模型 API'),
          content: const Text('使用 AI 辅助回复前，请先配置 DeepSeek API Key 与模型。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('去配置'),
            ),
          ],
        ),
      );
      if (go == true && mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const LlmSettingsPage()),
        );
      }
      if (!LlmConfigStorage.load().isConfigured || !mounted) return;
    }

    final title = (_topicData!['title'] ?? widget.active.name).toString();
    final content = (_topicData!['text_content'] ?? '').toString();
    final sampleReplies = _replies
        .map((r) => (r['content'] ?? '').toString().trim())
        .where((s) => s.isNotEmpty)
        .take(4)
        .toList();

    final draft = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TopicAiDraftBottomSheet(
        title: title,
        content: content,
        sampleReplies: sampleReplies,
      ),
    );

    if (draft != null && draft.trim().isNotEmpty && mounted) {
      setState(() {
        _commentController.text = draft.trim();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已填入 AI 回复草稿，请核对修改后再发送')),
      );
    }
  }

  Widget _buildBottomCommentInput() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border(
          top: BorderSide(
            color: Theme.of(context).dividerColor,
            width: 0.5,
          ),
        ),
      ),
      child: Row(
        children: [
          if (_canAnonymous)
            IconButton(
              icon: Icon(
                _isAnonymous ? Icons.person_off : Icons.person,
                color: _isAnonymous 
                    ? Theme.of(context).colorScheme.primary 
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              onPressed: () {
                setState(() {
                  _isAnonymous = !_isAnonymous;
                });
              },
              tooltip: '匿名',
            ),
          
          IconButton(
            icon: Icon(
              Icons.auto_awesome,
              color: Theme.of(context).colorScheme.primary,
            ),
            onPressed: (_topicData == null || _isPosting) ? null : _showAiDraftSheet,
            tooltip: 'AI 辅助生成回复',
          ),

          // 输入框
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: Theme.of(context).dividerColor,
                  width: 1,
                ),
              ),
              child: TextField(
                controller: _commentController,
                decoration: const InputDecoration(
                  hintText: '请输入评论...',
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                ),
                maxLines: null,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _postCommentForAllAccounts(),
              ),
            ),
          ),
          
          const SizedBox(width: 8),
          
          // 发布按钮
          IconButton(
            icon: Icon(
              Icons.send,
              color: _commentController.text.trim().isNotEmpty && !_isPosting
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            onPressed: () {
              if (_commentController.text.trim().isEmpty || _isPosting) {
                return;
              }
              _postCommentForAllAccounts();
            },
          ),
        ],
      ),
    );
  }
    
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: const Text('主题讨论'),
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: '大模型设置',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const LlmSettingsPage()),
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_isLoading)
                    const Center(child: CircularProgressIndicator()),
                  
                  if (_errorMessage != null)
                    Card(
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          _errorMessage!,
                          style: TextStyle(color: Theme.of(context).colorScheme.error),
                        ),
                      ),
                    ),
                  
                  if (!_isLoading && _topicData != null)
                    _buildTopicHeader(),
                  
                  AccountsSelector(
                    onSelectionChanged: (selected) {
                      setState(() {
                        _selectedAccounts = selected;
                      });
                    },
                    initiallyExpanded: false
                  ),
                  
                  const SizedBox(height: 20),
                  
                  if (!_isLoading && _replies.isNotEmpty)
                    Column(
                      children: _replies.map((reply) => _buildReplyItem(reply)).toList(),
                    ),
                ],
              ),
            ),
          ),
          _buildBottomCommentInput(),
        ],
      ),
    );
  }
}

class _TopicAiDraftBottomSheet extends StatefulWidget {
  final String title;
  final String content;
  final List<String> sampleReplies;

  const _TopicAiDraftBottomSheet({
    required this.title,
    required this.content,
    required this.sampleReplies,
  });

  @override
  State<_TopicAiDraftBottomSheet> createState() =>
      _TopicAiDraftBottomSheetState();
}

class _TopicAiDraftBottomSheetState extends State<_TopicAiDraftBottomSheet> {
  final TextEditingController _customStyleController = TextEditingController();
  CancelToken? _cancelToken;
  bool _isLoading = false;
  String? _draftText;
  String? _error;

  @override
  void initState() {
    super.initState();
    _generateDraft();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('sheet_closed');
    _customStyleController.dispose();
    super.dispose();
  }

  Future<void> _generateDraft({String? styleHint}) async {
    _cancelToken?.cancel('new_request');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final response = await LlmClient.instance.draftTopicDiscussionReply(
        title: widget.title,
        content: widget.content,
        sampleReplies: widget.sampleReplies,
        styleHint: styleHint,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _draftText = response.content.trim();
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: DraggableScrollableSheet(
        initialChildSize: 0.65,
        minChildSize: 0.45,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) {
          return Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome, color: colorScheme.primary),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'AI 辅助生成讨论回复',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.all(16),
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionChip(
                          label: const Text('简洁观点'),
                          onPressed: _isLoading
                              ? null
                              : () => _generateDraft(
                                    styleHint: '观点鲜明、语言简洁自然，60-100字。',
                                  ),
                        ),
                        ActionChip(
                          label: const Text('分点深入分析'),
                          onPressed: _isLoading
                              ? null
                              : () => _generateDraft(
                                    styleHint: '分 2-3 点展开分析，逻辑清晰，150-220字。',
                                  ),
                        ),
                        ActionChip(
                          label: const Text('结合实际例子'),
                          onPressed: _isLoading
                              ? null
                              : () => _generateDraft(
                                    styleHint: '结合生活或专业实践中的具体例子谈看法，120-180字。',
                                  ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _customStyleController,
                            decoration: const InputDecoration(
                              hintText: '可选：补充你的想法或字数要求...',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            onSubmitted: (v) {
                              if (!_isLoading) _generateDraft(styleHint: v);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: _isLoading
                              ? null
                              : () => _generateDraft(
                                    styleHint: _customStyleController.text,
                                  ),
                          child: const Text('重新生成'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (_isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Column(
                            children: [
                              CircularProgressIndicator(),
                              SizedBox(height: 12),
                              Text('正在起草回复...'),
                            ],
                          ),
                        ),
                      )
                    else if (_error != null)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _error!,
                          style: TextStyle(color: colorScheme.onErrorContainer),
                        ),
                      )
                    else if (_draftText != null)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: colorScheme.outlineVariant),
                        ),
                        child: SelectableText(
                          _draftText!,
                          style: const TextStyle(fontSize: 14.5, height: 1.55),
                        ),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: (_isLoading ||
                              _draftText == null ||
                              _draftText!.isEmpty)
                          ? null
                          : () => Navigator.of(context).pop(_draftText),
                      icon: const Icon(Icons.edit_note, size: 18),
                      label: const Text('填入输入框'),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}