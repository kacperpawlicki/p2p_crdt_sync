import 'package:p2p_crdt_sync/p2p_crdt_sync.dart';
import 'package:test/test.dart';

void main() {
  test('two apps share a list through the public API alone', () async {
    final network = InMemoryNetwork();
    final family = Group.create();

    Future<SyncEngine> startApp(String name) async {
      final engine = await SyncEngine.open(
        InMemoryStorage(),
        batchDelay: Duration.zero,
        retryDelay: Duration.zero,
      );
      addTearDown(() => engine.close());
      await engine.openDocument('shopping');
      await engine.start(
        InMemoryTransport(network, address: name),
        group: family,
        deviceName: name,
      );
      return engine;
    }

    final listA = await (await startApp('a')).openDocument('shopping');
    final listB = await (await startApp('b')).openDocument('shopping');
    final changed = listB.changes.first;

    listA.records<String>('items').put('p1', {'name': 'milk', 'bought': false});
    listA.set<String>('tags').add('weekend');
    listA.value<String>('title').set('Saturday');
    await changed;

    expect(listB.records<String>('items')['p1'], {
      'name': 'milk',
      'bought': false,
    });
    expect(listB.set<String>('tags').values, {'weekend'});
    expect(listB.value<String>('title').value, 'Saturday');
  });
}
