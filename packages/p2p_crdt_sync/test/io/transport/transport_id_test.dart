import 'package:p2p_crdt_sync/src/io/transport/transport_id.dart';
import 'package:test/test.dart';

void main() {
  group('TransportId', () {
    test('is equal to an identifier with the same value', () {
      expect(const TransportId('group-1'), const TransportId('group-1'));
      expect(
        const TransportId('group-1').hashCode,
        const TransportId('group-1').hashCode,
      );
      expect(const TransportId('group-1'), isNot(const TransportId('group-2')));
    });
  });
}
