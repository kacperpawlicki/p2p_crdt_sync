import 'dart:math';

import 'package:p2p_crdt_sync/src/data/change_tracking/hlc.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/hlc_timestamp.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:test/test.dart';

import '../../helpers/seeds.dart';

void main() {
  final a = ReplicaId(1);
  // Greater than a, so that a remote timestamp wins every tie.
  final b = ReplicaId(2);

  group('Hlc', () {
    test('follows the physical clock while it advances', () {
      var time = 1000;
      final clock = Hlc(a, wallClock: () => time);

      expect(clock.now(), HlcTimestamp(1000, 0, a));
      time = 1005;
      expect(clock.now(), HlcTimestamp(1005, 0, a));
    });

    test('increments the counter within one millisecond', () {
      final clock = Hlc(a, wallClock: () => 1000);

      expect(clock.now(), HlcTimestamp(1000, 0, a));
      expect(clock.now(), HlcTimestamp(1000, 1, a));
      expect(clock.now(), HlcTimestamp(1000, 2, a));
    });

    test('does not go back when the physical clock does', () {
      var time = 1000;
      final clock = Hlc(a, wallClock: () => time);
      clock.now();

      time = 900;
      expect(clock.now(), HlcTimestamp(1000, 1, a));
      time = 1001;
      expect(clock.now(), HlcTimestamp(1001, 0, a));
    });

    test('adopts the time of a remote timestamp from the future', () {
      final clock = Hlc(a, wallClock: () => 1000);

      clock.receive(HlcTimestamp(5000, 3, b));

      expect(clock.last, HlcTimestamp(5000, 4, a));
      expect(clock.now(), HlcTimestamp(5000, 5, a));
    });

    test('moves past a remote timestamp with the same time', () {
      final clock = Hlc(a, wallClock: () => 1000);
      clock.now();

      clock.receive(HlcTimestamp(1000, 7, b));

      expect(clock.last, HlcTimestamp(1000, 8, a));
      expect(clock.now(), HlcTimestamp(1000, 9, a));
    });

    test('keeps its time when receiving an older timestamp', () {
      final clock = Hlc(a, wallClock: () => 1000);
      clock.now();

      clock.receive(HlcTimestamp(500, 9, b));

      expect(clock.last, HlcTimestamp(1000, 1, a));
    });

    test('takes the physical time on receive when it is ahead of both', () {
      var time = 1000;
      final clock = Hlc(a, wallClock: () => time);
      clock.now();
      time = 2000;

      clock.receive(HlcTimestamp(1500, 4, b));

      expect(clock.last, HlcTimestamp(2000, 0, a));
    });

    test('returns to physical time once it catches up', () {
      var time = 1000;
      final clock = Hlc(a, wallClock: () => time);
      clock.receive(HlcTimestamp(5000, 3, b));

      time = 6000;

      expect(clock.now(), HlcTimestamp(6000, 0, a));
    });

    test('continues after a restart from its saved state', () {
      final clock = Hlc(a, wallClock: () => 1000)
        ..now()
        ..now();

      final restored = Hlc(a, last: clock.last, wallClock: () => 900);

      expect(restored.now(), HlcTimestamp(1000, 2, a));
    });

    test('rejects a saved state of another replica', () {
      expect(() => Hlc(a, last: HlcTimestamp(1000, 0, b)), throwsArgumentError);
    });
  });

  group('Hlc properties', () {
    int nextTime(Random random, int time) => switch (random.nextInt(10)) {
      < 3 => time,
      < 6 => time + 1 + random.nextInt(3),
      < 9 => max(0, time - 1 - random.nextInt(50)),
      _ => time + 1000,
    };

    HlcTimestamp remoteNear(Random random, int millis) {
      final offset = random.nextInt(10) == 0 ? 5000 : random.nextInt(21) - 10;
      return HlcTimestamp(max(0, millis + offset), random.nextInt(4), b);
    }

    test('issues increasing timestamps close to physical time', () {
      forAllSeeds((random) {
        var time = random.nextInt(1000);
        var clock = Hlc(a, wallClock: () => time);
        HlcTimestamp? latest;
        var maxKnownMillis = time;

        for (var step = 0; step < 100; step++) {
          time = nextTime(random, time);
          maxKnownMillis = max(maxKnownMillis, time);

          switch (random.nextInt(10)) {
            case < 4:
              final base = random.nextBool() ? time : clock.last.millis;
              final remote = remoteNear(random, base);
              clock.receive(remote);
              maxKnownMillis = max(maxKnownMillis, remote.millis);
              if (latest == null || remote.compareTo(latest) > 0) {
                latest = remote;
              }
            case < 5:
              clock = Hlc(a, last: clock.last, wallClock: () => time);
            default:
              final stamp = clock.now();
              final reason = 'step $step: $stamp after $latest';
              expect(stamp.millis, greaterThanOrEqualTo(time), reason: reason);
              expect(stamp.millis, lessThanOrEqualTo(maxKnownMillis));
              if (latest != null) {
                expect(stamp.compareTo(latest), isPositive, reason: reason);
              }
              latest = stamp;
          }
        }
      });
    });
  });
}
