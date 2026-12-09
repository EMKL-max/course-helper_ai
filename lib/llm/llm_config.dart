import 'dart:convert';

import '../utils/storage.dart';

class LlmModelPreset {
  final String id;
  final String label;
  final String description;

  const LlmModelPreset({
    required this.id,
    required this.label,
    required this.description,
  });
}

class LlmConfig {
  static const String defaultBaseUrl = 'https://api.deepseek.com/v1';
  static const String defaultModel = 'deepseek-chat';
  static const double defaultTemperature = 0.3;
  static const int defaultTimeoutSeconds = 60;

  static const List<LlmModelPreset> deepSeekPresets = [
    LlmModelPreset(
      id: 'deepseek-chat',
      label: 'deepseek-chat',
      description: '通用对话模型，响应快，适合日常讲解与答题解析',
    ),
    LlmModelPreset(
      id: 'deepseek-reasoner',
      label: 'deepseek-reasoner',
      description: '深度推理模型，带思考过程，适合复杂计算与难题',
    ),
  ];

  final String baseUrl;
  final String apiKey;
  final String model;
  final String systemPrompt;
  final double temperature;
  final int timeoutSeconds;
  final bool enableVision;

  const LlmConfig({
    this.baseUrl = defaultBaseUrl,
    this.apiKey = '',
    this.model = defaultModel,
    this.systemPrompt = '',
    this.temperature = defaultTemperature,
    this.timeoutSeconds = defaultTimeoutSeconds,
    this.enableVision = false,
  });

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty &&
      model.trim().isNotEmpty;

  bool get isReasonerModel => model.trim().toLowerCase().contains('reasoner');

  String get chatCompletionsUrl {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.endsWith('/chat/completions')) {
      return trimmed;
    }
    return '$trimmed/chat/completions';
  }

  LlmConfig copyWith({
    String? baseUrl,
    String? apiKey,
    String? model,
    String? systemPrompt,
    double? temperature,
    int? timeoutSeconds,
    bool? enableVision,
  }) {
    return LlmConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
      systemPrompt: systemPrompt ?? this.systemPrompt,
      temperature: temperature ?? this.temperature,
      timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
      enableVision: enableVision ?? this.enableVision,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'baseUrl': baseUrl,
      'apiKey': apiKey,
      'model': model,
      'systemPrompt': systemPrompt,
      'temperature': temperature,
      'timeoutSeconds': timeoutSeconds,
      'enableVision': enableVision,
    };
  }

  factory LlmConfig.fromJson(Map<String, dynamic> json) {
    final rawTemp = json['temperature'];
    final double temp = rawTemp is num
        ? rawTemp.clamp(0.0, 2.0).toDouble()
        : defaultTemperature;
    final rawTimeout = json['timeoutSeconds'];
    final int timeout = rawTimeout is num
        ? rawTimeout.clamp(10, 300).toInt()
        : defaultTimeoutSeconds;

    return LlmConfig(
      baseUrl: (json['baseUrl'] as String?)?.trim().isNotEmpty == true
          ? (json['baseUrl'] as String).trim()
          : defaultBaseUrl,
      apiKey: (json['apiKey'] as String?) ?? '',
      model: (json['model'] as String?)?.trim().isNotEmpty == true
          ? (json['model'] as String).trim()
          : defaultModel,
      systemPrompt: (json['systemPrompt'] as String?) ?? '',
      temperature: temp,
      timeoutSeconds: timeout,
      enableVision: json['enableVision'] == true,
    );
  }
}

class LlmConfigStorage {
  static const _storageKey = 'llm_api_config';

  static LlmConfig load() {
    final raw = StorageManager.prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) {
      return const LlmConfig();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return LlmConfig.fromJson(decoded);
      }
    } catch (_) {
      // 配置损坏时回退默认配置
    }
    return const LlmConfig();
  }

  static Future<void> save(LlmConfig config) async {
    await StorageManager.prefs.setString(
      _storageKey,
      jsonEncode(config.toJson()),
    );
  }

  static Future<void> clear() async {
    await StorageManager.prefs.remove(_storageKey);
  }
}
