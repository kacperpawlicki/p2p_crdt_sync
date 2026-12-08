import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/io/storage/storage.dart';

/// Like a file, it takes a few turns of the event loop to write, so other
/// work can happen while it saves.
final class SlowStorage implements Storage {
  final Random _random;
  final Map<String, Uint8List> _saved = {};

  SlowStorage(this._random);

  @override
  Future<Uint8List?> read(String key) async => _saved[key];

  @override
  Future<void> write(String key, Uint8List bytes) async {
    for (var i = 1 + _random.nextInt(3); i > 0; i--) {
      await Future<void>.delayed(Duration.zero);
    }
    _saved[key] = bytes;
  }
}
