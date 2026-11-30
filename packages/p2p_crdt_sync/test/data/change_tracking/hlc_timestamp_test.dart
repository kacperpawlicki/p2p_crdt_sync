import 'package:p2p_crdt_sync/src/data/change_tracking/hlc_timestamp.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:test/test.dart';

void main() {
  final a = ReplicaId(1);
  final b = ReplicaId(2);

  group('HlcTimestamp', () {
    test('is equal to a timestamp with the same fields', () {
      expect(HlcTimestamp(1000, 2, a), HlcTimestamp(1000, 2, a));
      expect(
        HlcTimestamp(1000, 2, a).hashCode,
        HlcTimestamp(1000, 2, a).hashCode,
      );
    });

    test('differs when any field differs', () {
      final stamp = HlcTimestamp(1000, 2, a);

      expect(stamp, isNot(HlcTimestamp(1001, 2, a)));
      expect(stamp, isNot(HlcTimestamp(1000, 3, a)));
      expect(stamp, isNot(HlcTimestamp(1000, 2, b)));
    });

    test('rejects negative time and counter', () {
      expect(() => HlcTimestamp(-1, 0, a), throwsRangeError);
      expect(() => HlcTimestamp(0, -1, a), throwsRangeError);
    });

    test('orders by time, then counter, then replica', () {
      final stamps = [
        HlcTimestamp(1000, 0, b),
        HlcTimestamp(999, 5, b),
        HlcTimestamp(1000, 1, a),
        HlcTimestamp(1000, 0, a),
      ]..sort();

      expect(stamps, [
        HlcTimestamp(999, 5, b),
        HlcTimestamp(1000, 0, a),
        HlcTimestamp(1000, 0, b),
        HlcTimestamp(1000, 1, a),
      ]);
    });

    test('compares consistently with equality', () {
      final stamps = [
        for (final millis in [0, 1000])
          for (final counter in [0, 1])
            for (final replica in [a, b])
              HlcTimestamp(millis, counter, replica),
      ];

      for (final x in stamps) {
        for (final y in stamps) {
          final reason = '$x vs $y';
          expect(x.compareTo(y) == 0, x == y, reason: reason);
          expect(x.compareTo(y).sign, -y.compareTo(x).sign, reason: reason);
        }
      }
    });

    test('prints as time, counter and replica', () {
      expect(
        HlcTimestamp(1000, 2, ReplicaId(0x2a)).toString(),
        '1000:2:000000000000002a',
      );
    });
  });
}
