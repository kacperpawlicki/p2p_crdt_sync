import 'dart:math';
import 'dart:typed_data';

import 'package:p2p_crdt_sync/src/io/storage/saved_document.dart';
import 'package:p2p_crdt_sync/src/io/storage/storage.dart';
import 'package:p2p_crdt_sync/src/io/transport/in_memory_transport.dart';
import 'package:p2p_crdt_sync/src/sync/api/sync_document.dart';
import 'package:p2p_crdt_sync/src/sync/sync_engine.dart';
import 'package:test/test.dart';

import 'helpers/seeds.dart';
import 'helpers/test_engines.dart';

const _documentKey = 'document:shopping';
const _words = ['milk', 'bread', 'eggs'];

/// The disk of a device as one engine sees it. After a crash, writes that
/// have not landed yet never land.
final class CrashableStorage implements Storage {
  final Map<String, Uint8List> _disk;
  final Random _random;
  bool _crashed = false;

  CrashableStorage(this._disk, this._random);

  void crash() {
    _crashed = true;
  }

  @override
  Future<Uint8List?> read(String key) async => _disk[key];

  @override
  Future<void> write(String key, Uint8List bytes) async {
    for (var i = _random.nextInt(3); i > 0; i--) {
      await Future<void>.delayed(Duration.zero);
    }
    if (!_crashed) _disk[key] = bytes;
  }
}

final class Device {
  final String address;
  final Map<String, Uint8List> disk = {};
  final List<Object> errors = [];
  late CrashableStorage storage;
  late SyncEngine engine;
  late SyncDocument document;

  Device(this.address);

  Future<void> start(
    InMemoryNetwork network,
    Random random, {
    required int maxConnections,
  }) async {
    storage = CrashableStorage(disk, random);
    engine = await SyncEngine.open(
      storage,
      batchDelay: Duration.zero,
      retryDelay: Duration.zero,
    );
    engine.errors.listen((error) => errors.add(error));
    document = await engine.openDocument('shopping');
    await engine.start(
      InMemoryTransport(
        network,
        address: address,
        maxConnections: maxConnections,
      ),
      group: testGroup,
      deviceName: address,
    );
  }

  /// Changes the document the way a user of an app would. Keys come from a few
  /// words, so that devices often change the same item, and values are
  /// varied, so that every change leaves a trace.
  void change(Random random) {
    final word = _words[random.nextInt(_words.length)];
    final text = '$word ${random.nextInt(1000)}';
    switch (random.nextInt(6)) {
      case 0:
        document.set<String>('tags').add(text);
      case 1:
        final tags = document.set<String>('tags').values.toList();
        if (tags.isNotEmpty) {
          document
              .set<String>('tags')
              .remove(tags[random.nextInt(tags.length)]);
        }
      case 2:
        document.value<String>('title').write(text);
      case 3:
        document.value<String>('title').clear();
      case 4:
        final field = random.nextBool() ? 'name' : 'note';
        document.records<String>('items').put(word, {field: text});
      default:
        document.records<String>('items').remove(word);
    }
  }

  SavedDocument? get saved {
    final bytes = disk[_documentKey];
    return bytes == null ? null : decodeSavedDocument(bytes);
  }
}

final class Totals {
  int restarts = 0;
  int crashes = 0;
}

bool sameSavedStates(List<Device> devices) {
  final first = devices.first.saved?.state;
  for (final device in devices) {
    if (device.saved?.state != first) return false;
  }
  return true;
}

/// Devices change a shared document, restart, crash and meet over a network
/// that breaks connections and delays messages. In the end they must hold the
/// same document.
Future<void> runCase(Random random, Totals totals) async {
  final network = InMemoryNetwork.unreliable(
    random,
    breakChance: random.nextDouble() * 0.2,
    maxDelay: random.nextInt(6),
  );
  final devices = <Device>[];
  final count = 3 + random.nextInt(2);
  for (var i = 0; i < count; i++) {
    final device = Device('device $i');
    await device.start(network, random, maxConnections: 1 + random.nextInt(3));
    devices.add(device);
  }
  final description =
      '$count devices, break chance ${network.breakChance.toStringAsFixed(2)}, '
      'max delay ${network.maxDelay}';

  final steps = 40 + random.nextInt(41);
  for (var step = 0; step < steps; step++) {
    final device = devices[random.nextInt(devices.length)];
    final maxConnections = 1 + random.nextInt(3);
    switch (random.nextInt(10)) {
      case < 6:
        device.change(random);
        // A little time passes, as between two taps of a user.
        await pumpEventQueue(times: random.nextInt(4));
      case < 7:
        await device.engine.close();
        await device.start(network, random, maxConnections: maxConnections);
        totals.restarts++;
      case < 8:
        device.storage.crash();
        await device.engine.close();
        await device.start(network, random, maxConnections: maxConnections);
        totals.crashes++;
      default:
        await pumpEventQueue(times: random.nextInt(20));
    }
  }

  // Every device restarts on a reliable network where all of them can meet.
  final reliable = InMemoryNetwork();
  for (final device in devices) {
    await device.engine.close();
    await device.start(reliable, random, maxConnections: count);
  }
  for (var round = 0; round < 20 && !sameSavedStates(devices); round++) {
    await pumpEventQueue(times: 50);
  }
  for (final device in devices) {
    await device.engine.close();
  }

  for (final device in devices) {
    expect(
      device.saved?.state,
      devices.first.saved?.state,
      reason: '${device.address}: $description',
    );
    expect(device.errors, isEmpty, reason: '${device.address}: $description');
  }
}

void main() {
  group('Engine convergence', () {
    test('devices converge through engines on an unreliable network', () async {
      final totals = Totals();
      await forAllSeedsAsync(count: 100, (random) => runCase(random, totals));
      expect(totals.restarts, isPositive);
      expect(totals.crashes, isPositive);
    });

    test(
      'devices converge through engines on an unreliable network, many seeds',
      () async {
        final totals = Totals();
        await forAllSeedsAsync(
          count: 1000,
          (random) => runCase(random, totals),
        );
        expect(totals.restarts, isPositive);
        expect(totals.crashes, isPositive);
      },
      tags: 'slow',
      timeout: const Timeout(Duration(minutes: 10)),
    );
  });
}
