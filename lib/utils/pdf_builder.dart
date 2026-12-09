import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';
import 'dart:ui' as ui;

class _PreparedPdfImage {
  final int width;
  final int height;
  final Uint8List data;
  final bool isJpeg;

  const _PreparedPdfImage({
    required this.width,
    required this.height,
    required this.data,
    required this.isJpeg,
  });
}

/// 零外部依赖的纯 Dart PDF 图片合集构建器。
/// - 标准 Baseline RGB JPEG 直接无损嵌入（/DCTDecode，体积小、速度快）
/// - PNG / WebP / 渐进式 JPEG 自动经 dart:ui 解码并用 /FlateDecode 嵌入
class PdfBuilder {
  static Future<Uint8List> buildFromImages(List<Uint8List> rawImages) async {
    final prepared = <_PreparedPdfImage>[];
    for (final bytes in rawImages) {
      final item = await _prepareImage(bytes);
      if (item != null && item.width > 0 && item.height > 0) {
        prepared.add(item);
      }
    }

    if (prepared.isEmpty) {
      throw StateError('没有可用于生成 PDF 的有效图片');
    }

    return _assemblePdf(prepared);
  }

  static Future<_PreparedPdfImage?> _prepareImage(Uint8List bytes) async {
    if (bytes.length < 4) return null;

    // 尝试直接嵌入 Baseline RGB JPEG（零重编码）
    final jpegSize = _tryParseBaselineRgbJpeg(bytes);
    if (jpegSize != null) {
      return _PreparedPdfImage(
        width: jpegSize.$1,
        height: jpegSize.$2,
        data: bytes,
        isJpeg: true,
      );
    }

    // 回退：通过 Flutter 内置解码器转为 RGB + Zlib（兼容 PNG / WebP / 渐进式 JPEG）
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      image = frame.image;
      final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) return null;

      final rgba = byteData.buffer.asUint8List();
      final pixelCount = image.width * image.height;
      final rgb = Uint8List(pixelCount * 3);

      for (int i = 0, j = 0; i + 3 < rgba.length && j + 2 < rgb.length; i += 4, j += 3) {
        final a = rgba[i + 3];
        if (a == 255) {
          rgb[j] = rgba[i];
          rgb[j + 1] = rgba[i + 1];
          rgb[j + 2] = rgba[i + 2];
        } else {
          final inv = 255 - a;
          rgb[j] = (rgba[i] * a + 255 * inv) ~/ 255;
          rgb[j + 1] = (rgba[i + 1] * a + 255 * inv) ~/ 255;
          rgb[j + 2] = (rgba[i + 2] * a + 255 * inv) ~/ 255;
        }
      }

      final compressed = Uint8List.fromList(ZLibCodec().encode(rgb));
      return _PreparedPdfImage(
        width: image.width,
        height: image.height,
        data: compressed,
        isJpeg: false,
      );
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  /// 解析 Baseline (SOF0) 8-bit 3通道 RGB JPEG 尺寸；非此格式返回 null 走解码回退
  static (int, int)? _tryParseBaselineRgbJpeg(Uint8List bytes) {
    if (bytes.length < 12 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
      return null;
    }

    int offset = 2;
    while (offset + 3 < bytes.length) {
      while (offset < bytes.length && bytes[offset] != 0xFF) {
        offset++;
      }
      while (offset < bytes.length && bytes[offset] == 0xFF) {
        offset++;
      }
      if (offset >= bytes.length) break;

      final marker = bytes[offset++];
      // 独立标记无长度字段
      if (marker == 0xD8 || marker == 0xD9 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        continue;
      }
      if (offset + 1 >= bytes.length) break;
      final segLength = (bytes[offset] << 8) | bytes[offset + 1];
      if (segLength < 2 || offset + segLength > bytes.length) break;

      if (marker == 0xC0) {
        // SOF0: precision(1), height(2), width(2), components(1)
        if (segLength >= 8) {
          final precision = bytes[offset + 2];
          final height = (bytes[offset + 3] << 8) | bytes[offset + 4];
          final width = (bytes[offset + 5] << 8) | bytes[offset + 6];
          final components = bytes[offset + 7];
          if (precision == 8 && components == 3 && width > 0 && height > 0) {
            return (width, height);
          }
        }
        return null;
      }
      // 渐进式或其他 SOF 格式交由解码回退处理以保证最大阅读器兼容性
      if (marker == 0xC2 || marker == 0xC1 || marker == 0xC3) {
        return null;
      }

      offset += segLength;
    }
    return null;
  }

