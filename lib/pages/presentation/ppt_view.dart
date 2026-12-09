part of 'presentation.dart';

mixin _PptViewMixin on _PresentationPageStateBase {
  /// 非全屏模式下的 PPT 展示区
  Widget _buildSlideViewer() {
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        children: [
          _buildSlidePager(),
          ..._buildOverlayControls(),
        ],
      ),
    );
  }

  /// 单张幻灯片图片 普通模式与全屏模式共用
  Widget _buildSlideImage(Map<String, dynamic> slide) {
    final cover = slide['coverAlt'] as String?;
    if (cover == null) {
      return const Center(
        child: Text('暂无 PPT', style: TextStyle(color: Colors.grey)),
      );
    }
    return Center(
      child: Image.network(
        cover,
        fit: BoxFit.contain,
        width: double.infinity,
        height: double.infinity,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return const Center(child: CircularProgressIndicator());
        },
        errorBuilder: (context, error, stackTrace) {
          return const Center(
            child: Icon(Icons.error_outline, size: 48, color: Colors.grey),
          );
        },
      ),
    );
  }

  /// 全屏模式下的 PPT 展示区
  Widget _buildFullScreenPPT() {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SizedBox(
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          child: Stack(
            children: [
              Positioned.fill(child: _buildSlidePager()),
              ..._buildOverlayControls(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSlidePager() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControls,
      child: PageView.builder(
        controller: _pageController,
        itemCount: _slides.length,
        onPageChanged: (index) {
          setState(() {
            _currentSlideIndex = index;
            _currentProblem = _slides[index]['problem'];
          });
        },
        itemBuilder: (context, index) => _buildSlideImage(_slides[index]),
      ),
    );
  }

  List<Widget> _buildOverlayControls() {
    if (!_isControlsVisible) return const [];
    return [
      Positioned(
        left: 16,
        top: 16,
        child: _buildPageIndicator(),
      ),
      if (_slides.isNotEmpty &&
          (!_isViewingLivePresentation ||
              _currentSlideIndex != _currentLessonSlideIndex))
        Positioned(
          left: 16,
          bottom: 12,
          child: _buildBackToLiveButton(),
        ),
      Positioned(
        right: 12,
        top: 16,
        child: _buildDownloadButton(),
      ),
      Positioned(
        right: 12,
        bottom: 12,
        child: _buildFullscreenButton(),
      ),
    ];
  }

  void _toggleControls() {
    setState(() {
      _isControlsVisible = !_isControlsVisible;
    });
  }

  Widget _buildBackToLiveButton() {
    final colorScheme = Theme.of(context).colorScheme;
    final label = !_isViewingLivePresentation
        ? '回到讲课课件'
        : '回到当前页 (${_currentLessonSlideIndex + 1})';
    return Material(
      color: colorScheme.primaryContainer.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _returnToLiveSlide,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.my_location,
                size: 14,
                color: colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPageIndicator() {
    final colorScheme = Theme.of(context).colorScheme;
    final deckIndex = _currentPresentationId == null
        ? -1
        : _presentationOrder.indexOf(_currentPresentationId!);
    final deckPrefix = (_presentationOrder.length > 1 && deckIndex >= 0)
        ? '课件${deckIndex + 1} · '
        : '';
    final isAtLive = _isViewingLivePresentation &&
        _currentSlideIndex == _currentLessonSlideIndex;

    return Material(
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _slides.isEmpty ? null : _showSlideDirectorySheet,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 6,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isAtLive)
                RichText(
                  text: TextSpan(
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                    children: [
                      TextSpan(
                        text: '${deckPrefix}当前 ',
                        style: TextStyle(
                          color: colorScheme.primary,
                        ),
                      ),
                      TextSpan(
                        text: '${_currentSlideIndex + 1}/$_totalCount',
                        style: TextStyle(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Text(
                  '$deckPrefix${_currentSlideIndex + 1}/$_totalCount',
                  style: TextStyle(
                    color: colorScheme.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              const SizedBox(width: 4),
              Icon(
                Icons.grid_view_rounded,
                size: 14,
                color: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showSlideDirectorySheet() async {
    if (_slides.isEmpty) return;

    final action = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final colorScheme = Theme.of(sheetContext).colorScheme;
        final isLandscape =
            MediaQuery.of(sheetContext).orientation == Orientation.landscape;

        return DraggableScrollableSheet(
          initialChildSize: 0.78,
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
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'PPT 目录（共 ${_slides.length} 页）',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      if (!_isViewingLivePresentation ||
                          _currentSlideIndex != _currentLessonSlideIndex)
                        TextButton.icon(
                          onPressed: () => Navigator.of(sheetContext).pop({
                            'type': 'live',
                          }),
                          icon: const Icon(Icons.my_location, size: 16),
                          label: Text(
                            _isViewingLivePresentation
                                ? '回第 ${_currentLessonSlideIndex + 1} 页'
                                : '回讲课课件',
                          ),
                        ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                ),
                if (_presentationOrder.length > 1) ...[
                  SizedBox(
                    height: 44,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: _presentationOrder.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, i) {
                        final presId = _presentationOrder[i];
                        final isSelected = presId == _currentPresentationId;
                        final isLiveDeck = presId == _livePresentationId;
                        final title = _getPresentationDisplayTitle(presId);
                        final shortTitle = title.length > 14
                            ? '${title.substring(0, 14)}...'
                            : title;
                        final chipText = isLiveDeck
                            ? '课件${i + 1}: $shortTitle (讲课中)'
                            : '课件${i + 1}: $shortTitle';

                        return ChoiceChip(
                          label: Text(
                            chipText,
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: isSelected,
                          onSelected: (_) {
                            if (!isSelected) {
                              Navigator.of(sheetContext).pop({
                                'type': 'deck',
                                'presentationId': presId,
                              });
                            }
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                const Divider(height: 1),
                Expanded(
                  child: GridView.builder(
                    controller: scrollController,
                    padding: const EdgeInsets.all(12),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: isLandscape ? 4 : 2,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 16 / 10.5,
                    ),
                    itemCount: _slides.length,
                    itemBuilder: (context, index) {
                      final slide = _slides[index];
                      final isViewing = index == _currentSlideIndex;
                      final isLive = _isViewingLivePresentation &&
                          index == _currentLessonSlideIndex;
                      final hasProblem = slide['problem'] != null;
                      final thumb = ((slide['thumbnail'] as String?)?.trim().isNotEmpty == true
                              ? slide['thumbnail']
                              : (slide['coverAlt'] as String?)?.trim().isNotEmpty == true
                                  ? slide['coverAlt']
                                  : slide['cover'])
                          as String?;

                      return GestureDetector(
                        onTap: () => Navigator.of(sheetContext).pop({
                          'type': 'slide',
                          'index': index,
                        }),
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isViewing
                                  ? colorScheme.primary
                                  : isLive
                                      ? colorScheme.tertiary
                                      : colorScheme.outlineVariant,
                              width: isViewing || isLive ? 2.2 : 1,
                            ),
                            color: colorScheme.surfaceContainerHighest,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (thumb != null && thumb.isNotEmpty)
                                Image.network(
                                  thumb,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => const Center(
                                    child: Icon(Icons.broken_image_outlined),
                                  ),
                                )
                              else
                                const Center(
                                  child: Icon(Icons.image_not_supported_outlined),
                                ),
                              Positioned(
                                left: 6,
                                bottom: 6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.68),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    isLive ? '第 ${index + 1} 页 · 讲课中' : '第 ${index + 1} 页',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                              ),
                              if (hasProblem)
                                Positioned(
                                  left: 6,
                                  top: 6,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colorScheme.tertiary,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '题',
                                      style: TextStyle(
                                        color: colorScheme.onTertiary,
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                              if (isViewing)
                                Positioned(
                                  right: 6,
                                  top: 6,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colorScheme.primary,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '当前浏览',
                                      style: TextStyle(
                                        color: colorScheme.onPrimary,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    if (action == null || !mounted) return;
    final type = action['type'];
    if (type == 'live') {
      await _returnToLiveSlide();
    } else if (type == 'deck') {
      final presId = action['presentationId'] as String?;
      if (presId != null) {
        await _loadPresentation(presId);
      }
    } else if (type == 'slide') {
      final idx = action['index'] as int?;
      if (idx != null) {
        _jumpToSlideIndex(idx);
      }
    }
  }

  Widget _buildDownloadButton() {
    return Builder(
      builder: (context) {
        return _buildOverlayIconButton(
          icon: Icons.download,
          onPressed: _isDownloading ? null : () => _showDownloadMenu(context),
          tooltip: '下载',
          progress: _downloadProgress,
        );
      },
    );
  }

  @override
  Future<void> _toggleFullScreen() async {
    if (_isFullScreen) {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    if (mounted) {
      setState(() {
        _isFullScreen = !_isFullScreen;
      });
      // 全屏切换会改变 PageView 视口宽度，而 PageController 按像素保存页码，
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pageController.hasClients) return;
        if ((_pageController.page?.round() ?? 0) != _currentSlideIndex) {
          _pageController.jumpToPage(_currentSlideIndex);
        }
      });
    }
  }

  Widget _buildFullscreenButton() {
    return _buildOverlayIconButton(
      icon: _isFullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
      onPressed: _toggleFullScreen,
      tooltip: _isFullScreen ? '退出全屏' : '全屏',
    );
  }

  Widget _buildOverlayIconButton({
    required IconData icon,
    required VoidCallback? onPressed,
    required String tooltip,
    double? progress,
  }) {
    return SizedBox(
      width: 24,
      height: 24,
      child: progress != null
          ? Padding(
              padding: const EdgeInsets.all(2),
              child: CircularProgressIndicator(
                value: progress,
                strokeWidth: 2.5,
                color: Colors.white,
                backgroundColor: Colors.white24,
              ),
            )
          : IconButton(
              onPressed: onPressed,
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.zero,
              ),
              icon: Icon(icon, color: Colors.white, size: 24, shadows: [Shadow(color: Colors.black, blurRadius: 4)]),
              tooltip: tooltip,
            ),
    );
  }

  Widget _buildProblemPanel() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant, width: 1),
          bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant, width: 1),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () {
              setState(() {
                _isProblemExpanded = !_isProblemExpanded;
              });
            },
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _getProblemTypeLabel(_currentProblem!.problemType),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (_currentProblem!.problemType == 3 && _currentProblem!.pollingCount != null && _currentProblem!.pollingCount! > 1)
                  Text(
                    '（最多${_currentProblem!.pollingCount}项）',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                const SizedBox(width: 8),
                if (_currentProblem!.score > 0)
                  Text(
                    '(${(_currentProblem!.score / 100).toStringAsFixed(0)}分)',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                const Spacer(),
                if (_currentProblem != null && _unlockedProblemIds.contains(_currentProblem!.problemId) && _countdownSeconds != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.timer_outlined,
                          size: 18,
                          color: Theme.of(context).colorScheme.onErrorContainer,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${_countdownSeconds! ~/ 60}:${(_countdownSeconds! % 60).toString().padLeft(2, '0')}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).colorScheme.onErrorContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(width: 12),
                Icon(
                  _isProblemExpanded
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
          if (_isProblemExpanded) ...[
            const SizedBox(height: 12),
            SelectableText(
              _currentProblem!.body,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 16),
            _buildAnswerOptions(),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: _analyzingProblemId == _currentProblem!.problemId
                      ? null
                      : _analyzeCurrentProblem,
                  icon: _analyzingProblemId == _currentProblem!.problemId
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_awesome, size: 18),
                  label: Text(
                    _analyzingProblemId == _currentProblem!.problemId
                        ? '解析中...'
                        : 'AI 解析',
                  ),
                ),
                if ((_currentProblem != null &&
                        _unlockedProblemIds.contains(_currentProblem!.problemId)) ||
                    (_timelineProblemId != null &&
                        _unlockedProblemIds.contains(_timelineProblemId!))) ...[
                  const SizedBox(width: 12),
                  ElevatedButton(
                    onPressed: () async {
                      await _submitAnswer();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                    ),
                    child: const Text(
                      '提交',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ],
            ),
            _buildProblemAiSection(),
          ],
        ],
      ),
    );
  }

  Future<void> _submitAnswer() async {
    // 优先使用 _currentProblem，如果为空则使用 _timelineProblemId
    final problemId = _currentProblem?.problemId ?? _timelineProblemId;
    if (problemId == null) return;

    final problemType = _currentProblem?.problemType ?? 0;
    final problemDt = _currentProblem?.dt;

    // 检查是否有答案或图片
    if (_answer == null && _textAnswer == null && _uploadedImageUrls.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请先选择或填写答案')),
        );
      }
      return;
    }

    // 判断是否超时（倒计时结束）
    final isTimeout = _countdownSeconds != null && _countdownSeconds! <= 0;

    // 为所有用户提交答案（带已上传的图片 URL）
    await _submitForAllAccounts(problemId, problemType, _uploadedImageUrls, isTimeout, problemDt);
  }

  Future<void> _submitForAllAccounts(String problemId, int problemType, List<String>? imageUrls, bool isTimeout, int? problemDt) async {
    final allAccounts = AccountManager.allAccounts;

    if (allAccounts.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('没有可用的账号')),
        );
      }
      return;
    }

    int successCount = 0;
    final List<String> failedAccounts = [];

    final results = await ApiService.sendForEachUser(
      allAccounts,
      (user) async {
        final api = RCCourseApi(user);
        return await api.answer(
          problemId,
          problemType,
          retry: isTimeout,
          time: isTimeout ? problemDt : null,
          options: _answer,
          content: _textAnswer,
          imageUrls: imageUrls
        );
      },
    );

    for (int i = 0; i < results.length; i++) {
      final result = results[i];
      final user = allAccounts[i];

      if (result != null && result['code'] == 0) {
        successCount++;
      } else {
        failedAccounts.add('${user.name}: ${result?["msg"] ?? "提交失败"}');
      }
    }

    _showSubmitResult(successCount, allAccounts.length, failedAccounts);

    // 提交成功后禁用按钮并清空图片
    setState(() {
      _countdownSeconds = 0;
      _selectedImages.clear();
      _uploadedImageUrls.clear();
    });
  }

  void _showSubmitResult(int successCount, int totalCount, List<String> failedAccounts) {
    if (!mounted) return;

    String message = '答案提交完成！\n成功：$successCount/$totalCount';
    if (failedAccounts.isNotEmpty) {
      message += '\n\n失败账号:\n${failedAccounts.join('\n')}';
    }

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          successCount == totalCount ? '全部提交成功' : '部分失败',
          style: TextStyle(
            color: successCount == totalCount ?
            Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.error,
          ),
        ),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Widget _buildAnswerOptions() {
    if (_currentProblem == null) return const SizedBox.shrink();

    switch (_currentProblem!.problemType) {
      case 1: // 单选题 // 判断题在PPT是单选题
      case 3: // 投票题
      case 6: // 判断题
        return _buildChoiceOptions();
      case 2: // 多选题
        return _buildMultipleChoiceOptions();
      case 4: // 填空题
        return _buildFillBlankInputs();
      case 5: // 主观题
        return _buildShortAnswerInputs();
      default:
        return const SizedBox.shrink();
    }
  }

  Future<void> _pickImages() async {
    try {
      final ImagePicker picker = ImagePicker();

      final remainingCount = _PresentationPageStateBase._maxImageCount - _selectedImages.length;

      final List<XFile> images = await picker.pickMultiImage(
          limit: remainingCount,
          imageQuality: 80
      );

      if (images.isNotEmpty) {
        // 并行上传所有图片
        final uploadFutures = images.map((image) async {
          try {
            final file = File(image.path);
            final imageUrl = await RCImageApi.uploadImage(file);
            return {'image': image, 'url': imageUrl};
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('图片上传失败：${image.path}')),
              );
            }
            return null;
          }
        }).toList();

        // 等待所有上传完成
        final results = await Future.wait(uploadFutures);

        // 更新状态
        if (mounted) {
          setState(() {
            for (final result in results) {
              if (result != null && result['url'] != null) {
                _selectedImages.add(result['image'] as XFile);
                _uploadedImageUrls.add(result['url'] as String);
              }
            }
          });
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('选择图片失败：$e')),
        );
      }
    }
  }

  void _removeImage(int index) {
    setState(() {
      _selectedImages.removeAt(index);
      _uploadedImageUrls.removeAt(index);
    });
  }

  Widget _buildShortAnswerInputs() {
    final problemId = _currentProblem!.problemId;
    final controller = _getShortAnswerController(problemId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                decoration: const InputDecoration(
                  hintText: '请输入答案',
                  border: OutlineInputBorder(),
                ),
                maxLines: 3,
                onChanged: (value) {
                  _textAnswer = value;
                },
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 32),
              onPressed: _pickImages,
              tooltip: '添加图片（最多 9 张）'
            ),
          ],
        ),
        if (_selectedImages.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 80,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: _selectedImages.length,
              itemBuilder: (context, index) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ImageThumbnail(
                    file: File(_selectedImages[index].path),
                    onDelete: () => _removeImage(index),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFillBlankInputs() {
    if (_currentProblem == null) return const SizedBox.shrink();

    final problemId = _currentProblem!.problemId;
    final blanks = _currentProblem!.blanks;

    if (blanks.isEmpty) {
      final controllers = _getBlankControllers(problemId, 1);
      return TextField(
        controller: controllers.first,
        decoration: const InputDecoration(
          hintText: '请输入答案',
          border: OutlineInputBorder(),
        ),
        onChanged: (value) {
          _answer = [value];
        },
      );
    }

    final controllers = _getBlankControllers(problemId, blanks.length);

    // 多个填空，显示多个输入框
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: List.generate(blanks.length, (index) {
        final blank = blanks[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: controllers[index],
            decoration: InputDecoration(
              labelText: '填空${blank.num}',
              hintText: '请输入第${blank.num}个空的答案',
              border: const OutlineInputBorder(),
            ),
            onChanged: (value) {
              final previous = _answer ?? [];
              _answer = List<String>.generate(blanks.length, (i) {
                if (i == index) return value;
                return i < previous.length ? previous[i] : '';
              });
            },
          ),
        );
      }),
    );
  }

  Widget _buildChoiceOptions() {
    if (_currentProblem == null) return const SizedBox.shrink();

    final options = _currentProblem!.options;
    if (options == null || options.isEmpty) {
      return const SizedBox.shrink();
    }

    return RadioGroup<String>(
      groupValue: _answer?.firstOrNull,
      onChanged: (value) {
        setState(() {
          _answer = value != null ? [value] : null;
        });
      },
      child: Column(
        children: options.map((option) {
          return Material(
            type: MaterialType.transparency,
            child: RadioListTile<String>(
              value: option.key,
              title: SelectableText('${option.key}. ${option.value}'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              activeColor: Theme.of(context).colorScheme.primary,
              controlAffinity: ListTileControlAffinity.trailing,
              toggleable: true,
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildMultipleChoiceOptions() {
    if (_currentProblem == null) return const SizedBox.shrink();

    final options = _currentProblem!.options;
    if (options == null || options.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      children: options.map((option) {
        final key = option.key;
        final isSelected = (_answer ?? []).contains(key);
        return Material(
          type: MaterialType.transparency,
          child: CheckboxListTile(
            value: isSelected,
            title: SelectableText('$key. ${option.value}'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            activeColor: Theme.of(context).colorScheme.primary,
            controlAffinity: ListTileControlAffinity.trailing,
            onChanged: (value) {
              setState(() {
                final selectedKeys = _answer?.toSet() ?? <String>{};
                if (value == true) {
                  selectedKeys.add(key);
                } else {
                  selectedKeys.remove(key);
                }
                _answer = selectedKeys.toList()..sort();
              });
            },
          ),
        );
      }).toList(),
    );
  }

  double? get _downloadProgress =>
      _isDownloading && _downloadTotal > 0
          ? _downloadedCount / _downloadTotal
          : null;

  Future<void> _showDownloadMenu(BuildContext context) async {
    final RenderBox button = context.findRenderObject() as RenderBox;
    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        button.localToGlobal(Offset.zero, ancestor: overlay),
        button.localToGlobal(button.size.bottomRight(Offset.zero), ancestor: overlay)
      ),
      Offset.zero & overlay.size,
    );

    final result = await showMenu<String>(
      context: context,
      position: position,
      items: const [
        PopupMenuItem<String>(
          value: 'current',
          child: Row(
            children: [
              Icon(Icons.image_outlined, size: 18),
              SizedBox(width: 8),
              Text('下载当前页'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'select',
          child: Row(
            children: [
              Icon(Icons.checklist, size: 18),
              SizedBox(width: 8),
              Text('选择页面保存 / 导出'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'pdf_all',
          child: Row(
            children: [
              Icon(Icons.picture_as_pdf_outlined, size: 18),
              SizedBox(width: 8),
              Text('导出全部为 PDF'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'zip_all',
          child: Row(
            children: [
              Icon(Icons.folder_zip_outlined, size: 18),
              SizedBox(width: 8),
              Text('打包下载全部 (ZIP)'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'all',
          child: Row(
            children: [
              Icon(Icons.photo_library_outlined, size: 18),
              SizedBox(width: 8),
              Text('保存全部到相册'),
            ],
          ),
        ),
      ],
    );

    if (result == 'current') {
      await _downloadCurrentPage();
    } else if (result == 'select') {
      await _showSelectSlidesExportSheet();
    } else if (result == 'pdf_all') {
      final allIndices = List<int>.generate(_slides.length, (i) => i);
      await _packageSlidesToPdf(allIndices);
    } else if (result == 'zip_all') {
      final allIndices = List<int>.generate(_slides.length, (i) => i);
      await _packageSlidesToZip(allIndices);
    } else if (result == 'all') {
      await _downloadAllPages();
    }
  }

  String? _resolveDownloadImageUrl(int slideIndex) {
    if (slideIndex < 0 || slideIndex >= _slides.length) return null;
    final slide = _slides[slideIndex];
    final coverAlt = (slide['coverAlt'] as String?)?.trim();
    if (coverAlt != null && coverAlt.isNotEmpty) return coverAlt;
    final cover = (slide['cover'] as String?)?.trim();
    if (cover != null && cover.isNotEmpty) return cover;
    return null;
  }

  String _detectImageExtension(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46) {
      return 'webp';
    }
    return 'jpg';
  }

  String _sanitizeFileName(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), '_')
        .trim();
    return cleaned.isEmpty ? 'PPT' : cleaned;
  }

  Future<void> _showSelectSlidesExportSheet() async {
    if (_slides.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前没有可保存的 PPT 页面')),
        );
      }
      return;
    }

    final selection = await showModalBottomSheet<_SlideExportSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return _SlideSelectBottomSheet(
          slides: _slides,
          currentSlideIndex: _currentSlideIndex,
        );
      },
    );

    if (selection == null || selection.indices.isEmpty || !mounted) return;

    if (selection.mode == _SlideExportMode.pdf) {
      await _packageSlidesToPdf(selection.indices);
    } else if (selection.mode == _SlideExportMode.zip) {
      await _packageSlidesToZip(selection.indices);
    } else {
      await _downloadSlidesToGallery(selection.indices);
    }
  }

  Future<void> _downloadCurrentPage() async {
    final cover = _resolveDownloadImageUrl(_currentSlideIndex);
    if (cover == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('没有可下载的页面')),
        );
      }
      return;
    }

    try {
      await _saveSlide(cover, title: '$_pptTitle-${_currentSlideIndex + 1}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('图片已保存到相册')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败: $e')),
        );
      }
    }
  }

  Future<void> _downloadAllPages() async {
    final allIndices = List<int>.generate(_slides.length, (i) => i);
    await _downloadSlidesToGallery(allIndices);
  }

  Future<void> _downloadSlidesToGallery(List<int> indices) async {
    if (_isDownloading) return;

    final targets = <MapEntry<int, String>>[];
    for (final idx in indices) {
      final url = _resolveDownloadImageUrl(idx);
      if (url != null) {
        targets.add(MapEntry(idx, url));
      }
    }

    if (targets.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('没有可下载的页面')),
        );
      }
      return;
    }

    setState(() {
      _isDownloading = true;
      _downloadedCount = 0;
      _downloadTotal = targets.length;
    });

    int success = 0;
    final relativePath = 'Pictures/${_sanitizeFileName(_pptTitle)}';
    final padWidth = _slides.length >= 100 ? 3 : 2;
    for (int i = 0; i < targets.length; i++) {
      final slideIdx = targets[i].key;
      final url = targets[i].value;
      try {
        await _saveSlide(
          url,
          title: (slideIdx + 1).toString().padLeft(padWidth, '0'),
          relativePath: relativePath,
        );
        success++;
      } catch (e) {
        logger.e('保存第 ${slideIdx + 1} 页失败：$e');
      }
      if (mounted) {
        setState(() {
          _downloadedCount = i + 1;
        });
      }
    }

    if (mounted) {
      setState(() {
        _isDownloading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已保存 $success/${targets.length} 页到相册')),
      );
    }
  }

  Future<void> _packageSlidesToZip(List<int> indices) async {
    if (_isDownloading) return;

    final targets = <MapEntry<int, String>>[];
    for (final idx in indices) {
      final url = _resolveDownloadImageUrl(idx);
      if (url != null) {
        targets.add(MapEntry(idx, url));
      }
    }

    if (targets.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('没有可打包的页面')),
        );
      }
      return;
    }

    setState(() {
      _isDownloading = true;
      _downloadedCount = 0;
      _downloadTotal = targets.length;
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('正在打包 ${targets.length} 页 PPT...')),
      );
    }

    final entries = <ZipEntryData>[];
    final padWidth = _slides.length >= 100 ? 3 : 2;
    final safeTitle = _sanitizeFileName(_pptTitle);

    try {
      for (int i = 0; i < targets.length; i++) {
        final slideIdx = targets[i].key;
        final url = targets[i].value;
        try {
          final file = await DefaultCacheManager().getSingleFile(url);
          final bytes = await file.readAsBytes();
          final ext = _detectImageExtension(bytes);
          final pageLabel = (slideIdx + 1).toString().padLeft(padWidth, '0');
          entries.add(ZipEntryData(name: '${safeTitle}_$pageLabel.$ext', bytes: bytes));
        } catch (e) {
          logger.e('打包第 ${slideIdx + 1} 页失败：$e');
        }
        if (mounted) {
          setState(() {
            _downloadedCount = i + 1;
          });
        }
      }

      if (entries.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('打包失败：未能获取到 PPT 图片')),
          );
        }
        return;
      }

      final zipBytes = ZipBuilder.build(entries);
      final baseDir = await _resolveExportDirectory();
      final exportDir = Directory('${baseDir.path}${Platform.pathSeparator}ppt_exports');
      if (!await exportDir.exists()) {
        await exportDir.create(recursive: true);
      }

      final suffix = entries.length == _slides.length
          ? '全部${entries.length}页'
          : '已选${entries.length}页';
      final fileName = '${safeTitle}_$suffix.zip';
      final zipFile = File('${exportDir.path}${Platform.pathSeparator}$fileName');
      await zipFile.writeAsBytes(zipBytes, flush: true);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已打包 ${entries.length} 页：$fileName')),
        );
      }

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(zipFile.path, mimeType: 'application/zip')],
          subject: fileName,
          text: '$_pptTitle（共 ${entries.length} 页）',
        ),
      );
    } catch (e) {
      logger.e('打包 PPT 失败：$e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('打包失败: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isDownloading = false;
        });
      }
    }
  }

  Future<void> _packageSlidesToPdf(List<int> indices) async {
    if (_isDownloading) return;

    final targets = <MapEntry<int, String>>[];
    for (final idx in indices) {
      final url = _resolveDownloadImageUrl(idx);
      if (url != null) {
        targets.add(MapEntry(idx, url));
      }
    }

    if (targets.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('没有可导出的页面')),
        );
      }
      return;
    }

    setState(() {
      _isDownloading = true;
      _downloadedCount = 0;
      _downloadTotal = targets.length;
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('正在将 ${targets.length} 页 PPT 生成 PDF...')),
      );
    }

    final imageBytesList = <Uint8List>[];
    final safeTitle = _sanitizeFileName(_pptTitle);

    try {
      for (int i = 0; i < targets.length; i++) {
        final slideIdx = targets[i].key;
        final url = targets[i].value;
        try {
          final file = await DefaultCacheManager().getSingleFile(url);
          final bytes = await file.readAsBytes();
          imageBytesList.add(bytes);
        } catch (e) {
          logger.e('读取第 ${slideIdx + 1} 页失败：$e');
        }
        if (mounted) {
          setState(() {
            _downloadedCount = i + 1;
          });
        }
      }

      if (imageBytesList.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('导出失败：未能获取到 PPT 图片')),
          );
        }
        return;
      }

      final pdfBytes = await PdfBuilder.buildFromImages(imageBytesList);
      final baseDir = await _resolveExportDirectory();
      final exportDir = Directory('${baseDir.path}${Platform.pathSeparator}ppt_exports');
      if (!await exportDir.exists()) {
        await exportDir.create(recursive: true);
      }

      final suffix = imageBytesList.length == _slides.length
          ? '全部${imageBytesList.length}页'
          : '已选${imageBytesList.length}页';
      final fileName = '${safeTitle}_$suffix.pdf';
      final pdfFile = File('${exportDir.path}${Platform.pathSeparator}$fileName');
      await pdfFile.writeAsBytes(pdfBytes, flush: true);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已生成 PDF：$fileName')),
        );
      }

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(pdfFile.path, mimeType: 'application/pdf')],
          subject: fileName,
          text: '$_pptTitle（PDF 共 ${imageBytesList.length} 页）',
        ),
      );
    } catch (e) {
      logger.e('导出 PPT 为 PDF 失败：$e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('生成 PDF 失败: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isDownloading = false;
        });
      }
    }
  }

  Future<Directory> _resolveExportDirectory() async {
    try {
      final external = await getExternalStorageDirectory();
      if (external != null) return external;
    } catch (_) {}
    return getTemporaryDirectory();
  }

  Future<void> _saveSlide(
    String imageUrl, {
    required String title,
    String? relativePath,
  }) async {
    // 从缓存中获取图片文件
    final file = await DefaultCacheManager().getSingleFile(imageUrl);
    final bytes = await file.readAsBytes();

    await PhotoManager.editor.saveImage(
      bytes,
      filename: '$title.jpg',
      title: title,
      relativePath: relativePath,
    );
  }
}

