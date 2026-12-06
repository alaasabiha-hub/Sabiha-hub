import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/customer_visuals.dart';

void main() {
  for (final locale in const [Locale('ar'), Locale('en')]) {
    for (final size in const [
      Size(320, 720),
      Size(390, 844),
      Size(768, 900),
      Size(1024, 900),
      Size(1440, 1000),
    ]) {
      testWidgets(
        'keeps the five customer tabs visible at ${size.width}px in ${locale.languageCode}',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          var selected = -1;

          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              home: Scaffold(
                bottomNavigationBar: CustomerBottomNavigationBar(
                  selected: 3,
                  onNavigate: (index) => selected = index,
                ),
              ),
            ),
          );

          expect(
            find.byKey(const ValueKey('customer-bottom-navigation')),
            findsOneWidget,
          );
          for (var i = 0; i < 5; i++) {
            expect(
              find.byKey(ValueKey('customer-bottom-navigation-$i')),
              findsOneWidget,
            );
          }
          final shop = tester.widget<Icon>(
            find.byIcon(Icons.shopping_cart_outlined),
          );
          expect(shop.color, customerGold);
          await tester.tap(
            find.byKey(const ValueKey('customer-bottom-navigation-3')),
          );
          expect(selected, 3);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
