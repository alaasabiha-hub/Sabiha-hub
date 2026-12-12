import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/cashier_catalog_buttons.dart';
import 'package:sabiha_hub/catalog_media.dart';

void main() {
  testWidgets('cashier product tile displays the authorized catalogue photo', (
    tester,
  ) async {
    const url = 'https://storage.example/signed-catalog-image.png';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CashierCatalogButtons(
            items: const [
              {
                'item_id': 'photo-product',
                'item_type': 'product',
                'name': 'Polish',
                'name_en': 'Polish',
                'price': 35.0,
                'image_display_url': url,
              },
            ],
            arabic: false,
            enabled: true,
            onAdd: (_) {},
          ),
        ),
      ),
    );
    final photo = tester.widget<CatalogImageThumbnail>(
      find.byKey(const ValueKey('cashier_catalog_image_photo-product')),
    );
    expect(photo.imageUrl, url);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a bound class with no rate never falls back to catalogue price',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CashierCatalogButtons(
              items: const [
                {
                  'item_id': 'service',
                  'item_type': 'service',
                  'name': 'خدمة',
                  'name_en': 'Service',
                  'price': 999,
                  'vehicle_price_verified': true,
                  'vehicle_price_available': false,
                },
              ],
              arabic: false,
              enabled: true,
              vehicleClassName: 'SUV',
              onAdd: (_) => fail('A service without a class rate is disabled'),
            ),
          ),
        ),
      );
      expect(find.text('No rate for SUV'), findsOneWidget);
      expect(find.text('999.00 EGP'), findsNothing);
      expect(
        tester
            .widget<InkWell>(find.byKey(const ValueKey('pos_item_service')))
            .onTap,
        isNotNull,
      );
      await tester.tap(find.byKey(const ValueKey('pos_item_service')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('base catalogue price will not be used'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unbound service tap enters direct class selection flow', (
    tester,
  ) async {
    final added = <Map<String, dynamic>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CashierCatalogButtons(
            items: const [
              {
                'item_id': 'service',
                'item_type': 'service',
                'name': 'خدمة',
                'name_en': 'Service',
                'price': null,
                'vehicle_price_verified': false,
                'vehicle_price_available': false,
                'vehicle_class_pick_required': true,
                'vehicle_price_available_for_some_class': true,
              },
            ],
            arabic: false,
            enabled: true,
            onAdd: added.add,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('pos_item_service')));
    await tester.pumpAndSettle();
    expect(added, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unconfigured service class prices show a clear unavailable reason',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CashierCatalogButtons(
              items: const [
                {
                  'item_id': 'service',
                  'item_type': 'service',
                  'name': 'خدمة',
                  'name_en': 'Service',
                  'price': null,
                  'vehicle_price_verified': false,
                  'vehicle_price_available': false,
                  'vehicle_class_pick_required': true,
                  'vehicle_price_available_for_some_class': false,
                },
              ],
              arabic: false,
              enabled: true,
              onAdd: (_) => fail('Unpriced services cannot enter the cart'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('pos_item_service')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No Sedan or SUV price is configured'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a product adds directly without a vehicle class', (
    tester,
  ) async {
    final added = <Map<String, dynamic>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CashierCatalogButtons(
            items: const [
              {
                'item_id': 'product-no-car',
                'item_type': 'product',
                'name': 'منتج',
                'name_en': 'QA product',
                'price': 35.0,
              },
            ],
            arabic: false,
            enabled: true,
            onAdd: added.add,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('pos_item_product-no-car')));
    await tester.pumpAndSettle();
    expect(added, hasLength(1));
    expect(added.single['vehicle_class_code'], isNull);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final ar in [true, false]) {
    testWidgets(
      'all active QA catalogue services and product render and select ${ar ? 'Arabic' : 'English'}',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final qaItems = <Map<String, dynamic>>[
          {
            'item_id': 'qa-service-6737',
            'item_type': 'service',
            'name': 'تلابتلبت',
            'name_en': 'hjguyfhj',
            'vehicle_price_available_for_some_class': true,
            'vehicle_class_pick_required': true,
          },
          {
            'item_id': 'qa-service-49f4',
            'item_type': 'service',
            'name': 'خدمة QA معدلة 20261120',
            'name_en': 'QA Edited Service 20261120',
            'vehicle_price_available_for_some_class': true,
            'vehicle_class_pick_required': true,
          },
          {
            'item_id': 'qa-service-af93',
            'item_type': 'service',
            'name': 'غسل داخلي',
            'name_en': 'External car wash',
            'vehicle_price_available_for_some_class': true,
            'vehicle_class_pick_required': true,
          },
          {
            'item_id': 'qa-service-3105',
            'item_type': 'service',
            'name': 'لادتدتد',
            'name_en': 'gjvjc',
            'vehicle_price_available_for_some_class': true,
            'vehicle_class_pick_required': true,
          },
          {
            'item_id': 'qa-product-1ff9',
            'item_type': 'product',
            'name': 'منتج QA تجريبي 20261120',
            'name_en': 'QA Test Product 20261120',
            'price': 35.0,
          },
        ];
        final selected = <Map<String, dynamic>>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Directionality(
                textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
                child: SingleChildScrollView(
                  child: CashierCatalogButtons(
                    items: qaItems,
                    arabic: ar,
                    enabled: true,
                    onAdd: selected.add,
                  ),
                ),
              ),
            ),
          ),
        );
        for (final item in qaItems) {
          final button = find.byKey(ValueKey('pos_item_${item['item_id']}'));
          expect(button, findsOneWidget);
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(selected.last['item_id'], item['item_id']);
        }
        expect(selected.last['vehicle_class_code'], isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final ar in [true, false]) {
    testWidgets(
      'Real-priced touch catalogue filters and adds ${ar ? 'ar mobile' : 'en desktop'}',
      (tester) async {
        tester.view.physicalSize = Size(ar ? 390 : 1440, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final selected = <Map<String, dynamic>>[];
        final items = <Map<String, dynamic>>[
          {
            'item_id': 'service',
            'item_type': 'service',
            'name': 'خدمة',
            'name_en': 'Service',
            'price': 123.45,
            'vehicle_price_verified': true,
            'vehicle_price_available': true,
          },
          {
            'item_id': 'product',
            'item_type': 'product',
            'name': 'منتج',
            'name_en': 'Product',
            'price': 67.89,
          },
        ];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Directionality(
                textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
                child: SingleChildScrollView(
                  child: CashierCatalogButtons(
                    items: items,
                    arabic: ar,
                    enabled: true,
                    vehicleClassName: ar ? 'سيدان' : 'Sedan',
                    onAdd: selected.add,
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.text('123.45 EGP'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('pos_type_service')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pos_item_product')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('pos_item_service')));
        expect(selected.single, same(items.first));
        await tester.tap(find.byKey(const ValueKey('pos_type_product')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pos_item_service')), findsNothing);
        expect(find.text('67.89 EGP'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
