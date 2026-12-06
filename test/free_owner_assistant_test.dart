import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/free_owner_assistant.dart';

Map<String, dynamic> answer(
  String topic,
  String from,
  String to, {
  bool ar = false,
}) {
  final missing = topic == 'profit';
  final operationalFacts = [
    {
      'id': 'refund_review_rate',
      'value': 25,
      'unit': 'percent',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'window',
      'count': 40,
    },
    {
      'id': 'refund_review_events',
      'value': 5,
      'unit': 'count',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'window',
      'count': 40,
    },
    {
      'id': 'refund_payment_events',
      'value': 5,
      'unit': 'count',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'window',
      'count': 40,
    },
    {
      'id': 'sale_payment_events',
      'value': 20,
      'unit': 'count',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'window',
      'count': 40,
    },
    {
      'id': 'till_variance_review_shifts',
      'value': 2,
      'unit': 'count',
      'source': 'get_owner_till_variance_review_analytics',
      'basis': 'window',
      'count': 4,
    },
    {
      'id': 'till_variance_review_amount_abs',
      'value': 37.5,
      'unit': 'EGP',
      'source': 'get_owner_till_variance_review_analytics',
      'basis': 'window',
      'count': 2,
    },
    {
      'id': 'transaction_review_case_count',
      'value': 6,
      'unit': 'count',
      'source': 'get_owner_financial_review_case_counts',
      'basis': 'selected_branch_period',
      'count': 6,
    },
    {
      'id': 'transaction_review_open_count',
      'value': 4,
      'unit': 'count',
      'source': 'get_owner_financial_review_case_counts',
      'basis': 'selected_branch_period',
      'count': 6,
    },
    {
      'id': 'transaction_review_high_open_count',
      'value': 1,
      'unit': 'count',
      'source': 'get_owner_financial_review_case_counts',
      'basis': 'selected_branch_period',
      'count': 6,
    },
  ];
  final marketingFacts = [
    {
      'id': 'loyalty_movements',
      'value': 12,
      'unit': 'count',
      'source': 'business_loyalty_transactions',
      'basis': 'window',
      'count': 12,
    },
    {
      'id': 'coupon_redemptions',
      'value': 3,
      'unit': 'count',
      'source': 'business_coupon_redemptions',
      'basis': 'window',
      'count': 3,
    },
    {
      'id': 'active_offers',
      'value': 2,
      'unit': 'count',
      'source': 'business_offers',
      'basis': 'current_snapshot',
      'count': 2,
    },
    {
      'id': 'customer_segment_repeat',
      'value': 12,
      'unit': 'count',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'window',
      'count': 40,
    },
    {
      'id': 'customer_segment_frequent',
      'value': 8,
      'unit': 'count',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'window',
      'count': 40,
    },
    {
      'id': 'customer_lifecycle_sample',
      'value': 60,
      'unit': 'count',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'branch_history_as_of_window_end',
      'count': 60,
    },
    {
      'id': 'customer_lifecycle_active_90d',
      'value': 20,
      'unit': 'count',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'last_completed_booking_0_to_90_days',
      'count': 60,
    },
    {
      'id': 'customer_lifecycle_at_risk_91_180d',
      'value': 20,
      'unit': 'count',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'last_completed_booking_91_to_180_days',
      'count': 60,
    },
    {
      'id': 'customer_lifecycle_lapsed_over_180d',
      'value': 20,
      'unit': 'count',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'last_completed_booking_over_180_days',
      'count': 60,
    },
    {
      'id': 'campaign_run_count',
      'value': 2,
      'unit': 'count',
      'source': 'get_owner_campaign_performance_for_branch',
      'basis': 'window',
      'count': 2,
    },
    {
      'id': 'campaign_recipient_count',
      'value': 20,
      'unit': 'count',
      'source': 'get_owner_campaign_performance_for_branch',
      'basis': 'window',
      'count': 2,
    },
    {
      'id': 'campaign_push_accepted_count',
      'value': 15,
      'unit': 'count',
      'source': 'get_owner_campaign_performance_for_branch',
      'basis': 'window',
      'count': 20,
    },
    {
      'id': 'campaign_in_app_open_count',
      'value': 6,
      'unit': 'count',
      'source': 'get_owner_campaign_performance_for_branch',
      'basis': 'window',
      'count': 20,
    },
    {
      'id': 'campaign_in_app_open_rate_percent',
      'value': 30,
      'unit': 'percent',
      'source': 'get_owner_campaign_performance_for_branch',
      'basis': 'window',
      'count': 20,
    },
    {
      'id': 'campaign_device_attempt_count',
      'value': 20,
      'unit': 'count',
      'source': 'get_owner_campaign_performance_for_branch',
      'basis': 'window_device_attempts',
      'count': 2,
    },
    {
      'id': 'campaign_transient_failure_attempts',
      'value': 2,
      'unit': 'count',
      'source': 'get_owner_campaign_performance_for_branch',
      'basis': 'window_device_attempts',
      'count': 20,
    },
    {
      'id': 'campaign_uncertain_failure_attempts',
      'value': 1,
      'unit': 'count',
      'source': 'get_owner_campaign_performance_for_branch',
      'basis': 'window_device_attempts',
      'count': 20,
    },
    {
      'id': 'campaign_unregistered_device_failures',
      'value': 2,
      'unit': 'count',
      'source': 'get_owner_campaign_performance_for_branch',
      'basis': 'window_device_attempts',
      'count': 20,
    },
    {
      'id': 'campaign_other_failure_attempts',
      'value': 0,
      'unit': 'count',
      'source': 'get_owner_campaign_performance_for_branch',
      'basis': 'window_device_attempts',
      'count': 20,
    },
    {
      'id': 'campaign_coupon_redemption_orders',
      'value': 3,
      'unit': 'count',
      'source': 'linked_coupon_redemptions',
      'basis': 'same_branch_accepted_recipient_30_day_post_send_non_causal',
      'count': 3,
    },
    {
      'id': 'campaign_coupon_discount_amount',
      'value': 45,
      'unit': 'EGP',
      'source': 'linked_coupon_redemptions',
      'basis': 'recorded_coupon_discount_not_paid_revenue',
      'count': 3,
    },
  ];
  final segmentFacts = [
    {
      'id': 'customer_segment_customers',
      'value': 60,
      'unit': 'count',
      'source': 'get_owner_operational_assistant_analytics',
      'basis': 'window',
      'count': 60,
    },
    ...marketingFacts.where(
      (fact) =>
          fact['id'] == 'customer_segment_repeat' ||
          fact['id'] == 'customer_segment_frequent' ||
          fact['id'].toString().startsWith('customer_lifecycle_'),
    ),
  ];
  final commitmentFacts =
      [
            ['expense_overdue_amount', 'Recorded expenses past due', 100, 2],
            ['expense_due_30d_amount', 'Expenses due within 30 days', 250, 3],
            ['expense_due_later_amount', 'Expenses due after 30 days', 400, 1],
            [
              'expense_unknown_due_amount',
              'Expenses with no recorded due date',
              75,
              1,
            ],
            [
              'payroll_unknown_due_amount',
              'Recorded unpaid approved payroll; payment date unconfirmed',
              430,
              1,
            ],
          ]
          .map(
            (row) => {
              'id': row[0],
              'value': row[2],
              'unit': 'EGP',
              'source': 'get_owner_cash_commitment_review',
              'basis': 'current_horizon',
              'count': row[3],
            },
          )
          .toList();
  return {
    'topic': topic,
    'mode': 'free_evidence_templates',
    'branch_id': 'test-branch',
    'scope': 'selected_active_branch',
    'period': {'from': from, 'to': to},
    'paid_provider_allowed': false,
    'execution_supported': false,
    'requires_owner_review': true,
    'state': missing ? 'missing_data' : 'answer',
    'answer': missing
        ? 'Confirmed net operating profit from period ledgers: Unavailable from current evidence. The recorded cost, tax, payroll and expense coverage is not confirmed complete; no estimated net profit is shown.'
        : topic == 'suspicious_activity'
        ? ar
              ? 'توجد فروق في إغلاقات الصندوق تتجاوز جنيهًا واحدًا؛ راجع أسبابها المسجلة. هذه إشارة محاسبية للمراجعة وليست دليلًا على احتيال.'
              : 'Some sealed shifts have cash differences over EGP 1. This is a review signal, not evidence of fraud.'
        : topic == 'loyalty_marketing'
        ? ar
              ? 'راجع أحجام الشرائح والعروض. هذه أحجام مجمعة ولا تثبت الموافقة التسويقية. نتائج محاولات الأجهزة المسجلة: 20 محاولة، منها 2 رفض مؤقت، و1 غير مؤكدة، و2 لأجهزة غير مسجلة، و0 أخرى. هذه محاولات وليست مستلمين أو إثبات وصول؛ لا يعاد إرسال الحالات غير المؤكدة تلقائيًا.'
              : 'Review offer fit against aggregate segment sizes; this does not prove marketing consent. Aggregate results for campaigns targeted to this branch: 2 runs, 20 recorded recipients, 15 Push-provider acceptances, and 6 in-app opens (30%). Provider acceptance does not prove device delivery, and an open does not prove a purchase or campaign revenue impact. Recorded device-attempt outcomes: 20 attempts, including 2 transient rejections, 1 uncertain, 2 unregistered-device and 0 other failures. These are attempts, not recipients or proof of delivery; uncertain outcomes are not retried automatically. Linked coupon use after send: 3 orders and 45 EGP in recorded discounts. This is a same-branch recipient/coupon time match within 30 days, not proof of campaign causation or collection.'
        : ar
        ? 'إجمالي الفواتير المسجل: ١٢٣ جنيه مصري.'
        : 'Recorded invoice total: 123 EGP.',
    'facts': missing
        ? topic == 'profit'
              ? [
                  {
                    'id': 'confirmed_net_profit',
                    'value': null,
                    'unit': 'EGP',
                    'source': 'get_owner_finance_profit_assessment',
                    'basis': 'window',
                    'count': 0,
                  },
                ]
              : []
        : topic == 'suspicious_activity'
        ? operationalFacts
        : topic == 'loyalty_marketing'
        ? marketingFacts
        : topic == 'customer_segments'
        ? segmentFacts
        : topic == 'cash_commitments'
        ? commitmentFacts
        : [
            {
              'id': 'billed_revenue',
              'source': 'business_invoices',
              'unit': 'EGP',
              'basis': 'window',
              'value': 123,
              'count': 2,
            },
          ],
    'citations': missing
        ? topic == 'profit'
              ? [
                  {
                    'evidence_id': 'confirmed_net_profit',
                    'source': 'get_owner_finance_profit_assessment',
                    'basis': 'window',
                    'count': 0,
                  },
                ]
              : []
        : topic == 'suspicious_activity'
        ? operationalFacts
              .map(
                (fact) => {
                  'evidence_id': fact['id'],
                  'source': fact['source'],
                  'basis': fact['basis'],
                  'count': fact['count'],
                },
              )
              .toList()
        : topic == 'loyalty_marketing'
        ? marketingFacts
              .map(
                (fact) => {
                  'evidence_id': fact['id'],
                  'source': fact['source'],
                  'basis': fact['basis'],
                  'count': fact['count'],
                },
              )
              .toList()
        : topic == 'customer_segments'
        ? segmentFacts
              .map(
                (fact) => {
                  'evidence_id': fact['id'],
                  'source': fact['source'],
                  'basis': fact['basis'],
                  'count': fact['count'],
                },
              )
              .toList()
        : topic == 'cash_commitments'
        ? commitmentFacts
              .map(
                (fact) => {
                  'evidence_id': fact['id'],
                  'source': fact['source'],
                  'basis': fact['basis'],
                  'count': fact['count'],
                },
              )
              .toList()
        : [
            {
              'evidence_id': 'billed_revenue',
              'source': 'business_invoices',
              'basis': 'window',
              'count': 2,
            },
          ],
    'limitations': [
      'selected_active_branch_only',
      'incomplete_costs_no_actual_profit',
      'no_forecast_or_causal_inference',
      'customer_lifecycle_is_branch_completed_booking_recency_proxy_suppressed_below_20',
      'lifecycle_counts_are_not_marketing_consent_or_campaign_eligibility',
    ],
  };
}

