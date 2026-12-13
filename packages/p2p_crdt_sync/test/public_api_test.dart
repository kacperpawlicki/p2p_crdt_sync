import 'package:p2p_crdt_sync/p2p_crdt_sync.dart';
import 'package:test/test.dart';

void main() {
  test('two apps share a document through the public API alone', () async {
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

    final documentA = await (await startApp('a')).openDocument('shopping');
    final documentB = await (await startApp('b')).openDocument('shopping');
    final changed = documentB.changes.first;

    documentA.records<String>('items').put('p1', {
      'name': 'milk',
      'bought': false,
    });
    documentA.set<String>('tags').add('weekend');
    documentA.value<String>('title').write('Saturday');
    await changed;

    expect(documentB.records<String>('items')['p1'], {
      'name': 'milk',
      'bought': false,
    });
    expect(documentB.set<String>('tags').values, {'weekend'});
    expect(documentB.value<String>('title').value, 'Saturday');
  });
}
