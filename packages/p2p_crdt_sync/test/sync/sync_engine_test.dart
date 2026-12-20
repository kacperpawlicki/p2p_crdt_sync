import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/document/field_type_conflict_exception.dart';
import 'package:p2p_crdt_sync/src/io/security/group.dart';
import 'package:p2p_crdt_sync/src/io/storage/in_memory_storage.dart';
import 'package:p2p_crdt_sync/src/io/storage/storage.dart';
import 'package:p2p_crdt_sync/src/io/transport/connection_closed_exception.dart';
import 'package:p2p_crdt_sync/src/io/transport/in_memory_transport.dart';
import 'package:p2p_crdt_sync/src/io/transport/nearby_endpoint.dart';
import 'package:p2p_crdt_sync/src/io/transport/transport.dart';
import 'package:p2p_crdt_sync/src/sync/api/nearby_peer.dart';
import 'package:p2p_crdt_sync/src/sync/api/sync_document.dart';
import 'package:p2p_crdt_sync/src/sync/document_too_large_exception.dart';
import 'package:p2p_crdt_sync/src/sync/sync_engine.dart';
import 'package:p2p_crdt_sync/src/sync/sync_mode.dart';
import 'package:test/test.dart';

import '../helpers/failing_storage.dart';
import '../helpers/seeds.dart';
import '../helpers/slow_storage.dart';
import '../helpers/test_engines.dart';

Future<SyncEngine> openEngine(Storage storage) =>
    SyncEngine.open(storage, batchDelay: Duration.zero);

Set<String> tagsOf(SyncDocument document) =>
    document.set<String>('tags').values;