enum _SlideExportMode { gallery, zip, pdf }

class _SlideExportSelection {
  final List<int> indices;
  final _SlideExportMode mode;

  const _SlideExportSelection({
    required this.indices,
    required this.mode,
  });
}

class _SlideSelectBottomSheet extends StatefulWidget {
  final List<Map<String, dynamic>> slides;
  final int currentSlideIndex;

  const _SlideSelectBottomSheet({
    required this.slides,
    required this.currentSlideIndex,
  });

  @override
  State<_SlideSelectBottomSheet> createState() => _SlideSelectBottomSheetState();
}

class _SlideSelectBottomSheetState extends State<_SlideSelectBottomSheet> {
  late final Set<int> _selectedIndices;

  @override
  void initState() {
    super.initState();
    _selectedIndices = {
      if (widget.currentSlideIndex >= 0 &&
          widget.currentSlideIndex < widget.slides.length)
        widget.currentSlideIndex,
    };
  }

  bool get _hasProblemSlides =>
      widget.slides.any((s) => s['problem'] != null);

  void _selectAll() {
    setState(() {
      _selectedIndices
        ..clear()
        ..addAll(List<int>.generate(widget.slides.length, (i) => i));
    });
  }

  void _clearAll() {
    setState(() {
      _selectedIndices.clear();
    });
  }

