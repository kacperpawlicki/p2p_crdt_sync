import 'dart:typed_data';

import '../../data/document/document_state.dart';
import '../../io/codec/byte_reader.dart';
import '../../io/codec/byte_writer.dart';
import '../../io/codec/change_tracking_codec.dart';
import '../../io/codec/document_codec.dart';
import 'sync_message.dart';

const protocolVersion = 1;

const _helloTag = 0;
const _summaryTag = 1;
const _deltasTag = 2;
const _fullStateTag = 3;

Uint8List encodeMessage(SyncMessage message) {
  final writer = ByteWriter()..writeByte(protocolVersion);
  switch (message) {
    case HelloMessage():
      writer
        ..writeByte(_helloTag)
        ..writeReplicaId(message.replica)
        ..writeString(message.deviceName);
    case SummaryMessage():
      final table = ReplicaTable.of(message.context);
      writer
        ..writeByte(_summaryTag)
        ..writeString(message.documentId)
        ..writeReplicaTable(table)
        ..writeDotContext(message.context, table);
    case DeltasMessage():
      writer
        ..writeByte(_deltasTag)
        ..writeString(message.documentId)
        ..writeUnsigned(message.deltas.length);
      for (final delta in message.deltas) {
        writer.writeDocumentState(delta);
      }
    case FullStateMessage():
      writer
        ..writeByte(_fullStateTag)
        ..writeString(message.documentId)
        ..writeDocumentState(message.state);
  }
  return writer.takeBytes();
}

SyncMessage decodeMessage(Uint8List bytes) {
  final reader = ByteReader(bytes);
  final version = reader.readByte();
  if (version != protocolVersion) {
    throw FormatException('Unsupported protocol version $version', null, 0);
  }
  final message = _readMessage(reader);
  reader.expectEnd();
  return message;
}

SyncMessage _readMessage(ByteReader reader) {
  final start = reader.offset;
  final tag = reader.readByte();
  switch (tag) {
    case _helloTag:
      return _readHello(reader);
    case _summaryTag:
      return _readSummary(reader);
    case _deltasTag:
      return _readDeltas(reader);
    case _fullStateTag:
      return _readFullState(reader);
    default:
      throw FormatException('Unknown message type $tag', null, start);
  }
}

HelloMessage _readHello(ByteReader reader) {
  final replica = reader.readReplicaId();
  final deviceName = reader.readString();
  return HelloMessage(replica, deviceName);
}

SummaryMessage _readSummary(ByteReader reader) {
  final documentId = reader.readString();
  final table = reader.readReplicaTable();
  final context = reader.readDotContext(table);
  return SummaryMessage(documentId, context);
}

DeltasMessage _readDeltas(ByteReader reader) {
  final documentId = reader.readString();
  final count = reader.readUnsigned();
  final deltas = <DocumentState>[];
  for (var i = 0; i < count; i++) {
    deltas.add(reader.readDocumentState());
  }
  return DeltasMessage(documentId, deltas);
}

FullStateMessage _readFullState(ByteReader reader) {
  final documentId = reader.readString();
  final state = reader.readDocumentState();
  return FullStateMessage(documentId, state);
}
