import 'dart:collection';

import '../change_tracking/dot.dart';
import '../change_tracking/dot_context.dart';
import 'survives_merge.dart';
import 'value.dart';

typedef ORSetDelta = ({ORSet orSet, DotContext context});

/// A set in which an addition wins over a removal that has not seen it.
/// Each element keeps the dots of the additions that put it there.
final class ORSet {
  final Map<Value, Set<Dot>> _elements;

  const ORSet() : _elements = const {};

  factory ORSet.of(Map<Value, Set<Dot>> elements) {
    final kept = <Value, Set<Dot>>{};
    for (final entry in elements.entries) {
      if (entry.value.isNotEmpty) kept[entry.key] = {...entry.value};
    }
    return ORSet._(kept);
  }

  ORSet._(this._elements);

  Set<Value> get elements => Set.unmodifiable(_elements.keys);

  bool get isEmpty => _elements.isEmpty;

  @override
  int get hashCode {
    final hashes = [
      for (final entry in _elements.entries)
        Object.hash(entry.key, Object.hashAllUnordered(entry.value)),
    ];
    return Object.hashAllUnordered(hashes);
  }

  @override
  bool operator ==(Object other) {
    if (other is! ORSet) return false;
    if (other._elements.length != _elements.length) return false;
    for (final entry in _elements.entries) {
      final dots = other._elements[entry.key];
      if (dots == null || dots.length != entry.value.length) return false;
      if (!dots.containsAll(entry.value)) return false;
    }
    return true;
  }

  bool contains(Value element) => _elements.containsKey(element);

  Set<Dot> dotsOf(Value element) =>
      UnmodifiableSetView(_elements[element] ?? const {});

  /// Replaces the current dots of [element] with [dot].
  ORSetDelta addDelta(Value element, Dot dot) {
    final context = DotContext.of([dot, ...dotsOf(element)]);
    return (
      orSet: ORSet._({
        element: {dot},
      }),
      context: context,
    );
  }

  /// The removal gets its own [dot], so that sync can tell who has not seen
  /// it yet.
  ORSetDelta? removeDelta(Value element, Dot dot) {
    if (!contains(element)) return null;
    final context = DotContext.of([dot, ...dotsOf(element)]);
    return (orSet: const ORSet(), context: context);
  }

  ORSet merge(DotContext ownContext, ORSet other, DotContext otherContext) {
    final elements = <Value, Set<Dot>>{};
    for (final element in {..._elements.keys, ...other._elements.keys}) {
      final mine = _elements[element] ?? const <Dot>{};
      final theirs = other._elements[element] ?? const <Dot>{};
      final kept = <Dot>{};
      for (final dot in mine) {
        final survives = survivesMerge(
          otherHolds: theirs.contains(dot),
          otherHasSeen: otherContext.contains(dot),
        );
        if (survives) kept.add(dot);
      }
      for (final dot in theirs) {
        final survives = survivesMerge(
          otherHolds: mine.contains(dot),
          otherHasSeen: ownContext.contains(dot),
        );
        if (survives) kept.add(dot);
      }
      if (kept.isNotEmpty) elements[element] = kept;
    }
    return ORSet._(elements);
  }

  @override
  String toString() => 'ORSet($_elements)';
}
