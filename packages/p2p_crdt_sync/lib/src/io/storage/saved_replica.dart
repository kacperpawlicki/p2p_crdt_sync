import 'dart:typed_data';

import '../../data/change_tracking/replica_id.dart';
import '../codec/byte_reader.dart';
import '../codec/byte_writer.dart';
import '../codec/change_tracking_codec.dart';

Uint8List encodeReplicaId(ReplicaId replica) =>
    (ByteWriter()..writeReplicaId(replica)).takeBytes();

ReplicaId decodeReplicaId(Uint8List bytes) {
  final reader = ByteReader(bytes);
  final replica = reader.readReplicaId();
  reader.expectEnd();
  return replica;
}
