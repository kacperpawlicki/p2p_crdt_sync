import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../transport/connection.dart';
import '../transport/connection_closed_exception.dart';
import 'group.dart';
import 'random_bytes.dart';

/// A [Connection] that only devices of one [Group] can use: every message is
/// encrypted with keys made from the group key.
final class SecureChannel implements Connection {
  /// How many bytes encryption adds to a message.
  static const overhead = 16;

  static const _version = 1;
  static const _randomLength = 32;
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 64);

  final Connection _inner;
  final Uint8List _groupKey;
  final Uint8List _ownRandom = secureRandomBytes(_randomLength);
  final _keysReady = Completer<void>();
  final _messages = StreamController<Uint8List>();
  late SecretKey _sendKey;
  late SecretKey _receiveKey;
  int _sent = 0;
  int _received = 0;
  bool _failed = false;
  Future<void> _sending = Future.value();
  Future<void> _receiving = Future.value();

  SecureChannel._(this._inner, Group group) : _groupKey = group.key {
    _keysReady.future.ignore();
    _inner.messages.listen(
      (message) => _inOrder(() => _receive(message)),
      onDone: () => _inOrder(_end),
    );
  }

  static Future<SecureChannel> open(Connection connection, Group group) async {
    final channel = SecureChannel._(connection, group);
    final hello = BytesBuilder()
      ..addByte(_version)
      ..add(channel._ownRandom);
    await connection.send(hello.takeBytes());
    await channel._keysReady.future;
    return channel;
  }

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  Future<void> get done => _inner.done;

  @override
  Future<void> send(Uint8List message) {
    final sending = _sending.then((_) => _encryptAndSend(message));
    _sending = sending.catchError((Object _) {});
    return sending;
  }

  @override
  Future<void> close() => _inner.close();

  void _inOrder(Future<void> Function() step) {
    _receiving = _receiving.then((_) => step());
  }

  Future<void> _receive(Uint8List message) async {
    if (_failed) return;
    try {
      if (_keysReady.isCompleted) {
        _messages.add(await _decrypt(message));
      } else {
        await _makeKeys(message);
        _keysReady.complete();
      }
    } catch (_) {
      _failed = true;
      await _inner.close();
    }
  }

  Future<void> _end() async {
    if (!_keysReady.isCompleted) {
      _keysReady.completeError(const ConnectionClosedException());
    }
    await _messages.close();
  }

  Future<void> _makeKeys(Uint8List message) async {
    if (message.length != 1 + _randomLength || message[0] != _version) {
      throw const FormatException('Not a secure channel');
    }
    final peerRandom = message.sublist(1);
    final order = _compare(_ownRandom, peerRandom);
    if (order == 0) throw const FormatException('Own random number came back');

    final low = order < 0 ? _ownRandom : peerRandom;
    final high = order < 0 ? peerRandom : _ownRandom;
    final keys = await _hkdf.deriveKey(
      secretKey: SecretKey(_groupKey),
      nonce: [...low, ...high],
      info: utf8.encode('p2p_crdt_sync channel'),
    );
    // One key per direction, so counting from zero never reuses a nonce.
    final lowKey = SecretKey(keys.bytes.sublist(0, 32));
    final highKey = SecretKey(keys.bytes.sublist(32));
    _sendKey = order < 0 ? lowKey : highKey;
    _receiveKey = order < 0 ? highKey : lowKey;
  }

  Future<void> _encryptAndSend(Uint8List message) async {
    final box = await _aes.encrypt(
      message,
      secretKey: _sendKey,
      nonce: _nonce(_sent),
    );
    final bytes = BytesBuilder()
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    await _inner.send(bytes.takeBytes());
    // Counted only once sent, so a rejected message leaves no gap.
    _sent++;
  }

  Future<Uint8List> _decrypt(Uint8List message) async {
    if (message.length < overhead) {
      throw const FormatException('Too short');
    }
    final split = message.length - overhead;
    final box = SecretBox(
      message.sublist(0, split),
      nonce: _nonce(_received),
      mac: Mac(message.sublist(split)),
    );
    final clearText = await _aes.decrypt(box, secretKey: _receiveKey);
    _received++;
    return Uint8List.fromList(clearText);
  }

  // Not sent: both sides count, since a connection keeps the order.
  static Uint8List _nonce(int counter) {
    final nonce = ByteData(12)..setUint64(4, counter);
    return nonce.buffer.asUint8List();
  }

  static int _compare(Uint8List a, Uint8List b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return a[i].compareTo(b[i]);
    }
    return 0;
  }
}
