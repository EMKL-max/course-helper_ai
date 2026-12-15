import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../models/presentation.dart';
import '../utils/logger.dart';
import 'llm_config.dart';

class LlmException implements Exception {
  final String message;

  const LlmException(this.message);

  @override
  String toString() => message;
}

class LlmResponse {
  final String content;
  final String? reasoningContent;

  const LlmResponse({
    required this.content,
    this.reasoningContent,
  });
}

class ProblemAnalysisResult {
  final String analysis;
  final String? reasoningContent;
  final List<String> suggestedOptions;
  final List<String> suggestedBlanks;
  final String? suggestedText;

  const ProblemAnalysisResult({
    required this.analysis,
    this.reasoningContent,
    this.suggestedOptions = const [],
    this.suggestedBlanks = const [],
    this.suggestedText,
  });

  bool get hasSuggestion =>
      suggestedOptions.isNotEmpty ||
      suggestedBlanks.any((e) => e.trim().isNotEmpty) ||
      (suggestedText != null && suggestedText!.trim().isNotEmpty);

  String get suggestionSummary {
    if (suggestedOptions.isNotEmpty) {
      return suggestedOptions.join(', ');
    }
    if (suggestedBlanks.isNotEmpty) {
      return suggestedBlanks
          .asMap()
          .entries
          .map((e) => '空${e.key + 1}: ${e.value}')
          .join('；');
    }
    if (suggestedText != null && suggestedText!.trim().isNotEmpty) {
      final text = suggestedText!.trim();
      return text.length > 60 ? '${text.substring(0, 60)}...' : text;
    }
    return '';
  }
}

class LlmClient {
  LlmClient._();

  static final LlmClient instance = LlmClient._();

