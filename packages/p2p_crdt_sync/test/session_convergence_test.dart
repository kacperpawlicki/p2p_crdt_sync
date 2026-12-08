import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/data/document/document_state.dart';
import 'package:p2p_crdt_sync/src/io/codec/document_codec.dart';
import 'package:p2p_crdt_sync/src/io/storage/saved_document.dart';
import 'package:p2p_crdt_sync/src/io/storage/storage.dart';
import 'package:p2p_crdt_sync/src/io/transport/connection_closed_exception.dart';
import 'package:p2p_crdt_sync/src/io/transport/in_memory_transport.dart';
import 'package:p2p_crdt_sync/src/sync/delta_buffer.dart';
import 'package:p2p_crdt_sync/src/sync/document_saver.dart';
import 'package:p2p_crdt_sync/src/sync/document_sync.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/sync_message.dart';
import 'package:p2p_crdt_sync/src/sync/sync_session.dart';
import 'package:test/test.dart';

import 'helpers/connected_pair.dart';
import 'helpers/document_generator.dart';
import 'helpers/seeds.dart';

/// Like a file, it takes a few turns of the event loop to write, so other
/// work can happen while it saves.
final class SlowStorage implements Storage {
  final Random _random;
  final Map<String, Uint8List> _saved = {};

  SlowStorage(this._random);

  @override
  Future<Uint8List?> read(String key) async => _saved[key];

  @override
  Future<void> write(String key, Uint8List bytes) async {
    for (var i = _random.nextInt(4); i > 0; i--) {
      await Future<void>.delayed(Duration.zero);
    }
    _saved[key] = bytes;
  }
}

/// A device with its documents, a storage that survives its crashes and a
/// clock that the test moves.
final class Replica {
  final ReplicaId id;
  final List<String> documentIds;
  final int bufferSize;
  final HelloMessage hello;
  final SlowStorage storage;
  final Map<String, DocumentSync> documents = {};
  int time = 1000;

  Replica(this.id, this.documentIds, Random random, {required this.bufferSize})
    : hello = HelloMessage(id, 'device $id'),
      storage = SlowStorage(random) {
    for (final documentId in documentIds) {
      _open(documentId, null);
    }
  }

  void change(Random random) {
    final syncs = documents.values.toList();
    final sync = syncs[random.nextInt(syncs.length)];
    sync.change((document) => randomChange(document, random));
  }

  /// Makes a change after [turns] turns of the event loop, for example while
  /// a session is running.
  Future<void> changeAfter(int turns, Random random) async {
    for (var i = 0; i < turns; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    change(random);
  }

  /// Starts again from what was saved. Changes that were not saved are lost.
  Future<void> crash() async {
    for (final documentId in documentIds) {
      final bytes = await storage.read(documentId);
      _open(documentId, bytes == null ? null : decodeSavedDocument(bytes));
    }
  }

  void _open(String documentId, SavedDocument? saved) {
    final document = Document(
      id,
      state: saved?.state ?? DocumentState.empty,
      clockState: saved?.clockState,
      wallClock: () => time,
    );
    final buffer = DeltaBuffer(maxCount: bufferSize, sizeOf: encodedSize);
    final saver = DocumentSaver(storage, documentId);
    documents[documentId] = DocumentSync(
      documentId,
      document,
      buffer,
      saver: saver,
    );
  }
}

final class Totals {
  int finished = 0;
  int broken = 0;
  int crashes = 0;
}

/// Returns whether the session finished. Only a broken connection may stop it.
Future<bool> trySync(SyncSession session) async {
  try {
    await session.syncAll();
    return true;
  } on ConnectionClosedException {
    return false;
  }
}

Future<void> meet(
  Replica a,
  Replica b,
  InMemoryNetwork network,
  Totals totals,
) async {
  final pair = await connectedPair(network);
  final sessionA = SyncSession(pair.local, a.hello, a.documents);
  final sessionB = SyncSession(pair.remote, b.hello, b.documents);
  final results = await Future.wait([trySync(sessionA), trySync(sessionB)]);
  await pair.local.close();
  for (final finished in results) {
    if (finished) {
      totals.finished++;
    } else {
      totals.broken++;
    }
  }
}

/// Replicas change their documents, crash, and meet over a network that breaks
/// connections and delays messages. In the end they must hold the same state.
Future<void> runCase(Random random, Totals totals) async {
  final replicas = <Replica>[];
  final count = 3 + random.nextInt(2);
  for (var id = 1; id <= count; id++) {
    final documentIds = ['notes'];
    if (random.nextBool()) documentIds.add('tasks');
    replicas.add(
      Replica(
        ReplicaId(id),
        documentIds,
        random,
        bufferSize: 1 + random.nextInt(16),
      ),
    );
  }
  final breakChance = random.nextDouble() * 0.2;
  final maxDelay = random.nextInt(6);
  final description =
      '$count replicas, break chance ${breakChance.toStringAsFixed(2)}, '
      'max delay $maxDelay';

  final steps = 30 + random.nextInt(31);
  for (var step = 0; step < steps; step++) {
    final replica = replicas[random.nextInt(replicas.length)];
    replica.time += random.nextInt(20);
    final other = replicas[random.nextInt(replicas.length)];
    switch (random.nextInt(10)) {
      case < 5:
        replica.change(random);
      case < 9:
        if (other != replica) {
          final network = InMemoryNetwork.unreliable(
            random,
            breakChance: breakChance,
            maxDelay: maxDelay,
          );
          final changing = replica.changeAfter(random.nextInt(8), random);
          await meet(replica, other, network, totals);
          await changing;
        }
      default:
        await replica.crash();
        totals.crashes++;
    }
  }

  // Two rounds of every pair over a reliable network give every replica all
  // changes.
  for (var round = 0; round < 2; round++) {
    for (final a in replicas) {
      for (final b in replicas) {
        if (a != b) await meet(a, b, InMemoryNetwork(), totals);
      }
    }
  }

  for (final documentId in ['notes', 'tasks']) {
    final holders = <DocumentSync>[];
    for (final replica in replicas) {
      final sync = replica.documents[documentId];
      if (sync != null) holders.add(sync);
    }
    for (final sync in holders) {
      expect(
        sync.document.state,
        holders.first.document.state,
        reason: '$documentId: $description',
      );
    }
  }
}

void main() {
  group('Session convergence', () {
    test(
      'replicas converge through sessions on an unreliable network',
      () async {
        final totals = Totals();
        await forAllSeedsAsync(count: 200, (random) => runCase(random, totals));
        expect(totals.finished, isPositive);
        expect(totals.broken, isPositive);
        expect(totals.crashes, isPositive);
      },
    );

    test(
      'replicas converge through sessions on an unreliable network, '
      'many seeds',
      () async {
        final totals = Totals();
        await forAllSeedsAsync(
          count: 2000,
          (random) => runCase(random, totals),
        );
        expect(totals.finished, isPositive);
        expect(totals.broken, isPositive);
        expect(totals.crashes, isPositive);
      },
      tags: 'slow',
      timeout: const Timeout(Duration(minutes: 10)),
    );
  });
}
