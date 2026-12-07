import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:sabiha_hub/employee_admin.dart';

class FakeEmployeeAdminGateway implements EmployeeAdminGateway {
  final calls = <({String action, EmployeeMap data})>[];
  Completer<EmployeeMap>? inviteCompleter;
  String? pinSetError;
  final records = <EmployeeMap>[
    {
      'user_id': '11111111-1111-4111-8111-111111111111',
      'full_name': 'QA Staff',
      'email': 'staff@example.test',
      'phone': '+201000000000',
      'job_title': 'Cashier',
      'role': 'employee',
      'permissions': {'cashier': true},
      'is_active': true,
      'email_confirmed': true,
      'auth_banned': false,
      'branches': [
        {'branch_id': '22222222-2222-4222-8222-222222222222'},
      ],
      'employment': {'salary': 5000, 'commission_percent': 2},
    },
  ];
  final operationalRecords = <EmployeeMap>[];
  final pinRecords = <EmployeeMap>[];
  final terminalRecords = <EmployeeMap>[];

  @override
  Future<EmployeeMap> action(String action, EmployeeMap data) async {
    calls.add((action: action, data: Map<String, dynamic>.from(data)));
    if (action == 'invite' && inviteCompleter != null) {
      return inviteCompleter!.future;
    }
    if (action == 'list') {
      return {
        'staff': records.map((row) => Map<String, dynamic>.from(row)).toList(),
        'operational_workers': operationalRecords
            .map((row) => Map<String, dynamic>.from(row))
            .toList(),
        'branches': [
          {
            'branch_id': '22222222-2222-4222-8222-222222222222',
            'name_ar': 'فرع QA',
            'name_en': 'QA Branch',
          },
        ],
      };
    }
    if (action == 'pin_list') {
      return {
        'result': {
          'pins': pinRecords
              .map((row) => Map<String, dynamic>.from(row))
              .toList(),
        },
      };
    }
    if (action == 'terminal_list') {
      return {
        'terminals': terminalRecords
            .map((row) => Map<String, dynamic>.from(row))
            .toList(),
      };
    }
    if (action == 'terminal_set_idle_timeout') {
      final index = terminalRecords.indexWhere(
        (row) => row['terminal_id'] == data['terminal_id'],
      );
      if (index >= 0) {
        terminalRecords[index] = {
          ...terminalRecords[index],
          'idle_timeout_seconds': data['idle_timeout_seconds'],
        };
      }
      return {
        'result': {
          'terminal_id': data['terminal_id'],
          'idle_timeout_seconds': data['idle_timeout_seconds'],
          'server_pin_session_expiry_unchanged': true,
        },
      };
    }
    if (action == 'pin_set') {
      if (pinSetError != null) throw StateError(pinSetError!);
      pinRecords.removeWhere((row) => row['worker_id'] == data['worker_id']);
      pinRecords.add({
        'worker_id': data['worker_id'],
        'is_active': true,
        'permissions': data['permissions'],
      });
      return {
        'result': {'ok': true, 'worker_id': data['worker_id']},
        'one_time_pin': data['pin'] ?? '482731',
      };
    }
    if (action == 'invite') {
      final id = '33333333-3333-4333-8333-333333333333';
      records.add({
        ...data,
        'user_id': id,
        'email_confirmed': false,
        'auth_banned': false,
        'is_active': true,
        'branches': [
          {'branch_id': '22222222-2222-4222-8222-222222222222'},
        ],
        'permissions': data['permissions'],
        'employment': {
          'salary': data['salary'],
          'commission_percent': data['commission_percent'],
        },
      });
      return {
        'result': {'user_id': id},
        'message': 'Invitation sent.',
      };
    }
    if (action == 'update') {
      final i = records.indexWhere((e) => e['user_id'] == data['user_id']);
      records[i] = {
        ...records[i],
        ...data,
        'employment': {
          'salary': data['salary'],
          'commission_percent': data['commission_percent'],
        },
      };
    }
    if (action == 'operational_create') {
      final id = '44444444-4444-4444-8444-444444444444';
      operationalRecords.add({
        ...data,
        'worker_id': id,
        'is_active': true,
        'is_test_fixture': data['is_test_fixture'] == true,
        'linked_auth_user_id': null,
      });
      return {
        'result': {'worker_id': id},
        'message': 'Operational worker saved.',
      };
    }
    if (action == 'operational_update') {
      final i = operationalRecords.indexWhere(
        (e) => e['worker_id'] == data['worker_id'],
      );
      operationalRecords[i] = {...operationalRecords[i], ...data};
    }
    return {'message': 'ok'};
  }

