import 'dart:math';

import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/hlc.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/hlc_timestamp.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/lww_register.dart';
import 'package:p2p_crdt_sync/src/data/crdt/ormap.dart';
import 'package:p2p_crdt_sync/src/data/crdt/orset.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:p2p_crdt_sync/src/data/document/document_state.dart';
import 'package:p2p_crdt_sync/src/data/document/field.dart';
import 'package:p2p_crdt_sync/src/data/document/field_type_conflict_exception.dart';
import 'package:test/test.dart';

import '../../helpers/generators.dart';
import '../../helpers/seeds.dart';

/// A replica that changes a document with three fields, `tags`, `title` and
/// `items`, by calling the operations of the fields directly.
final class StateReplica {
  final ReplicaId id;
  int time = 1000;
  late final Hlc clock = Hlc(id, wallClock: () => time);
  DocumentState state = DocumentState.empty;

  StateReplica(this.id);

  DocumentState? operate(Random random) {
    final element = testElements[random.nextInt(testElements.length)];
    final dot = Dot(id, (state.context.versionVector[id] ?? 0) + 1);
    switch (random.nextInt(6)) {
      case 0:
        final delta = _tags.addDelta(element, dot);
        return _change('tags', ORSetField(delta.orSet), delta.context);
      case 1:
        final delta = _tags.removeDelta(element, dot);
        if (delta == null) return null;
        return _change('tags', ORSetField(delta.orSet), delta.context);
      case 2:
        final delta = _title.writeDelta(element, dot, clock.now());
        final field = LwwRegisterField(delta.lwwRegister);
        return _change('title', field, delta.context);
      case 3:
        final delta = _title.clearDelta(dot);
        if (delta == null) return null;
        final field = LwwRegisterField(delta.lwwRegister);
        return _change('title', field, delta.context);
      case 4:
        final fields = {'name': element};
        final delta = _items.putDelta(element, fields, dot, clock.now());
        return _change('items', ORMapField(delta.orMap), delta.context);
      default:
        final delta = _items.removeDelta(element, dot);
        if (delta == null) return null;
        return _change('items', ORMapField(delta.orMap), delta.context);
    }
  }

  void apply(DocumentState delta) {
    final timestamp = delta.latestTimestamp;
    if (timestamp != null) clock.receive(timestamp);
    state = state.merge(delta);
  }

  ORSet get _tags {
    final field = state.fields['tags'];
    return field is ORSetField ? field.orSet : const ORSet();
  }

  LwwRegister get _title {
    final field = state.fields['title'];
    return field is LwwRegisterField ? field.lwwRegister : const LwwRegister();
  }

  ORMap get _items {
    final field = state.fields['items'];
    return field is ORMapField ? field.orMap : const ORMap();
  }

  DocumentState _change(String name, Field field, DotContext context) {
    final delta = DocumentState({name: field}, context);
    state = state.merge(delta);
    return delta;
  }
}

final class RandomRun {
  final replicas = [for (final id in testReplicas) StateReplica(id)];
  final deltas = <DocumentState>[];

  RandomRun(Random random, {int steps = 40}) {
    for (var step = 0; step < steps; step++) {
      final replica = replicas[random.nextInt(replicas.length)];
      replica.time += random.nextInt(21) - 5;
      switch (random.nextInt(4)) {
        case 0 || 1:
          final delta = replica.operate(random);
          if (delta != null) deltas.add(delta);
        case 2:
          if (deltas.isNotEmpty) {
            replica.apply(deltas[random.nextInt(deltas.length)]);
          }
        default:
          replica.apply(replicas[random.nextInt(replicas.length)].state);
      }
      for (final replica in replicas) {
        for (final entry in replica.state.fields.entries) {
          expect(entry.value.isEmpty, isFalse, reason: 'empty ${entry.key}');
        }
      }
    }
  }
}

