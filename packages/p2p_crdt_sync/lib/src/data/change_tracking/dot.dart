import 'replica_id.dart';

/// Identifies one change: the replica that made it and its number among the
/// changes of that replica.
final class Dot {
  final ReplicaId replica;

  /// Starts at 1, because 0 in a version vector means that nothing was seen.
  final int counter;

  Dot(this.replica, this.counter) {
    if (counter < 1) throw RangeError.range(counter, 1, null, 'counter');
  }

  @override
  int get hashCode => Object.hash(replica, counter);

  @override
  bool operator ==(Object other) =>
      other is Dot && other.replica == replica && other.counter == counter;

  @override
  String toString() => '$replica:$counter';
}
