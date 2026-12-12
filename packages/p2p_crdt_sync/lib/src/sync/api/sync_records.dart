import '../../data/crdt/value.dart';
import '../document_sync.dart';

/// A field holding records under keys, such as the items of a list. Each
/// field of a record keeps its own latest value, so when two devices change
/// different fields of one record, both changes stay. A record that one
/// device removes while another changes it comes back with the changed
/// fields only.
final class SyncRecords<K> {
  final DocumentSync _sync;
  final String _name;

  SyncRecords(this._sync, this._name);

  /// Keys of another type than [K] are left out.
  Set<K> get keys {
    final keys = <K>{};
    for (final element in _sync.document.recordKeys(_name)) {
      final key = element.dartValue;
      if (key is K) keys.add(key);
    }
    return keys;
  }

  Map<String, Object?>? operator [](K key) {
    final record = _sync.document.recordOf(_name, Value.from(key));
    if (record.isEmpty) return null;
    final fields = <String, Object?>{};
    for (final field in record.entries) {
      fields[field.key] = field.value.dartValue;
    }
    return fields;
  }

  /// Writes the given [fields] of the record and leaves its other fields.
  void put(K key, Map<String, Object?> fields) {
    final values = <String, Value>{};
    for (final field in fields.entries) {
      values[field.key] = Value.from(field.value);
    }
    _sync.change(
      (document) => document.putRecord(_name, Value.from(key), values),
    );
  }

  void remove(K key) {
    _sync.change((document) => document.removeRecord(_name, Value.from(key)));
  }
}
