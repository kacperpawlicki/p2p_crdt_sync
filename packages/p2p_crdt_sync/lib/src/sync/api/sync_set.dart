import '../../data/crdt/value.dart';
import '../document_sync.dart';

/// A field holding a set of values. A value that one device adds while
/// another device removes it stays in the set.
final class SyncSet<T> {
  final DocumentSync _sync;
  final String _name;

  SyncSet(this._sync, this._name);

  /// Values of another type than [T] are left out.
  Set<T> get values {
    final values = <T>{};
    for (final element in _sync.document.setElements(_name)) {
      final value = element.dartValue;
      if (value is T) values.add(value);
    }
    return values;
  }

  bool contains(T value) =>
      _sync.document.setElements(_name).contains(Value.from(value));

  void add(T value) {
    _sync.change((document) => document.addToSet(_name, Value.from(value)));
  }

  void remove(T value) {
    _sync.change(
      (document) => document.removeFromSet(_name, Value.from(value)),
    );
  }
}
