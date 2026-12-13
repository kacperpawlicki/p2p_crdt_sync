import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/io/security/group.dart';
import 'package:p2p_crdt_sync/src/io/security/secure_channel.dart';
import 'package:p2p_crdt_sync/src/io/transport/connection.dart';
import 'package:p2p_crdt_sync/src/io/transport/connection_closed_exception.dart';
import 'package:p2p_crdt_sync/src/io/transport/in_memory_transport.dart';
import 'package:p2p_crdt_sync/src/io/transport/nearby_endpoint.dart';
import 'package:p2p_crdt_sync/src/io/transport/transport_id.dart';
import 'package:test/test.dart';

import '../../helpers/connected_pair.dart';

Uint8List bytes(List<int> values) => Uint8List.fromList(values);

/// Sends every message after the first one twice, as if it were replayed.
final class DoublingConnection implements Connection {
  final Connection _inner;
  bool _firstSent = false;

  DoublingConnection(this._inner);

  @override
  Stream<Uint8List> get messages => _inner.messages;

  @override
  Future<void> get done => _inner.done;

  @override
  Future<void> send(Uint8List message) async {
    await _inner.send(message);
    if (_firstSent) await _inner.send(message);
    _firstSent = true;
  }

  @override
  Future<void> close() => _inner.close();
}

void main() {
  late ConnectedPair pair;
  final sharedGroup = Group.create();

  setUp(() async {
    pair = await connectedPair(InMemoryNetwork());
  });

  Future<List<SecureChannel>> openBoth(Group localGroup, Group remoteGroup) =>
      Future.wait([
        SecureChannel.open(pair.local, localGroup),
        SecureChannel.open(pair.remote, remoteGroup),
      ]);

  group('SecureChannel', () {
    test('carries messages both ways and in order', () async {
      final channels = await openBoth(sharedGroup, sharedGroup);
      final a = channels.first;
      final b = channels.last;

      await a.send(bytes([1]));
      await a.send(bytes([2, 3]));
      await b.send(bytes([4]));
      await a.close();

      expect(await b.messages.toList(), [
        [1],
        [2, 3],
      ]);
      expect(await a.messages.toList(), [
        [4],
      ]);
    });

    test('lets no message through to another group', () async {
      final channels = await openBoth(sharedGroup, Group.create());
      final b = channels.last;

      await channels.first.send(bytes([1]));

      expect(await b.messages.toList(), isEmpty);
      await expectLater(b.done, completes);
    });

    test('closes on a message that it cannot decrypt', () async {
      final opening = SecureChannel.open(pair.local, sharedGroup);
      await pair.remote.send(bytes([1, ...List.filled(32, 7)]));
      final channel = await opening;

      await pair.remote.send(bytes(List.filled(40, 9)));

      expect(await channel.messages.toList(), isEmpty);
    });

    test('closes when a message comes twice', () async {
      final channels = await Future.wait([
        SecureChannel.open(pair.local, sharedGroup),
        SecureChannel.open(DoublingConnection(pair.remote), sharedGroup),
      ]);

      await channels.last.send(bytes([1]));

      expect(await channels.first.messages.toList(), [
        [1],
      ]);
    });

    test('fails to open when the other side is no secure channel', () async {
      final opening = SecureChannel.open(pair.local, sharedGroup);

      await pair.remote.send(bytes([2, ...List.filled(32, 7)]));

      await expectLater(opening, throwsA(isA<ConnectionClosedException>()));
    });

    test('fails to open when its own random number comes back', () async {
      final opening = SecureChannel.open(pair.local, sharedGroup);

      await pair.remote.send(await pair.remote.messages.first);

      await expectLater(opening, throwsA(isA<ConnectionClosedException>()));
    });

    test('rejects a message too long with its tag and keeps working', () async {
      final network = InMemoryNetwork();
      final a = InMemoryTransport(network, address: 'a', maxMessageSize: 100);
      final b = InMemoryTransport(network, address: 'b', maxMessageSize: 100);
      await a.start(advertiseAs: const TransportId('group'));
      await b.start(advertiseAs: const TransportId('group'));
      final channels = await Future.wait([
        a
            .connect(const NearbyEndpoint('b'))
            .then((connection) => SecureChannel.open(connection, sharedGroup)),
        b.incoming.first.then(
          (connection) => SecureChannel.open(connection, sharedGroup),
        ),
      ]);

      expect(channels.first.send(Uint8List(85)), throwsArgumentError);
      await channels.first.send(Uint8List(84));
      await channels.first.close();

      expect(await channels.last.messages.toList(), [Uint8List(84)]);
    });
  });
}
