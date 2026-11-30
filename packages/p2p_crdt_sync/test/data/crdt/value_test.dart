import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:test/test.dart';

void main() {
  group('Value', () {
    test('wraps every supported Dart type', () {
      expect(Value.from(null), const NullValue());
      expect(Value.from(true), const BoolValue(true));
      expect(Value.from(-7), const IntValue(-7));
      expect(Value.from(1.5), DoubleValue(1.5));
      expect(Value.from('mleko'), StringValue('mleko'));
    });

    test('gives back the wrapped Dart value', () {
      for (final dartValue in [null, false, 42, 2.5, 'chleb']) {
        expect(Value.from(dartValue).dartValue, dartValue);
      }
    });

    test('rejects unsupported types', () {
      expect(() => Value.from([1]), throwsArgumentError);
      expect(() => Value.from(DateTime(2026)), throwsArgumentError);
      expect(() => Value.from(Object()), throwsArgumentError);
    });

    test('is equal to a value of the same type and content', () {
      expect(StringValue('mleko'), StringValue('mleko'));
      expect(StringValue('mleko').hashCode, StringValue('mleko').hashCode);
      expect(const NullValue(), const NullValue());
      expect(const BoolValue(true), isNot(const BoolValue(false)));
      expect(const IntValue(1), isNot(StringValue('1')));
    });

    test('treats an int and a double as different values', () {
      expect(const IntValue(1), isNot(DoubleValue(1.0)));
      expect(Value.from(1), isNot(Value.from(1.0)));
      expect({const IntValue(1), DoubleValue(1.0)}, hasLength(2));
    });

    test('treats all NaNs as one value', () {
      final otherNaN = (ByteData(8)..setInt64(0, -1)).getFloat64(0);

      expect(DoubleValue(double.nan), DoubleValue(otherNaN));
      expect(DoubleValue(double.nan).hashCode, DoubleValue(otherNaN).hashCode);
      expect({DoubleValue(double.nan), DoubleValue(otherNaN)}, hasLength(1));
    });

    test('treats zero and negative zero as different values', () {
      expect(DoubleValue(0.0), isNot(DoubleValue(-0.0)));
    });

    test('replaces unpaired surrogates in strings', () {
      expect(StringValue('a\uD800b').value, 'a\u{FFFD}b');
      expect(StringValue('\uDC00').value, '\u{FFFD}');
      expect(StringValue('\u{1F600}').value, '\u{1F600}');
      expect(StringValue('\uD800'), StringValue('\u{FFFD}'));
    });
  });
}
