import 'connection.dart';
import 'nearby_endpoint.dart';
import 'transport_id.dart';

/// Carries whole messages between nearby devices.
abstract interface class Transport {
  Future<void> start({required TransportId advertiseAs});

  Stream<NearbyEndpoint> get nearby;

  Future<Connection> connect(NearbyEndpoint endpoint);

  Stream<Connection> get incoming;

  int get maxMessageSize;

  Future<void> stop();
}
