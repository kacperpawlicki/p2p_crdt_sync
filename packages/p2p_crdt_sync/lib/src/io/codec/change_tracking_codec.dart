import '../../data/change_tracking/dot.dart';
import '../../data/change_tracking/dot_context.dart';
import '../../data/change_tracking/hlc_timestamp.dart';
import '../../data/change_tracking/replica_id.dart';
import 'byte_reader.dart';
import 'byte_writer.dart';

/// The replicas of an encoded context, each written once. A dot written
/// after the table gives its replica as an index.
final class ReplicaTable {
  final List<ReplicaId> replicas;
  final Map<ReplicaId, int> _indexes;

  ReplicaTable(List<ReplicaId> replicas)
    : replicas = List.unmodifiable(replicas),
      _indexes = _indexesOf(replicas);

  // Every dot of a document is in its context, so these replicas cover the
  // whole document.
  factory ReplicaTable.of(DotContext context) {
    final replicas = <ReplicaId>{...context.versionVector.keys};
    for (final dot in context.cloud) {
      replicas.add(dot.replica);
    }
    return ReplicaTable(replicas.toList());
  }

  int indexOf(ReplicaId replica) {
    final index = _indexes[replica];
    if (index == null) {
      throw ArgumentError.value(replica, 'replica', 'Not in the table');
    }
    return index;
  }

  static Map<ReplicaId, int> _indexesOf(List<ReplicaId> replicas) {
    final indexes = <ReplicaId, int>{};
    for (var index = 0; index < replicas.length; index++) {
      indexes[replicas[index]] = index;
    }
    return indexes;
  }
}

extension ChangeTrackingWriting on ByteWriter {
  void writeReplicaId(ReplicaId replica) => writeFixed64(replica.value);

  void writeReplicaTable(ReplicaTable table) {
    writeUnsigned(table.replicas.length);
    for (final replica in table.replicas) {
      writeReplicaId(replica);
    }
  }

  void writeDotContext(DotContext context, ReplicaTable table) {
    writeUnsigned(context.versionVector.length);
    for (final entry in context.versionVector.entries) {
      writeUnsigned(table.indexOf(entry.key));
      writeUnsigned(entry.value);
    }
    writeUnsigned(context.cloud.length);
    for (final dot in context.cloud) {
      writeDot(dot, table);
    }
  }

  void writeDot(Dot dot, ReplicaTable table) {
    writeUnsigned(table.indexOf(dot.replica));
    writeUnsigned(dot.counter);
  }

  // The replica is left out, because it is the replica of the dot written
  // with the timestamp.
  void writeTimestamp(HlcTimestamp timestamp) {
    writeUnsigned(timestamp.millis);
    writeUnsigned(timestamp.counter);
  }
}

extension ChangeTrackingReading on ByteReader {
  ReplicaId readReplicaId() {
    final start = offset;
    final value = readFixed64();
    if (value < 0) {
      throw FormatException('Negative replica identifier', null, start);
    }
    return ReplicaId(value);
  }

  ReplicaTable readReplicaTable() {
    final count = readUnsigned();
    final replicas = <ReplicaId>[];
    for (var i = 0; i < count; i++) {
      final start = offset;
      final replica = readReplicaId();
      if (replicas.contains(replica)) {
        throw FormatException('Repeated replica $replica', null, start);
      }
      replicas.add(replica);
    }
    return ReplicaTable(replicas);
  }

  DotContext readDotContext(ReplicaTable table) {
    final vector = _readVersionVector(table);
    final cloud = _readCloud(table);
    return DotContext.fromParts(vector, cloud);
  }

  Dot readDot(ReplicaTable table) {
    final start = offset;
    final replica = _readReplica(table);
    final counter = readUnsigned();
    if (counter == 0) throw FormatException('Counter of zero', null, start);
    return Dot(replica, counter);
  }

  HlcTimestamp readTimestamp(ReplicaId replica) {
    final millis = readUnsigned();
    final counter = readUnsigned();
    return HlcTimestamp(millis, counter, replica);
  }

  Map<ReplicaId, int> _readVersionVector(ReplicaTable table) {
    final count = readUnsigned();
    final vector = <ReplicaId, int>{};
    for (var i = 0; i < count; i++) {
      final start = offset;
      final replica = _readReplica(table);
      final prefix = readUnsigned();
      if (prefix == 0) throw FormatException('Prefix of zero', null, start);
      if (vector.containsKey(replica)) {
        throw FormatException('Repeated prefix of $replica', null, start);
      }
      vector[replica] = prefix;
    }
    return vector;
  }

  Set<Dot> _readCloud(ReplicaTable table) {
    final count = readUnsigned();
    final cloud = <Dot>{};
    for (var i = 0; i < count; i++) {
      final start = offset;
      final dot = readDot(table);
      if (cloud.contains(dot)) {
        throw FormatException('Repeated dot', null, start);
      }
      cloud.add(dot);
    }
    return cloud;
  }

  ReplicaId _readReplica(ReplicaTable table) {
    final start = offset;
    final index = readUnsigned();
    if (index >= table.replicas.length) {
      throw FormatException('Replica index $index out of range', null, start);
    }
    return table.replicas[index];
  }
}
