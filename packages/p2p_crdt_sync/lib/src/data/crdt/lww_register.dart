import 'dart:collection';

import '../change_tracking/dot.dart';
import '../change_tracking/dot_context.dart';
import '../change_tracking/hlc_timestamp.dart';
import 'survives_merge.dart';
import 'value.dart';

typedef LwwRegisterDelta = ({LwwRegister lwwRegister, DotContext context});

typedef LwwWrite = ({HlcTimestamp timestamp, Value value});

/// A register that shows its latest write. Concurrent writes are all kept
/// until a later write replaces them.
final class LwwRegister {
  final Map<Dot, LwwWrite> _writes;
  final LwwWrite? _latest;

  const LwwRegister() : _writes = const {}, _latest = null;

  factory LwwRegister.of(Map<Dot, LwwWrite> writes) {
    for (final entry in writes.entries) {
      if (entry.value.timestamp.replica != entry.key.replica) {
        throw ArgumentError.value(
          writes,
          'writes',
          'The timestamp of ${entry.key} comes from another replica',
        );
      }
    }
    return LwwRegister._({...writes});
  }

  LwwRegister._(Map<Dot, LwwWrite> writes)
    : _writes = writes,
      _latest = _findLatest(writes.values);

  /// `null` when nothing is written. Writing `null` gives a [NullValue].
  Value? get value => _latest?.value;

  HlcTimestamp? get timestamp => _latest?.timestamp;

  Set<Dot> get dots => Set.unmodifiable(_writes.keys);

  Map<Dot, LwwWrite> get writes => UnmodifiableMapView(_writes);

  bool get isEmpty => _writes.isEmpty;

  @override
  int get hashCode {
    final hashes = [
      for (final entry in _writes.entries) Object.hash(entry.key, entry.value),
    ];
    return Object.hashAllUnordered(hashes);
  }

  @override
  bool operator ==(Object other) {
    if (other is! LwwRegister) return false;
    if (other._writes.length != _writes.length) return false;
    for (final entry in _writes.entries) {
      if (other._writes[entry.key] != entry.value) return false;
    }
    return true;
  }

  LwwRegisterDelta writeDelta(Value value, Dot dot, HlcTimestamp timestamp) {
    if (timestamp.replica != dot.replica) {
      throw ArgumentError.value(
        timestamp,
        'timestamp',
        'Comes from another replica than the dot',
      );
    }
    final context = DotContext.of([dot, ..._writes.keys]);
    final write = (timestamp: timestamp, value: value);
    return (lwwRegister: LwwRegister._({dot: write}), context: context);
  }

  LwwRegisterDelta? clearDelta(Dot dot) {
    if (_writes.isEmpty) return null;
    final context = DotContext.of([dot, ..._writes.keys]);
    return (lwwRegister: const LwwRegister(), context: context);
  }

  LwwRegister merge(
    DotContext ownContext,
    LwwRegister other,
    DotContext otherContext,
  ) {
    // Losing writes stay too. Dropping them would make the result depend on
    // the order of merges.
    final writes = <Dot, LwwWrite>{};
    for (final entry in _writes.entries) {
      final survives = survivesMerge(
        otherHolds: other._writes.containsKey(entry.key),
        otherHasSeen: otherContext.contains(entry.key),
      );
      if (survives) writes[entry.key] = entry.value;
    }
    for (final entry in other._writes.entries) {
      final survives = survivesMerge(
        otherHolds: _writes.containsKey(entry.key),
        otherHasSeen: ownContext.contains(entry.key),
      );
      if (survives) writes[entry.key] = entry.value;
    }
    return LwwRegister._(writes);
  }

  @override
  String toString() => 'LwwRegister($_writes)';

  static LwwWrite? _findLatest(Iterable<LwwWrite> writes) {
    LwwWrite? latest;
    for (final write in writes) {
      if (latest == null || write.timestamp.compareTo(latest.timestamp) > 0) {
        latest = write;
      }
    }
    return latest;
  }
}
