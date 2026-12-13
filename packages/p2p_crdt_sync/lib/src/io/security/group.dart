import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';

import '../transport/transport_id.dart';

/// Devices that sync with each other because they share a secret key.
final class Group {
  static const _version = 1;
  static const _idLength = 16;
  static const _keyLength = 32;

  final Uint8List _id;
  final Uint8List key;
  final TransportId transportId;

  Group._(this._id, this.key) : transportId = _transportIdOf(key);

  factory Group.create() {
    final random = Random.secure();
    return Group._(
      _randomBytes(random, _idLength),
      _randomBytes(random, _keyLength),
    );
  }

  /// Fails with a [FormatException] when [inviteCode] is not one.
  factory Group.join(String inviteCode) {
    final Uint8List bytes;
    try {
      bytes = base64Url.decode(base64Url.normalize(inviteCode));
    } on FormatException {
      throw const FormatException('Not an invite code');
    }
    if (bytes.length != 1 + _idLength + _keyLength || bytes[0] != _version) {
      throw const FormatException('Not an invite code');
    }
    return Group._(
      bytes.sublist(1, 1 + _idLength),
      bytes.sublist(1 + _idLength),
    );
  }

  String get id => _hex(_id);

  String get inviteCode {
    final bytes = BytesBuilder()
      ..addByte(_version)
      ..add(_id)
      ..add(key);
    return base64Url.encode(bytes.takeBytes()).replaceAll('=', '');
  }
}

Uint8List _randomBytes(Random random, int length) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = random.nextInt(256);
  }
  return bytes;
}

// A one-way hash, so the advertised id tells nothing about the key.
TransportId _transportIdOf(Uint8List key) {
  final input = [...utf8.encode('p2p_crdt_sync transport id'), ...key];
  final hash = const DartSha256().hashSync(input).bytes;
  final hex = _hex(hash.sublist(0, 16));
  return TransportId(
    '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
    '${hex.substring(16, 20)}-${hex.substring(20)}',
  );
}

String _hex(List<int> bytes) {
  final hex = StringBuffer();
  for (final byte in bytes) {
    hex.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return hex.toString();
}
