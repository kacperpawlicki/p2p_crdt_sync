import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';

/// Few, so that generated sets of dots overlap.
final testReplicas = [ReplicaId(1), ReplicaId(2), ReplicaId(3)];

const maxTestCounter = 12;

final allTestDots = [
  for (final replica in testReplicas)
    for (var counter = 1; counter <= maxTestCounter; counter++)
      Dot(replica, counter),
];

/// Few, so that operations often touch the same element, and including an
/// int and a double that Dart considers equal but the library does not.
final testElements = <Value>[
  const IntValue(1),
  DoubleValue(1.0),
  StringValue('a'),
  StringValue('b'),
  const NullValue(),
];

/// From sparse sets full of gaps to nearly complete prefixes.
List<Dot> randomDots(Random random) {
  final density = random.nextDouble();
  return [
    for (final dot in allTestDots)
      if (random.nextDouble() < density) dot,
  ]..shuffle(random);
}

/// Often returns an integer next to a varint length boundary.
int randomInt(Random random) {
  switch (random.nextInt(3)) {
    case 0:
      return random.nextInt(256) - 128;
    case 1:
      final boundary = 1 << (7 * (1 + random.nextInt(9)));
      final value = boundary + random.nextInt(3) - 1;
      return random.nextBool() ? value : -value;
    default:
      return (random.nextInt(1 << 32) << 32) | random.nextInt(1 << 32);
  }
}

/// Doubles made of random bits include NaNs of various bit patterns.
double randomDouble(Random random) {
  if (random.nextBool()) {
    return const [
      0.0,
      -0.0,
      1.0,
      -1.5,
      double.nan,
      double.infinity,
      double.negativeInfinity,
      double.maxFinite,
      double.minPositive,
    ][random.nextInt(9)];
  }
  return (ByteData(8)..setInt64(0, randomInt(random))).getFloat64(0);
}

String randomString(Random random) {
  const fragments = [
    'a',
    'mleko',
    'zażółć',
    '\u{1F600}',
    '\uD800',
    '\uDC00',
    '\u0000',
    ' ',
  ];
  return [
    for (var i = random.nextInt(5); i > 0; i--)
      fragments[random.nextInt(fragments.length)],
  ].join();
}

/// Often draws from small pools, so that values are often equal.
Value randomValue(Random random) {
  final small = random.nextBool();
  return switch (random.nextInt(5)) {
    0 => const NullValue(),
    1 => BoolValue(random.nextBool()),
    2 => IntValue(small ? random.nextInt(3) - 1 : randomInt(random)),
    3 => DoubleValue(
      small
          ? [0.0, -0.0, 1.0, double.nan][random.nextInt(4)]
          : randomDouble(random),
    ),
    _ => StringValue(
      small
          ? ['', '1', '\uD800', '\u{FFFD}'][random.nextInt(4)]
          : randomString(random),
    ),
  };
}
