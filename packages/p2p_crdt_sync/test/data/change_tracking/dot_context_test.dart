import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:test/test.dart';

import '../../helpers/generators.dart';
import '../../helpers/seeds.dart';

void expectCanonical(DotContext context) {
  expect(context.versionVector.values, everyElement(greaterThan(0)));
  for (final dot in context.cloud) {
    final prefix = context.versionVector[dot.replica] ?? 0;
    expect(dot.counter, greaterThan(prefix + 1), reason: 'cloud dot $dot');
  }
}

void main() {
  final a = ReplicaId(1);
  final b = ReplicaId(2);

  group('DotContext', () {
    test('is empty when created', () {
      const context = DotContext();

      expect(context.versionVector, isEmpty);
      expect(context.cloud, isEmpty);
      expect(context.contains(Dot(a, 1)), isFalse);
    });

    test('extends the version vector with consecutive dots', () {
      final context = DotContext.of([Dot(a, 1), Dot(a, 2), Dot(a, 3)]);

      expect(context.versionVector, {a: 3});
      expect(context.cloud, isEmpty);
      expect(context.contains(Dot(a, 3)), isTrue);
      expect(context.contains(Dot(a, 4)), isFalse);
    });

    test('keeps a dot after a gap in the cloud', () {
      final context = DotContext.of([Dot(a, 1), Dot(a, 3)]);

      expect(context.versionVector, {a: 1});
      expect(context.cloud, {Dot(a, 3)});
      expect(context.contains(Dot(a, 2)), isFalse);
      expect(context.contains(Dot(a, 3)), isTrue);
    });

    test('moves following dots into the vector when a gap is filled', () {
      final withGap = DotContext.of([
        Dot(a, 1),
        Dot(a, 3),
        Dot(a, 4),
        Dot(a, 6),
      ]);

      final context = withGap.union(DotContext.of([Dot(a, 2)]));

      expect(context.versionVector, {a: 4});
      expect(context.cloud, {Dot(a, 6)});
    });

    test('tracks replicas independently', () {
      final context = DotContext.of([Dot(a, 1), Dot(b, 2)]);

      expect(context.versionVector, {a: 1});
      expect(context.cloud, {Dot(b, 2)});
    });

    test('union takes the longer prefix and combines the clouds', () {
      final left = DotContext.of([Dot(a, 1), Dot(a, 2), Dot(a, 5), Dot(b, 3)]);
      final right = DotContext.of([Dot(a, 1), Dot(a, 2), Dot(a, 3), Dot(b, 5)]);

      final union = left.union(right);

      expect(union.versionVector, {a: 3});
      expect(union.cloud, {Dot(a, 5), Dot(b, 3), Dot(b, 5)});
    });

    test('union drops covered cloud dots and extends the prefix', () {
      final left = DotContext.of([Dot(a, 1), Dot(a, 3), Dot(a, 5)]);
      final right = DotContext.of([Dot(a, 1), Dot(a, 2), Dot(a, 3), Dot(a, 4)]);

      final union = left.union(right);

      expect(union.versionVector, {a: 5});
      expect(union.cloud, isEmpty);
    });

    test('leaves the original contexts unchanged', () {
      final left = DotContext.of([Dot(a, 1)]);
      final right = DotContext.of([Dot(a, 3)]);

      left.union(right);

      expect(left.versionVector, {a: 1});
      expect(left.cloud, isEmpty);
      expect(right.versionVector, isEmpty);
      expect(right.cloud, {Dot(a, 3)});
    });

    test('leaves the parts it is built from unchanged', () {
      final vector = {a: 1};
      final cloud = {Dot(a, 2), Dot(a, 4)};

      final context = DotContext.fromParts(vector, cloud);
      vector[b] = 1;

      expect(context.versionVector, {a: 2});
      expect(context.cloud, {Dot(a, 4)});
      expect(vector, {a: 1, b: 1});
      expect(cloud, {Dot(a, 2), Dot(a, 4)});
    });

    test('exposes its dots as read-only views', () {
      final context = DotContext.of([Dot(a, 1), Dot(a, 3)]);

      expect(() => context.versionVector[b] = 1, throwsUnsupportedError);
      expect(() => context.cloud.add(Dot(b, 1)), throwsUnsupportedError);
    });

    test('lists the dots another context lacks', () {
      final ahead = DotContext.of([Dot(a, 1), Dot(a, 2), Dot(a, 3), Dot(b, 2)]);
      final behind = DotContext.of([Dot(a, 1), Dot(b, 2)]);

      expect(ahead.dotsNotIn(behind), [Dot(a, 2), Dot(a, 3)]);
      expect(behind.dotsNotIn(ahead), isEmpty);
    });

    test('is equal to a context with the same dots', () {
      expect(
        DotContext.of([Dot(a, 2), Dot(a, 1)]),
        DotContext.of([Dot(a, 1), Dot(a, 2)]),
      );
      expect(
        DotContext.of([Dot(a, 1)]).hashCode,
        DotContext.of([Dot(a, 1)]).hashCode,
      );
      expect(DotContext.of([Dot(a, 1)]), isNot(DotContext.of([Dot(a, 2)])));
      expect(DotContext.of([Dot(a, 1)]), isNot(DotContext.of([Dot(b, 1)])));
    });
  });

  group('DotContext properties', () {
    test('contains exactly the dots it was built from', () {
      forAllSeeds((random) {
        final dots = randomDots(random);

        final context = DotContext.of(dots);

        expectCanonical(context);
        for (final dot in allTestDots) {
          expect(context.contains(dot), dots.contains(dot), reason: '$dot');
        }
      });
    });

    test('dotsNotIn yields exactly the dots missing from the other', () {
      forAllSeeds((random) {
        final mine = randomDots(random);
        final theirs = randomDots(random);

        final missing = DotContext.of(
          mine,
        ).dotsNotIn(DotContext.of(theirs)).toList();

        expect(missing.toSet(), mine.toSet().difference(theirs.toSet()));
        expect(missing, hasLength(missing.toSet().length));
      });
    });

    test('does not depend on the order of the dots', () {
      forAllSeeds((random) {
        final dots = randomDots(random);

        expect(
          DotContext.of(dots),
          DotContext.of(dots.toList()..shuffle(random)),
        );
      });
    });

    test('union contains exactly the dots of both sides', () {
      forAllSeeds((random) {
        final left = randomDots(random);
        final right = randomDots(random);

        final union = DotContext.of(left).union(DotContext.of(right));

        expectCanonical(union);
        for (final dot in allTestDots) {
          final expected = left.contains(dot) || right.contains(dot);
          expect(union.contains(dot), expected, reason: '$dot');
        }
        expect(union, DotContext.of([...left, ...right]));
      });
    });

    test('union is commutative', () {
      forAllSeeds((random) {
        final x = DotContext.of(randomDots(random));
        final y = DotContext.of(randomDots(random));

        expect(x.union(y), y.union(x));
      });
    });

    test('union is associative', () {
      forAllSeeds((random) {
        final x = DotContext.of(randomDots(random));
        final y = DotContext.of(randomDots(random));
        final z = DotContext.of(randomDots(random));

        expect(x.union(y).union(z), x.union(y.union(z)));
      });
    });

    test('union is idempotent', () {
      forAllSeeds((random) {
        final x = DotContext.of(randomDots(random));
        final y = DotContext.of(randomDots(random));

        expect(x.union(x), x);
        expect(x.union(y).union(y), x.union(y));
      });
    });

    test('the empty context is neutral for union', () {
      forAllSeeds((random) {
        final x = DotContext.of(randomDots(random));

        expect(x.union(const DotContext()), x);
        expect(const DotContext().union(x), x);
      });
    });
  });
}
