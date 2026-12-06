import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/free_owner_assistant.dart';
import 'package:sabiha_hub/owner_business_insights.dart';

class InsightsTestAuth extends GoTrueClient {
  InsightsTestAuth()
    : super(url: 'http://127.0.0.1:54321/auth/v1', autoRefreshToken: false);
  final events = StreamController<AuthState>.broadcast();
  final user = User(
    id: 'owner',
    appMetadata: {},
    userMetadata: {},
    aud: 'authenticated',
    createdAt: '2026-11-15T00:00:00Z',
  );
  @override
  User? get currentUser => user;
  @override
  Session? get currentSession =>
      Session(accessToken: 'test', tokenType: 'bearer', user: user);
  @override
  Stream<AuthState> get onAuthStateChange => events.stream;
}

class InsightsTestClient extends SupabaseClient {
  InsightsTestClient(this.fake, http.Client httpClient)
    : super(
        'http://localhost:54321',
        'test',
        accessToken: () async => 'test',
        httpClient: httpClient,
      );
  final InsightsTestAuth fake;
  @override
  GoTrueClient get auth => fake;
}

const branchA = '00000000-0000-4000-8000-0000000000a1';
const branchB = '00000000-0000-4000-8000-0000000000b2';

void main() {
  Future<void> open(
    WidgetTester t, {
    String locale = 'en',
    bool denied = false,
    bool empty = false,
    List<String>? rpcCalls,
  }) async {
    t.view.physicalSize = const Size(390, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final auth = InsightsTestAuth();
    addTearDown(auth.events.close);
    late SupabaseClient client;
    await t.runAsync(() async {
      client = InsightsTestClient(
        auth,
        MockClient((r) async {
          if (r.url.path.endsWith('/business_branches')) {
            return http.Response(
              jsonEncode([
                {
                  'branch_id': branchA,
                  'name_ar': 'الفرع الرئيسي',
                  'name_en': 'Main branch',
                  'is_default': true,
                },
                {
                  'branch_id': branchB,
                  'name_ar': 'فرع آخر',
                  'name_en': 'Other branch',
                  'is_default': false,
                },
              ]),
              200,
              headers: {'content-type': 'application/json'},
              request: r,
            );
          }
          final function = r.url.path.split('/').last;
          rpcCalls?.add('$function:${jsonDecode(r.body)['p_branch']}');
          final request = jsonDecode(r.body) as Map<String, dynamic>;
          if (function == 'get_owner_inventory_replenishment_recommendations' ||
              function == 'get_owner_staffing_demand_recommendations') {
            return http.Response(
              '{"code":"42501","message":"Owner required"}',
              403,
              headers: {'content-type': 'application/json'},
              request: r,
            );
          }
          if (!{
            'get_owner_business_insights_for_branch',
            'get_owner_employee_service_evidence_for_branch',
          }.contains(function)) {
            throw StateError('Unexpected evidence RPC: $function');
          }
          if (function == 'get_owner_employee_service_evidence_for_branch') {
            return http.Response(
              jsonEncode({
                'branch_id': request['p_branch'],
                'scope': 'selected_active_branch',
                'branch_name_ar': 'الفرع الرئيسي',
                'branch_name_en': request['p_branch'] == branchA
                    ? 'Main branch'
                    : 'Other branch',
                'employees': [
                  {
                    'employee_id': 'employee-1',
                    'employee_name': request['p_branch'] == branchA
                        ? 'Main Branch Employee'
                        : 'Other Branch Employee',
                    'assigned_completed_services': 7,
                    'review_count': 2,
                    'average_stars': null,
                    'rating_suppressed': true,
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
              request: r,
            );
          }
          return http.Response(
            jsonEncode(
              denied
                  ? {'code': '42501', 'message': 'Owner required'}
                  : {
                      'branch_id': request['p_branch'],
                      'scope': 'selected_active_branch',
                      'as_of': '2026-11-14T10:00:00Z',
                      'billed_revenue_basis': 'active_invoice_issue_window_net_cashier_line_refunds',
                      'metrics': empty
                          ? []
                          : [
                              {
                                'code': 'billed_revenue',
                                'value': 47.25,
                                'unit': 'EGP',
                                'source': 'business_invoices',
                                'count': 1,
                                'basis': 'window',
                              },
                              {
                                'code': 'average_review_stars',
                                'value': null,
                                'unit': 'stars',
                                'source': 'employee_service_reviews',
                                'count': 0,
                                'basis': 'window',
                              },
                            ],
                      'insights': [],
                      'limitations': [
                        'incomplete_costs_no_actual_profit',
                        'no_marketing_attribution',
                        'no_forecast_or_causal_inference',
                      ],
                    },
            ),
            denied ? 403 : 200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }),
      );
    });
    addTearDown(() async {
      await t.runAsync(client.dispose);
    });
    await t.pumpWidget(
      MaterialApp(
        locale: Locale(locale),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerBusinessInsightsScreen(client: client),
      ),
    );
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pumpAndSettle();
  }

  for (final locale in ['ar', 'en']) {
    testWidgets(
      'Evidence overview $locale narrow uses actual provenance and unknown',
      (t) async {
        await open(t, locale: locale);
        expect(find.textContaining('47.25'), findsOneWidget);
        expect(
          find.textContaining(
            locale == 'ar' ? 'لا يمثل الربح' : 'is not profit',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            locale == 'ar'
                ? 'صافي قيمة الفواتير النشطة'
                : 'Net active invoice value',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('business_invoices'), findsOneWidget);
        expect(
          find.text(locale == 'ar' ? 'غير متاح' : 'Unavailable'),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            locale == 'ar' ? 'قواعد وصفية' : 'Descriptive rules',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('2026-11-14T10:00:00Z'), findsNothing);
        expect(
          find.textContaining(
            locale == 'ar'
                ? '14 نوفمبر 2026 · 10:00 ص UTC'
                : '14 November 2026 · 10:00 AM UTC',
          ),
          findsOneWidget,
        );
        final period = t
            .widget<Text>(find.byKey(const ValueKey('owner-insights-period')))
            .data!;
        expect(period, startsWith(locale == 'ar' ? 'من: ' : 'From: '));
        expect(period, contains(locale == 'ar' ? '\nإلى: ' : '\nTo: '));
        expect(period, isNot(contains(' — ')));
        await t.scrollUntilVisible(
          find.byKey(const ValueKey('owner-staff-service-evidence')),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Main Branch Employee'), findsOneWidget);
        expect(find.textContaining('7'), findsWidgets);
        expect(
          find.textContaining(
            locale == 'ar' ? 'عينة غير كافية' : 'Insufficient sample',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('2 ★'), findsNothing);
        await t.scrollUntilVisible(
          find.byKey(const ValueKey('free-owner-assistant')),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.byKey(const ValueKey('free-owner-assistant')),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            locale == 'ar' ? 'مزود AI خارجي' : 'external AI provider',
          ),
          findsNothing,
        );
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets('Owner denied exposes no evidence', (t) async {
    await open(t, denied: true);
    expect(find.text('Owner access is required'), findsOneWidget);
    expect(find.textContaining('business_invoices'), findsNothing);
  });
  testWidgets('Empty evidence has explicit state', (t) async {
    await open(t, empty: true);
    expect(find.textContaining('No evidence records'), findsOneWidget);
    expect(find.textContaining('47.25'), findsNothing);
  });

  testWidgets('selected branch scopes report and employee evidence together', (
    t,
  ) async {
    final calls = <String>[];
    await open(t, rpcCalls: calls);
    await t.scrollUntilVisible(
      find.byKey(const ValueKey('owner-staff-service-evidence')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Main Branch Employee'), findsOneWidget);
    expect(find.text('Other Branch Employee'), findsNothing);

    final selector = t.widget<DropdownButtonFormField<String>>(
      find.byKey(const ValueKey('owner-insights-branch')),
    );
    selector.onChanged!(branchB);
    await t.pumpAndSettle();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.byKey(const ValueKey('owner-staff-service-evidence')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Other Branch Employee'), findsOneWidget);
    expect(find.text('Main Branch Employee'), findsNothing);
    expect(calls, contains('get_owner_business_insights_for_branch:$branchB'));
    expect(
      calls,
      contains('get_owner_employee_service_evidence_for_branch:$branchB'),
    );
    expect(
      t
          .widget<FreeOwnerAssistantPanel>(find.byType(FreeOwnerAssistantPanel))
          .selectedBranchId,
      branchB,
      reason: 'the assistant inherits the same branch selected for evidence',
    );
    expect(find.byKey(const ValueKey('free-owner-branch')), findsNothing);
    expect(t.takeException(), isNull);
  });
}
