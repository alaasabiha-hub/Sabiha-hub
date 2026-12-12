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
  final events = StreamController<void>.broadcast();
  final saves = <Map<String, dynamic>>[];
  final stockCounts = <Map<String, dynamic>>[];
  final attachments = <Map<String, dynamic>>[];
  final operations = <String>[];
  @override
  bool get current => live;
  @override
  Stream<void> get changes => events.stream;
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    operations.add(name);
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
    if (name == 'count_inventory_stock') {
      stockCounts.add(params);
      return {'movement_id': 'movement'};
    }
    if (name == 'attach_owner_catalog_image') {
      attachments.add(params);
      return {
        'item_id': params['p_item'],
        'version': params['p_expected_version'] + 1,
      };
    }
    throw StateError('Unexpected action');
  }
}

class ImageGateway extends Gateway implements OwnerCatalogMedia {
  final imageBytes = Uint8List.fromList(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADUlEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
    ),
  );
  final uploads = <({String branch, String item, String path})>[];

  @override
  Future<Uint8List?> pickImage() async => imageBytes;

  @override
  Future<String> uploadImage(
    String branch,
    String item,
    Uint8List bytes,
    String path,
  ) async {
    operations.add('storage_upload');
    uploads.add((branch: branch, item: item, path: path));
    return path;
  }
}

void main() {
  testWidgets(
    'new catalogue image is previewed before save and attached after item creation',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = ImageGateway();
      addTearDown(gateway.events.close);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: OwnerCatalogEditor(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_name')),
        'غسيل جديد',
      );
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_name_en')),
        'New wash',
      );
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_price')),
        '100',
      );
      final sedan = find.byKey(const ValueKey('owner_vehicle_price_sedan'));
      await tester.scrollUntilVisible(
        sedan,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(sedan, '100');
      final suv = find.byKey(const ValueKey('owner_vehicle_price_suv'));
      await tester.scrollUntilVisible(
        suv,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(suv, '150');
      final reason = find.byKey(const ValueKey('owner_catalog_reason'));
      await tester.scrollUntilVisible(
        reason,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(reason, 'Add catalogue image before save');
      final chooseImage = find.text('اختيار صورة الخدمة أو المنتج');
      await tester.scrollUntilVisible(
        chooseImage,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(chooseImage);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(gateway.uploads, isEmpty);

      final save = find.byKey(const ValueKey('owner_catalog_save'));
      await tester.scrollUntilVisible(
        save,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(gateway.saves, hasLength(1));
      expect(gateway.uploads, hasLength(1));
      expect(gateway.attachments, hasLength(1));
      expect(
        gateway.operations.indexOf(
          'save_owner_catalog_item_with_vehicle_prices',
        ),
        lessThan(gateway.operations.indexOf('storage_upload')),
      );
      expect(
        gateway.operations.indexOf('storage_upload'),
        lessThan(gateway.operations.indexOf('attach_owner_catalog_image')),
      );
      expect(gateway.attachments.single['p_item'], 'created-service');
      expect(gateway.attachments.single['p_expected_version'], 0);
      expect(tester.takeException(), isNull);
    },
  );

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
        for (final key in [
          'owner_catalog_name',
          'owner_catalog_name_en',
          'owner_catalog_price',
        ]) {
          final field = tester.widget<TextField>(find.byKey(ValueKey(key)));
          expect(field.controller!.text, isNotEmpty, reason: key);
          expect(
            field.decoration!.floatingLabelBehavior,
            FloatingLabelBehavior.always,
            reason: key,
          );
        }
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
    expect(
      find.textContaining('Service prices by vehicle class'),
      findsOneWidget,
    );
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
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();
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
      await tester.enterText(
        find.byKey(const ValueKey('owner_catalog_stock_quantity')),
        '12',
      );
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
