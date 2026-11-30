import '../change_tracking/dot.dart';
import '../change_tracking/dot_context.dart';
import '../change_tracking/hlc.dart';
import '../change_tracking/hlc_timestamp.dart';
import '../change_tracking/replica_id.dart';
import '../crdt/lww_register.dart';
import '../crdt/ormap.dart';
import '../crdt/orset.dart';
import '../crdt/value.dart';
import 'document_state.dart';
import 'field.dart';
import 'field_type_conflict_exception.dart';

/// The local copy of a document. Each operation changes the document at once
/// and returns the change as a delta for other replicas, or `null` if nothing
/// changes.

final class Document {
  final ReplicaId replica;

  final Hlc _clock;
  final Map<String, FieldType> _declaredTypes = {};
  DocumentState _state;

  Document(
    this.replica, {
    DocumentState state = DocumentState.empty,
    HlcTimestamp? clockState,
    int Function()? wallClock,
  }) : _state = state,
       _clock = Hlc(replica, last: clockState, wallClock: wallClock);

  DocumentState get state => _state;

  HlcTimestamp get clockState => _clock.last;

  Set<Value> setElements(String field) => _orSet(field).elements;

  Value? registerValue(String field) => _lwwRegister(field).value;

  Set<Value> recordKeys(String field) => _orMap(field).keys;

  Map<String, Value> recordOf(String field, Value key) =>
      _orMap(field).recordOf(key);

  DocumentState addToSet(String field, Value element) {
    final delta = _orSet(field).addDelta(element, _nextDot());
    return _change(field, ORSetField(delta.orSet), delta.context);
  }

  DocumentState? removeFromSet(String field, Value element) {
    final delta = _orSet(field).removeDelta(element, _nextDot());
    if (delta == null) return null;
    return _change(field, ORSetField(delta.orSet), delta.context);
  }

  DocumentState writeRegister(String field, Value value) {
    final register = _lwwRegister(field);
    final delta = register.writeDelta(value, _nextDot(), _clock.now());
    return _change(field, LwwRegisterField(delta.lwwRegister), delta.context);
  }

  DocumentState? clearRegister(String field) {
    final delta = _lwwRegister(field).clearDelta(_nextDot());
    if (delta == null) return null;
    return _change(field, LwwRegisterField(delta.lwwRegister), delta.context);
  }

  DocumentState putRecord(String field, Value key, Map<String, Value> fields) {
    final map = _orMap(field);
    final delta = map.putDelta(key, fields, _nextDot(), _clock.now());
    return _change(field, ORMapField(delta.orMap), delta.context);
  }

  DocumentState? removeRecord(String field, Value key) {
    final delta = _orMap(field).removeDelta(key, _nextDot());
    if (delta == null) return null;
    return _change(field, ORMapField(delta.orMap), delta.context);
  }

  /// On a [FieldTypeConflictException], nothing is changed.
  void apply(DocumentState delta) {
    for (final entry in delta.fields.entries) {
      final declared = _declaredTypes[entry.key];
      if (declared != null && declared != entry.value.type) {
        throw FieldTypeConflictException(entry.key);
      }
    }
    final merged = _state.merge(delta);
    final timestamp = delta.latestTimestamp;
    if (timestamp != null) _clock.receive(timestamp);
    _state = merged;
  }

  // Own changes are applied at once, so own dots never leave a gap.
  Dot _nextDot() {
    final prefix = _state.context.versionVector[replica] ?? 0;
    return Dot(replica, prefix + 1);
  }

  DocumentState _change(String name, Field field, DotContext context) {
    final delta = DocumentState({name: field}, context);
    _state = _state.merge(delta);
    return delta;
  }

  ORSet _orSet(String name) {
    final field = _fieldOfType(name, FieldType.orSet);
    return field is ORSetField ? field.orSet : const ORSet();
  }

  LwwRegister _lwwRegister(String name) {
    final field = _fieldOfType(name, FieldType.lwwRegister);
    return field is LwwRegisterField ? field.lwwRegister : const LwwRegister();
  }

  ORMap _orMap(String name) {
    final field = _fieldOfType(name, FieldType.orMap);
    return field is ORMapField ? field.orMap : const ORMap();
  }

  Field? _fieldOfType(String name, FieldType type) {
    final field = _state.fields[name];
    final declared = _declaredTypes[name] ?? field?.type ?? type;
    _declaredTypes[name] = declared;
    if (declared != type) {
      throw StateError('Field "$name" is ${declared.name}, not ${type.name}');
    }
    return field;
  }
}
