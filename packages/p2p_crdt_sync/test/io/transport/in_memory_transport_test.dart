import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/io/transport/connection.dart';
import 'package:p2p_crdt_sync/src/io/transport/connection_closed_exception.dart';
import 'package:p2p_crdt_sync/src/io/transport/connection_failed_exception.dart';
import 'package:p2p_crdt_sync/src/io/transport/in_memory_transport.dart';
import 'package:p2p_crdt_sync/src/io/transport/nearby_endpoint.dart';
import 'package:p2p_crdt_sync/src/io/transport/transport_id.dart';
import 'package:test/test.dart';

const firstGroup = TransportId('group-1');
const secondGroup = TransportId('group-2');

final throwsConnectionClosed = throwsA(isA<ConnectionClosedException>());
final throwsConnectionFailed = throwsA(isA<ConnectionFailedException>());

Uint8List bytes(List<int> values) => Uint8List.fromList(values);

void main() {
  late InMemoryNetwork network;

  setUp(() {
    network = InMemoryNetwork();
  });

  Future<InMemoryTransport> started(
    String address, {
    TransportId group = firstGroup,
    int maxMessageSize = InMemoryTransport.defaultMaxMessageSize,
    int maxConnections = InMemoryTransport.defaultMaxConnections,
  }) async {
    final transport = InMemoryTransport(
      network,
      address: address,
      maxMessageSize: maxMessageSize,
      maxConnections: maxConnections,
    );
    await transport.start(advertiseAs: group);
    return transport;
  }

  group('discovery', () {
    test('reports every other transport in the same group once', () async {
      final a = await started('a');
      final b = await started('b');
      final c = await started('c');
      final d = await started('d', group: secondGroup);

      for (final transport in [a, b, c, d]) {
        await transport.stop();
      }

      expect(await a.nearby.toList(), [
        const NearbyEndpoint('b'),
        const NearbyEndpoint('c'),
      ]);
      expect(await b.nearby.toList(), [
        const NearbyEndpoint('a'),
        const NearbyEndpoint('c'),
      ]);
      expect(await c.nearby.toList(), [
        const NearbyEndpoint('a'),
        const NearbyEndpoint('b'),
      ]);
      expect(await d.nearby.toList(), isEmpty);
    });

    test('does not report a stopped transport', () async {
      final a = await started('a');
      await a.stop();
      final b = await started('b');
      await b.stop();

      expect(await b.nearby.toList(), isEmpty);
    });
  });

  group('connection', () {
    late InMemoryTransport a;
    late InMemoryTransport b;
    late Connection local;
    late Connection remote;

    setUp(() async {
      a = await started('a');
      b = await started('b');
      local = await a.connect(const NearbyEndpoint('b'));
      remote = await b.incoming.first;
    });

    test('delivers messages in both directions', () async {
      await local.send(bytes([1, 2, 3]));
      await remote.send(bytes([4]));
      await local.close();

      expect(await remote.messages.toList(), [
        [1, 2, 3],
      ]);
      expect(await local.messages.toList(), [
        [4],
      ]);
    });

    test('keeps the order of messages', () async {
      final sent = [
        for (var i = 0; i < 100; i++) bytes([i]),
      ];
      for (final message in sent) {
        await local.send(message);
      }
      await local.close();

      expect(await remote.messages.toList(), sent);
    });

    test('closing one end closes both', () async {
      await local.close();

      await expectLater(local.done, completes);
      await expectLater(remote.done, completes);
      expect(await remote.messages.toList(), isEmpty);
    });

    test('send on a closed connection fails on both ends', () async {
      await remote.close();

      expect(local.send(bytes([1])), throwsConnectionClosed);
      expect(remote.send(bytes([1])), throwsConnectionClosed);
    });

    test('close can be called again', () async {
      await local.close();
      await local.close();
      await remote.close();

      expect(remote.done, completes);
    });

    test('stopping a transport closes its connections on both ends', () async {
      await a.stop();

      await expectLater(local.done, completes);
      await expectLater(remote.done, completes);
      expect(remote.send(bytes([1])), throwsConnectionClosed);
    });
  });

  group('message size', () {
    test('accepts maxMessageSize bytes and rejects more', () async {
      final a = await started('a', maxMessageSize: 4);
      final b = await started('b');
      final local = await a.connect(const NearbyEndpoint('b'));
      final remote = await b.incoming.first;

      await local.send(bytes([1, 2, 3, 4]));
      expect(local.send(bytes([1, 2, 3, 4, 5])), throwsArgumentError);
      await local.send(bytes([6]));
      await local.close();

      expect(await remote.messages.toList(), [
        [1, 2, 3, 4],
        [6],
      ]);
    });
  });

  group('connection limit', () {
    test('refuses a connection above its own limit', () async {
      final a = await started('a', maxConnections: 2);
      await started('b');
      await started('c');
      await started('d');

      await a.connect(const NearbyEndpoint('b'));
      await a.connect(const NearbyEndpoint('c'));

      expect(a.connect(const NearbyEndpoint('d')), throwsConnectionFailed);
    });

    test('refuses a connection above the limit of the other side', () async {
      final a = await started('a');
      await started('b', maxConnections: 1);
      final c = await started('c');

      await a.connect(const NearbyEndpoint('b'));

      expect(c.connect(const NearbyEndpoint('b')), throwsConnectionFailed);
    });

    test('counts incoming connections', () async {
      final a = await started('a', maxConnections: 1);
      final b = await started('b');
      await started('c');

      await b.connect(const NearbyEndpoint('a'));

      expect(a.connect(const NearbyEndpoint('c')), throwsConnectionFailed);
    });

    test('frees a place when a connection closes', () async {
      final a = await started('a', maxConnections: 1);
      await started('b');

      final connection = await a.connect(const NearbyEndpoint('b'));
      await connection.close();

      expect(a.connect(const NearbyEndpoint('b')), completes);
    });

    test('allows more than one connection between two transports', () async {
      final a = await started('a');
      final b = await started('b');

      await a.connect(const NearbyEndpoint('b'));
      await a.connect(const NearbyEndpoint('b'));
      await b.connect(const NearbyEndpoint('a'));
    });
  });

  group('connect', () {
    test('fails for a transport that is not nearby', () async {
      final a = await started('a');
      final b = await started('b');
      await b.stop();
      await started('c', group: secondGroup);

      expect(a.connect(const NearbyEndpoint('a')), throwsConnectionFailed);
      expect(a.connect(const NearbyEndpoint('b')), throwsConnectionFailed);
      expect(a.connect(const NearbyEndpoint('c')), throwsConnectionFailed);
      expect(a.connect(const NearbyEndpoint('x')), throwsConnectionFailed);
    });

    test('fails before start and after stop', () async {
      final a = InMemoryTransport(network, address: 'a');
      InMemoryTransport(network, address: 'b');
      await started('c');

      expect(a.connect(const NearbyEndpoint('b')), throwsConnectionFailed);
      expect(a.connect(const NearbyEndpoint('c')), throwsConnectionFailed);
      await a.start(advertiseAs: firstGroup);
      await a.stop();
      expect(a.connect(const NearbyEndpoint('c')), throwsConnectionFailed);
    });
  });

  group('lifecycle', () {
    test('can be started only once', () async {
      final running = await started('a');
      final stopped = await started('b');
      await stopped.stop();
      final neverStarted = InMemoryTransport(network, address: 'c');
      await neverStarted.stop();

      for (final transport in [running, stopped, neverStarted]) {
        expect(
          transport.start(advertiseAs: firstGroup),
          throwsStateError,
          reason: transport.address,
        );
      }
    });

    test('stop ends nearby and incoming and can be called again', () async {
      final a = await started('a');

      await a.stop();
      await a.stop();

      expect(await a.nearby.toList(), isEmpty);
      expect(await a.incoming.toList(), isEmpty);
    });
  });
}
