import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/owner_what_if.dart';

void main() {
  test(
    'scenario math uses explicit assumptions and rejects unconfirmed data',
    () {
      expect(
        ownerWhatIfProfit(
          confirmedProfit: 321.75,
          recordedRevenue: 1000,
          salesChangePercent: 20,
          variableCostPercent: 20,
        ),
        481.75,
      );
      expect(
        ownerWhatIfProfit(
          confirmedProfit: null,
          recordedRevenue: 1000,
          salesChangePercent: 20,
          variableCostPercent: 20,
        ),
        isNull,
      );
      expect(
        ownerWhatIfProfit(
          confirmedProfit: 100,
          recordedRevenue: 1000,
          salesChangePercent: 501,
          variableCostPercent: 20,
        ),
        isNull,
      );
      expect(
        ownerWhatIfProfit(
          confirmedProfit: double.maxFinite,
          recordedRevenue: double.maxFinite,
          salesChangePercent: 500,
          variableCostPercent: 0,
        ),
        isNull,
      );
    },
  );

  test('expanded scenarios include price, discount, hiring, materials and a hypothetical branch', () {
    final result = ownerWhatIfExpandedProfit(
      confirmedProfit: 1000,
      recordedRevenue: 5000,
      assumptions: const OwnerWhatIfAssumptions(
        salesVolumeChangePercent: 10,
        priceChangePercent: 5,
        additionalDiscountPercent: 3,
        variableCostPercent: 40,
        hiringCost: 200,
        materialCost: 50,
        additionalFixedCost: 80,
        newBranchRevenue: 1000,
        newBranchFixedCost: 250,
      ),
    );
    expect(result, closeTo(1381.05, .01));
    expect(
      ownerWhatIfExpandedProfit(
        confirmedProfit: 1000,
        recordedRevenue: 5000,
        assumptions: const OwnerWhatIfAssumptions(
          salesVolumeChangePercent: 0,
          priceChangePercent: 0,
          additionalDiscountPercent: 0,
          variableCostPercent: 40,
          hiringCost: -1,
        ),
      ),
      isNull,
    );
  });

  testWidgets('owner can see scenario only after choosing both assumptions', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: OwnerWhatIfPanel(
            arabic: false,
            facts: [
              {'id': 'confirmed_profit_basis_revenue', 'value': 1000.0},
              {'id': 'confirmed_net_profit', 'value': 321.75},
            ],
          ),
        ),
      ),
    );
    expect(
      find.text(
        'Select all four percentage assumptions to calculate the scenario.',
      ),
      findsOneWidget,
    );
    final sales = tester.widget<DropdownButtonFormField<double>>(
      find.byKey(const ValueKey('owner-what-if-sales-change')),
    );
    sales.onChanged!(20);
    await tester.pumpAndSettle();
    final costs = tester.widget<DropdownButtonFormField<double>>(
      find.byKey(const ValueKey('owner-what-if-variable-cost')),
    );
    costs.onChanged!(20);
    await tester.pumpAndSettle();
    final price = tester.widget<DropdownButtonFormField<double>>(
      find.byKey(const ValueKey('owner-what-if-price-change')),
    );
    price.onChanged!(0);
    await tester.pumpAndSettle();
    final discount = tester.widget<DropdownButtonFormField<double>>(
      find.byKey(const ValueKey('owner-what-if-discount-change')),
    );
    discount.onChanged!(0);
    await tester.pumpAndSettle();
    expect(find.textContaining('481.75 EGP'), findsOneWidget);
    expect(find.textContaining('not a forecast'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
