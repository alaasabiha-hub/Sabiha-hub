import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/qa_pos_simulation.dart';

void main() {
  testWidgets('QA ticket actions are visible, touch-sized and actionable', (
    tester,
  ) async {
    var discount = 0;
    var redemption = 0;
    var customer = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QaPosTicketActions(
            disabled: false,
            arabic: true,
            onDiscount: () => discount++,
            onRedeemPoints: () => redemption++,
            onCustomer: () => customer++,
          ),
        ),
      ),
    );

    for (final key in [
      'cashier_discount_action',
      'cashier_redeem_points_action',
      'cashier_customer_action',
    ]) {
      final finder = find.byKey(ValueKey(key));
      expect(finder, findsOneWidget);
      expect(tester.getSize(finder).height, greaterThanOrEqualTo(48));
    }
    expect(find.text('خصم'), findsOneWidget);
    expect(find.text('استبدال النقاط'), findsOneWidget);
    expect(find.text('العميل'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('cashier_discount_action')));
    await tester.tap(
      find.byKey(const ValueKey('cashier_redeem_points_action')),
    );
    await tester.tap(find.byKey(const ValueKey('cashier_customer_action')));
    expect((discount, redemption, customer), (1, 1, 1));
  });

  testWidgets('QA ticket actions respect the disabled state', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QaPosTicketActions(
            disabled: true,
            arabic: false,
            onDiscount: () {},
            onRedeemPoints: () {},
            onCustomer: () {},
          ),
        ),
      ),
    );
    for (final key in [
      'cashier_discount_action',
      'cashier_redeem_points_action',
      'cashier_customer_action',
    ]) {
      final button = tester.widget<OutlinedButton>(find.byKey(ValueKey(key)));
      expect(button.onPressed, isNull);
    }
  });
}
