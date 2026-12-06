import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/customer_coupon_wallet_card.dart';

void main() {
  for (final language in ['ar', 'en']) {
    testWidgets('Coupon wallet shows localized terms and validity $language', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: ListView(
              children: const [
                CustomerCouponWalletCard(
                  coupon: {
                    'title': 'QA wash offer',
                    'description': 'For eligible product orders',
                    'code': 'WASH10',
                    'discount_type': 'percentage',
                    'discount_value': 10,
                    'minimum_subtotal': 200,
                    'max_discount': 50,
                    'first_purchase_only': true,
                    'starts_at': '2031-02-03T00:00:00',
                    'ends_at': '2031-02-28T23:59:00',
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('QA wash offer'), findsOneWidget);
      expect(find.text('For eligible product orders'), findsOneWidget);
      expect(find.textContaining('200 EGP'), findsOneWidget);
      expect(find.textContaining('50 EGP'), findsOneWidget);
      expect(
        find.textContaining(language == 'ar' ? '03/02/2031' : '03/02/2031'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          language == 'ar'
              ? 'تُراجع أهلية الكوبون والخصم النهائي على الخادم'
              : 'Coupon eligibility and the final discount are checked by the server',
        ),
        findsOneWidget,
      );
      expect(find.text('WASH10'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
