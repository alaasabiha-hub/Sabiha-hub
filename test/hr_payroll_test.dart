import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/hr_payroll.dart';

class FakeHr implements HrGateway {
  final calls = <String>[];
  final payloads = <Map<String, dynamic>>[];
  final activityQueries = <({DateTime from, DateTime to, String? staffId})>[];
  final shiftCalls = <String>[];
  final shiftPayloads = <Map<String, dynamic>>[];
  final allocationCalls = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> shiftRows = [];
  List<Map<String, dynamic>> branches = [
    {'branch_id': 'branch-1', 'name_en': 'Main', 'name_ar': 'الرئيسي'},
  ];
  List<Map<String, dynamic>> payrollRows = [];
  List<Map<String, dynamic>> activityRows = [];
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? readHandler;
  bool failClockOnce = false;
  @override
  Future<Map<String, dynamic>> action(
    String action,
    Map<String, dynamic> data,
  ) async {
    calls.add(action);
    payloads.add(Map<String, dynamic>.from(data));
    if (action == 'clock_in' && failClockOnce) {
      failClockOnce = false;
      throw Exception('Connection interrupted');
    }
    if (action == 'read' && readHandler != null) {
      return readHandler!(Map<String, dynamic>.from(data));
    }
    return {
      'staff': [],
      'branches': branches,
      'employment': null,
      'attendance': [],
      'leave': [],
      'adjustments': [],
      'payroll': payrollRows,
    };
  }

  @override
  Future<Map<String, dynamic>> recordBranchAllocation({
    required String requestId,
    required String payrollId,
    required List<Map<String, dynamic>> allocations,
    required String reason,
  }) async {
    allocationCalls.add({
      'request_id': requestId,
      'payroll_id': payrollId,
      'allocations': allocations,
      'reason': reason,
    });
    payrollRows = [
      for (final row in payrollRows)
        if (row['id'] == payrollId)
          {
            ...row,
            'branch_allocation_override': {
              'allocations': allocations,
              'reason': reason,
              'recorded_by': 'owner-1',
            },
          }
        else
          row,
    ];
    return {
      'payroll_id': payrollId,
      'allocations': allocations,
      'reason': reason,
    };
  }

  @override
  Future<Map<String, dynamic>> shiftContext(
    String? branchId,
    DateTime from,
    DateTime to,
  ) async => {
    'branch_id': branchId ?? 'branch-1',
    'time_zone': 'Africa/Cairo',
    'branches': [
      {'branch_id': 'branch-1', 'name_en': 'Main', 'name_ar': 'الرئيسي'},
    ],
    'staff': [
      {'staff_id': 'staff-1', 'full_name': 'QA Employee'},
    ],
    'shifts': shiftRows,
    'limitations': ['roster_is_owner_scheduled_not_proof_of_attendance'],
  };

  @override
  Future<Map<String, dynamic>> scheduleShift({
    required String requestId,
    required String branchId,
    required String staffId,
    required String startLocal,
    required String endLocal,
    required String reason,
  }) async {
    shiftCalls.add('schedule');
    shiftPayloads.add({
      'request_id': requestId,
      'branch_id': branchId,
      'staff_id': staffId,
      'start_local': startLocal,
      'end_local': endLocal,
      'reason': reason,
    });
    return {'shift_id': 'shift-1'};
  }

  @override
  Future<Map<String, dynamic>> cancelShift({
    required String requestId,
    required String shiftId,
    required String reason,
  }) async {
    shiftCalls.add('cancel');
    shiftPayloads.add({
      'request_id': requestId,
      'shift_id': shiftId,
      'reason': reason,
    });
    return {'shift_id': shiftId, 'status': 'cancelled'};
  }

  @override
  Future<List<Map<String, dynamic>>> completedWork(
    DateTime from,
    DateTime to, {
    String? staffId,
  }) async {
    activityQueries.add((from: from, to: to, staffId: staffId));
    return activityRows;
  }
}

