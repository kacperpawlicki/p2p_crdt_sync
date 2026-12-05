import 'dart:math';

import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/io/codec/document_codec.dart';
import 'package:p2p_crdt_sync/src/io/transport/connection_closed_exception.dart';
import 'package:p2p_crdt_sync/src/io/transport/in_memory_transport.dart';
import 'package:p2p_crdt_sync/src/sync/delta_buffer.dart';
import 'package:p2p_crdt_sync/src/sync/document_sync.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/sync_message.dart';
import 'package:p2p_crdt_sync/src/sync/sync_session.dart';
import 'package:test/test.dart';

import 'helpers/connected_pair.dart';
import 'helpers/document_generator.dart';
import 'helpers/seeds.dart';

/// A device with its documents and a clock that the test moves.
final class Replica {
  final HelloMessage hello;
  final Map<String, DocumentSync> documents = {};
  int time = 1000;

  Replica(int id, List<String> documentIds, {required int bufferSize})
    : hello = HelloMessage(ReplicaId(id), 'device $id') {
    for (final documentId in documentIds) {
      final document = Document(ReplicaId(id), wallClock: () => time);
      final buffer = DeltaBuffer(maxCount: bufferSize, sizeOf: encodedSize);
      documents[documentId] = DocumentSync(documentId, document, buffer);
    }
  }
}

final class Totals {
  int finished = 0;
  int broken = 0;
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

/// Replicas change their documents and meet over a network that breaks
/// connections and delays messages. In the end they must hold the same state.
Future<void> runCase(Random random, Totals totals) async {
  final replicas = <Replica>[];
  final count = 3 + random.nextInt(2);
  for (var id = 1; id <= count; id++) {
    final documentIds = ['notes'];
    if (random.nextBool()) documentIds.add('tasks');
    replicas.add(Replica(id, documentIds, bufferSize: 1 + random.nextInt(16)));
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
    if (random.nextBool()) {
      final documents = replica.documents.values.toList();
      final sync = documents[random.nextInt(documents.length)];
      sync.change((document) => randomChange(document, random));
    } else if (other != replica) {
      final network = InMemoryNetwork.unreliable(
        random,
        breakChance: breakChance,
        maxDelay: maxDelay,
      );
      await meet(replica, other, network, totals);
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
      },
      tags: 'slow',
      timeout: const Timeout(Duration(minutes: 10)),
    );
  });
}
