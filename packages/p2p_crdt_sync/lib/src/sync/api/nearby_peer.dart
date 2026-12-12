final class NearbyPeer {
  /// Stays the same for the device from one meeting to the next.
  final String id;

  final String name;

  const NearbyPeer(this.id, this.name);

  @override
  int get hashCode => id.hashCode;

  @override
  bool operator ==(Object other) => other is NearbyPeer && other.id == id;

  @override
  String toString() => name;
}
