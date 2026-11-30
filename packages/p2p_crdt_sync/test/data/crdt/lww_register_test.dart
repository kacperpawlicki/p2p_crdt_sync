import 'dart:math';

import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/hlc_timestamp.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/lww_register.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:test/test.dart';

import '../../helpers/generators.dart';
import '../../helpers/lww_register_replica.dart';
import '../../helpers/seeds.dart';

/// Random operations on three replicas, recorded with the expected result.
final class RandomRun {
  final replicas = [
    for (final id in testReplicas) LwwRegisterReplica(id, time: 1000),
  ];
  final deltas = <LwwRegisterDelta>[];
  final eventDots = <Dot>{};
  final _writes = <Dot, LwwWrite>{};
  final _observedDots = <Dot>{};

  RandomRun(Random random, {bool clears = true, int steps = 30}) {
    for (var step = 0; step < steps; step++) {
      final replica = replicas[random.nextInt(replicas.length)];
      replica.time = _nextTime(random, replica.time);
      final observed = replica.lwwRegister.dots.toSet();
      final dot = replica.nextDot();

      switch (random.nextInt(clears ? 5 : 4)) {
        case 0 || 1:
          final delta = replica.write(
            testElements[random.nextInt(testElements.length)],
          );
          deltas.add(delta);
          _writes[dot] = (
            timestamp: delta.lwwRegister.timestamp!,
            value: delta.lwwRegister.value!,
          );
          _record(dot, observed);
        case 2:
          if (deltas.isNotEmpty) {
            replica.apply(deltas[random.nextInt(deltas.length)]);
          }
        case 3:
          replica.merge(replicas[random.nextInt(replicas.length)]);
        default:
          final delta = replica.clear();
          if (delta != null) {
            deltas.add(delta);
            _record(dot, observed);
          }
      }
      replicas.forEach(expectDotsInContext);
    }
  }

  /// The writes that no later write or clear has seen.
  Map<Dot, LwwWrite> get survivingWrites {
    final surviving = <Dot, LwwWrite>{};
    for (final entry in _writes.entries) {
      final dot = entry.key;
      if (!_observedDots.contains(dot)) surviving[dot] = entry.value;
    }
    return surviving;
  }

  LwwWrite? get latestWrite => latestOf(_writes.values);

  void _record(Dot dot, Set<Dot> observed) {
    eventDots.add(dot);
    _observedDots.addAll(observed);
  }

  static int _nextTime(Random random, int time) => switch (random.nextInt(10)) {
    0 => time + 1000,
    1 => max(0, time - 500),
    _ => max(0, time + random.nextInt(21) - 5),
  };
}

LwwWrite? latestOf(Iterable<LwwWrite> writes) {
  LwwWrite? latest;
  for (final write in writes) {
    if (latest == null || write.timestamp.compareTo(latest.timestamp) > 0) {
      latest = write;
    }
  }
  return latest;
}

void expectDotsInContext(LwwRegisterReplica replica) {
  for (final dot in replica.lwwRegister.dots) {
    expect(replica.context.contains(dot), isTrue, reason: '$dot');
  }
}

LwwRegisterDelta mergeStates(LwwRegisterDelta x, LwwRegisterDelta y) => (
  lwwRegister: x.lwwRegister.merge(x.context, y.lwwRegister, y.context),
  context: x.context.union(y.context),
);

