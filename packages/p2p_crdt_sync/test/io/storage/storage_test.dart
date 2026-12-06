import 'dart:io';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/io/storage/file_storage.dart';
import 'package:p2p_crdt_sync/src/io/storage/in_memory_storage.dart';
import 'package:p2p_crdt_sync/src/io/storage/storage.dart';
import 'package:test/test.dart';

Uint8List bytes(List<int> values) => Uint8List.fromList(values);

Future<Directory> temporaryDirectory() async {
  final directory = await Directory.systemTemp.createTemp('storage_test');
  addTearDown(() => directory.delete(recursive: true));
  return directory;
}

void testStorage(String name, Future<Storage> Function() create) {
  group(name, () {
    test('reads nothing under a new key', () async {
      final storage = await create();

      expect(await storage.read('a'), isNull);
    });

    test('reads back the latest write', () async {
      final storage = await create();

      await storage.write('a', bytes([1]));
      await storage.write('a', bytes([2, 3]));

      expect(await storage.read('a'), [2, 3]);
    });
  });
}

void main() {
  testStorage('InMemoryStorage', () async => InMemoryStorage());
  testStorage(
    'FileStorage',
    () async => FileStorage(await temporaryDirectory()),
  );

  group('FileStorage files', () {
    test('leave no temporary file after a write', () async {
      final directory = await temporaryDirectory();

      await FileStorage(directory).write('a', bytes([1]));

      final files = directory.listSync();
      expect(files, hasLength(1));
      expect(files.single.path, isNot(endsWith('.tmp')));
    });

    test('ignore a temporary file left by a crash', () async {
      final directory = await temporaryDirectory();
      final storage = FileStorage(directory);
      await storage.write('a', bytes([1]));
      final saved = directory.listSync().single;
      await File('${saved.path}.tmp').writeAsBytes([9, 9]);

      expect(await storage.read('a'), [1]);
      await storage.write('a', bytes([2]));
      expect(await storage.read('a'), [2]);
    });

    test('keep keys with any characters apart', () async {
      final storage = FileStorage(await temporaryDirectory());
      const keys = ['a', 'a/b', 'ąę', 'x:y*'];

      for (var i = 0; i < keys.length; i++) {
        await storage.write(keys[i], bytes([i]));
      }

      for (var i = 0; i < keys.length; i++) {
        expect(await storage.read(keys[i]), [i]);
      }
    });
  });
}
