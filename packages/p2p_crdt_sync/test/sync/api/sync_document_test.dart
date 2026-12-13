import 'package:p2p_crdt_sync/src/io/transport/in_memory_transport.dart';
import 'package:p2p_crdt_sync/src/sync/api/sync_document.dart';
import 'package:test/test.dart';

import '../../helpers/test_engines.dart';

void main() {
  late SyncDocument notes;

  setUp(() async {
    final engine = await openTestEngine();
    notes = await engine.openDocument('notes');
  });

  group('SyncSet', () {
    test('adds and removes values', () {
      final tags = notes.set<String>('tags');

      tags.add('a');
      tags.add('b');
      tags.remove('a');

      expect(tags.values, {'b'});
      expect(tags.contains('b'), isTrue);
      expect(tags.contains('a'), isFalse);
    });

    test('leaves out values of another type', () {
      notes.set<Object>('tags').add('a');
      notes.set<Object>('tags').add(1);

      expect(notes.set<int>('tags').values, {1});
    });

    test('rejects a value that cannot be synced', () {
      expect(
        () => notes.set<Object>('tags').add(DateTime(2026)),
        throwsArgumentError,
      );
    });
  });

  group('SyncValue', () {
    test('writes and clears the value', () {
      final title = notes.value<String>('title');

      title.write('a');
      expect(title.value, 'a');

      title.clear();
      expect(title.value, isNull);
    });

    test('gives null for a value of another type', () {
      notes.value<Object>('title').write(1);

      expect(notes.value<String>('title').value, isNull);
    });
  });

  group('SyncRecords', () {
    test('puts, updates and removes records', () {
      final items = notes.records<String>('items');

      items.put('p1', {'name': 'milk', 'bought': false});
      items.put('p2', {'name': 'bread'});
      items.put('p1', {'bought': true});
      items.remove('p2');

      expect(items.keys, {'p1'});
      expect(items['p1'], {'name': 'milk', 'bought': true});
      expect(items['p2'], isNull);
    });
  });

  group('changes', () {
    test('tells about a local change', () async {
      final changed = notes.changes.first;

      notes.set<String>('tags').add('a');

      await expectLater(changed, completes);
    });

    test('tells about a change from another device', () async {
      final network = InMemoryNetwork();
      final a = await startedEngine(InMemoryTransport(network, address: 'a'));
      final b = await startedEngine(InMemoryTransport(network, address: 'b'));
      final notesB = await b.openDocument('notes');
      final changed = notesB.changes.first;

      (await a.openDocument('notes')).set<String>('tags').add('a');

      await expectLater(changed, completes);
      expect(notesB.set<String>('tags').values, {'a'});
    });
  });
}
