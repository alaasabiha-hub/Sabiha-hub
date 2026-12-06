import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/owner_cash_flow_panel.dart';

Map<String, dynamic> forecast({bool deficit = false}) => {
  'branch_id': 'branch-1',
  'scope': 'selected_active_branch',
  'currency': 'EGP',
  'as_of': '2026-11-25',
  'opening_balance': {
    'cash': 500,
    'bank': 700,
    'total': 1200,
    'owner_attested': true,
  },
  'payroll_due_date_unknown_amount': 500,
  'supplier_settlement_reconciliation': {
    'recorded_external_outflow_last_84_days': 50,
    'received_supplier_balance_payment_timing_unknown': 125,
    'cashflow_projection_includes_supplier_settlements': false,
  },
  'history': {'active_collection_weeks': 12, 'payment_event_count': 48},
  'limitations': ['not_a_statement_or_guarantee_of_future_liquidity'],
  'horizons': [7, 30, 90]
      .map(
        (days) => {
          'days': days,
          'expected_invoiced_revenue': 3000 * days / 7,
          'expected_collections_total': 2800 * days / 7,
          'expected_cash_collections': 2100 * days / 7,
          'expected_noncash_collections_timing_unknown': 700 * days / 7,
          'fixed_expense_due_known': days == 7 ? 0 : 450,
          'expected_variable_outflow': 250,
          'opening_liquidity': 1200,
          'projected_known_liquidity': days == 7 ? 2950 : -200,
          'deficit_alert': deficit || days >= 30,
          'approved_payroll_open_due_date_unknown': 500,
          'employee_commission_payment_timing_unknown': 100,
          'operational_commission_payment_status_unknown': 50,
          'purchase_orders_payment_timing_unknown': 300,
          'unpaid_expenses_due_date_unknown_or_after_horizon': 100,
        },
      )
      .toList(),
};

void main() {
  testWidgets(
    'withholds projected liquidity and what-if when forecast is unavailable',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OwnerCashFlowPanel(
              forecast: null,
              arabic: true,
              unavailable: true,
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('cashflow-unavailable')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cashflow-known-liquidity')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'shows 7, 30 and 90-day components, unknown liabilities and possible-deficit alert',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: OwnerCashFlowPanel(
                forecast: forecast(),
                arabic: true,
                unavailable: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('cashflow-horizon-7')), findsOneWidget);
      expect(find.byKey(const ValueKey('cashflow-horizon-30')), findsOneWidget);
      expect(find.byKey(const ValueKey('cashflow-horizon-90')), findsOneWidget);
      expect(find.byKey(const ValueKey('cashflow-revenue')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cashflow-payroll-unknown')),
        findsOneWidget,
      );
      expect(
        find.textContaining('قد تتجاوز الالتزامات المعروفة'),
        findsOneWidget,
      );
      expect(find.textContaining('ليس كشفًا بنكيًا'), findsOneWidget);
      expect(find.textContaining('موعد صرف غير معروف'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cashflow-supplier-balance-unknown')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cashflow-supplier-settlements-84d')),
        findsOneWidget,
      );
      expect(find.text('125.00 EGP'), findsOneWidget);
      expect(find.text('50.00 EGP'), findsOneWidget);
    },
  );

  testWidgets(
    'What-if stays local and responds to a hypothetical one-off outflow',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: OwnerCashFlowPanel(
                forecast: forecast(),
                arabic: false,
                unavailable: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final horizon7 = find.byKey(const ValueKey('cashflow-horizon-7'));
      await tester.ensureVisible(horizon7);
      await tester.tap(horizon7);
      await tester.pumpAndSettle();
      expect(
        find.text('Known liquidity in scenario: 2950.00 EGP'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('cashflow-one-off-scenario')),
        '150',
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Known liquidity in scenario: 2800.00 EGP'),
        findsOneWidget,
      );
      expect(find.text('Does not save or change records'), findsOneWidget);
    },
  );

  testWidgets(
    'exposes owner-attested balance action only when a handler is provided',
    (tester) async {
      var called = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: OwnerCashFlowPanel(
                forecast: forecast(),
                arabic: false,
                unavailable: false,
                onRecordBalance: () => called = true,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('cashflow-record-balance')));
      expect(called, isTrue);
    },
  );
}
