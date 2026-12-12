import 'dart:async';

import '../data/change_tracking/replica_id.dart';
import '../data/document/document.dart';
import '../data/document/document_state.dart';
import '../io/codec/document_codec.dart';
import '../io/storage/saved_document.dart';
import '../io/storage/saved_replica.dart';
import '../io/storage/storage.dart';
import '../io/transport/connection.dart';
import '../io/transport/connection_closed_exception.dart';
import '../io/transport/connection_failed_exception.dart';
import '../io/transport/nearby_endpoint.dart';
import '../io/transport/transport.dart';
import '../io/transport/transport_id.dart';
import 'api/sync_document.dart';
import 'delta_buffer.dart';
import 'document_saver.dart';
import 'document_sync.dart';
import 'protocol/sync_message.dart';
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
  final Map<String, Future<SyncDocument>> _documents = {};
  final Map<String, DocumentSync> _openDocuments = {};
  final List<StreamController<void>> _changes = [];
  final Map<String, Timer> _batchTimers = {};
  final List<_Link> _links = [];
  final Set<NearbyEndpoint> _connecting = {};
  final Map<NearbyEndpoint, int> _failedAttempts = {};
  final Map<NearbyEndpoint, Timer> _retryTimers = {};
  final _errors = StreamController<Object>.broadcast();
  Transport? _transport;
  HelloMessage? _hello;
  bool _closing = false;

  SyncEngine._(
    this._replica,
    this._storage, {
    required Duration batchDelay,
    required Duration retryDelay,
    required Duration maxRetryDelay,
  }) : _batchDelay = batchDelay,
       _retryDelay = retryDelay,
       _maxRetryDelay = maxRetryDelay;

  /// Changes are gathered for [batchDelay] before they are saved and sent
  /// together. A lost connection is tried again after [retryDelay], then
  /// after twice as long each time, but at most after [maxRetryDelay].
  static Future<SyncEngine> open(
    Storage storage, {
    Duration batchDelay = const Duration(milliseconds: 300),
    Duration retryDelay = const Duration(seconds: 1),
    Duration maxRetryDelay = const Duration(minutes: 1),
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
    );
  }

  /// Errors that no caller waits for, such as a failed save after a change,
  /// or a field that another device uses with another type.
  Stream<Object> get errors => _errors.stream;

  /// The saved document under [documentId], or a new empty one. The same id
  /// always gives the same document.
  Future<SyncDocument> openDocument(String documentId) =>
      _documents[documentId] ??= _load(documentId);

  /// Starts syncing with nearby devices that advertise the same
  /// [advertiseAs]. An engine is started only once.
  Future<void> start(
    Transport transport, {
    required TransportId advertiseAs,
    required String deviceName,
  }) async {
    _transport = transport;
    _hello = HelloMessage(_replica, deviceName);
    transport.nearby.listen((endpoint) {
      unawaited(_connectTo(endpoint));
    });
    transport.incoming.listen((connection) {
      _startSession(connection, null);
    });
    await transport.start(advertiseAs: advertiseAs);
  }

  /// Stops syncing and waits until every change is saved.
  Future<void> close() async {
    _closing = true;
    await _transport?.stop();
    for (final timer in [..._batchTimers.values, ..._retryTimers.values]) {
      timer.cancel();
    }
    for (final opening in _documents.values) {
      await opening;
    }
    for (final sync in _openDocuments.values) {
      await sync.save();
    }
    for (final changes in _changes) {
      await changes.close();
    }
    await _errors.close();
  }

  Future<SyncDocument> _load(String documentId) async {
    final key = 'document:$documentId';
    final bytes = await _storage.read(key);
    final saved = bytes == null ? null : decodeSavedDocument(bytes);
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
      link.session.syncDocument(documentId);
    }
    return SyncDocument(sync, changes.stream);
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
        link.session.pushChanges(documentId);
      }
    });
  }

  Future<void> _connectTo(NearbyEndpoint endpoint) async {
    if (_connecting.contains(endpoint)) return;
    _connecting.add(endpoint);
    try {
      final connection = await _transport!.connect(endpoint);
      _startSession(connection, endpoint);
    } on ConnectionFailedException {
      _connecting.remove(endpoint);
      _retryLater(endpoint);
    }
  }

  /// [endpoint] is set when this device opened the connection.
  void _startSession(Connection connection, NearbyEndpoint? endpoint) {
    final session = SyncSession(connection, _hello!, _openDocuments);
    final link = _Link(connection, session, endpoint);
    _links.add(link);
    unawaited(_run(link));
  }

  Future<void> _run(_Link link) async {
    final endpoint = link.endpoint;
    try {
      link.peer = (await link.session.peer).replica;
      _closeDuplicateOf(link);
      await link.session.syncAll();
      _failedAttempts.remove(endpoint);
      await link.connection.done;
    } on ConnectionClosedException {
      // The connection ended.
    } catch (error) {
      _report(error);
    } finally {
      _links.remove(link);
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
  bool isDuplicate = false;

  _Link(this.connection, this.session, this.endpoint);
}
