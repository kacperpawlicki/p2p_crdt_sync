import '../document_sync.dart';
import 'sync_records.dart';
import 'sync_set.dart';
import 'sync_value.dart';

/// A document shared with nearby devices, opened with
/// `SyncEngine.openDocument`. It is read and changed through named fields
/// that hold String, int, double, bool or null values. A field name keeps
/// the kind of field it was first used with: using it as another kind throws
/// a [StateError].
final class SyncDocument {
  final DocumentSync _sync;

  /// An event after every change, made here or received from another device.
  final Stream<void> changes;

  SyncDocument(this._sync, this.changes);

  String get id => _sync.documentId;

  SyncSet<T> set<T>(String name) => SyncSet(_sync, name);

  SyncValue<T> value<T>(String name) => SyncValue(_sync, name);

  SyncRecords<K> records<K>(String name) => SyncRecords(_sync, name);
}
