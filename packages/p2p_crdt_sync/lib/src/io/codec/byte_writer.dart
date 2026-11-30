import 'dart:convert';
import 'dart:typed_data';

import 'varint.dart';

/// Writes the format read by `ByteReader`. Integers are varints, fixed-width
/// numbers are big-endian, and byte sequences and strings start with their
/// length.
final class ByteWriter {
  static const _canonicalNaN = 0x7FF8000000000000;

  final BytesBuilder _builder = BytesBuilder();
  final ByteData _scratch = ByteData(8);

  void writeByte(int value) {
    RangeError.checkValueInInterval(value, 0, 255, 'value');
    _builder.addByte(value);
  }

  void writeUnsigned(int value) {
    RangeError.checkNotNegative(value, 'value');
    _writeVarint(value);
  }

  void writeSigned(int value) => _writeVarint(zigzagEncode(value));

  void writeFixed64(int value) {
    _scratch.setInt64(0, value);
    _builder.add(_scratch.buffer.asUint8List(0, 8));
  }

  void writeFloat64(double value) {
    if (value.isNaN) {
      // The bits of a NaN differ between processors.
      writeFixed64(_canonicalNaN);
      return;
    }
    _scratch.setFloat64(0, value);
    _builder.add(_scratch.buffer.asUint8List(0, 8));
  }

  void writeBytes(List<int> bytes) {
    writeUnsigned(bytes.length);
    _builder.add(bytes);
  }

  void writeString(String value) => writeBytes(utf8.encode(value));

  Uint8List takeBytes() => _builder.takeBytes();

  // Treats bits as unsigned, also when the number is negative.
  void _writeVarint(int bits) {
    var rest = bits;
    while ((rest & ~varintPayloadMask) != 0) {
      _builder.addByte((rest & varintPayloadMask) | varintContinuationBit);
      rest >>>= 7;
    }
    _builder.addByte(rest);
  }
}
