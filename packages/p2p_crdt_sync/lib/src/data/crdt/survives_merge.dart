/// A dot is dropped in a merge only if the other side has seen it and no
/// longer holds it, which means the other side removed it.
bool survivesMerge({required bool otherHolds, required bool otherHasSeen}) =>
    otherHolds || !otherHasSeen;
