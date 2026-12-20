import 'dart:async';

import '../data/change_tracking/replica_id.dart';
import '../data/document/document.dart';
import '../data/document/document_state.dart';
import '../io/codec/document_codec.dart';
import '../io/security/group.dart';
import '../io/security/secure_channel.dart';
import '../io/storage/saved_document.dart';
import '../io/storage/saved_replica.dart';
import '../io/storage/storage.dart';
import '../io/transport/connection.dart';
import '../io/transport/connection_closed_exception.dart';
import '../io/transport/connection_failed_exception.dart';
import '../io/transport/nearby_endpoint.dart';
import '../io/transport/transport.dart';
import 'api/nearby_peer.dart';
import 'api/sync_document.dart';
import 'delta_buffer.dart';
import 'document_saver.dart';
import 'document_sync.dart';
import 'protocol/sync_message.dart';
import 'sync_mode.dart';
import 'sync_session.dart';

/// Opens the documents of this device, saves every change to them and syncs
/// them with devices nearby.
final class SyncEngine {
  static const _replicaKey = 'replica';

  final ReplicaId _replica;
  final Storage _storage;
  final Duration _batchDelay;
  final Duration _retryDelay;
  final Duration _maxRetryDelay;
  final Duration _helloTimeout;
  final Map<String, Future<SyncDocument>> _documents = {};
  final Map<String, DocumentSync> _openDocuments = {};
  final List<StreamController<void>> _changes = [];
  final Map<String, Timer> _batchTimers = {};
  final List<_Link> _links = [];
  final Set<NearbyPeer> _livePeers = {};
  final Map<NearbyPeer, Future<bool>> _consents = {};
  final Set<NearbyEndpoint> _connecting = {};
  final Map<NearbyEndpoint, ReplicaId> _peersAt = {};
  final Map<NearbyEndpoint, int> _failedAttempts = {};
  final Map<NearbyEndpoint, Timer> _retryTimers = {};
  final _errors = StreamController<Object>.broadcast();
  final _peersChanged = StreamController<void>.broadcast();
  Transport? _transport;
  Group? _group;
  HelloMessage? _hello;
  SyncMode _mode = SyncMode.automatic;
  Future<bool> Function(NearbyPeer peer)? _onSyncRequest;
  bool _closing = false;

  SyncEngine._(
    this._replica,
    this._storage, {
    required Duration batchDelay,
    required Duration retryDelay,
    required Duration maxRetryDelay,
    required Duration helloTimeout,
  }) : _batchDelay = batchDelay,
       _retryDelay = retryDelay,
       _maxRetryDelay = maxRetryDelay,
       _helloTimeout = helloTimeout;

  /// Changes are gathered for [batchDelay] before they are saved and sent
  /// together. A lost connection is tried again after [retryDelay], then
  /// after twice as long each time, but at most after [maxRetryDelay]. A
  /// device that does not introduce itself within [helloTimeout] after
  /// connecting is disconnected.
  static Future<SyncEngine> open(
    Storage storage, {
    Duration batchDelay = const Duration(milliseconds: 300),
    Duration retryDelay = const Duration(seconds: 1),
    Duration maxRetryDelay = const Duration(minutes: 1),
    Duration helloTimeout = const Duration(seconds: 10),
  }) async {
    final saved = await storage.read(_replicaKey);
    final ReplicaId replica;
    if (saved != null) {
      replica = decodeReplicaId(saved);
    } else {
      replica = ReplicaId.random();
      await storage.write(_replicaKey, encodeReplicaId(replica));
    }
    return SyncEngine._(
      replica,
      storage,
      batchDelay: batchDelay,
      retryDelay: retryDelay,
      maxRetryDelay: maxRetryDelay,
      helloTimeout: helloTimeout,
    );
  }

  /// Errors of saving and syncing in the background, such as a failed save
  /// after a change, or a field that another device uses with another type.
  Stream<Object> get errors => _errors.stream;

  List<NearbyPeer> get nearbyPeers {
    final peers = <NearbyPeer>{};
    for (final link in _links) {
      final peer = link.nearbyPeer;
      if (peer != null && !link.isDuplicate) peers.add(peer);
    }
    return peers.toList();
  }

  Stream<void> get peersChanged => _peersChanged.stream;

  /// The saved document under [documentId], or a new empty one. The same id
  /// always gives the same document.
  Future<SyncDocument> openDocument(String documentId) =>
      _documents[documentId] ??= _load(documentId);

