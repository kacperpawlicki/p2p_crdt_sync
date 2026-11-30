import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:p2p_crdt_sync/src/sync/sync_reply.dart';
import 'package:test/test.dart';

import '../helpers/document_generator.dart';
import '../helpers/generators.dart';
import '../helpers/seeds.dart';
import '../helpers/syncing_replica.dart';

final class SentReply {
  final SyncingReplica peer;
  final SyncReply reply;

  SentReply(this.peer, this.reply);
}

void main() {
  final a = ReplicaId(1);
  final b = ReplicaId(2);
  final c = ReplicaId(3);
  final milk = StringValue('milk');
  final bread = StringValue('bread');
  final tea = StringValue('tea');

  group('DeltaBuffer', () {
    test('has nothing to send to a peer that knows everything', () {
      final source = SyncingReplica(a)..change((d) => d.addToSet('tags', milk));
      final peer = SyncingReplica(b)..document.apply(source.state);

      expect(source.replyTo(peer), isA<NothingToSend>());
    });

    test('answers with the deltas a peer lacks', () {
      final source = SyncingReplica(a);
      final first = source.change((d) => d.addToSet('tags', milk))!;
      final second = source.change((d) => d.addToSet('tags', bread))!;
      final third = source.change((d) => d.writeRegister('title', tea))!;
      final peer = SyncingReplica(b)..document.apply(first);

      final reply = source.replyTo(peer);

      expect(reply, isA<SendDeltas>());
      expect((reply as SendDeltas).deltas, [second, third]);
    });

    test('drops the oldest deltas beyond the count limit', () {
      final source = SyncingReplica(a, maxCount: 2);
      final first = source.change((d) => d.addToSet('tags', milk))!;
      source
        ..change((d) => d.addToSet('tags', bread))
        ..change((d) => d.addToSet('tags', tea));

      expect(source.replyTo(SyncingReplica(b)), isA<SendFullState>());
      final peer = SyncingReplica(b)..document.apply(first);
      expect((source.replyTo(peer) as SendDeltas).deltas, hasLength(2));
    });

    test('drops the oldest deltas beyond the byte limit', () {
      final source = SyncingReplica(
        a,
        maxBytes: 25,
        sizeOf: (state) => 10 * dotCount(state),
      );
      final first = source.change((d) => d.addToSet('tags', milk))!;
      source
        ..change((d) => d.addToSet('tags', bread))
        ..change((d) => d.addToSet('tags', tea));

      expect(source.replyTo(SyncingReplica(b)), isA<SendFullState>());
      final peer = SyncingReplica(b)..document.apply(first);
      expect((source.replyTo(peer) as SendDeltas).deltas, hasLength(2));
    });

    test('does not keep a delta larger than the byte limit', () {
      final source = SyncingReplica(a, maxBytes: 1);
      final first = source.change((d) => d.addToSet('tags', milk))!;
      source.change(
        (d) => d.putRecord('items', milk, {'name': milk, 'bought': milk}),
      );
      final peer = SyncingReplica(b)..document.apply(first);

      expect(source.replyTo(peer), isA<SendFullState>());
      expect(source.replyTo(SyncingReplica(b)), isA<SendFullState>());
    });

    test('ignores a delta that adds no dot', () {
      final source = SyncingReplica(a, maxCount: 2);
      final first = source.change((d) => d.addToSet('tags', milk))!;
      final second = source.change((d) => d.addToSet('tags', bread))!;

      source.receiveDeltas([second]);

      expect((source.replyTo(SyncingReplica(b)) as SendDeltas).deltas, [
        first,
        second,
      ]);
    });

    test('sends the full state for dots that came in a full state', () {
      final other = SyncingReplica(b)..change((d) => d.addToSet('tags', milk));
      final source = SyncingReplica(a)
        ..receive(SendFullState(other.state))
        ..change((d) => d.addToSet('tags', bread));

      expect(source.replyTo(SyncingReplica(c)), isA<SendFullState>());
      expect(source.replyTo(other), isA<SendDeltas>());
    });

    test('sends the full state when it is smaller than the deltas', () {
      late final SyncingReplica source;
      source = SyncingReplica(
        a,
        sizeOf: (state) => identical(state, source.state) ? 1 : 100,
      );
      source.change((d) => d.writeRegister('title', milk));

      expect(source.replyTo(SyncingReplica(b)), isA<SendFullState>());
    });

    test('sends a record write with several dots once', () {
      final source = SyncingReplica(a)
        ..change(
          (d) => d.putRecord('items', milk, {'name': milk, 'bought': milk}),
        );

      final reply = source.replyTo(SyncingReplica(b)) as SendDeltas;

      expect(reply.deltas, hasLength(1));
    });

    test('relays the deltas it has received', () {
      final origin = SyncingReplica(a)
        ..change((d) => d.addToSet('tags', milk))
        ..change((d) => d.writeRegister('title', bread));
      final relay = SyncingReplica(b);
      final peer = SyncingReplica(c);

      relay.receive(origin.replyTo(relay));
      final reply = relay.replyTo(peer);

      expect(reply, isA<SendDeltas>());
      peer.receive(reply);
      expect(peer.state, origin.state);
    });
  });

  group('DeltaBuffer properties', () {
    test('a delta reply brings a peer exactly what the full state would', () {
      var deltaReplies = 0;
      var fullReplies = 0;

      forAllSeeds((random) {
        final replicas = [
          for (final id in testReplicas)
            SyncingReplica(id, maxCount: 1 + random.nextInt(8)),
        ];
        final sent = <SentReply>[];

        void session(SyncingReplica source, SyncingReplica peer) {
          final reply = source.replyTo(peer);
          final expected = peer.state.merge(source.state);
          switch (reply) {
            case NothingToSend():
              expect(expected, peer.state);
            case SendDeltas():
              deltaReplies++;
              expect(mergeAll(peer.state, reply.deltas), expected);
            case SendFullState():
              fullReplies++;
          }
          peer.receive(reply);
          sent.add(SentReply(peer, reply));
        }

        for (var step = 0; step < 60; step++) {
          final replica = replicas[random.nextInt(replicas.length)];
          replica.time += random.nextInt(21) - 5;
          switch (random.nextInt(4)) {
            case 0 || 1:
              replica.change((d) => randomChange(d, random));
            case 2:
              // A reply may arrive again or late, but only as a whole and
              // only at the peer it was made for.
              if (sent.isNotEmpty) {
                final again = sent[random.nextInt(sent.length)];
                again.peer.receive(again.reply);
              }
            default:
              session(replica, replicas[random.nextInt(replicas.length)]);
          }
        }

        for (var round = 0; round < 3; round++) {
          for (final source in replicas) {
            for (final peer in replicas) {
              session(source, peer);
            }
          }
        }
        for (final replica in replicas) {
          expect(replica.state, replicas.first.state);
        }
      });

      expect(deltaReplies, greaterThan(0));
      expect(fullReplies, greaterThan(0));
    });
  });
}
