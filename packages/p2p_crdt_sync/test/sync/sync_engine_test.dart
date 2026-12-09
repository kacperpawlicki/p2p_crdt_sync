import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/data/document/document_state.dart';
import 'package:p2p_crdt_sync/src/data/document/field_type_conflict_exception.dart';
import 'package:p2p_crdt_sync/src/io/storage/in_memory_storage.dart';
import 'package:p2p_crdt_sync/src/io/storage/storage.dart';
import 'package:p2p_crdt_sync/src/io/transport/connection.dart';
import 'package:p2p_crdt_sync/src/io/transport/in_memory_transport.dart';
import 'package:p2p_crdt_sync/src/io/transport/nearby_endpoint.dart';
import 'package:p2p_crdt_sync/src/io/transport/transport.dart';
import 'package:p2p_crdt_sync/src/io/transport/transport_id.dart';
import 'package:p2p_crdt_sync/src/sync/document_sync.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/sync_message.dart';
import 'package:p2p_crdt_sync/src/sync/sync_engine.dart';
import 'package:test/test.dart';

import '../helpers/seeds.dart';
import '../helpers/slow_storage.dart';

/// Saves the replica of the device but no document, as if the disk were full.
final class FullDiskStorage implements Storage {
  final _inner = InMemoryStorage();

  @override
  Future<Uint8List?> read(String key) => _inner.read(key);

  @override
  Future<void> write(String key, Uint8List bytes) async {
    if (key.startsWith('document:')) {
      throw const FileSystemException('Disk full');
    }
    await _inner.write(key, bytes);
  }
}

