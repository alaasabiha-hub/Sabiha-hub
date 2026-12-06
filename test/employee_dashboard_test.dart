import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/employee_dashboard.dart';

Map<String, dynamic> _payload({
  String role = 'employee',
  Map<String, dynamic> permissions = const {},
}) => {
  'scope': 'self_only',
  'profile': {
    'full_name': 'QA Staff',
    'role': role,
    'permissions': permissions,
  },
  'work_counts': {'today': 2, 'week': 5, 'month': 8},
  'commissions': {'today': 40, 'month': 180},
  'tasks': {'bookings': [], 'orders': []},
  'hr': {
    'employment': {'salary': 6000, 'currency': 'EGP'},
    'attendance': [],
    'attendance_minutes_month': 480,
    'adjustments_month': [],
    'payroll': [],
    'scheduled_shifts': [],
  },
  'reviews': {
    'count': 2,
    'average_stars': 4.5,
    'recent_stars': [5, 4],
  },
};

Future<void> _pump(
  WidgetTester tester,
  Map<String, dynamic> data, {
  Locale locale = const Locale('en'),
  Size? size,
  bool error = false,
  ValueChanged<String>? onLanguageChanged,
  VoidCallback? onFulfillment,
  VoidCallback? onBookingManagement,
}) async {
  if (size != null) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
  }
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: EmployeeDashboardView(
        data: data,
        loading: false,
        error: error,
        onRefresh: () async {},
        onProfile: () {},
        onNotifications: () {},
        onClockIn: () {},
        onClockOut: (_) {},
        onLogout: () {},
        onCashier: () {},
        onDiscountApprovalInfo: () {},
        onFulfillment: onFulfillment ?? () {},
        onLanguageChanged: onLanguageChanged ?? (_) {},
        onBookingManagement: onBookingManagement,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('ordinary employee sees own workspace, not owner console areas', (
    tester,
  ) async {
    await _pump(tester, _payload());

    expect(find.text('Employee Dashboard'), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    expect(find.text('العربية'), findsOneWidget);
    expect(find.text('Performance summary'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Monthly base salary'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Monthly base salary'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Attendance & shifts'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Attendance & shifts'), findsOneWidget);
    expect(find.text('Sabiha AI'), findsNothing);
    expect(find.text('Marketing'), findsNothing);
    expect(find.text('Financial reports'), findsNothing);
    expect(find.text('Owner settings'), findsNothing);
    expect(find.byKey(const ValueKey('employee_cashier_access')), findsNothing);
    expect(
      find.byKey(const ValueKey('employee_discount_approval_access')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('employee_assigned_product_orders')),
      findsOneWidget,
    );
  });

  testWidgets(
    'Arabic employee workspace is localized and excludes owner areas',
    (tester) async {
      await _pump(tester, _payload(), locale: const Locale('ar'));

      expect(find.text('لوحة الموظف'), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('ملخص الأداء'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('الراتب والمستحقات'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('الراتب والمستحقات'), findsOneWidget);
      expect(find.text('التقارير المالية'), findsNothing);
      expect(find.text('المساعد الذكي'), findsNothing);
      expect(find.text('التسويق'), findsNothing);
    },
  );

  testWidgets('cashier action appears only for the explicit cashier grant', (
    tester,
  ) async {
    await _pump(tester, _payload(permissions: {'cashier': true}));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('employee_cashier_access')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.byKey(const ValueKey('employee_cashier_access')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('employee_discount_approval_access')),
      findsNothing,
    );
    expect(find.text('Finance'), findsNothing);
  });

  testWidgets('manager role alone grants no owner or cashier sections', (
    tester,
  ) async {
    await _pump(tester, _payload(role: 'manager'));
    expect(
      find.text('Manager — explicitly granted access only'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('employee_cashier_access')), findsNothing);
    expect(
      find.byKey(const ValueKey('employee_booking_management_access')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('employee_assigned_product_orders')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('employee_discount_approval_access')),
      findsNothing,
    );
    expect(find.text('Reports'), findsNothing);
    expect(find.text('Finance'), findsNothing);
  });

  testWidgets(
    'manager booking management entry requires the explicit grant and opens its callback',
    (tester) async {
      var opened = false;
      await _pump(
        tester,
        _payload(role: 'manager', permissions: {'booking_management': true}),
        onBookingManagement: () => opened = true,
      );
      final entry = find.byKey(
        const ValueKey('employee_booking_management_access'),
      );
      await tester.scrollUntilVisible(
        entry,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(entry, findsOneWidget);
      expect(find.text('Manage bookings & work'), findsOneWidget);
      expect(find.text('Financial reports'), findsNothing);
      expect(find.text('Owner settings'), findsNothing);

      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      expect(opened, isTrue);
    },
  );

  testWidgets('discount approval is an independent employee capability', (
    tester,
  ) async {
    await _pump(
      tester,
      _payload(
        role: 'manager',
        permissions: {'manager_discount_approval': true},
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('employee_discount_approval_access')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.byKey(const ValueKey('employee_discount_approval_access')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('employee_cashier_access')), findsNothing);
    expect(find.text('Cashier discount approval'), findsOneWidget);
    expect(find.text('Finance'), findsNothing);
  });

  testWidgets('compact layout fits phone and desktop widths', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final size in [const Size(390, 844), const Size(1440, 900)]) {
      await _pump(tester, _payload(), size: size);
      expect(find.text('Performance summary'), findsOneWidget);
      expect(find.byType(Image), findsWidgets);
      expect(find.text('Today’s commission'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('quiet refresh failure keeps the dashboard and offers retry', (
    tester,
  ) async {
    await _pump(tester, _payload(), error: true);

    expect(find.text('Employee Dashboard'), findsOneWidget);
    expect(find.text('Performance summary'), findsOneWidget);
    expect(
      find.text(
        'Could not refresh right now. Showing the last loaded data; retry when the connection returns.',
      ),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('malformed payroll and rating values stay unavailable', (
    tester,
  ) async {
    final data = _payload();
    data['commissions'] = {'today': double.infinity, 'month': null};
    data['reviews'] = {
      'count': 1,
      'average_stars': 6,
      'recent_stars': [double.infinity],
    };
    data['hr']['employment']['salary'] = double.infinity;
    data['hr']['adjustments_month'] = [
      {'kind': 'bonus', 'amount': double.infinity},
    ];
    data['hr']['payroll'] = [
      {'approved_net': 150, 'paid': null, 'remaining': double.nan},
    ];

    await _pump(tester, data);
    await tester.scrollUntilVisible(
      find.text('Monthly base salary'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Infinity'), findsNothing);
    expect(find.textContaining('NaN'), findsNothing);
    expect(find.text('Not configured'), findsNothing);
    expect(find.text('150.00 EGP'), findsOneWidget);
    expect(find.text('—'), findsAtLeastNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('language control requests persisted app locale change', (
    tester,
  ) async {
    String? requested;
    await _pump(
      tester,
      _payload(),
      locale: const Locale('ar'),
      onLanguageChanged: (language) => requested = language,
    );
    await tester.tap(find.byKey(const ValueKey('employee_language_toggle')));
    expect(requested, 'en');
  });
}
