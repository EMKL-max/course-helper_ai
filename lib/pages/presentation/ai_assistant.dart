part of 'presentation.dart';

mixin _AiAssistantMixin on _PresentationPageStateBase {
  Future<bool> _openLlmSettings() async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const LlmSettingsPage()),
    );
    return result == true;
  }

  Future<bool> _ensureLlmConfigured() async {
    if (LlmConfigStorage.load().isConfigured) {
      return true;
    }

    if (!mounted) return false;
    final goSettings = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('未配置大模型 API'),
        content: const Text('使用 AI 讲解与答题解析前，请先配置 DeepSeek API Key 与模型。'),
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

    if (goSettings == true && mounted) {
      await _openLlmSettings();
      return LlmConfigStorage.load().isConfigured;
    }
    return false;
  }

  int _resolveSlideIndexForProblem(Problem problem) {
    for (int i = 0; i < _slides.length; i++) {
      final slideProblem = _slides[i]['problem'] as Problem?;
      if (slideProblem != null && slideProblem.problemId == problem.problemId) {
        return i;
      }
    }
    return _currentSlideIndex;
  }

  String _getSlideImageUrl(int slideIndex) {
    if (slideIndex < 0 || slideIndex >= _slides.length) return '';
    final slide = _slides[slideIndex];
    final coverAlt = (slide['coverAlt'] as String?)?.trim() ?? '';
    if (coverAlt.isNotEmpty) return coverAlt;
    return (slide['cover'] as String?)?.trim() ?? '';
  }

  String _extractSlideText(int slideIndex) {
    if (slideIndex < 0 || slideIndex >= _slides.length) return '';
    final slide = _slides[slideIndex];
    final shapes = slide['shapes'];
    final buffer = StringBuffer();

    if (shapes is List<Shape> && shapes.isNotEmpty) {
      final sortedShapes = List<Shape>.from(shapes)
        ..sort((a, b) {
          final topDiff = a.top.compareTo(b.top);
          if (topDiff != 0) return topDiff;
          return a.left.compareTo(b.left);
        });

      for (final shape in sortedShapes) {
        final text = shape.text?.trim();
        if (text != null && text.isNotEmpty) {
          buffer.writeln(text);
        }
      }
    }

    return buffer.toString().trim();
  }

  String _extractSlideNote(int slideIndex) {
    if (slideIndex < 0 || slideIndex >= _slides.length) return '';
    final note = _slides[slideIndex]['note'];
    return note is String ? note.trim() : '';
  }

  String _buildSurroundingContext(int slideIndex) {
    final parts = <String>[];

    void addNeighbor(int idx, String label) {
      if (idx < 0 || idx >= _slides.length) return;
      final text = _extractSlideText(idx);
      final url = _getSlideImageUrl(idx);
      final cachedOcr = url.isNotEmpty ? (SlideOcrService.instance.getCachedText(url) ?? '') : '';
      final combined = text.isNotEmpty ? text : cachedOcr;
      if (combined.isEmpty) return;
      final clipped = combined.length > 500 ? '${combined.substring(0, 500)}...' : combined;
      parts.add('$label（第 ${idx + 1} 页）：\n$clipped');
    }

    addNeighbor(slideIndex - 1, '上一页');
    addNeighbor(slideIndex + 1, '下一页');
    return parts.join('\n\n');
  }

  @override
  Future<void> _analyzeCurrentProblem() async {
    final problem = _currentProblem;
    if (problem == null) return;

    final configured = await _ensureLlmConfigured();
    if (!configured || !mounted) return;

    final config = LlmConfigStorage.load();
    final problemId = problem.problemId;
    final targetSlideIndex = _resolveSlideIndexForProblem(problem);
    final slideText = _extractSlideText(targetSlideIndex);
    final imageUrl = _getSlideImageUrl(targetSlideIndex);

    _problemAnalysisCancelToken?.cancel('new_request');
    final cancelToken = CancelToken();
    _problemAnalysisCancelToken = cancelToken;

    setState(() {
      _analyzingProblemId = problemId;
      _analyzingStatusText = '正在提取 PPT 题目内容...';
      _problemAnalysisErrors.remove(problemId);
    });

    try {
      String ocrText = _problemOcrTextCache[problemId] ?? '';
      Uint8List? slideImageBytes;

      if (imageUrl.isNotEmpty) {
        if (config.enableVision) {
          if (mounted) {
            setState(() {
              _analyzingStatusText = '正在加载 PPT 原图...';
            });
          }
          slideImageBytes = await SlideOcrService.instance.fetchImageBytes(imageUrl);
        }

        // 未开启视觉模式（如 DeepSeek），或加载原图失败时，自动对题目页 PPT 图片执行本地离线 OCR
        final needOcr = !config.enableVision || slideImageBytes == null;
        if (needOcr && ocrText.isEmpty) {
          if (mounted && !cancelToken.isCancelled) {
            setState(() {
              _analyzingStatusText = '正在离线识别 PPT 图片中的题干文字...';
            });
          }
          ocrText = await SlideOcrService.instance.recognizeFromUrl(imageUrl);
          if (ocrText.isNotEmpty) {
            _problemOcrTextCache[problemId] = ocrText;
          }
        }
      }

      if (!mounted || cancelToken.isCancelled) return;
      setState(() {
        _analyzingStatusText = '正在调用 ${config.model} 解析题目...';
      });

      final surroundingContext = _buildSurroundingContext(targetSlideIndex);
      final userSupplement = _problemSupplementText[problemId];

      final result = await LlmClient.instance.analyzeProblem(
        problem: problem,
        presentationTitle: _pptTitle,
        slideText: slideText,
        slideOcrText: ocrText,
        userSupplement: userSupplement,
        surroundingContext: surroundingContext,
        slideImageBytes: slideImageBytes,
        cancelToken: cancelToken,
      );

      if (!mounted || cancelToken.isCancelled) return;
      setState(() {
        _problemAnalysisCache[problemId] = result;
        if (_analyzingProblemId == problemId) {
          _analyzingProblemId = null;
          _analyzingStatusText = null;
        }
      });
    } catch (e) {
      if (!mounted || cancelToken.isCancelled) return;
      setState(() {
        _problemAnalysisErrors[problemId] = e.toString();
        if (_analyzingProblemId == problemId) {
          _analyzingProblemId = null;
          _analyzingStatusText = null;
        }
      });
    }
  }

  Future<void> _showSupplementProblemDialog() async {
    final problem = _currentProblem;
    if (problem == null) return;

    final problemId = problem.problemId;
    final initialText = _problemSupplementText[problemId] ??
        _problemOcrTextCache[problemId] ??
        '';
    final controller = TextEditingController(text: initialText);

    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            title: const Text('补充或修正题干'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '如果 PPT 中有复杂公式、图表或 OCR 漏字，可在此修改或补充题干后重新解析：',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: controller,
                    maxLines: 6,
                    minLines: 3,
                    decoration: const InputDecoration(
                      hintText: '输入或修正题目题干与关键信息...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('保存并重新解析'),
              ),
            ],
          );
        },
      );

      if (confirmed == true && mounted) {
        final text = controller.text.trim();
        if (text.isEmpty) {
          _problemSupplementText.remove(problemId);
        } else {
          _problemSupplementText[problemId] = text;
        }
        await _analyzeCurrentProblem();
      }
    } finally {
      controller.dispose();
    }
  }

  void _applyProblemSuggestion(ProblemAnalysisResult result) {
    final problem = _currentProblem;
    if (problem == null || !result.hasSuggestion) return;

    final problemId = problem.problemId;

    switch (problem.problemType) {
      case 1: // 单选题
      case 3: // 投票题
      case 6: // 判断题
        if (result.suggestedOptions.isEmpty) return;
        setState(() {
          _answer = List<String>.from(result.suggestedOptions);
        });
        break;
      case 2: // 多选题
        if (result.suggestedOptions.isEmpty) return;
        setState(() {
          _answer = List<String>.from(result.suggestedOptions)..sort();
        });
        break;
      case 4: // 填空题
        if (result.suggestedBlanks.isEmpty) return;
        final blankCount = problem.blanks.isEmpty ? 1 : problem.blanks.length;
        final filled = List<String>.generate(
          blankCount,
          (i) => i < result.suggestedBlanks.length ? result.suggestedBlanks[i] : '',
        );
        final controllers = _getBlankControllers(problemId, blankCount);
        for (int i = 0; i < controllers.length; i++) {
          controllers[i].text = filled[i];
        }
        setState(() {
          _answer = filled;
        });
        break;
      case 5: // 主观题
        final text = result.suggestedText?.trim();
        if (text == null || text.isEmpty) return;
        final controller = _getShortAnswerController(problemId);
        controller.text = text;
        setState(() {
          _textAnswer = text;
        });
        break;
      default:
        return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已填入 AI 建议答案，请核对后再点击提交')),
    );
  }

  @override
  Widget _buildProblemAiSection() {
    final problem = _currentProblem;
    if (problem == null) return const SizedBox.shrink();

    final problemId = problem.problemId;
    final isLoading = _analyzingProblemId == problemId;
    final result = _problemAnalysisCache[problemId];
    final error = _problemAnalysisErrors[problemId];
    final ocrText = _problemOcrTextCache[problemId];

    if (!isLoading && result == null && error == null) {
      return const SizedBox.shrink();
    }

    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 18, color: colorScheme.primary),
              const SizedBox(width: 6),
              Text(
                'AI 题目解析',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: colorScheme.primary,
                ),
              ),
              const Spacer(),
              if (!isLoading) ...[
                IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  tooltip: '补充/修正题干重解析',
                  visualDensity: VisualDensity.compact,
                  onPressed: _showSupplementProblemDialog,
                ),
                IconButton(
                  icon: const Icon(Icons.refresh, size: 18),
                  tooltip: '重新解析',
                  visualDensity: VisualDensity.compact,
                  onPressed: _analyzeCurrentProblem,
                ),
              ],
            ],
          ),
          if (isLoading) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _analyzingStatusText ??
                        '正在调用 ${LlmConfigStorage.load().model} 解析题目...',
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ] else if (error != null) ...[
            const SizedBox(height: 6),
            Text(
              error,
              style: TextStyle(fontSize: 13, color: colorScheme.error),
            ),
          ] else if (result != null) ...[
            if (result.hasSuggestion) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '建议答案：${result.suggestionSummary}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: () => _applyProblemSuggestion(result),
                      icon: const Icon(Icons.edit_note, size: 18),
                      label: const Text('一键填入'),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (ocrText != null && ocrText.isNotEmpty) ...[
              const SizedBox(height: 4),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                dense: true,
                title: Text(
                  '查看识别到的 PPT 文字',
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectableText(
                      ocrText,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (result.reasoningContent != null &&
                result.reasoningContent!.isNotEmpty) ...[
              const SizedBox(height: 4),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                dense: true,
                title: Text(
                  '查看思考过程',
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectableText(
                      result.reasoningContent!,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            SelectableText(
              result.analysis,
              style: const TextStyle(fontSize: 13.5, height: 1.5),
            ),
            const SizedBox(height: 6),
            Text(
              'AI 生成内容仅供参考，请核对后再确认提交。',
              style: TextStyle(
                fontSize: 11,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showSlideAiAssistant() async {
    if (_slides.isEmpty || _currentSlideIndex >= _slides.length) return;

    final configured = await _ensureLlmConfigured();
    if (!configured || !mounted) return;

    final slideIndex = _currentSlideIndex;
    final slideText = _extractSlideText(slideIndex);
    final slideNote = _extractSlideNote(slideIndex);
    final slideImageUrl = _getSlideImageUrl(slideIndex);
    final surroundingContext = _buildSurroundingContext(slideIndex);
    final problem = _slides[slideIndex]['problem'] as Problem?;

    final combinedSlideText = StringBuffer(slideText);
    if (problem != null && problem.body.trim().isNotEmpty) {
      if (combinedSlideText.isNotEmpty) combinedSlideText.writeln();
      combinedSlideText.writeln('【本页随堂题目】${problem.body.trim()}');
      for (final opt in problem.options ?? const <ProblemOption>[]) {
        combinedSlideText.writeln('${opt.key}. ${opt.value}');
      }
    }

    final effectiveSlideText = combinedSlideText.toString().trim();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return _SlideAiBottomSheet(
          presentationTitle: _pptTitle,
          slideNumber: slideIndex + 1,
          totalSlides: _totalCount,
          slideText: effectiveSlideText,
          slideNote: slideNote,
          slideImageUrl: slideImageUrl,
          surroundingContext: surroundingContext,
          onOpenSettings: _openLlmSettings,
        );
      },
    );
  }
}

class _SlideAiBottomSheet extends StatefulWidget {
  final String presentationTitle;
  final int slideNumber;
  final int totalSlides;
  final String slideText;
  final String slideNote;
  final String slideImageUrl;
  final String surroundingContext;
  final Future<bool> Function() onOpenSettings;

  const _SlideAiBottomSheet({
    required this.presentationTitle,
    required this.slideNumber,
    required this.totalSlides,
    required this.slideText,
    required this.slideNote,
    required this.slideImageUrl,
    required this.surroundingContext,
    required this.onOpenSettings,
  });

  @override
  State<_SlideAiBottomSheet> createState() => _SlideAiBottomSheetState();
}

class _SlideChatMessage {
  final bool isUser;
  final String content;
  final String? reasoningContent;

  const _SlideChatMessage({
    required this.isUser,
    required this.content,
    this.reasoningContent,
  });
}

class _SlideAiBottomSheetState extends State<_SlideAiBottomSheet> {
  final TextEditingController _questionController = TextEditingController();
  final List<_SlideChatMessage> _messages = [];
  CancelToken? _cancelToken;
  bool _isLoading = false;
  String _loadingMessage = '正在生成讲解...';
  String _ocrText = '';
  Uint8List? _cachedImageBytes;
  bool _contextPrepared = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.slideText.isNotEmpty ||
        widget.slideNote.isNotEmpty ||
        widget.slideImageUrl.isNotEmpty) {
      _sendPrompt(
        displayText: '请讲解本页重点',
        promptText: '请对当前页 PPT 进行讲解：\n'
            '1. 用 2-4 条要点概括本页核心概念；\n'
            '2. 解释关键术语或容易混淆的地方；\n'
            '3. 如有公式、定义或结论，说明其应用场景或记忆要点。',
      );
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('sheet_closed');
    _questionController.dispose();
    super.dispose();
  }

  Future<void> _ensureContextPrepared(CancelToken token) async {
    if (_contextPrepared) return;

    final config = LlmConfigStorage.load();
    if (widget.slideImageUrl.isNotEmpty) {
      if (config.enableVision) {
        if (mounted && !token.isCancelled) {
          setState(() {
            _loadingMessage = '正在加载 PPT 原图...';
          });
        }
        _cachedImageBytes = await SlideOcrService.instance.fetchImageBytes(
          widget.slideImageUrl,
        );
      }

      if ((!config.enableVision || _cachedImageBytes == null) &&
          widget.slideText.trim().length < 30 &&
          _ocrText.isEmpty) {
        if (mounted && !token.isCancelled) {
          setState(() {
            _loadingMessage = '正在离线识别 PPT 图片文字...';
          });
        }
        _ocrText = await SlideOcrService.instance.recognizeFromUrl(
          widget.slideImageUrl,
        );
      }
    }
    _contextPrepared = true;
  }

  String _buildSlideContextHeader() {
    final buffer = StringBuffer()
      ..writeln('以下是学生正在学习的雨课堂 PPT 当前页信息，请在接下来的多轮对话中始终结合该页内容解答：')
      ..writeln('课件名称：${widget.presentationTitle}')
      ..writeln('当前页码：第 ${widget.slideNumber} / ${widget.totalSlides} 页');

    if (widget.slideText.trim().isNotEmpty) {
      buffer
        ..writeln('\n【当前页 PPT 文本】')
        ..writeln(widget.slideText.trim());
    }
    if (_ocrText.trim().isNotEmpty) {
      buffer
        ..writeln('\n【当前页 PPT 图片 OCR 识别文本】')
        ..writeln(_ocrText.trim());
    }
    if (widget.slideNote.trim().isNotEmpty) {
      buffer
        ..writeln('\n【讲师备注】')
        ..writeln(widget.slideNote.trim());
    }
    if (widget.surroundingContext.trim().isNotEmpty) {
      buffer
        ..writeln('\n【相邻页上下文】')
        ..writeln(widget.surroundingContext.trim());
    }
    return buffer.toString();
  }

  Future<void> _sendPrompt({
    required String displayText,
    required String promptText,
  }) async {
    if (_isLoading) return;

    _cancelToken?.cancel('new_request');
    final token = CancelToken();
    _cancelToken = token;

    final config = LlmConfigStorage.load();

    setState(() {
      _messages.add(_SlideChatMessage(isUser: true, content: displayText));
      _isLoading = true;
      _loadingMessage = '正在读取 PPT 内容...';
      _error = null;
    });

    try {
      await _ensureContextPrepared(token);
      if (!mounted || token.isCancelled) return;

      setState(() {
        _loadingMessage = '正在调用 ${config.model} 生成回复...';
      });

      final systemPrompt = config.systemPrompt.trim().isNotEmpty
          ? config.systemPrompt.trim()
          : '你是一位耐心、专业的大学课程助教。请结合雨课堂 PPT 的内容，用清晰简洁的中文回答学生的问题，并记住本页之前的对话上下文。';

      final apiMessages = <Map<String, dynamic>>[
        {'role': 'system', 'content': systemPrompt},
      ];

      // 将 PPT 上下文（以及可选视觉原图）附在首条用户消息前，保留多轮对话连贯性
      final contextHeader = _buildSlideContextHeader();
      for (int i = 0; i < _messages.length; i++) {
        final msg = _messages[i];
        final isLast = i == _messages.length - 1;
        final textBody = (isLast && msg.isUser) ? promptText : msg.content;

        if (i == 0 && msg.isUser) {
          final firstUserText = '$contextHeader\n\n【学生提问】\n$textBody';
          if (config.enableVision &&
              _cachedImageBytes != null &&
              _cachedImageBytes!.isNotEmpty) {
            final b64 = base64Encode(_cachedImageBytes!);
            final mime = LlmClient.detectImageMimeType(_cachedImageBytes!);
            apiMessages.add({
              'role': 'user',
              'content': [
                {'type': 'text', 'text': firstUserText},
                {
                  'type': 'image_url',
                  'image_url': {'url': 'data:$mime;base64,$b64'},
                },
              ],
            });
          } else {
            apiMessages.add({'role': 'user', 'content': firstUserText});
          }
        } else {
          apiMessages.add({
            'role': msg.isUser ? 'user' : 'assistant',
            'content': textBody,
          });
        }
      }

      final response = await LlmClient.instance.chat(
        messages: apiMessages,
        cancelToken: token,
      );

      if (!mounted || token.isCancelled) return;
      setState(() {
        _messages.add(
          _SlideChatMessage(
            isUser: false,
            content: response.content,
            reasoningContent: response.reasoningContent,
          ),
        );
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

  void _sendCustomQuestion() {
    final text = _questionController.text.trim();
    if (text.isEmpty || _isLoading) return;
    _questionController.clear();
    _sendPrompt(displayText: text, promptText: text);
  }

  void _clearConversation() {
    _cancelToken?.cancel('cleared');
    setState(() {
      _messages.clear();
      _error = null;
      _isLoading = false;
    });
  }

  Widget _buildChatBubble(_SlideChatMessage msg, ColorScheme colorScheme) {
    if (msg.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10, left: 40),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            msg.content,
            style: TextStyle(
              fontSize: 13.5,
              color: colorScheme.onPrimaryContainer,
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12, right: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (msg.reasoningContent != null &&
              msg.reasoningContent!.isNotEmpty) ...[
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              dense: true,
              title: Text(
                '查看思考过程',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(
                    msg.reasoningContent!,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 12),
          ],
          SelectableText(
            msg.content,
            style: const TextStyle(fontSize: 14, height: 1.55),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final modelName = LlmConfigStorage.load().model;
    final hasAnyText = widget.slideText.isNotEmpty ||
        widget.slideNote.isNotEmpty ||
        _ocrText.isNotEmpty;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: DraggableScrollableSheet(
        initialChildSize: 0.75,
        minChildSize: 0.45,
        maxChildSize: 0.94,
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
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'AI 讲解 · 第 ${widget.slideNumber}/${widget.totalSlides} 页',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            '当前模型：$modelName（支持多轮追问）',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_messages.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.delete_sweep_outlined),
                        tooltip: '清空对话',
                        onPressed: _clearConversation,
                      ),
                    IconButton(
                      icon: const Icon(Icons.tune),
                      tooltip: '大模型设置',
                      onPressed: () async {
                        await widget.onOpenSettings();
                        if (mounted) setState(() {});
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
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
                          avatar: const Icon(Icons.summarize_outlined, size: 16),
                          label: const Text('总结本页重点'),
                          onPressed: _isLoading
                              ? null
                              : () => _sendPrompt(
                                    displayText: '总结本页重点',
                                    promptText: '请用 2-4 条要点精炼概括这一页 PPT 的核心知识。',
                                  ),
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.lightbulb_outline, size: 16),
                          label: const Text('通俗举例解释'),
                          onPressed: _isLoading
                              ? null
                              : () => _sendPrompt(
                                    displayText: '通俗举例解释',
                                    promptText: '请用通俗易懂的语言和生活/工程中的例子解释这一页的核心概念。',
                                  ),
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.quiz_outlined, size: 16),
                          label: const Text('可能的考点'),
                          onPressed: _isLoading
                              ? null
                              : () => _sendPrompt(
                                    displayText: '可能的考点',
                                    promptText: '这一页内容在随堂测验或考试中可能怎么考察？请列出关键考点与易错点。',
                                  ),
                        ),
                      ],
                    ),
                    if (_ocrText.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(
                          '查看识别到的 PPT 文字',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: SelectableText(
                              _ocrText,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.45,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (!_isLoading &&
                        _contextPrepared &&
                        !hasAnyText &&
                        !LlmConfigStorage.load().enableVision) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colorScheme.secondaryContainer.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '当前页未识别到文字（可能是纯示意图），你可以在下方输入关键词或直接向 AI 提问。',
                          style: TextStyle(
                            fontSize: 13,
                            color: colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    for (final msg in _messages) _buildChatBubble(msg, colorScheme),
                    if (_isLoading)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 10),
                            Expanded(child: Text(_loadingMessage)),
                          ],
                        ),
                      ),
                    if (_error != null)
                      Container(
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _questionController,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendCustomQuestion(),
                        decoration: const InputDecoration(
                          hintText: '继续追问（会自动记住上方对话）...',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: _isLoading ? null : _sendCustomQuestion,
                      icon: const Icon(Icons.send),
                      tooltip: '发送',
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
