import 'dart:math';

/// Identifies one installation of the library, chosen at random.
final class ReplicaId implements Comparable<ReplicaId> {
  final int value;

  ReplicaId(int value) : value = RangeError.checkNotNegative(value, 'value');

  factory ReplicaId.random([Random? random]) {
    final source = random ?? Random.secure();
    // nextInt draws at most 32 bits, so the value is built from two draws,
    // the high part has 31 bits to keep the sign bit clear.
    final high = source.nextInt(1 << 31);
    final low = source.nextInt(1 << 32);
    return ReplicaId((high << 32) | low);
  }

  @override
  int get hashCode => value.hashCode;

  @override
  bool operator ==(Object other) => other is ReplicaId && other.value == value;

  @override
  int compareTo(ReplicaId other) => value.compareTo(other.value);

  @override
  String toString() => value.toRadixString(16).padLeft(16, '0');
}