  /// Starts syncing with nearby devices of [group]. An engine is started only
  /// once. In the manual mode, [onSyncRequest] may refuse a device, which is
  /// then disconnected. It is asked once about each device, and the answer
  /// holds until [close] or until this device syncs with the other itself.
  Future<void> start(
    Transport transport, {
    required Group group,
    required String deviceName,
    SyncMode mode = SyncMode.automatic,
    Future<bool> Function(NearbyPeer peer)? onSyncRequest,
  }) async {
    _onSyncRequest = onSyncRequest;
    _transport = transport;
    _group = group;
    _hello = HelloMessage(_replica, deviceName);
    _mode = mode;
    transport.nearby.listen((endpoint) {
      unawaited(_connectTo(endpoint));
    });
    transport.incoming.listen((connection) {
      unawaited(_startSession(connection, null));
    });
    await transport.start(advertiseAs: group.transportId);
  }

  /// With [live], later changes go to [peer] until [stopLiveSync], also after
  /// the devices lose each other and meet again.
  Future<void> syncWith(NearbyPeer peer, {bool live = false}) async {
    final link = _linkTo(peer);
    if (link == null) throw const ConnectionClosedException();
    _consents[peer] = Future.value(true);
    final wasLive = _livePeers.contains(peer);
    if (live) _livePeers.add(peer);
    try {
      await link.session.syncAll();
    } catch (_) {
      if (!wasLive) _livePeers.remove(peer);
      rethrow;
    }
  }

  void stopLiveSync(NearbyPeer peer) {
    _livePeers.remove(peer);
  }

  Future<void> syncNow() async {
    final syncs = <Future<void>>[];
    for (final peer in nearbyPeers) {
      syncs.add(_syncUnlessGone(peer));
    }
    await Future.wait(syncs);
  }

  /// Stops syncing and waits until every change is saved.
  Future<void> close() async {
    _closing = true;
    await _transport?.stop();
    for (final timer in [..._batchTimers.values, ..._retryTimers.values]) {
      timer.cancel();
    }
    for (final opening in _documents.values.toList()) {
      try {
        await opening;
      } catch (_) {
        // Whoever opened the document gets the error.
      }
    }
    final saves = <Future<void>>[];
    for (final sync in _openDocuments.values) {
      saves.add(sync.save());
    }
    try {
      await Future.wait(saves);
    } finally {
      for (final changes in _changes) {
        await changes.close();
      }
      await _peersChanged.close();
      await _errors.close();
    }
  }

  Future<SyncDocument> _load(String documentId) async {
    final key = 'document:$documentId';
    final SavedDocument? saved;
    try {
      saved = await _readDocument(key);
    } catch (_) {
      // The next call tries to open the document again.
      unawaited(_documents.remove(documentId));
      rethrow;
    }
    final document = Document(
      _replica,
      state: saved?.state ?? DocumentState.empty,
      clockState: saved?.clockState,
    );
    final saver = DocumentSaver(_storage, key);
    final changes = StreamController<void>.broadcast();
    _changes.add(changes);
    final sync = DocumentSync(
      documentId,
      document,
      DeltaBuffer(sizeOf: encodedSize),
      saver: saver,
      onChange: () {
        changes.add(null);
        _gatherChange(documentId, saver, document);
      },
    );
    _openDocuments[documentId] = sync;
    for (final link in _links) {
      if (_syncsOnItsOwn(link)) link.session.syncDocument(documentId);
    }
    return SyncDocument(sync, changes.stream);
  }

  Future<SavedDocument?> _readDocument(String key) async {
    final bytes = await _storage.read(key);
    return bytes == null ? null : decodeSavedDocument(bytes);
  }

  /// Saves and sends the changes of a document once [_batchDelay] has
  /// passed since the first of them.
  void _gatherChange(
    String documentId,
    DocumentSaver saver,
    Document document,
  ) {
    if (_batchTimers.containsKey(documentId)) return;
    _batchTimers[documentId] = Timer(_batchDelay, () {
      _batchTimers.remove(documentId);
      unawaited(
        saver.save(document).catchError((Object error) => _report(error)),
      );
      for (final link in _links) {
        if (_syncsOnItsOwn(link)) link.session.pushChanges(documentId);
      }
    });
  }

  bool _syncsOnItsOwn(_Link link) =>
      _mode == SyncMode.automatic || _livePeers.contains(link.nearbyPeer);

  Future<void> _connectTo(NearbyEndpoint endpoint) async {
    if (_connecting.contains(endpoint) ||
        _retryTimers.containsKey(endpoint) ||
        _isConnectedTo(_peersAt[endpoint])) {
      return;
    }
    _connecting.add(endpoint);
    try {
      final connection = await _transport!.connect(endpoint);
      await _startSession(connection, endpoint);
    } on ConnectionFailedException {
      _connecting.remove(endpoint);
      _retryLater(endpoint);
    }
  }

  bool _isConnectedTo(ReplicaId? peer) =>
      peer != null && _links.any((link) => link.peer == peer);