void main() {
  const x = 'x';

  group('SyncEngine', () {
    test('keeps the replica of the device across restarts', () async {
      final storage = InMemoryStorage();

      await openEngine(storage);
      final saved = await storage.read('replica');
      await openEngine(storage);

      expect(saved, isNotNull);
      expect(await storage.read('replica'), same(saved));
    });

    test('opens a new document empty and each document once', () async {
      final engine = await openEngine(InMemoryStorage());

      final opened = await Future.wait([
        engine.openDocument('notes'),
        engine.openDocument('notes'),
      ]);

      expect(opened.first, same(opened.last));
      expect(tagsOf(opened.first), isEmpty);
    });

    test('saves local changes without waiting for close', () async {
      final storage = InMemoryStorage();
      final first = await openEngine(storage);
      final notes = await first.openDocument('notes');

      notes.set<String>('tags').add(x);
      await pumpEventQueue();

      final second = await openEngine(storage);
      expect(tagsOf(await second.openDocument('notes')), {x});
    });

    test('saves changes received from a peer', () async {
      final network = InMemoryNetwork();
      final storageB = InMemoryStorage();
      final a = await openTestEngine();
      final b = await openEngine(storageB);
      addTearDown(() => b.close());
      (await a.openDocument('notes')).set<String>('tags').add(x);
      await b.openDocument('notes');

      await a.start(
        InMemoryTransport(network, address: 'a'),
        group: testGroup,
        deviceName: '',
      );
      await b.start(
        InMemoryTransport(network, address: 'b'),
        group: testGroup,
        deviceName: '',
      );
      await pumpEventQueue();

      final reopened = await openEngine(storageB);
      expect(tagsOf(await reopened.openDocument('notes')), {x});
    });

    test('close waits until every change is saved', () async {
      final storage = SlowStorage(Random(0));
      final first = await openEngine(storage);
      final notes = await first.openDocument('notes');

      notes.set<String>('tags').add(x);
      await first.close();

      final second = await openEngine(storage);
      expect(tagsOf(await second.openDocument('notes')), {x});
    });

    test('reports a failed save in errors', () async {
      final storage = FailingStorage();
      final engine = await openEngine(storage);
      final notes = await engine.openDocument('notes');
      storage.failingKeys.add('document:notes');
      final firstError = engine.errors.first;

      notes.set<String>('tags').add(x);

      expect(await firstError, isA<FileSystemException>());
    });

    test('close saves the other documents when one cannot be saved', () async {
      final storage = FailingStorage();
      final first = await openEngine(storage);
      final a = await first.openDocument('a');
      final b = await first.openDocument('b');
      a.set<String>('tags').add(x);
      b.set<String>('tags').add(x);

      storage.failingKeys.add('document:a');
      await expectLater(first.close(), throwsA(isA<FileSystemException>()));

      final second = await openEngine(storage);
      expect(tagsOf(await second.openDocument('b')), {x});
    });

    test('close saves the documents when another one fails to open', () async {
      final storage = FailingStorage()..failingKeys.add('document:a');
      final first = await openEngine(storage);
      final b = await first.openDocument('b');
      b.set<String>('tags').add(x);

      final opening = expectLater(
        first.openDocument('a'),
        throwsA(isA<FileSystemException>()),
      );
      await first.close();
      await opening;

      final second = await openEngine(storage);
      expect(tagsOf(await second.openDocument('b')), {x});
    });

    test('opens a document again after it failed to open', () async {
      final storage = FailingStorage()..failingKeys.add('document:notes');
      final engine = await openEngine(storage);
      await expectLater(
        engine.openDocument('notes'),
        throwsA(isA<FileSystemException>()),
      );

      storage.failingKeys.clear();

      expect(tagsOf(await engine.openDocument('notes')), isEmpty);
    });
  });

  group('SyncEngine connections', () {
    late InMemoryNetwork network;

    setUp(() {
      network = InMemoryNetwork();
    });

    Future<SyncDocument> notesWith(SyncEngine engine, String tag) async {
      final notes = await engine.openDocument('notes');
      notes.set<String>('tags').add(tag);
      return notes;
    }

    Future<void> start(SyncEngine engine, Transport transport) =>
        engine.start(transport, group: testGroup, deviceName: 'device');

    InMemoryTransport transportAt(String address) =>
        InMemoryTransport(network, address: address);

    test('two engines that meet end with the same document', () async {
      final a = await openTestEngine();
      final b = await openTestEngine();
      final notesA = await notesWith(a, 'a');
      final notesB = await notesWith(b, 'b');

      await start(a, transportAt('a'));
      await start(b, transportAt('b'));
      await pumpEventQueue();

      expect(tagsOf(notesA), {'a', 'b'});
      expect(tagsOf(notesB), {'a', 'b'});
    });

    test('three engines that meet end with the same document', () async {
      final engines = <SyncEngine>[];
      final notes = <SyncDocument>[];
      for (var i = 0; i < 3; i++) {
        final engine = await openTestEngine();
        engines.add(engine);
        notes.add(await notesWith(engine, '$i'));
      }

      for (var i = 0; i < 3; i++) {
        await start(engines[i], transportAt('$i'));
      }
      await pumpEventQueue();

      for (final copy in notes) {
        expect(tagsOf(copy), {'0', '1', '2'});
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

        await start(await openTestEngine(), transportA);
        await start(await openTestEngine(), transportB);
        await pumpEventQueue(times: 100);

        expect(transportA.openConnections, 1);
        expect(transportB.openConnections, 1);
      });
    });

    test('reports a field of another type in errors', () async {
      final a = await openTestEngine();
      final b = await openTestEngine();
      (await a.openDocument('notes')).value<String>('title').write(x);
      (await b.openDocument('notes')).set<String>('title').add(x);
      final firstError = Future.any([a.errors.first, b.errors.first]);

      await start(a, transportAt('a'));
      await start(b, transportAt('b'));

      expect(await firstError, isA<FieldTypeConflictException>());
    });

    test('ends the connections of a closed engine quietly', () async {
      final a = await openTestEngine();
      final b = await openTestEngine();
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
        notesA.set<String>('base').add('element $i');
      }
      await pumpEventQueue();
      final sentByA = transportA.sentMessages;
      final sentByB = transportB.sentMessages;

      for (var i = 0; i < 3; i++) {
        notesA.set<String>('tags').add('$i');
      }
      await pumpEventQueue();

      expect(tagsOf(notesB), {'0', '1', '2'});
      expect(transportA.sentMessages - sentByA, 1);
      expect(transportB.sentMessages - sentByB, 0);
    });

    test('passes changes on to devices out of reach', () async {
      await startedEngine(transportAt('b', maxConnections: 2));
      final a = await startedEngine(transportAt('a', maxConnections: 1));
      final c = await startedEngine(transportAt('c', maxConnections: 1));
      final notesA = await a.openDocument('notes');
      final notesC = await c.openDocument('notes');

      notesA.set<String>('tags').add(x);
      await pumpEventQueue();

      expect(tagsOf(notesC), {x});
    });

    test('keeps syncing when a document does not fit in a message', () async {
      final a = await startedEngine(
        InMemoryTransport(network, address: 'a', maxMessageSize: 300),
        documentIds: ['notes', 'large'],
      );
      final b = await startedEngine(
        transportAt('b'),
        documentIds: ['notes', 'large'],
      );
      final errors = <Object>[];
      a.errors.listen(errors.add);
      final text = (await a.openDocument('large')).value<String>('text');

      for (var length = 0; length <= 400; length += 10) {
        text.write(x * length);
        await pumpEventQueue();
      }
      (await a.openDocument('notes')).set<String>('tags').add(x);
      await pumpEventQueue();

      expect(errors, isNotEmpty);
      expect(errors, everyElement(isA<DocumentTooLargeException>()));
      expect(tagsOf(await b.openDocument('notes')), {x});

      text.write('short');
      await pumpEventQueue();
      final received = await b.openDocument('large');
      expect(received.value<String>('text').value, 'short');
    });

    test('syncs a document opened after connecting', () async {
      final a = await startedEngine(transportAt('a'), documentIds: []);
      final b = await startedEngine(transportAt('b'), documentIds: []);

      final tasksA = await a.openDocument('tasks');
      tasksA.set<String>('tags').add(x);
      final tasksB = await b.openDocument('tasks');
      await pumpEventQueue();

      expect(tagsOf(tasksB), {x});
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
      notesB.set<String>('tags').add(x);
      await pumpEventQueue();

      expect(transportA.openConnections, 1);
      expect(tagsOf(notesA), {x});
    });

    test('tries a failed connection again once there is room', () async {
      final a = await startedEngine(transportAt('a', maxConnections: 1));
      final b = await startedEngine(transportAt('b', maxConnections: 1));
      (await b.openDocument('notes')).set<String>('tags').add(x);
      final c = await startedEngine(transportAt('c', maxConnections: 1));
      final notesC = await c.openDocument('notes');
      expect(tagsOf(notesC), isEmpty);

      await a.close();
      await pumpEventQueue(times: 100);

      expect(tagsOf(notesC), {x});
    });

    test('leaves a connected device alone when it is found again', () async {
      final transportA = CountingTransport(transportAt('a'));
      final transportB = CountingTransport(transportAt('b'));
      await startedEngine(transportA);
      await startedEngine(transportB);
      final attemptsA = transportA.attempts;
      final attemptsB = transportB.attempts;

      for (var i = 0; i < 10; i++) {
        transportA.reportAgain();
        transportB.reportAgain();
        await pumpEventQueue();
      }

      expect(transportA.attempts, attemptsA);
      expect(transportB.attempts, attemptsB);
      expect(transportA.openConnections, 1);
    });

    test(
      'waits before the next attempt when a device is found again',
      () async {
        await startedEngine(transportAt('a', maxConnections: 1));
        await startedEngine(transportAt('b'));
        final transportC = CountingTransport(transportAt('c'));
        final c = await openEngine(InMemoryStorage());
        await c.start(transportC, group: testGroup, deviceName: 'c');
        await pumpEventQueue();
        final attempts = transportC.attempts;

        transportC.reportAgain();
        await pumpEventQueue();

        expect(transportC.attempts, attempts);
        await c.close();
      },
    );

    test('drops a device that connects and says nothing', () async {
      final a = await SyncEngine.open(
        InMemoryStorage(),
        helloTimeout: const Duration(milliseconds: 10),
      );
      addTearDown(a.close);
      await a.start(transportAt('a'), group: testGroup, deviceName: 'a');
      final silent = transportAt('b');
      await silent.start(advertiseAs: testGroup.transportId);

      final connection = await silent.connect(await silent.nearby.first);

      await connection.done.timeout(const Duration(seconds: 1));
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

  group('SyncEngine manual mode', () {
    late InMemoryNetwork network;

    setUp(() {
      network = InMemoryNetwork();
    });

    Future<SyncEngine> manualEngine(
      String name,
      String tag, {
      Transport? transport,
      Future<bool> Function(NearbyPeer peer)? onSyncRequest,
    }) async {
      final engine = await openTestEngine();
      (await engine.openDocument('notes')).set<String>('tags').add(tag);
      await engine.start(
        transport ?? InMemoryTransport(network, address: name),
        group: testGroup,
        deviceName: name,
        mode: SyncMode.manual,
        onSyncRequest: onSyncRequest,
      );
      await pumpEventQueue();
      return engine;
    }

    Future<Set<String>> tagsIn(SyncEngine engine) async =>
        tagsOf(await engine.openDocument('notes'));

    test('shows nearby devices but exchanges nothing by itself', () async {
      final a = await manualEngine('a', 'from a');
      await manualEngine('b', 'from b');

      expect(a.nearbyPeers.single.name, 'b');
      expect(await tagsIn(a), {'from a'});
    });

    test('syncs with a chosen device in both directions', () async {
      final a = await manualEngine('a', 'from a');
      final b = await manualEngine('b', 'from b');

      await a.syncWith(a.nearbyPeers.single);
      await pumpEventQueue();

      expect(await tagsIn(a), {'from a', 'from b'});
      expect(await tagsIn(b), {'from a', 'from b'});
    });

    test('sends later changes only while syncing live', () async {
      final a = await manualEngine('a', 'from a');
      final b = await manualEngine('b', 'from b');
      final notesA = await a.openDocument('notes');
      final peer = a.nearbyPeers.single;

      await a.syncWith(peer);
      notesA.set<String>('tags').add('after once');
      await pumpEventQueue();
      expect(await tagsIn(b), isNot(contains('after once')));

      await a.syncWith(peer, live: true);
      notesA.set<String>('tags').add('while live');
      await pumpEventQueue();
      expect(await tagsIn(b), contains('while live'));

      a.stopLiveSync(peer);
      notesA.set<String>('tags').add('after stop');
      await pumpEventQueue();
      expect(await tagsIn(b), isNot(contains('after stop')));
    });

    test('goes on syncing live after the connection breaks', () async {
      final transportA = CountingTransport(
        InMemoryTransport(network, address: 'a'),
      );
      final a = await manualEngine('a', 'from a', transport: transportA);
      final b = await manualEngine('b', 'from b');
      final notesA = await a.openDocument('notes');
      await a.syncWith(a.nearbyPeers.single, live: true);

      await transportA.breakConnections();
      notesA.set<String>('tags').add('while apart');
      await pumpEventQueue();
      expect(await tagsIn(b), contains('while apart'));

      notesA.set<String>('tags').add('together again');
      await pumpEventQueue();
      expect(await tagsIn(b), contains('together again'));
    });

    test('does not start syncing live with a device that refuses', () async {
      var asked = 0;
      final a = await manualEngine('a', 'from a');
      final b = await manualEngine(
        'b',
        'from b',
        onSyncRequest: (_) async {
          asked++;
          return false;
        },
      );

      await expectLater(
        a.syncWith(a.nearbyPeers.single, live: true),
        throwsA(isA<ConnectionClosedException>()),
      );
      await pumpEventQueue(times: 100);

      expect(a.nearbyPeers, isNotEmpty);
      expect(asked, 1);
      expect(await tagsIn(b), {'from b'});
    });

    test('reports a live change of a field with another type', () async {
      final a = await manualEngine('a', 'from a');
      final b = await manualEngine('b', 'from b');
      // Reading the field is enough to settle its type on this device.
      (await b.openDocument('notes')).value<String>('title').value;
      final firstError = b.errors.first;

      await a.syncWith(a.nearbyPeers.single, live: true);
      (await a.openDocument('notes')).set<String>('title').add(x);

      expect(await firstError, isA<FieldTypeConflictException>());
    });

    test('syncs now with every device nearby', () async {
      final a = await manualEngine('a', 'from a');
      await manualEngine('b', 'from b');
      await manualEngine('c', 'from c');

      await a.syncNow();

      expect(await tagsIn(a), {'from a', 'from b', 'from c'});
    });

    test('tells when a device leaves', () async {
      final a = await manualEngine('a', 'from a');
      final b = await manualEngine('b', 'from b');
      final peer = a.nearbyPeers.single;
      final changed = a.peersChanged.first;

      await b.close();
      await changed;

      expect(a.nearbyPeers, isEmpty);
      expect(a.syncWith(peer), throwsA(isA<ConnectionClosedException>()));
    });

    test('asks the app once about a device that it accepts', () async {
      final asked = <String>[];
      final transportA = CountingTransport(
        InMemoryTransport(network, address: 'a'),
      );
      final a = await manualEngine('a', 'from a', transport: transportA);
      final b = await manualEngine(
        'b',
        'from b',
        onSyncRequest: (peer) async {
          asked.add(peer.name);
          return true;
        },
      );

      await a.syncWith(a.nearbyPeers.single);
      await a.syncWith(a.nearbyPeers.single);
      await transportA.breakConnections();
      await pumpEventQueue();
      await a.syncWith(a.nearbyPeers.single);
      await pumpEventQueue();

      expect(asked, ['a']);
      expect(await tagsIn(b), {'from a', 'from b'});
    });

    test('disconnects a device that the app refuses', () async {
      var asked = 0;
      final a = await manualEngine('a', 'from a');
      final b = await manualEngine(
        'b',
        'from b',
        onSyncRequest: (_) async {
          asked++;
          return false;
        },
      );

      for (var i = 0; i < 2; i++) {
        await expectLater(
          a.syncWith(a.nearbyPeers.single),
          throwsA(isA<ConnectionClosedException>()),
        );
        await pumpEventQueue();
      }

      expect(asked, 1);
      expect(await tagsIn(a), {'from a'});
      expect(await tagsIn(b), {'from b'});
    });

    test('asks the app again after its answer failed', () async {
      var asked = 0;
      final a = await manualEngine('a', 'from a');
      final b = await manualEngine(
        'b',
        'from b',
        onSyncRequest: (_) async {
          asked++;
          if (asked == 1) throw StateError('no answer');
          return true;
        },
      );
      await expectLater(
        a.syncWith(a.nearbyPeers.single),
        throwsA(isA<ConnectionClosedException>()),
      );
      await pumpEventQueue();

      await a.syncWith(a.nearbyPeers.single);
      await pumpEventQueue();

      expect(asked, 2);
      expect(await tagsIn(b), {'from a', 'from b'});
    });

    test('accepts a refused device after syncing with it itself', () async {
      final transportA = CountingTransport(
        InMemoryTransport(network, address: 'a'),
      );
      final a = await manualEngine('a', 'from a', transport: transportA);
      final b = await manualEngine(
        'b',
        'from b',
        onSyncRequest: (_) async => false,
      );
      await expectLater(
        a.syncWith(a.nearbyPeers.single),
        throwsA(isA<ConnectionClosedException>()),
      );
      await pumpEventQueue();

      await b.syncWith(b.nearbyPeers.single);
      await transportA.breakConnections();
      await pumpEventQueue();
      (await a.openDocument('notes')).set<String>('tags').add('later');
      await a.syncWith(a.nearbyPeers.single);
      await pumpEventQueue();

      expect(await tagsIn(b), {'from a', 'from b', 'later'});
    });

    test('does not ask when this device started the exchange', () async {
      final asked = <String>[];
      final a = await manualEngine(
        'a',
        'from a',
        onSyncRequest: (peer) async {
          asked.add(peer.name);
          return true;
        },
      );
      await manualEngine('b', 'from b');

      await a.syncWith(a.nearbyPeers.single);
      await pumpEventQueue();

      expect(asked, isEmpty);
      expect(await tagsIn(a), {'from a', 'from b'});
    });

    test('does not ask in the automatic mode', () async {
      final asked = <String>[];
      final engines = <SyncEngine>[];
      for (final name in ['a', 'b']) {
        final engine = await openTestEngine();
        (await engine.openDocument('notes')).set<String>('tags').add(name);
        await engine.start(
          InMemoryTransport(network, address: name),
          group: testGroup,
          deviceName: name,
          onSyncRequest: (peer) async {
            asked.add(peer.name);
            return false;
          },
        );
        engines.add(engine);
      }
      await pumpEventQueue();

      expect(asked, isEmpty);
      expect(await tagsIn(engines.first), {'a', 'b'});
    });

    test('syncs now also in the automatic mode', () async {
      final a = await startedEngine(InMemoryTransport(network, address: 'a'));
      final b = await startedEngine(InMemoryTransport(network, address: 'b'));
      (await b.openDocument('notes')).set<String>('tags').add(x);

      await a.syncNow();

      expect(await tagsIn(a), {x});
    });
  });

  group('SyncEngine security', () {
    late InMemoryNetwork network;

    setUp(() {
      network = InMemoryNetwork();
    });

    bool containsBytes(List<int> bytes, List<int> part) {
      for (var start = 0; start + part.length <= bytes.length; start++) {
        var matches = true;
        for (var i = 0; i < part.length && matches; i++) {
          matches = bytes[start + i] == part[i];
        }
        if (matches) return true;
      }
      return false;
    }

    test('sends nothing readable to the transport', () async {
      final transportA = CountingTransport(
        InMemoryTransport(network, address: 'a'),
      );
      final a = await startedEngine(transportA, deviceName: 'secret phone');
      final b = await startedEngine(InMemoryTransport(network, address: 'b'));

      (await a.openDocument('notes')).set<String>('tags').add('secret note');
      await pumpEventQueue();

      expect(tagsOf(await b.openDocument('notes')), {'secret note'});
      for (final message in transportA.sentBytes) {
        expect(containsBytes(message, utf8.encode('secret note')), isFalse);
        expect(containsBytes(message, utf8.encode('secret phone')), isFalse);
      }
    });

    test('disconnects a device without the group key', () async {
      final a = await startedEngine(InMemoryTransport(network, address: 'a'));
      final errors = <Object>[];
      a.errors.listen(errors.add);
      final stranger = InMemoryTransport(network, address: 'stranger');
      await stranger.start(advertiseAs: testGroup.transportId);

      final connection = await stranger.connect(const NearbyEndpoint('a'));
      await connection.send(Uint8List.fromList([1, ...List.filled(32, 7)]));
      await connection.send(Uint8List.fromList(List.filled(40, 9)));

      await expectLater(connection.done, completes);
      expect(a.nearbyPeers, isEmpty);
      expect(errors, isEmpty);
    });

    test('does not meet devices of another group', () async {
      final a = await startedEngine(InMemoryTransport(network, address: 'a'));
      final b = await openTestEngine();
      (await b.openDocument('notes')).set<String>('tags').add(x);
      await b.start(
        InMemoryTransport(network, address: 'b'),
        group: Group.create(),
        deviceName: 'b',
      );
      await pumpEventQueue();

      expect(a.nearbyPeers, isEmpty);
      expect(tagsOf(await a.openDocument('notes')), isEmpty);
    });
  });
}