class FakeGateway implements FreeOwnerAssistantGateway {
  String? user = 'owner';
  final events = StreamController<void>.broadcast(sync: true);
  final calls = <Map<String, String>>[];
  Completer<Map<String, dynamic>>? pending;
  Object? failure;
  bool malformed = false;
  Map<String, dynamic>? responseFixture;
  @override
  String? get currentUserId => user;
  @override
  Stream<void> get authChanges => events.stream;
  @override
  Future<List<Map<String, String>>> activeBranches() async => [
    {
      'id': 'test-branch',
      'ar': 'الفرع الأول',
      'en': 'First branch',
      'default': 'true',
    },
    {
      'id': 'other-branch',
      'ar': 'الفرع الثاني',
      'en': 'Second branch',
      'default': 'false',
    },
  ];
  @override
  Future<Map<String, dynamic>> ask({
    required String topic,
    required String language,
    required String from,
    required String to,
    required String branchId,
  }) async {
    calls.add({
      'topic': topic,
      'language': language,
      'from': from,
      'to': to,
      'branchId': branchId,
    });
    if (failure != null) throw failure!;
    if (pending != null) return pending!.future;
    final result = Map<String, dynamic>.from(
      responseFixture ?? answer(topic, from, to, ar: language == 'ar')
        ..['branch_id'] = branchId,
    );
    if (malformed) {
      result['citations'] = [
        {
          'evidence_id': 'billed_revenue',
          'source': 'private_customers',
          'basis': 'window',
          'count': 2,
        },
      ];
    }
    return result;
  }
}

