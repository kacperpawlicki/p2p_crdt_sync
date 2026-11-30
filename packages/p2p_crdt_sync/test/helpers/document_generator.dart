import 'dart:math';

import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/data/document/document_state.dart';
import 'package:test/test.dart';

import 'generators.dart';

/// Changes `tags` (a set), `title` (a register) or `items` (a map).
///
/// Checks the effect at once. Otherwise a broken merge could hide behind
/// replicas that all agree on the same wrong state.
DocumentState? randomChange(Document document, Random random) {
  final element = testElements[random.nextInt(testElements.length)];
  switch (random.nextInt(6)) {
    case 0:
      final delta = document.addToSet('tags', element);
      expect(document.setElements('tags'), contains(element));
      return delta;
    case 1:
      final delta = document.removeFromSet('tags', element);
      expect(document.setElements('tags'), isNot(contains(element)));
      return delta;
    case 2:
      final delta = document.writeRegister('title', element);
      expect(document.registerValue('title'), element);
      return delta;
    case 3:
      final delta = document.clearRegister('title');
      expect(document.registerValue('title'), isNull);
      return delta;
    case 4:
      final fields = <String, Value>{'name': element};
      if (random.nextBool()) fields['bought'] = randomValue(random);
      final delta = document.putRecord('items', element, fields);
      final record = document.recordOf('items', element);
      for (final field in fields.entries) {
        expect(record[field.key], field.value);
      }
      return delta;
    default:
      final delta = document.removeRecord('items', element);
      expect(document.recordKeys('items'), isNot(contains(element)));
      return delta;
  }
}

DocumentState mergeAll(DocumentState start, Iterable<DocumentState> deltas) {
  var merged = start;
  for (final delta in deltas) {
    merged = merged.merge(delta);
  }
  return merged;
}

/// Three documents changed at random and merged now and then.
({List<DocumentState> states, List<DocumentState> deltas})
randomDocumentHistory(Random random, {int steps = 30}) {
  var time = 1000;
  final documents = [
    for (final id in testReplicas) Document(id, wallClock: () => time),
  ];
  final deltas = <DocumentState>[];
  for (var step = 0; step < steps; step++) {
    time += random.nextInt(21) - 5;
    final document = documents[random.nextInt(documents.length)];
    if (random.nextInt(3) == 0) {
      document.apply(documents[random.nextInt(documents.length)].state);
    } else {
      final delta = randomChange(document, random);
      if (delta != null) deltas.add(delta);
    }
  }
  return (
    states: [for (final document in documents) document.state],
    deltas: deltas,
  );
}
