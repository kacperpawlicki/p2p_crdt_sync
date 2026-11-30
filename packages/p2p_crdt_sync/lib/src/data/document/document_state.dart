import 'dart:collection';

import '../change_tracking/dot_context.dart';
import '../change_tracking/hlc_timestamp.dart';
import 'field.dart';
import 'field_type_conflict_exception.dart';

/// The fields of a document and the context they share. A delta has the same
/// shape. Empty fields are left out, so equal data gives equal states.
final class DocumentState {
  static const empty = DocumentState._({}, DotContext());

  final Map<String, Field> fields;
  final DotContext context;

  DocumentState(Map<String, Field> fields, this.context)
    : fields = UnmodifiableMapView(_withoutEmpty(fields));

  const DocumentState._(this.fields, this.context);

  HlcTimestamp? get latestTimestamp {
    HlcTimestamp? latest;
    for (final field in fields.values) {
      final timestamp = field.latestTimestamp;
      if (timestamp == null) continue;
      if (latest == null || timestamp.compareTo(latest) > 0) {
        latest = timestamp;
      }
    }
    return latest;
  }

  @override
  int get hashCode {
    final fieldHashes = [
      for (final entry in fields.entries) Object.hash(entry.key, entry.value),
    ];
    return Object.hash(Object.hashAllUnordered(fieldHashes), context);
  }

  @override
  bool operator ==(Object other) {
    if (other is! DocumentState || other.context != context) return false;
    if (other.fields.length != fields.length) return false;
    for (final entry in fields.entries) {
      if (other.fields[entry.key] != entry.value) return false;
    }
    return true;
  }

  DocumentState merge(DocumentState other) {
    final merged = <String, Field>{};
    for (final name in {...fields.keys, ...other.fields.keys}) {
      final mine = fields[name] ?? other.fields[name]!.emptyOfSameType;
      final theirs = other.fields[name] ?? mine.emptyOfSameType;
      final field = mine.merge(context, theirs, other.context);
      if (field == null) throw FieldTypeConflictException(name);
      if (!field.isEmpty) merged[name] = field;
    }
    return DocumentState._(
      UnmodifiableMapView(merged),
      context.union(other.context),
    );
  }

  @override
  String toString() => 'DocumentState($fields, $context)';

  static Map<String, Field> _withoutEmpty(Map<String, Field> fields) {
    final kept = <String, Field>{};
    for (final entry in fields.entries) {
      if (!entry.value.isEmpty) kept[entry.key] = entry.value;
    }
    return kept;
  }
}
