final class ConnectionClosedException implements Exception {
  const ConnectionClosedException();

  @override
  String toString() => 'ConnectionClosedException: the connection is closed';
}
