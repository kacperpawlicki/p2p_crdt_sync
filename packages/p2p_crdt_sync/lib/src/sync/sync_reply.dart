import '../data/document/document_state.dart';

/// What a replica sends to a peer after learning which changes the peer has
/// seen.
sealed class SyncReply {
  const SyncReply();
}

final class NothingToSend extends SyncReply {
  const NothingToSend();
}

/// The deltas must be applied together, as one change.
final class SendDeltas extends SyncReply {
  final List<DocumentState> deltas;

  const SendDeltas(this.deltas);
}

final class SendFullState extends SyncReply {
  final DocumentState state;

  const SendFullState(this.state);
}
