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
      if (text.isEmpty) return;
      final clipped = text.length > 500 ? '${text.substring(0, 500)}...' : text;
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

    final problemId = problem.problemId;
    _problemAnalysisCancelToken?.cancel('new_request');
    final cancelToken = CancelToken();
    _problemAnalysisCancelToken = cancelToken;

    setState(() {
      _analyzingProblemId = problemId;
      _problemAnalysisErrors.remove(problemId);
    });

    try {
      final slideText = _extractSlideText(_currentSlideIndex);
      final surroundingContext = _buildSurroundingContext(_currentSlideIndex);

      final result = await LlmClient.instance.analyzeProblem(
        problem: problem,
        presentationTitle: _pptTitle,
        slideText: slideText,
        surroundingContext: surroundingContext,
        cancelToken: cancelToken,
      );

      if (!mounted || cancelToken.isCancelled) return;
      setState(() {
        _problemAnalysisCache[problemId] = result;
        if (_analyzingProblemId == problemId) {
          _analyzingProblemId = null;
        }
      });
    } catch (e) {
      if (!mounted || cancelToken.isCancelled) return;
      setState(() {
        _problemAnalysisErrors[problemId] = e.toString();
        if (_analyzingProblemId == problemId) {
          _analyzingProblemId = null;
        }
      });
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
              if (!isLoading)
                IconButton(
                  icon: const Icon(Icons.refresh, size: 18),
                  tooltip: '重新解析',
                  visualDensity: VisualDensity.compact,
                  onPressed: _analyzeCurrentProblem,
                ),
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
                Text(
                  '正在调用 ${LlmConfigStorage.load().model} 解析题目...',
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.onSurfaceVariant,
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
            if (result.reasoningContent != null &&
                result.reasoningContent!.isNotEmpty) ...[
              const SizedBox(height: 6),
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
  final String surroundingContext;
  final Future<bool> Function() onOpenSettings;

  const _SlideAiBottomSheet({
    required this.presentationTitle,
    required this.slideNumber,
    required this.totalSlides,
    required this.slideText,
    required this.slideNote,
    required this.surroundingContext,
    required this.onOpenSettings,
  });

  @override
  State<_SlideAiBottomSheet> createState() => _SlideAiBottomSheetState();
}

class _SlideAiBottomSheetState extends State<_SlideAiBottomSheet> {
  final TextEditingController _questionController = TextEditingController();
  CancelToken? _cancelToken;
  bool _isLoading = false;
  LlmResponse? _response;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.slideText.isNotEmpty || widget.slideNote.isNotEmpty) {
      _requestExplanation();
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('sheet_closed');
    _questionController.dispose();
    super.dispose();
  }

  Future<void> _requestExplanation({String? customQuestion}) async {
    _cancelToken?.cancel('new_request');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final response = await LlmClient.instance.explainSlide(
        presentationTitle: widget.presentationTitle,
        slideIndex: widget.slideNumber,
        totalSlides: widget.totalSlides,
        slideText: widget.slideText,
        slideNote: widget.slideNote,
        surroundingContext: widget.surroundingContext,
        customQuestion: customQuestion,
        cancelToken: token,
      );

      if (!mounted || token.isCancelled) return;
      setState(() {
        _response = response;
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
    _requestExplanation(customQuestion: text);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final modelName = LlmConfigStorage.load().model;
    final hasExtractedText =
        widget.slideText.isNotEmpty || widget.slideNote.isNotEmpty;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: DraggableScrollableSheet(
        initialChildSize: 0.72,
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
                            '当前模型：$modelName',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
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
                              : () => _requestExplanation(),
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.lightbulb_outline, size: 16),
                          label: const Text('通俗举例解释'),
                          onPressed: _isLoading
                              ? null
                              : () => _requestExplanation(
                                    customQuestion: '请用通俗易懂的语言和生活/工程中的例子解释这一页的核心概念。',
                                  ),
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.quiz_outlined, size: 16),
                          label: const Text('可能的考点'),
                          onPressed: _isLoading
                              ? null
                              : () => _requestExplanation(
                                    customQuestion: '这一页内容在随堂测验或考试中可能怎么考察？请列出关键考点与易错点。',
                                  ),
                        ),
                      ],
                    ),
                    if (!hasExtractedText) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colorScheme.secondaryContainer.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '当前页未提取到 PPT 文本（可能是纯图片或扫描件），你可以在下方输入页面中的关键词或直接向 AI 提问。',
                          style: TextStyle(
                            fontSize: 13,
                            color: colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (_isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Center(
                          child: Column(
                            children: [
                              CircularProgressIndicator(),
                              SizedBox(height: 12),
                              Text('正在生成讲解...'),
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
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _error!,
                              style: TextStyle(
                                color: colorScheme.onErrorContainer,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextButton.icon(
                              onPressed: () => _requestExplanation(),
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('重试'),
                            ),
                          ],
                        ),
                      )
                    else if (_response != null) ...[
                      if (_response!.reasoningContent != null &&
                          _response!.reasoningContent!.isNotEmpty) ...[
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text(
                            '查看思考过程',
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: SelectableText(
                                _response!.reasoningContent!,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.5,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const Divider(),
                      ],
                      SelectableText(
                        _response!.content,
                        style: const TextStyle(fontSize: 14.5, height: 1.6),
                      ),
                    ],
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
                          hintText: '针对本页 PPT 追问或补充描述...',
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