  static Uint8List _assemblePdf(List<_PreparedPdfImage> images) {
    final out = BytesBuilder(copy: false);
    final offsets = <int>[0]; // 0 号对象占位

    void writeAscii(String s) => out.add(latin1.encode(s));

    void beginObj(int id) {
      offsets.add(out.length);
      writeAscii('$id 0 obj\n');
    }

    void endObj() {
      writeAscii('endobj\n');
    }

    // PDF Header + 二进制注释行
    writeAscii('%PDF-1.4\n');
    out.add(const [0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);

    final pageIds = List<int>.generate(images.length, (i) => 3 + i * 3);

    // 1: Catalog
    beginObj(1);
    writeAscii('<< /Type /Catalog /Pages 2 0 R >>\n');
    endObj();

    // 2: Pages
    beginObj(2);
    final kids = pageIds.map((id) => '$id 0 R').join(' ');
    writeAscii('<< /Type /Pages /Kids [$kids] /Count ${images.length} >>\n');
    endObj();

    // 每页 3 个对象：Page, Content Stream, Image XObject
    for (int i = 0; i < images.length; i++) {
      final img = images[i];
      final pageId = 3 + i * 3;
      final contentId = 4 + i * 3;
      final imgId = 5 + i * 3;

      // 以横向 A4 宽度 (842 pt) 为基准按原图比例设定页面尺寸
      const double pageWidth = 842.0;
      final double pageHeight = pageWidth * img.height / img.width;
      final wStr = pageWidth.toStringAsFixed(2);
      final hStr = pageHeight.toStringAsFixed(2);

      // Page
      beginObj(pageId);
      writeAscii(
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $wStr $hStr] '
        '/Resources << /XObject << /Im0 $imgId 0 R >> >> '
        '/Contents $contentId 0 R >>\n',
      );
      endObj();

      // Content stream
      final contentStream = 'q $wStr 0 0 $hStr 0 0 cm /Im0 Do Q\n';
      final contentBytes = latin1.encode(contentStream);
      beginObj(contentId);
      writeAscii('<< /Length ${contentBytes.length} >>\nstream\n');
      out.add(contentBytes);
      writeAscii('endstream\n');
      endObj();

      // Image XObject
      final filter = img.isJpeg ? '/DCTDecode' : '/FlateDecode';
      beginObj(imgId);
      writeAscii(
        '<< /Type /XObject /Subtype /Image '
        '/Width ${img.width} /Height ${img.height} '
        '/ColorSpace /DeviceRGB /BitsPerComponent 8 '
        '/Filter $filter /Length ${img.data.length} >>\nstream\n',
      );
      out.add(img.data);
      writeAscii('\nendstream\n');
      endObj();
    }

    // XRef table
    final xrefOffset = out.length;
    final totalObjects = offsets.length;
    writeAscii('xref\n0 $totalObjects\n');
    writeAscii('0000000000 65535 f \n');
    for (int i = 1; i < totalObjects; i++) {
      final off = offsets[i].toString().padLeft(10, '0');
      writeAscii('$off 00000 n \n');
    }

    // Trailer
    writeAscii(
      'trailer\n<< /Size $totalObjects /Root 1 0 R >>\n'
      'startxref\n$xrefOffset\n%%EOF\n',
    );

    return out.takeBytes();
  }
}
