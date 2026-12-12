/// Thrown when a connection to a nearby device cannot be made.
final class ConnectionFailedException implements Exception {
  final String message;

  const ConnectionFailedException(this.message);

  @override
  String toString() => 'ConnectionFailedException: $message';
}
