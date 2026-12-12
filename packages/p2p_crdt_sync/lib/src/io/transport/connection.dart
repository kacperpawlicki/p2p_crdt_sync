import 'dart:typed_data';

/// A link to one nearby device. A message arrives whole or not at all, and
/// messages arrive in the order they were sent. The link may break at any
/// time.
abstract interface class Connection {
  /// Can be listened to only once. Messages that already arrived may still
  /// come after [done].
  Stream<Uint8List> get messages;

  /// Completes once the message is sent, not once the other device has it.
  /// Fails with `ConnectionClosedException` when the connection is closed or
  /// breaks, and with [ArgumentError] when the message is longer than
  /// `Transport.maxMessageSize`.
  Future<void> send(Uint8List message);

  /// Closes both ends. Messages still on their way may be lost.
  Future<void> close();

  /// Completes when either side closes the connection or it breaks.
  Future<void> get done;
}
