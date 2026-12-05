import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/document/document_state.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/message_codec.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/sync_message.dart';
import 'package:test/test.dart';

import '../../helpers/document_generator.dart';
import '../../helpers/malformed_bytes.dart';
import '../../helpers/seeds.dart';

const testNames = ['', 'abc', 'ąę', '😀'];

SyncMessage randomMessage(Random random) {
  final history = randomDocumentHistory(random, steps: 10);
  final states = [...history.states, ...history.deltas];
  final documentId = testNames[random.nextInt(testNames.length)];
  DocumentState randomState() => states[random.nextInt(states.length)];

  switch (random.nextInt(4)) {
    case 0:
      final deviceName = testNames[random.nextInt(testNames.length)];
      return HelloMessage(ReplicaId.random(random), deviceName);
    case 1:
      return SummaryMessage(documentId, randomState().context);
    case 2:
      final deltas = [
        for (var i = random.nextInt(4); i > 0; i--) randomState(),
      ];
      return DeltasMessage(documentId, deltas);
    default:
      return FullStateMessage(documentId, randomState());
  }
}

Matcher isMessage(SyncMessage expected) => switch (expected) {
  HelloMessage() =>
    isA<HelloMessage>()
        .having((message) => message.replica, 'replica', expected.replica)
        .having(
          (message) => message.deviceName,
          'deviceName',
          expected.deviceName,
        ),
  SummaryMessage() =>
    isA<SummaryMessage>()
        .having(
          (message) => message.documentId,
          'documentId',
          expected.documentId,
        )
        .having((message) => message.context, 'context', expected.context),
  DeltasMessage() =>
    isA<DeltasMessage>()
        .having(
          (message) => message.documentId,
          'documentId',
          expected.documentId,
        )
        .having((message) => message.deltas, 'deltas', expected.deltas),
  FullStateMessage() =>
    isA<FullStateMessage>()
        .having(
          (message) => message.documentId,
          'documentId',
          expected.documentId,
        )
        .having((message) => message.state, 'state', expected.state),
};

void main() {
  group('Message codec', () {
    test('writes hello in the documented layout', () {
      const helloType = 0;
      const idOf42 = [0, 0, 0, 0, 0, 0, 0, 42];

      final bytes = encodeMessage(HelloMessage(ReplicaId(42), 'abc'));

      expect(bytes, [
        protocolVersion,
        helloType,
        ...idOf42,
        3,
        ...utf8.encode('abc'),
      ]);
    });

    test('reads back edge cases', () {
      final messages = [
        HelloMessage(ReplicaId(0), ''),
        HelloMessage(ReplicaId(0x7FFFFFFFFFFFFFFF), 'abc'),
        const SummaryMessage('', DotContext()),
        const DeltasMessage('abc', []),
        const FullStateMessage('abc', DocumentState.empty),
      ];

      for (final message in messages) {
        expect(decodeMessage(encodeMessage(message)), isMessage(message));
      }
    });

    test('rejects an unknown protocol version', () {
      final bytes = encodeMessage(const DeltasMessage('abc', []));
      bytes[0] = protocolVersion + 1;

      expect(() => decodeMessage(bytes), throwsFormatException);
    });

    test('rejects an unknown message type', () {
      final bytes = Uint8List.fromList([protocolVersion, 4]);

      expect(() => decodeMessage(bytes), throwsFormatException);
    });

    test('rejects empty data', () {
      expect(() => decodeMessage(Uint8List(0)), throwsFormatException);
    });
  });

  group('Message codec properties', () {
    test('reads back every message', () {
      forAllSeeds((random) {
        final message = randomMessage(random);
        final bytes = encodeMessage(message);

        expect(bytes.first, protocolVersion);
        expect(decodeMessage(bytes), isMessage(message));
      });
    });

    test('rejects data cut off anywhere or followed by more bytes', () {
      forAllSeeds(count: 100, (random) {
        final bytes = encodeMessage(randomMessage(random));

        for (var length = 0; length < bytes.length; length++) {
          final cutOff = bytes.sublist(0, length);
          expect(() => decodeMessage(cutOff), throwsFormatException);
        }
        final longer = Uint8List.fromList([...bytes, random.nextInt(256)]);
        expect(() => decodeMessage(longer), throwsFormatException);
      });
    });

    test('reports malformed data only with FormatException', () {
      forAllSeeds(count: 2000, (random) {
        final valid = encodeMessage(randomMessage(random));
        final bytes = switch (random.nextInt(3)) {
          0 => randomBytes(random),
          1 => truncated(random, valid),
          _ => corrupted(random, valid),
        };

        try {
          decodeMessage(Uint8List.fromList(bytes));
        } on FormatException {
          // The only way malformed data may be reported.
        }
      });
    });
  });
}
