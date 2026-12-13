import 'dart:async';
import 'dart:typed_data';

import '../data/change_tracking/dot_context.dart';
import '../io/transport/connection.dart';
import '../io/transport/connection_closed_exception.dart';
import 'document_sync.dart';
import 'document_too_large_exception.dart';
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

  /// What the peer has of each document: what it said in its summary, what
  /// it sent, and what was sent to it.
  final Map<String, DotContext> _peerKnows = {};

  final int? _maxMessageSize;
  final void Function(Object error)? _onError;

  final Future<bool> Function(HelloMessage peer)? _acceptSync;
  final List<SummaryMessage> _waitingForConsent = [];
  bool _syncAllowed;
  bool _askedForConsent = false;

  Future<void> _outgoing = Future.value();
  Completer<void>? _synced;
  Object? _error;

  /// [onError] gets every error except the end of the connection.
  SyncSession(
    this._connection,
    HelloMessage hello,
    this._documents, {
    int? maxMessageSize,
    void Function(Object error)? onError,
    Future<bool> Function(HelloMessage peer)? acceptSync,
  }) : _maxMessageSize = maxMessageSize,
       _onError = onError,
       _acceptSync = acceptSync,
       _syncAllowed = acceptSync == null {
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

    _syncAllowed = true;
    var synced = _synced;
    if (synced == null || synced.isCompleted) {
      synced = Completer<void>();
      synced.future.ignore();
      _synced = synced;
    }
    // The map may get new documents while the summaries are sent.
    final documents = _documents.values.toList();
    _awaitingReply.addAll(_documents.keys);
    for (final document in documents) {
      await _send(document.summary());
    }
    _completeIfSynced();
    return synced.future;
  }

  void syncDocument(String documentId) {
    final document = _documents[documentId];
    if (document == null || _awaitingReply.contains(documentId)) return;
    _syncAllowed = true;
    _awaitingReply.add(documentId);
    unawaited(_send(document.summary()));
  }

  /// Sends the peer the changes of the document that it does not have yet,
  /// once it has sent a summary of it.
  void pushChanges(String documentId) {
    _inOrder(() => _sendChanges(documentId, evenIfNothing: false));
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
        if (_syncAllowed) {
          _answer(message);
        } else {
          _waitingForConsent.add(message);
          if (!_askedForConsent) unawaited(_askForConsent());
        }
      case DeltasMessage():
        _documents[message.documentId]?.receiveDeltas(message);
        _peerLearned(message.documentId, _contextOf(message));
        _replied(message.documentId);
      case FullStateMessage():
        _documents[message.documentId]?.receiveFullState(message);
        _peerLearned(message.documentId, _contextOf(message));
        _replied(message.documentId);
    }
  }

  void _answer(SummaryMessage summary) {
    _peerLearned(summary.documentId, summary.context);
    _inOrder(() => _sendChanges(summary.documentId, evenIfNothing: true));
    // So that an exchange started by either side goes both ways.
    if (_peerHasNews(summary)) syncDocument(summary.documentId);
  }

  Future<void> _askForConsent() async {
    _askedForConsent = true;
    final bool accepted;
    try {
      accepted = await _acceptSync!(await _peer.future);
    } catch (error) {
      _end(error);
      return;
    }
    if (_error != null) return;
    if (!accepted) {
      _end(const ConnectionClosedException());
      return;
    }
    _syncAllowed = true;
    for (final summary in _waitingForConsent) {
      _answer(summary);
    }
    _waitingForConsent.clear();
  }

  bool _peerHasNews(SummaryMessage summary) {
    final document = _documents[summary.documentId];
    if (document == null) return false;
    final known = document.document.state.context;
    return summary.context.dotsNotIn(known).isNotEmpty;
  }

  // What the peer is known to have only holds if the changes sent to it
  // arrive in the order they were sent.
  void _inOrder(Future<void> Function() send) {
    _outgoing = _outgoing.then((_) => send());
  }

  Future<void> _sendChanges(
    String documentId, {
    required bool evenIfNothing,
  }) async {
    final changes = _changesFor(documentId);
    if (changes == null) {
      if (evenIfNothing) await _send(DeltasMessage(documentId, const []));
      return;
    }
    try {
      // The changes may hold own ones. They must be saved before they leave,
      // or a restart could give the same dot to another change.
      await _documents[documentId]!.save();
    } catch (error) {
      _end(error);
      return;
    }
    _peerLearned(documentId, _contextOf(changes));
    await _send(changes);
  }

  /// What the peer does not have yet, or `null` when there is nothing to send.
  SyncMessage? _changesFor(String documentId) {
    final document = _documents[documentId];
    final peerKnows = _peerKnows[documentId];
    if (_error != null || document == null || peerKnows == null) return null;
    final changes = document.replyTo(SummaryMessage(documentId, peerKnows));
    if (_isEmpty(changes)) return null;
    if (_isTooLarge(changes)) {
      _onError?.call(DocumentTooLargeException(documentId));
      return null;
    }
    return changes;
  }

  void _peerLearned(String documentId, DotContext context) {
    final known = _peerKnows[documentId];
    _peerKnows[documentId] = known == null ? context : known.union(context);
  }

  DotContext _contextOf(SyncMessage changes) {
    switch (changes) {
      case DeltasMessage():
        var context = const DotContext();
        for (final delta in changes.deltas) {
          context = context.union(delta.context);
        }
        return context;
      case FullStateMessage():
        return changes.state.context;
      case HelloMessage():
      case SummaryMessage():
        throw ArgumentError.value(changes, 'changes', 'Holds no changes');
    }
  }

  bool _isEmpty(SyncMessage changes) =>
      changes is DeltasMessage && changes.deltas.isEmpty;

  bool _isTooLarge(SyncMessage changes) {
    final limit = _maxMessageSize;
    return limit != null && encodeMessage(changes).length > limit;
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
    if (error is! ConnectionClosedException) _onError?.call(error);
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
