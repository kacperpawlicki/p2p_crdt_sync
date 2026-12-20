import 'dart:async';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/p2p_crdt_sync.dart';

import 'error_text.dart';
import 'message_framer.dart';

/// Carries frames to one device. A device that connected to another sends
/// them in a different way than the one that accepted the connection.
abstract interface class BleLink {
  Future<int> maxFrameLength();

  Future<void> send(Uint8List frame);

  Future<void> disconnect();
}

final class BleConnection implements Connection {
  static const maxMessageSize = 1024 * 1024;

  final BleLink _link;
  final void Function(String message) _log;
  final _framer = MessageFramer();
  final _messages = StreamController<Uint8List>();
  final _done = Completer<void>();
  Future<void> _sending = Future.value();
  DateTime _lastHeard = DateTime.now();

  BleConnection(this._link, this._log);

  bool get isClosed => _done.isCompleted;

  /// When the other device sent the last frame.
  DateTime get lastHeard => _lastHeard;

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> send(Uint8List message) {
    // Frames of two messages must not mix.
    final sending = _sending.then((_) => _sendFrames(message));
    _sending = sending.then((_) {}, onError: (_) {});
    return sending;
  }

  void receive(Uint8List frame) {
    if (isClosed) return;
    _lastHeard = DateTime.now();
    // An empty frame only shows that the other device is still there.
    if (frame.isEmpty) return;
    try {
      final message = _framer.join(frame);
      if (message != null) _messages.add(message);
    } on FormatException catch (error) {
      _log('Closing a connection: ${error.message}');
      unawaited(close());
    }
  }

  /// Closes the connection when the other device does not confirm an empty
  /// frame, because it left or forgot this connection.
  Future<void> ping() async {
    if (isClosed) return;
    try {
      await _link.send(Uint8List(0));
    } catch (error) {
      _log('No answer from the other device: ${describeError(error)}');
      await close();
    }
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    linkLost();
    try {
      await _link.disconnect();
    } catch (error) {
      _log('Disconnecting failed: ${describeError(error)}');
    }
  }

  /// The devices are no longer connected, so there is nothing to disconnect.
  void linkLost() {
    if (isClosed) return;
    _done.complete();
    unawaited(_messages.close());
  }

  Future<void> _sendFrames(Uint8List message) async {
    if (message.length > maxMessageSize) {
      throw ArgumentError('Longer than $maxMessageSize bytes', 'message');
    }
    if (isClosed) throw const ConnectionClosedException();
    try {
      final frames = _framer.split(message, await _link.maxFrameLength());
      for (final frame in frames) {
        if (isClosed) throw const ConnectionClosedException();
        await _link.send(frame);
      }
    } on ConnectionClosedException {
      rethrow;
    } catch (error) {
      _log('Sending failed: ${describeError(error)}');
      await close();
      throw const ConnectionClosedException();
    }
  }
}
