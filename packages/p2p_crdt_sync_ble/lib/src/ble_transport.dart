import 'dart:async';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';
import 'package:p2p_crdt_sync/p2p_crdt_sync.dart';

import 'ble_connection.dart';
import 'central_role.dart';
import 'peripheral_role.dart';

/// Connects nearby phones over Bluetooth Low Energy. Each phone advertises
/// itself and looks for others at the same time.
final class BleTransport implements Transport {
  static const defaultMaxConnections = 4;

  final int maxConnections;
  final void Function(String message)? _onLog;
  final _nearby = StreamController<NearbyEndpoint>();
  final _incoming = StreamController<Connection>();
  final List<BleConnection> _connections = [];
  PeripheralRole? _peripheral;
  CentralRole? _central;

  /// [onLog] gets a line about every step, to find out what went wrong on a
  /// phone.
  BleTransport({
    this.maxConnections = defaultMaxConnections,
    void Function(String message)? onLog,
  }) : _onLog = onLog;

  @override
  int get maxMessageSize => BleConnection.maxMessageSize;

  @override
  Stream<NearbyEndpoint> get nearby => _nearby.stream;

  @override
  Stream<Connection> get incoming => _incoming.stream;

  bool get _hasFreeConnection {
    _connections.removeWhere((connection) => connection.isClosed);
    return _connections.length < maxConnections;
  }

  @override
  Future<void> start({required TransportId advertiseAs}) async {
    if (_central != null) {
      throw StateError('A transport can be started only once');
    }
    final serviceId = UUID.fromString(advertiseAs.value);
    final peripheral = PeripheralRole(serviceId, _accept, _log);
    final central = CentralRole(serviceId, _nearby.add, _log);
    _peripheral = peripheral;
    _central = central;
    // Not at once: Android asks for one permission at a time.
    await peripheral.start();
    await central.start();
  }

  @override
  Future<Connection> connect(NearbyEndpoint endpoint) async {
    if (!_hasFreeConnection) {
      throw const ConnectionFailedException('Connection limit reached');
    }
    final connection = await _central!.connect(endpoint);
    _connections.add(connection);
    return connection;
  }

  @override
  Future<void> stop() async {
    for (final connection in _connections) {
      await connection.close();
    }
    await _central?.stop();
    await _peripheral?.stop();
    unawaited(_nearby.close());
    unawaited(_incoming.close());
  }

  void _accept(BleConnection connection) {
    if (!_hasFreeConnection) {
      _log('Connection limit reached');
      unawaited(connection.close());
      return;
    }
    _connections.add(connection);
    _incoming.add(connection);
  }

  void _log(String message) => _onLog?.call(message);
}
