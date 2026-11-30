import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/hlc_timestamp.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/io/codec/byte_reader.dart';
import 'package:p2p_crdt_sync/src/io/codec/byte_writer.dart';
import 'package:p2p_crdt_sync/src/io/codec/change_tracking_codec.dart';
import 'package:p2p_crdt_sync/src/io/codec/document_codec.dart';
import 'package:p2p_crdt_sync/src/sync/delta_buffer.dart';
import 'package:p2p_crdt_sync/src/data/document/document.dart';
import 'package:p2p_crdt_sync/src/data/document/document_state.dart';
import 'package:p2p_crdt_sync/src/sync/sync_reply.dart';

import 'document_generator.dart';

const _nothingTag = 0;
const _deltasTag = 1;
const _fullStateTag = 2;

Uint8List encodeSummary(DotContext context) {
  final table = ReplicaTable.of(context);
  final writer = ByteWriter()
    ..writeReplicaTable(table)
    ..writeDotContext(context, table);
  return writer.takeBytes();
}

DotContext decodeSummary(Uint8List bytes) {
  final reader = ByteReader(bytes);
  final table = reader.readReplicaTable();
  final context = reader.readDotContext(table);
  reader.expectEnd();
  return context;
}

/// A simple envelope for a reply: a tag byte followed by encoded states.
Uint8List encodeReply(SyncReply reply) {
  final writer = ByteWriter();
  switch (reply) {
    case NothingToSend():
      writer.writeByte(_nothingTag);
    case SendDeltas():
      writer
        ..writeByte(_deltasTag)
        ..writeUnsigned(reply.deltas.length);
      for (final delta in reply.deltas) {
        writer.writeDocumentState(delta);
      }
    case SendFullState():
      writer
        ..writeByte(_fullStateTag)
        ..writeDocumentState(reply.state);
  }
  return writer.takeBytes();
}

SyncReply decodeReply(Uint8List bytes) {
  final reader = ByteReader(bytes);
  final tag = reader.readByte();
  final SyncReply reply;
  switch (tag) {
    case _nothingTag:
      reply = const NothingToSend();
    case _deltasTag:
      final count = reader.readUnsigned();
      final deltas = <DocumentState>[];
      for (var i = 0; i < count; i++) {
        deltas.add(reader.readDocumentState());
      }
      reply = SendDeltas(deltas);
    case _fullStateTag:
      reply = SendFullState(reader.readDocumentState());
    default:
      throw FormatException('Unknown reply tag $tag');
  }
  reader.expectEnd();
  return reply;
}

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

/// A device with one document and its delta buffer. It sends only bytes.
final class Device {
  final ReplicaId id;
  final int bufferSize;

  /// The physical time seen by the device's clock, in milliseconds.
  int time = 1000;

  bool online = true;
  late Document document;
  late DeltaBuffer buffer;

  Device(this.id, {required this.bufferSize}) {
    _start(DocumentState.empty, null);
  }

  DocumentState get state => document.state;

  /// Starts again from the encoded state and the saved clock. The buffer
  /// starts empty, and losing it must be harmless.
  void restart() => _start(
    decodeDocumentState(encodeDocumentState(document.state)),
    document.clockState,
  );

  void change(Random random) {
    final before = state.context;
    final delta = randomChange(document, random);
    if (delta != null) buffer.add(delta, before);
  }

  Uint8List summary() => encodeSummary(state.context);

  SyncReply replyTo(Uint8List summary) =>
      buffer.replyTo(decodeSummary(summary), state);

  /// Applies a reply as a single change.
  void receive(Uint8List reply) {
    final decoded = decodeReply(reply);
    switch (decoded) {
      case NothingToSend():
        break;
      case SendDeltas():
        final before = state.context;
        document.apply(mergeAll(DocumentState.empty, decoded.deltas));
        buffer.addAll(decoded.deltas, before);
      case SendFullState():
        document.apply(decoded.state);
    }
  }

  void _start(DocumentState state, HlcTimestamp? clock) {
    document = Document(
      id,
      state: state,
      clockState: clock,
      wallClock: () => time,
    );
    buffer = DeltaBuffer(maxCount: bufferSize, sizeOf: encodedSize);
  }
}
