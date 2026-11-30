import 'dart:math';

import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/hlc_timestamp.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/data/document/document_state.dart';
import 'package:p2p_crdt_sync/src/data/document/field_type_conflict_exception.dart';
import 'package:test/test.dart';

import '../../helpers/generators.dart';
import '../../helpers/seeds.dart';

/// A document with a controllable clock that can restart from its saved
/// state.
final class Device {
  final ReplicaId id;
  int time;
  late Document document = Document(id, wallClock: () => time);

  Device(this.id, {this.time = 1000});

  void restart() => document = Document(
    id,
    state: document.state,
    clockState: document.clockState,
    wallClock: () => time,
  );
}

/// Random operations on three documents that also restart. Checks along the
/// way that no dot or timestamp is issued twice.
final class RandomRun {
  final devices = [for (final id in testReplicas) Device(id)];
  final deltas = <DocumentState>[];

  Value? latestTitle;

  final bool _clears;
  final _issuedDots = <Dot>{};
  final _lastTimestamps = <ReplicaId, HlcTimestamp>{};
  HlcTimestamp? _latestTitleTimestamp;

  RandomRun(Random random, {bool clears = true, int steps = 40})
    : _clears = clears {
    for (var step = 0; step < steps; step++) {
      final device = devices[random.nextInt(devices.length)];
      device.time = max(0, device.time + random.nextInt(41) - 15);
      switch (random.nextInt(5)) {
        case 0 || 1:
          _operate(device, random);
        case 2:
          if (deltas.isNotEmpty) {
            device.document.apply(deltas[random.nextInt(deltas.length)]);
          }
        case 3:
          device.document.apply(
            devices[random.nextInt(devices.length)].document.state,
          );
        default:
          device.restart();
      }
    }
  }

  void _operate(Device device, Random random) {
    final document = device.document;
    final element = testElements[random.nextInt(testElements.length)];
    final before = document.state.context.versionVector[device.id] ?? 0;
    var operation = random.nextInt(6);
    if (!_clears && operation == 3) operation = 2;

    final delta = switch (operation) {
      0 => document.addToSet('tags', element),
      1 => document.removeFromSet('tags', element),
      2 => document.writeRegister('title', element),
      3 => document.clearRegister('title'),
      4 => document.putRecord('items', element, _recordFields(random, element)),
      _ => document.removeRecord('items', element),
    };
    if (delta == null) return;
    deltas.add(delta);

    final after = document.state.context.versionVector[device.id]!;
    for (var counter = before + 1; counter <= after; counter++) {
      final dot = Dot(device.id, counter);
      expect(_issuedDots, isNot(contains(dot)), reason: 'dot issued twice');
      _issuedDots.add(dot);
    }
    if (operation == 2 || operation == 4) {
      final timestamp = document.clockState;
      final previous = _lastTimestamps[device.id];
      if (previous != null) {
        expect(timestamp.compareTo(previous), isPositive, reason: '$timestamp');
      }
      _lastTimestamps[device.id] = timestamp;

      final latest = _latestTitleTimestamp;
      if (operation == 2 &&
          (latest == null || timestamp.compareTo(latest) > 0)) {
        _latestTitleTimestamp = timestamp;
        latestTitle = element;
      }
    }
  }

  static Map<String, Value> _recordFields(Random random, Value element) {
    final fields = <String, Value>{'name': element};
    if (random.nextBool()) fields['bought'] = element;
    return fields;
  }
}

