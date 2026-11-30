import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/io/codec/byte_writer.dart';
import 'package:p2p_crdt_sync/src/io/codec/change_tracking_codec.dart';
import 'package:p2p_crdt_sync/src/io/codec/document_codec.dart';
import 'package:p2p_crdt_sync/src/io/codec/value_codec.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:test/test.dart';

import '../../helpers/document_generator.dart';
import '../../helpers/seeds.dart';

/// Writes a context holding [dots], followed by [writeFields].
Uint8List documentBytes(
  List<Dot> dots,
  void Function(ByteWriter writer, ReplicaTable table) writeFields,
) {
  final context = DotContext.of(dots);
  final table = ReplicaTable.of(context);
  final writer = ByteWriter()
    ..writeReplicaTable(table)
    ..writeDotContext(context, table);
  writeFields(writer, table);
  return writer.takeBytes();
}

List<int> randomBytes(Random random) => [
  for (var i = random.nextInt(40); i > 0; i--) random.nextInt(256),
];

List<int> truncated(Random random, List<int> bytes) =>
    bytes.sublist(0, random.nextInt(bytes.length));

List<int> corrupted(Random random, List<int> bytes) {
  final copy = bytes.toList();
  copy[random.nextInt(copy.length)] = random.nextInt(256);
  return copy;
}

int occurrences(List<int> bytes, List<int> pattern) {
  var count = 0;
  for (var start = 0; start + pattern.length <= bytes.length; start++) {
    final window = bytes.sublist(start, start + pattern.length);
    if (window.join(',') == pattern.join(',')) count++;
  }
  return count;
}

void main() {
  final a = ReplicaId(1);
  const idOfA = [0, 0, 0, 0, 0, 0, 0, 1];
  final letter = StringValue('a');

  group('Document codec', () {
    test('writes a set addition in the documented layout', () {
      final delta = Document(a).addToSet('tags', letter);

      expect(encodeDocumentState(delta), [
        ...[1, ...idOfA], // replica table
        ...[1, 0, 1, 0], // version vector and empty cloud
        ...[1, 4, 0x74, 0x61, 0x67, 0x73, 0], // one field "tags", a set
        ...[1, 5, 1, 0x61, 1, 0, 1], // element "a" with one dot
      ]);
    });

    test('writes the identifier of each replica only once', () {
      final document = Document(a);
      for (var element = 0; element < 20; element++) {
        document.addToSet('tags', IntValue(element));
      }

      final bytes = encodeDocumentState(document.state);

      expect(occurrences(bytes, idOfA), 1);
    });

    test('rejects a dot of a field that is not in the context', () {
      final bytes = documentBytes([Dot(a, 1)], (writer, table) {
        writer
          ..writeUnsigned(1)
          ..writeString('tags')
          ..writeByte(0)
          ..writeUnsigned(1)
          ..writeValue(letter)
          ..writeUnsigned(1)
          ..writeDot(Dot(a, 2), table);
      });

      expect(() => decodeDocumentState(bytes), throwsFormatException);
    });

    test('rejects a dot that appears twice', () {
      final bytes = documentBytes([Dot(a, 1)], (writer, table) {
        writer.writeUnsigned(2);
        for (final name in ['tags', 'labels']) {
          writer
            ..writeString(name)
            ..writeByte(0)
            ..writeUnsigned(1)
            ..writeValue(letter)
            ..writeUnsigned(1)
            ..writeDot(Dot(a, 1), table);
        }
      });

      expect(() => decodeDocumentState(bytes), throwsFormatException);
    });

    test('rejects a repeated field, element or key', () {
      final repeatedField = documentBytes([], (writer, _) {
        writer
          ..writeUnsigned(2)
          ..writeString('tags')
          ..writeByte(0)
          ..writeUnsigned(0)
          ..writeString('tags')
          ..writeByte(0)
          ..writeUnsigned(0);
      });
      final repeatedElement = documentBytes([], (writer, _) {
        writer
          ..writeUnsigned(1)
          ..writeString('tags')
          ..writeByte(0)
          ..writeUnsigned(2)
          ..writeValue(letter)
          ..writeUnsigned(0)
          ..writeValue(letter)
          ..writeUnsigned(0);
      });
      final repeatedKey = documentBytes([], (writer, _) {
        writer
          ..writeUnsigned(1)
          ..writeString('items')
          ..writeByte(2)
          ..writeUnsigned(2)
          ..writeValue(letter)
          ..writeUnsigned(0)
          ..writeValue(letter)
          ..writeUnsigned(0);
      });

      for (final bytes in [repeatedField, repeatedElement, repeatedKey]) {
        expect(() => decodeDocumentState(bytes), throwsFormatException);
      }
    });

    test('leaves out elements without dots and records without fields', () {
      final bytes = documentBytes([Dot(a, 1)], (writer, _) {
        writer
          ..writeUnsigned(2)
          ..writeString('tags')
          ..writeByte(0)
          ..writeUnsigned(1)
          ..writeValue(letter)
          ..writeUnsigned(0)
          ..writeString('items')
          ..writeByte(2)
          ..writeUnsigned(1)
          ..writeValue(letter)
          ..writeUnsigned(0);
      });

      final state = decodeDocumentState(bytes);

      expect(state.fields, isEmpty);
      expect(state.context, DotContext.of([Dot(a, 1)]));
    });

    test('rejects an unknown field type', () {
      final bytes = documentBytes([], (writer, _) {
        writer
          ..writeUnsigned(1)
          ..writeString('tags')
          ..writeByte(3);
      });

      expect(() => decodeDocumentState(bytes), throwsFormatException);
    });
  });

  group('Document codec properties', () {
    test('reads back every state and delta', () {
      forAllSeeds((random) {
        final history = randomDocumentHistory(random);

        for (final state in [...history.states, ...history.deltas]) {
          final bytes = encodeDocumentState(state);
          expect(decodeDocumentState(bytes), state);
          expect(encodedSize(state), bytes.length);
        }
      });
    });

    test('reports malformed data only with FormatException', () {
      forAllSeeds(count: 2000, (random) {
        final history = randomDocumentHistory(random, steps: 10);
        final states = [...history.states, ...history.deltas];
        final valid = encodeDocumentState(
          states[random.nextInt(states.length)],
        );
        final bytes = switch (random.nextInt(4)) {
          0 => randomBytes(random),
          1 => truncated(random, valid),
          2 => corrupted(random, valid),
          _ => [...valid, random.nextInt(256)],
        };

        try {
          decodeDocumentState(Uint8List.fromList(bytes));
        } on FormatException {
          // The only way malformed data may be reported.
        }
      });
    });
  });
}
