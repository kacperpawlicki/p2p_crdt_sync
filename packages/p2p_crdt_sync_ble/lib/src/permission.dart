import 'dart:io';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

/// Asks the user to allow Bluetooth if needed. On iOS the system asks by
/// itself.
Future<void> askForPermission(BluetoothLowEnergyManager manager) async {
  if (!Platform.isAndroid) return;
  // The manager starts in the background and forgets a request made before
  // it reports its first state.
  if (manager.state == BluetoothLowEnergyState.unknown) {
    await manager.stateChanged.first;
  }
  if (manager.state == BluetoothLowEnergyState.unauthorized) {
    await manager.authorize();
  }
}
