import 'dart:async';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/io/security/group.dart';
import 'package:p2p_crdt_sync/src/io/storage/in_memory_storage.dart';
import 'package:p2p_crdt_sync/src/io/transport/connection.dart';
import 'package:p2p_crdt_sync/src/io/transport/nearby_endpoint.dart';
import 'package:p2p_crdt_sync/src/io/transport/transport.dart';
import 'package:p2p_crdt_sync/src/io/transport/transport_id.dart';
import 'package:p2p_crdt_sync/src/sync/sync_engine.dart';
import 'package:p2p_crdt_sync/src/sync/sync_mode.dart';
import 'package:test/test.dart';

final testGroup = Group.create();

/// An engine that waits for nothing and closes after the test.
Future<SyncEngine> openTestEngine() async {
  final engine = await SyncEngine.open(
    InMemoryStorage(),
    batchDelay: Duration.zero,
    retryDelay: Duration.zero,
  );
  addTearDown(() => engine.close());
  return engine;
}

Future<SyncEngine> startedEngine(
  Transport transport, {
  List<String> documentIds = const ['notes'],
  String deviceName = '',
  SyncMode mode = SyncMode.automatic,
}) async {
  final engine = await openTestEngine();
  for (final documentId in documentIds) {
    await engine.openDocument(documentId);
  }
  await engine.start(
    transport,
    group: testGroup,
    deviceName: deviceName,
    mode: mode,
  );
  await pumpEventQueue();
  return engine;
}

/// Counts the open connections of a transport and the messages it sends.
final class CountingTransport implements Transport {
  final Transport _inner;
  final List<Connection> _open = [];
  final List<Uint8List> sentBytes = [];

  CountingTransport(this._inner);

  int get openConnections => _open.length;

  int get sentMessages => sentBytes.length;

  @override
  int get maxMessageSize => _inner.maxMessageSize;

  @override
  Stream<NearbyEndpoint> get nearby => _inner.nearby;

  @override
  Stream<Connection> get incoming =>
      _inner.incoming.map((connection) => _counted(connection));

  @override
  Future<void> start({required TransportId advertiseAs}) =>
      _inner.start(advertiseAs: advertiseAs);

  @override
  Future<Connection> connect(NearbyEndpoint endpoint) async =>
      _counted(await _inner.connect(endpoint));

  @override
  Future<void> stop() => _inner.stop();

  /// Breaks every open connection, as if the devices went out of range.
  Future<void> breakConnections() async {
    for (final connection in _open.toList()) {
      await connection.close();
    }
  }

  Connection _counted(Connection connection) {
    _open.add(connection);
    unawaited(connection.done.then((_) => _open.remove(connection)));
    return _CountedConnection(connection, this);
  }
}

final class _CountedConnection implements Connection {
  final Connection _inner;
  final CountingTransport _transport;

  _CountedConnection(this._inner, this._transport);

  @override
  Stream<Uint8List> get messages => _inner.messages;

  @override
  Future<void> get done => _inner.done;

  @override
  Future<void> send(Uint8List message) {
    _transport.sentBytes.add(message);
    return _inner.send(message);
  }

  @override
  Future<void> close() => _inner.close();
}
