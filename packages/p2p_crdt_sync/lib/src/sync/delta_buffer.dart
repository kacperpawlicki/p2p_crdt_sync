import 'dart:collection';

import '../data/change_tracking/dot.dart';
import '../data/change_tracking/dot_context.dart';
import '../data/document/document_state.dart';
import 'sync_reply.dart';

/// The latest deltas a replica has applied, its own and received ones. They
/// let a peer get only the missing changes instead of the full state.
///
/// Replicas must apply each reply whole. Part of a reply could leave a
/// replica that knows the dot of a change but not the change itself.
final class DeltaBuffer {
  final int maxCount;
  final int maxBytes;

  final int Function(DocumentState state) _sizeOf;
  final Queue<_Entry> _entries = Queue();
  final Map<Dot, _Entry> _entryByDot = {};
  int _bytes = 0;

  DeltaBuffer({
    this.maxCount = 64,
    this.maxBytes = 32 * 1024,
    required int Function(DocumentState state) sizeOf,
  }) : _sizeOf = sizeOf;

  /// [knownBefore] is the context the delta was applied to.
  void add(DocumentState delta, DotContext knownBefore) =>
      addAll([delta], knownBefore);

  /// Adds the deltas of one reply, in their order.
  void addAll(Iterable<DocumentState> deltas, DotContext knownBefore) {
    var known = knownBefore;
    for (final delta in deltas) {
      _keep(delta, known);
      known = known.union(delta.context);
    }
  }

  SyncReply replyTo(DotContext peer, DocumentState state) {
    final missing = state.context.dotsNotIn(peer);
    if (missing.isEmpty) return const NothingToSend();

    final entries = _entriesHolding(missing);
    if (entries == null) return SendFullState(state);

    var size = 0;
    for (final entry in entries) {
      size += entry.size;
    }
    if (size > _sizeOf(state)) return SendFullState(state);
    return SendDeltas([for (final entry in entries) entry.delta]);
  }

  // Returns `null` if some of the dots are not in the buffer. The entries
  // keep the order in which they were added.
  List<_Entry>? _entriesHolding(Iterable<Dot> dots) {
    final found = <_Entry>{};
    for (final dot in dots) {
      final entry = _entryByDot[dot];
      if (entry == null) return null;
      found.add(entry);
    }
    final inOrder = <_Entry>[];
    for (final entry in _entries) {
      if (found.contains(entry)) inOrder.add(entry);
    }
    return inOrder;
  }

  void _keep(DocumentState delta, DotContext known) {
    final newDots = delta.context.dotsNotIn(known).toList();
    if (newDots.isEmpty) return;
    final size = _sizeOf(delta);
    if (size > maxBytes) return;

    final entry = _Entry(delta, size, newDots);
    _entries.addLast(entry);
    _bytes += size;
    for (final dot in newDots) {
      _entryByDot[dot] = entry;
    }
    while (_entries.length > maxCount || _bytes > maxBytes) {
      _dropOldest();
    }
  }

  void _dropOldest() {
    final entry = _entries.removeFirst();
    _bytes -= entry.size;
    for (final dot in entry.dots) {
      _entryByDot.remove(dot);
    }
  }
}

final class _Entry {
  final DocumentState delta;
  final int size;
  final List<Dot> dots;

  _Entry(this.delta, this.size, this.dots);
}
