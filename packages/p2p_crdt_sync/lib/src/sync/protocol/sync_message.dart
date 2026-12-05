import '../../data/change_tracking/dot_context.dart';
import '../../data/change_tracking/replica_id.dart';
import '../../data/document/document_state.dart';

/// What two devices send each other to synchronize their documents.
sealed class SyncMessage {
  const SyncMessage();
}

/// The first message on a connection: who is on the other side.
final class HelloMessage extends SyncMessage {
  final ReplicaId replica;
  final String deviceName;

  const HelloMessage(this.replica, this.deviceName);
}

/// Which changes of a document the sender already has.
final class SummaryMessage extends SyncMessage {
  final String documentId;
  final DotContext context;

  const SummaryMessage(this.documentId, this.context);
}

/// Changes to apply together, as one change. An empty list means that the
/// sender has nothing to send.
final class DeltasMessage extends SyncMessage {
  final String documentId;
  final List<DocumentState> deltas;

  const DeltasMessage(this.documentId, this.deltas);
}

final class FullStateMessage extends SyncMessage {
  final String documentId;
  final DocumentState state;

  const FullStateMessage(this.documentId, this.state);
}
