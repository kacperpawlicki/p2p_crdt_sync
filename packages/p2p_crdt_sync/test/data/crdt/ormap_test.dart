import 'dart:math';

import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/lww_register.dart';
import 'package:p2p_crdt_sync/src/data/crdt/ormap.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:test/test.dart';

import '../../helpers/generators.dart';
import '../../helpers/ormap_replica.dart';
import '../../helpers/seeds.dart';

const testFields = ['name', 'bought', 'note'];

/// Random operations on three replicas, recorded with the expected result.
final class RandomRun {
  final replicas = [
    for (final id in testReplicas) ORMapReplica(id, time: 1000),
  ];
  final deltas = <ORMapDelta>[];
  final eventDots = <Dot>{};
  final _writes = <Value, Map<String, Map<Dot, LwwWrite>>>{};
  final _observedDots = <Dot>{};

  RandomRun(Random random, {int steps = 30}) {
    final keys = testElements.take(3).toList();
    for (var step = 0; step < steps; step++) {
      final replica = replicas[random.nextInt(replicas.length)];
      replica.time = max(0, replica.time + random.nextInt(41) - 10);
      final key = keys[random.nextInt(keys.length)];

      switch (random.nextInt(5)) {
        case 0 || 1:
          final fields = <String, Value>{};
          for (final field in testFields) {
            if (random.nextBool()) {
              fields[field] = testElements[random.nextInt(testElements.length)];
            }
          }
          if (fields.isEmpty) continue;
          _recordPut(replica, key, fields);
        case 2:
          final observed = replica.orMap.dotsOf(key);
          final dot = replica.nextDot();
          final delta = replica.remove(key);
          if (delta != null) {
            deltas.add(delta);
            eventDots.add(dot);
            _observedDots.addAll(observed);
          }
        case 3:
          if (deltas.isNotEmpty) {
            replica.apply(deltas[random.nextInt(deltas.length)]);
          }
        default:
          replica.merge(replicas[random.nextInt(replicas.length)]);
      }
      replicas.forEach(expectDotsInContext);
    }
  }

  /// The writes of [field] that no later write or removal has seen.
  Map<Dot, LwwWrite> survivingWrites(Value key, String field) {
    final writes = _writes[key]?[field] ?? const <Dot, LwwWrite>{};
    final surviving = <Dot, LwwWrite>{};
    for (final entry in writes.entries) {
      final dot = entry.key;
      if (!_observedDots.contains(dot)) surviving[dot] = entry.value;
    }
    return surviving;
  }

