import '../../data/crdt/value.dart';
import 'byte_reader.dart';
import 'byte_writer.dart';

const _nullTag = 0;
const _falseTag = 1;
const _trueTag = 2;
const _intTag = 3;
const _doubleTag = 4;
const _stringTag = 5;

/// Writes a value as a tag byte followed by its content.
extension ValueWriting on ByteWriter {
  void writeValue(Value value) {
    switch (value) {
      case NullValue():
        writeByte(_nullTag);
      case BoolValue():
        writeByte(value.value ? _trueTag : _falseTag);
      case IntValue():
        writeByte(_intTag);
        writeSigned(value.value);
      case DoubleValue():
        writeByte(_doubleTag);
        writeFloat64(value.value);
      case StringValue():
        writeByte(_stringTag);
        writeString(value.value);
    }
  }
}

extension ValueReading on ByteReader {
  Value readValue() {
    final start = offset;
    final tag = readByte();
    switch (tag) {
      case _nullTag:
        return const NullValue();
      case _falseTag:
        return const BoolValue(false);
      case _trueTag:
        return const BoolValue(true);
      case _intTag:
        return IntValue(readSigned());
      case _doubleTag:
        return DoubleValue(readFloat64());
      case _stringTag:
        return StringValue(readString());
      default:
        throw FormatException('Unknown value tag $tag', null, start);
    }
  }
}
