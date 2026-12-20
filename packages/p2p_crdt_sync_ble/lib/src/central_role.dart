import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';
import 'package:p2p_crdt_sync/p2p_crdt_sync.dart';

import 'ble_connection.dart';
import 'characteristics.dart';
import 'error_text.dart';
import 'operation_queue.dart';
import 'permission.dart';

/// Looks for devices that advertise the same service and connects to them.
final class CentralRole {
  static const _largestMtu = 517;
  static const _pingEvery = Duration(seconds: 5);

  final UUID _serviceId;
  final void Function(NearbyEndpoint endpoint) _onFound;
  final void Function(String message) _log;
  final _manager = CentralManager();
  final Map<String, Peripheral> _found = {};
  final Map<UUID, BleConnection> _connections = {};
  final List<StreamSubscription<Object>> _subscriptions = [];

  CentralRole(this._serviceId, this._onFound, this._log);

  Future<void> start() async {
    await askForPermission(_manager);
    _subscriptions.addAll([
      _manager.discovered.listen((event) => _find(event.peripheral)),
      _manager.connectionStateChanged.listen((event) {
        if (event.state == ConnectionState.disconnected) {
          _lose(event.peripheral);
        }
      }),
      _manager.characteristicNotified.listen((event) {
        _connections[event.peripheral.uuid]?.receive(event.value);
      }),
      _manager.stateChanged.listen((event) => _stateChanged(event.state)),
    ]);
    await _stateChanged(_manager.state);
  }

  Future<void> stop() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    try {
      await _manager.stopDiscovery();
    } catch (error) {
      _log('Stopping the scan failed: ${describeError(error)}');
    }
  }

  Future<BleConnection> connect(NearbyEndpoint endpoint) async {
    final peripheral = _found[endpoint.id];
    if (peripheral == null) {
      throw ConnectionFailedException('$endpoint is not nearby');
    }
    final queue = OperationQueue();
    try {
      return await _open(peripheral, queue);
    } catch (error) {
      _log('Connecting to $endpoint failed: ${describeError(error)}');
      queue.run(() => _manager.disconnect(peripheral)).ignore();
      throw ConnectionFailedException(describeError(error));
    }
  }

  Future<BleConnection> _open(
    Peripheral peripheral,
    OperationQueue queue,
  ) async {
    _log('Connecting to ${peripheral.uuid}');
    await queue.run(() => _manager.connect(peripheral));
    if (Platform.isAndroid) {
      // iOS chooses the packet size by itself.
      final mtu = await queue.run(
        () => _manager.requestMTU(peripheral, mtu: _largestMtu),
      );
      _log('Connected, MTU $mtu');
    }
    final services = await queue.run(() => _manager.discoverGATT(peripheral));
    _log('Found ${services.length} services');
    final service = services
        .where((service) => service.uuid == _serviceId)
        .firstOrNull;
    if (service == null) {
      throw StateError('The app on the other device is not ready');
    }
    final characteristics = service.characteristics;
    final inbox = characteristics.firstWhere((each) => each.uuid == inboxId);
    final outbox = characteristics.firstWhere((each) => each.uuid == outboxId);

    // Frames may come as soon as this device subscribes.
    final connection = BleConnection(
      _CentralLink(_manager, peripheral, inbox, queue),
      _log,
    );
    _connections[peripheral.uuid] = connection;
    await queue.run(
      () => _manager.setCharacteristicNotifyState(
        peripheral,
        outbox,
        state: true,
      ),
    );
    _log('Connection to ${peripheral.uuid} is ready');
    final pings = Timer.periodic(_pingEvery, (_) => connection.ping());
    unawaited(connection.done.then((_) => pings.cancel()));
    return connection;
  }

  Future<void> _stateChanged(BluetoothLowEnergyState state) async {
    _log('Bluetooth for scanning: ${state.name}');
    if (state == BluetoothLowEnergyState.poweredOn) {
      await _scan();
    } else {
      for (final connection in _connections.values) {
        connection.linkLost();
      }
    }
  }

  Future<void> _scan() async {
    try {
      await _manager.startDiscovery(serviceUUIDs: [_serviceId]);
      _log('Scanning');
    } catch (error) {
      _log('Scanning failed: ${describeError(error)}');
    }
  }

  void _find(Peripheral peripheral) {
    final id = peripheral.uuid.toString();
    if (!_found.containsKey(id)) _log('Found $id');
    _found[id] = peripheral;
    _onFound(NearbyEndpoint(id));
  }

  void _lose(Peripheral peripheral) {
    final connection = _connections.remove(peripheral.uuid);
    if (connection == null) return;
    _log('Disconnected from ${peripheral.uuid}');
    connection.linkLost();
  }
}

final class _CentralLink implements BleLink {
  static const _confirmedEvery = 16;

  final CentralManager _manager;
  final Peripheral _peripheral;
  final GATTCharacteristic _inbox;
  final OperationQueue _queue;
  int _sent = 0;

  _CentralLink(this._manager, this._peripheral, this._inbox, this._queue);

  @override
  Future<int> maxFrameLength() => _manager.getMaximumWriteLength(
    _peripheral,
    type: GATTCharacteristicWriteType.withoutResponse,
  );

  @override
  Future<void> send(Uint8List frame) {
    _sent++;
    // Unconfirmed writes are faster, but iOS drops them when too many wait.
    // Waiting for a confirmation lets the earlier ones leave. An empty frame
    // is a ping, which is there to get the confirmation.
    final type = frame.isEmpty || _sent % _confirmedEvery == 0
        ? GATTCharacteristicWriteType.withResponse
        : GATTCharacteristicWriteType.withoutResponse;
    return _queue.run(
      () => _manager.writeCharacteristic(
        _peripheral,
        _inbox,
        value: frame,
        type: type,
      ),
    );
  }

  @override
  Future<void> disconnect() =>
      _queue.run(() => _manager.disconnect(_peripheral));
}
