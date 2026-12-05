import 'dart:math';

List<int> randomBytes(Random random) => [
  for (var i = random.nextInt(40); i > 0; i--) random.nextInt(256),
];

List<int> truncated(Random random, List<int> bytes) =>
    bytes.sublist(0, random.nextInt(bytes.length));

List<int> corrupted(Random random, List<int> bytes) {
  final copy = bytes.toList();
  copy[random.nextInt(copy.length)] = random.nextInt(256);
  return copy;
}
