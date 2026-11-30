/// A device found by a transport.
final class NearbyEndpoint {
  final String id;

  const NearbyEndpoint(this.id);

  @override
  int get hashCode => id.hashCode;

  @override
  bool operator ==(Object other) => other is NearbyEndpoint && other.id == id;

  @override
  String toString() => id;
}
