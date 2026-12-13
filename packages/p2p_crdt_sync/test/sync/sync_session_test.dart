import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/data/document/field_type_conflict_exception.dart';
import 'package:p2p_crdt_sync/src/io/codec/document_codec.dart';
import 'package:p2p_crdt_sync/src/io/transport/connection_closed_exception.dart';
import 'package:p2p_crdt_sync/src/io/transport/in_memory_transport.dart';
import 'package:p2p_crdt_sync/src/sync/delta_buffer.dart';
import 'package:p2p_crdt_sync/src/sync/document_sync.dart';
import 'package:p2p_crdt_sync/src/sync/document_too_large_exception.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/message_codec.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/sync_message.dart';
import 'package:p2p_crdt_sync/src/sync/sync_session.dart';
import 'package:test/test.dart';

import '../helpers/connected_pair.dart';

final helloA = HelloMessage(ReplicaId(1), 'a');
final helloB = HelloMessage(ReplicaId(2), 'b');

DocumentSync newDocument(String documentId, int replica) => DocumentSync(
  documentId,
  Document(ReplicaId(replica)),
  DeltaBuffer(sizeOf: encodedSize),
);

void main() {
  late ConnectedPair pair;

  setUp(() async {
    pair = await connectedPair(InMemoryNetwork());
  });

  group('SyncSession', () {
    test('tells each side who the other is', () async {
      final a = SyncSession(pair.local, helloA, {});
      final b = SyncSession(pair.remote, helloB, {});

      expect((await a.peer).deviceName, 'b');
      expect((await b.peer).replica, ReplicaId(1));
    });

    test('brings every document to the same state on both sides', () async {
      final notesA = newDocument('notes', 1);
      final tasksA = newDocument('tasks', 1);
      final notesB = newDocument('notes', 2);
      final tasksB = newDocument('tasks', 2);
      notesA.change((document) => document.addToSet('items', StringValue('x')));
      tasksB.change((document) => document.addToSet('items', StringValue('y')));
      final a = SyncSession(pair.local, helloA, {
        'notes': notesA,
        'tasks': tasksA,
      });
      final b = SyncSession(pair.remote, helloB, {
        'notes': notesB,
        'tasks': tasksB,
      });

      await Future.wait([a.syncAll(), b.syncAll()]);

      expect(notesB.document.state, notesA.document.state);
      expect(tasksB.document.state, tasksA.document.state);
      expect(notesA.document.setElements('items'), {StringValue('x')});
      expect(tasksA.document.setElements('items'), {StringValue('y')});
    });

    test('finishes at once without documents', () async {
      final a = SyncSession(pair.local, helloA, {});

      await a.syncAll();
    });

    test('finishes calls made at the same time together', () async {
      final a = SyncSession(pair.local, helloA, {
        'notes': newDocument('notes', 1),
      });
      SyncSession(pair.remote, helloB, {'notes': newDocument('notes', 2)});

      await Future.wait([a.syncAll(), a.syncAll()]);
    });

    test('finishes when the sides have different documents', () async {
      final notesA = newDocument('notes', 1);
      final tasksB = newDocument('tasks', 2);
      notesA.change((document) => document.addToSet('items', StringValue('x')));
      tasksB.change((document) => document.addToSet('items', StringValue('y')));
      final a = SyncSession(pair.local, helloA, {'notes': notesA});
      final b = SyncSession(pair.remote, helloB, {'tasks': tasksB});

      await Future.wait([a.syncAll(), b.syncAll()]);

      expect(notesA.document.setElements('items'), {StringValue('x')});
      expect(tasksB.document.setElements('items'), {StringValue('y')});
    });

    test('finishes when a document does not fit in one message', () async {
      final notesA = newDocument('notes', 1);
      final tasksA = newDocument('tasks', 1);
      final notesB = newDocument('notes', 2);
      final tasksB = newDocument('tasks', 2);
      notesB.change(
        (document) => document.addToSet('items', StringValue('x' * 300)),
      );
      tasksB.change((document) => document.addToSet('items', StringValue('y')));
      final errors = <Object>[];
      final a = SyncSession(pair.local, helloA, {
        'notes': notesA,
        'tasks': tasksA,
      });
      SyncSession(
        pair.remote,
        helloB,
        {'notes': notesB, 'tasks': tasksB},
        maxMessageSize: 200,
        onError: errors.add,
      );

      await a.syncAll();

      expect(notesA.document.setElements('items'), isEmpty);
      expect(tasksA.document.state, tasksB.document.state);
      expect(errors.single, isA<DocumentTooLargeException>());
    });

    test('ends on malformed data', () async {
      final a = SyncSession(pair.local, helloA, {
        'notes': newDocument('notes', 1),
      });

      await pair.remote.send(Uint8List.fromList([9, 9, 9]));

      await expectLater(a.syncAll(), throwsFormatException);
      await expectLater(pair.remote.done, completes);
    });

    test('ends on a second hello', () async {
      final a = SyncSession(pair.local, helloA, {
        'notes': newDocument('notes', 1),
      });

      await pair.remote.send(encodeMessage(helloB));
      await pair.remote.send(encodeMessage(helloB));

      await expectLater(a.syncAll(), throwsFormatException);
    });

    test('ends on a field of another type and leaves the document', () async {
      final notesA = newDocument('notes', 1);
      final notesB = newDocument('notes', 2);
      notesA.change((document) => document.writeRegister('title', IntValue(1)));
      notesB.change((document) => document.addToSet('title', IntValue(2)));
      final before = notesA.document.state;
      final a = SyncSession(pair.local, helloA, {'notes': notesA});
      SyncSession(pair.remote, helloB, {'notes': notesB});

      await expectLater(
        a.syncAll(),
        throwsA(isA<FieldTypeConflictException>()),
      );
      expect(notesA.document.state, before);
    });

    test('ends when the connection closes before the replies', () async {
      final a = SyncSession(pair.local, helloA, {
        'notes': newDocument('notes', 1),
      });

      final synced = expectLater(
        a.syncAll(),
        throwsA(isA<ConnectionClosedException>()),
      );
      await pair.remote.close();
      await synced;
    });
  });
}