  @override
  Future<String> uploadAvatar(
    String userId,
    Uint8List bytes,
    String extension,
  ) async => '$userId/test.$extension';
}

Widget appFor(FakeEmployeeAdminGateway gateway) {
  final client = SupabaseClient(
    'https://qa.example.test',
    'publishable-test-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  return MaterialApp(
    locale: const Locale('en'),
    supportedLocales: const [Locale('en'), Locale('ar')],
    home: EmployeeAdminScreen(client: client, gateway: gateway),
  );
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  testWidgets('lists employee status, permissions and branch', (tester) async {
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway();
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();
    final errorFinder = find.byKey(const Key('employee-admin-error'));
    if (errorFinder.evaluate().isNotEmpty) {
      debugPrint(tester.widget<Text>(errorFinder).data);
    }

    expect(find.text('QA Staff'), findsOneWidget);
    expect(find.text('staff@example.test'), findsOneWidget);
    expect(find.text('Cashier & sales'), findsOneWidget);
    expect(find.textContaining('QA Branch'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(gateway.calls.first.action, 'list');
  });

  testWidgets('owner sees when paired branch has no active cashier PIN', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway()
      ..terminalRecords.add({
        'terminal_id': '55555555-5555-4555-8555-555555555555',
        'branch_id': '22222222-2222-4222-8222-222222222222',
        'device_label': 'QA cashier',
        'is_active': true,
      });
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();

    final warning = find.byKey(const Key('owner-terminal-missing-cashier-pin'));
    expect(warning, findsOneWidget);
    expect(
      find.textContaining(
        'No active worker has a cashier PIN for this branch.',
      ),
      findsOneWidget,
    );
    expect(find.text('QA cashier · Active'), findsOneWidget);
  });

  testWidgets('owner can disable idle lock only after an explicit warning', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const terminalId = '55555555-5555-4555-8555-555555555555';
    final gateway = FakeEmployeeAdminGateway()
      ..terminalRecords.add({
        'terminal_id': terminalId,
        'branch_id': '22222222-2222-4222-8222-222222222222',
        'device_label': 'QA cashier',
        'is_active': true,
        'idle_timeout_seconds': 300,
      });
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();

    final settings = find.byKey(Key('cashier-terminal-idle-$terminalId'));
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(find.text('After 5 minutes'), findsOneWidget);
    expect(find.textContaining('server PIN session'), findsOneWidget);

    await tester.tap(find.text('After 5 minutes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Never').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('cashier-terminal-idle-timeout-save')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Disable the inactivity lock?'), findsOneWidget);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    final saved = gateway.calls.singleWhere(
      (call) => call.action == 'terminal_set_idle_timeout',
    );
    expect(saved.data['terminal_id'], terminalId);
    expect(saved.data['idle_timeout_seconds'], 0);
    expect(find.textContaining('Idle lock: Disabled'), findsOneWidget);
  });

  testWidgets(
    'idle-lock menu exposes all presets and a bounded custom duration',
    (tester) async {
      tester.view.physicalSize = const Size(900, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const terminalId = '55555555-5555-4555-8555-555555555555';
      final gateway = FakeEmployeeAdminGateway()
        ..terminalRecords.add({
          'terminal_id': terminalId,
          'branch_id': '22222222-2222-4222-8222-222222222222',
          'device_label': 'QA cashier',
          'is_active': true,
          'idle_timeout_seconds': 300,
        });
      await tester.pumpWidget(appFor(gateway));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('cashier-terminal-idle-$terminalId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cashier-terminal-idle-timeout')));
      await tester.pumpAndSettle();

      for (final label in [
        'Never',
        'After 5 minutes',
        'After 15 minutes',
        'After 30 minutes',
        'After 60 minutes',
        'Custom duration',
      ]) {
        expect(find.text(label), findsWidgets);
      }

      await tester.tap(find.text('Custom duration').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('cashier-terminal-idle-timeout-custom')),
        '20',
      );
      await tester.tap(
        find.byKey(const Key('cashier-terminal-idle-timeout-save')),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));

      final saved = gateway.calls.singleWhere(
        (call) => call.action == 'terminal_set_idle_timeout',
      );
      expect(saved.data['idle_timeout_seconds'], 1200);
    },
  );

  testWidgets('new employee sends an invite without a password', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway();
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add employee'));
    await tester.pumpAndSettle();
    final bookingPermission = find.widgetWithText(
      SwitchListTile,
      'Manage bookings & work',
    );
    expect(bookingPermission, findsOneWidget);
    expect(tester.widget<SwitchListTile>(bookingPermission).value, isFalse);
    await tester.enterText(find.byKey(const Key('employee-name')), 'New Staff');
    await tester.enterText(
      find.byKey(const Key('employee-email')),
      'new.staff@example.test',
    );
    await tester.enterText(
      find.byKey(const Key('employee-job-title')),
      'Detailer',
    );
    await tester.enterText(find.byKey(const Key('employee-salary')), '3000');
    await tester.enterText(find.byKey(const Key('employee-commission')), '10');
    final approvalPermission = find.widgetWithText(
      SwitchListTile,
      'Approve cashier discounts',
    );
    await tester.ensureVisible(approvalPermission);
    await tester.tap(approvalPermission);
    await tester.tap(find.text('Send invite'));
    await tester.pumpAndSettle();

    final invite = gateway.calls.singleWhere((call) => call.action == 'invite');
    expect(invite.data['email'], 'new.staff@example.test');
    expect(invite.data['branch_ids'], isNotEmpty);
    expect(invite.data['salary'], 3000);
    expect(invite.data['commission_percent'], 10);
    expect(invite.data.containsKey('password'), isFalse);
    expect(
      (invite.data['permissions'] as Map)['manager_discount_approval'],
      isTrue,
    );
    expect((invite.data['permissions'] as Map)['booking_management'], isFalse);
    expect(find.text('New Staff'), findsOneWidget);
    expect(find.text('Email pending'), findsOneWidget);
  });

  testWidgets('cashier employee can receive booking management independently', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway();
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Edit').first);
    await tester.pumpAndSettle();
    final bookingPermission = find.widgetWithText(
      SwitchListTile,
      'Manage bookings & work',
    );
    final cashierPermission = find.widgetWithText(
      SwitchListTile,
      'Cashier & sales',
    );
    expect(tester.widget<SwitchListTile>(bookingPermission).value, isFalse);
    expect(tester.widget<SwitchListTile>(cashierPermission).value, isTrue);
    await tester.ensureVisible(bookingPermission);
    await tester.tap(bookingPermission);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final saved = gateway.calls.lastWhere((call) => call.action == 'update');
    final permissions = saved.data['permissions'] as Map;
    expect(saved.data['role'], 'employee');
    expect(permissions['cashier'], isTrue);
    expect(permissions['booking_management'], isTrue);
    expect(permissions['financial_reports'], isFalse);
    expect(permissions['manage_expenses'], isFalse);
    expect(permissions['refunds'], isFalse);
    expect(permissions['manager_discount_approval'], isFalse);
  });

  testWidgets('operational worker is saved without sending an auth invite', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway();
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-operational-worker')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('operational-worker-name')),
      'No Login Worker',
    );
    await tester.enterText(
      find.byKey(const Key('operational-worker-title')),
      'Washer',
    );
    await tester.enterText(
      find.byKey(const Key('operational-worker-salary')),
      '3000',
    );
    await tester.enterText(
      find.byKey(const Key('operational-worker-commission')),
      '10',
    );
    await tester.tap(find.byKey(const Key('operational-worker-save')));
    await tester.pumpAndSettle();

    final create = gateway.calls.singleWhere(
      (call) => call.action == 'operational_create',
    );
    expect(create.data['full_name'], 'No Login Worker');
    expect(create.data['salary'], 3000);
    expect(create.data['commission_percent'], 10);
    expect(create.data.containsKey('email'), isFalse);
    expect(create.data.containsKey('password'), isFalse);
    expect(gateway.calls.where((call) => call.action == 'invite'), isEmpty);
    expect(find.text('No Login Worker'), findsOneWidget);
    expect(
      find.text('Operational worker saved without creating a login.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'missing employee fields show validation instead of silent no-op',
    (tester) async {
      tester.view.physicalSize = const Size(700, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = FakeEmployeeAdminGateway();
      await tester.pumpWidget(appFor(gateway));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add employee'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send invite'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('employee-validation-error')),
        findsOneWidget,
      );
      expect(
        find.text('Enter a full name with at least 2 characters.'),
        findsOneWidget,
      );
      expect(gateway.calls.where((call) => call.action == 'invite'), isEmpty);
    },
  );

  testWidgets('duplicate email is rejected locally and request shows loading', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway()..inviteCompleter = Completer();
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add employee'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('employee-name')), 'New Staff');
    await tester.enterText(
      find.byKey(const Key('employee-email')),
      'STAFF@example.test',
    );
    await tester.enterText(
      find.byKey(const Key('employee-job-title')),
      'Detailer',
    );
    await tester.tap(find.text('Send invite'));
    await tester.pumpAndSettle();
    expect(
      find.text('This email is already assigned to another employee.'),
      findsOneWidget,
    );
    expect(gateway.calls.where((call) => call.action == 'invite'), isEmpty);

    await tester.enterText(
      find.byKey(const Key('employee-email')),
      'new.staff@example.test',
    );
    await tester.tap(find.text('Send invite'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('employee-validation-error')), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      gateway.calls.where((call) => call.action == 'invite'),
      hasLength(1),
    );
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    gateway.inviteCompleter!.complete({
      'result': {'user_id': '33333333-3333-4333-8333-333333333333'},
      'message': 'Supabase accepted.',
    });
    await tester.pumpAndSettle();
    expect(find.text('Supabase accepted.'), findsOneWidget);
  });

  testWidgets('failed invite displays an error and never reports success', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway()..inviteCompleter = Completer();
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add employee'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('employee-name')), 'New Staff');
    await tester.enterText(
      find.byKey(const Key('employee-email')),
      'new.staff@example.test',
    );
    await tester.enterText(
      find.byKey(const Key('employee-job-title')),
      'Detailer',
    );
    await tester.tap(find.text('Send invite'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    gateway.inviteCompleter!.completeError(
      StateError('over_email_send_rate_limit'),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('The QA email limit was reached.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('employee-admin-notice')), findsNothing);
    expect(find.text('New Staff'), findsNothing);
  });

  testWidgets('edits profile and salary through the owner action gateway', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway();
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Edit').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('employee-name')),
      'Updated QA',
    );
    await tester.enterText(
      find.byKey(const Key('employee-phone')),
      '+201011111111',
    );
    await tester.enterText(
      find.byKey(const Key('employee-email')),
      'staff.updated@example.test',
    );
    await tester.tap(find.byKey(const Key('employee-email-attestation')));
    await tester.enterText(find.byKey(const Key('employee-salary')), '6000');
    await tester.enterText(find.byKey(const Key('employee-commission')), '3');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    final update = gateway.calls.lastWhere((call) => call.action == 'update');
    expect(update.data['full_name'], 'Updated QA');
    expect(update.data['phone'], '+201011111111');
    expect(update.data['email'], 'staff.updated@example.test');
    expect(update.data['verified_new_email'], isTrue);
    expect(update.data['salary'], 6000);
    expect(update.data['commission_percent'], 3);
    expect(update.data['user_id'], '11111111-1111-4111-8111-111111111111');
    expect(find.text('Updated QA'), findsOneWidget);
  });

  testWidgets(
    'editing keeps discount approval separate from invoice discounts',
    (tester) async {
      tester.view.physicalSize = const Size(700, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = FakeEmployeeAdminGateway();
      gateway.records[0]['permissions'] = {
        'cashier': true,
        'invoice_discount': true,
        'manager_discount_approval': false,
      };
      await tester.pumpWidget(appFor(gateway));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Edit').first);
      await tester.pumpAndSettle();

      final invoiceDiscount = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Invoice discounts'),
      );
      final managerApproval = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Approve cashier discounts'),
      );
      expect(invoiceDiscount.value, isTrue);
      expect(managerApproval.value, isFalse);

      await tester.ensureVisible(
        find.widgetWithText(SwitchListTile, 'Approve cashier discounts'),
      );
      await tester.tap(
        find.widgetWithText(SwitchListTile, 'Approve cashier discounts'),
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final saved = gateway.calls.lastWhere((call) => call.action == 'update');
      final permissions = saved.data['permissions'] as Map;
      expect(permissions['manager_discount_approval'], isTrue);
      expect(permissions['invoice_discount'], isTrue);
      expect(permissions['financial_reports'], isFalse);
      expect(permissions['manage_expenses'], isFalse);
      expect(permissions['refunds'], isFalse);
    },
  );

  testWidgets(
    'manager role alone grants nothing; owner grants booking access separately',
    (tester) async {
      tester.view.physicalSize = const Size(700, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = FakeEmployeeAdminGateway();
      gateway.records[0]['role'] = 'manager';
      gateway.records[0]['permissions'] = <String, dynamic>{};
      await tester.pumpWidget(appFor(gateway));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Edit').first);
      await tester.pumpAndSettle();
      final bookingManagement = find.widgetWithText(
        SwitchListTile,
        'Manage bookings & work',
      );
      final cashier = find.widgetWithText(SwitchListTile, 'Cashier & sales');
      final qualityOverride = find.widgetWithText(
        SwitchListTile,
        'Override non-safety quality steps',
      );
      expect(tester.widget<SwitchListTile>(bookingManagement).value, isFalse);
      expect(tester.widget<SwitchListTile>(cashier).value, isFalse);
      expect(tester.widget<SwitchListTile>(qualityOverride).value, isFalse);

      await tester.ensureVisible(bookingManagement);
      await tester.tap(bookingManagement);
      await tester.ensureVisible(qualityOverride);
      await tester.tap(qualityOverride);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      final saved = gateway.calls.lastWhere((call) => call.action == 'update');
      final permissions = saved.data['permissions'] as Map;
      expect(permissions['booking_management'], isTrue);
      expect(permissions['cashier'], isFalse);
      expect(permissions['manager_discount_approval'], isFalse);
      expect(permissions['service_quality_override'], isTrue);
      expect(permissions['financial_reports'], isFalse);
      expect(permissions['manage_expenses'], isFalse);
    },
  );

  testWidgets('owner can issue a PIN without MFA after server confirms it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway();
    gateway.operationalRecords.add({
      'worker_id': '44444444-4444-4444-8444-444444444444',
      'full_name': 'QA Worker',
      'job_title': 'Cashier',
      'branch_id': '22222222-2222-4222-8222-222222222222',
      'salary': 0,
      'commission_percent': 0,
      'is_active': true,
      'is_test_fixture': true,
      'linked_auth_user_id': '11111111-1111-4111-8111-111111111111',
    });
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const Key('worker-pin-44444444-4444-4444-8444-444444444444')),
    );
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discount'));
    await tester.tap(find.text('Whole-order discount'));
    await tester.enterText(find.byType(TextFormField).at(0), '10');
    await tester.enterText(find.byType(TextFormField).at(1), '25');
    await tester.tap(find.text('Save permissions and issue PIN'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));

    expect(
      find.textContaining('482731'),
      findsOneWidget,
      reason: 'The generated PIN is displayed only after confirmed save.',
    );
    expect(
      gateway.calls.where((call) => call.action == 'pin_set'),
      hasLength(1),
    );
    final permissions =
        gateway.calls
                .singleWhere((call) => call.action == 'pin_set')
                .data['permissions']
            as Map;
    expect(permissions['cashier'], isTrue);
    expect(permissions['invoice_discount'], isTrue);
    expect(permissions['discount_order'], isTrue);
    expect(permissions['max_discount_percent'], 10);
    expect(permissions['max_discount_amount'], 25);
  });

  testWidgets('PIN issuance failure stays in the dialog with a clear reason', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway()
      ..pinSetError = 'Manager discount approval requires active linked staff permission and branch access.'
      ..operationalRecords.add({
        'worker_id': '44444444-4444-4444-8444-444444444444',
        'full_name': 'QA Manager',
        'job_title': 'Manager',
        'branch_id': '22222222-2222-4222-8222-222222222222',
        'salary': 0,
        'commission_percent': 0,
        'is_active': true,
        'is_test_fixture': true,
        'linked_auth_user_id': '11111111-1111-4111-8111-111111111111',
      });
    gateway.records[0]['role'] = 'manager';
    gateway.records[0]['permissions'] = {
      'cashier': false,
      'manager_discount_approval': true,
    };
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const Key('worker-pin-44444444-4444-4444-8444-444444444444')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save permissions and issue PIN'));
    await tester.pumpAndSettle();

    expect(
      find.text('PIN for QA Manager — permissions and limits'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('worker-pin-issue-error')), findsOneWidget);
    expect(
      find.textContaining(
        'This worker cannot receive a discount-approval PIN.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('482731'), findsNothing);
    expect(gateway.pinRecords, isEmpty);

    gateway.pinSetError = null;
    await tester.tap(find.text('Save permissions and issue PIN'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('482731'), findsOneWidget);
    expect(
      gateway.calls.where((call) => call.action == 'pin_set'),
      hasLength(2),
      reason: 'One call per explicit attempt; the dialog does not issue twice.',
    );
  });

  testWidgets(
    'active cashier PIN can only be reset or disabled, never revealed',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = FakeEmployeeAdminGateway()
        ..operationalRecords.add({
          'worker_id': '44444444-4444-4444-8444-444444444444',
          'full_name': 'QA Worker',
          'job_title': 'Cashier',
          'branch_id': '22222222-2222-4222-8222-222222222222',
          'salary': 0,
          'commission_percent': 0,
          'is_active': true,
          'linked_auth_user_id': null,
        })
        ..pinRecords.add({
          'worker_id': '44444444-4444-4444-8444-444444444444',
          'branch_id': '22222222-2222-4222-8222-222222222222',
          'is_active': true,
          'permissions': {'cashier': true},
        });
      await tester.pumpWidget(appFor(gateway));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(
          const Key('worker-pin-44444444-4444-4444-8444-444444444444'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Show PIN'), findsNothing);
      expect(find.text('Reset PIN'), findsOneWidget);
      expect(
        find.textContaining('The current PIN cannot be recovered.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('approval-only PIN is independent from cashier access', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway();
    gateway.records[0]['role'] = 'manager';
    gateway.records[0]['permissions'] = {'manager_discount_approval': true};
    gateway.operationalRecords.add({
      'worker_id': '44444444-4444-4444-8444-444444444444',
      'full_name': 'QA Manager',
      'job_title': 'Discount approver',
      'branch_id': '22222222-2222-4222-8222-222222222222',
      'salary': 0,
      'commission_percent': 0,
      'is_active': true,
      'is_test_fixture': true,
      'linked_auth_user_id': '11111111-1111-4111-8111-111111111111',
    });
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();
    expect(find.text('Set or reset PIN'), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('worker-pin-44444444-4444-4444-8444-444444444444')),
    );
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(CheckboxListTile, 'Approve cashier discounts'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(CheckboxListTile, 'Cashier & sales'),
      findsOneWidget,
    );
    final bookingPermissionTile = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, 'Cashier booking management'),
    );
    expect(
      bookingPermissionTile.onChanged,
      isNull,
      reason:
          'PIN booking access stays disabled without the linked profile grant',
    );
    await tester.tap(find.text('Save permissions and issue PIN'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Manager discount approval PIN'), findsOneWidget);
    expect(find.textContaining('482731'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);

    final permissions =
        gateway.calls
                .singleWhere((call) => call.action == 'pin_set')
                .data['permissions']
            as Map;
    expect(permissions['manager_discount_approval'], isTrue);
    expect(permissions['cashier'], isFalse);
    expect(permissions['booking_management'], isFalse);
  });

  testWidgets('owner can manually issue a six-digit approval PIN', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway();
    gateway.records[0]['role'] = 'manager';
    gateway.records[0]['permissions'] = {
      'manager_discount_approval': true,
      'cashier': false,
      'booking_management': true,
    };
    gateway.operationalRecords.add({
      'worker_id': '44444444-4444-4444-8444-444444444444',
      'full_name': 'QA Manager',
      'job_title': 'Discount approver',
      'branch_id': '22222222-2222-4222-8222-222222222222',
      'salary': 0,
      'commission_percent': 0,
      'is_active': true,
      'is_test_fixture': true,
      'linked_auth_user_id': '11111111-1111-4111-8111-111111111111',
    });
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('worker-pin-44444444-4444-4444-8444-444444444444')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set PIN manually'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '654321');
    await tester.tap(find.text('Save permissions and issue PIN'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));

    final request = gateway.calls.singleWhere(
      (call) => call.action == 'pin_set',
    );
    expect(request.data['pin'], '654321');
    expect(find.text('Manager discount approval PIN'), findsOneWidget);
    expect(find.textContaining('654321'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect((request.data['permissions'] as Map)['cashier'], isFalse);
  });

  testWidgets('booking-management PIN is available only with employee grant', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway();
    gateway.records[0]['role'] = 'manager';
    gateway.records[0]['permissions'] = {
      'cashier': true,
      'booking_management': true,
    };
    gateway.operationalRecords.add({
      'worker_id': '44444444-4444-4444-8444-444444444444',
      'full_name': 'QA Booking Manager',
      'job_title': 'Booking manager',
      'branch_id': '22222222-2222-4222-8222-222222222222',
      'salary': 0,
      'commission_percent': 0,
      'is_active': true,
      'is_test_fixture': true,
      'linked_auth_user_id': '11111111-1111-4111-8111-111111111111',
    });
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('worker-pin-44444444-4444-4444-8444-444444444444')),
    );
    await tester.pumpAndSettle();

    final permissionTile = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, 'Cashier booking management'),
    );
    expect(permissionTile.onChanged, isNotNull);
    await tester.tap(find.text('Save permissions and issue PIN'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));

    final permissions =
        gateway.calls
                .singleWhere((call) => call.action == 'pin_set')
                .data['permissions']
            as Map;
    expect(permissions['cashier'], isTrue);
    expect(permissions['booking_management'], isTrue);
  });

  testWidgets(
    'booking-management PIN requires cashier and booking grants on linked profile',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = FakeEmployeeAdminGateway();
      gateway.records[0]['role'] = 'manager';
      gateway.records[0]['permissions'] = {
        'manager_discount_approval': true,
        'booking_management': true,
        'cashier': false,
      };
      gateway.operationalRecords.add({
        'worker_id': '44444444-4444-4444-8444-444444444444',
        'full_name': 'QA Manager',
        'job_title': 'Discount approver',
        'branch_id': '22222222-2222-4222-8222-222222222222',
        'salary': 0,
        'commission_percent': 0,
        'is_active': true,
        'is_test_fixture': true,
        'linked_auth_user_id': '11111111-1111-4111-8111-111111111111',
      });
      await tester.pumpWidget(appFor(gateway));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const Key('worker-pin-44444444-4444-4444-8444-444444444444'),
        ),
      );
      await tester.pumpAndSettle();

      final bookingPermissionTile = tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, 'Cashier booking management'),
      );
      expect(
        bookingPermissionTile.onChanged,
        isNull,
        reason: 'The server requires cashier and booking grants together.',
      );

      await tester.tap(find.text('Save permissions and issue PIN'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      final permissions =
          gateway.calls
                  .singleWhere((call) => call.action == 'pin_set')
                  .data['permissions']
              as Map;
      expect(permissions['manager_discount_approval'], isTrue);
      expect(permissions['cashier'], isFalse);
      expect(permissions['booking_management'], isFalse);
    },
  );

  testWidgets('booking-management PIN also requires linked branch access', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = FakeEmployeeAdminGateway();
    gateway.records[0]['role'] = 'manager';
    gateway.records[0]['permissions'] = {
      'cashier': true,
      'booking_management': true,
    };
    gateway.records[0]['branches'] = <EmployeeMap>[];
    gateway.operationalRecords.add({
      'worker_id': '44444444-4444-4444-8444-444444444444',
      'full_name': 'QA Out-of-branch Manager',
      'job_title': 'Booking manager',
      'branch_id': '22222222-2222-4222-8222-222222222222',
      'salary': 0,
      'commission_percent': 0,
      'is_active': true,
      'is_test_fixture': true,
      'linked_auth_user_id': '11111111-1111-4111-8111-111111111111',
    });
    await tester.pumpWidget(appFor(gateway));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('worker-pin-44444444-4444-4444-8444-444444444444')),
    );
    await tester.pumpAndSettle();

    final permissionTile = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, 'Cashier booking management'),
    );
    expect(
      permissionTile.onChanged,
      isNull,
      reason: 'The linked profile must have access to the PIN worker branch',
    );
    await tester.tap(find.text('Save permissions and issue PIN'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));

    final permissions =
        gateway.calls
                .singleWhere((call) => call.action == 'pin_set')
                .data['permissions']
            as Map;
    expect(permissions['cashier'], isTrue);
    expect(permissions['booking_management'], isFalse);
  });
}
