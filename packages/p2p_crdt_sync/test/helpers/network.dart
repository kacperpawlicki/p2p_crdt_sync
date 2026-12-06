import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/hlc_timestamp.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/data/document/document_state.dart';
import 'package:p2p_crdt_sync/src/io/codec/document_codec.dart';
import 'package:p2p_crdt_sync/src/io/storage/saved_document.dart';
import 'package:p2p_crdt_sync/src/sync/delta_buffer.dart';
import 'package:p2p_crdt_sync/src/sync/document_sync.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/message_codec.dart';
import 'package:p2p_crdt_sync/src/sync/protocol/sync_message.dart';

import 'document_generator.dart';

final class Faults {
  static const none = Faults(loss: 0, duplicate: 0, delay: 0);

  final double loss;
  final double duplicate;
  final double delay;

  const Faults({
    required this.loss,
    required this.duplicate,
    required this.delay,
  });

  Faults.random(Random random)
    : loss = random.nextDouble() * 0.3,
      duplicate = random.nextDouble() * 0.3,
      delay = random.nextDouble() * 0.3;

  @override
  String toString() =>
      'loss ${loss.toStringAsFixed(2)}, '
      'duplicate ${duplicate.toStringAsFixed(2)}, '
      'delay ${delay.toStringAsFixed(2)}';
}

/// A device with one document. It sends and receives only bytes.
final class Device {
  final ReplicaId id;
  final int bufferSize;

  /// The physical time seen by the device's clock, in milliseconds.
  int time = 1000;

  bool online = true;
  late DocumentSync sync;

  Device(this.id, {required this.bufferSize}) {
    _start(DocumentState.empty, null);
  }

  Document get document => sync.document;

  DocumentState get state => document.state;

  /// Starts again from the saved document. The buffer starts empty, and
  /// losing it must be harmless.
  void restart() {
    final saved = SavedDocument(document.state, document.clockState);
    final loaded = decodeSavedDocument(encodeSavedDocument(saved));
    _start(loaded.state, loaded.clockState);
  }

  void change(Random random) {
    sync.change((document) => randomChange(document, random));
  }

  Uint8List summary() => encodeMessage(sync.summary());

  SyncMessage replyTo(Uint8List summary) =>
      sync.replyTo(decodeMessage(summary) as SummaryMessage);

  void receive(Uint8List reply) {
    final message = decodeMessage(reply);
    switch (message) {
      case DeltasMessage():
        sync.receiveDeltas(message);
      case FullStateMessage():
        sync.receiveFullState(message);
      case HelloMessage():
      case SummaryMessage():
        throw StateError('Not a reply: $message');
    }
  }

  void _start(DocumentState state, HlcTimestamp? clock) {
    final document = Document(
      id,
      state: state,
      clockState: clock,
      wallClock: () => time,
    );
    final buffer = DeltaBuffer(maxCount: bufferSize, sizeOf: encodedSize);
    sync = DocumentSync('doc', document, buffer);
  }
}
