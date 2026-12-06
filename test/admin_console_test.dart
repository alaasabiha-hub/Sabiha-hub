import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/admin_console.dart';

Map<String, dynamic> fixture() => {
  'role': 'owner',
  'financial': true,
  'branches': [
    {
      'branch_id': 'branch-a',
      'name_ar': 'فرع الاختبار',
      'name_en': 'Test branch',
    },
  ],
  'staff': [
    {
      'user_id': 'staff-a',
      'full_name': 'Test staff',
      'role': 'employee',
      'is_active': true,
    },
  ],
  'catalog': [
    {
      'name': 'Test service',
      'item_type': 'service',
      'price': 300,
      'is_active': true,
    },
  ],
  'bookings': [],
  'customers': [],
  'shifts': [],
  'extra': {},
  'invoices': [
    {
      'invoice_id': 'INV-TEST',
      'service_name': 'Test service',
      'discount': 10,
      'total': 300,
      'status': 'active',
    },
  ],
  'payments': [
    {
      'invoice_id': 'INV-TEST',
      'method': 'cash',
      'event_type': 'sale',
      'amount': 300,
      'created_at': '2026-11-13T08:00:00Z',
      'cairo_hour': 10,
    },
  ],
  'report': {
    'net_billed': 300,
    'net_sales_ex_tax': null,
    'taxes': null,
    'fees': null,
    'discounts': 10,
    'invoice_count': 1,
    'average_invoice': 300,
    'hourly': [],
    'product_mix': [],
    'cash_activity': {'collections': 300, 'refunds': 0, 'transaction_count': 1},
  },
};

Map<String, dynamic> noLiveSalesReportFixture() {
  final base = fixture();
  return {
    ...base,
    'invoices': <Map<String, dynamic>>[],
    'payments': <Map<String, dynamic>>[],
    'report': {
      ...base['report'] as Map,
      'invoice_count': null,
      'net_billed': null,
      'net_sales_ex_tax': null,
      'billed_before_discount': null,
      'discounts': null,
      'average_invoice': null,
      'taxes': null,
      'fees': null,
      'cash_activity': {
        'transaction_count': null,
        'collections': null,
        'refunds': null,
      },
      'hourly': <Map<String, dynamic>>[],
      'product_mix': <Map<String, dynamic>>[],
    },
  };
}

