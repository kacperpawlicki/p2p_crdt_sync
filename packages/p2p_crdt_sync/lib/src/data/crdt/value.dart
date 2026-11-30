import 'dart:convert';

/// A value held by a document: `null`, a bool, an int, a double or a String.
/// Two values are equal only if they encode to the same bytes, so `1` and
/// `1.0` differ.
sealed class Value {
  const Value();

  factory Value.from(Object? value) => switch (value) {
    null => const NullValue(),
    final bool boolean => BoolValue(boolean),
    final int integer => IntValue(integer),
    final double number => DoubleValue(number),
    final String text => StringValue(text),
    _ => throw ArgumentError.value(
      value,
      'value',
      'Unsupported type ${value.runtimeType}',
    ),
  };

  Object? get dartValue;
}

final class NullValue extends Value {
  const NullValue();

  @override
  Object? get dartValue => null;

  @override
  int get hashCode => 0;

  @override
  bool operator ==(Object other) => other is NullValue;

  @override
  String toString() => 'null';
}

final class BoolValue extends Value {
  final bool value;

  const BoolValue(this.value);

  @override
  bool get dartValue => value;

  @override
  int get hashCode => value.hashCode;

  @override
  bool operator ==(Object other) => other is BoolValue && other.value == value;

  @override
  String toString() => '$value';
}

final class IntValue extends Value {
  final int value;

  const IntValue(this.value);

  @override
  int get dartValue => value;

  @override
  int get hashCode => value.hashCode;

  @override
  bool operator ==(Object other) => other is IntValue && other.value == value;

  @override
  String toString() => '$value';
}

final class DoubleValue extends Value {
  final double value;

  // All NaNs become one, so they also share a hash code.
  DoubleValue(double value) : value = value.isNaN ? double.nan : value;

  @override
  double get dartValue => value;

  @override
  int get hashCode => value.hashCode;

  @override
  bool operator ==(Object other) {
    if (other is! DoubleValue) return false;
    if (value.isNaN) return other.value.isNaN;
    // Dart treats 0.0 and -0.0 as equal, but their bytes differ.
    return value == other.value && value.isNegative == other.value.isNegative;
  }

  @override
  String toString() => '$value';
}

final class StringValue extends Value {
  final String value;

  // UTF-8 cannot hold half of a surrogate pair and replaces it with U+FFFD.
  // Doing it here keeps the value unchanged after encoding.
  StringValue(String value) : value = utf8.decode(utf8.encode(value));

  @override
  String get dartValue => value;

  @override
  int get hashCode => value.hashCode;

  @override
  bool operator ==(Object other) =>
      other is StringValue && other.value == value;

  @override
  String toString() => "'$value'";
}
