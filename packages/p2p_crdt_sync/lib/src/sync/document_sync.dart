import '../data/document/document.dart';
import '../data/document/document_state.dart';
import 'delta_buffer.dart';
import 'document_saver.dart';
import 'protocol/sync_message.dart';
import 'sync_reply.dart';

/// A document together with its delta buffer. It answers the summaries of
/// peers and applies their replies.
final class DocumentSync {
  final String documentId;
  final Document document;
  final DeltaBuffer _buffer;
  final DocumentSaver? _saver;
  final void Function()? _onChange;

  /// [onChange] runs after a local change and after changes from a peer are
  /// applied.
  DocumentSync(
    this.documentId,
    this.document,
    this._buffer, {
    DocumentSaver? saver,
    void Function()? onChange,
  }) : _saver = saver,
       _onChange = onChange;

  Future<void> save() async {
    await _saver?.save(document);
  }

  SummaryMessage summary() =>
      SummaryMessage(documentId, document.state.context);

  /// Always replies, with no deltas when the peer already has everything.
  SyncMessage replyTo(SummaryMessage summary) {
    final reply = _buffer.replyTo(summary.context, document.state);
    switch (reply) {
      case NothingToSend():
        return DeltasMessage(documentId, const []);
      case SendDeltas():
        return DeltasMessage(documentId, reply.deltas);
      case SendFullState():
        return FullStateMessage(documentId, reply.state);
    }
  }

  /// [operation] changes the document and returns its delta, or `null` when
  /// it changes nothing.
  DocumentState? change(DocumentState? Function(Document document) operation) {
    final before = document.state.context;
    final delta = operation(document);
    if (delta != null) {
      _buffer.add(delta, before);
      _onChange?.call();
    }
    return delta;
  }

  void receiveDeltas(DeltasMessage message) {
    if (message.deltas.isEmpty) return;
    final before = document.state.context;
    // The deltas are applied as one change, never only some of them.
    document.apply(_mergeAll(message.deltas));
    _buffer.addAll(message.deltas, before);
    _onChange?.call();
  }

  void receiveFullState(FullStateMessage message) {
    document.apply(message.state);
    _onChange?.call();
  }

  DocumentState _mergeAll(List<DocumentState> deltas) {
    var merged = DocumentState.empty;
    for (final delta in deltas) {
      merged = merged.merge(delta);
    }
    return merged;
  }
}
