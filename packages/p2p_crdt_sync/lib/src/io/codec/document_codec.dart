import 'dart:typed_data';

import '../../data/change_tracking/dot.dart';
import '../../data/change_tracking/dot_context.dart';
import '../../data/crdt/lww_register.dart';
import '../../data/crdt/ormap.dart';
import '../../data/crdt/orset.dart';
import '../../data/crdt/value.dart';
import '../../data/document/document_state.dart';
import '../../data/document/field.dart';
import 'byte_reader.dart';
import 'byte_writer.dart';
import 'change_tracking_codec.dart';
import 'value_codec.dart';

const _orSetTag = 0;
const _lwwRegisterTag = 1;
const _orMapTag = 2;

Uint8List encodeDocumentState(DocumentState state) {
  final writer = ByteWriter()..writeDocumentState(state);
  return writer.takeBytes();
}

DocumentState decodeDocumentState(Uint8List bytes) {
  final reader = ByteReader(bytes);
  final state = reader.readDocumentState();
  reader.expectEnd();
  return state;
}

int encodedSize(DocumentState state) => encodeDocumentState(state).length;

extension DocumentWriting on ByteWriter {
  void writeDocumentState(DocumentState state) {
    final table = ReplicaTable.of(state.context);
    writeReplicaTable(table);
    writeDotContext(state.context, table);
    writeUnsigned(state.fields.length);
    for (final entry in state.fields.entries) {
      writeString(entry.key);
      final field = entry.value;
      switch (field) {
        case ORSetField():
          writeByte(_orSetTag);
          _writeORSet(field.orSet, table);
        case LwwRegisterField():
          writeByte(_lwwRegisterTag);
          _writeLwwRegister(field.lwwRegister, table);
        case ORMapField():
          writeByte(_orMapTag);
          _writeORMap(field.orMap, table);
      }
    }
  }

  void _writeORSet(ORSet orSet, ReplicaTable table) {
    final elements = orSet.elements;
    writeUnsigned(elements.length);
    for (final element in elements) {
      writeValue(element);
      final dots = orSet.dotsOf(element);
      writeUnsigned(dots.length);
      for (final dot in dots) {
        writeDot(dot, table);
      }
    }
  }

  void _writeLwwRegister(LwwRegister register, ReplicaTable table) {
    writeUnsigned(register.writes.length);
    for (final entry in register.writes.entries) {
      writeDot(entry.key, table);
      writeTimestamp(entry.value.timestamp);
      writeValue(entry.value.value);
    }
  }

  void _writeORMap(ORMap orMap, ReplicaTable table) {
    final keys = orMap.keys;
    writeUnsigned(keys.length);
    for (final key in keys) {
      writeValue(key);
      final fields = orMap.fieldsOf(key);
      writeUnsigned(fields.length);
      for (final field in fields.entries) {
        writeString(field.key);
        _writeLwwRegister(field.value, table);
      }
    }
  }
}

extension DocumentReading on ByteReader {
  DocumentState readDocumentState() {
    final table = readReplicaTable();
    final context = readDotContext(table);
    final fieldReader = _FieldReader(this, table, context);
    final count = readUnsigned();
    final fields = <String, Field>{};
    for (var i = 0; i < count; i++) {
      final start = offset;
      final name = readString();
      if (fields.containsKey(name)) {
        throw FormatException('Repeated field "$name"', null, start);
      }
      fields[name] = fieldReader.readField();
    }
    return DocumentState(fields, context);
  }
}

/// Reads the fields of one document. Every dot must be in the context of the
/// document and appear only once.
final class _FieldReader {
  final ByteReader _reader;
  final ReplicaTable _table;
  final DotContext _context;
  final Set<Dot> _seenDots = {};

  _FieldReader(this._reader, this._table, this._context);

  Field readField() {
    final start = _reader.offset;
    final tag = _reader.readByte();
    switch (tag) {
      case _orSetTag:
        return ORSetField(_readORSet());
      case _lwwRegisterTag:
        return LwwRegisterField(_readLwwRegister());
      case _orMapTag:
        return ORMapField(_readORMap());
      default:
        throw FormatException('Unknown field type $tag', null, start);
    }
  }

  ORSet _readORSet() {
    final count = _reader.readUnsigned();
    final elements = <Value, Set<Dot>>{};
    for (var i = 0; i < count; i++) {
      final element = _readNewValue(elements.keys, 'element');
      final dotCount = _reader.readUnsigned();
      final dots = <Dot>{};
      for (var j = 0; j < dotCount; j++) {
        dots.add(_readDot());
      }
      elements[element] = dots;
    }
    return ORSet.of(elements);
  }

  LwwRegister _readLwwRegister() {
    final count = _reader.readUnsigned();
    final writes = <Dot, LwwWrite>{};
    for (var i = 0; i < count; i++) {
      final dot = _readDot();
      final timestamp = _reader.readTimestamp(dot.replica);
      final value = _reader.readValue();
      writes[dot] = (timestamp: timestamp, value: value);
    }
    return LwwRegister.of(writes);
  }

  ORMap _readORMap() {
    final count = _reader.readUnsigned();
    final records = <Value, Map<String, LwwRegister>>{};
    for (var i = 0; i < count; i++) {
      final key = _readNewValue(records.keys, 'key');
      final fieldCount = _reader.readUnsigned();
      final fields = <String, LwwRegister>{};
      for (var j = 0; j < fieldCount; j++) {
        final start = _reader.offset;
        final name = _reader.readString();
        if (fields.containsKey(name)) {
          throw FormatException('Repeated record field "$name"', null, start);
        }
        fields[name] = _readLwwRegister();
      }
      records[key] = fields;
    }
    return ORMap.of(records);
  }

  Dot _readDot() {
    final start = _reader.offset;
    final dot = _reader.readDot(_table);
    if (!_context.contains(dot)) {
      throw FormatException('Dot $dot is not in the context', null, start);
    }
    if (_seenDots.contains(dot)) {
      throw FormatException('Repeated dot $dot', null, start);
    }
    _seenDots.add(dot);
    return dot;
  }

  Value _readNewValue(Iterable<Value> readBefore, String kind) {
    final start = _reader.offset;
    final value = _reader.readValue();
    if (readBefore.contains(value)) {
      throw FormatException('Repeated $kind $value', null, start);
    }
    return value;
  }
}
