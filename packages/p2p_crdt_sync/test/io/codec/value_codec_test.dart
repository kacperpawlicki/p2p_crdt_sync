import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/io/codec/byte_reader.dart';
import 'package:p2p_crdt_sync/src/io/codec/byte_writer.dart';
import 'package:p2p_crdt_sync/src/io/codec/value_codec.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:test/test.dart';

import '../../helpers/generators.dart';
import '../../helpers/seeds.dart';

Uint8List encode(Value value) => (ByteWriter()..writeValue(value)).takeBytes();

Value decode(Uint8List bytes) {
  final reader = ByteReader(bytes);
  final value = reader.readValue();
  reader.expectEnd();
  return value;
}

void main() {
  group('Value codec', () {
    test('writes each type with its own tag', () {
      expect(encode(const NullValue()), [0]);
      expect(encode(const BoolValue(false)), [1]);
      expect(encode(const BoolValue(true)), [2]);
      expect(encode(const IntValue(-1)), [3, 1]);
      expect(encode(DoubleValue(1.0)), [4, 0x3F, 0xF0, 0, 0, 0, 0, 0, 0]);
      const quietNaN = [0x7F, 0xF8, 0, 0, 0, 0, 0, 0];
      expect(encode(DoubleValue(double.nan)), [4, ...quietNaN]);
      expect(encode(StringValue('ab')), [5, 2, 0x61, 0x62]);
    });

    test('rejects an unknown tag', () {
      expect(() => decode(Uint8List.fromList([6])), throwsFormatException);
      expect(() => decode(Uint8List.fromList([255])), throwsFormatException);
    });
  });

  group('Value codec properties', () {
    test('decodes every value to an equal value', () {
      forAllSeeds((random) {
        final value = randomValue(random);

        expect(decode(encode(value)), value);
      });
    });

    test('gives equal encodings exactly to equal values', () {
      forAllSeeds((random) {
        final x = randomValue(random);
        final y = randomValue(random);

        final sameEncoding = _equalBytes(encode(x), encode(y));

        expect(x == y, sameEncoding, reason: '$x vs $y');
        if (x == y) expect(x.hashCode, y.hashCode, reason: '$x vs $y');
      });
    });

    test('reports malformed data only with FormatException', () {
      forAllSeeds(count: 2000, (random) {
        final bytes = switch (random.nextInt(4)) {
          0 => [
            for (var i = random.nextInt(12); i > 0; i--) random.nextInt(256),
          ],
          1 => _truncated(random, encode(randomValue(random))),
          2 => _corrupted(random, encode(randomValue(random))),
          _ => [...encode(randomValue(random)), random.nextInt(256)],
        };

        try {
          decode(Uint8List.fromList(bytes));
        } on FormatException {
          // The only way malformed data may be reported.
        }
      });
    });
  });
}

bool _equalBytes(List<int> left, List<int> right) =>
    left.join(',') == right.join(',');

List<int> _truncated(Random random, List<int> bytes) =>
    bytes.sublist(0, random.nextInt(bytes.length));

List<int> _corrupted(Random random, List<int> bytes) {
  final copy = bytes.toList();
  copy[random.nextInt(copy.length)] = random.nextInt(256);
  return copy;
}