void main() {
  final a = ReplicaId(1);
  final b = ReplicaId(2);
  final milk = StringValue('milk');
  final bread = StringValue('bread');

  group('Document', () {
    test('adds to and removes from a set', () {
      final document = Document(a);

      final added = document.addToSet('tags', milk);
      expect(document.setElements('tags'), {milk});
      expect(added.fields.keys, {'tags'});

      document.removeFromSet('tags', milk);
      expect(document.setElements('tags'), isEmpty);
    });

    test('writes and clears a register', () {
      final document = Document(a, wallClock: () => 1000);

      document.writeRegister('title', milk);
      expect(document.registerValue('title'), milk);
      expect(document.clockState, HlcTimestamp(1000, 0, a));

      document.clearRegister('title');
      expect(document.registerValue('title'), isNull);
    });

    test('puts and removes records with a dot for each field', () {
      final document = Document(a);

      final put = document.putRecord('items', milk, {
        'name': milk,
        'bought': const BoolValue(false),
      });
      expect(document.recordKeys('items'), {milk});
      expect(put.context, DotContext.of([Dot(a, 1), Dot(a, 2)]));

      document.removeRecord('items', milk);
      expect(document.recordOf('items', milk), isEmpty);
    });

    test('issues consecutive dots across fields', () {
      final document = Document(a)
        ..addToSet('tags', milk)
        ..writeRegister('title', milk)
        ..putRecord('items', milk, {'name': milk});

      expect(document.state.context.versionVector, {a: 3});
    });

    test('uses no dot for a change without effect', () {
      final document = Document(a);

      expect(document.removeFromSet('tags', milk), isNull);
      expect(document.clearRegister('title'), isNull);
      expect(document.removeRecord('items', milk), isNull);
      expect(
        document.addToSet('tags', milk).context,
        DotContext.of([Dot(a, 1)]),
      );
    });

    test('stamps a write after a received one later despite a slow clock', () {
      final fast = Document(a, wallClock: () => 5000);
      final slow = Document(b, wallClock: () => 1000);

      slow.apply(fast.writeRegister('title', milk));
      fast.apply(slow.writeRegister('title', bread));

      expect(slow.registerValue('title'), bread);
      expect(fast.registerValue('title'), bread);
      expect(slow.state, fast.state);
    });

    test('lets a write made after seeing a newer one win over an older '
        'concurrent one', () {
      final fast = Document(a, wallClock: () => 5000);
      final middle = Document(ReplicaId(3), wallClock: () => 3000);
      final slow = Document(b, wallClock: () => 1000);
      final concurrent = middle.writeRegister('title', milk);

      slow.apply(fast.writeRegister('title', bread));
      slow.writeRegister('title', StringValue('tea'));
      slow.apply(concurrent);

      expect(slow.registerValue('title'), StringValue('tea'));
    });

    test('applies the same delta twice without further change', () {
      final source = Document(a);
      final target = Document(b);
      final delta = source.addToSet('tags', milk);

      target.apply(delta);
      final once = target.state;
      target.apply(delta);

      expect(target.state, once);
    });

    test('rejects using a field name with another type', () {
      final document = Document(a)..setElements('tags');
      document.writeRegister('title', milk);

      expect(() => document.writeRegister('tags', milk), throwsStateError);
      expect(() => document.recordKeys('title'), throwsStateError);
    });

    test('rejects changes that hold a declared field with another type', () {
      final document = Document(a)..setElements('items');
      final state = document.state;
      final clock = document.clockState;
      final other = Document(b);

      expect(
        () => document.apply(other.putRecord('items', milk, {'name': milk})),
        throwsA(isA<FieldTypeConflictException>()),
      );
      expect(document.state, state);
      expect(document.clockState, clock);
    });

    test('takes the type of a field received from another replica', () {
      final document = Document(a);
      document.apply(Document(b).putRecord('items', milk, {'name': milk}));

      expect(document.recordKeys('items'), {milk});
      expect(() => document.setElements('items'), throwsStateError);
    });

    test('continues dots and timestamps after a restart', () {
      final device = Device(a);
      device.document
        ..writeRegister('title', milk)
        ..writeRegister('title', bread);
      final before = device.document.clockState;

      device
        ..time = 500
        ..restart();
      final delta = device.document.writeRegister('title', milk);

      expect(delta.context.contains(Dot(a, 3)), isTrue);
      expect(device.document.clockState.compareTo(before), isPositive);
    });
  });

  group('Document properties', () {
    test('replicas converge, issuing no dot or timestamp twice', () {
      forAllSeeds((random) {
        final run = RandomRun(random);

        for (final device in run.devices) {
          final delivery = [
            ...run.deltas,
            ...run.deltas.where((_) => random.nextBool()),
          ]..shuffle(random);
          delivery.forEach(device.document.apply);
        }

        final first = run.devices.first.document.state;
        for (final device in run.devices) {
          expect(device.document.state, first);
        }
      });
    });

    test('the latest register write wins when nothing is cleared', () {
      forAllSeeds((random) {
        final run = RandomRun(random, clears: false);

        for (final device in run.devices) {
          run.deltas.forEach(device.document.apply);
          expect(device.document.registerValue('title'), run.latestTitle);
        }
      });
    });

    test('applying all deltas equals merging all full states', () {
      forAllSeeds((random) {
        final run = RandomRun(random);

        final fromDeltas = Document(ReplicaId(98));
        run.deltas.forEach(fromDeltas.apply);
        final fromStates = Document(ReplicaId(99));
        for (final device in run.devices) {
          fromStates.apply(device.document.state);
        }

        expect(fromDeltas.state, fromStates.state);
      });
    });
  });
}
