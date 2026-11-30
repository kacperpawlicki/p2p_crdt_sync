import 'dart:typed_data';

/// A link to one nearby device.
abstract interface class Connection {
  Stream<Uint8List> get messages;

  Future<void> send(Uint8List message);

  Future<void> close();

  Future<void> get done;
}