  void _invertSelection() {
    setState(() {
      final next = <int>{};
      for (int i = 0; i < widget.slides.length; i++) {
        if (!_selectedIndices.contains(i)) {
          next.add(i);
        }
      }
      _selectedIndices
        ..clear()
        ..addAll(next);
    });
  }

  void _selectProblemSlides() {
    setState(() {
      _selectedIndices.clear();
      for (int i = 0; i < widget.slides.length; i++) {
        if (widget.slides[i]['problem'] != null) {
          _selectedIndices.add(i);
        }
      }
    });
  }

  Future<void> _showRangeSelectDialog() async {
    final controller = TextEditingController();
    final total = widget.slides.length;

    try {
      final input = await showDialog<String>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            title: const Text('按页码范围选择'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '共 $total 页，支持单页或区间（逗号/空格分隔），例如：1, 3, 5-10',
                  style: const TextStyle(fontSize: 12.5),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: controller,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: '例如：1-10, 15, 20-25',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(controller.text),
                child: const Text('确定'),
              ),
            ],
          );
        },
      );

      if (input == null || input.trim().isEmpty || !mounted) return;

      final parsed = <int>{};
      final normalized = input
          .replaceAll('，', ',')
          .replaceAll('、', ',')
          .replaceAll('～', '-')
          .replaceAll('~', '-')
          .replaceAll('—', '-');
      final tokens = normalized.split(RegExp(r'[,\s]+'));

      for (final token in tokens) {
        final t = token.trim();
        if (t.isEmpty) continue;
        if (t.contains('-')) {
          final parts = t.split('-');
          if (parts.length == 2) {
            final start = int.tryParse(parts[0].trim());
            final end = int.tryParse(parts[1].trim());
            if (start != null && end != null) {
              final lo = (start < end ? start : end).clamp(1, total).toInt();
              final hi = (start > end ? start : end).clamp(1, total).toInt();
              for (int p = lo; p <= hi; p++) {
                parsed.add(p - 1);
              }
            }
          }
        } else {
          final page = int.tryParse(t);
          if (page != null && page >= 1 && page <= total) {
            parsed.add(page - 1);
          }
        }
      }

      if (parsed.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未识别到有效页码，请检查输入格式')),
        );
        return;
      }

      setState(() {
        _selectedIndices
          ..clear()
          ..addAll(parsed);
      });
    } finally {
      controller.dispose();
    }
  }

  void _confirm(_SlideExportMode mode) {
    final sorted = _selectedIndices.toList()..sort();
    Navigator.of(context).pop(
      _SlideExportSelection(indices: sorted, mode: mode),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final total = widget.slides.length;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    return DraggableScrollableSheet(
      initialChildSize: 0.8,
      minChildSize: 0.5,
      maxChildSize: 0.95,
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
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '选择要保存的 PPT 页面',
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
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  ActionChip(
                    label: const Text('全选'),
                    visualDensity: VisualDensity.compact,
                    onPressed: _selectAll,
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    label: const Text('清空'),
                    visualDensity: VisualDensity.compact,
                    onPressed: _clearAll,
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    label: const Text('反选'),
                    visualDensity: VisualDensity.compact,
                    onPressed: _invertSelection,
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    avatar: const Icon(Icons.pin_outlined, size: 16),
                    label: const Text('按页码范围'),
                    visualDensity: VisualDensity.compact,
                    onPressed: _showRangeSelectDialog,
                  ),
                  if (_hasProblemSlides) ...[
                    const SizedBox(width: 8),
                    ActionChip(
                      avatar: const Icon(Icons.quiz_outlined, size: 16),
                      label: const Text('仅选含题页'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _selectProblemSlides,
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: GridView.builder(
                controller: scrollController,
                padding: const EdgeInsets.all(12),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: isLandscape ? 3 : 2,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 16 / 10.5,
                ),
                itemCount: total,
                itemBuilder: (context, index) {
                  final slide = widget.slides[index];
                  final selected = _selectedIndices.contains(index);
                  final hasProblem = slide['problem'] != null;
                  final thumb = ((slide['thumbnail'] as String?)?.trim().isNotEmpty == true
                          ? slide['thumbnail']
                          : (slide['coverAlt'] as String?)?.trim().isNotEmpty == true
                              ? slide['coverAlt']
                              : slide['cover'])
                      as String?;

                  return GestureDetector(
                    onTap: () {
                      setState(() {
                        if (selected) {
                          _selectedIndices.remove(index);
                        } else {
                          _selectedIndices.add(index);
                        }
                      });
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected
                              ? colorScheme.primary
                              : colorScheme.outlineVariant,
                          width: selected ? 2.5 : 1,
                        ),
                        color: colorScheme.surfaceContainerHighest,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (thumb != null && thumb.isNotEmpty)
                            Image.network(
                              thumb,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const Center(
                                child: Icon(Icons.broken_image_outlined),
                              ),
                            )
                          else
                            const Center(
                              child: Icon(Icons.image_not_supported_outlined),
                            ),
                          if (selected)
                            Container(
                              color: colorScheme.primary.withValues(alpha: 0.18),
                            ),
                          Positioned(
                            left: 6,
                            bottom: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                index == widget.currentSlideIndex
                                    ? '第 ${index + 1} 页 · 当前'
                                    : '第 ${index + 1} 页',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                          if (hasProblem)
                            Positioned(
                              left: 6,
                              top: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: colorScheme.tertiary,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '题',
                                  style: TextStyle(
                                    color: colorScheme.onTertiary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            right: 6,
                            top: 6,
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: selected
                                    ? colorScheme.primary
                                    : Colors.black.withValues(alpha: 0.45),
                                border: Border.all(
                                  color: Colors.white,
                                  width: 1.5,
                                ),
                              ),
                              child: selected
                                  ? Icon(
                                      Icons.check,
                                      size: 16,
                                      color: colorScheme.onPrimary,
                                    )
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        '已选 ${_selectedIndices.length}/$total 页',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      OutlinedButton.icon(
                        onPressed: _selectedIndices.isEmpty
                            ? null
                            : () => _confirm(_SlideExportMode.gallery),
                        icon: const Icon(Icons.photo_library_outlined, size: 17),
                        label: const Text('相册'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.tonalIcon(
                        onPressed: _selectedIndices.isEmpty
                            ? null
                            : () => _confirm(_SlideExportMode.zip),
                        icon: const Icon(Icons.folder_zip_outlined, size: 17),
                        label: const Text('ZIP'),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.icon(
                        onPressed: _selectedIndices.isEmpty
                            ? null
                            : () => _confirm(_SlideExportMode.pdf),
                        icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
                        label: const Text('PDF'),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
