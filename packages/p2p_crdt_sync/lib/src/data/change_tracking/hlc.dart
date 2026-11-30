import 'dart:math';

import 'hlc_timestamp.dart';
import 'replica_id.dart';

/// Timestamps the changes of one replica (hybrid logical clock). A new
/// timestamp is later than every one seen before, even when the phone's
/// clock goes back.
final class Hlc {
  final ReplicaId replica;

  final int Function() _wallClock;
  int _millis;
  int _counter;

  Hlc(this.replica, {HlcTimestamp? last, int Function()? wallClock})
    : _wallClock = wallClock ?? _systemMillis,
      _millis = last?.millis ?? 0,
      _counter = last?.counter ?? 0 {
    if (last != null && last.replica != replica) {
      throw ArgumentError.value(last, 'last', 'Belongs to another replica');
    }
  }

  /// Saved with the document and passed back after a restart.
  HlcTimestamp get last => HlcTimestamp(_millis, _counter, replica);

  HlcTimestamp now() {
    final newMillis = max(_wallClock(), _millis);
    if (newMillis == _millis) {
      _counter++;
    } else {
      _counter = 0;
    }
    _millis = newMillis;
    return last;
  }

  void receive(HlcTimestamp remote) {
    final newMillis = max(_wallClock(), max(_millis, remote.millis));
    if (newMillis == _millis && newMillis == remote.millis) {
      _counter = max(_counter, remote.counter) + 1;
    } else if (newMillis == _millis) {
      _counter++;
    } else if (newMillis == remote.millis) {
      _counter = remote.counter + 1;
    } else {
      _counter = 0;
    }
    _millis = newMillis;
  }

  static int _systemMillis() => DateTime.now().millisecondsSinceEpoch;
}
