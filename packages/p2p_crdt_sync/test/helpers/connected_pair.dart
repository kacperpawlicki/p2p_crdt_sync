import 'package:p2p_crdt_sync/src/io/transport/connection.dart';
import 'package:p2p_crdt_sync/src/io/transport/in_memory_transport.dart';
import 'package:p2p_crdt_sync/src/io/transport/nearby_endpoint.dart';
import 'package:p2p_crdt_sync/src/io/transport/transport_id.dart';

/// Both ends of one connection between two new transports on [network].
final class ConnectedPair {
  final Connection local;
  final Connection remote;

  ConnectedPair(this.local, this.remote);
}

Future<ConnectedPair> connectedPair(InMemoryNetwork network) async {
  const group = TransportId('group');
  final a = InMemoryTransport(network, address: 'a');
  final b = InMemoryTransport(network, address: 'b');
  await a.start(advertiseAs: group);
  await b.start(advertiseAs: group);
  final local = await a.connect(const NearbyEndpoint('b'));
  final remote = await b.incoming.first;
  return ConnectedPair(local, remote);
}
