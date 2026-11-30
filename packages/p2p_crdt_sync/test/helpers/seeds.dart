import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

/// A failure reports the seed it happened with, and setting the `SEED`
/// environment variable runs only that seed.
void forAllSeeds(void Function(Random random) body, {int count = 500}) {
  final single = Platform.environment['SEED'];
  final seeds = <int>[];
  if (single != null) {
    seeds.add(int.parse(single));
  } else {
    for (var seed = 1; seed <= count; seed++) {
      seeds.add(seed);
    }
  }

  for (final seed in seeds) {
    try {
      body(Random(seed));
    } catch (error, stackTrace) {
      Error.throwWithStackTrace(TestFailure('seed $seed: $error'), stackTrace);
    }
  }
}
