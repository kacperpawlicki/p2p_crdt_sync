import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/hlc_timestamp.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/io/codec/byte_reader.dart';
import 'package:p2p_crdt_sync/src/io/codec/byte_writer.dart';
import 'package:p2p_crdt_sync/src/io/codec/change_tracking_codec.dart';
import 'package:test/test.dart';

import '../../helpers/generators.dart';
import '../../helpers/seeds.dart';

Uint8List bytesOf(void Function(ByteWriter writer) write) {
  final writer = ByteWriter();
  write(writer);
  return writer.takeBytes();
}

ReplicaTable writeContextWithTable(ByteWriter writer, DotContext context) {
  final table = ReplicaTable.of(context);
  writer
    ..writeReplicaTable(table)
    ..writeDotContext(context, table);
  return table;
}

DotContext decodeContext(List<int> bytes) {
  final reader = ByteReader(Uint8List.fromList(bytes));
  final table = reader.readReplicaTable();
  final context = reader.readDotContext(table);
  reader.expectEnd();
  return context;
}

void main() {
  final a = ReplicaId(1);
  const idOfA = [0, 0, 0, 0, 0, 0, 0, 1];

  group('Change tracking codec', () {
    test('writes the replica table, the vector and the cloud', () {
      final context = DotContext.of([Dot(a, 1), Dot(a, 3)]);
      final bytes = bytesOf((writer) => writeContextWithTable(writer, context));

      expect(bytes, [1, ...idOfA, 1, 0, 1, 1, 0, 3]);
    });

    test('refers to the replicas of dots by their index in the table', () {
      final context = DotContext.of([Dot(a, 1), Dot(ReplicaId(2), 5)]);
      final writer = ByteWriter();
      final table = writeContextWithTable(writer, context);
      writer.writeDot(Dot(ReplicaId(2), 7), table);
      final reader = ByteReader(writer.takeBytes());

      final readTable = reader.readReplicaTable();
      final decoded = reader.readDotContext(readTable);

      expect(decoded, context);
      expect(reader.readDot(readTable), Dot(ReplicaId(2), 7));
      reader.expectEnd();
    });

    test('writes a timestamp without its replica', () {
      final timestamp = HlcTimestamp(1000, 2, a);
      final bytes = bytesOf((writer) => writer.writeTimestamp(timestamp));

      expect(ByteReader(bytes).readTimestamp(a), timestamp);
      expect(bytes, hasLength(3));
    });

    test('reads a long prefix without walking it', () {
      final bytes = bytesOf(
        (writer) => writer
          ..writeUnsigned(1)
          ..writeFixed64(1)
          ..writeUnsigned(1)
          ..writeUnsigned(0)
          ..writeUnsigned(1 << 40)
          ..writeUnsigned(0),
      );

      final context = decodeContext(bytes);

      expect(context.versionVector, {a: 1 << 40});
      expect(context.contains(Dot(a, 1 << 40)), isTrue);
    });

    test('brings a context read in non-canonical form to canonical form', () {
      final bytes = [1, ...idOfA, 1, 0, 1, 2, 0, 1, 0, 2];

      expect(decodeContext(bytes), DotContext.of([Dot(a, 1), Dot(a, 2)]));
    });

    test('rejects malformed contexts', () {
      final malformed = {
        'repeated replica': [2, ...idOfA, ...idOfA, 0, 0],
        'negative replica': [1, ...List.filled(8, 0xFF), 0, 0],
        'index out of range': [1, ...idOfA, 1, 1, 1, 0],
        'prefix of zero': [1, ...idOfA, 1, 0, 0, 0],
        'repeated prefix': [1, ...idOfA, 2, 0, 1, 0, 2, 0],
        'counter of zero': [1, ...idOfA, 0, 1, 0, 0],
        'repeated dot': [1, ...idOfA, 0, 2, 0, 3, 0, 3],
        'truncated': [1, ...idOfA, 1, 0],
      };

      malformed.forEach((name, bytes) {
        expect(() => decodeContext(bytes), throwsFormatException, reason: name);
      });
    });
  });

  group('Change tracking codec properties', () {
    test('reads back every context', () {
      forAllSeeds((random) {
        final context = DotContext.of(randomDots(random));

        final bytes = bytesOf(
          (writer) => writeContextWithTable(writer, context),
        );

        expect(decodeContext(bytes), context);
      });
    });
  });
}
