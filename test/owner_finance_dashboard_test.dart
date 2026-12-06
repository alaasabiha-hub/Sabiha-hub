import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dart:typed_data';

import 'package:sabiha_hub/owner_finance_dashboard.dart';
import 'package:sabiha_hub/owner_financial_review_panel.dart';

class FinanceGatewayFake
    implements OwnerFinanceGateway, OwnerCashVarianceThresholdGateway {
  @override
  String? currentUserId = 'qa-owner';
  String? selectedBranch = 'branch-1';
  final saves = <Map<String, dynamic>>[];
  final statuses = <String>[];
  final recurrenceStops = <Map<String, dynamic>>[];
  final payouts = <Map<String, dynamic>>[];
  final payrollPayouts = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> reviewCases = [];
  final reviewDecisions = <Map<String, dynamic>>[];
  final thresholdSaves = <Map<String, dynamic>>[];
  bool thresholdsReadable = true;
  Map<String, dynamic> thresholds = {
    'branch_id': 'branch-1',
    'scope': 'selected_active_branch',
    'currency': 'EGP',
    'configured': false,
    'version': 0,
    'review_threshold_egp': 50,
    'high_threshold_egp': 200,
    'review_only': true,
    'blocks_transactions': false,
  };
  int reviewRefreshes = 0;
  bool payoutEnabled = true;
  bool includeCommissionReviewHold = false;
  int payrollContextCalls = 0;
  Map<String, dynamic> profitAssessment = {
    'confirmed': false,
    'status': 'unconfirmed_incomplete_period_coverage',
    'net_profit': null,
    'blockers': [
      'tax_basis_incomplete',
      'unknown_or_unconfigured_inventory_cost',
    ],
  };
  Map<String, dynamic> inventoryPurchases = {
    'received_order_count': 2,
    'received_inventory_value': 42,
    'received_units': 6,
    'draft_order_count': 1,
    'draft_order_value': 9,
    'by_supplier': [
      {'supplier_name': 'QA supplier', 'received_inventory_value': 42},
    ],
  };
  Map<String, dynamic> report = {
    'time_zone': 'Africa/Cairo',
    'currency': 'EGP',
    'branches': [
      {'branch_id': 'branch-1', 'name_ar': 'الفرع الرئيسي', 'name_en': 'Main'},
      {'branch_id': 'branch-2', 'name_ar': 'فرع QA', 'name_en': 'QA branch'},
    ],
    'sales': {
      'active_invoice_count': 2,
      'billed_net_after_refunds': 1200,
      'discounts': 50,
      'refunds': 0,
      'revenue_ex_vat': 1052.63,
      'actual_profit': null,
      'profit_status': 'cost_coverage_incomplete',
    },
    'collections': {
      'paid_net': 900,
      'pending_invoice_balance': 300,
      'methods': [],
    },
    'operations': {
      'verified_cars_serviced': 2,
      'bookings_by_status': {'completed': 2},
    },
    'commissions': [
      {
        'staff_id': 'worker-1',
        'full_name': 'QA Worker',
        'commission_earned': 90,
        'commission_paid': null,
        'commission_remaining': null,
        'cars_serviced': 2,
        'completed_services': 3,
      },
    ],
    'payroll': {
      'period_complete': true,
      'allocation_complete': true,
      'snapshot_count': 1,
      'base_earned': 300,
      'commission_earned': 0,
      'net_adjustments': 0,
      'branch_payroll_cost': 300,
      'unallocated_payroll_cost': 0,
      'allocation_basis': 'Recorded branch hours',
    },
    'expenses': {
      'incurred_total': 100,
      'legacy_payment_status_unknown': 0,
      'managed_paid': 100,
      'managed_unpaid': 0,
      'by_category': [],
    },
    'pnl': {
      'revenue_ex_vat': 1052.63,
      'inventory_cogs': null,
      'gross_profit': null,
      'payroll_cost': null,
      'operating_expenses': null,
      'net_profit': null,
      'status': 'cost_and_period_allocation_incomplete',
      'reason': 'QA costs are incomplete',
    },
    'limitations': ['inventory_cost_of_goods_not_allocated_to_sold_units'],
    'daily': [
      {'date': '2026-11-18', 'billed': 1200, 'collected': 900, 'cars': 2},
    ],
  };
  Map<String, dynamic> context = {
    'branch_id': 'branch-1',
    'branches': [
      {'branch_id': 'branch-1', 'name_ar': 'الفرع الرئيسي', 'name_en': 'Main'},
    ],
    'can_manage_expenses': true,
    'expenses': [],
  };

  @override
  Future<String> defaultBranch() async => selectedBranch!;
  @override
  Future<Map<String, dynamic>> dashboard(
    String branch,
    DateTime from,
    DateTime to,
  ) async => report;
  @override
  Future<Map<String, dynamic>> commissionPayoutContext(
    String branch,
    DateTime from,
    DateTime to,
  ) async => {
    'commissions': [
      {
        ...Map<String, dynamic>.from(
          (report['commissions'] as List).first as Map,
        ),
        'commission_paid': 0,
        'commission_remaining': 90,
        'can_record_payout': payoutEnabled,
      },
    ],
    'commission_review_holds': includeCommissionReviewHold
        ? [
            {
              'invoice_id': 'BOOKING-UNREVIEWED-QA',
              'reason': 'reviewed_tax_basis_required',
              'created_at': '2026-11-26T10:00:00Z',
            },
          ]
        : const [],
  };
  @override
  Future<Map<String, dynamic>> recordCommissionPayout({
    required String requestId,
    required String branch,
    required String staffId,
    required DateTime from,
    required DateTime to,
    required double amount,
    required String method,
    required String reference,
    required String reason,
  }) async {
    payouts.add({
      'request_id': requestId,
      'branch': branch,
      'staff_id': staffId,
      'amount': amount,
      'method': method,
      'reference': reference,
      'reason': reason,
    });
    return {'status': 'recorded', 'payout_id': 'payout-1'};
  }

  @override
  Future<Map<String, dynamic>> payrollPayoutContext(
    String branch,
    DateTime from,
    DateTime to,
  ) async {
    payrollContextCalls++;
    return {
      'approved_net': 300,
      'paid_total': 0,
      'paid_in_branch': 0,
      'remaining_total': 300,
      'payout_status': 'unpaid',
      'can_record_payout': payoutEnabled,
      'payouts': [
        {
          'payroll_id': 'payroll-1',
          'staff_id': 'worker-1',
          'full_name': 'QA Worker',
          'from_date': '2026-11-01',
          'to_date': '2026-11-15',
          'approved_net': 300,
          'paid_total': 0,
          'paid_in_branch': 0,
          'remaining': 300,
          'can_record_payout': payoutEnabled,
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> inventoryCostContext(
    String branch,
    DateTime from,
    DateTime to,
  ) async => {
    'inventory_cogs_known': 190,
    'service_material_cogs_known': 45,
    'service_material_unknown_cost_units': 2,
    'service_material_unconfigured_units': 1,
    'service_material_cost_coverage_complete': false,
    'service_work_units_completed': 4,
    'cost_coverage_percent': 75,
    'unknown_cost_units': 1,
    'cost_coverage_complete': false,
    'cost_method': 'FIFO test fixture',
  };

  @override
  Future<Map<String, dynamic>> inventoryPurchaseContext(
    String branch,
    DateTime from,
    DateTime to,
  ) async => inventoryPurchases;

  @override
  Future<Map<String, dynamic>> profitAssessmentContext(
    String branch,
    DateTime from,
    DateTime to,
  ) async => profitAssessment;

  @override
  Future<Map<String, dynamic>> financialReviewCases(
    String branch,
    DateTime from,
    DateTime to, {
    bool refresh = false,
  }) async {
    if (refresh) reviewRefreshes++;
    return {
      'branch_id': branch,
      'scope': 'selected_active_branch',
      'currency': 'EGP',
      'cases': reviewCases,
    };
  }

  @override
  Future<Map<String, dynamic>> cashVarianceThresholds(String branch) async {
    if (!thresholdsReadable) throw StateError('Owner scope denied');
    return {...thresholds, 'branch_id': branch};
  }

  @override
  Future<Map<String, dynamic>> saveCashVarianceThresholds({
    required String requestId,
    required String branch,
    required double reviewThresholdEgp,
    required double highThresholdEgp,
    required String reason,
  }) async {
    final saved = {
      'request_id': requestId,
      'branch_id': branch,
      'review_threshold_egp': reviewThresholdEgp,
      'high_threshold_egp': highThresholdEgp,
      'reason': reason,
      'review_only': true,
      'blocks_transactions': false,
    };
    thresholdSaves.add(saved);
    thresholds = {
      ...thresholds,
      ...saved,
      'version': (thresholds['version'] as int) + 1,
      'configured': true,
    };
    return saved;
  }

  @override
  Future<Map<String, dynamic>> recordFinancialReviewDecision({
    required String requestId,
    required String caseId,
    required String outcome,
    required String note,
  }) async {
    reviewDecisions.add({
      'request_id': requestId,
      'case_id': caseId,
      'outcome': outcome,
      'note': note,
    });
    reviewCases = reviewCases
        .map(
          (item) => item['case_id'] == caseId
              ? {...item, 'review_status': outcome, 'review_note': note}
              : item,
        )
        .toList();
    return {'case_id': caseId, 'outcome': outcome};
  }

  @override
  Future<Map<String, dynamic>> recordPayrollPayout({
    required String requestId,
    required String payrollId,
    required String branch,
    required double amount,
    required String method,
    required String reference,
    required String reason,
  }) async {
    payrollPayouts.add({
      'request_id': requestId,
      'payroll_id': payrollId,
      'branch': branch,
      'amount': amount,
      'method': method,
      'reference': reference,
      'reason': reason,
    });
    return {'status': 'recorded', 'payout_id': 'payroll-payout-1'};
  }

  @override
  Future<Map<String, dynamic>> expenseContext(
    String branch,
    DateTime from,
    DateTime to,
  ) async => context;
  @override
  Future<Map<String, dynamic>> saveExpense(
    String requestId,
    Map<String, dynamic> payload,
  ) async {
    saves.add(payload);
    context = {
      ...context,
      'expenses': [
        {
          'expense_id': 'exp-1',
          'branch_id': payload['branch_id'],
          'category': payload['category'],
          'amount': payload['amount'],
          'expense_date': payload['expense_date'],
          'status': 'unpaid',
        },
      ],
    };
    return {'expense_id': 'exp-1'};
  }

  @override
  Future<Map<String, dynamic>> setExpenseStatus({
    required String requestId,
    required String expenseId,
    required String status,
    String? method,
  }) async {
    statuses.add(status);
    return {'expense_id': expenseId, 'status': status};
  }

  @override
  Future<Map<String, dynamic>> stopExpenseRecurrence({
    required String requestId,
    required String recurrenceGroup,
    required DateTime fromDate,
    required String reason,
  }) async {
    recurrenceStops.add({
      'request_id': requestId,
      'recurrence_group': recurrenceGroup,
      'from_date': fromDate,
      'reason': reason,
    });
    return {'voided_count': 2, 'state': 'future_occurrences_stopped'};
  }

  @override
  Future<String> uploadReceipt({
    required String branch,
    required String requestId,
    required String name,
    required Uint8List bytes,
    required String contentType,
  }) async => '$branch/expenses/$requestId/$name';
  @override
  Future<String> receiptUrl(String path) async => 'https://qa.invalid/$path';
}

Widget buildDashboard(FinanceGatewayFake gateway, Locale locale) => MaterialApp(
  locale: locale,
  supportedLocales: const [Locale('ar'), Locale('en')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: OwnerFinanceDashboardScreen(gateway: gateway),
);

void main() {
  testWidgets('owner can edit branch cash variance thresholds with reason', (
    tester,
  ) async {
    final saves = <Map<String, dynamic>>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        home: Scaffold(
          body: OwnerFinancialReviewPanel(
            cases: const [],
            arabic: false,
            loading: false,
            unavailable: false,
            thresholds: const {
              'review_threshold_egp': 50,
              'high_threshold_egp': 200,
              'version': 0,
            },
            onRefresh: () async {},
            onReview: ({
              required caseId,
              required outcome,
              required note,
            }) async {},
            onSaveThresholds:
                ({
                  required double reviewThresholdEgp,
                  required double highThresholdEgp,
                  required String reason,
                }) async {
                  saves.add({
                    'review': reviewThresholdEgp,
                    'high': highThresholdEgp,
                    'reason': reason,
                  });
                },
          ),
        ),
      ),
    );
    expect(find.textContaining('Review from EGP 50'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('cash-variance-threshold-edit')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('cash-variance-review-threshold')),
      '75',
    );
    await tester.enterText(
      find.byKey(const ValueKey('cash-variance-high-threshold')),
      '60',
    );
    await tester.enterText(
      find.byKey(const ValueKey('cash-variance-threshold-reason')),
      'Branch policy',
    );
    await tester.tap(
      find.byKey(const ValueKey('cash-variance-threshold-save')),
    );
    await tester.pumpAndSettle();
    expect(saves, isEmpty);
    expect(find.text('Must be at least the review limit'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('cash-variance-high-threshold')),
      '250',
    );
    await tester.tap(
      find.byKey(const ValueKey('cash-variance-threshold-save')),
    );
    await tester.pumpAndSettle();
    expect(saves, [
      {'review': 75, 'high': 250, 'reason': 'Branch policy'},
    ]);
  });

  testWidgets('cash variance settings hide when owner scope is denied', (
    tester,
  ) async {
    final gateway = FinanceGatewayFake()..thresholdsReadable = false;
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('owner-financial-review'));
    for (var attempt = 0; attempt < 12 && panel.evaluate().isEmpty; attempt++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(panel);
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    expect(
      find.byKey(const ValueKey('cash-variance-threshold-controls')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('cash-variance-threshold-edit')),
      findsNothing,
    );
  });

  testWidgets(
    'financial review panel labels signals as review and records owner outcome',
    (tester) async {
      final decisions = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          home: Scaffold(
            body: OwnerFinancialReviewPanel(
              arabic: false,
              loading: false,
              unavailable: false,
              cases: const [
                {
                  'case_id': 'case-1',
                  'finding_code': 'unusual_discount',
                  'transaction_number': 'SH-TEST-0001',
                  'employee_name': 'QA Cashier',
                  'branch_name_en': 'QA Branch',
                  'occurred_at': '2026-11-25T10:30:00Z',
                  'amount': 120,
                  'amount_unit': 'EGP',
                  'severity': 'high',
                  'reason': 'Large discount review signal',
                  'review_status': 'open',
                },
              ],
              onRefresh: () async {},
              onReview:
                  ({required caseId, required outcome, required note}) async {
                    decisions.add({
                      'case_id': caseId,
                      'outcome': outcome,
                      'note': note,
                    });
                  },
            ),
          ),
        ),
      );
      expect(
        find.textContaining('These are review signals only'),
        findsOneWidget,
      );
      expect(find.textContaining('SH-TEST-0001'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('financial-review-action-case-1')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('financial-review-note')));
      await tester.enterText(
        find.byKey(const ValueKey('financial-review-note')),
        'Reviewed with receipt evidence',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('financial-review-save')));
      await tester.pumpAndSettle();
      expect(decisions.single['case_id'], 'case-1');
      expect(decisions.single['outcome'], 'monitor');
      expect(decisions.single['note'], 'Reviewed with receipt evidence');
    },
  );

  testWidgets('owner financial review scan refreshes synthetic QA cases', (
    tester,
  ) async {
    final gateway = FinanceGatewayFake()
      ..reviewCases = [
        {
          'case_id': 'case-qa',
          'transaction_number': 'QA-INV-44',
          'employee_name': 'QA Cashier',
          'branch_name_en': 'Main',
          'occurred_at': '2026-11-25T11:00:00Z',
          'amount': 80,
          'amount_unit': 'EGP',
          'severity': 'medium',
          'reason': 'Discount threshold rule',
          'review_status': 'open',
        },
      ];
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('owner-financial-review'));
    for (var attempt = 0; attempt < 12 && panel.evaluate().isEmpty; attempt++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    expect(panel, findsOneWidget);
    await tester.ensureVisible(panel);
    await tester.pumpAndSettle();
    expect(find.textContaining('QA-INV-44'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('financial-review-refresh')));
    await tester.pumpAndSettle();
    expect(gateway.reviewRefreshes, 1);
  });

  testWidgets('Arabic dashboard uses QA facts and labels profit unavailable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FinanceGatewayFake();
    await tester.pumpWidget(buildDashboard(gateway, const Locale('ar')));
    await tester.pumpAndSettle();
    expect(find.text('لوحة المالية والتشغيل'), findsOneWidget);
    expect(find.text('Sabiha AI - مؤشرات مالية من بيانات QA'), findsOneWidget);
    expect(
      find.textContaining('لن نعرض توقع مبيعات أو تكلفة غير موثوق.'),
      findsOneWidget,
    );
    expect(find.text('1200.00 EGP'), findsWidgets);
    expect(find.text('90.00 EGP'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('finance-card-profit')));
    await tester.pumpAndSettle();
    expect(find.text('الربح غير متاح'), findsOneWidget);
    expect(find.textContaining('أساس الضريبة غير مكتمل'), findsOneWidget);
  });

  testWidgets('confirmed profit assessment is shown with its recorded basis', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FinanceGatewayFake()
      ..profitAssessment = {
        'confirmed': true,
        'status': 'confirmed_from_recorded_period_ledgers',
        'net_profit': 417.5,
        'revenue_ex_vat': 1000,
        'inventory_cogs': 200,
        'gross_profit': 800,
        'payroll_cost': 300,
        'unallocated_payroll_cost': 125,
        'operating_expenses': 82.5,
        'blockers': [],
      };
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('finance-card-profit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Confirmed period net profit'), findsOneWidget);
    expect(find.textContaining('417.50 EGP'), findsWidgets);
    expect(find.textContaining('Unallocated payroll cost'), findsOneWidget);
    expect(find.textContaining('125.00 EGP'), findsOneWidget);
    expect(find.textContaining('cash collection is excluded'), findsOneWidget);
  });

  testWidgets('received inventory value stays separate from expenses', (
    tester,
  ) async {
    final gateway = FinanceGatewayFake();
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    expect(find.text('Received inventory purchases'), findsOneWidget);
    expect(find.text('42.00 EGP'), findsOneWidget);
    final inventoryCard = find.byKey(
      const ValueKey('finance-card-inventory_purchases'),
    );
    await tester.ensureVisible(inventoryCard);
    await tester.pumpAndSettle();
    await tester.tap(inventoryCard);
    await tester.pumpAndSettle();
    expect(find.textContaining('Received orders: 2'), findsOneWidget);
    expect(find.textContaining('QA supplier'), findsOneWidget);
    expect(
      find.textContaining('do not prove supplier payment'),
      findsOneWidget,
    );
  });

  testWidgets(
    'English dashboard keeps actual collection separate from pending',
    (tester) async {
      final gateway = FinanceGatewayFake();
      await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
      await tester.pumpAndSettle();
      expect(find.text('Finance & Operations'), findsOneWidget);
      expect(find.byKey(const ValueKey('finance-export-pdf')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('finance-export-excel')),
        findsOneWidget,
      );
      expect(find.text('900.00 EGP'), findsOneWidget);
      expect(find.text('300.00 EGP'), findsOneWidget);
      expect(find.text('Net profit when evidence is complete'), findsOneWidget);
    },
  );

  testWidgets('owner sees known FIFO product cost without invented profit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FinanceGatewayFake();
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
    }
    expect(
      find.text('Known product and service-material COGS'),
      findsOneWidget,
    );
    expect(find.text('190.00 EGP'), findsOneWidget);
    expect(find.text('Known service-material cost'), findsOneWidget);
    expect(find.text('45.00 EGP'), findsOneWidget);
    expect(find.textContaining('services without a recipe: 1'), findsOneWidget);
    expect(find.textContaining('coverage: 75%'), findsOneWidget);
    expect(find.text('Unavailable'), findsWidgets);
  });

  testWidgets('owner can create an audited expense with QA gateway', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FinanceGatewayFake();
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -800));
      await tester.pumpAndSettle();
    }
    expect(
      find.text('No expenses are recorded in this period.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('finance-add-expense')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('finance-add-expense')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('finance-expense-amount')),
      '125.50',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(gateway.saves, hasLength(1));
    expect(gateway.saves.single['amount'], 125.5);
    expect(gateway.saves.single['branch_id'], 'branch-1');
  });

  testWidgets(
    'owner can stop future unpaid occurrences with a required reason',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = FinanceGatewayFake();
      gateway.context = {
        ...gateway.context,
        'expenses': [
          {
            'expense_id': 'exp-recurring-1',
            'branch_id': 'branch-1',
            'category': 'rent',
            'amount': 500,
            'expense_date': DateTime.now().toIso8601String().substring(0, 10),
            'due_date': null,
            'status': 'unpaid',
            'recurrence_rule': 'monthly',
            'recurrence_group': 'series-qa-1',
          },
        ],
      };
      await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
      await tester.pumpAndSettle();
      final stop = find.byKey(
        const ValueKey('finance-expense-stop-series-exp-recurring-1'),
      );
      await tester.dragUntilVisible(
        stop,
        find.byType(ListView),
        const Offset(0, -700),
      );
      await tester.ensureVisible(stop);
      await tester.pumpAndSettle();
      await tester.tap(stop);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('finance-stop-series-reason')),
        'Lease ended',
      );
      await tester.tap(find.text('Stop future repeats'));
      await tester.pumpAndSettle();
      expect(gateway.recurrenceStops, hasLength(1));
      expect(gateway.recurrenceStops.single['recurrence_group'], 'series-qa-1');
      expect(gateway.recurrenceStops.single['reason'], 'Lease ended');
      expect(gateway.recurrenceStops.single['from_date'], isA<DateTime>());
      expect(
        find.text(
          'Stopped 2 future expenses; the reason was recorded in the audit log.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('failed QA authorization never exposes finance details', (
    tester,
  ) async {
    final gateway = FinanceGatewayFake()..currentUserId = null;
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    expect(find.text('Finance & Operations'), findsOneWidget);
    expect(
      find.text('Owner access or explicit financial permission is required.'),
      findsOneWidget,
    );
    expect(find.text('1,200.00 EGP'), findsNothing);
  });

  testWidgets('owner commission panel surfaces booking tax-basis holds', (
    tester,
  ) async {
    final gateway = FinanceGatewayFake()..includeCommissionReviewHold = true;
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    final hold = find.byKey(
      const ValueKey('commission-tax-review-BOOKING-UNREVIEWED-QA'),
    );
    await tester.dragUntilVisible(
      hold,
      find.byType(ListView),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Tax-basis review required'), findsOneWidget);
    expect(find.textContaining('No payable commission is counted'), findsOneWidget);
  });

  testWidgets('owner records a partial commission payout with an audit note', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FinanceGatewayFake();
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('commission-payout-worker-1'));
    await tester.dragUntilVisible(
      button,
      find.byType(ListView),
      const Offset(0, -600),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('commission-payout-amount')),
      '25',
    );
    await tester.enterText(
      find.byKey(const ValueKey('commission-payout-reference')),
      'QA-TRANSFER-1',
    );
    await tester.enterText(
      find.byKey(const ValueKey('commission-payout-reason')),
      'Owner confirmed partial payout',
    );
    await tester.tap(find.text('Record payout'));
    await tester.pumpAndSettle();
    expect(gateway.payouts, hasLength(1));
    expect(gateway.payouts.single['amount'], 25);
    expect(gateway.payouts.single['method'], 'cash');
    expect(gateway.payouts.single['reference'], 'QA-TRANSFER-1');
    expect(gateway.payouts.single['reason'], 'Owner confirmed partial payout');
  });

  testWidgets('payout control stays hidden without owner capability', (
    tester,
  ) async {
    final gateway = FinanceGatewayFake()..payoutEnabled = false;
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('commission-payout-worker-1')),
      findsNothing,
    );
  });

  testWidgets('owner records payroll payout into the financial report', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FinanceGatewayFake();
    await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
    await tester.pumpAndSettle();
    expect(gateway.payrollContextCalls, 1);
    for (var i = 0; i < 5; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
    }
    expect(find.text('Approved payroll snapshots in period'), findsOneWidget);
    expect(find.textContaining('QA Worker'), findsOneWidget);
    final button = find.byKey(const ValueKey('payroll-payout-payroll-1'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payroll-payout-amount')),
      '125',
    );
    await tester.enterText(
      find.byKey(const ValueKey('payroll-payout-reference')),
      'PAYROLL-REF-1',
    );
    await tester.enterText(
      find.byKey(const ValueKey('payroll-payout-reason')),
      'Owner confirmed salary payout',
    );
    await tester.tap(find.text('Record payout'));
    await tester.pumpAndSettle();
    expect(gateway.payrollPayouts, hasLength(1));
    expect(gateway.payrollPayouts.single['payroll_id'], 'payroll-1');
    expect(gateway.payrollPayouts.single['amount'], 125);
    expect(gateway.payrollPayouts.single['method'], 'bank_transfer');
    expect(gateway.payrollPayouts.single['reference'], 'PAYROLL-REF-1');
  });

  testWidgets(
    'branch payroll report shows allocated and unallocated values separately',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = FinanceGatewayFake();
      gateway.report['payroll'] = {
        'period_complete': true,
        'allocation_complete': false,
        'snapshot_count': 1,
        'base_earned': 75,
        'commission_earned': 12,
        'net_adjustments': -5,
        'branch_payroll_cost': 82,
        'unallocated_base': 20,
        'unallocated_adjustments': -3,
        'unallocated_commission': 2,
        'unallocated_payroll_cost': 25,
        'allocation_basis': 'Recorded branch hours',
      };
      await tester.pumpWidget(buildDashboard(gateway, const Locale('en')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 5; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -700));
        await tester.pumpAndSettle();
      }
      expect(find.text('Base pay allocated to this branch'), findsOneWidget);
      expect(find.text('Payroll cost allocated to branch'), findsOneWidget);
      expect(find.text('75.00 EGP'), findsOneWidget);
      expect(find.text('82.00 EGP'), findsOneWidget);
      expect(find.text('25.00 EGP'), findsOneWidget);
      expect(
        find.textContaining('Unallocated payroll is shown separately'),
        findsOneWidget,
      );
      expect(find.text('Remaining to pay'), findsNothing);
      expect(
        find.textContaining('Employee-wide remaining liability'),
        findsOneWidget,
      );
      expect(find.textContaining('Bonuses'), findsNothing);
    },
  );
}
