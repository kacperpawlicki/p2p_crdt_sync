import 'dart:io';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/io/storage/in_memory_storage.dart';
import 'package:p2p_crdt_sync/src/io/storage/storage.dart';

/// Fails to read and write the keys in [failingKeys].
final class FailingStorage implements Storage {
  final _inner = InMemoryStorage();
  final Set<String> failingKeys = {};

  @override
  Future<Uint8List?> read(String key) {
    _failIfNeeded(key);
    return _inner.read(key);
  }

  @override
  Future<void> write(String key, Uint8List bytes) {
    _failIfNeeded(key);
    return _inner.write(key, bytes);
  }

  void _failIfNeeded(String key) {
    if (failingKeys.contains(key)) {
      throw const FileSystemException('Disk failure');
    }
  }
}
