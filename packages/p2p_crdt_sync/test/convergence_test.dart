import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/message_codec.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/sync_message.dart';
import 'package:test/test.dart';

import 'helpers/document_generator.dart';
import 'helpers/network.dart';
import 'helpers/seeds.dart';

final class PendingReply {
  final Device to;
  final Uint8List bytes;

  PendingReply(this.to, this.bytes);
}

final class Totals {
  int deltaReplies = 0;
  int fullStateReplies = 0;
  int lost = 0;
  int delayed = 0;
  int duplicated = 0;
  int absences = 0;
  int restarts = 0;

  void expectEveryKindSeen() {
    expect(deltaReplies, isPositive, reason: 'delta replies');
    expect(fullStateReplies, isPositive, reason: 'full state replies');
    expect(lost, isPositive, reason: 'lost messages');
    expect(delayed, isPositive, reason: 'delayed replies');
    expect(duplicated, isPositive, reason: 'duplicated replies');
    expect(absences, isPositive, reason: 'absences');
    expect(restarts, isPositive, reason: 'restarts');
  }
}

/// Devices change their documents and meet over a channel that loses,
/// duplicates and delays messages. In the end they must hold the same state.
void runCase(Random random, Totals totals) {
  final count = 3 + random.nextInt(3);
  final devices = [
    for (var id = 1; id <= count; id++)
      Device(ReplicaId(id), bufferSize: 1 + random.nextInt(16)),
  ];
  final faults = Faults.random(random);
  final steps = 50 + random.nextInt(151);
  final description = '$count devices, $steps steps, $faults';
  final pending = <PendingReply>[];

  void receiveTwice(Device device, Uint8List reply) {
    device.receive(reply);
    final once = device.state;
    device.receive(reply);
    expect(device.state, once, reason: 'reply applied twice: $description');
  }

  void send(Device to, Uint8List reply, Faults faults) {
    if (random.nextDouble() < faults.loss) {
      totals.lost++;
    } else if (random.nextDouble() < faults.delay) {
      totals.delayed++;
      pending.add(PendingReply(to, reply));
    } else {
      receiveTwice(to, reply);
      if (random.nextDouble() < faults.duplicate) {
        totals.duplicated++;
        pending.add(PendingReply(to, reply));
      }
    }
  }

  // Returns whether the answerer sent anything.
  bool ask(Device asker, Device answerer, Faults faults) {
    if (random.nextDouble() < faults.loss) {
      totals.lost++;
      return false;
    }
    final reply = answerer.replyTo(asker.summary());
    var sentAnything = true;
    switch (reply) {
      case DeltasMessage():
        if (reply.deltas.isEmpty) {
          sentAnything = false;
        } else {
          totals.deltaReplies++;
          expect(
            mergeAll(asker.state, reply.deltas),
            asker.state.merge(answerer.state),
            reason: 'delta reply: $description',
          );
        }
      case FullStateMessage():
        totals.fullStateReplies++;
      case HelloMessage():
      case SummaryMessage():
        fail('Not a reply: $reply');
    }
    send(asker, encodeMessage(reply), faults);
    return sentAnything;
  }

  bool meet(Device a, Device b, Faults faults) {
    final sentToA = ask(a, b, faults);
    final sentToB = ask(b, a, faults);
    return sentToA || sentToB;
  }

  for (var step = 0; step < steps; step++) {
    final device = devices[random.nextInt(devices.length)];
    device.time = max(0, device.time + random.nextInt(31) - 10);
    switch (random.nextInt(20)) {
      case < 8:
        device.change(random);
      case < 16:
        final other = devices[random.nextInt(devices.length)];
        if (other != device && device.online && other.online) {
          meet(device, other, faults);
        }
      case < 17:
        if (pending.isNotEmpty) {
          final waiting = pending.removeAt(random.nextInt(pending.length));
          receiveTwice(waiting.to, waiting.bytes);
        }
      case < 19:
        device.online = !device.online;
        if (!device.online) totals.absences++;
      default:
        device.restart();
        totals.restarts++;
    }
  }

  for (final device in devices) {
    device.online = true;
  }
  for (final waiting in pending) {
    receiveTwice(waiting.to, waiting.bytes);
  }
  var quiet = false;
  for (var round = 0; round < 10 && !quiet; round++) {
    quiet = true;
    for (final a in devices) {
      for (final b in devices) {
        if (a != b && meet(a, b, Faults.none)) quiet = false;
      }
    }
  }

  expect(quiet, isTrue, reason: 'no quiescence: $description');
  final first = devices.first.document;
  for (final device in devices) {
    final document = device.document;
    expect(document.state, first.state, reason: description);
    expect(document.setElements('tags'), first.setElements('tags'));
    expect(document.registerValue('title'), first.registerValue('title'));
    for (final key in first.recordKeys('items')) {
      expect(document.recordOf('items', key), first.recordOf('items', key));
    }
  }
}

void main() {
  group('Core convergence', () {
    test('replicas converge over an unreliable channel', () {
      final totals = Totals();
      forAllSeeds((random) => runCase(random, totals));
      totals.expectEveryKindSeen();
    });

    test(
      'replicas converge over an unreliable channel, many seeds',
      () {
        final totals = Totals();
        forAllSeeds(count: 10000, (random) => runCase(random, totals));
        totals.expectEveryKindSeen();
      },
      tags: 'slow',
      timeout: const Timeout(Duration(minutes: 10)),
    );
  });
}
