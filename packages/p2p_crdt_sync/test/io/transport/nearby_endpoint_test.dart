import 'package:p2p_crdt_sync/src/io/transport/nearby_endpoint.dart';
import 'package:test/test.dart';

void main() {
  group('NearbyEndpoint', () {
    test('is equal to an endpoint with the same identifier', () {
      expect(
        const NearbyEndpoint('device-1'),
        const NearbyEndpoint('device-1'),
      );
      expect(
        const NearbyEndpoint('device-1').hashCode,
        const NearbyEndpoint('device-1').hashCode,
      );
      expect(
        const NearbyEndpoint('device-1'),
        isNot(const NearbyEndpoint('device-2')),
      );
    });
  });
}
