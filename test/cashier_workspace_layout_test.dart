import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/cashier_workspace_layout.dart';

void main() {
  testWidgets('compact payment navigation reveals the lazy ticket pane', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final key = GlobalKey<CashierWorkspaceLayoutState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CashierWorkspaceLayout(
            key: key,
            children: const [
              Text('catalog-content'),
              Divider(key: ValueKey('pos_draft_divider')),
              Text('ticket-content'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('catalog-content'), findsOneWidget);
    expect(find.text('ticket-content'), findsNothing);

    final switching = key.currentState!.showTicket();
    await tester.pumpAndSettle();
    await switching;

    expect(find.text('ticket-content'), findsOneWidget);
  });

  testWidgets('restored draft opens directly on the current ticket pane', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CashierWorkspaceLayout(
            initialIndex: 1,
            children: const [
              Text('catalog-content'),
              Divider(key: ValueKey('pos_draft_divider')),
              Text('ticket-content'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ticket-content'), findsOneWidget);
    expect(find.text('catalog-content'), findsNothing);
  });
}
