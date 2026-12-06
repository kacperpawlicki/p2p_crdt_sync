import 'dart:typed_data';

import '../../data/change_tracking/hlc_timestamp.dart';
import '../../data/document/document_state.dart';
import '../codec/byte_reader.dart';
import '../codec/byte_writer.dart';
import '../codec/change_tracking_codec.dart';
import '../codec/document_codec.dart';

const savedDocumentVersion = 1;

/// What of a document must survive a restart of the app. The state also
/// gives the next dot, and the clock keeps timestamps from going back.
final class SavedDocument {
  final DocumentState state;
  final HlcTimestamp clockState;

  const SavedDocument(this.state, this.clockState);
}

Uint8List encodeSavedDocument(SavedDocument document) {
  final writer = ByteWriter()
    ..writeByte(savedDocumentVersion)
    ..writeDocumentState(document.state)
    ..writeReplicaId(document.clockState.replica)
    ..writeTimestamp(document.clockState);
  return writer.takeBytes();
}

SavedDocument decodeSavedDocument(Uint8List bytes) {
  final reader = ByteReader(bytes);
  final version = reader.readByte();
  if (version != savedDocumentVersion) {
    throw FormatException(
      'Unsupported saved document version $version',
      null,
      0,
    );
  }
  final state = reader.readDocumentState();
  final replica = reader.readReplicaId();
  final clockState = reader.readTimestamp(replica);
  reader.expectEnd();
  return SavedDocument(state, clockState);
}
