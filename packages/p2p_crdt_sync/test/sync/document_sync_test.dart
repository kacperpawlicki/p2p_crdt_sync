import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/data/document/field_type_conflict_exception.dart';
import 'package:p2p_crdt_sync/src/io/codec/document_codec.dart';
import 'package:p2p_crdt_sync/src/sync/delta_buffer.dart';
import 'package:p2p_crdt_sync/src/sync/document_sync.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/sync_message.dart';
import 'package:test/test.dart';

DocumentSync newReplica(int id) =>
    DocumentSync('doc', Document(ReplicaId(id)), newBuffer());

DeltaBuffer newBuffer() => DeltaBuffer(sizeOf: encodedSize);

void receive(DocumentSync replica, SyncMessage reply) {
  switch (reply) {
    case DeltasMessage():
      replica.receiveDeltas(reply);
    case FullStateMessage():
      replica.receiveFullState(reply);
    case HelloMessage():
    case SummaryMessage():
      fail('Not a reply: $reply');
  }
}

/// Gives every replica the same few elements, so that a few new changes are
/// smaller than the full state.
void shareBase(List<DocumentSync> replicas) {
  final first = replicas.first;
  for (var i = 0; i < 5; i++) {
    first.change((document) => document.addToSet('tags', IntValue(i)));
  }
  for (final replica in replicas.skip(1)) {
    receive(replica, first.replyTo(replica.summary()));
  }
}

Matcher isDeltas(int count) => isA<DeltasMessage>().having(
  (message) => message.deltas,
  'deltas',
  hasLength(count),
);

void main() {
  final x = StringValue('x');
  final y = StringValue('y');

  group('DocumentSync', () {
    test('replies with no deltas to a peer that has everything', () {
      final a = newReplica(1);
      final b = newReplica(2);
      shareBase([a, b]);

      expect(a.replyTo(b.summary()), isDeltas(0));
      expect(b.replyTo(a.summary()), isDeltas(0));
    });

    test('replies with its own recent changes as deltas', () {
      final a = newReplica(1);
      final b = newReplica(2);
      shareBase([a, b]);
      a.change((document) => document.addToSet('tags', x));

      final reply = a.replyTo(b.summary());
      receive(b, reply);

      expect(reply, isDeltas(1));
      expect(b.document.state, a.document.state);
    });

    test('passes received deltas on to the next replica', () {
      final a = newReplica(1);
      final b = newReplica(2);
      final c = newReplica(3);
      shareBase([a, b, c]);
      a.change((document) => document.addToSet('tags', x));
      receive(b, a.replyTo(b.summary()));

      final reply = b.replyTo(c.summary());
      receive(c, reply);

      expect(reply, isDeltas(1));
      expect(c.document.state, a.document.state);
    });

    test('replies with the full state when the buffer lacks changes', () {
      final a = newReplica(1);
      final b = newReplica(2);
      shareBase([a, b]);
      a.change((document) => document.addToSet('tags', x));
      final restarted = DocumentSync('doc', a.document, newBuffer());

      final reply = restarted.replyTo(b.summary());
      receive(b, reply);

      expect(reply, isA<FullStateMessage>());
      expect(b.document.state, a.document.state);
    });

    test('applies no delta of a reply when one of them conflicts', () {
      final a = newReplica(1);
      final b = newReplica(2);
      final tagsDelta = a.change((document) => document.addToSet('tags', x));
      final titleDelta = a.change((document) => document.addToSet('title', x));
      b.change((document) => document.writeRegister('title', y));
      final before = b.document.state;

      expect(
        () => b.receiveDeltas(DeltasMessage('doc', [tagsDelta!, titleDelta!])),
        throwsA(isA<FieldTypeConflictException>()),
      );
      expect(b.document.state, before);
    });
  });
}
