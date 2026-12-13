import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/io/storage/saved_document.dart';
import 'package:p2p_crdt_sync/src/io/storage/storage.dart';
import 'package:p2p_crdt_sync/src/sync/document_saver.dart';
import 'package:test/test.dart';

import '../helpers/failing_storage.dart';

/// Takes a turn of the event loop to write and counts the writes running at
/// the same time.
final class CountingStorage implements Storage {
  final List<Uint8List> writes = [];
  int running = 0;
  int mostAtOnce = 0;

  @override
  Future<Uint8List?> read(String key) async => writes.lastOrNull;

  @override
  Future<void> write(String key, Uint8List bytes) async {
    running++;
    mostAtOnce = max(mostAtOnce, running);
    await Future<void>.delayed(Duration.zero);
    writes.add(bytes);
    running--;
  }
}

void main() {
  group('DocumentSaver', () {
    test('writes one save at a time, so the last one stays', () async {
      final storage = CountingStorage();
      final saver = DocumentSaver(storage, 'doc');
      final document = Document(ReplicaId(1), wallClock: () => 1000);

      final saves = <Future<void>>[];
      for (var i = 0; i < 3; i++) {
        document.addToSet('tags', IntValue(i));
        saves.add(saver.save(document));
      }
      await Future.wait(saves);

      expect(storage.mostAtOnce, 1);
      final saved = decodeSavedDocument((await storage.read('doc'))!);
      expect(saved.state, document.state);
    });

    test('skips a save when the state did not change', () async {
      final storage = CountingStorage();
      final saver = DocumentSaver(storage, 'doc');
      final document = Document(ReplicaId(1), wallClock: () => 1000);
      document.addToSet('tags', IntValue(1));

      await saver.save(document);
      await saver.save(document);

      expect(storage.writes, hasLength(1));
    });

    test('saves the same state again after a failed save', () async {
      final storage = FailingStorage()..failingKeys.add('doc');
      final saver = DocumentSaver(storage, 'doc');
      final document = Document(ReplicaId(1), wallClock: () => 1000);
      document.addToSet('tags', IntValue(1));
      await expectLater(
        saver.save(document),
        throwsA(isA<FileSystemException>()),
      );

      storage.failingKeys.clear();
      await saver.save(document);

      final saved = decodeSavedDocument((await storage.read('doc'))!);
      expect(saved.state, document.state);
    });
  });
}
