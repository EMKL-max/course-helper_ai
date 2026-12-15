import 'package:flutter/material.dart';

import '../llm/llm_client.dart';
import '../llm/llm_config.dart';

class LlmSettingsPage extends StatefulWidget {
  const LlmSettingsPage({super.key});

  @override
  State<LlmSettingsPage> createState() => _LlmSettingsPageState();
}

class _LlmSettingsPageState extends State<LlmSettingsPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _baseUrlController;
  late final TextEditingController _apiKeyController;
  late final TextEditingController _modelController;
  late final TextEditingController _systemPromptController;

  double _temperature = LlmConfig.defaultTemperature;
  int _timeoutSeconds = LlmConfig.defaultTimeoutSeconds;
  bool _enableVision = false;
  bool _obscureApiKey = true;
  bool _isTesting = false;
  bool _isFetchingModels = false;
  bool _isSaving = false;
  String? _testMessage;
  bool _testSuccess = false;

  @override
  void initState() {
    super.initState();
    final config = LlmConfigStorage.load();
    _baseUrlController = TextEditingController(text: config.baseUrl);
    _apiKeyController = TextEditingController(text: config.apiKey);
    _modelController = TextEditingController(text: config.model);
    _systemPromptController = TextEditingController(text: config.systemPrompt);
    _temperature = config.temperature;
    _timeoutSeconds = config.timeoutSeconds;
    _enableVision = config.enableVision;
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _apiKeyController.dispose();
    _modelController.dispose();
    _systemPromptController.dispose();
    super.dispose();
  }

  LlmConfig _buildCurrentConfig() {
    return LlmConfig(
      baseUrl: _baseUrlController.text.trim(),
      apiKey: _apiKeyController.text.trim(),
      model: _modelController.text.trim(),
      systemPrompt: _systemPromptController.text.trim(),
      temperature: _temperature,
      timeoutSeconds: _timeoutSeconds,
      enableVision: _enableVision,
    );
  }

  void _applyDeepSeekPreset(String modelId) {
    setState(() {
      if (_baseUrlController.text.trim().isEmpty) {
        _baseUrlController.text = LlmConfig.defaultBaseUrl;
      }
      _modelController.text = modelId;
      if (modelId == 'deepseek-reasoner' && _timeoutSeconds < 120) {
        _timeoutSeconds = 120;
      }
    });
  }

  Future<void> _pickModelFromApi() async {
    if (_isFetchingModels) return;
    final config = _buildCurrentConfig();
    if (config.baseUrl.isEmpty || config.apiKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写 Base URL 和 API Key')),
      );
      return;
    }

    setState(() {
      _isFetchingModels = true;
    });

    try {
      final models = await LlmClient.instance.fetchAvailableModels(config);
      if (!mounted) return;
      if (models.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未获取到可用模型列表，请手动填写模型名')),
        );
        return;
      }

      final selected = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) {
          return DraggableScrollableSheet(
            initialChildSize: 0.65,
            minChildSize: 0.4,
            maxChildSize: 0.9,
            expand: false,
            builder: (context, scrollController) {
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                    child: Row(
                      children: [
                        Text(
                          '选择可用模型（共 ${models.length} 个）',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(sheetContext).pop(),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.builder(
                      controller: scrollController,
                      itemCount: models.length,
                      itemBuilder: (context, index) {
                        final id = models[index];
                        final isCurrent = id == _modelController.text.trim();
                        return ListTile(
                          title: Text(id),
                          trailing: isCurrent
                              ? Icon(
                                  Icons.check,
                                  color: Theme.of(context).colorScheme.primary,
                                )
                              : null,
                          onTap: () => Navigator.of(sheetContext).pop(id),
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

      if (selected != null && mounted) {
        setState(() {
          _modelController.text = selected;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isFetchingModels = false;
        });
      }
    }
  }

  Future<void> _testConnection() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isTesting = true;
      _testMessage = null;
      _testSuccess = false;
    });

    try {
      final reply = await LlmClient.instance.testConnection(_buildCurrentConfig());
      if (!mounted) return;
      setState(() {
        _testSuccess = true;
        _testMessage = '连接成功，模型回复：$reply';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testSuccess = false;
        _testMessage = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _isTesting = false;
        });
      }
    }
  }

  Future<void> _saveSettings() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isSaving = true;
    });

    try {
      await LlmConfigStorage.save(_buildCurrentConfig());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('大模型配置已保存')),
      );
      Navigator.pop(context, true);
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final currentModel = _modelController.text.trim();
    final isReasoner = currentModel.toLowerCase().contains('reasoner');

    return Scaffold(
      appBar: AppBar(
        title: const Text('大模型设置'),
        backgroundColor: colorScheme.primary,
        foregroundColor: Colors.white,
        actions: [
          TextButton(
            onPressed: _isSaving ? null : _saveSettings,
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: const Text('保存'),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              color: colorScheme.secondaryContainer.withValues(alpha: 0.45),
              elevation: 0,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.auto_awesome, color: colorScheme.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '默认适配 DeepSeek 官方接口（OpenAI 兼容协议），用于雨课堂 PPT 讲解与课堂答题解析。'
                        '你也可以修改 Base URL 接入其他兼容 OpenAI 协议的模型服务。',
                        style: TextStyle(
                          fontSize: 13,
                          color: colorScheme.onSecondaryContainer,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _baseUrlController,
              decoration: InputDecoration(
                labelText: 'Base URL',
                hintText: LlmConfig.defaultBaseUrl,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: '恢复 DeepSeek 默认地址',
                  icon: const Icon(Icons.restore),
                  onPressed: () {
                    _baseUrlController.text = LlmConfig.defaultBaseUrl;
                  },
                ),
              ),
              keyboardType: TextInputType.url,
              validator: (value) {
                final text = value?.trim() ?? '';
                if (text.isEmpty) {
                  return '请输入 Base URL';
                }
                if (!text.startsWith('http://') && !text.startsWith('https://')) {
                  return 'Base URL 需以 http:// 或 https:// 开头';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _apiKeyController,
              obscureText: _obscureApiKey,
              decoration: InputDecoration(
                labelText: 'API Key',
                hintText: 'sk-...',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _obscureApiKey ? '显示' : '隐藏',
                  icon: Icon(
                    _obscureApiKey ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () {
                    setState(() {
                      _obscureApiKey = !_obscureApiKey;
                    });
                  },
                ),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return '请输入 API Key';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _modelController,
              decoration: InputDecoration(
                labelText: '模型名称',
                hintText: LlmConfig.defaultModel,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: '拉取当前 Key 可用模型列表',
                  icon: _isFetchingModels
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.list_alt),
                  onPressed: _isFetchingModels ? null : _pickModelFromApi,
                ),
              ),
              onChanged: (_) => setState(() {}),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return '请输入模型名称';
                }
                return null;
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: LlmConfig.deepSeekPresets.map((preset) {
                final selected = currentModel == preset.id;
                return ChoiceChip(
                  label: Text(preset.label),
                  selected: selected,
                  onSelected: (_) => _applyDeepSeekPreset(preset.id),
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            Text(
              isReasoner
                  ? 'deepseek-reasoner 支持深度思考过程，建议超时时间设为 120 秒。'
                  : 'deepseek-chat 响应更快，适合课堂实时讲解与题目解析。',
              style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Text(
                  '采样温度 (Temperature): ${_temperature.toStringAsFixed(1)}',
                  style: const TextStyle(fontSize: 14),
                ),
                const Spacer(),
                if (isReasoner)
                  Text(
                    '推理模型自动忽略',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            Slider(
              value: _temperature,
              min: 0.0,
              max: 1.5,
              divisions: 15,
              label: _temperature.toStringAsFixed(1),
              onChanged: isReasoner
                  ? null
                  : (value) {
                      setState(() {
                        _temperature = value;
                      });
                    },
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<int>(
              initialValue: const [30, 60, 120, 180].contains(_timeoutSeconds)
                  ? _timeoutSeconds
                  : 60,
              decoration: const InputDecoration(
                labelText: '请求超时时间',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 30, child: Text('30 秒')),
                DropdownMenuItem(value: 60, child: Text('60 秒（推荐）')),
                DropdownMenuItem(value: 120, child: Text('120 秒（推理模型推荐）')),
                DropdownMenuItem(value: 180, child: Text('180 秒')),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() {
                    _timeoutSeconds = value;
                  });
                }
              },
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('向视觉模型发送 PPT 原图（多模态）'),
              subtitle: const Text(
                'DeepSeek 官方模型不支持图片，请保持关闭（已内置本地离线 OCR 自动识别 PPT 题目文字）。'
                '若切换为 Qwen-VL / GPT-4o / Gemini 等视觉模型可开启。',
                style: TextStyle(fontSize: 12),
              ),
              value: _enableVision,
              onChanged: (value) {
                setState(() {
                  _enableVision = value;
                });
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _systemPromptController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: '自定义系统提示词（可选）',
                hintText: '留空将使用内置课程助教提示词',
                border: OutlineInputBorder(),
              ),
            ),
            if (_testMessage != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _testSuccess
                      ? colorScheme.primaryContainer
                      : colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      _testSuccess ? Icons.check_circle : Icons.error_outline,
                      size: 20,
                      color: _testSuccess
                          ? colorScheme.onPrimaryContainer
                          : colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SelectableText(
                        _testMessage!,
                        style: TextStyle(
                          fontSize: 13,
                          color: _testSuccess
                              ? colorScheme.onPrimaryContainer
                              : colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isTesting ? null : _testConnection,
                    icon: _isTesting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.network_check),
                    label: Text(_isTesting ? '测试中...' : '测试连接'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _isSaving ? null : _saveSettings,
                    icon: const Icon(Icons.save),
                    label: const Text('保存配置'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
