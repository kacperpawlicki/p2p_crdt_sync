import 'dart:convert';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/io/codec/byte_reader.dart';
import 'package:p2p_crdt_sync/src/io/codec/byte_writer.dart';
import 'package:test/test.dart';

import '../../helpers/generators.dart';
import '../../helpers/seeds.dart';

Uint8List bytesOf(void Function(ByteWriter writer) write) {
  final writer = ByteWriter();
  write(writer);
  return writer.takeBytes();
}

ByteReader readerOf(List<int> bytes) => ByteReader(Uint8List.fromList(bytes));

Matcher throwsFormatExceptionAt(int offset) => throwsA(
  isA<FormatException>().having((error) => error.offset, 'offset', offset),
);

void main() {
  const maxInt = 0x7FFFFFFFFFFFFFFF;
  const minInt = -maxInt - 1;

  group('ByteWriter and ByteReader', () {
    test('write unsigned integers as LEB128 varints', () {
      const vectors = {
        0: [0x00],
        1: [0x01],
        127: [0x7F],
        128: [0x80, 0x01],
        300: [0xAC, 0x02],
        16384: [0x80, 0x80, 0x01],
        maxInt: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F],
      };

      vectors.forEach((value, bytes) {
        expect(bytesOf((writer) => writer.writeUnsigned(value)), bytes);
        expect(readerOf(bytes).readUnsigned(), value);
      });
    });

    test('write signed integers as zigzag-encoded varints', () {
      const vectors = {
        0: [0x00],
        -1: [0x01],
        1: [0x02],
        -2: [0x03],
        -64: [0x7F],
        64: [0x80, 0x01],
        maxInt: [0xFE, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01],
        minInt: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01],
      };

      vectors.forEach((value, bytes) {
        expect(bytesOf((writer) => writer.writeSigned(value)), bytes);
        expect(readerOf(bytes).readSigned(), value);
      });
    });

    test('write fixed-width numbers in big-endian order', () {
      final bytes = bytesOf(
        (writer) => writer
          ..writeFixed64(0x0102030405060708)
          ..writeFloat64(1.0),
      );

      expect(bytes, [1, 2, 3, 4, 5, 6, 7, 8, 0x3F, 0xF0, 0, 0, 0, 0, 0, 0]);
      final reader = ByteReader(bytes);
      expect(reader.readFixed64(), 0x0102030405060708);
      expect(reader.readFloat64(), 1.0);
    });

    test('write every NaN as the same quiet NaN', () {
      const quietNaN = [0x7F, 0xF8, 0, 0, 0, 0, 0, 0];
      final otherNaN = (ByteData(8)..setInt64(0, -1)).getFloat64(0);

      for (final nan in [double.nan, otherNaN]) {
        expect(bytesOf((writer) => writer.writeFloat64(nan)), quietNaN);
      }
    });

    test('write bytes and strings preceded by their length', () {
      expect(bytesOf((writer) => writer.writeBytes([7, 8, 9])), [3, 7, 8, 9]);
      expect(bytesOf((writer) => writer.writeString('zażółć')), [
        10,
        ...utf8.encode('zażółć'),
      ]);
      expect(readerOf([2, 0x61, 0x62]).readString(), 'ab');
      expect(readerOf([0]).readBytes(), isEmpty);
    });

    test('reject arguments outside the format', () {
      final writer = ByteWriter();

      expect(() => writer.writeByte(256), throwsRangeError);
      expect(() => writer.writeByte(-1), throwsRangeError);
      expect(() => writer.writeUnsigned(-1), throwsRangeError);
    });

    test('report truncated data', () {
      expect(() => readerOf([]).readByte(), throwsFormatExceptionAt(0));
      expect(() => readerOf([0x80]).readUnsigned(), throwsFormatExceptionAt(1));
      expect(() => readerOf([1, 2]).readFixed64(), throwsFormatExceptionAt(0));
      expect(() => readerOf([1, 2]).readFloat64(), throwsFormatExceptionAt(0));
      expect(() => readerOf([5, 1, 2]).readBytes(), throwsFormatExceptionAt(1));
    });

    test('reject varints longer than necessary', () {
      expect(
        () => readerOf([0x80, 0x00]).readUnsigned(),
        throwsFormatException,
      );
      expect(
        () => readerOf([0x81, 0x80, 0x00]).readSigned(),
        throwsFormatException,
      );
    });

    test('reject varints that exceed 64 bits', () {
      final tooLarge = [...List.filled(9, 0xFF), 0x02];
      final tooLong = List.filled(11, 0xFF);

      expect(() => readerOf(tooLarge).readSigned(), throwsFormatExceptionAt(0));
      expect(() => readerOf(tooLong).readSigned(), throwsFormatExceptionAt(0));
    });

    test('reject unsigned values that need the 64th bit', () {
      final bytes = [...List.filled(9, 0xFF), 0x01];

      expect(() => readerOf(bytes).readUnsigned(), throwsFormatExceptionAt(0));
      expect(readerOf(bytes).readSigned(), minInt);
    });

    test('reject invalid UTF-8', () {
      final malformed = [
        [0xC3, 0x28],
        [0xC0, 0x80],
        [0xED, 0xA0, 0x80],
      ];

      for (final bytes in malformed) {
        final reader = readerOf([7, bytes.length, ...bytes])..readByte();
        expect(reader.readString, throwsFormatExceptionAt(1));
      }
    });

    test('report trailing bytes', () {
      final reader = readerOf([1, 2])..readByte();

      expect(reader.expectEnd, throwsFormatExceptionAt(1));
      reader.readByte();
      expect(reader.isAtEnd, isTrue);
      reader.expectEnd();
    });
  });

  group('ByteWriter and ByteReader properties', () {
    test('read back any sequence of writes', () {
      forAllSeeds((random) {
        final writer = ByteWriter();
        final checks = <void Function(ByteReader reader)>[];

        for (var i = 0; i < 20; i++) {
          switch (random.nextInt(7)) {
            case 0:
              final value = random.nextInt(256);
              writer.writeByte(value);
              checks.add((reader) => expect(reader.readByte(), value));
            case 1:
              final value = randomInt(random) & maxInt;
              writer.writeUnsigned(value);
              checks.add((reader) => expect(reader.readUnsigned(), value));
            case 2:
              final value = randomInt(random);
              writer.writeSigned(value);
              checks.add((reader) => expect(reader.readSigned(), value));
            case 3:
              final value = randomInt(random);
              writer.writeFixed64(value);
              checks.add((reader) => expect(reader.readFixed64(), value));
            case 4:
              final value = randomDouble(random);
              writer.writeFloat64(value);
              checks.add(
                (reader) => expectSameDouble(reader.readFloat64(), value),
              );
            case 5:
              final value = [
                for (var j = random.nextInt(6); j > 0; j--) random.nextInt(256),
              ];
              writer.writeBytes(value);
              checks.add((reader) => expect(reader.readBytes(), value));
            default:
              final value = randomString(random);
              writer.writeString(value);
              final expected = utf8.decode(utf8.encode(value));
              checks.add((reader) => expect(reader.readString(), expected));
          }
        }

        final reader = ByteReader(writer.takeBytes());
        for (final check in checks) {
          check(reader);
        }
        reader.expectEnd();
      });
    });
  });
}

void expectSameDouble(double actual, double expected) {
  if (expected.isNaN) {
    expect(actual, isNaN);
  } else {
    expect(actual, expected);
    expect(actual.isNegative, expected.isNegative, reason: 'sign of $actual');
  }
}
