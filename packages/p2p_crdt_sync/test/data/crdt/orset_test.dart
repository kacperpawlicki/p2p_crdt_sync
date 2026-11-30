import 'dart:math';

import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/orset.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:test/test.dart';

import '../../helpers/generators.dart';
import '../../helpers/orset_replica.dart';
import '../../helpers/seeds.dart';

/// Random operations on three replicas, recorded with the expected result.
final class RandomRun {
  final replicas = [for (final id in testReplicas) ORSetReplica(id)];
  final deltas = <ORSetDelta>[];
  final eventDots = <Dot>{};
  final _addedDots = <Value, Set<Dot>>{};
  final _observedDots = <Dot>{};

  RandomRun(Random random, {int steps = 30}) {
    for (var step = 0; step < steps; step++) {
      final replica = replicas[random.nextInt(replicas.length)];
      final element = testElements[random.nextInt(testElements.length)];
      final observed = replica.orSet.dotsOf(element).toSet();
      final dot = replica.nextDot();

      switch (random.nextInt(4)) {
        case 0:
          deltas.add(replica.add(element));
          _addedDots.putIfAbsent(element, () => {}).add(dot);
          _record(dot, observed);
        case 1:
          final delta = replica.remove(element);
          if (delta != null) {
            deltas.add(delta);
            _record(dot, observed);
          }
        case 2:
          if (deltas.isNotEmpty) {
            replica.apply(deltas[random.nextInt(deltas.length)]);
          }
        default:
          replica.merge(replicas[random.nextInt(replicas.length)]);
      }
      replicas.forEach(expectDotsInContext);
    }
  }

  /// The additions of [element] that no later operation has seen.
  Set<Dot> survivingDots(Value element) =>
      (_addedDots[element] ?? {}).difference(_observedDots);

  void _record(Dot dot, Set<Dot> observed) {
    eventDots.add(dot);
    _observedDots.addAll(observed);
  }
}

void expectDotsInContext(ORSetReplica replica) {
  for (final element in replica.orSet.elements) {
    for (final dot in replica.orSet.dotsOf(element)) {
      expect(replica.context.contains(dot), isTrue, reason: '$dot $element');
    }
  }
}

ORSetDelta mergeStates(ORSetDelta x, ORSetDelta y) => (
  orSet: x.orSet.merge(x.context, y.orSet, y.context),
  context: x.context.union(y.context),
);

void main() {
  final milk = StringValue('milk');
  final bread = StringValue('bread');

  group('ORSet', () {
    test('is empty when created', () {
      const orSet = ORSet();

      expect(orSet.elements, isEmpty);
      expect(orSet.contains(milk), isFalse);
      expect(orSet.dotsOf(milk), isEmpty);
    });

    test('holds an added element until it is removed', () {
      final replica = ORSetReplica(ReplicaId(1))..add(milk);
      expect(replica.orSet.elements, {milk});

      replica.remove(milk);
      expect(replica.orSet.elements, isEmpty);
    });

    test('gives no delta for removing an absent element', () {
      final replica = ORSetReplica(ReplicaId(1))..add(milk);

      expect(replica.orSet.removeDelta(bread, replica.nextDot()), isNull);
    });

    test('records the removal itself in the delta context', () {
      final id = ReplicaId(1);
      final replica = ORSetReplica(id)..add(milk);

      final delta = replica.remove(milk)!;

      expect(delta.orSet.elements, isEmpty);
      expect(delta.context, DotContext.of([Dot(id, 1), Dot(id, 2)]));
    });

    test('replaces the dots of an element added again', () {
      final id = ReplicaId(1);
      final replica = ORSetReplica(id)
        ..add(milk)
        ..add(milk);

      expect(replica.orSet.dotsOf(milk), {Dot(id, 2)});
      expect(replica.context, DotContext.of([Dot(id, 1), Dot(id, 2)]));
    });

    test('lets a concurrent addition win over a removal', () {
      final a = ORSetReplica(ReplicaId(1))..add(milk);
      final b = ORSetReplica(ReplicaId(2))..merge(a);

      a.remove(milk);
      b.add(milk);
      final stateOfA = a.state;
      a.merge(b);
      b.apply(stateOfA);

      expect(a.orSet.dotsOf(milk), {Dot(ReplicaId(2), 1)});
      expect(b.state, a.state);
    });

    test('removes an element everywhere once the removal arrives', () {
      final a = ORSetReplica(ReplicaId(1))..add(milk);
      final b = ORSetReplica(ReplicaId(2))..merge(a);

      b.apply(a.remove(milk)!);

      expect(b.orSet.elements, isEmpty);
      expect(b.state, a.state);
    });

    test('keeps the addition a removal has not seen', () {
      final a = ORSetReplica(ReplicaId(1))..add(milk);
      final b = ORSetReplica(ReplicaId(2))..add(milk);
      final c = ORSetReplica(ReplicaId(3))..merge(a);

      c.remove(milk);
      for (final replica in [a, b, c]) {
        replica
          ..merge(a)
          ..merge(b)
          ..merge(c);
      }

      for (final replica in [a, b, c]) {
        expect(replica.orSet.dotsOf(milk), {Dot(ReplicaId(2), 1)});
      }
    });

    test('treats an element missing next to a seen dot as removed', () {
      final dot = Dot(ReplicaId(1), 1);
      final other = Dot(ReplicaId(2), 1);
      final orSet = const ORSet().addDelta(milk, dot).orSet;
      final context = DotContext.of([dot]);

      final seen = orSet.merge(
        context,
        const ORSet(),
        DotContext.of([dot, other]),
      );
      final unseen = orSet.merge(
        context,
        const ORSet(),
        DotContext.of([other]),
      );

      expect(seen.elements, isEmpty);
      expect(unseen.elements, {milk});
    });

    test('keeps an int and an equal double apart', () {
      final replica = ORSetReplica(ReplicaId(1))
        ..add(const IntValue(1))
        ..add(DoubleValue(1.0));

      replica.remove(const IntValue(1));

      expect(replica.orSet.elements, {DoubleValue(1.0)});
    });
  });

  group('ORSet properties', () {
    test('replicas converge on the add-wins specification', () {
      forAllSeeds((random) {
        final run = RandomRun(random);

        for (final replica in run.replicas) {
          final delivery = [
            ...run.deltas,
            ...run.deltas.where((_) => random.nextBool()),
          ]..shuffle(random);
          delivery.forEach(replica.apply);
        }

        final first = run.replicas.first;
        for (final replica in run.replicas) {
          expect(replica.state, first.state);
        }
        for (final element in testElements) {
          final expected = run.survivingDots(element);
          expect(first.orSet.dotsOf(element), expected, reason: '$element');
        }
        expect(first.context, DotContext.of(run.eventDots));
      });
    });

    test('applying all deltas equals merging all full states', () {
      forAllSeeds((random) {
        final run = RandomRun(random);

        final fromDeltas = ORSetReplica(ReplicaId(98));
        run.deltas.forEach(fromDeltas.apply);
        final fromStates = ORSetReplica(ReplicaId(99));
        run.replicas.forEach(fromStates.merge);

        expect(fromDeltas.state, fromStates.state);
      });
    });

    group('merge of states and deltas', () {
      List<ORSetDelta> pick(Random random, int count) {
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
