import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

/// A failure reports the seed it happened with, and setting the `SEED`
/// environment variable runs only that seed.
void forAllSeeds(void Function(Random random) body, {int count = 500}) {
  for (final seed in _seeds(count)) {
    try {
      body(Random(seed));
    } catch (error, stackTrace) {
      Error.throwWithStackTrace(TestFailure('seed $seed: $error'), stackTrace);
    }
  }
}

/// Like [forAllSeeds], for a body that waits.
Future<void> forAllSeedsAsync(
  Future<void> Function(Random random) body, {
  int count = 500,
}) async {
  for (final seed in _seeds(count)) {
    try {
      await body(Random(seed));
    } catch (error, stackTrace) {
      Error.throwWithStackTrace(TestFailure('seed $seed: $error'), stackTrace);
    }
  }
}

List<int> _seeds(int count) {
  final single = Platform.environment['SEED'];
  if (single != null) {
    return [int.parse(single)];
  }
  final seeds = <int>[];
  for (var seed = 1; seed <= count; seed++) {
    seeds.add(seed);
  }
  return seeds;
}
