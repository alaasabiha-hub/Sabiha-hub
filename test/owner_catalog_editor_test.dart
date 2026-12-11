import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/owner_catalog_editor.dart';
import 'package:sabiha_hub/owner_tax_invoice_settings.dart';
import 'package:sabiha_hub/catalog_media.dart';

class Gateway implements OwnerTaxGateway {
  bool live = true;
  bool duplicateItems = false;
  bool failCatalogSave = false;
  bool missingSuvRate = false;
  bool itemHasImage = false;
  final events = StreamController<void>.broadcast();
  final saves = <Map<String, dynamic>>[];
  final vehicleClassSaves = <Map<String, dynamic>>[];
  final stockCounts = <Map<String, dynamic>>[];
  final imageAttachments = <Map<String, dynamic>>[];
  final imageRemovals = <Map<String, dynamic>>[];
  @override
  bool get current => live;
  @override
  Stream<void> get changes => events.stream;
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (name == 'get_owner_catalog_items') {
      return {
        'branch': 'branch',
        'has_more': false,
        'vehicle_classes': [
          {
            'class_code': 'sedan',
            'name_ar': 'سيدان',
            'name_en': 'Sedan',
            'is_active': true,
          },
          {
            'class_code': 'suv',
            'name_ar': 'دفع رباعي',
            'name_en': 'SUV / 4WD',
            'is_active': true,
          },
        ],
        'items': [
          {
            'item_id': 'service',
            'item_type': 'service',
            'name': 'خدمة تجريبية',
            'name_en': 'QA service',
            'price': 100,
            'duration_minutes': 60,
            'is_active': true,
            'is_public': true,
            'vehicle_prices': missingSuvRate
                ? {'sedan': 100}
                : {'sedan': 100, 'suv': 150},
            'revision': 'service-one',
          },
          {
            'item_id': 'product',
            'item_type': 'product',
            'name': 'منتج',
            'name_en': 'QA product',
            'description': 'وصف تجريبي',
            'description_en': 'Test description',
            'price': 50,
            'stock_quantity': 4,
            'duration_minutes': 60,
            'is_active': true,
            'is_public': false,
            'category': null,
            'image_url': null,
            if (itemHasImage) 'image_version': 1,
            'revision': 'one',
          },
          if (duplicateItems)
            {
              'item_id': 'product',
              'item_type': 'product',
              'name': 'منتج مكرر',
              'name_en': 'Duplicate QA product',
              'price': 50,
              'duration_minutes': 60,
              'is_active': true,
              'is_public': false,
              'revision': 'one',
            },
        ],
      };
    }
    if (name == 'save_owner_catalog_item_with_vehicle_prices') {
      saves.add(params);
      if (failCatalogSave) {
        throw const PostgrestException(
          message: 'Explicit valid bilingual catalogue item required',
          code: '22023',
        );
      }
      return {
        'item_id': params['p_item'] ?? 'created-service',
        'revision': 'two',
      };
    }
    if (name == 'save_owner_vehicle_class') {
      vehicleClassSaves.add(params);
      return {'class_code': params['p_code']};
    }
    if (name == 'attach_owner_catalog_image') {
      imageAttachments.add(params);
      return {'item_id': params['p_item'], 'version': 1};
    }
    if (name == 'remove_owner_catalog_image') {
      imageRemovals.add(params);
      return {'item_id': params['p_item'], 'image_removed': true};
    }
    if (name == 'count_inventory_stock') {
      stockCounts.add(params);
      return {'movement_id': 'movement'};
    }
    throw StateError('Unexpected action');
  }
}

class MediaGateway extends Gateway implements OwnerCatalogMedia {
  Uint8List? pickedImage;
  final imageUploads = <({String branch, String item, Uint8List bytes})>[];

  @override
  Future<Uint8List?> pickImage() async => pickedImage;

  @override
  Future<String> uploadImage(
    String branch,
    String item,
    Uint8List bytes,
  ) async {
    imageUploads.add((branch: branch, item: item, bytes: bytes));
    return '$branch/$item/test.png';
  }
}

