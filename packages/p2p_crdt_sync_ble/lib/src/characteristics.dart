import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

// Picked at random once and fixed for good, because every copy of the library
// must use the same ones. Groups differ by the id of the service, not these.

/// The device that connected writes its frames here.
final inboxId = UUID.fromString('a86d557a-be9b-4d8f-aede-8a7dd8f29a2b');

/// The device that accepted the connection sends its frames through here.
final outboxId = UUID.fromString('184f78d9-3b0b-4525-b68b-bd2ada30faf3');
