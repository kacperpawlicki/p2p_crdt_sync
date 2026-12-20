import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:p2p_crdt_sync/p2p_crdt_sync.dart';
import 'package:p2p_crdt_sync_ble/src/ble_connection.dart';

final class FakeLink implements BleLink {
  late BleConnection other;
  bool broken = false;
  bool disconnected = false;

  @override
  Future<int> maxFrameLength() async => 20;

  @override
  Future<void> send(Uint8List frame) async {
    if (broken) throw StateError('broken');
    other.receive(frame);
  }

  @override
  Future<void> disconnect() async {
    disconnected = true;
  }
}

void main() {
  late FakeLink link;
  late BleConnection connection;
  late BleConnection other;

  setUp(() {
    link = FakeLink();
    connection = BleConnection(link, (_) {});
    other = BleConnection(FakeLink(), (_) {});
    link.other = other;
  });

  final throwsClosed = throwsA(isA<ConnectionClosedException>());

  test('delivers messages sent at once whole and in order', () async {
    final received = <List<int>>[];
    other.messages.listen((message) => received.add(message));
    final long = Uint8List.fromList([for (var i = 0; i < 100; i++) i]);
    final short = Uint8List.fromList([1, 2, 3]);

    await Future.wait([connection.send(long), connection.send(short)]);
    await pumpEventQueue();

    expect(received, [long, short]);
  });

  test('closes when a frame cannot be sent', () async {
    link.broken = true;

    await expectLater(connection.send(Uint8List(5)), throwsClosed);
    await connection.done;

    expect(link.disconnected, isTrue);
    await expectLater(connection.send(Uint8List(5)), throwsClosed);
  });

  test('lets a ping in between the frames of a message', () async {
    final received = <List<int>>[];
    other.messages.listen((message) => received.add(message));
    final long = Uint8List.fromList([for (var i = 0; i < 100; i++) i]);

    await Future.wait([connection.send(long), connection.ping()]);
    await pumpEventQueue();

    expect(received, [long]);
    expect(other.isClosed, isFalse);
  });

  test('closes when a ping gets no answer', () async {
    link.broken = true;

    await connection.ping();

    expect(connection.isClosed, isTrue);
    expect(link.disconnected, isTrue);
  });

  test('closes when a frame was lost', () async {
    connection.receive(Uint8List.fromList([5, 1, 2, 3]));
    await connection.done;

    expect(link.disconnected, isTrue);
  });

  test('ends without disconnecting when the other device left', () async {
    connection.linkLost();
    await connection.done;

    expect(link.disconnected, isFalse);
    await expectLater(connection.send(Uint8List(5)), throwsClosed);
  });
}
