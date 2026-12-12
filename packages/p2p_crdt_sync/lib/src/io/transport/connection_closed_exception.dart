/// Thrown when a message is sent on a connection that is closed or broke.
final class ConnectionClosedException implements Exception {
  const ConnectionClosedException();

  @override
  String toString() => 'ConnectionClosedException: the connection is closed';
}
