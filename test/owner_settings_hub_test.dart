import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/owner_settings_hub.dart';

void main() {
  testWidgets('owner settings hub groups controls in Arabic and English', (
    tester,
  ) async {
    var opened = false;
    final groups = [
      OwnerSettingsGroup(
        titleAr: 'الفروع',
        titleEn: 'Branches',
        items: [
          OwnerSettingsItem(
            titleAr: 'إدارة الفروع',
            titleEn: 'Manage branches',
            subtitleAr: 'ساعات العمل',
            subtitleEn: 'Working hours',
            icon: Icons.store,
            onTap: () => opened = true,
          ),
        ],
      ),
    ];
    for (final locale in const [Locale('ar'), Locale('en')]) {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: OwnerSettingsHubScreen(groups: groups),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(locale.languageCode == 'ar' ? 'الفروع' : 'Branches'),
        findsOneWidget,
      );
      await tester.tap(
        find.text(
          locale.languageCode == 'ar' ? 'إدارة الفروع' : 'Manage branches',
        ),
      );
      expect(opened, isTrue);
      opened = false;
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
