import 'package:p2p_crdt_sync/src/data/change_tracking/dot.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/dot_context.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/hlc.dart';
import 'package:p2p_crdt_sync/src/data/change_tracking/replica_id.dart';
import 'package:p2p_crdt_sync/src/data/crdt/lww_register.dart';
import 'package:p2p_crdt_sync/src/data/crdt/value.dart';

/// A replica that holds a single register and has its own clock.
final class LwwRegisterReplica {
  final ReplicaId id;

  /// The physical time seen by [clock], in milliseconds.
  int time;

  late final Hlc clock = Hlc(id, wallClock: () => time);
  LwwRegister lwwRegister = const LwwRegister();
  DotContext context = const DotContext();

  LwwRegisterReplica(this.id, {this.time = 0});

  LwwRegisterDelta get state => (lwwRegister: lwwRegister, context: context);

  Dot nextDot() => Dot(id, (context.versionVector[id] ?? 0) + 1);

  LwwRegisterDelta write(Value value) {
    final delta = lwwRegister.writeDelta(value, nextDot(), clock.now());
    _merge(delta);
    return delta;
  }

  LwwRegisterDelta? clear() {
    final delta = lwwRegister.clearDelta(nextDot());
    if (delta != null) _merge(delta);
    return delta;
  }

  // Like a document, the replica moves its clock past every write it
  // receives.
  void apply(LwwRegisterDelta delta) {
    final timestamp = delta.lwwRegister.timestamp;
    if (timestamp != null) clock.receive(timestamp);
    _merge(delta);
  }

  void merge(LwwRegisterReplica other) => apply(other.state);

  void _merge(LwwRegisterDelta delta) {
    lwwRegister = lwwRegister.merge(context, delta.lwwRegister, delta.context);
    context = context.union(delta.context);
  }
}
