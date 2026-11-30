import 'dart:math';

import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:test/test.dart';

void main() {
  const maxValue = 0x7FFFFFFFFFFFFFFF;

  group('ReplicaId', () {
    test('is equal to an identifier with the same value', () {
      expect(ReplicaId(42), ReplicaId(42));
      expect(ReplicaId(42).hashCode, ReplicaId(42).hashCode);
      expect(ReplicaId(42), isNot(ReplicaId(43)));
    });

    test('works as a set and map key', () {
      expect({ReplicaId(1), ReplicaId(1), ReplicaId(2)}, hasLength(2));
      expect({ReplicaId(7): 3}[ReplicaId(7)], 3);
    });

    test('accepts every non-negative value', () {
      expect(ReplicaId(0).value, 0);
      expect(ReplicaId(maxValue).value, maxValue);
    });

    test('rejects negative values', () {
      expect(() => ReplicaId(-1), throwsRangeError);
    });

    test('orders identifiers by value', () {
      final ids = [
        ReplicaId(maxValue),
        ReplicaId(0),
        ReplicaId(1 << 40),
        ReplicaId(5),
      ]..sort();

      expect(ids, [
        ReplicaId(0),
        ReplicaId(5),
        ReplicaId(1 << 40),
        ReplicaId(maxValue),
      ]);
      expect(ReplicaId(3).compareTo(ReplicaId(3)), 0);
    });

    test('prints as 16 hexadecimal digits', () {
      expect(ReplicaId(0x2a).toString(), '000000000000002a');
      expect(ReplicaId(maxValue).toString(), '7fffffffffffffff');
    });

    group('random', () {
      test('is deterministic for a seeded source', () {
        expect(ReplicaId.random(Random(7)), ReplicaId.random(Random(7)));
      });

      test('uses all 63 bits', () {
        final random = Random(1);
        var seenBits = 0;
        for (var i = 0; i < 64; i++) {
          seenBits |= ReplicaId.random(random).value;
        }

        expect(seenBits, maxValue);
      });
    });
  });
}
