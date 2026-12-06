import 'dart:typed_data';

import 'storage.dart';

/// A [Storage] for tests that keeps the bytes only in memory.
final class InMemoryStorage implements Storage {
  final Map<String, Uint8List> _saved = {};

  @override
  Future<Uint8List?> read(String key) async => _saved[key];

  @override
  Future<void> write(String key, Uint8List bytes) async {
    _saved[key] = bytes;
  }
}