  Dio _buildDio(LlmConfig config) {
    final timeout = Duration(seconds: config.timeoutSeconds);
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: timeout,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${config.apiKey.trim()}',
        },
      ),
    );
  }

  Future<LlmResponse> chat({
    required List<Map<String, dynamic>> messages,
    LlmConfig? configOverride,
    CancelToken? cancelToken,
  }) async {
    final config = configOverride ?? LlmConfigStorage.load();
    if (!config.isConfigured) {
      throw const LlmException('请先在“大模型设置”中配置 API Key 和模型');
    }

    final payload = <String, dynamic>{
      'model': config.model.trim(),
      'messages': messages,
      'stream': false,
    };

    // DeepSeek 推理模型不支持/忽略 temperature，仅对普通模型传递
    if (!config.isReasonerModel) {
      payload['temperature'] = config.temperature;
    }

    final dio = _buildDio(config);
    try {
      final response = await dio.post(
        config.chatCompletionsUrl,
        data: payload,
        cancelToken: cancelToken,
      );

      final data = response.data;
      if (data is! Map<String, dynamic>) {
        throw const LlmException('接口返回格式异常');
      }

      final choices = data['choices'];
      if (choices is! List || choices.isEmpty) {
        throw const LlmException('模型未返回有效结果');
      }

      final first = choices.first;
      final message = first is Map<String, dynamic> ? first['message'] : null;
      if (message is! Map<String, dynamic>) {
        throw const LlmException('模型响应缺少 message 字段');
      }

      final content = (message['content'] ?? '').toString().trim();
      final reasoningRaw = message['reasoning_content'];
      final reasoning = reasoningRaw == null
          ? null
          : reasoningRaw.toString().trim();

      if (content.isEmpty && (reasoning == null || reasoning.isEmpty)) {
        throw const LlmException('模型返回内容为空');
      }

      return LlmResponse(
        content: content,
        reasoningContent: reasoning?.isNotEmpty == true ? reasoning : null,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        throw const LlmException('已取消请求');
      }
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        throw LlmException('请求超时（${config.timeoutSeconds}秒），可在大模型设置中调大超时时间');
      }
      final statusCode = e.response?.statusCode;
      final serverMessage = _extractErrorMessage(e.response?.data);
      if (statusCode == 401) {
        throw const LlmException('API Key 无效或未授权（HTTP 401）');
      }
      if (statusCode == 402) {
        throw const LlmException('账户余额不足（HTTP 402），请检查 DeepSeek 账户余额');
      }
      if (statusCode == 404) {
        final detail = serverMessage != null ? '：$serverMessage' : '';
        throw LlmException('接口地址或模型名称不存在（HTTP 404）$detail');
      }
      if (statusCode == 429) {
        throw const LlmException('请求过于频繁或触发限流（HTTP 429），请稍后重试');
      }
      if (statusCode != null) {
        final detail = serverMessage != null ? '：$serverMessage' : '';
        throw LlmException('请求失败（HTTP $statusCode）$detail');
      }
      logger.e('LLM 请求异常', error: e);
      throw LlmException('网络请求失败：${e.message ?? e.toString()}');
    } finally {
      dio.close();
    }
  }

  Future<String> testConnection(LlmConfig config) async {
    final response = await chat(
      configOverride: config,
      messages: const [
        {'role': 'user', 'content': '请仅回复 OK'},
      ],
    );
    return response.content.isNotEmpty ? response.content : 'OK';
  }

  Future<List<String>> fetchAvailableModels(LlmConfig config) async {
    if (config.baseUrl.trim().isEmpty || config.apiKey.trim().isEmpty) {
      throw const LlmException('请先填写 Base URL 和 API Key');
    }

    var base = config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.endsWith('/chat/completions')) {
      base = base.substring(0, base.length - '/chat/completions'.length);
    }
    final modelsUrl = '$base/models';

    final dio = _buildDio(config);
    try {
      final response = await dio.get(modelsUrl);
      final data = response.data;
      final List<String> ids = [];

      if (data is Map<String, dynamic>) {
        final list = data['data'] ?? data['models'];
        if (list is List) {
          for (final item in list) {
            if (item is Map) {
              final rawId = (item['id'] ?? item['name'] ?? '').toString().trim();
              if (rawId.isEmpty) continue;
              final normalized = rawId.startsWith('models/')
                  ? rawId.substring('models/'.length)
                  : rawId;
              if (!ids.contains(normalized)) {
                ids.add(normalized);
              }
            } else if (item is String && item.trim().isNotEmpty) {
              ids.add(item.trim());
            }
          }
        }
      }
      ids.sort();
      return ids;
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      final msg = _extractErrorMessage(e.response?.data);
      final detail = msg != null ? '：$msg' : '';
      throw LlmException(
        statusCode != null
            ? '拉取模型列表失败（HTTP $statusCode）$detail'
            : '拉取模型列表失败：${e.message ?? e.toString()}',
      );
    } finally {
      dio.close();
    }
  }

  static String detectImageMimeType(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    return 'image/jpeg';
  }

  Map<String, dynamic> _buildUserMessage(
    String text, {
    Uint8List? imageBytes,
    required bool enableVision,
  }) {
    if (enableVision && imageBytes != null && imageBytes.isNotEmpty) {
      final base64Image = base64Encode(imageBytes);
      final mime = detectImageMimeType(imageBytes);
      return {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': text},
          {
            'type': 'image_url',
            'image_url': {'url': 'data:$mime;base64,$base64Image'},
          },
        ],
      };
    }
    return {'role': 'user', 'content': text};
  }

  Future<LlmResponse> explainSlide({
    required String presentationTitle,
    required int slideIndex,
    required int totalSlides,
    required String slideText,
    String? slideOcrText,
    String? slideNote,
    String? surroundingContext,
    String? customQuestion,
    Uint8List? slideImageBytes,
    CancelToken? cancelToken,
  }) async {
    final config = LlmConfigStorage.load();
    final systemPrompt = config.systemPrompt.trim().isNotEmpty
        ? config.systemPrompt.trim()
        : '你是一位耐心、专业的大学课程助教。请根据雨课堂 PPT 的内容，用清晰简洁的中文帮助学生理解核心知识点、梳理结构，并在需要时给出通俗例子。';

    final buffer = StringBuffer()
      ..writeln('课件名称：$presentationTitle')
      ..writeln('当前页码：第 $slideIndex / $totalSlides 页');

    if (slideText.trim().isNotEmpty) {
      buffer
        ..writeln('\n【当前页 PPT 文本】')
        ..writeln(slideText.trim());
    }

    if (slideOcrText != null && slideOcrText.trim().isNotEmpty) {
      buffer
        ..writeln('\n【当前页 PPT 图片 OCR 识别文本】')
        ..writeln(slideOcrText.trim());
    }

    if (slideText.trim().isEmpty &&
        (slideOcrText == null || slideOcrText.trim().isEmpty) &&
        !(config.enableVision && slideImageBytes != null && slideImageBytes.isNotEmpty)) {
      buffer.writeln('\n【当前页 PPT 文本】\n（未提取到文字，可能是纯图片或公式页）');
    }

    if (slideNote != null && slideNote.trim().isNotEmpty) {
      buffer
        ..writeln('\n【讲师备注】')
        ..writeln(slideNote.trim());
    }

    if (surroundingContext != null && surroundingContext.trim().isNotEmpty) {
      buffer
        ..writeln('\n【相邻页上下文】')
        ..writeln(surroundingContext.trim());
    }

    final question = customQuestion?.trim();
    if (question != null && question.isNotEmpty) {
      buffer
        ..writeln('\n【学生提问】')
        ..writeln(question);
    } else {
      buffer.writeln(
        '\n请对当前页 PPT 进行讲解：\n'
        '1. 用 2-4 条要点概括本页核心概念；\n'
        '2. 解释关键术语或容易混淆的地方；\n'
        '3. 如有公式、定义或结论，说明其应用场景或记忆要点。',
      );
    }

    return chat(
      messages: [
        {'role': 'system', 'content': systemPrompt},
        _buildUserMessage(
          buffer.toString(),
          imageBytes: slideImageBytes,
          enableVision: config.enableVision,
        ),
      ],
      cancelToken: cancelToken,
    );
  }

  Future<ProblemAnalysisResult> analyzeProblem({
    required Problem problem,
    required String presentationTitle,
    String? slideText,
    String? slideOcrText,
    String? userSupplement,
    String? surroundingContext,
    Uint8List? slideImageBytes,
    CancelToken? cancelToken,
  }) async {
    final config = LlmConfigStorage.load();
    final typeLabel = _safeProblemTypeLabel(problem.problemType);

    final baseSystemPrompt =
        '你是一位专业的大学课程助教，负责帮助学生理解雨课堂课堂题目并给出解题解析与参考答案建议。\n'
        '注意：雨课堂的题干经常直接写在 PPT 页面图片上，若【接口题干】为空或只有简短标题，请务必综合【PPT 文本】、【PPT 图片 OCR 识别文本】（以及附图，如有）来完整还原题干与选项后再作答。\n'
        '请严格按以下 JSON 格式回复（不要输出多余的 Markdown 包裹之外的说明，确保 JSON 可解析）：\n'
        '{\n'
        '  "analysis": "清晰的解题思路与各选项/要点分析（中文）",\n'
        '  "suggestedOptions": ["仅在单选/多选/判断/投票题中填写选项字母，如 A 或 A, C；其他题型留空数组 []"],\n'
        '  "suggestedBlanks": ["仅在填空题中按空顺序填写每个空的答案；其他题型留空数组 []"],\n'
        '  "suggestedText": "仅在主观题中填写可直接填入答题框的精炼作答内容；其他题型填 null"\n'
        '}';

    final systemPrompt = config.systemPrompt.trim().isNotEmpty
        ? '${config.systemPrompt.trim()}\n\n$baseSystemPrompt'
        : baseSystemPrompt;

    final userBuffer = StringBuffer()
      ..writeln('课件名称：$presentationTitle')
      ..writeln('题型：$typeLabel');

    if (problem.problemType == 3 &&
        problem.pollingCount != null &&
        problem.pollingCount! > 0) {
      userBuffer.writeln('最多可选：${problem.pollingCount} 项');
    }

    userBuffer
      ..writeln('\n【接口题干】')
      ..writeln(
        problem.body.trim().isNotEmpty
            ? problem.body.trim()
            : '（接口未返回题干文字，请从下方 PPT 文本 / OCR 识别文本中读取完整题干）',
      );

    final options = problem.options;
    if (options != null && options.isNotEmpty) {
      userBuffer.writeln('\n【选项】');
      for (final option in options) {
        final valueText = option.value.trim();
        userBuffer.writeln(
          valueText.isNotEmpty
              ? '${option.key}. $valueText'
              : '${option.key}. （选项内容见下方 PPT 文本/图片）',
        );
      }
    }

    if (problem.problemType == 4) {
      final blankCount = problem.blanks.isEmpty ? 1 : problem.blanks.length;
      userBuffer.writeln('\n【填空数量】共 $blankCount 个空，请在 suggestedBlanks 中按顺序给出 $blankCount 个答案。');
    }

    if (slideText != null && slideText.trim().isNotEmpty) {
      userBuffer
        ..writeln('\n【当前页 PPT 文本】')
        ..writeln(slideText.trim());
    }

    if (slideOcrText != null && slideOcrText.trim().isNotEmpty) {
      userBuffer
        ..writeln('\n【当前页 PPT 图片 OCR 识别文本】')
        ..writeln(slideOcrText.trim());
    }

    if (userSupplement != null && userSupplement.trim().isNotEmpty) {
      userBuffer
        ..writeln('\n【学生补充的题干/说明】')
        ..writeln(userSupplement.trim());
    }

    if (surroundingContext != null && surroundingContext.trim().isNotEmpty) {
      userBuffer
        ..writeln('\n【相邻页上下文】')
        ..writeln(surroundingContext.trim());
    }

    final response = await chat(
      messages: [
        {'role': 'system', 'content': systemPrompt},
        _buildUserMessage(
          userBuffer.toString(),
          imageBytes: slideImageBytes,
          enableVision: config.enableVision,
        ),
      ],
      cancelToken: cancelToken,
    );

    return _parseProblemAnalysis(problem, response);
  }

  /// 学习通随堂练习题目 AI 解析
  Future<ProblemAnalysisResult> analyzeChaoXingQuiz({
    required String typeName,
    required int quizType,
    required String stemText,
    List<Map<String, String>> options = const [],
    int blankCount = 0,
    CancelToken? cancelToken,
  }) async {
    final config = LlmConfigStorage.load();
    final baseSystemPrompt =
        '你是一位专业的大学课程助教，负责帮助学生理解学习通随堂练习题目并给出解题解析与参考答案建议。\n'
        '请严格按以下 JSON 格式回复（不要输出多余的 Markdown 包裹之外的说明，确保 JSON 可解析）：\n'
        '{\n'
        '  "analysis": "清晰的解题思路与各选项/要点分析（中文）",\n'
        '  "suggestedOptions": ["仅在单选/多选/判断题中填写选项标识（如 A、B 或题目给定的 key）；其他题型留空数组 []"],\n'
        '  "suggestedBlanks": ["仅在填空题中按空顺序填写每个空的答案；其他题型留空数组 []"],\n'
        '  "suggestedText": "仅在简答/论述/名词解释/计算/口语等主观题中填写可直接填入答题框的精炼作答内容；其他题型填 null"\n'
        '}';

    final systemPrompt = config.systemPrompt.trim().isNotEmpty
        ? '${config.systemPrompt.trim()}\n\n$baseSystemPrompt'
        : baseSystemPrompt;

    final userBuffer = StringBuffer()
      ..writeln('平台：学习通随堂练习')
      ..writeln('题型：$typeName')
      ..writeln('\n【题干】')
      ..writeln(stemText.trim().isNotEmpty ? stemText.trim() : '（题干为空）');

    if (options.isNotEmpty) {
      userBuffer.writeln('\n【选项】');
      for (final opt in options) {
        final key = opt['key'] ?? '';
        final label = opt['label'] ?? key;
        final content = opt['content'] ?? '';
        if (label != key) {
          userBuffer.writeln('$key（$label）. $content');
        } else {
          userBuffer.writeln('$key. $content');
        }
      }
    }

    if (quizType == 2 && blankCount > 0) {
      userBuffer.writeln('\n【填空数量】共 $blankCount 个空，请在 suggestedBlanks 中按顺序给出 $blankCount 个答案。');
    }

    final response = await chat(
      messages: [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': userBuffer.toString()},
      ],
      cancelToken: cancelToken,
    );

    final decoded = _tryDecodeJsonObject(response.content);
    if (decoded == null) {
      return ProblemAnalysisResult(
        analysis: response.content,
        reasoningContent: response.reasoningContent,
      );
    }

    final analysis = (decoded['analysis'] ?? response.content).toString().trim();

    // 映射选项 key 与 label 到真实 option['name']
    final keyLookup = <String, String>{};
    for (final opt in options) {
      final k = (opt['key'] ?? '').trim();
      final l = (opt['label'] ?? '').trim();
      if (k.isNotEmpty) {
        keyLookup[k.toUpperCase()] = k;
        if (l.isNotEmpty) {
          keyLookup[l.toUpperCase()] = k;
        }
      }
    }

    final List<String> suggestedOptions = [];
    final isChoiceType = quizType == 0 || quizType == 1 || quizType == 3 || quizType == 16;
    if (isChoiceType && decoded['suggestedOptions'] is List && keyLookup.isNotEmpty) {
      for (final item in decoded['suggestedOptions'] as List) {
        final norm = item.toString().trim().toUpperCase();
        final matched = keyLookup[norm];
        if (matched != null && !suggestedOptions.contains(matched)) {
          suggestedOptions.add(matched);
        }
      }
    }

    List<String> finalOptions = suggestedOptions;
    if ((quizType == 0 || quizType == 3 || quizType == 16) && finalOptions.length > 1) {
      finalOptions = [finalOptions.first];
    }

    final List<String> suggestedBlanks = [];
    if (quizType == 2 && decoded['suggestedBlanks'] is List) {
      for (final item in decoded['suggestedBlanks'] as List) {
        suggestedBlanks.add(item.toString().trim());
      }
    }

    String? suggestedText;
    final isSubjective = quizType == 4 ||
        quizType == 5 ||
        quizType == 6 ||
        quizType == 7 ||
        quizType == 18;
    if (isSubjective && decoded['suggestedText'] != null) {
      final text = decoded['suggestedText'].toString().trim();
      if (text.isNotEmpty && text.toLowerCase() != 'null') {
        suggestedText = text;
      }
    }

    return ProblemAnalysisResult(
      analysis: analysis.isNotEmpty ? analysis : response.content,
      reasoningContent: response.reasoningContent,
      suggestedOptions: finalOptions,
      suggestedBlanks: suggestedBlanks,
      suggestedText: suggestedText,
    );
  }

  /// 学习通主题讨论 AI 辅助生成回复草稿
  Future<LlmResponse> draftTopicDiscussionReply({
    required String title,
    required String content,
    List<String> sampleReplies = const [],
    String? styleHint,
    CancelToken? cancelToken,
  }) async {
    final config = LlmConfigStorage.load();
    final systemPrompt = config.systemPrompt.trim().isNotEmpty
        ? config.systemPrompt.trim()
        : '你是一位大学生课程助手，请根据主题讨论的内容起草一段自然、真诚、条理清晰的中文课堂讨论回复。直接输出可直接发送的回复正文，不要加“以下是回复”之类的开场白或引号。';

    final buffer = StringBuffer()
      ..writeln('【讨论主题】')
      ..writeln(title.trim().isNotEmpty ? title.trim() : '（无标题）')
      ..writeln('\n【主题内容】')
      ..writeln(content.trim().isNotEmpty ? content.trim() : '（无详细正文）');

    if (sampleReplies.isNotEmpty) {
      buffer.writeln('\n【同学参考回复（仅供了解讨论语境，请写出有自己视角的新回复，不要照抄）】');
      for (final r in sampleReplies.take(4)) {
        final clipped = r.length > 150 ? '${r.substring(0, 150)}...' : r;
        buffer.writeln('- $clipped');
      }
    }

    final style = styleHint?.trim();
    if (style != null && style.isNotEmpty) {
      buffer.writeln('\n【写作要求】$style');
    } else {
      buffer.writeln('\n【写作要求】语言自然像真实学生发言，观点明确，字数控制在 80～180 字左右。');
    }

    return chat(
      messages: [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': buffer.toString()},
      ],
      cancelToken: cancelToken,
    );
  }

  ProblemAnalysisResult _parseProblemAnalysis(
    Problem problem,
    LlmResponse response,
  ) {
    final decoded = _tryDecodeJsonObject(response.content);
    if (decoded == null) {
      return ProblemAnalysisResult(
        analysis: response.content,
        reasoningContent: response.reasoningContent,
      );
    }

    final analysis = (decoded['analysis'] ?? response.content).toString().trim();

    // 规范化选项建议
    final validOptionMap = <String, String>{};
    for (final opt in problem.options ?? const <ProblemOption>[]) {
      validOptionMap[opt.key.trim().toUpperCase()] = opt.key;
    }

    final rawOptions = decoded['suggestedOptions'];
    final List<String> suggestedOptions = [];
    if (rawOptions is List && validOptionMap.isNotEmpty) {
      for (final item in rawOptions) {
        final normalized = item.toString().trim().toUpperCase();
        final matched = validOptionMap[normalized];
        if (matched != null && !suggestedOptions.contains(matched)) {
          suggestedOptions.add(matched);
        }
      }
    }

    List<String> finalOptions = suggestedOptions;
    if (problem.problemType == 1 || problem.problemType == 6) {
      if (finalOptions.length > 1) {
        finalOptions = [finalOptions.first];
      }
    } else if (problem.problemType == 3 &&
        problem.pollingCount != null &&
        problem.pollingCount! > 0 &&
        finalOptions.length > problem.pollingCount!) {
      finalOptions = finalOptions.sublist(0, problem.pollingCount!);
    } else if (problem.problemType != 1 &&
        problem.problemType != 2 &&
        problem.problemType != 3 &&
        problem.problemType != 6) {
      finalOptions = const [];
    }

    // 规范化填空建议
    final List<String> suggestedBlanks = [];
    if (problem.problemType == 4 && decoded['suggestedBlanks'] is List) {
      for (final item in decoded['suggestedBlanks'] as List) {
        suggestedBlanks.add(item.toString().trim());
      }
    }

    // 规范化主观题建议
    String? suggestedText;
    if (problem.problemType == 5 && decoded['suggestedText'] != null) {
      final text = decoded['suggestedText'].toString().trim();
      if (text.isNotEmpty && text.toLowerCase() != 'null') {
        suggestedText = text;
      }
    }

    return ProblemAnalysisResult(
      analysis: analysis.isNotEmpty ? analysis : response.content,
      reasoningContent: response.reasoningContent,
      suggestedOptions: finalOptions,
      suggestedBlanks: suggestedBlanks,
      suggestedText: suggestedText,
    );
  }

  Map<String, dynamic>? _tryDecodeJsonObject(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // 1. 直接解析
    try {
      final parsed = jsonDecode(trimmed);
      if (parsed is Map<String, dynamic>) return parsed;
    } catch (_) {}

    // 2. 提取 ```json ... ``` 或 ``` ... ``` 代码块
    final fenceMatch = RegExp(
      r'```(?:json)?\s*([\s\S]*?)\s*```',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (fenceMatch != null) {
      final inside = fenceMatch.group(1)?.trim();
      if (inside != null && inside.isNotEmpty) {
        try {
          final parsed = jsonDecode(inside);
          if (parsed is Map<String, dynamic>) return parsed;
        } catch (_) {}
      }
    }

    // 3. 尝试截取首尾大括号
    final start = trimmed.indexOf('{');
    final end = trimmed.lastIndexOf('}');
    if (start != -1 && end > start) {
      try {
        final parsed = jsonDecode(trimmed.substring(start, end + 1));
        if (parsed is Map<String, dynamic>) return parsed;
      } catch (_) {}
    }

    return null;
  }

  String _safeProblemTypeLabel(int type) {
    try {
      return ProblemType.fromId(type).label;
    } catch (_) {
      return '题目';
    }
  }

  String? _extractErrorMessage(dynamic data) {
    if (data is Map<String, dynamic>) {
      final error = data['error'];
      if (error is Map<String, dynamic> && error['message'] != null) {
        return error['message'].toString();
      }
      if (data['message'] != null) {
        return data['message'].toString();
      }
    } else if (data is String && data.trim().isNotEmpty) {
      return data.trim();
    }
    return null;
  }
}
