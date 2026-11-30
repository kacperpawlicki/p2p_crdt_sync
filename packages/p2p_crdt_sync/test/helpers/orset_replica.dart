import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/orset.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';

/// A replica that holds a single set.
final class ORSetReplica {
  final ReplicaId id;
  ORSet orSet = const ORSet();
  DotContext context = const DotContext();

  ORSetReplica(this.id);

  ORSetDelta get state => (orSet: orSet, context: context);

  // The replica applies its own changes at once, so its own dots always
  // form an unbroken prefix.
  Dot nextDot() => Dot(id, (context.versionVector[id] ?? 0) + 1);

  ORSetDelta add(Value element) {
    final delta = orSet.addDelta(element, nextDot());
    apply(delta);
    return delta;
  }

  ORSetDelta? remove(Value element) {
    final delta = orSet.removeDelta(element, nextDot());
    if (delta != null) apply(delta);
    return delta;
  }

  void apply(ORSetDelta delta) {
    orSet = orSet.merge(context, delta.orSet, delta.context);
    context = context.union(delta.context);
  }

  void merge(ORSetReplica other) => apply(other.state);
}
