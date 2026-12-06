import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'storage.dart';

/// A [Storage] with one file per key in an existing [directory].
final class FileStorage implements Storage {
  final Directory directory;

  FileStorage(this.directory);

  @override
  Future<Uint8List?> read(String key) async {
    final file = _fileOf(key);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<void> write(String key, Uint8List bytes) async {
    final file = _fileOf(key);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    // Renaming swaps the files at once, so a crash leaves the old or the new
    // bytes, never a mix.
    await temporary.rename(file.path);
  }

  // A key may hold characters that file names do not allow, so the file is
  // named with the key in hexadecimal.
  File _fileOf(String key) {
    final name = StringBuffer();
    for (final byte in utf8.encode(key)) {
      name.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return File('${directory.path}/$name');
  }
}
