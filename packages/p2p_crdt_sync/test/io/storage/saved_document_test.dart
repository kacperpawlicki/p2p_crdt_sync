import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/hlc_timestamp.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/data/document/document_state.dart';
import 'package:p2p_crdt_sync/src/io/storage/saved_document.dart';
import 'package:test/test.dart';

import '../../helpers/document_generator.dart';
import '../../helpers/malformed_bytes.dart';
import '../../helpers/seeds.dart';

SavedDocument saveAndLoad(Document document) {
  final saved = SavedDocument(document.state, document.clockState);
  return decodeSavedDocument(encodeSavedDocument(saved));
}

void main() {
  group('Saved document', () {
    test('reads back the state and the clock', () {
      forAllSeeds((random) {
        final states = randomDocumentHistory(random).states;
        final state = states[random.nextInt(states.length)];
        final clock = HlcTimestamp(
          random.nextInt(1 << 31),
          random.nextInt(100),
          ReplicaId.random(random),
        );

        final bytes = encodeSavedDocument(SavedDocument(state, clock));
        final loaded = decodeSavedDocument(bytes);

        expect(loaded.state, state);
        expect(loaded.clockState, clock);
      });
    });

    test('rejects an unknown version', () {
      final clock = HlcTimestamp(0, 0, ReplicaId(1));
      final bytes = encodeSavedDocument(
        SavedDocument(DocumentState.empty, clock),
      );
      bytes[0] = savedDocumentVersion + 1;

      expect(() => decodeSavedDocument(bytes), throwsFormatException);
    });

    test('reports malformed data only with FormatException', () {
      forAllSeeds((random) {
        final document = Document(ReplicaId(1), wallClock: () => 1000);
        randomChange(document, random);
        final valid = encodeSavedDocument(
          SavedDocument(document.state, document.clockState),
        );
        final bytes = switch (random.nextInt(3)) {
          0 => randomBytes(random),
          1 => truncated(random, valid),
          _ => corrupted(random, valid),
        };

        try {
          decodeSavedDocument(Uint8List.fromList(bytes));
        } on FormatException {
          // The only way malformed data may be reported.
        }
      });
    });

    test('after a restart, changes get new dots and later timestamps', () {
      final replica = ReplicaId(1);
      var time = 5000;
      final before = Document(replica, wallClock: () => time);
      before.writeRegister('title', StringValue('a'));
      final loaded = saveAndLoad(before);

      time = 1000;
      final after = Document(
        replica,
        state: loaded.state,
        clockState: loaded.clockState,
        wallClock: () => time,
      );
      final delta = after.writeRegister('title', StringValue('b'));

      expect(delta.context.dotsNotIn(before.state.context), isNotEmpty);
      expect(delta.latestTimestamp!.compareTo(before.clockState), isPositive);
    });
  });
}
