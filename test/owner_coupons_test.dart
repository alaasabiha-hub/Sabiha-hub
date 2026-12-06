import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/owner_coupons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class FakeCoupons extends OwnerCouponGateway {
  bool session = true;
  final saved = <Map<String, dynamic>>[];
  final loadedServiceBranches = <String>[];
  final loadedCouponBranches = <String>[];
  List<Map<String, dynamic>> branchRows = [
    {
      'branch_id': 'qa-branch',
      'name_ar': 'الفرع التجريبي',
      'name_en': 'QA branch',
      'is_active': true,
      'is_default': true,
    },
  ];
  @override
  bool get current => session;
  @override
  Future<String> defaultBranch() async => 'qa-branch';
  @override
  Future<List<Map<String, dynamic>>> branches() async => branchRows;
  @override
  Future<List<Map<String, dynamic>>> services(String branch) async {
    loadedServiceBranches.add(branch);
    return [
      {'item_id': 'service-a', 'name': 'Actual wash', 'item_type': 'service'},
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> coupons(String branch) async {
    loadedCouponBranches.add(branch);
    return [];
  }

  @override
  Future<void> save({
    String? couponId,
    required Map<String, dynamic> values,
  }) async {
    if (!session) throw StateError('Session changed');
    saved.add(Map.of(values));
  }
}

SupabaseClient client() => SupabaseClient(
  'http://localhost:54321',
  'test',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

void main() {
  for (final lang in ['ar', 'en']) {
    testWidgets('owner coupon creation validates and localizes $lang', (
      tester,
    ) async {
      final fake = FakeCoupons();
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(lang),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: OwnerCouponsScreen(client: client(), gateway: fake),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(lang == 'ar' ? 'إنشاء كوبون' : 'Create coupon'),
      );
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'wash10');
      await tester.enterText(fields.at(1), 'Wash offer');
      await tester.enterText(fields.at(3), '10');
      await tester.enterText(fields.at(5), '100');
      await tester.enterText(fields.at(7), '1');
      await tester.tap(find.text(lang == 'ar' ? 'حفظ' : 'Save'));
      await tester.pumpAndSettle();
      expect(fake.saved, hasLength(1));
      expect(fake.saved.single['code'], 'WASH10');
      expect(fake.saved.single['discount_type'], 'percentage');
      expect(fake.saved.single['discount_value'], 10);
      expect(fake.saved.single['minimum_subtotal'], 100);
      expect(fake.saved.single['per_customer_limit'], 1);
      expect(fake.saved.single['branch_id'], 'qa-branch');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('percentage is capped at 100 and invalid coupon is not saved', (
    tester,
  ) async {
    final fake = FakeCoupons();
    await tester.pumpWidget(
      MaterialApp(
        home: OwnerCouponsScreen(client: client(), gateway: fake),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create coupon'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'TOOMUCH');
    await tester.enterText(fields.at(1), 'Invalid offer');
    await tester.enterText(fields.at(3), '120');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Check the code, value and usage limits.'),
      findsOneWidget,
    );
    expect(fake.saved, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('owner coupon editor switches branch and reloads scoped data', (
    tester,
  ) async {
    final fake = FakeCoupons()
      ..branchRows = [
        ...FakeCoupons().branchRows,
        {
          'branch_id': 'qa-branch-2',
          'name_ar': 'الفرع الثاني',
          'name_en': 'Second branch',
          'is_active': true,
          'is_default': false,
        },
      ];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerCouponsScreen(client: client(), gateway: fake),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Coupon branch'), findsOneWidget);
    expect(fake.loadedCouponBranches, ['qa-branch']);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second branch').last);
    await tester.pumpAndSettle();
    expect(fake.loadedServiceBranches.last, 'qa-branch-2');
    expect(fake.loadedCouponBranches.last, 'qa-branch-2');
    await tester.tap(find.text('Create coupon'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'second10');
    await tester.enterText(fields.at(1), 'Branch two offer');
    await tester.enterText(fields.at(3), '10');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(fake.saved.single['branch_id'], 'qa-branch-2');
    expect(tester.takeException(), isNull);
  });
}