void main() {
  final milk = StringValue('milk');
  final bread = StringValue('bread');
  final tea = StringValue('tea');

  group('LwwRegister', () {
    test('holds no value when created', () {
      const lwwRegister = LwwRegister();

      expect(lwwRegister.value, isNull);
      expect(lwwRegister.timestamp, isNull);
      expect(lwwRegister.dots, isEmpty);
    });

    test('takes the value and timestamp of a write', () {
      final replica = LwwRegisterReplica(ReplicaId(1), time: 1000);

      replica.write(milk);

      expect(replica.lwwRegister.value, milk);
      expect(
        replica.lwwRegister.timestamp,
        HlcTimestamp(1000, 0, ReplicaId(1)),
      );
    });

    test('replaces the previous write', () {
      final id = ReplicaId(1);
      final replica = LwwRegisterReplica(id)
        ..write(milk)
        ..write(bread);

      expect(replica.lwwRegister.value, bread);
      expect(replica.lwwRegister.dots, {Dot(id, 2)});
    });

    test('keeps concurrent writes until a write sees them', () {
      final a = LwwRegisterReplica(ReplicaId(1), time: 1000)..write(milk);
      final b = LwwRegisterReplica(ReplicaId(2), time: 2000)..write(bread);

      final stateOfA = a.state;
      a.merge(b);
      b.apply(stateOfA);

      expect(a.lwwRegister.value, bread);
      expect(a.lwwRegister.dots, hasLength(2));
      expect(b.state, a.state);

      a.write(tea);
      expect(a.lwwRegister.value, tea);
      expect(a.lwwRegister.dots, {Dot(ReplicaId(1), 2)});
    });

    test('breaks a tie of time and counter by replica', () {
      final a = LwwRegisterReplica(ReplicaId(1), time: 1000)..write(milk);
      final b = LwwRegisterReplica(ReplicaId(2), time: 1000)..write(bread);

      final stateOfA = a.state;
      a.merge(b);
      b.apply(stateOfA);

      expect(a.lwwRegister.value, bread);
      expect(b.lwwRegister.value, bread);
    });

    test('lets a write made after seeing another win despite a slow clock', () {
      final a = LwwRegisterReplica(ReplicaId(1), time: 5000)..write(milk);
      final b = LwwRegisterReplica(ReplicaId(2), time: 1000)..merge(a);

      b.write(bread);
      a.merge(b);

      expect(b.lwwRegister.value, bread);
      expect(a.lwwRegister.value, bread);
    });

    test('tells an explicit null apart from no value', () {
      final replica = LwwRegisterReplica(ReplicaId(1))
        ..write(const NullValue());
      expect(replica.lwwRegister.value, const NullValue());

      replica.clear();
      expect(replica.lwwRegister.value, isNull);
    });

    test('lets a concurrent write win over a clear', () {
      final a = LwwRegisterReplica(ReplicaId(1), time: 5000)..write(milk);
      final b = LwwRegisterReplica(ReplicaId(2), time: 1000)..merge(a);

      a.clear();
      b.write(bread);
      final stateOfA = a.state;
      a.merge(b);
      b.apply(stateOfA);

      expect(a.lwwRegister.value, bread);
      expect(b.state, a.state);
    });

    test('gives no delta for clearing an empty register', () {
      final replica = LwwRegisterReplica(ReplicaId(1));

      expect(replica.lwwRegister.clearDelta(replica.nextDot()), isNull);
    });

    test('drops a write missing next to its seen dot', () {
      final dot = Dot(ReplicaId(1), 1);
      final other = Dot(ReplicaId(2), 1);
      final lwwRegister = const LwwRegister()
          .writeDelta(milk, dot, HlcTimestamp(1000, 0, ReplicaId(1)))
          .lwwRegister;
      final context = DotContext.of([dot]);

      final seen = lwwRegister.merge(
        context,
        const LwwRegister(),
        DotContext.of([dot, other]),
      );
      final unseen = lwwRegister.merge(
        context,
        const LwwRegister(),
        DotContext.of([other]),
      );

      expect(seen.value, isNull);
      expect(unseen.value, milk);
    });

    test('rejects a timestamp from another replica than the dot', () {
      expect(
        () => const LwwRegister().writeDelta(
          milk,
          Dot(ReplicaId(1), 1),
          HlcTimestamp(1000, 0, ReplicaId(2)),
        ),
        throwsArgumentError,
      );
    });
  });

  group('LwwRegister properties', () {
    void deliverAll(RandomRun run, Random random) {
      for (final replica in run.replicas) {
        final delivery = [
          ...run.deltas,
          ...run.deltas.where((_) => random.nextBool()),
        ]..shuffle(random);
        delivery.forEach(replica.apply);
      }
    }

    test('replicas converge on the surviving writes', () {
      forAllSeeds((random) {
        final run = RandomRun(random);

        deliverAll(run, random);

        final first = run.replicas.first;
        for (final replica in run.replicas) {
          expect(replica.state, first.state);
        }
        final surviving = run.survivingWrites;
        expect(first.lwwRegister.dots, surviving.keys.toSet());
        expect(first.lwwRegister.value, latestOf(surviving.values)?.value);
        expect(first.context, DotContext.of(run.eventDots));
      });
    });

    test('the latest write wins when nothing is cleared', () {
      forAllSeeds((random) {
        final run = RandomRun(random, clears: false);

        deliverAll(run, random);

        for (final replica in run.replicas) {
          expect(replica.lwwRegister.value, run.latestWrite?.value);
          expect(replica.lwwRegister.timestamp, run.latestWrite?.timestamp);
        }
      });
    });

    test('applying all deltas equals merging all full states', () {
      forAllSeeds((random) {
        final run = RandomRun(random);

        final fromDeltas = LwwRegisterReplica(ReplicaId(98));
        run.deltas.forEach(fromDeltas.apply);
        final fromStates = LwwRegisterReplica(ReplicaId(99));
        run.replicas.forEach(fromStates.merge);

        expect(fromDeltas.state, fromStates.state);
      });
    });

    group('merge of states and deltas', () {
      List<LwwRegisterDelta> pick(Random random, int count) {
        final run = RandomRun(random);
        final states = [
          for (final replica in run.replicas) replica.state,
          ...run.deltas,
        ];
        return [
          for (var i = 0; i < count; i++) states[random.nextInt(states.length)],
        ];
      }

      test('is commutative', () {
        forAllSeeds((random) {
          final [x, y] = pick(random, 2);

          expect(mergeStates(x, y), mergeStates(y, x));
        });
      });

      test('is associative', () {
        forAllSeeds((random) {
          final [x, y, z] = pick(random, 3);

          expect(
            mergeStates(mergeStates(x, y), z),
            mergeStates(x, mergeStates(y, z)),
          );
        });
      });

      test('is idempotent', () {
        forAllSeeds((random) {
          final [x, y] = pick(random, 2);

          expect(mergeStates(x, x), x);
          expect(mergeStates(mergeStates(x, y), y), mergeStates(x, y));
        });
      });
    });
  });
}
