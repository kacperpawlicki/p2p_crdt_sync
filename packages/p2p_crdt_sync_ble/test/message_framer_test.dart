import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:p2p_crdt_sync_ble/src/message_framer.dart';

Uint8List randomMessage(Random random, int length) =>
    Uint8List.fromList([for (var i = 0; i < length; i++) random.nextInt(256)]);

void main() {
  late MessageFramer sender;
  late MessageFramer receiver;

  setUp(() {
    sender = MessageFramer();
    receiver = MessageFramer();
  });

  test('puts messages of any length back together', () {
    const maxFrameLength = 20;
    final random = Random(1);
    for (var length = 0; length <= 100; length++) {
      final message = randomMessage(random, length);
      final frames = sender.split(message, maxFrameLength);

      for (final frame in frames.take(frames.length - 1)) {
        expect(frame, hasLength(maxFrameLength));
        expect(receiver.join(frame), isNull);
      }
      expect(frames.last.length, lessThanOrEqualTo(maxFrameLength));
      expect(receiver.join(frames.last), message);
    }
  });

  test('puts together a message of more frames than there are numbers', () {
    final message = randomMessage(Random(1), 10000);

    Uint8List? received;
    for (final frame in sender.split(message, 20)) {
      expect(received, isNull);
      received = receiver.join(frame);
    }

    expect(received, message);
  });

  test('notices a lost frame', () {
    final frames = sender.split(Uint8List(100), 20);

    receiver.join(frames[0]);
    expect(() => receiver.join(frames[2]), throwsFormatException);
  });

  test('notices a lost message', () {
    sender.split(Uint8List(5), 20);
    final next = sender.split(Uint8List(5), 20);

    expect(() => receiver.join(next.single), throwsFormatException);
  });

  test('rejects an empty frame', () {
    expect(() => receiver.join(Uint8List(0)), throwsFormatException);
  });
}
