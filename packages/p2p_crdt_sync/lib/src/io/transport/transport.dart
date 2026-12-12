import 'connection.dart';
import 'nearby_endpoint.dart';
import 'transport_id.dart';

/// A way to find nearby devices and carry whole messages to them, such as
/// Bluetooth.
abstract interface class Transport {
  /// Starts advertising this device and looking for devices that advertise
  /// the same [advertiseAs]. A transport is started only once.
  Future<void> start({required TransportId advertiseAs});

  /// Devices found nearby. The same device may come more than once.
  Stream<NearbyEndpoint> get nearby;

  /// Fails with `ConnectionFailedException` when the device is no longer
  /// nearby or either side has too many connections.
  Future<Connection> connect(NearbyEndpoint endpoint);

  /// Connections opened by other devices.
  Stream<Connection> get incoming;

  /// The longest message, in bytes, that `Connection.send` accepts.
  int get maxMessageSize;

  /// Closes every connection and ends [nearby] and [incoming] for good.
  Future<void> stop();
}
