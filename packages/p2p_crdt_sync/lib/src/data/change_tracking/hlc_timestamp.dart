import 'replica_id.dart';

/// A timestamp of a hybrid logical clock: physical time in milliseconds
/// since the Unix epoch (UTC), a counter for changes within one millisecond,
/// and the replica that breaks ties.
final class HlcTimestamp implements Comparable<HlcTimestamp> {
  final int millis;
  final int counter;
  final ReplicaId replica;

  HlcTimestamp(int millis, int counter, this.replica)
    : millis = RangeError.checkNotNegative(millis, 'millis'),
      counter = RangeError.checkNotNegative(counter, 'counter');

  @override
  int get hashCode => Object.hash(millis, counter, replica);

  @override
  bool operator ==(Object other) =>
      other is HlcTimestamp &&
      other.millis == millis &&
      other.counter == counter &&
      other.replica == replica;

  @override
  int compareTo(HlcTimestamp other) {
    if (millis != other.millis) return millis.compareTo(other.millis);
    if (counter != other.counter) return counter.compareTo(other.counter);
    return replica.compareTo(other.replica);
  }

  @override
  String toString() => '$millis:$counter:$replica';
}
