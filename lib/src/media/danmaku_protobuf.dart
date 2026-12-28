import 'dart:convert';
import 'dart:typed_data';

class ProtobufDanmaku {
  const ProtobufDanmaku({
    required this.timeMs,
    required this.mode,
    required this.color,
    required this.text,
  });

  final int timeMs;
  final int mode;
  final int color;
  final String text;
}

List<ProtobufDanmaku> parseDanmakuProtobuf(Uint8List bytes) {
  final result = <ProtobufDanmaku>[];
  final reader = _ProtoReader(bytes);
  while (reader.hasRemaining) {
    final tag = reader.readVarint();
    if (tag == null) break;
    final field = tag >> 3;
    final wire = tag & 7;
    if (field == 1 && wire == 2) {
      final payload = reader.readBytes();
      if (payload == null) break;
      final item = _parseElem(payload);
      if (item != null && item.text.isNotEmpty) {
        result.add(item);
      }
    } else {
      reader.skip(wire);
    }
  }
  return result;
}

ProtobufDanmaku? _parseElem(Uint8List bytes) {
  final reader = _ProtoReader(bytes);
  var progress = 0;
  var mode = 1;
  var color = 0xFFFFFF;
  var text = '';
  while (reader.hasRemaining) {
    final tag = reader.readVarint();
    if (tag == null) break;
    final field = tag >> 3;
    final wire = tag & 7;
    if (wire == 0) {
      final value = reader.readVarint() ?? 0;
      switch (field) {
        case 2:
          progress = value;
        case 3:
          mode = value;
        case 5:
          color = value;
      }
    } else if (wire == 2) {
      final value = reader.readBytes();
      if (value == null) break;
      if (field == 7) {
        text = utf8.decode(value, allowMalformed: true);
      }
    } else {
      reader.skip(wire);
    }
  }
  return ProtobufDanmaku(
    timeMs: progress,
    mode: mode,
    color: color,
    text: text,
  );
}

class _ProtoReader {
  _ProtoReader(this.bytes);

  final Uint8List bytes;
  int offset = 0;

  bool get hasRemaining => offset < bytes.length;

  int? readVarint() {
    var value = 0;
    var shift = 0;
    while (offset < bytes.length && shift <= 63) {
      final byte = bytes[offset++];
      value |= (byte & 0x7f) << shift;
      if ((byte & 0x80) == 0) {
        return value;
      }
      shift += 7;
    }
    return null;
  }

  Uint8List? readBytes() {
    final length = readVarint();
    if (length == null || length < 0 || offset + length > bytes.length) {
      return null;
    }
    final value = bytes.sublist(offset, offset + length);
    offset += length;
    return value;
  }

  void skip(int wire) {
    switch (wire) {
      case 0:
        readVarint();
      case 1:
        offset += 8;
      case 2:
        readBytes();
      case 5:
        offset += 4;
      default:
        offset = bytes.length;
    }
    if (offset > bytes.length) {
      offset = bytes.length;
    }
  }
}
