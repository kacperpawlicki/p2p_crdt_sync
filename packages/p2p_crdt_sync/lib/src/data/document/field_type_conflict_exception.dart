/// Reported when another device uses a field name with another type, for
/// example in a different version of the app.
final class FieldTypeConflictException implements Exception {
  final String field;

  const FieldTypeConflictException(this.field);

  @override
  String toString() =>
      'FieldTypeConflictException: field "$field" has different types';
}
