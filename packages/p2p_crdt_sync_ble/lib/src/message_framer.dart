import 'dart:math';
import 'dart:typed_data';

/// Cuts messages into frames that fit in one Bluetooth packet and puts
/// received frames back together. The first byte of a frame holds its number
/// and tells whether it ends the message.
final class MessageFramer {
  static const _headerLength = 1;
  static const _lastFrameFlag = 0x80;
  static const _numberCount = 0x80;

  final _received = BytesBuilder();
  int _nextSent = 0;
  int _nextReceived = 0;

  List<Uint8List> split(Uint8List message, int maxFrameLength) {
    final frames = <Uint8List>[];
    final maxContent = maxFrameLength - _headerLength;
    var start = 0;
    do {
      final end = min(start + maxContent, message.length);
      final isLast = end == message.length;
      final frame = BytesBuilder()
        ..addByte(isLast ? _nextSent | _lastFrameFlag : _nextSent)
        ..add(Uint8List.sublistView(message, start, end));
      frames.add(frame.takeBytes());
      _nextSent = (_nextSent + 1) % _numberCount;
      start = end;
    } while (start < message.length);
    return frames;
  }

  /// Returns the message when [frame] ends it, and `null` before that. Fails
  /// with a [FormatException] when a frame was lost on the way.
  Uint8List? join(Uint8List frame) {
    if (frame.isEmpty) throw const FormatException('Empty frame');
    final header = frame.first;
    if (header % _numberCount != _nextReceived) {
      throw const FormatException('A frame is missing');
    }
    _nextReceived = (_nextReceived + 1) % _numberCount;
    _received.add(Uint8List.sublistView(frame, _headerLength));
    final isLast = header & _lastFrameFlag != 0;
    return isLast ? _received.takeBytes() : null;
  }
}
