/// Offline-first, serverless synchronization of shared data between nearby
/// devices, built on delta-state CRDTs with a bounded change history.
library;

export 'src/data/document/field_type_conflict_exception.dart'
    show FieldTypeConflictException;
export 'src/io/security/group.dart' show Group;
export 'src/io/storage/file_storage.dart' show FileStorage;
export 'src/io/storage/in_memory_storage.dart' show InMemoryStorage;
export 'src/io/storage/storage.dart' show Storage;
export 'src/io/transport/connection.dart' show Connection;
export 'src/io/transport/connection_closed_exception.dart'
    show ConnectionClosedException;
export 'src/io/transport/connection_failed_exception.dart'
    show ConnectionFailedException;
export 'src/io/transport/in_memory_transport.dart'
    show InMemoryNetwork, InMemoryTransport;
export 'src/io/transport/nearby_endpoint.dart' show NearbyEndpoint;
export 'src/io/transport/transport.dart' show Transport;
export 'src/io/transport/transport_id.dart' show TransportId;
export 'src/sync/api/nearby_peer.dart' show NearbyPeer;
export 'src/sync/api/sync_document.dart' show SyncDocument;
export 'src/sync/api/sync_records.dart' show SyncRecords;
export 'src/sync/api/sync_set.dart' show SyncSet;
export 'src/sync/api/sync_value.dart' show SyncValue;
export 'src/sync/document_too_large_exception.dart'
    show DocumentTooLargeException;
export 'src/sync/sync_engine.dart' show SyncEngine;
export 'src/sync/sync_mode.dart' show SyncMode;
