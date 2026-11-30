import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/hlc.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/ormap.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';

/// A replica that holds a single map and has its own clock.
final class ORMapReplica {
  final ReplicaId id;

  /// The physical time seen by [clock], in milliseconds.
  int time;

  late final Hlc clock = Hlc(id, wallClock: () => time);
  ORMap orMap = const ORMap();
  DotContext context = const DotContext();

  ORMapReplica(this.id, {this.time = 0});

  ORMapDelta get state => (orMap: orMap, context: context);

  Dot nextDot() => Dot(id, (context.versionVector[id] ?? 0) + 1);

  ORMapDelta put(Value key, Map<String, Value> fields) {
    final delta = orMap.putDelta(key, fields, nextDot(), clock.now());
    _merge(delta);
    return delta;
  }

  ORMapDelta? remove(Value key) {
    final delta = orMap.removeDelta(key, nextDot());
    if (delta != null) _merge(delta);
    return delta;
  }

  // Like a document, the replica moves its clock past every write it
  // receives.
  void apply(ORMapDelta delta) {
    final timestamp = delta.orMap.latestTimestamp;
    if (timestamp != null) clock.receive(timestamp);
    _merge(delta);
  }

  void merge(ORMapReplica other) => apply(other.state);

  void _merge(ORMapDelta delta) {
    orMap = orMap.merge(context, delta.orMap, delta.context);
    context = context.union(delta.context);
  }
}
