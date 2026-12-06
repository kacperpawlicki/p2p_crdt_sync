import 'dart:typed_data';

/// Keeps bytes under keys between runs of the app.
abstract interface class Storage {
  Future<Uint8List?> read(String key);

  /// Saves all of [bytes]. If the app stops while saving, the previous bytes
  /// stay.
  Future<void> write(String key, Uint8List bytes);
}