void main() {
  test('request identifiers are unique valid v4 UUIDs', () {
    final ids = List.generate(100, (_) => hrRequestId());
    expect(ids.toSet().length, 100);
    for (final id in ids) {
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(id),
        isTrue,
      );
    }
  });
  testWidgets(
    'employee sees own attendance and explicit missing compensation',
    (tester) async {
      final fake = FakeHr();
      await tester.pumpWidget(
        MaterialApp(
          home: HrPayrollScreen(
            client: SupabaseClient(
              'http://localhost:54321',
              'test',
              authOptions: const AuthClientOptions(autoRefreshToken: false),
            ),
            gateway: fake,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('No compensation configured. Payroll is blocked.'),
        findsOneWidget,
      );
      expect(find.text('Configure employment'), findsNothing);
      await tester.tap(find.text('Clock in now'));
      await tester.pumpAndSettle();
      expect(fake.calls, ['read', 'clock_in', 'read']);
      expect(fake.payloads[1]['branch_id'], 'branch-1');
      expect(find.text('Approve closed payroll period'), findsNothing);
    },
  );

  testWidgets('late HR read cannot replace a newer refresh result', (
    tester,
  ) async {
    final fake = FakeHr();
    final pending = <Completer<Map<String, dynamic>>>[];
    Map<String, dynamic> readResult(double salary) => {
      'staff': [
        {'user_id': 'staff-a', 'full_name': 'QA Staff A'},
        {'user_id': 'staff-b', 'full_name': 'QA Staff B'},
      ],
      'branches': fake.branches,
      'employment': {
        'salary': salary,
        'currency': 'EGP',
        'commission_percent': 0,
        'starts_on': '2026-01-01',
      },
      'attendance': [],
      'leave': [],
      'adjustments': [],
      'payroll': [],
    };
    fake.readHandler = (_) {
      if (pending.isEmpty) return Future.value(readResult(6000));
      final completer = Completer<Map<String, dynamic>>();
      pending.add(completer);
      return completer.future;
    };

    await tester.pumpWidget(
      MaterialApp(
        home: HrPayrollScreen(
          owner: true,
          client: SupabaseClient(
            'http://localhost:54321',
            'test',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
          gateway: fake,
        ),
      ),
    );
    await tester.pumpAndSettle();
    fake.readHandler = (_) {
      final completer = Completer<Map<String, dynamic>>();
      pending.add(completer);
      return completer.future;
    };
    final refresh = find.byKey(const Key('hr-refresh'));
    await tester.tap(refresh);
    await tester.pump();
    await tester.tap(refresh);
    await tester.pump();
    expect(pending.length, 2);

    pending[1].complete(readResult(2000));
    await tester.pumpAndSettle();
    pending[0].complete(readResult(1000));
    await tester.pumpAndSettle();

    final salaryLabels = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? '')
        .where((text) => text.contains('Base salary'))
        .toList();
    expect(salaryLabels, hasLength(1));
    expect(salaryLabels.single, contains('2000.0 EGP'));
    expect(salaryLabels.single, isNot(contains('1000.0 EGP')));
    expect(tester.takeException(), isNull);
  });
  testWidgets('employee chooses an authorized branch before clock-in', (
    tester,
  ) async {
    final fake = FakeHr()
      ..branches = [
        {'branch_id': 'branch-1', 'name_en': 'Main', 'name_ar': 'الرئيسي'},
        {'branch_id': 'branch-2', 'name_en': 'East', 'name_ar': 'الشرقي'},
      ];
    await tester.pumpWidget(
      MaterialApp(
        home: HrPayrollScreen(
          client: SupabaseClient(
            'http://localhost:54321',
            'test',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
          gateway: fake,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clock in now'));
    await tester.pumpAndSettle();
    expect(find.text('Select attendance branch'), findsOneWidget);
    await tester.tap(find.text('East'));
    await tester.pumpAndSettle();
    expect(fake.payloads[1]['branch_id'], 'branch-2');
    expect(fake.calls, ['read', 'clock_in', 'read']);
  });
  testWidgets('retry preserves request identity after an uncertain response', (
    tester,
  ) async {
    final fake = FakeHr()..failClockOnce = true;
    await tester.pumpWidget(
      MaterialApp(
        home: HrPayrollScreen(
          client: SupabaseClient(
            'http://localhost:54321',
            'test',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
          gateway: fake,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clock in now'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hr-error')), findsOneWidget);
    await tester.tap(find.text('Clock in now'));
    await tester.pumpAndSettle();
    final attempts = [
      for (var i = 0; i < fake.calls.length; i++)
        if (fake.calls[i] == 'clock_in') fake.payloads[i],
    ];
    expect(attempts.length, 2);
    expect(attempts[0]['request_id'], attempts[1]['request_id']);
  });
  testWidgets(
    'completed vehicle panel reads real activity and period filters',
    (tester) async {
      final fake = FakeHr()
        ..activityRows = [
          {
            'order_id': 'order-1',
            'plate_number': 'QA-123',
            'vehicle_type': 'Sedan',
            'service_name': 'Wash',
            'completed_at': '2026-11-19T10:00:00Z',
            'commission': 25,
          },
        ];
      await tester.pumpWidget(
        MaterialApp(
          home: HrPayrollScreen(
            client: SupabaseClient(
              'http://localhost:54321',
              'test',
              authOptions: const AuthClientOptions(autoRefreshToken: false),
            ),
            gateway: fake,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Completed cars: 1'), findsOneWidget);
      expect(find.textContaining('QA-123 · Wash'), findsOneWidget);
      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      expect(fake.activityQueries.last.from.hour, 0);
      expect(fake.activityQueries.last.from.minute, 0);
      expect(fake.activityQueries.last.from.second, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Arabic mobile shows own attendance with RTL direction', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: HrPayrollScreen(
          client: SupabaseClient(
            'http://localhost:54321',
            'test',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
          gateway: FakeHr(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('الموظفون والرواتب'), findsOneWidget);
    expect(find.text('تسجيل الحضور الآن'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('تسجيل الحضور الآن'))),
      TextDirection.rtl,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'owner sees compensation controls on narrow screen without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: HrPayrollScreen(
            client: SupabaseClient(
              'http://localhost:54321',
              'test',
              authOptions: const AuthClientOptions(autoRefreshToken: false),
            ),
            owner: true,
            gateway: FakeHr(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Configure employment'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Configure employment'));
      await tester.pumpAndSettle();
      expect(find.text('Employment terms'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'owner sees branch shift roster and creates an audited-plan request',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fake = FakeHr();
      await tester.pumpWidget(
        MaterialApp(
          home: HrPayrollScreen(
            client: SupabaseClient(
              'http://localhost:54321',
              'test',
              authOptions: const AuthClientOptions(autoRefreshToken: false),
            ),
            owner: true,
            gateway: fake,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Branch shift roster · next 14 days'), findsOneWidget);
      expect(find.textContaining('Africa/Cairo'), findsWidgets);
      await tester.tap(find.text('Schedule shift'));
      await tester.pumpAndSettle();
      expect(find.text('Schedule a staff shift'), findsOneWidget);
      await tester.tap(find.text('Save shift'));
      await tester.pumpAndSettle();
      expect(fake.shiftCalls, ['schedule']);
      expect(fake.shiftPayloads.single['branch_id'], 'branch-1');
      expect(fake.shiftPayloads.single['staff_id'], 'staff-1');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('owner roster controls fit Arabic RTL mobile', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: HrPayrollScreen(
          client: SupabaseClient(
            'http://localhost:54321',
            'test',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
          owner: true,
          gateway: FakeHr(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('جدول ورديات الفرع · 14 يومًا'), findsOneWidget);
    expect(find.text('جدولة وردية'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('جدولة وردية'))),
      TextDirection.rtl,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('owner saves payroll branch allocation with a required reason', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fake = FakeHr()
      ..branches = [
        {'branch_id': 'branch-1', 'name_en': 'Main', 'name_ar': 'الرئيسي'},
        {'branch_id': 'branch-2', 'name_en': 'East', 'name_ar': 'الشرقي'},
      ]
      ..payrollRows = [
        {
          'id': 'payroll-1',
          'from_date': '2026-02-01',
          'to_date': '2026-02-28',
          'paid_amount': 0,
          'remaining_amount': 100,
          'snapshot': {
            'net': 100,
            'base_earned': 100,
            'commission': 0,
            'adjustments': -10,
            'actual_minutes': 60,
            'scheduled_minutes': 120,
            'commission_lines': <Map<String, dynamic>>[],
            'currency': 'EGP',
            'branch_allocation': {
              'rows': [
                {
                  'branch_id': 'branch-1',
                  'actual_minutes': 60,
                  'base_amount': 60,
                  'adjustment_amount': -6,
                },
                {
                  'branch_id': 'branch-2',
                  'actual_minutes': 40,
                  'base_amount': 40,
                  'adjustment_amount': -4,
                },
              ],
              'unallocated_base': 40,
            },
          },
        },
      ];
    await tester.pumpWidget(
      MaterialApp(
        home: HrPayrollScreen(
          client: SupabaseClient(
            'http://localhost:54321',
            'test',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
          owner: true,
          gateway: fake,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -2400));
    await tester.pumpAndSettle();
    expect(find.text('Approved payroll'), findsOneWidget);
    await tester.pumpAndSettle();
    final period = find.textContaining('2026-02-01');
    await tester.ensureVisible(period);
    await tester.tap(period);
    await tester.pumpAndSettle();
    final edit = find.text('Allocate salary by branch');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final amountFields = find.byType(TextFormField);
    expect(amountFields, findsNWidgets(5));
    await tester.enterText(amountFields.at(0), '55');
    await tester.enterText(amountFields.at(1), '-6');
    await tester.enterText(amountFields.at(2), '45');
    await tester.enterText(amountFields.at(3), '-4');
    await tester.enterText(
      amountFields.at(4),
      'Attendance review and owner adjustment',
    );
    await tester.tap(find.text('Save audited allocation'));
    await tester.pumpAndSettle();
    expect(fake.allocationCalls, hasLength(1));
    expect(fake.allocationCalls.single['payroll_id'], 'payroll-1');
    expect(
      fake.allocationCalls.single['reason'],
      'Attendance review and owner adjustment',
    );
    expect(
      (fake.allocationCalls.single['allocations'] as List).map((row) {
        final allocation = row as Map;
        return [allocation['base_amount'], allocation['adjustment_amount']];
      }),
      [
        [55.0, -6.0],
        [45.0, -4.0],
      ],
    );
    expect(
      find.text('Owner adjustment: Attendance review and owner adjustment'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
