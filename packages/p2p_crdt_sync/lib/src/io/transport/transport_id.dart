/// What a device advertises on a transport.
final class TransportId {
  final String value;

  const TransportId(this.value);

  @override
  int get hashCode => value.hashCode;

  @override
  bool operator ==(Object other) =>
      other is TransportId && other.value == value;

  @override
  String toString() => value;
}