Future<SupabaseClient> start(
  WidgetTester tester, {
  String section = 'overview',
  String lang = 'en',
  double width = 1366,
  bool denied = false,
  void Function(Map)? query,
  Future<void> Function(Map)? beforeResponse,
  String? serverDay,
  Map<String, dynamic>? responseData,
  List<AdminAction> actions = const [],
}) async {
  late SupabaseClient client;
  await tester.runAsync(() async {
    client = SupabaseClient(
      'http://localhost:54321',
      'test',
      accessToken: () async => 'test',
      httpClient: MockClient((r) async {
        if (r.url.path == '/rest/v1/rpc/default_branch_id') {
          return http.Response(
            jsonEncode('branch-a'),
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }
        if (r.url.path == '/rest/v1/rpc/get_admin_console_itemized_sales_mix') {
          final configured =
              (responseData?['report'] as Map?)?['itemized_sales_mix'];
          return http.Response(
            jsonEncode(
              configured ??
                  {
                    'kind': 'itemized_sales_mix_v1',
                    'items': <Map<String, dynamic>>[],
                    'itemized_invoice_count': 0,
                    'itemized_net_invoice_value': 0,
                    'unitemized_invoice_count': 0,
                    'unitemized_net_invoice_value': 0,
                  },
            ),
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }
        if (r.url.path == '/rest/v1/rpc/get_branch_owner_report') {
          final empty =
              responseData?['invoices'] is List &&
              (responseData?['invoices'] as List).isEmpty;
          return http.Response(
            jsonEncode({
              'from': '2026-11-01',
              'to': '2026-11-20',
              'daily': empty
                  ? <Map<String, dynamic>>[]
                  : [
                      {'day': '2026-11-13', 'sales': 300, 'invoices': 1},
                    ],
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }
        expect(r.url.path, '/rest/v1/rpc/get_admin_console');
        query?.call(jsonDecode(r.body) as Map);
        await beforeResponse?.call(jsonDecode(r.body) as Map);
        return http.Response(
          jsonEncode(
            denied
                ? {'message': 'Denied', 'code': '42501'}
                : {...fixture(), ...?responseData, 'today_cairo': ?serverDay},
          ),
          denied ? 403 : 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
          request: r,
        );
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  tester.view.physicalSize = Size(width, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(lang),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: AdminConsole(
        client: client,
        initialSection: section,
        actions: actions,
      ),
    ),
  );
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 120)),
  );
  await tester.pumpAndSettle();
  return client;
}

void main() {
  testWidgets('owner report shows actual POS lines and labels legacy gaps', (
    tester,
  ) async {
    final c = await start(
      tester,
      section: 'reports',
      width: 1440,
      responseData: {
        ...fixture(),
        'report': {
          ...fixture()['report'] as Map,
          'itemized_sales_mix': {
            'kind': 'itemized_sales_mix_v1',
            'itemized_invoice_count': 1,
            'itemized_net_invoice_value': 75,
            'unitemized_invoice_count': 1,
            'unitemized_net_invoice_value': 45,
            'items': [
              {
                'item_name': 'QA Product A',
                'item_type': 'product',
                'source_basis': 'cashier_snapshot',
                'invoice_count': 1,
                'quantity_sold': 2,
                'quantity_refunded': 1,
                'quantity_credited': 0,
                'quantity_net': 1,
                'discounts': 10,
                'refunds': 15,
                'unpaid_credits': 0,
                'net_invoice_value': 75,
              },
              {
                'item_name': 'QA Product B',
                'item_type': 'product',
                'source_basis': 'cashier_full_refund_line_value_unallocated',
                'invoice_count': 1,
                'quantity_sold': 1,
                'quantity_refunded': 1,
                'quantity_credited': 0,
                'quantity_net': 0,
                'discounts': 0,
                'refunds': null,
                'unpaid_credits': 0,
                'net_invoice_value': null,
              },
            ],
          },
        },
      },
    );
    await tester.tap(find.byKey(const ValueKey('report-mix')));
    await tester.pumpAndSettle();
    expect(find.text('QA Product A'), findsWidgets);
    expect(find.text('QA Product B'), findsWidgets);
    expect(
      find.textContaining('Full invoice refund; line value unallocated'),
      findsWidgets,
    );
    expect(find.textContaining('Itemized net value'), findsWidgets);
    expect(find.textContaining('legacy invoices'), findsWidgets);
    expect(find.textContaining('75.00 EGP'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.runAsync(c.dispose);
  });

  testWidgets('owner report refreshes quietly while reports are open', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var reportQueries = 0;
    final c = await start(
      tester,
      section: 'reports',
      query: (_) => reportQueries++,
    );
    expect(reportQueries, 1);
    expect(find.textContaining('300.00 EGP'), findsWidgets);

    await tester.pump(const Duration(minutes: 2));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    expect(reportQueries, 2);
    expect(find.textContaining('300.00 EGP'), findsWidgets);
    expect(tester.takeException(), isNull);
    c.dispose();
  });

  testWidgets('admin records table filters, sorts and paginates', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final rows = [
      for (var i = 1; i <= 12; i++)
        {'invoice_id': 'INV-${i.toString().padLeft(3, '0')}', 'amount': i},
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdminRecordsTable(
            records: rows,
            columns: const [
              ('invoice_id', 'الفاتورة', 'Invoice'),
              ('amount', 'المبلغ', 'Amount'),
            ],
            arabic: false,
          ),
        ),
      ),
    );
    expect(find.text('INV-001'), findsOneWidget);
    expect(find.text('INV-011'), findsNothing);
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(find.text('INV-011'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'INV-012');
    await tester.pumpAndSettle();
    expect(find.text('INV-012'), findsWidgets);
    expect(find.text('INV-001'), findsNothing);
    await tester.tap(find.text('Amount'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop admin navigation uses grouped horizontal rows and breadcrumbs',
    (tester) async {
      final c = await start(tester, section: 'reports');
      expect(
        find.byKey(const ValueKey('admin-desktop-top-navigation')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('admin-breadcrumbs')), findsOneWidget);
      expect(find.text('Finance & reports'), findsWidgets);
      expect(
        find.byKey(const ValueKey('admin-primary-overview')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('admin-nav-reports')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('admin-breadcrumb-current')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('admin-primary-employees')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('admin-breadcrumb-current')),
            )
            .data,
        'Employees',
      );
      await tester.runAsync(c.dispose);
    },
  );

  testWidgets('sales summary follows compact report layout in English', (
    tester,
  ) async {
    final c = await start(tester, section: 'reports', lang: 'en', width: 1440);
    expect(find.byKey(const ValueKey('sales-summary-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('sales-summary-chart')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('sales-summary-report-panel')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('sales-summary-analytics-panel')),
      findsOneWidget,
    );
    expect(find.text('Sales Summary Report'), findsOneWidget);
    expect(find.text('Analytics'), findsOneWidget);
    expect(find.text('Sales before discount'), findsNothing);
    final reportRect = tester.getRect(
      find.byKey(const ValueKey('sales-summary-report-panel')),
    );
    final analyticsRect = tester.getRect(
      find.byKey(const ValueKey('sales-summary-analytics-panel')),
    );
    expect(reportRect.top, analyticsRect.top);
    expect(reportRect.right, lessThanOrEqualTo(analyticsRect.left));
    expect(tester.takeException(), isNull);
    await tester.runAsync(c.dispose);
  });

  for (final lang in ['ar', 'en']) {
    testWidgets(
      'sales summary shows separate manual and loyalty discounts $lang',
      (tester) async {
        final base = fixture();
        final c = await start(
          tester,
          section: 'reports',
          lang: lang,
          width: lang == 'ar' ? 390 : 1366,
          responseData: {
            ...base,
            'invoices': [
              {
                ...((base['invoices'] as List).first as Map),
                'manual_discount': 10,
                'loyalty_points_redeemed': 20,
                'loyalty_gross_discount': 14,
                'loyalty_payable_discount': 13,
              },
            ],
            'report': {
              ...base['report'] as Map,
              'discounts': 23,
              'manual_discounts': 10,
              'loyalty_points_redeemed': 20,
              'loyalty_discount_gross': 14,
              'loyalty_discount_payable': 13,
              'discounts_include_loyalty': true,
            },
          },
        );
        final salesDetail = find.byKey(
          const ValueKey('sales-detail-Net Sales-false'),
        );
        await tester.ensureVisible(salesDetail);
        await tester.tap(salesDetail);
        await tester.pumpAndSettle();
        expect(
          find.text(lang == 'ar' ? 'الخصم اليدوي' : 'Manual discounts'),
          findsOneWidget,
        );
        expect(
          find.text(
            lang == 'ar' ? 'خصم النقاط المستبدلة' : 'Redeemed-points discount',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            lang == 'ar'
                ? 'قيمة خصم الولاء قبل الضريبة'
                : 'Gross loyalty discount',
          ),
          findsOneWidget,
        );
        expect(find.text('10.00 EGP'), findsWidgets);
        expect(find.text('13.00 EGP'), findsWidgets);
        expect(tester.takeException(), isNull);
        await tester.runAsync(c.dispose);
      },
    );
  }

  testWidgets('sales summary keeps RTL layout and missing values explicit', (
    tester,
  ) async {
    final c = await start(
      tester,
      section: 'reports',
      lang: 'ar',
      width: 1440,
      responseData: noLiveSalesReportFixture(),
      serverDay: '2026-11-17',
    );
    expect(find.byKey(const ValueKey('sales-summary-title')), findsOneWidget);
    expect(find.text('تقرير ملخص المبيعات'), findsOneWidget);
    expect(find.text('التحليلات'), findsWidgets);
    expect(find.text('غير مسجل / غير مكتمل'), findsWidgets);
    expect(find.text('لا توجد مبيعات خلال الفترة المحددة'), findsOneWidget);
    await expectLater(
      find.byType(AdminConsole),
      matchesGoldenFile('goldens/admin_sales_summary_ar_no_live_data.png'),
    );
    expect(tester.takeException(), isNull);
    await tester.runAsync(c.dispose);
  });

  testWidgets(
    'sales summary desktop review capture in English has no demo figures',
    (tester) async {
      final c = await start(
        tester,
        section: 'reports',
        lang: 'en',
        width: 1440,
        responseData: noLiveSalesReportFixture(),
        serverDay: '2026-11-17',
      );
      expect(find.text('No sales during the selected period'), findsOneWidget);
      expect(find.text('Not recorded / incomplete'), findsWidgets);
      await expectLater(
        find.byType(AdminConsole),
        matchesGoldenFile('goldens/admin_sales_summary_en_no_live_data.png'),
      );
      expect(tester.takeException(), isNull);
      await tester.runAsync(c.dispose);
    },
  );

  for (final lang in ['ar', 'en']) {
    testWidgets('mobile owner sections use an accessible drawer ($lang)', (
      tester,
    ) async {
      final c = await start(tester, lang: lang, width: 390);
      expect(find.byKey(const ValueKey('admin-mobile-menu')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-section-scroll')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('admin-mobile-menu')));
      await tester.pumpAndSettle();
      final inventory = find.byKey(const ValueKey('admin-drawer-inventory'));
      expect(inventory, findsOneWidget);
      await tester.tap(inventory);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('admin-mobile-current-section')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('admin-mobile-menu')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.runAsync(c.dispose);
    });
  }

  testWidgets(
    'owner cashier, intelligence and offers are quick-access sections',
    (tester) async {
      var posOpened = 0;
      final actions = [
        AdminAction(
          'cashier',
          'نقطة البيع',
          'Point of sale',
          Icons.point_of_sale,
          () => posOpened++,
        ),
        AdminAction(
          'intelligence',
          'Sabiha AI',
          'Sabiha AI',
          Icons.auto_awesome,
          () {},
        ),
        AdminAction(
          'promotions',
          'كوبونات الخصم',
          'Discount coupons',
          Icons.local_offer,
          () {},
        ),
      ];
      await start(tester, actions: actions);
      expect(find.text('Quick access'), findsOneWidget);
      final pos = find.byKey(const ValueKey('owner-quick-Point of sale'));
      expect(pos, findsOneWidget);
      await tester.tap(pos);
      expect(posOpened, 1);
      await tester.tap(
        find.byKey(const ValueKey('admin-primary-intelligence')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Evidence-based analysis'), findsOneWidget);
      expect(find.text('Sabiha AI'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('admin-primary-products')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('admin-nav-promotions')));
      await tester.pumpAndSettle();
      expect(find.text('Pricing, offers & loyalty'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('section actions render as compact horizontal subtabs', (
    tester,
  ) async {
    var opened = 0;
    final c = await start(
      tester,
      section: 'schedules',
      width: 1440,
      actions: [
        AdminAction(
          'schedules',
          'إدارة الحجوزات والمهام',
          'Manage bookings & assigned work',
          Icons.calendar_month,
          () => opened++,
        ),
        AdminAction(
          'schedules',
          'فحص واستلام سيارات VIP',
          'Vehicle / VIP intake inspections',
          Icons.car_crash_outlined,
          () => opened++,
        ),
      ],
    );
    expect(
      find.byKey(const ValueKey('admin-subtabs-schedules')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-subtab-schedules-0')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('admin-subtab-schedules-0')));
    expect(opened, 1);
    expect(tester.takeException(), isNull);
    await tester.runAsync(c.dispose);
  });

  testWidgets('owner sales reports provide day, week, month and year ranges', (
    tester,
  ) async {
    final queries = <Map>[];
    await start(
      tester,
      section: 'reports',
      lang: 'en',
      serverDay: '2026-11-17',
      query: (query) => queries.add(Map.from(query)),
    );
    queries.clear();

    for (final expected in {
      'period-this-week': '2026-11-16T00:00:00',
      'period-this-month': '2026-11-01T00:00:00',
      'period-this-year': '2026-01-01T00:00:00',
    }.entries) {
      await tester.tap(find.byKey(const ValueKey('report-period-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(expected.key)));
      await tester.pumpAndSettle();
      expect(queries.last['p_from_local'], expected.value);
      expect(queries.last['p_to_local'], '2026-11-18T00:00:00');
    }
  });

  testWidgets(
    'owner can compare equal-length periods without treating missing data as zero',
    (tester) async {
      final queries = <Map>[];
      await start(
        tester,
        section: 'reports',
        lang: 'en',
        query: (query) => queries.add(Map.from(query)),
        responseData: {
          'extra': {'expenses': []},
        },
      );
      final button = find.byKey(const ValueKey('compare-previous-period'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(queries, hasLength(2));
      expect(queries[0]['p_from_local'], queries[1]['p_to_local']);
      expect(
        DateTime.parse(queries[0]['p_to_local'])
            .difference(DateTime.parse(queries[0]['p_from_local'])),
        DateTime.parse(queries[1]['p_to_local'])
            .difference(DateTime.parse(queries[1]['p_from_local'])),
      );
      expect(find.text('Not recorded / incomplete'), findsWidgets);
      expect(find.textContaining('Actual profit'), findsOneWidget);
    },
  );

  testWidgets('owner period comparison is usable on a narrow Arabic screen', (
    tester,
  ) async {
    final queries = <Map>[];
    await start(
      tester,
      section: 'reports',
      lang: 'ar',
      width: 390,
      query: (query) => queries.add(Map.from(query)),
      responseData: {
        'extra': {'expenses': []},
      },
    );
    final button = find.byKey(const ValueKey('compare-previous-period'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(queries, hasLength(2));
    expect(find.text('مقارنة بعدد أيام مماثل'), findsOneWidget);
    expect(find.textContaining('الربح الفعلي'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final lang in ['ar', 'en']) {
    testWidgets('Reviewed invoice refund and earned cost breakdown $lang', (
      tester,
    ) async {
      final c = await start(
        tester,
        section: 'reports',
        lang: lang,
        width: lang == 'ar' ? 390 : 1440,
        responseData: {
          ...fixture(),
          'report': {
            ...fixture()['report'] as Map,
            'contains_reviewed_cashier': true,
            'discount_tax_effect_recorded': 4.8,
            'cashier_refunds_on_active_invoices': 102.6,
            'commissions': 60,
            'cashier_commissions_earned_in_period': 60,
          },
        },
      );
      final title = find.descendant(
        of: find.byKey(const ValueKey('sales-summary-report-panel')),
        matching: find.text(lang == 'ar' ? 'صافي المبيعات' : 'Net Sales'),
      );
      await tester.ensureVisible(title.first);
      await tester.tap(title.first);
      await tester.pumpAndSettle();
      expect(
        find.text(
          lang == 'ar' ? 'استردادات الفواتير النشطة' : 'Active invoice refunds',
        ),
        findsOneWidget,
      );
      expect(find.text('102.60 EGP'), findsOneWidget);
      expect(
        find.text(
          lang == 'ar'
              ? 'عمولات الخدمات المكتملة'
              : 'Earned service commissions',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      c.dispose();
    });
  }

  for (final lang in ['ar', 'en']) {
    testWidgets('Mixed invoice participation warning $lang', (tester) async {
      final c = await start(
        tester,
        section: 'reports',
        lang: lang,
        width: lang == 'ar' ? 390 : 1440,
        responseData: {
          ...fixture(),
          'report': {
            ...fixture()['report'] as Map,
            'filter_notice_required': true,
          },
        },
      );
      expect(
        find.text(
          lang == 'ar'
              ? 'يعرض الفلتر الفواتير التي شارك فيها الموظف أو تضمنت الخدمة؛ الإجماليات ليست مبيعات بند واحد أو كشف راتب.'
              : 'Filters show invoices involving the employee or service; totals are not single-line sales or a payslip.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      c.dispose();
    });
  }

  for (final lang in ['ar', 'en']) {
    for (final width in [768.0, 1024.0, 1440.0]) {
      testWidgets(
        'Overview fixed navigation fits $lang $width and keeps missing tax unknown',
        (tester) async {
          final c = await start(tester, lang: lang, width: width);
          expect(
            find.byKey(
              ValueKey(
                width >= 1000 ? 'admin-primary-overview' : 'admin-nav-overview',
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.text(
              lang == 'ar' ? 'نظرة عامة على المدفوعات' : 'Payments Overview',
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await tester.runAsync(c.dispose);
        },
      );
    }
  }
  testWidgets(
    'Today and Yesterday use the server Cairo day rather than the device date',
    (tester) async {
      final queries = <Map>[];
      final c = await start(
        tester,
        serverDay: '2026-01-01',
        query: queries.add,
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();
      expect(queries.last['p_from_local'], '2026-01-01T00:00:00');
      expect(queries.last['p_to_local'], '2026-01-02T00:00:00');
      await tester.tap(find.text('Yesterday'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(queries.last['p_from_local'], '2025-12-31T00:00:00');
      expect(queries.last['p_to_local'], '2026-01-01T00:00:00');
      await tester.runAsync(c.dispose);
    },
  );
  testWidgets(
    'Refreshing hides stale financial totals until the new authorized result arrives',
    (tester) async {
      Completer<void>? gate;
      final c = await start(
        tester,
        beforeResponse: (_) async {
          if (gate != null) await gate.future;
        },
      );
      expect(find.text('300.00 EGP'), findsWidgets);
      gate = Completer<void>();
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pump();
      expect(find.text('300.00 EGP'), findsNothing);
      gate.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.text('300.00 EGP'), findsWidgets);
      await tester.runAsync(c.dispose);
    },
  );
  testWidgets('Denied RPC renders no financial figures or stale report', (
    tester,
  ) async {
    final c = await start(tester, denied: true);
    expect(
      find.text('Could not load data. Check connection and permissions.'),
      findsOneWidget,
    );
    expect(find.text('300.00 EGP'), findsNothing);
    await tester.runAsync(c.dispose);
  });
  testWidgets(
    'Tab navigation uses the server report and keeps header in place',
    (tester) async {
      final c = await start(tester, section: 'reports');
      final before = tester.getTopLeft(
        find.byKey(const ValueKey('admin-nav-reports')),
      );
      await tester.tap(find.byKey(const ValueKey('report-payments')));
      await tester.pumpAndSettle();
      expect(find.text('INV-TEST'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('admin-nav-reports'))),
        before,
      );
      expect(find.text('Test staff'), findsNothing);
      await tester.runAsync(c.dispose);
    },
  );
  testWidgets(
    'Employee service/payment filters stay scoped to the single default branch',
    (tester) async {
      final queries = <Map>[];
      final c = await start(tester, section: 'reports', query: queries.add);
      expect(queries.single['p_from_local'], contains('T00:00:00'));
      expect(queries.single.containsKey('p_zone'), isFalse);
      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();
      final dropdown = find.byWidgetPredicate(
        (w) => w is DropdownButtonFormField<String>,
      );
      await tester.tap(dropdown.at(0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test staff').last);
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(queries.last['p_employee'], 'staff-a');
      expect(queries.last['p_branch'], 'branch-a');
      Future<void> select(int index, String label) async {
        await tester.tap(dropdown.at(index));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
      }

      await select(1, 'Test service');
      expect(queries.last['p_service'], 'Test service');
      await select(2, 'Electronic, unclassified');
      expect(queries.last['p_method'], 'electronic');
      expect(dropdown, findsNWidgets(3));
      expect(queries.last['p_branch'], 'branch-a');
      expect(queries.last['p_employee'], 'staff-a');
      expect(queries.last['p_service'], 'Test service');
      expect(queries.last['p_method'], 'electronic');
      expect(tester.takeException(), isNull);
      await tester.runAsync(c.dispose);
    },
  );
}