void main() {
  final x = StringValue('x');

  group('SyncEngine', () {
    test('keeps the replica of the device across restarts', () async {
      final storage = InMemoryStorage();

      final first = await SyncEngine.open(storage, batchDelay: Duration.zero);
      final second = await SyncEngine.open(storage, batchDelay: Duration.zero);

      expect(second.replica, first.replica);
    });

    test('opens a new document empty and each document once', () async {
      final engine = await SyncEngine.open(
        InMemoryStorage(),
        batchDelay: Duration.zero,
      );

      final opened = await Future.wait([
        engine.openDocument('notes'),
        engine.openDocument('notes'),
      ]);

      expect(opened.first, same(opened.last));
      expect(opened.first.document.state, DocumentState.empty);
    });

    test('saves local changes without waiting for close', () async {
      final storage = InMemoryStorage();
      final first = await SyncEngine.open(storage, batchDelay: Duration.zero);
      final notes = await first.openDocument('notes');

      notes.change((document) => document.addToSet('tags', x));
      await pumpEventQueue();

      final second = await SyncEngine.open(storage, batchDelay: Duration.zero);
      final reopened = await second.openDocument('notes');
      expect(reopened.document.state, notes.document.state);
    });

    test('saves changes received from a peer', () async {
      final storage = InMemoryStorage();
      final first = await SyncEngine.open(storage, batchDelay: Duration.zero);
      final notes = await first.openDocument('notes');
      final delta = Document(ReplicaId(1)).addToSet('tags', x);

      notes.receiveDeltas(DeltasMessage('notes', [delta]));
      await pumpEventQueue();

      final second = await SyncEngine.open(storage, batchDelay: Duration.zero);
      final reopened = await second.openDocument('notes');
      expect(reopened.document.setElements('tags'), {x});
    });

    test('close waits until every change is saved', () async {
      final storage = SlowStorage(Random(0));
      final first = await SyncEngine.open(storage, batchDelay: Duration.zero);
      final notes = await first.openDocument('notes');

      notes.change((document) => document.addToSet('tags', x));
      await first.close();

      final second = await SyncEngine.open(storage, batchDelay: Duration.zero);
      final reopened = await second.openDocument('notes');
      expect(reopened.document.state, notes.document.state);
    });

    test('reports a failed save in errors', () async {
      final engine = await SyncEngine.open(
        FullDiskStorage(),
        batchDelay: Duration.zero,
      );
      final notes = await engine.openDocument('notes');
      final firstError = engine.errors.first;

      notes.change((document) => document.addToSet('tags', x));

      expect(await firstError, isA<FileSystemException>());
    });
  });

  group('SyncEngine connections', () {
    late InMemoryNetwork network;

    setUp(() {
      network = InMemoryNetwork();
    });

    Future<SyncEngine> newEngine() => openTestEngine();

    Future<DocumentSync> notesWith(SyncEngine engine, Value tag) async {
      final notes = await engine.openDocument('notes');
      notes.change((document) => document.addToSet('tags', tag));
      return notes;
    }

    Future<void> start(SyncEngine engine, Transport transport) =>
        engine.start(transport, advertiseAs: testGroup, deviceName: 'device');

    InMemoryTransport transportAt(String address) =>
        InMemoryTransport(network, address: address);

    test('two engines that meet end with the same document', () async {
      final a = await newEngine();
      final b = await newEngine();
      final notesA = await notesWith(a, StringValue('a'));
      final notesB = await notesWith(b, StringValue('b'));

      await start(a, transportAt('a'));
      await start(b, transportAt('b'));
      await pumpEventQueue();

      expect(notesA.document.setElements('tags'), {
        StringValue('a'),
        StringValue('b'),
      });
      expect(notesB.document.state, notesA.document.state);
    });

    test('three engines that meet end with the same document', () async {
      final engines = <SyncEngine>[];
      final notes = <DocumentSync>[];
      for (var i = 0; i < 3; i++) {
        final engine = await newEngine();
        engines.add(engine);
        notes.add(await notesWith(engine, IntValue(i)));
      }

      for (var i = 0; i < 3; i++) {
        await start(engines[i], transportAt('$i'));
      }
      await pumpEventQueue();

      for (final copy in notes) {
        expect(copy.document.setElements('tags'), hasLength(3));
        expect(copy.document.state, notes.first.document.state);
      }
    });

    test('keeps one connection when both devices connect', () async {
      await forAllSeedsAsync(count: 100, (random) async {
        // Delays make the hellos arrive in a different order on each side.
        final delayed = InMemoryNetwork.unreliable(
          random,
          breakChance: 0,
          maxDelay: 5,
        );
        final transportA = CountingTransport(
          InMemoryTransport(delayed, address: 'a'),
        );
        final transportB = CountingTransport(
          InMemoryTransport(delayed, address: 'b'),
        );

        await start(await newEngine(), transportA);
        await start(await newEngine(), transportB);
        await pumpEventQueue(times: 100);

        expect(transportA.openConnections, 1);
        expect(transportB.openConnections, 1);
      });
    });

    test('reports a field of another type in errors', () async {
      final a = await newEngine();
      final b = await newEngine();
      final notesA = await a.openDocument('notes');
      final notesB = await b.openDocument('notes');
      notesA.change((document) => document.writeRegister('title', x));
      notesB.change((document) => document.addToSet('title', x));
      final firstError = Future.any([a.errors.first, b.errors.first]);

      await start(a, transportAt('a'));
      await start(b, transportAt('b'));

      expect(await firstError, isA<FieldTypeConflictException>());
    });

    test('ends the connections of a closed engine quietly', () async {
      final a = await newEngine();
      final b = await newEngine();
      final transportB = CountingTransport(transportAt('b'));
      final errorsOfB = <Object>[];
      b.errors.listen(errorsOfB.add);
      await start(a, transportAt('a'));
      await start(b, transportB);
      await pumpEventQueue();

      await a.close();
      await pumpEventQueue();

      expect(transportB.openConnections, 0);
      expect(errorsOfB, isEmpty);
    });
  });

  group('SyncEngine changes while connected', () {
    late InMemoryNetwork network;

    setUp(() {
      network = InMemoryNetwork();
    });

    InMemoryTransport transportAt(String address, {int maxConnections = 4}) =>
        InMemoryTransport(
          network,
          address: address,
          maxConnections: maxConnections,
        );

    test('sends quick changes in one message and gets no echo', () async {
      final transportA = CountingTransport(transportAt('a'));
      final transportB = CountingTransport(transportAt('b'));
      final a = await startedEngine(transportA);
      final b = await startedEngine(transportB);
      final notesA = await a.openDocument('notes');
      final notesB = await b.openDocument('notes');
      // With a shared base, a few changes go as deltas, not the full state.
      for (var i = 0; i < 20; i++) {
        notesA.change(
          (document) => document.addToSet('base', StringValue('element $i')),
        );
      }
      await pumpEventQueue();
      final sentByA = transportA.sentMessages;
      final sentByB = transportB.sentMessages;

      for (var i = 0; i < 3; i++) {
        notesA.change((document) => document.addToSet('tags', IntValue(i)));
      }
      await pumpEventQueue();

      expect(notesB.document.state, notesA.document.state);
      expect(transportA.sentMessages - sentByA, 1);
      expect(transportB.sentMessages - sentByB, 0);
    });

    test('passes changes on to devices out of reach', () async {
      await startedEngine(transportAt('b', maxConnections: 2));
      final a = await startedEngine(transportAt('a', maxConnections: 1));
      final c = await startedEngine(transportAt('c', maxConnections: 1));
      final notesA = await a.openDocument('notes');
      final notesC = await c.openDocument('notes');

      notesA.change((document) => document.addToSet('tags', x));
      await pumpEventQueue();

      expect(notesC.document.setElements('tags'), {x});
    });

    test('syncs a document opened after connecting', () async {
      final a = await startedEngine(transportAt('a'), documentIds: []);
      final b = await startedEngine(transportAt('b'), documentIds: []);

      final tasksA = await a.openDocument('tasks');
      tasksA.change((document) => document.addToSet('tags', x));
      final tasksB = await b.openDocument('tasks');
      await pumpEventQueue();

      expect(tasksB.document.setElements('tags'), {x});
    });
  });

  group('SyncEngine reconnection', () {
    late InMemoryNetwork network;

    setUp(() {
      network = InMemoryNetwork();
    });

    InMemoryTransport transportAt(String address, {int maxConnections = 4}) =>
        InMemoryTransport(
          network,
          address: address,
          maxConnections: maxConnections,
        );

    test('connects again after a broken connection', () async {
      final transportA = CountingTransport(transportAt('a'));
      final a = await startedEngine(transportA);
      final b = await startedEngine(transportAt('b'));
      final notesA = await a.openDocument('notes');
      final notesB = await b.openDocument('notes');

      await transportA.breakConnections();
      notesB.change((document) => document.addToSet('tags', x));
      await pumpEventQueue();

      expect(transportA.openConnections, 1);
      expect(notesA.document.setElements('tags'), {x});
    });

    test('tries a failed connection again once there is room', () async {
      final a = await startedEngine(transportAt('a', maxConnections: 1));
      final b = await startedEngine(transportAt('b', maxConnections: 1));
      final notesB = await b.openDocument('notes');
      notesB.change((document) => document.addToSet('tags', x));
      final c = await startedEngine(transportAt('c', maxConnections: 1));
      final notesC = await c.openDocument('notes');
      expect(notesC.document.setElements('tags'), isEmpty);

      await a.close();
      await pumpEventQueue(times: 100);

      expect(notesC.document.setElements('tags'), {x});
    });

    test('waits twice as long after each failure, up to a limit', () {
      Duration delayAfter(int failed) => retryDelay(
        failed,
        first: const Duration(seconds: 1),
        max: const Duration(minutes: 1),
      );

      expect(delayAfter(0), const Duration(seconds: 1));
      expect(delayAfter(1), const Duration(seconds: 2));
      expect(delayAfter(3), const Duration(seconds: 8));
      expect(delayAfter(100), const Duration(minutes: 1));
    });
  });
}

const testGroup = TransportId('group');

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
}) async {
  final engine = await openTestEngine();
  for (final documentId in documentIds) {
    await engine.openDocument(documentId);
  }
  await engine.start(transport, advertiseAs: testGroup, deviceName: '');
  await pumpEventQueue();
  return engine;
}

/// Counts the open connections of a transport and the messages it sends.
final class CountingTransport implements Transport {
  final Transport _inner;
  final List<Connection> _open = [];
  int sentMessages = 0;

  CountingTransport(this._inner);

  int get openConnections => _open.length;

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
    _transport.sentMessages++;
    return _inner.send(message);
  }

  @override
  Future<void> close() => _inner.close();
}
