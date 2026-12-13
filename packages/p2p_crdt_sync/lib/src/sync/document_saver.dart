import 'dart:typed_data';

import '../data/document/document.dart';
import '../data/document/document_state.dart';
import '../io/storage/saved_document.dart';
import '../io/storage/storage.dart';

/// Saves one document under its key in a [Storage], one write at a time.
/// Two writes of the same key at once could mix their bytes.
final class DocumentSaver {
  final Storage _storage;
  final String _key;
  Future<void> _lastWrite = Future.value();
  DocumentState? _lastSavedState;

  DocumentSaver(this._storage, this._key);

  /// Saves the state that [document] has at the moment of the call, unless it
  /// is already saved. Completes when the state is written.
  Future<void> save(Document document) {
    final state = document.state;
    if (identical(state, _lastSavedState)) return _lastWrite;
    _lastSavedState = state;
    final bytes = encodeSavedDocument(
      SavedDocument(state, document.clockState),
    );
    _lastWrite = _writeAfter(_lastWrite, bytes);
    return _lastWrite;
  }

  Future<void> _writeAfter(Future<void> previous, Uint8List bytes) async {
    try {
      await previous;
    } catch (_) {}
    try {
      await _storage.write(_key, bytes);
    } catch (_) {
      _lastSavedState = null;
      rethrow;
    }
  }
}
