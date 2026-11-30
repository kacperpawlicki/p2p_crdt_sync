import 'dart:convert';
import 'dart:typed_data';

import 'varint.dart';

/// Reads the format written by `ByteWriter`. Malformed data, such as cut-off
/// input or a varint longer than needed, throws a [FormatException] that
/// gives the offset of the problem.
final class ByteReader {
  final Uint8List _bytes;
  final ByteData _data;
  int _offset = 0;

  ByteReader(Uint8List bytes)
    : _bytes = bytes,
      _data = ByteData.sublistView(bytes);

  int get offset => _offset;

  bool get isAtEnd => _offset == _bytes.length;

  int readByte() {
    _require(1);
    final byte = _bytes[_offset];
    _offset++;
    return byte;
  }

  int readUnsigned() {
    final start = _offset;
    final value = _readVarint();
    if (value < 0) {
      throw FormatException('Unsigned varint exceeds 63 bits', null, start);
    }
    return value;
  }

  int readSigned() => zigzagDecode(_readVarint());

  int readFixed64() {
    _require(8);
    final value = _data.getInt64(_offset);
    _offset += 8;
    return value;
  }

  double readFloat64() {
    _require(8);
    final value = _data.getFloat64(_offset);
    _offset += 8;
    return value;
  }

  Uint8List readBytes() {
    final length = readUnsigned();
    _require(length);
    final bytes = _bytes.sublist(_offset, _offset + length);
    _offset += length;
    return bytes;
  }

  String readString() {
    final start = _offset;
    final bytes = readBytes();
    try {
      return utf8.decode(bytes);
    } on FormatException catch (error) {
      throw FormatException('Invalid UTF-8: ${error.message}', null, start);
    }
  }

  void expectEnd() {
    if (!isAtEnd) {
      throw FormatException('Unexpected trailing bytes', null, _offset);
    }
  }

  void _require(int count) {
    if (count > _bytes.length - _offset) {
      throw FormatException('Unexpected end of data', null, _offset);
    }
  }

  // Returns all 64 bits, so the result is negative when the highest is set.
  int _readVarint() {
    final start = _offset;
    var bits = 0;
    var shift = 0;
    while (true) {
      final byte = readByte();
      if (shift == 63 && byte > 1) {
        throw FormatException('Varint exceeds 64 bits', null, start);
      }
      bits |= (byte & varintPayloadMask) << shift;
      final isLast = (byte & varintContinuationBit) == 0;
      if (isLast) {
        if (byte == 0 && shift > 0) {
          throw FormatException('Varint longer than necessary', null, start);
        }
        return bits;
      }
      shift += 7;
    }
  }
}
