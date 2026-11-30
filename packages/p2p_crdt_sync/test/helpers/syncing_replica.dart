import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/sync/delta_buffer.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/data/document/document_state.dart';
import 'package:p2p_crdt_sync/src/sync/sync_reply.dart';

import 'document_generator.dart';

/// Counts the dots of a state, as a stand-in for its encoded size.
int dotCount(DocumentState state) =>
    state.context.dotsNotIn(const DotContext()).length;

/// A document with its delta buffer: every delta it makes or receives goes
/// into the buffer, a full state does not.
final class SyncingReplica {
  final DeltaBuffer buffer;
  int time = 1000;
  late final Document document;

  SyncingReplica(
    ReplicaId id, {
    int maxCount = 64,
    int maxBytes = 32 * 1024,
    int Function(DocumentState state) sizeOf = dotCount,
  }) : buffer = DeltaBuffer(
         maxCount: maxCount,
         maxBytes: maxBytes,
         sizeOf: sizeOf,
       ) {
    document = Document(id, wallClock: () => time);
  }

  DocumentState get state => document.state;

  DocumentState? change(DocumentState? Function(Document document) operation) {
    final before = state.context;
    final delta = operation(document);
    if (delta != null) buffer.add(delta, before);
    return delta;
  }

  void receiveDeltas(List<DocumentState> deltas) {
    final before = state.context;
    document.apply(mergeAll(DocumentState.empty, deltas));
    buffer.addAll(deltas, before);
  }

  SyncReply replyTo(SyncingReplica peer) =>
      buffer.replyTo(peer.state.context, state);

  void receive(SyncReply reply) {
    switch (reply) {
      case NothingToSend():
        break;
      case SendDeltas():
        receiveDeltas(reply.deltas);
      case SendFullState():
        document.apply(reply.state);
    }
  }
}
