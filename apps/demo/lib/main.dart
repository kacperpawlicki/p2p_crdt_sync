import 'package:flutter/material.dart';

import 'diagnostics_screen.dart';

void main() {
  runApp(const DemoApp());
}

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'p2p_crdt_sync demo',
      home: DiagnosticsScreen(),
    );
  }
}