  void _recordPut(ORMapReplica replica, Value key, Map<String, Value> fields) {
    final observed = <Dot>{};
    for (final field in fields.keys) {
      observed.addAll(replica.orMap.fieldOf(key, field).dots);
    }
    var counter = replica.nextDot().counter;
    final delta = replica.put(key, fields);
    deltas.add(delta);
    _observedDots.addAll(observed);

    final timestamp = delta.orMap.latestTimestamp!;
    final recordWrites = _writes.putIfAbsent(key, () => {});
    for (final field in fields.entries) {
      final dot = Dot(replica.id, counter);
      counter++;
      eventDots.add(dot);
      final fieldWrites = recordWrites.putIfAbsent(field.key, () => {});
      fieldWrites[dot] = (timestamp: timestamp, value: field.value);
    }
  }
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

void expectDotsInContext(ORMapReplica replica) {
  for (final key in replica.orMap.keys) {
    for (final dot in replica.orMap.dotsOf(key)) {
      expect(replica.context.contains(dot), isTrue, reason: '$dot $key');
    }
  }
}

ORMapDelta mergeStates(ORMapDelta x, ORMapDelta y) => (
  orMap: x.orMap.merge(x.context, y.orMap, y.context),
  context: x.context.union(y.context),
);

void main() {
  final p1 = StringValue('p1');
  final milk = StringValue('milk');
  final bread = StringValue('bread');
  const notBought = BoolValue(false);
  const bought = BoolValue(true);

  group('ORMap', () {
    test('is empty when created', () {
      const orMap = ORMap();

      expect(orMap.keys, isEmpty);
      expect(orMap.contains(p1), isFalse);
      expect(orMap.recordOf(p1), isEmpty);
    });

    test('holds a written record', () {
      final replica = ORMapReplica(ReplicaId(1))
        ..put(p1, {'name': milk, 'bought': notBought});

      expect(replica.orMap.keys, {p1});
      expect(replica.orMap.recordOf(p1), {'name': milk, 'bought': notBought});
    });

    test('updates only the given fields', () {
      final replica = ORMapReplica(ReplicaId(1))
        ..put(p1, {'name': milk, 'bought': notBought})
        ..put(p1, {'bought': bought});

      expect(replica.orMap.recordOf(p1), {'name': milk, 'bought': bought});
    });

    test('gives each written field its own dot', () {
      final id = ReplicaId(1);
      final replica = ORMapReplica(id)
        ..put(p1, {'name': milk, 'bought': notBought});

      expect(replica.orMap.dotsOf(p1), {Dot(id, 1), Dot(id, 2)});
      expect(replica.context, DotContext.of([Dot(id, 1), Dot(id, 2)]));
    });

    test('removes a record', () {
      final replica = ORMapReplica(ReplicaId(1))
        ..put(p1, {'name': milk, 'bought': notBought})
        ..remove(p1);

      expect(replica.orMap.keys, isEmpty);
      expect(replica.orMap.recordOf(p1), isEmpty);
    });

    test('gives no delta for removing an absent key', () {
      final replica = ORMapReplica(ReplicaId(1));

      expect(replica.orMap.removeDelta(p1, replica.nextDot()), isNull);
    });

    test('rejects a write without fields', () {
      final replica = ORMapReplica(ReplicaId(1));

      expect(() => replica.put(p1, {}), throwsArgumentError);
    });

    test('keeps concurrent writes to different fields', () {
      final a = ORMapReplica(ReplicaId(1))
        ..put(p1, {'name': milk, 'bought': notBought});
      final b = ORMapReplica(ReplicaId(2))..merge(a);

      a.put(p1, {'name': bread});
      b.put(p1, {'bought': bought});
      final stateOfA = a.state;
      a.merge(b);
      b.apply(stateOfA);

      expect(a.orMap.recordOf(p1), {'name': bread, 'bought': bought});
      expect(b.state, a.state);
    });

    test('resolves concurrent writes to one field by timestamp', () {
      final a = ORMapReplica(ReplicaId(1), time: 1000)..put(p1, {'name': milk});
      final b = ORMapReplica(ReplicaId(2), time: 2000)
        ..put(p1, {'name': bread});

      final stateOfA = a.state;
      a.merge(b);
      b.apply(stateOfA);

      expect(a.orMap.recordOf(p1), {'name': bread});
      expect(b.state, a.state);
    });

    test('brings a record back with only the fields written concurrently '
        'with its removal', () {
      final a = ORMapReplica(ReplicaId(1))
        ..put(p1, {'name': milk, 'bought': notBought});
      final b = ORMapReplica(ReplicaId(2))..merge(a);

      a.remove(p1);
      b.put(p1, {'bought': bought});
      final stateOfA = a.state;
      a.merge(b);
      b.apply(stateOfA);

      expect(a.orMap.recordOf(p1), {'bought': bought});
      expect(b.state, a.state);
    });

    test('does not bring back old fields when a removed key is written', () {
      final replica = ORMapReplica(ReplicaId(1))
        ..put(p1, {'name': milk, 'bought': notBought})
        ..remove(p1)
        ..put(p1, {'bought': bought});

      expect(replica.orMap.recordOf(p1), {'bought': bought});
    });

    test('keeps an int key and an equal double key apart', () {
      final replica = ORMapReplica(ReplicaId(1))
        ..put(const IntValue(1), {'name': milk})
        ..put(DoubleValue(1.0), {'name': bread})
        ..remove(const IntValue(1));

      expect(replica.orMap.keys, {DoubleValue(1.0)});
    });
  });

  group('ORMap properties', () {
    test('replicas converge on the surviving writes of every field', () {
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
        for (final key in testElements) {
          final expected = <String, Value>{};
          final expectedDots = <Dot>{};
          for (final field in testFields) {
            final surviving = run.survivingWrites(key, field);
            if (surviving.isEmpty) continue;
            expected[field] = latestOf(surviving.values)!.value;
            expectedDots.addAll(surviving.keys);
          }
          expect(first.orMap.recordOf(key), expected, reason: '$key');
          expect(first.orMap.dotsOf(key), expectedDots, reason: '$key');
        }
        expect(first.context, DotContext.of(run.eventDots));
      });
    });

    test('applying all deltas equals merging all full states', () {
      forAllSeeds((random) {
        final run = RandomRun(random);

        final fromDeltas = ORMapReplica(ReplicaId(98));
        run.deltas.forEach(fromDeltas.apply);
        final fromStates = ORMapReplica(ReplicaId(99));
        run.replicas.forEach(fromStates.merge);

        expect(fromDeltas.state, fromStates.state);
      });
    });

    group('merge of states and deltas', () {
      List<ORMapDelta> pick(Random random, int count) {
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
