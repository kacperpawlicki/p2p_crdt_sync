import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:p2p_crdt_sync/p2p_crdt_sync.dart';
import 'package:p2p_crdt_sync_ble/p2p_crdt_sync_ble.dart';

/// Every phone with this app is in the same group, so no code has to be
/// passed between them.
const _inviteCode =
    'AW5eNAhFnfrpoo_cdJ-5rmGFtFXLif5PTs-uAHdXOttu5wj_ClJjpuPeLY9aHw6HXQ';

/// A shared list and a log of every step of syncing it.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  final _deviceName = 'phone ${100 + Random().nextInt(900)}';
  final List<String> _log = [];
  SyncEngine? _engine;
  SyncDocument? _document;

  SyncRecords<String>? get _items => _document?.records<String>('items');

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    unawaited(_engine?.close());
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final directory = Directory('${Directory.systemTemp.path}/p2p_crdt_sync');
      await directory.create(recursive: true);
      final engine = await SyncEngine.open(FileStorage(directory));
      _engine = engine;
      engine.errors.listen((error) => _addLog('Error: $error'));
      engine.peersChanged.listen((_) {
        _addLog('Nearby: ${engine.nearbyPeers.join(', ')}');
      });
      final document = await engine.openDocument('list');
      _document = document;
      var count = _items!.keys.length;
      _addLog('Opened a list of $count items');
      document.changes.listen((_) {
        final newCount = _items!.keys.length;
        if (newCount != count) _addLog('The list has $newCount items');
        count = newCount;
        if (mounted) setState(() {});
      });
      await engine.start(
        BleTransport(onLog: _addLog),
        group: Group.join(_inviteCode),
        deviceName: _deviceName,
      );
    } catch (error) {
      _addLog('Starting failed: $error');
    }
  }

  void _addLog(String message) {
    final time = DateTime.now().toIso8601String().substring(11, 23);
    debugPrint('$time $message');
    if (mounted) setState(() => _log.add('$time $message'));
  }

  void _addItems(int count) {
    final now = DateTime.now().microsecondsSinceEpoch;
    final first = (_items?.keys.length ?? 0) + 1;
    for (var i = 0; i < count; i++) {
      _items?.put('${now + i}', {
        'name': 'item ${first + i} from $_deviceName',
        'bought': false,
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_deviceName),
        actions: [
          TextButton(onPressed: () => _addItems(1), child: const Text('Add 1')),
          TextButton(
            onPressed: () => _addItems(300),
            child: const Text('Add 300'),
          ),
          IconButton(
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: _log.join('\n'))),
            tooltip: 'Copy the log',
            icon: const Icon(Icons.copy),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('Nearby: ${_engine?.nearbyPeers.join(', ') ?? ''}'),
          ),
          Expanded(child: _buildItems()),
          const Divider(),
          Expanded(child: _buildLog()),
        ],
      ),
    );
  }

  Widget _buildItems() {
    final items = _items;
    if (items == null) return const SizedBox();
    final keys = items.keys.toList()..sort();
    return ListView.builder(
      itemCount: keys.length,
      itemBuilder: (context, index) {
        final key = keys[index];
        final item = items[key]!;
        return CheckboxListTile(
          title: Text('${item['name']}'),
          value: item['bought'] == true,
          onChanged: (bought) => items.put(key, {'bought': bought}),
          secondary: IconButton(
            onPressed: () => items.remove(key),
            tooltip: 'Remove',
            icon: const Icon(Icons.delete),
          ),
        );
      },
    );
  }

  Widget _buildLog() {
    return ListView.builder(
      reverse: true,
      itemCount: _log.length,
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          _log[_log.length - 1 - index],
          style: const TextStyle(fontSize: 11),
        ),
      ),
    );
  }
}
