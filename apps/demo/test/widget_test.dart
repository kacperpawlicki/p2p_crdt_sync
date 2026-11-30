import 'package:flutter_test/flutter_test.dart';
import 'package:p2p_crdt_sync_demo/main.dart';

void main() {
  testWidgets('shows the app title', (tester) async {
    await tester.pumpWidget(const DemoApp());

    expect(find.text(DemoApp.title), findsOneWidget);
  });
}
