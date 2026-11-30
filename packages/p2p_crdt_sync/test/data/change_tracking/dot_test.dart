import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:test/test.dart';

void main() {
  final a = ReplicaId(1);
  final b = ReplicaId(2);

  group('Dot', () {
    test('is equal to a dot with the same replica and counter', () {
      expect(Dot(a, 3), Dot(a, 3));
      expect(Dot(a, 3).hashCode, Dot(a, 3).hashCode);
    });

    test('differs when the replica or the counter differs', () {
      expect(Dot(a, 3), isNot(Dot(b, 3)));
      expect(Dot(a, 3), isNot(Dot(a, 4)));
    });

    test('works as a set key', () {
      expect({Dot(a, 1), Dot(a, 1), Dot(b, 1)}, hasLength(2));
    });

    test('starts counting at 1', () {
      expect(Dot(a, 1).counter, 1);
      expect(() => Dot(a, 0), throwsRangeError);
      expect(() => Dot(a, -5), throwsRangeError);
    });

    test('prints as replica and counter', () {
      expect(Dot(ReplicaId(0x2a), 7).toString(), '000000000000002a:7');
    });
  });
}
