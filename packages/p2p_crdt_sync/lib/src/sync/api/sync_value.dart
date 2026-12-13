import '../../data/crdt/value.dart';
import '../document_sync.dart';

/// A field holding one value. When two devices write it at the same time, the
/// later change wins.
final class SyncValue<T> {
  final DocumentSync _sync;
  final String _name;

  SyncValue(this._sync, this._name);

  /// `null` also when the value has another type than [T].
  T? get value {
    final value = _sync.document.registerValue(_name)?.dartValue;
    return value is T ? value : null;
  }

  void write(T value) {
    _sync.change(
      (document) => document.writeRegister(_name, Value.from(value)),
    );
  }

  void clear() {
    _sync.change((document) => document.clearRegister(_name));
  }
}
