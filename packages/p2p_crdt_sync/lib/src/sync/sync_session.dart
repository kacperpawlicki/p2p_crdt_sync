import 'dart:async';
import 'dart:typed_data';

import '../io/transport/connection.dart';
import '../io/transport/connection_closed_exception.dart';
import 'document_sync.dart';
import 'protocol/message_codec.dart';
import 'protocol/sync_message.dart';

/// The conversation of two devices over one connection. Each sends a hello,
/// and then they exchange the changes of their documents. Any error ends the
/// session and closes the connection.
final class SyncSession {
  final Connection _connection;
  final Map<String, DocumentSync> _documents;
  final _peer = Completer<HelloMessage>();
  final Set<String> _awaitingReply = {};
  Completer<void>? _synced;
  Object? _error;

  SyncSession(this._connection, HelloMessage hello, this._documents) {
    // An error of the session reaches whoever waits for the peer or a sync.
    // When nobody waits yet, it must not count as unhandled.
    _peer.future.ignore();
    _connection.messages.listen(
      _receive,
      onDone: () => _end(const ConnectionClosedException()),
    );
    unawaited(_send(hello));
  }

  Future<HelloMessage> get peer => _peer.future;

  /// Sends the summary of every document and completes once each has a reply.
  Future<void> syncAll() async {
    final error = _error;
    if (error != null) throw error;

    final synced = Completer<void>();
    synced.future.ignore();
    _synced = synced;
    _awaitingReply.addAll(_documents.keys);
    for (final document in _documents.values) {
      await _send(document.summary());
    }
    _completeIfSynced();
    return synced.future;
  }

  void _receive(Uint8List bytes) {
    if (_error != null) return;
    try {
      _handle(decodeMessage(bytes));
    } catch (error) {
      _end(error);
    }
  }

  void _handle(SyncMessage message) {
    switch (message) {
      case HelloMessage():
        if (_peer.isCompleted) {
          throw const FormatException('Second hello from the peer');
        }
        _peer.complete(message);
      case SummaryMessage():
        unawaited(_reply(message));
      case DeltasMessage():
        _documents[message.documentId]?.receiveDeltas(message);
        _replied(message.documentId);
      case FullStateMessage():
        _documents[message.documentId]?.receiveFullState(message);
        _replied(message.documentId);
    }
  }

  Future<void> _reply(SummaryMessage summary) async {
    final document = _documents[summary.documentId];
    if (document == null) {
      await _send(DeltasMessage(summary.documentId, const []));
      return;
    }
    final reply = document.replyTo(summary);
    try {
      // The reply may hold own changes. They must be saved before they leave,
      // or a restart could give the same dot to another change.
      await document.save();
    } catch (error) {
      _end(error);
      return;
    }
    await _send(reply);
  }

  void _replied(String documentId) {
    _awaitingReply.remove(documentId);
    _completeIfSynced();
  }

  void _completeIfSynced() {
    final synced = _synced;
    if (synced != null && !synced.isCompleted && _awaitingReply.isEmpty) {
      synced.complete();
    }
  }

  Future<void> _send(SyncMessage message) async {
    try {
      await _connection.send(encodeMessage(message));
    } catch (error) {
      _end(error);
    }
  }

  void _end(Object error) {
    if (_error != null) return;
    _error = error;
    if (!_peer.isCompleted) {
      _peer.completeError(error);
    }
    final synced = _synced;
    if (synced != null && !synced.isCompleted) {
      synced.completeError(error);
    }
    unawaited(_connection.close());
  }
}
