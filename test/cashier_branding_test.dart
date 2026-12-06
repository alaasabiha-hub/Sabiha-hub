import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/cashier_branding.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('cashier uses the full approved logo without cropping', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: CashierBrandLogo())),
    );

    final logo = tester.widget<Image>(
      find.byKey(const ValueKey('cashier-approved-brand-logo')),
    );
    expect(logo.image, isA<AssetImage>());
    expect(
      (logo.image as AssetImage).assetName,
      'assets/sabiha_brand_approved.png',
    );
    expect(logo.fit, BoxFit.contain);
    expect(logo.filterQuality, FilterQuality.high);
    final surface = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('cashier-approved-brand-logo-surface')),
    );
    expect((surface.decoration as BoxDecoration).color, Colors.white);
  });

  testWidgets(
    'cashier language action advertises and selects the other locale',
    (tester) async {
      final changes = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            appBar: AppBar(
              actions: [
                CashierLanguageToggle(
                  arabic: true,
                  onLanguageChanged: (language) async => changes.add(language),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('English'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cashier-language-toggle')));
      await tester.pump();
      expect(changes, ['en']);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            appBar: AppBar(
              actions: [
                CashierLanguageToggle(
                  arabic: false,
                  onLanguageChanged: (language) async => changes.add(language),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('العربية'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cashier-language-toggle')));
      await tester.pump();
      expect(changes, ['en', 'ar']);
    },
  );
}
