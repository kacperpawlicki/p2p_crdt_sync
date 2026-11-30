import 'dart:collection';

import 'dot.dart';
import 'replica_id.dart';

/// The changes a replica has seen: for each replica, how many of its first
/// changes were seen in a row, plus the single dots seen past a gap.
///
/// A context is immutable and always kept in one form, so contexts holding
/// the same dots are equal.
final class DotContext {
  /// For each replica, n means that its changes 1 to n have been seen.
  final Map<ReplicaId, int> versionVector;

  final Set<Dot> cloud;

  const DotContext() : versionVector = const {}, cloud = const {};

  factory DotContext.of(Iterable<Dot> dots) => _normalized(const {}, dots);

  factory DotContext.fromParts(
    Map<ReplicaId, int> versionVector,
    Iterable<Dot> cloud,
  ) {
    for (final prefix in versionVector.values) {
      if (prefix < 1) throw RangeError.range(prefix, 1, null, 'prefix');
    }
    return _normalized(versionVector, cloud);
  }

  DotContext._(Map<ReplicaId, int> versionVector, Set<Dot> cloud)
    : versionVector = UnmodifiableMapView(versionVector),
      cloud = UnmodifiableSetView(cloud);

  @override
  int get hashCode {
    final vectorHashes = [
      for (final entry in versionVector.entries)
        Object.hash(entry.key, entry.value),
    ];
    return Object.hash(
      Object.hashAllUnordered(vectorHashes),
      Object.hashAllUnordered(cloud),
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! DotContext) return false;
    if (other.versionVector.length != versionVector.length) return false;
    for (final entry in versionVector.entries) {
      if (other.versionVector[entry.key] != entry.value) return false;
    }
    return other.cloud.length == cloud.length && other.cloud.containsAll(cloud);
  }

  bool contains(Dot dot) {
    final prefix = versionVector[dot.replica] ?? 0;
    return dot.counter <= prefix || cloud.contains(dot);
  }

  DotContext union(DotContext other) {
    final vector = {...versionVector};
    for (final entry in other.versionVector.entries) {
      final prefix = vector[entry.key] ?? 0;
      if (entry.value > prefix) vector[entry.key] = entry.value;
    }
    return _normalized(vector, [...cloud, ...other.cloud]);
  }

  // Lazy, so a caller can stop at the first dot it cannot handle
  Iterable<Dot> dotsNotIn(DotContext other) sync* {
    for (final entry in versionVector.entries) {
      final replica = entry.key;
      final known = other.versionVector[replica] ?? 0;
      for (var counter = known + 1; counter <= entry.value; counter++) {
        final dot = Dot(replica, counter);
        if (!other.cloud.contains(dot)) yield dot;
      }
    }
    for (final dot in cloud) {
      if (!other.contains(dot)) yield dot;
    }
  }

  @override
  String toString() => 'DotContext(vector: $versionVector, cloud: $cloud)';

  static DotContext _normalized(
    Map<ReplicaId, int> vector,
    Iterable<Dot> cloud,
  ) {
    final vectorCopy = {...vector};
    final cloudCopy = {...cloud};
    _dropCovered(vectorCopy, cloudCopy);
    _extendPrefixes(vectorCopy, cloudCopy);
    return DotContext._(vectorCopy, cloudCopy);
  }

  static void _dropCovered(Map<ReplicaId, int> vector, Set<Dot> cloud) {
    cloud.removeWhere((dot) => dot.counter <= (vector[dot.replica] ?? 0));
  }

  static void _extendPrefixes(Map<ReplicaId, int> vector, Set<Dot> cloud) {
    final replicas = {for (final dot in cloud) dot.replica};
    for (final replica in replicas) {
      var prefix = vector[replica] ?? 0;
      while (true) {
        final next = Dot(replica, prefix + 1);
        if (!cloud.contains(next)) break;
        cloud.remove(next);
        prefix++;
      }
      if (prefix > 0) vector[replica] = prefix;
    }
  }
}
