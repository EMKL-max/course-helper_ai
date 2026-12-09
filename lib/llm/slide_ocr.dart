import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../utils/logger.dart';

class SlideOcrService {
  SlideOcrService._();

  static final SlideOcrService instance = SlideOcrService._();

  final Map<String, String> _ocrCache = {};

  String? getCachedText(String imageUrl) => _ocrCache[imageUrl];

  /// 获取 PPT 图片字节（复用 flutter_cache_manager 缓存）
  Future<Uint8List?> fetchImageBytes(String imageUrl) async {
    final url = imageUrl.trim();
    if (url.isEmpty) return null;
    try {
      final file = await DefaultCacheManager().getSingleFile(url);
      return await file.readAsBytes();
    } catch (e) {
      logger.w('获取 PPT 图片失败：$e');
      return null;
    }
  }

  /// 对指定 PPT 图片 URL 执行本地离线中英文 OCR 识别
  Future<String> recognizeFromUrl(String imageUrl) async {
    final url = imageUrl.trim();
    if (url.isEmpty) return '';

    final cached = _ocrCache[url];
    if (cached != null) return cached;

    if (!Platform.isAndroid && !Platform.isIOS) {
      return '';
    }

    TextRecognizer? recognizer;
    try {
      final file = await DefaultCacheManager().getSingleFile(url);
      final inputImage = InputImage.fromFilePath(file.path);
      recognizer = TextRecognizer(script: TextRecognitionScript.chinese);
      final recognized = await recognizer.processImage(inputImage);

      final text = _formatRecognizedText(recognized);
      if (text.isNotEmpty) {
        _ocrCache[url] = text;
      }
      return text;
    } catch (e) {
      logger.e('PPT 图片本地 OCR 识别失败：$e');
      return '';
    } finally {
      await recognizer?.close();
    }
  }

  /// 按自上而下、从左到右的阅读顺序整理识别到的文本块
  String _formatRecognizedText(RecognizedText recognized) {
    if (recognized.blocks.isEmpty) {
      return recognized.text.trim();
    }

    final blocks = List<TextBlock>.from(recognized.blocks)
      ..sort((a, b) {
        final boxA = a.boundingBox;
        final boxB = b.boundingBox;
        // 同一行容差（约半行高度）
        final lineThreshold = ((boxA.height + boxB.height) * 0.25).clamp(12.0, 40.0);
        if ((boxA.top - boxB.top).abs() > lineThreshold) {
          return boxA.top.compareTo(boxB.top);
        }
        return boxA.left.compareTo(boxB.left);
      });

    final buffer = StringBuffer();
    for (final block in blocks) {
      final t = block.text.trim();
      if (t.isNotEmpty) {
        buffer.writeln(t);
      }
    }
    return buffer.toString().trim();
  }
}
