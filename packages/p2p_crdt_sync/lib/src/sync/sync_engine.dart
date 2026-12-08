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
import 'delta_buffer.dart';
import 'document_saver.dart';
import 'document_sync.dart';
import 'protocol/sync_message.dart';
import 'sync_session.dart';

/// Opens the documents of this device, saves every change to them and syncs
/// them with devices nearby.
final class SyncEngine {
  static const _replicaKey = 'replica';

  final ReplicaId replica;
  final Storage _storage;

  /// How long changes are gathered before they are saved and sent together.
  final Duration _batchDelay;

  final Map<String, Future<DocumentSync>> _documents = {};
  final Map<String, DocumentSync> _openDocuments = {};
  final Map<String, Timer> _batchTimers = {};
  final List<_Link> _links = [];
  final Set<NearbyEndpoint> _connecting = {};
  final _errors = StreamController<Object>.broadcast();
  Transport? _transport;

  SyncEngine._(this.replica, this._storage, this._batchDelay);

  static Future<SyncEngine> open(
    Storage storage, {
    Duration batchDelay = const Duration(milliseconds: 300),
  }) async {
    final saved = await storage.read(_replicaKey);
    if (saved != null) {
      return SyncEngine._(decodeReplicaId(saved), storage, batchDelay);
    }
    final replica = ReplicaId.random();
    await storage.write(_replicaKey, encodeReplicaId(replica));
    return SyncEngine._(replica, storage, batchDelay);
  }

  /// Errors that no caller waits for, such as a failed save after a change.
  Stream<Object> get errors => _errors.stream;

  Future<DocumentSync> openDocument(String documentId) =>
      _documents[documentId] ??= _load(documentId);

  Future<void> start(
    Transport transport, {
    required TransportId advertiseAs,
    required String deviceName,
  }) async {
    _transport = transport;
    final hello = HelloMessage(replica, deviceName);
    transport.nearby.listen((endpoint) {
      unawaited(_connectTo(endpoint, hello));
    });
    transport.incoming.listen((connection) {
      _startSession(connection, hello, null);
    });
    await transport.start(advertiseAs: advertiseAs);
  }

  Future<void> close() async {
    await _transport?.stop();
    for (final timer in _batchTimers.values) {
      timer.cancel();
    }
    for (final opening in _documents.values) {
      final sync = await opening;
      await sync.save();
    }
    await _errors.close();
  }

  Future<DocumentSync> _load(String documentId) async {
    final key = 'document:$documentId';
    final bytes = await _storage.read(key);
    final saved = bytes == null ? null : decodeSavedDocument(bytes);
    final document = Document(
      replica,
      state: saved?.state ?? DocumentState.empty,
      clockState: saved?.clockState,
    );
    final saver = DocumentSaver(_storage, key);
    final sync = DocumentSync(
      documentId,
      document,
      DeltaBuffer(sizeOf: encodedSize),
      saver: saver,
      onChange: () => _gatherChange(documentId, saver, document),
    );
    _openDocuments[documentId] = sync;
    for (final link in _links) {
      link.session.syncDocument(documentId);
    }
    return sync;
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

  Future<void> _connectTo(NearbyEndpoint endpoint, HelloMessage hello) async {
    if (_connecting.contains(endpoint)) return;
    _connecting.add(endpoint);
    try {
      final connection = await _transport!.connect(endpoint);
      _startSession(connection, hello, endpoint);
    } on ConnectionFailedException {
      _connecting.remove(endpoint);
    }
  }

  /// [endpoint] is set when this device opened the connection.
  void _startSession(
    Connection connection,
    HelloMessage hello,
    NearbyEndpoint? endpoint,
  ) {
    final session = SyncSession(connection, hello, _openDocuments);
    final link = _Link(connection, session, endpoint);
    _links.add(link);
    unawaited(_run(link));
  }

  Future<void> _run(_Link link) async {
    try {
      link.peer = (await link.session.peer).replica;
      _closeDuplicateOf(link);
      await link.session.syncAll();
      await link.connection.done;
    } on ConnectionClosedException {
      // The connection ended.
    } catch (error) {
      _report(error);
    } finally {
      _links.remove(link);
      _connecting.remove(link.endpoint);
    }
  }

  /// Of two connections with the same device, both devices keep the one that
  /// the device with the smaller replica opened.
  void _closeDuplicateOf(_Link link) {
    for (final other in _links) {
      if (other == link || other.peer != link.peer) continue;
      final keepLink = _opener(link).compareTo(_opener(other)) < 0;
      final duplicate = keepLink ? other : link;
      unawaited(duplicate.connection.close());
      return;
    }
  }

  ReplicaId _opener(_Link link) => link.endpoint != null ? replica : link.peer!;

  void _report(Object error) {
    if (!_errors.isClosed) _errors.add(error);
  }
}

/// A connection with another device and what is known about it.
final class _Link {
  final Connection connection;
  final SyncSession session;
  final NearbyEndpoint? endpoint;
  ReplicaId? peer;

  _Link(this.connection, this.session, this.endpoint);
}