  /// [endpoint] is set when this device opened the connection.
  Future<void> _startSession(
    Connection connection,
    NearbyEndpoint? endpoint,
  ) async {
    // Otherwise a device that stays silent holds the connection for good.
    final helloTimer = Timer(_helloTimeout, () => connection.close());
    final SecureChannel channel;
    try {
      channel = await SecureChannel.open(connection, _group!);
    } on ConnectionClosedException {
      helloTimer.cancel();
      if (endpoint != null) {
        _connecting.remove(endpoint);
        _retryLater(endpoint);
      }
      return;
    }
    final session = SyncSession(
      channel,
      _hello!,
      _openDocuments,
      maxMessageSize: _transport!.maxMessageSize - SecureChannel.overhead,
      onError: _report,
      acceptSync: _mode == SyncMode.manual && _onSyncRequest != null
          ? (hello) => _consentFor(_nearbyPeerOf(hello))
          : null,
    );
    final link = _Link(channel, session, endpoint);
    _links.add(link);
    unawaited(_run(link, helloTimer));
  }

  Future<bool> _consentFor(NearbyPeer peer) async {
    try {
      return await (_consents[peer] ??= _onSyncRequest!(peer));
    } catch (_) {
      // The next request asks again.
      unawaited(_consents.remove(peer));
      rethrow;
    }
  }

  Future<void> _run(_Link link, Timer helloTimer) async {
    final endpoint = link.endpoint;
    try {
      final hello = await link.session.peer;
      helloTimer.cancel();
      link.peer = hello.replica;
      link.nearbyPeer = _nearbyPeerOf(hello);
      if (endpoint != null) _peersAt[endpoint] = hello.replica;
      _closeDuplicateOf(link);
      _signalPeersChanged();
      if (_syncsOnItsOwn(link)) await link.session.syncAll();
      _failedAttempts.remove(endpoint);
      await link.connection.done;
    } catch (_) {
      // The session ended and reported the error, if there was one.
    } finally {
      helloTimer.cancel();
      _links.remove(link);
      if (link.nearbyPeer != null) _signalPeersChanged();
      if (endpoint != null) {
        _connecting.remove(endpoint);
        if (!link.isDuplicate) _retryLater(endpoint);
      }
    }
  }

  /// Only the device that opened a connection tries it again, because only
  /// it knows where the other device is.
  void _retryLater(NearbyEndpoint endpoint) {
    if (_closing || _retryTimers.containsKey(endpoint)) return;
    final failed = _failedAttempts[endpoint] ?? 0;
    _failedAttempts[endpoint] = failed + 1;
    final delay = retryDelay(failed, first: _retryDelay, max: _maxRetryDelay);
    _retryTimers[endpoint] = Timer(delay, () {
      _retryTimers.remove(endpoint);
      unawaited(_connectTo(endpoint));
    });
  }

  /// Of two connections with the same device, both devices keep the one that
  /// the device with the smaller replica opened.
  void _closeDuplicateOf(_Link link) {
    for (final other in _links) {
      if (other == link || other.peer != link.peer) continue;
      final keepLink = _opener(link).compareTo(_opener(other)) < 0;
      final duplicate = keepLink ? other : link;
      duplicate.isDuplicate = true;
      unawaited(duplicate.connection.close());
      return;
    }
  }

  ReplicaId _opener(_Link link) =>
      link.endpoint != null ? _replica : link.peer!;

  NearbyPeer _nearbyPeerOf(HelloMessage hello) =>
      NearbyPeer(hello.replica.toString(), hello.deviceName);

  _Link? _linkTo(NearbyPeer peer) {
    for (final link in _links) {
      if (link.nearbyPeer == peer && !link.isDuplicate) return link;
    }
    return null;
  }

  Future<void> _syncUnlessGone(NearbyPeer peer) async {
    try {
      await syncWith(peer);
    } on ConnectionClosedException {
      // The device left.
    }
  }

  void _signalPeersChanged() {
    if (!_peersChanged.isClosed) _peersChanged.add(null);
  }

  void _report(Object error) {
    if (!_errors.isClosed) _errors.add(error);
  }
}

/// The wait before the next attempt after [failed] failed attempts in a row:
/// [first], then twice as long each time, but never longer than [max].
Duration retryDelay(
  int failed, {
  required Duration first,
  required Duration max,
}) {
  var delay = first;
  for (var i = 0; i < failed && delay < max; i++) {
    delay *= 2;
  }
  return delay < max ? delay : max;
}

/// A connection with another device and what is known about it.
final class _Link {
  final Connection connection;
  final SyncSession session;
  final NearbyEndpoint? endpoint;
  ReplicaId? peer;
  NearbyPeer? nearbyPeer;
  bool isDuplicate = false;

  _Link(this.connection, this.session, this.endpoint);
}
