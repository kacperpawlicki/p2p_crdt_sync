import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

import 'ble_connection.dart';
import 'characteristics.dart';
import 'error_text.dart';
import 'operation_queue.dart';
import 'permission.dart';

/// Advertises this device and accepts connections from devices that found it.
final class PeripheralRole {
  /// The device that connected pings more often, so a connection silent for
  /// longer is gone, even if the phone did not report it.
  static const _maxSilence = Duration(seconds: 15);

  final UUID _serviceId;
  final void Function(BleConnection connection) _onConnection;
  final void Function(String message) _log;
  final _manager = PeripheralManager();
  final Map<UUID, BleConnection> _connections = {};
  final List<StreamSubscription<Object>> _subscriptions = [];
  Timer? _silenceCheck;

  final _inbox = GATTCharacteristic.mutable(
    uuid: inboxId,
    properties: [
      GATTCharacteristicProperty.write,
      GATTCharacteristicProperty.writeWithoutResponse,
    ],
    permissions: [GATTCharacteristicPermission.write],
    descriptors: [],
  );
  final _outbox = GATTCharacteristic.mutable(
    uuid: outboxId,
    properties: [GATTCharacteristicProperty.notify],
    permissions: [GATTCharacteristicPermission.read],
    descriptors: [],
  );

  PeripheralRole(this._serviceId, this._onConnection, this._log);

  Future<void> start() async {
    await askForPermission(_manager);
    if (Platform.isAndroid) {
      // iOS does not tell when a device that connected here leaves.
      _subscriptions.add(
        _manager.connectionStateChanged.listen((event) {
          if (event.state == ConnectionState.disconnected) {
            _lose(event.central);
          }
        }),
      );
    }
    _subscriptions.addAll([
      _manager.characteristicNotifyStateChanged.listen((event) {
        // Subscribing is the last step of connecting.
        if (event.state) {
          _accept(event.central);
        } else {
          _lose(event.central);
        }
      }),
      _manager.characteristicWriteRequested.listen(_receive),
      _manager.stateChanged.listen((event) => _stateChanged(event.state)),
    ]);
    _silenceCheck = Timer.periodic(_maxSilence ~/ 3, (_) => _closeSilent());
    await _stateChanged(_manager.state);
  }

  Future<void> stop() async {
    _silenceCheck?.cancel();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    try {
      await _manager.stopAdvertising();
      await _manager.removeAllServices();
    } catch (error) {
      _log('Stopping advertising failed: ${describeError(error)}');
    }
  }

  Future<void> _stateChanged(BluetoothLowEnergyState state) async {
    _log('Bluetooth for advertising: ${state.name}');
    if (state == BluetoothLowEnergyState.poweredOn) {
      await _advertise();
    } else {
      for (final connection in _connections.values) {
        connection.linkLost();
      }
    }
  }

  Future<void> _advertise() async {
    try {
      await _manager.removeAllServices();
      await _manager.addService(
        GATTService(
          uuid: _serviceId,
          isPrimary: true,
          includedServices: [],
          characteristics: [_inbox, _outbox],
        ),
      );
      await _manager.startAdvertising(
        Advertisement(serviceUUIDs: [_serviceId]),
      );
      _log('Advertising');
    } catch (error) {
      _log('Advertising failed: ${describeError(error)}');
    }
  }

  void _accept(Central central) {
    _log('${central.uuid} connected to this device');
    final connection = BleConnection(
      _PeripheralLink(_manager, central, _outbox),
      _log,
    );
    _connections[central.uuid] = connection;
    _onConnection(connection);
  }

  void _lose(Central central) {
    final connection = _connections.remove(central.uuid);
    if (connection == null) return;
    _log('${central.uuid} left');
    connection.linkLost();
  }

  Future<void> _receive(GATTCharacteristicWriteRequestedEventArgs event) async {
    final connection = _connections[event.central.uuid];
    try {
      if (connection == null || connection.isClosed) {
        // The other device still thinks it is connected, and the error tells
        // it that it is not.
        await _manager.respondWriteRequestWithError(
          event.request,
          error: GATTError.unlikelyError,
        );
      } else {
        connection.receive(event.request.value);
        await _manager.respondWriteRequest(event.request);
      }
    } catch (error) {
      _log('Answering a frame failed: ${describeError(error)}');
    }
  }

  void _closeSilent() {
    final now = DateTime.now();
    for (final MapEntry(key: central, value: connection)
        in _connections.entries) {
      if (!connection.isClosed &&
          now.difference(connection.lastHeard) > _maxSilence) {
        _log('$central went silent');
        unawaited(connection.close());
      }
    }
  }
}

final class _PeripheralLink implements BleLink {
  final PeripheralManager _manager;
  final Central _central;
  final GATTCharacteristic _outbox;
  final _queue = OperationQueue();

  _PeripheralLink(this._manager, this._central, this._outbox);

  @override
  Future<int> maxFrameLength() => _manager.getMaximumNotifyLength(_central);

  @override
  Future<void> send(Uint8List frame) => _queue.run(
    () => _manager.notifyCharacteristic(_central, _outbox, value: frame),
  );

  @override
  Future<void> disconnect() => _queue.run(() => _manager.disconnect(_central));
}
