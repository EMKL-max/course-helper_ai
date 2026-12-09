import 'dart:convert';
import 'dart:typed_data';

class ZipEntryData {
  final String name;
  final Uint8List bytes;

  const ZipEntryData({
    required this.name,
    required this.bytes,
  });
}

/// 轻量纯 Dart ZIP（STORE 模式）打包器，专为已压缩的图片（JPG/PNG/WebP）设计。
/// 支持 UTF-8 中文文件名，无需额外第三方依赖。
class ZipBuilder {
  static final List<int> _crcTable = _buildCrcTable();

  static List<int> _buildCrcTable() {
    final table = List<int>.filled(256, 0);
    for (int i = 0; i < 256; i++) {
      int c = i;
      for (int j = 0; j < 8; j++) {
        if ((c & 1) != 0) {
          c = 0xEDB88320 ^ (c >>> 1);
        } else {
          c = c >>> 1;
        }
      }
      table[i] = c & 0xFFFFFFFF;
    }
    return table;
  }

  static int _crc32(Uint8List bytes) {
    int crc = 0xFFFFFFFF;
    for (int i = 0; i < bytes.length; i++) {
      crc = _crcTable[(crc ^ bytes[i]) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  static void _writeUint16(BytesBuilder out, int value) {
    out.addByte(value & 0xFF);
    out.addByte((value >> 8) & 0xFF);
  }

  static void _writeUint32(BytesBuilder out, int value) {
    out.addByte(value & 0xFF);
    out.addByte((value >> 8) & 0xFF);
    out.addByte((value >> 16) & 0xFF);
    out.addByte((value >> 24) & 0xFF);
  }

  static Uint8List build(List<ZipEntryData> entries, {DateTime? modifiedAt}) {
    final now = modifiedAt ?? DateTime.now();
    final dosTime = ((now.hour & 0x1F) << 11) |
        ((now.minute & 0x3F) << 5) |
        ((now.second ~/ 2) & 0x1F);
    final year = (now.year < 1980 ? 1980 : now.year) - 1980;
    final dosDate =
        ((year & 0x7F) << 9) | ((now.month & 0x0F) << 5) | (now.day & 0x1F);

    final out = BytesBuilder(copy: false);
    final centralDir = BytesBuilder(copy: false);

    for (final entry in entries) {
      final nameBytes = utf8.encode(entry.name);
      final data = entry.bytes;
      final crc = _crc32(data);
      final localHeaderOffset = out.length;

      // Local file header
      _writeUint32(out, 0x04034B50);
      _writeUint16(out, 20); // version needed
      _writeUint16(out, 0x0800); // UTF-8 flag
      _writeUint16(out, 0); // compression method: STORE
      _writeUint16(out, dosTime);
      _writeUint16(out, dosDate);
      _writeUint32(out, crc);
      _writeUint32(out, data.length);
      _writeUint32(out, data.length);
      _writeUint16(out, nameBytes.length);
      _writeUint16(out, 0); // extra length
      out.add(nameBytes);
      out.add(data);

      // Central directory header
      _writeUint32(centralDir, 0x02014B50);
      _writeUint16(centralDir, 20); // version made by
      _writeUint16(centralDir, 20); // version needed
      _writeUint16(centralDir, 0x0800); // UTF-8 flag
      _writeUint16(centralDir, 0); // compression method: STORE
      _writeUint16(centralDir, dosTime);
      _writeUint16(centralDir, dosDate);
      _writeUint32(centralDir, crc);
      _writeUint32(centralDir, data.length);
      _writeUint32(centralDir, data.length);
      _writeUint16(centralDir, nameBytes.length);
      _writeUint16(centralDir, 0); // extra length
      _writeUint16(centralDir, 0); // comment length
      _writeUint16(centralDir, 0); // disk number
      _writeUint16(centralDir, 0); // internal attrs
      _writeUint32(centralDir, 0); // external attrs
      _writeUint32(centralDir, localHeaderOffset);
      centralDir.add(nameBytes);
    }

    final centralDirOffset = out.length;
    final centralDirBytes = centralDir.takeBytes();
    out.add(centralDirBytes);

    // End of central directory record
    _writeUint32(out, 0x06054B50);
    _writeUint16(out, 0); // number of this disk
    _writeUint16(out, 0); // disk where central dir starts
    _writeUint16(out, entries.length);
    _writeUint16(out, entries.length);
    _writeUint32(out, centralDirBytes.length);
    _writeUint32(out, centralDirOffset);
    _writeUint16(out, 0); // comment length

    return out.takeBytes();
  }
}
