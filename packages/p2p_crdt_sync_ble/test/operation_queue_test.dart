import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:p2p_crdt_sync_ble/src/operation_queue.dart';

void main() {
  test('starts an operation only after the previous one ends', () async {
    final queue = OperationQueue();
    final first = Completer<int>();
    var secondStarted = false;

    final firstResult = queue.run(() => first.future);
    final secondResult = queue.run(() async {
      secondStarted = true;
      return 2;
    });
    await pumpEventQueue();
    expect(secondStarted, isFalse);

    first.complete(1);
    expect(await firstResult, 1);
    expect(await secondResult, 2);
  });

  test('goes on after a failed operation', () async {
    final queue = OperationQueue();

    final failed = queue.run(() async => throw StateError('failed'));
    final next = queue.run(() async => 'done');

    await expectLater(failed, throwsStateError);
    expect(await next, 'done');
  });

  test('gives up an operation that never ends', () async {
    final queue = OperationQueue(timeout: Duration.zero);

    final stuck = queue.run(() => Completer<void>().future);

    await expectLater(stuck, throwsA(isA<TimeoutException>()));
  });
}