void main() {
  testWidgets('duplicate catalogue IDs do not crash the item dropdown', (
    tester,
  ) async {
    final gateway = Gateway()..duplicateItems = true;
    addTearDown(gateway.events.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerCatalogEditor(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Add service or product'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('QA product'), findsNWidgets(2));
  });

  for (final ar in [true, false]) {
    testWidgets(
      'Owner catalogue price edit ${ar ? 'ar mobile' : 'en desktop'}',
      (tester) async {
        tester.view.physicalSize = Size(ar ? 390 : 1440, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final g = Gateway();
        addTearDown(g.events.close);
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(ar ? 'ar' : 'en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: OwnerCatalogEditor(gateway: g),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(ar ? 'إضافة خدمة أو منتج' : 'Add service or product'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(ar ? 'منتج' : 'QA product').last);
        await tester.pumpAndSettle();
        final price = find.byKey(const ValueKey('owner_catalog_price'));
        await tester.ensureVisible(price);
        await tester.enterText(price, ar ? '٧٠' : '70');
        final reason = find.byKey(const ValueKey('owner_catalog_reason'));
        await tester.ensureVisible(reason);
        await tester.enterText(reason, 'QA owner price change');
        final save = find.widgetWithText(
          FilledButton,
          ar ? 'حفظ الكتالوج' : 'Save catalogue',
        );
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(g.saves.single['p_item'], 'product');
        expect(g.saves.single['p_expected_revision'], 'one');
        expect((g.saves.single['p_spec'] as Map)['price'], 70);
        expect((g.saves.single['p_spec'] as Map).length, 14);
        expect(
          (g.saves.single['p_spec'] as Map)['description_en'],
          'Test description',
        );
        expect(g.saves.single['p_vehicle_prices'], isEmpty);
        expect(
          (g.saves.single['p_spec'] as Map).containsKey('stock_quantity'),
          false,
        );
        g.live = false;
        g.events.add(null);
        await tester.pumpAndSettle();
        expect(
          find.text(ar ? 'أعد تسجيل الدخول.' : 'Sign in again.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('publishing a product is persisted in the owner save payload', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final g = Gateway();
    addTearDown(g.events.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerCatalogEditor(gateway: g),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add service or product'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('QA product').last);
    await tester.pumpAndSettle();

    final published = find.widgetWithText(
      SwitchListTile,
      'Published to customers',
    );
    await tester.scrollUntilVisible(
      published,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.widget<SwitchListTile>(published).value, isFalse);
    await tester.tap(published);
    await tester.pumpAndSettle();

    final reason = find.byKey(const ValueKey('owner_catalog_reason'));
    await tester.ensureVisible(reason);
    await tester.enterText(reason, 'Publish catalogue item');
    final save = find.byKey(const ValueKey('owner_catalog_save'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(g.saves, hasLength(1));
    expect((g.saves.single['p_spec'] as Map)['is_public'], isTrue);
    expect(find.text('Catalogue save was confirmed.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new service requires independent Sedan and SUV prices', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final g = Gateway();
    addTearDown(g.events.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerCatalogEditor(gateway: g),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('owner_catalog_name')))
          .decoration!
          .floatingLabelBehavior,
      FloatingLabelBehavior.always,
    );
    await tester.enterText(
      find.byKey(const ValueKey('owner_catalog_name')),
      'غسيل تجريبي',
    );
    await tester.enterText(
      find.byKey(const ValueKey('owner_catalog_name_en')),
      'QA wash',
    );
    await tester.enterText(
      find.byKey(const ValueKey('owner_catalog_price')),
      '100',
    );
    await tester.enterText(
      find.byKey(const ValueKey('owner_catalog_duration_minutes')),
      '60',
    );
    final workers = find.byKey(const ValueKey('owner_catalog_staffing_units'));
    await tester.scrollUntilVisible(
      workers,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(workers, '2');
    final auditReason = find.byKey(const ValueKey('owner_catalog_reason'));
    await tester.scrollUntilVisible(
      auditReason,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(auditReason, 'QA class pricing setup');
    final sedan = find.byKey(const ValueKey('owner_vehicle_price_sedan'));
    await tester.scrollUntilVisible(
      sedan,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(sedan, '125');
    await tester.enterText(
      find.byKey(const ValueKey('owner_vehicle_price_suv')),
      '175',
    );
    final save = find.byKey(const ValueKey('owner_catalog_save'));
    await tester.scrollUntilVisible(
      save,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(g.saves, hasLength(1));
    expect(g.saves.single['p_vehicle_prices'], [
      {'class_code': 'sedan', 'price': 125},
      {'class_code': 'suv', 'price': 175},
    ]);
    expect((g.saves.single['p_spec'] as Map).length, 14);
    expect((g.saves.single['p_spec'] as Map)['staffing_units'], 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new service can preview an image before its first save', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/B9sAAAAASUVORK5CYII=',
    );
    final g = MediaGateway()..pickedImage = Uint8List.fromList(bytes);
    addTearDown(g.events.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerCatalogEditor(gateway: g),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> enter(String key, String value) async {
      final field = find.byKey(ValueKey('owner_catalog_$key'));
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }

    await enter('name', 'خدمة تجريبية');
    await enter('name_en', 'QA image service');
    await enter('price', '100');
    await enter('duration_minutes', '60');
    await enter('staffing_units', '1');
    await enter('reason', 'QA catalog image');
    final sedan = find.byKey(const ValueKey('owner_vehicle_price_sedan'));
    await tester.scrollUntilVisible(
      sedan,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(sedan, '120');
    final suv = find.byKey(const ValueKey('owner_vehicle_price_suv'));
    await tester.ensureVisible(suv);
    await tester.enterText(suv, '150');
    final chooseImage = find.byKey(const ValueKey('owner_catalog_pick_image'));
    await tester.scrollUntilVisible(
      chooseImage,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.widget<OutlinedButton>(chooseImage).onPressed, isNotNull);
    await tester.tap(chooseImage);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('owner_catalog_staged_image_preview')),
      findsOneWidget,
    );
    final save = find.byKey(const ValueKey('owner_catalog_save'));
    await tester.scrollUntilVisible(
      save,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(g.saves.single['p_item'], isNull);
    expect(g.imageUploads.single.branch, 'branch');
    expect(g.imageUploads.single.item, 'created-service');
    expect(g.imageAttachments.single['p_item'], 'created-service');
    expect(g.imageAttachments.single['p_expected_version'], 0);
    expect(g.imageAttachments.single['p_reason'], 'QA catalog image');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'existing private image can be detached with owner audit reason',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final g = MediaGateway()..itemHasImage = true;
      addTearDown(g.events.close);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: OwnerCatalogEditor(gateway: g),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('owner_catalog_edit_product')),
      );
      await tester.pumpAndSettle();
      final remove = find.byKey(const ValueKey('owner_catalog_remove_image'));
      await tester.scrollUntilVisible(
        remove,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(remove);
      expect(tester.widget<OutlinedButton>(remove).onPressed, isNotNull);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      final reason = find.byKey(const ValueKey('owner_catalog_reason'));
      await tester.scrollUntilVisible(
        reason,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(reason, 'QA detach image');
      final save = find.byKey(const ValueKey('owner_catalog_save'));
      await tester.scrollUntilVisible(
        save,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(g.imageRemovals.single['p_item'], 'product');
      expect(g.imageRemovals.single['p_expected_version'], 1);
      expect(g.imageRemovals.single['p_reason'], 'QA detach image');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('adding a vehicle class requires and sends its audit reason', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final g = Gateway();
    addTearDown(g.events.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerCatalogEditor(gateway: g),
      ),
    );
    await tester.pumpAndSettle();
    final add = find.text('Add a class in owner settings');
    await tester.scrollUntilVisible(
      add,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(add);
    await tester.pumpAndSettle();
    final code = find.byKey(const ValueKey('owner_vehicle_class_code'));
    await tester.ensureVisible(code);
    await tester.enterText(code, 'pickup');
    final nameAr = find.byKey(const ValueKey('owner_vehicle_class_name_ar'));
    await tester.ensureVisible(nameAr);
    await tester.enterText(nameAr, 'بيك أب');
    final nameEn = find.byKey(const ValueKey('owner_vehicle_class_name_en'));
    await tester.ensureVisible(nameEn);
    await tester.enterText(nameEn, 'Pickup');
    final save = find.byKey(const ValueKey('owner_vehicle_class_continue'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    final reason = find.byKey(const ValueKey('owner_vehicle_class_reason'));
    await tester.ensureVisible(reason);
    await tester.enterText(reason, 'Add pickup class');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(g.vehicleClassSaves, hasLength(1));
    expect(g.vehicleClassSaves.single['p_reason'], 'Add pickup class');
    expect(find.text('Vehicle class saved successfully.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing class price stays blank and blocks save with guidance', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final g = Gateway()..missingSuvRate = true;
    addTearDown(g.events.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerCatalogEditor(gateway: g),
      ),
    );
    await tester.pumpAndSettle();
    final editService = find.byKey(
      const ValueKey('owner_catalog_edit_service'),
    );
    await tester.ensureVisible(editService);
    await tester.tap(editService);
    await tester.pumpAndSettle();
    final classPricingHeading = find.textContaining(
      'Service prices by vehicle class',
    );
    await tester.scrollUntilVisible(
      classPricingHeading,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    final suvPrice = find.byKey(const ValueKey('owner_vehicle_price_suv'));
    await tester.scrollUntilVisible(
      suvPrice,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(classPricingHeading, findsOneWidget);
    final priceFields = tester.allWidgets.whereType<TextField>();
    expect(
      priceFields
          .singleWhere(
            (x) => x.key == const ValueKey('owner_vehicle_price_sedan'),
          )
          .controller!
          .text,
      '100',
    );
    expect(
      priceFields
          .singleWhere(
            (x) => x.key == const ValueKey('owner_vehicle_price_suv'),
          )
          .controller!
          .text,
      isEmpty,
    );
    final save = find.byKey(const ValueKey('owner_catalog_save'));
    await tester.scrollUntilVisible(
      save,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(g.saves, isEmpty);
    expect(
      find.textContaining(
        'each active vehicle class has an explicit valid price',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'product price and stock edits use the audited inventory ledger',
    (tester) async {
      tester.view.physicalSize = const Size(430, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final g = Gateway();
      addTearDown(g.events.close);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: OwnerCatalogEditor(gateway: g),
        ),
      );
      await tester.pumpAndSettle();
      final edit = find.byKey(const ValueKey('owner_catalog_edit_product'));
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_price')),
        '70',
      );
      expect(
        find.byKey(const ValueKey('owner_catalog_supplier_lead_time_days')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_supplier_lead_time_days')),
        '10',
      );
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_minimum_order_quantity')),
        '5',
      );
      final stockQuantity = find.byKey(
        const ValueKey('owner_catalog_stock_quantity'),
      );
      await tester.scrollUntilVisible(
        stockQuantity,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(stockQuantity, '12');
      await tester.pumpAndSettle();
      final stockReason = find.byKey(
        const ValueKey('owner_catalog_stock_reason'),
      );
      await tester.ensureVisible(stockReason);
      await tester.enterText(stockReason, 'QA stock check');
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_reason')),
        'QA product edit',
      );
      final save = find.byKey(const ValueKey('owner_catalog_save'));
      await tester.scrollUntilVisible(
        save,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(g.saves.single['p_item'], 'product');
      expect((g.saves.single['p_spec'] as Map)['price'], 70);
      expect((g.saves.single['p_spec'] as Map)['supplier_lead_time_days'], 10);
      expect((g.saves.single['p_spec'] as Map)['minimum_order_quantity'], 5);
      expect(g.stockCounts.single['p_item'], 'product');
      expect(g.stockCounts.single['p_count'], 12);
      await tester.drag(find.byType(ListView).first, const Offset(0, 1200));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Product and stock were saved'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed saves preserve edits and display the server validation issue',
    (tester) async {
      tester.view.physicalSize = const Size(430, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final g = Gateway()..failCatalogSave = true;
      addTearDown(g.events.close);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: OwnerCatalogEditor(gateway: g),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_name')),
        'غسيل QA',
      );
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_name_en')),
        'QA wash',
      );
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_price')),
        '100',
      );
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_duration_minutes')),
        '60',
      );
      final reason = find.byKey(const ValueKey('owner_catalog_reason'));
      await tester.scrollUntilVisible(
        reason,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(reason, 'QA validation test');
      final sedan = find.byKey(const ValueKey('owner_vehicle_price_sedan'));
      await tester.scrollUntilVisible(
        sedan,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(sedan, '100');
      final suv = find.byKey(const ValueKey('owner_vehicle_price_suv'));
      await tester.ensureVisible(suv);
      await tester.enterText(suv, '150');
      final save = find.byKey(const ValueKey('owner_catalog_save'));
      await tester.scrollUntilVisible(
        save,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, 1200));
      await tester.pumpAndSettle();
      expect(find.textContaining('راجع الاسمَين'), findsOneWidget);
      expect(find.byKey(const ValueKey('owner_catalog_name')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('service deactivation uses audited save and preserves the row', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final g = Gateway();
    addTearDown(g.events.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerCatalogEditor(gateway: g),
      ),
    );
    await tester.pumpAndSettle();
    final disable = find.byKey(const ValueKey('owner_catalog_status_service'));
    await tester.ensureVisible(disable);
    await tester.tap(disable);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('owner_catalog_status_reason')),
      'QA service retired',
    );
    await tester.tap(
      find.byKey(const ValueKey('owner_catalog_status_confirm')),
    );
    await tester.pumpAndSettle();
    expect(g.saves, hasLength(1));
    expect(g.saves.single['p_item'], 'service');
    expect(g.saves.single['p_expected_revision'], 'service-one');
    expect((g.saves.single['p_spec'] as Map)['is_active'], isFalse);
    expect(g.saves.single['p_vehicle_prices'], [
      {'class_code': 'sedan', 'price': 100},
      {'class_code': 'suv', 'price': 150},
    ]);
    expect(tester.takeException(), isNull);
  });
}