void main() {
  final a = ReplicaId(1);
  final b = ReplicaId(2);
  final milk = StringValue('milk');

  DocumentState tagsWith(Dot dot) {
    final delta = const ORSet().addDelta(milk, dot);
    return DocumentState({'tags': ORSetField(delta.orSet)}, delta.context);
  }

  group('DocumentState', () {
    test('is empty when created', () {
      expect(DocumentState.empty.fields, isEmpty);
      expect(DocumentState.empty.context, const DotContext());
      expect(DocumentState.empty.latestTimestamp, isNull);
    });

    test('merges fields of different types side by side', () {
      final title = const LwwRegister().writeDelta(
        milk,
        Dot(a, 2),
        HlcTimestamp(1000, 0, a),
      );

      final state = tagsWith(Dot(a, 1)).merge(
        DocumentState({
          'title': LwwRegisterField(title.lwwRegister),
        }, title.context),
      );

      expect(state.fields.keys, {'tags', 'title'});
      expect(state.context, DotContext.of([Dot(a, 1), Dot(a, 2)]));
    });

    test('removes the writes of a field missing on the other side', () {
      final other = DocumentState({}, DotContext.of([Dot(a, 1), Dot(b, 1)]));

      expect(tagsWith(Dot(a, 1)).merge(other).fields, isEmpty);
      expect(other.merge(tagsWith(Dot(a, 1))).fields, isEmpty);
    });

    test('keeps a field missing on a side that has not seen its writes', () {
      final other = DocumentState({}, DotContext.of([Dot(b, 1)]));

      expect(tagsWith(Dot(a, 1)).merge(other).fields.keys, {'tags'});
    });

    test('leaves out empty fields', () {
      final state = DocumentState({
        'tags': const ORSetField(ORSet()),
      }, DotContext.of([Dot(a, 1)]));

      expect(state.fields, isEmpty);
      expect(state, DocumentState({}, DotContext.of([Dot(a, 1)])));
    });

    test('rejects a field that has another type on the other side', () {
      final items = const ORMap().putDelta(
        milk,
        {'name': milk},
        Dot(b, 1),
        HlcTimestamp(1000, 0, b),
      );
      final other = DocumentState({
        'tags': ORMapField(items.orMap),
      }, items.context);

      expect(
        () => tagsWith(Dot(a, 1)).merge(other),
        throwsA(
          isA<FieldTypeConflictException>().having(
            (error) => error.field,
            'field',
            'tags',
          ),
        ),
      );
    });

    test('gives the latest timestamp among all fields', () {
      final title = const LwwRegister().writeDelta(
        milk,
        Dot(a, 1),
        HlcTimestamp(1000, 0, a),
      );
      final items = const ORMap().putDelta(
        milk,
        {'name': milk},
        Dot(b, 1),
        HlcTimestamp(2000, 0, b),
      );

      final state = DocumentState({
        'title': LwwRegisterField(title.lwwRegister),
        'items': ORMapField(items.orMap),
      }, title.context.union(items.context));

      expect(state.latestTimestamp, HlcTimestamp(2000, 0, b));
    });
  });

  group('DocumentState properties', () {
    test('replicas converge whatever the order of deltas', () {
      forAllSeeds((random) {
        final run = RandomRun(random);

        for (final replica in run.replicas) {
          final delivery = [
            ...run.deltas,
            ...run.deltas.where((_) => random.nextBool()),
          ]..shuffle(random);
          delivery.forEach(replica.apply);
        }

        final first = run.replicas.first.state;
        for (final replica in run.replicas) {
          expect(replica.state, first);
        }
      });
    });

    test('applying all deltas equals merging all full states', () {
      forAllSeeds((random) {
        final run = RandomRun(random);

        final fromDeltas = run.deltas.fold(DocumentState.empty, _merge);
        final fromStates = run.replicas
            .map((replica) => replica.state)
            .fold(DocumentState.empty, _merge);

        expect(fromDeltas, fromStates);
      });
    });

    group('merge of states and deltas', () {
      List<DocumentState> pick(Random random, int count) {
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

          expect(x.merge(y), y.merge(x));
        });
      });

      test('is associative', () {
        forAllSeeds((random) {
          final [x, y, z] = pick(random, 3);

          expect(x.merge(y).merge(z), x.merge(y.merge(z)));
        });
      });

      test('is idempotent', () {
        forAllSeeds((random) {
          final [x, y] = pick(random, 2);

          expect(x.merge(x), x);
          expect(x.merge(y).merge(y), x.merge(y));
        });
      });
    });
  });
}

DocumentState _merge(DocumentState x, DocumentState y) => x.merge(y);