void main() {
  final from = DateTime(2026, 11, 1), to = DateTime(2026, 11, 15);
  Widget host(FakeGateway gateway, {String locale = 'en', DateTime? end}) =>
      MaterialApp(
        locale: Locale(locale),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: SingleChildScrollView(
            child: FreeOwnerAssistantPanel(
              key: const ValueKey('panel'),
              gateway: gateway,
              from: from,
              to: end ?? to,
            ),
          ),
        ),
      );
  Future<void> select(WidgetTester t, String text) async {
    const values = <String, String>{
      'Daily operating report': 'daily_report',
      'Financial What-if scenario': 'what_if',
      'Is a revenue forecast available?': 'forecast',
      'هل توقع الإيرادات متاح؟': 'forecast',
      'التقرير اليومي الذكي': 'daily_report',
      'Invoice totals': 'billing',
      'إجمالي الفواتير': 'billing',
      'Cash collections': 'collections',
      'التحصيل النقدي': 'collections',
      'Loyalty and coupon activity': 'loyalty_marketing',
      'حركة الولاء والكوبونات': 'loyalty_marketing',
      'Is actual profit available?': 'profit',
      'هل الربح الفعلي متاح؟': 'profit',
      'Refund activity review': 'suspicious_activity',
      'مراجعة أنماط الاسترداد': 'suspicious_activity',
      'Customer segments by completed visits': 'customer_segments',
      'شرائح العملاء حسب الزيارات المكتملة': 'customer_segments',
      'Inventory replenishment review': 'inventory_recommendations',
      'مراجعة احتياج المخزون': 'inventory_recommendations',
      'Booking pressure and staffing coverage': 'staffing',
      'ضغط الحجوزات وتوزيع العمالة': 'staffing',
      'Recorded shift cash flow': 'cash_flow',
      'حركة النقد المسجلة بالوردية': 'cash_flow',
      'Recorded expenses and due dates': 'cash_commitments',
      'الالتزامات المسجلة ومواعيد الاستحقاق': 'cash_commitments',
    };
    final dropdown = t.widget<DropdownButton<String>>(
      find.byKey(const ValueKey('free-owner-topic')),
    );
    dropdown.onChanged!(values[text]!);
    await t.pumpAndSettle();
  }

  Future<void> ask(WidgetTester t) async {
    await t.ensureVisible(find.byKey(const ValueKey('free-owner-ask')));
    await t.tap(find.byKey(const ValueKey('free-owner-ask')));
    await t.pumpAndSettle();
  }

  for (final locale in ['ar', 'en']) {
    testWidgets(
      'free assistant $locale layout, supported picker and source labels',
      (t) async {
        t.view.physicalSize = Size(locale == 'ar' ? 390 : 1440, 1400);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final g = FakeGateway();
        addTearDown(g.events.close);
        await t.pumpWidget(host(g, locale: locale));
        expect(find.byType(TextField), findsNothing);
        await select(t, locale == 'ar' ? 'إجمالي الفواتير' : 'Invoice totals');
        await ask(t);
        expect(g.calls.single, {
          'topic': 'billing',
          'language': locale,
          'from': '2026-11-01',
          'to': '2026-11-15',
          'branchId': 'test-branch',
        });
        expect(find.byKey(const ValueKey('free-owner-answer')), findsOneWidget);
        expect(
          find.textContaining(locale == 'ar' ? 'الفواتير ·' : 'Invoices ·'),
          findsOneWidget,
        );
        expect(find.textContaining('business_invoices'), findsNothing);
        expect(
          find.text(
            locale == 'ar'
                ? 'التكاليف غير مكتملة؛ الربح الفعلي غير متاح.'
                : 'Costs are incomplete; actual profit is unavailable.',
          ),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
      },
    );
  }
  for (final locale in ['ar', 'en']) {
    testWidgets('marketing evidence includes device failures in $locale', (
      t,
    ) async {
      final gateway = FakeGateway();
      addTearDown(gateway.events.close);
      await t.pumpWidget(host(gateway, locale: locale));
      await select(
        t,
        locale == 'ar'
            ? 'حركة الولاء والكوبونات'
            : 'Loyalty and coupon activity',
      );
      await ask(t);
      expect(gateway.calls.single['topic'], 'loyalty_marketing');
      expect(
        find.textContaining(
          locale == 'ar'
              ? 'نتائج محاولات الأجهزة المسجلة'
              : 'Recorded device-attempt outcomes',
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    });
    testWidgets('customer lifecycle evidence renders in $locale', (t) async {
      final gateway = FakeGateway();
      addTearDown(gateway.events.close);
      await t.pumpWidget(host(gateway, locale: locale));
      await select(
        t,
        locale == 'ar'
            ? 'شرائح العملاء حسب الزيارات المكتملة'
            : 'Customer segments by completed visits',
      );
      await ask(t);
      expect(gateway.calls.single['topic'], 'customer_segments');
      expect(
        find.textContaining(
          locale == 'ar'
              ? 'آخر زيارة مكتملة خلال 90 يومًا ·'
              : 'Last completed visit within 90 days ·',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          locale == 'ar'
              ? 'حداثة الزيارة لا تثبت الموافقة التسويقية'
              : 'Visit recency does not establish marketing consent',
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('cash commitment evidence is available in owner assistant', (
    t,
  ) async {
    final gateway = FakeGateway();
    addTearDown(gateway.events.close);
    await t.pumpWidget(host(gateway));
    await select(t, 'Recorded expenses and due dates');
    await ask(t);
    expect(gateway.calls.single['topic'], 'cash_commitments');
    expect(find.textContaining('Expenses due within 30 days'), findsOneWidget);
    expect(
      find.textContaining('Recorded unpaid approved payroll'),
      findsOneWidget,
    );
    expect(
      find.textContaining('get_owner_cash_commitment_review'),
      findsNothing,
    );
    expect(t.takeException(), isNull);
  });
  for (final locale in ['ar', 'en']) {
    testWidgets('forecast shows historical variability caveat in $locale', (
      t,
    ) async {
      final ids = [
        (
          'revenue_forecast_next_4w',
          'owner_evidence_theil_sen_weekly_series',
          'projection_next_4_weeks',
          5000.0,
        ),
        (
          'revenue_trend_deviation_12w',
          'owner_evidence_theil_sen_weekly_series',
          'historical_trend_deviation_not_interval',
          120.0,
        ),
        (
          'cash_collections_projection_next_4w',
          'owner_evidence_theil_sen_weekly_series',
          'projection_next_4_weeks',
          2000.0,
        ),
        (
          'cash_trend_deviation_12w',
          'owner_evidence_theil_sen_weekly_series',
          'historical_trend_deviation_not_interval',
          80.0,
        ),
        (
          'till_cash_flow_projection_next_4w',
          'owner_evidence_theil_sen_till_flow_series',
          'projection_next_4_weeks',
          1500.0,
        ),
        (
          'till_trend_deviation_12w',
          'owner_evidence_theil_sen_till_flow_series',
          'historical_trend_deviation_not_interval',
          35.0,
        ),
        (
          'confirmed_profit_run_rate_next_4w',
          'get_owner_finance_profit_assessment',
          'projection_next_4_weeks',
          900.0,
        ),
      ];
      final facts = ids
          .map(
            (row) => <String, dynamic>{
              'id': row.$1,
              'source': row.$2,
              'basis': row.$3,
              'value': row.$4,
              'unit': 'EGP',
              'count': 60,
            },
          )
          .toList();
      final gateway = FakeGateway()
        ..responseFixture = {
          'topic': 'forecast',
          'mode': 'free_evidence_templates',
          'paid_provider_allowed': false,
          'execution_supported': false,
          'requires_owner_review': true,
          'branch_id': 'test-branch',
          'scope': 'selected_active_branch',
          'period': {'from': '2026-11-01', 'to': '2026-11-15'},
          'state': 'answer',
          'answer': locale == 'ar'
              ? 'الانحراف المعروض ليس نطاق ثقة.'
              : 'The displayed deviation is not a confidence interval.',
          'facts': facts,
          'citations': facts
              .map(
                (fact) => {
                  'evidence_id': fact['id'],
                  'source': fact['source'],
                  'basis': fact['basis'],
                  'count': fact['count'],
                },
              )
              .toList(),
          'limitations': ['selected_active_branch_only'],
        };
      addTearDown(gateway.events.close);
      await t.pumpWidget(host(gateway, locale: locale));
      await select(
        t,
        locale == 'ar'
            ? 'هل توقع الإيرادات متاح؟'
            : 'Is a revenue forecast available?',
      );
      await ask(t);
      expect(
        find.textContaining(
          locale == 'ar'
              ? 'الانحراف الوسيط لإيراد الأسابيع'
              : 'Median historical revenue deviation',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          locale == 'ar'
              ? 'تذبذب تاريخي، ليس نطاق ثقة'
              : 'Historical variability, not a confidence interval',
        ),
        findsNWidgets(3),
      );
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('owner assistant sends the explicitly selected active branch', (
    t,
  ) async {
    final g = FakeGateway();
    addTearDown(g.events.close);
    await t.pumpWidget(host(g));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('free-owner-branch')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('free-owner-branch')));
    await t.pumpAndSettle();
    await t.tap(find.text('Second branch').last);
    await t.pumpAndSettle();
    await select(t, 'Invoice totals');
    await ask(t);
    expect(g.calls.single['branchId'], 'other-branch');
    expect(find.byKey(const ValueKey('free-owner-answer')), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  for (final locale in ['ar', 'en']) {
    testWidgets('free assistant exposes new owner analytics in $locale', (
      t,
    ) async {
      final gateway = FakeGateway();
      addTearDown(gateway.events.close);
      await t.pumpWidget(host(gateway, locale: locale));
      final label = locale == 'ar'
          ? 'مراجعة أنماط الاسترداد'
          : 'Refund activity review';
      await select(t, label);
      await ask(t);
      expect(gateway.calls.single['topic'], 'suspicious_activity');
      expect(find.byKey(const ValueKey('free-owner-answer')), findsOneWidget);
      final expected = locale == 'ar'
          ? 'فروق في إغلاقات الصندوق'
          : 'cash differences over EGP 1';
      expect(find.textContaining(expected), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'free assistant default summary renders all production-handler facts and footer',
    (t) async {
      t.view.physicalSize = const Size(390, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final fixture = Map<String, dynamic>.from(
        jsonDecode(
          File('test/fixtures/free_owner_summary_ar.json').readAsStringSync(),
        ) as Map,
      );
      final g = FakeGateway()..responseFixture = fixture;
      addTearDown(g.events.close);
      await t.pumpWidget(host(g, locale: 'ar'));
      await ask(t);
      expect(g.calls.single['topic'], 'summary');
      expect(fixture['fixture_only'], true);
      expect((fixture['facts'] as List).length, 19);
      expect((fixture['citations'] as List).length, 19);
      expect(find.textContaining('إجمالي الفواتير المسجل'), findsOneWidget);
      expect(find.textContaining('السجلات المطابقة'), findsNWidgets(19));
      final footer = find.text(
        'مراجعة المالك مطلوبة؛ لا ينفّذ المساعد أي إجراء.',
      );
      await t.ensureVisible(footer);
      await t.pumpAndSettle();
      expect(footer, findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('What-if panel appears only after owner evidence is returned', (
    t,
  ) async {
    final full = Map<String, dynamic>.from(
      jsonDecode(
        File('test/fixtures/free_owner_summary_ar.json').readAsStringSync(),
      ) as Map,
    );
    full['topic'] = 'what_if';
    full['facts'] = [
      ...(full['facts'] as List).where(
        (fact) => fact['id'] == 'confirmed_net_profit',
      ),
      {
        'id': 'confirmed_profit_basis_revenue',
        'value': 1000.0,
        'unit': 'EGP',
        'source': 'get_owner_finance_profit_assessment',
        'basis': 'window',
        'count': 2,
      },
    ];
    full['citations'] = [
      ...(full['citations'] as List).where(
        (citation) => citation['evidence_id'] == 'confirmed_net_profit',
      ),
      {
        'evidence_id': 'confirmed_profit_basis_revenue',
        'source': 'get_owner_finance_profit_assessment',
        'basis': 'window',
        'count': 2,
      },
    ];
    final g = FakeGateway()..responseFixture = full;
    addTearDown(g.events.close);
    await t.pumpWidget(host(g));
    await select(t, 'Financial What-if scenario');
    await ask(t);
    expect(find.byKey(const ValueKey('free-owner-what-if')), findsOneWidget);
    expect(find.textContaining('Simulation is unavailable'), findsOneWidget);
  });
  testWidgets('daily report is pinned to the selected end date', (t) async {
    final full = Map<String, dynamic>.from(
      jsonDecode(
        File('test/fixtures/free_owner_summary_ar.json').readAsStringSync(),
      ) as Map,
    );
    const dailyIds = {
      'billed_revenue',
      'cash_net',
      'recorded_expenses',
      'confirmed_net_profit',
      'bookings',
      'completed_bookings',
      'out_of_stock_products',
      'average_review_stars',
      'complaints_received',
      'documents_expiring_30d',
    };
    full['topic'] = 'daily_report';
    full['period'] = {'from': '2026-11-15', 'to': '2026-11-15'};
    full['facts'] = (full['facts'] as List)
        .where((fact) => dailyIds.contains(fact['id']))
        .toList();
    full['citations'] = (full['citations'] as List)
        .where((citation) => dailyIds.contains(citation['evidence_id']))
        .toList();
    final g = FakeGateway()..responseFixture = full;
    addTearDown(g.events.close);
    await t.pumpWidget(host(g));
    await select(t, 'Daily operating report');
    await ask(t);
    expect(g.calls.single['topic'], 'daily_report');
    expect(g.calls.single['from'], '2026-11-15');
    expect(g.calls.single['to'], '2026-11-15');
  });
  testWidgets(
    'free assistant missing data is explicit with no invented citations',
    (t) async {
      final g = FakeGateway();
      addTearDown(g.events.close);
      await t.pumpWidget(host(g));
      await select(t, 'Is actual profit available?');
      await ask(t);
      expect(find.text('Unavailable or incomplete data'), findsOneWidget);
      expect(
        find.textContaining('Unavailable from current evidence'),
        findsOneWidget,
      );
      expect(find.textContaining('123 EGP'), findsNothing);
    },
  );
  testWidgets(
    'free assistant owner denial and invalid citations reveal no stale answer',
    (t) async {
      final g = FakeGateway();
      addTearDown(g.events.close);
      await t.pumpWidget(host(g));
      await select(t, 'Invoice totals');
      await ask(t);
      expect(find.byKey(const ValueKey('free-owner-answer')), findsOneWidget);
      g.failure = const FunctionException(
        status: 403,
        details: 'private server details',
      );
      await ask(t);
      expect(find.byKey(const ValueKey('free-owner-answer')), findsNothing);
      expect(find.textContaining('owner access denied'), findsOneWidget);
      expect(find.textContaining('private server details'), findsNothing);
      g.failure = null;
      g.malformed = true;
      await ask(t);
      expect(find.byKey(const ValueKey('free-owner-answer')), findsNothing);
      expect(find.textContaining('unavailable right now'), findsOneWidget);
    },
  );
  testWidgets('free assistant drops in-flight answer on signout', (t) async {
    final g = FakeGateway()..pending = Completer();
    addTearDown(g.events.close);
    await t.pumpWidget(host(g));
    await select(t, 'Invoice totals');
    await t.tap(find.byKey(const ValueKey('free-owner-ask')));
    await t.pump();
    g.user = null;
    g.events.add(null);
    await t.pump();
    g.pending!.complete(answer('billing', '2026-11-01', '2026-11-15'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('free-owner-answer')), findsNothing);
    expect(find.text('Sign in as owner to view evidence.'), findsOneWidget);
    expect(
      t
          .widget<FilledButton>(find.byKey(const ValueKey('free-owner-ask')))
          .onPressed,
      isNull,
    );
  });
  testWidgets(
    'free assistant drops previous period response after host changes dates',
    (t) async {
      final g = FakeGateway()..pending = Completer();
      addTearDown(g.events.close);
      await t.pumpWidget(host(g));
      await select(t, 'Invoice totals');
      await t.tap(find.byKey(const ValueKey('free-owner-ask')));
      await t.pump();
      await t.pumpWidget(host(g, end: DateTime(2026, 11, 16)));
      g.pending!.complete(answer('billing', '2026-11-01', '2026-11-15'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('free-owner-answer')), findsNothing);
      g.pending = null;
      await ask(t);
      expect(g.calls.last['to'], '2026-11-16');
      expect(find.byKey(const ValueKey('free-owner-answer')), findsOneWidget);
    },
  );
  test('free assistant real gateway invokes only existing Edge function with exact bounded payload', () async {
    final paths = <String>[];
    final client = SupabaseClient(
      'http://localhost:54321',
      'fake-anon',
      accessToken: () async => 'fake-jwt',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((r) async {
        paths.add(r.url.path);
        expect(r.url.path, '/functions/v1/owner-evidence-advisor');
        expect(r.method, 'POST');
        expect(jsonDecode(r.body), {
          'action': 'ask',
          'question': 'billing',
          'language': 'en',
          'from': '2026-11-01',
          'to': '2026-11-15',
          'branch_id': 'test-branch',
        });
        return http.Response(
          jsonEncode(answer('billing', '2026-11-01', '2026-11-15')),
          200,
          headers: {'content-type': 'application/json'},
          request: r,
        );
      }),
    );
    try {
      final data = await SupabaseFreeOwnerAssistantGateway(client).ask(
        topic: 'billing',
        language: 'en',
        from: '2026-11-01',
        to: '2026-11-15',
        branchId: 'test-branch',
      );
      expect(data['paid_provider_allowed'], false);
      expect(paths.length, 1);
    } finally {
      await client.dispose();
    }
  });

  testWidgets(
    'owner purchase review loads selected-branch quantities without creating an order',
    (t) async {
      final requestedBranches = <String>[];
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: SingleChildScrollView(
              child: OwnerInventoryReplenishmentReview(
                branchId: 'branch-a',
                loader: (branch) async {
                  requestedBranches.add(branch);
                  return {
                    'branch_id': 'branch-a',
                    'scope': 'selected_active_branch',
                    'as_of': '2026-11-25',
                    'eligible_products': 1,
                    'recommendations': [
                      {
                        'item_id': 'soap-a',
                        'name_ar': 'صابون',
                        'name_en': 'Soap',
                        'current_stock': 2,
                        'incoming_units': 1,
                        'consumed_units_28d': 14,
                        'supplier_lead_time_days': 5,
                        'minimum_order_quantity': 4,
                        'target_stock': 10,
                        'units_to_review': 8,
                      },
                    ],
                    'limitations': [
                      'recommendations_are_review_quantities_not_purchase_orders',
                    ],
                  };
                },
              ),
            ),
          ),
        ),
      );
      await t.tap(
        find.byKey(const ValueKey('owner-inventory-replenishment-load')),
      );
      await t.pump();
      expect(requestedBranches, ['branch-a']);
      expect(find.text('Soap'), findsOneWidget);
      expect(find.textContaining('Unreceived incoming: 1'), findsOneWidget);
      expect(find.textContaining('Lead time: 5 days'), findsOneWidget);
      expect(find.textContaining('Minimum order: 4'), findsOneWidget);
      expect(find.textContaining('8\nreview'), findsOneWidget);
      expect(
        find.textContaining('does not create a purchase order'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'owner purchase review drops a delayed response after branch changes',
    (t) async {
      final delayed = Completer<Map<String, dynamic>>();
      Map<String, dynamic> response(String branch, String item) => {
        'branch_id': branch,
        'scope': 'selected_active_branch',
        'as_of': '2026-11-25',
        'eligible_products': 1,
        'recommendations': [
          {
            'item_id': item,
            'name_ar': item,
            'name_en': item,
            'current_stock': 0,
            'incoming_units': 0,
            'consumed_units_28d': 2,
            'supplier_lead_time_days': 1,
            'minimum_order_quantity': 1,
            'target_stock': 2,
            'units_to_review': 2,
          },
        ],
        'limitations': <String>[],
      };
      Widget review(String branch) => MaterialApp(
        locale: const Locale('en'),
        home: Scaffold(
          body: OwnerInventoryReplenishmentReview(
            key: const ValueKey('stable-review'),
            branchId: branch,
            loader: (selected) => selected == 'branch-a'
                ? delayed.future
                : Future.value(response('branch-b', 'branch-b-item')),
          ),
        ),
      );

      await t.pumpWidget(review('branch-a'));
      await t.tap(
        find.byKey(const ValueKey('owner-inventory-replenishment-load')),
      );
      await t.pump();
      await t.pumpWidget(review('branch-b'));
      await t.tap(
        find.byKey(const ValueKey('owner-inventory-replenishment-load')),
      );
      await t.pump();
      await t.pump();
      expect(find.text('branch-b-item'), findsOneWidget);

      delayed.complete(response('branch-a', 'stale-branch-a-item'));
      await t.pump();
      await t.pump();
      expect(find.text('branch-b-item'), findsOneWidget);
      expect(find.text('stale-branch-a-item'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'owner staffing review shows actual configured demand and observed coverage',
    (t) async {
      final calls = <List<String>>[];
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          home: Scaffold(
            body: SingleChildScrollView(
              child: OwnerStaffingDemandReview(
                branchId: 'branch-a',
                identityKey: 'owner-a',
                from: DateTime(2026, 11, 25),
                to: DateTime(2026, 11, 25),
                loader: (branch, from, to) async {
                  calls.add([branch, from, to]);
                  return {
                    'branch_id': branch,
                    'scope': 'selected_active_branch',
                    'from': from,
                    'to': to,
                    'timezone': 'Africa/Cairo',
                    'booking_count': 4,
                    'peak_required_workers': 5,
                    'peak_assigned_workers': 3,
                    'peak_available_workers': 2,
                    'peak_scheduled_workers': 2,
                    'peak_attendance_workers': 0,
                    'shortage_windows': 1,
                    'surplus_windows': 0,
                    'review_windows': [
                      {
                        'at': '2026-11-25T10:00:00',
                        'coverage_basis': 'scheduled_roster',
                        'required_workers': 5,
                        'assigned_workers': 3,
                        'scheduled_workers': 2,
                        'attendance_workers': 0,
                        'available_workers': 2,
                        'gap': 3,
                      },
                    ],
                    'limitations': <String>[],
                  };
                },
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byKey(const ValueKey('owner-staffing-demand-load')));
      await t.pumpAndSettle();
      expect(calls, [
        ['branch-a', '2026-11-25', '2026-11-25'],
      ]);
      expect(find.textContaining('Peak required: 5'), findsOneWidget);
      expect(find.textContaining('Shortage windows: 1'), findsOneWidget);
      expect(find.textContaining('Required: 5 · Assigned: 3'), findsOneWidget);
      expect(
        find.textContaining('2026-11-25 10:00:00 Africa/Cairo'),
        findsOneWidget,
      );
      expect(find.textContaining('scheduled_roster'), findsOneWidget);
      expect(find.text('+3'), findsOneWidget);
      expect(
        find.textContaining('does not prove future attendance'),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('staffing review rejects an overlong period before querying', (
    t,
  ) async {
    var requested = false;
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        home: Scaffold(
          body: OwnerStaffingDemandReview(
            branchId: 'branch-a',
            from: DateTime(2026, 11, 1),
            to: DateTime(2026, 12, 5),
            loader: (_, _, _) async {
              requested = true;
              throw StateError('must not query');
            },
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const ValueKey('owner-staffing-demand-load')));
    await t.pumpAndSettle();
    expect(requested, isFalse);
    expect(find.textContaining('one to 32 days'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
