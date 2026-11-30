import '../change_tracking/dot_context.dart';
import '../change_tracking/hlc_timestamp.dart';
import '../crdt/lww_register.dart';
import '../crdt/ormap.dart';
import '../crdt/orset.dart';

enum FieldType { orSet, lwwRegister, orMap }

/// One field of a document: a set, a register or a map.
sealed class Field {
  const Field();

  FieldType get type;

  bool get isEmpty;

  HlcTimestamp? get latestTimestamp;

  Field get emptyOfSameType;

  /// Returns `null` if [other] is a field of another type.
  Field? merge(DotContext ownContext, Field other, DotContext otherContext);
}

final class ORSetField extends Field {
  final ORSet orSet;

  const ORSetField(this.orSet);

  @override
  FieldType get type => FieldType.orSet;

  @override
  bool get isEmpty => orSet.isEmpty;

  @override
  HlcTimestamp? get latestTimestamp => null;

  @override
  Field get emptyOfSameType => const ORSetField(ORSet());

  @override
  Field? merge(DotContext ownContext, Field other, DotContext otherContext) {
    if (other is! ORSetField) return null;
    return ORSetField(orSet.merge(ownContext, other.orSet, otherContext));
  }

  @override
  int get hashCode => orSet.hashCode;

  @override
  bool operator ==(Object other) => other is ORSetField && other.orSet == orSet;

  @override
  String toString() => 'ORSetField($orSet)';
}

final class LwwRegisterField extends Field {
  final LwwRegister lwwRegister;

  const LwwRegisterField(this.lwwRegister);

  @override
  FieldType get type => FieldType.lwwRegister;

  @override
  bool get isEmpty => lwwRegister.isEmpty;

  @override
  HlcTimestamp? get latestTimestamp => lwwRegister.timestamp;

  @override
  Field get emptyOfSameType => const LwwRegisterField(LwwRegister());

  @override
  Field? merge(DotContext ownContext, Field other, DotContext otherContext) {
    if (other is! LwwRegisterField) return null;
    return LwwRegisterField(
      lwwRegister.merge(ownContext, other.lwwRegister, otherContext),
    );
  }

  @override
  int get hashCode => lwwRegister.hashCode;

  @override
  bool operator ==(Object other) =>
      other is LwwRegisterField && other.lwwRegister == lwwRegister;

  @override
  String toString() => 'LwwRegisterField($lwwRegister)';
}

final class ORMapField extends Field {
  final ORMap orMap;

  const ORMapField(this.orMap);

  @override
  FieldType get type => FieldType.orMap;

  @override
  bool get isEmpty => orMap.isEmpty;

  @override
  HlcTimestamp? get latestTimestamp => orMap.latestTimestamp;

  @override
  Field get emptyOfSameType => const ORMapField(ORMap());

  @override
  Field? merge(DotContext ownContext, Field other, DotContext otherContext) {
    if (other is! ORMapField) return null;
    return ORMapField(orMap.merge(ownContext, other.orMap, otherContext));
  }

  @override
  int get hashCode => orMap.hashCode;

  @override
  bool operator ==(Object other) => other is ORMapField && other.orMap == orMap;

  @override
  String toString() => 'ORMapField($orMap)';
}
