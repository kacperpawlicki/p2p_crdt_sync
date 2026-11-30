import 'dart:collection';

import '../change_tracking/dot.dart';
import '../change_tracking/dot_context.dart';
import '../change_tracking/hlc_timestamp.dart';
import 'lww_register.dart';
import 'value.dart';

typedef ORMapDelta = ({ORMap orMap, DotContext context});

/// A map from keys to records. Each field of a record is a register, and a
/// record stays while any of its fields holds a write.
final class ORMap {
  final Map<Value, Map<String, LwwRegister>> _records;

  const ORMap() : _records = const {};

  factory ORMap.of(Map<Value, Map<String, LwwRegister>> records) {
    final kept = <Value, Map<String, LwwRegister>>{};
    for (final record in records.entries) {
      final fields = <String, LwwRegister>{};
      for (final field in record.value.entries) {
        if (!field.value.isEmpty) fields[field.key] = field.value;
      }
      if (fields.isNotEmpty) kept[record.key] = fields;
    }
    return ORMap._(kept);
  }

  ORMap._(this._records);

  Set<Value> get keys => Set.unmodifiable(_records.keys);

  bool get isEmpty => _records.isEmpty;

  HlcTimestamp? get latestTimestamp {
    HlcTimestamp? latest;
    for (final fields in _records.values) {
      for (final register in fields.values) {
        final timestamp = register.timestamp!;
        if (latest == null || timestamp.compareTo(latest) > 0) {
          latest = timestamp;
        }
      }
    }
    return latest;
  }

  @override
  int get hashCode {
    final hashes = <int>[];
    for (final record in _records.entries) {
      final fieldHashes = [
        for (final field in record.value.entries)
          Object.hash(field.key, field.value),
      ];
      hashes.add(Object.hash(record.key, Object.hashAllUnordered(fieldHashes)));
    }
    return Object.hashAllUnordered(hashes);
  }

  @override
  bool operator ==(Object other) {
    if (other is! ORMap) return false;
    if (other._records.length != _records.length) return false;
    for (final record in _records.entries) {
      final fields = other._records[record.key];
      if (fields == null || !_sameFields(fields, record.value)) return false;
    }
    return true;
  }

  bool contains(Value key) => _records.containsKey(key);

  Map<String, Value> recordOf(Value key) {
    final record = <String, Value>{};
    for (final field in fieldsOf(key).entries) {
      final register = field.value;
      record[field.key] = register.value!;
    }
    return record;
  }

  Map<String, LwwRegister> fieldsOf(Value key) =>
      UnmodifiableMapView(_records[key] ?? const {});

  LwwRegister fieldOf(Value key, String field) =>
      _records[key]?[field] ?? const LwwRegister();

  Set<Dot> dotsOf(Value key) {
    final dots = <Dot>{};
    for (final register in fieldsOf(key).values) {
      dots.addAll(register.dots);
    }
    return dots;
  }

  /// Writes only the given [fields]. The other fields keep their values.
  /// Each written field gets its own dot, counting up from [firstDot].
  ORMapDelta putDelta(
    Value key,
    Map<String, Value> fields,
    Dot firstDot,
    HlcTimestamp timestamp,
  ) {
    if (fields.isEmpty) {
      throw ArgumentError.value(fields, 'fields', 'Must not be empty');
    }
    final record = <String, LwwRegister>{};
    var context = const DotContext();
    var counter = firstDot.counter;
    for (final field in fields.entries) {
      // With one shared dot, a later write to one field would remove the
      // other.
      final dot = Dot(firstDot.replica, counter);
      counter++;
      final register = fieldOf(key, field.key);
      final delta = register.writeDelta(field.value, dot, timestamp);
      record[field.key] = delta.lwwRegister;
      context = context.union(delta.context);
    }
    return (orMap: ORMap._({key: record}), context: context);
  }

  ORMapDelta? removeDelta(Value key, Dot dot) {
    if (!contains(key)) return null;
    final context = DotContext.of([dot, ...dotsOf(key)]);
    return (orMap: const ORMap(), context: context);
  }

  ORMap merge(DotContext ownContext, ORMap other, DotContext otherContext) {
    final records = <Value, Map<String, LwwRegister>>{};
    for (final key in {..._records.keys, ...other._records.keys}) {
      final mine = _records[key] ?? const <String, LwwRegister>{};
      final theirs = other._records[key] ?? const <String, LwwRegister>{};
      final fields = <String, LwwRegister>{};
      for (final name in {...mine.keys, ...theirs.keys}) {
        // A field missing on one side merges as an empty register, because
        // its writes may have been removed there.
        final myField = mine[name] ?? const LwwRegister();
        final theirField = theirs[name] ?? const LwwRegister();
        final merged = myField.merge(ownContext, theirField, otherContext);
        if (!merged.isEmpty) fields[name] = merged;
      }
      if (fields.isNotEmpty) records[key] = fields;
    }
    return ORMap._(records);
  }

  @override
  String toString() => 'ORMap($_records)';

  static bool _sameFields(
    Map<String, LwwRegister> a,
    Map<String, LwwRegister> b,
  ) {
    if (a.length != b.length) return false;
    for (final field in a.entries) {
      if (b[field.key] != field.value) return false;
    }
    return true;
  }
}
