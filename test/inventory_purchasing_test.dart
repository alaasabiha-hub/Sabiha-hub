import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/inventory_purchasing.dart';

Map<String, dynamic> fixture({bool partiallyReceived = false}) => {
  'branch_id': 'branch-a',
  'branches': [
    {
      'branch_id': 'branch-a',
      'name_ar': 'فرع اختبار',
      'name_en': 'Test branch',
    },
    {
      'branch_id': 'branch-a',
      'name_ar': 'فرع اختبار مكرر',
      'name_en': 'Duplicate test branch',
    },
  ],
  'products': [
    {
      'item_id': 'product-a',
      'name': 'Counted product',
      'stock_quantity': 5,
      'is_active': true,
    },
    {
      'item_id': 'product-a',
      'name': 'Duplicate counted product',
      'stock_quantity': 5,
      'is_active': true,
    },
    {
      'item_id': 'product-b',
      'name': 'Uncounted product',
      'stock_quantity': null,
      'is_active': true,
    },
  ],
  'suppliers': [
    {
      'supplier_id': 'supplier-a',
      'name': 'Test supplier',
      'phone': 'LOCAL',
      'tax_reference': '',
      'is_active': true,
    },
    {
      'supplier_id': 'supplier-a',
      'name': 'Duplicate test supplier',
      'phone': 'LOCAL',
      'tax_reference': '',
      'is_active': true,
    },
  ],
  'purchases': [
    {
      'purchase_id': 'purchase-a',
      'supplier_name': 'Test supplier',
      'invoice_reference': 'INV-A',
      'status': partiallyReceived ? 'partially_received' : 'draft',
      'total_cost': 37.5,
      'lines': [
        {
          'name': 'Counted product',
          'item_id': 'product-a',
          'quantity': 3,
          'received_quantity': partiallyReceived ? 2 : 0,
          'remaining_quantity': partiallyReceived ? 1 : 3,
          'unit_cost': 12.5,
        },
      ],
      'receipt_history': partiallyReceived
          ? [
              {
                'receipt_id': 'abcd1234-0011-4222-8222-123456789012',
                'received_at': '2026-11-25T12:30:00Z',
                'received_by_name': 'QA Inventory Operator',
                'items': [
                  {'name': 'Counted product', 'quantity': 2, 'unit_cost': 12.5},
                ],
              },
            ]
          : [],
    },
  ],
  'movements': [],
};
Future<SupabaseClient> start(
  WidgetTester t, {
  String language = 'en',
  double width = 390,
  bool denied = false,
  bool partiallyReceived = false,
  Map<String, dynamic>? supplierSettlementContext,
  Map<String, dynamic>? supplierReturnContext,
  Map<String, dynamic>? salePolicyContext,
  required Future<http.Response> Function(http.Request) write,
  VoidCallback? changed,
  VoidCallback? contextRead,
}) async {
  late SupabaseClient client;
  await t.runAsync(() async {
    client = SupabaseClient(
      'http://localhost:54321',
      'test',
      accessToken: () async => 'test',
      httpClient: MockClient((r) async {
        if (r.url.path.endsWith('get_inventory_context')) {
          contextRead?.call();
          return http.Response(
            jsonEncode(
              denied
                  ? {'code': '42501', 'message': 'denied'}
                  : fixture(partiallyReceived: partiallyReceived),
            ),
            denied ? 403 : 200,
            headers: {'content-type': 'application/json; charset=utf-8'},
            request: r,
          );
        }
        if (r.url.path.endsWith('get_inventory_supplier_settlement_context')) {
          return supplierSettlementContext == null
              ? http.Response(
                  '{"code":"42501","message":"finance access denied"}',
                  403,
                  headers: {'content-type': 'application/json'},
                  request: r,
                )
              : http.Response(
                  jsonEncode(supplierSettlementContext),
                  200,
                  headers: {'content-type': 'application/json'},
                  request: r,
                );
        }
        if (r.url.path.endsWith('get_inventory_sale_policy')) {
          return salePolicyContext == null
              ? http.Response(
                  '{"code":"42501","message":"inventory policy access denied"}',
                  403,
                  headers: {'content-type': 'application/json'},
                  request: r,
                )
              : http.Response(
                  jsonEncode(salePolicyContext),
                  200,
                  headers: {'content-type': 'application/json'},
                  request: r,
                );
        }
        if (r.url.path.endsWith('get_inventory_supplier_return_context')) {
          return supplierReturnContext == null
              ? http.Response(
                  '{"code":"42501","message":"finance access denied"}',
                  403,
                  headers: {'content-type': 'application/json'},
                  request: r,
                )
              : http.Response(
                  jsonEncode(supplierReturnContext),
                  200,
                  headers: {'content-type': 'application/json'},
                  request: r,
                );
        }
        return write(r);
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  t.view.physicalSize = Size(width, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: InventoryPurchasingPanel(
              client: client,
              branchId: 'branch-a',
              onStockChanged: changed ?? () {},
              onBranchSelected: (_) {},
            ),
          ),
        ),
      ),
    ),
  );
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 120)),
  );
  await t.pumpAndSettle();
  return client;
}

http.Response ok(http.Request r) => http.Response(
  '"saved-id"',
  200,
  headers: {'content-type': 'application/json'},
  request: r,
);
Future<void> settled(WidgetTester t) async {
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('owner can change branch stock sale policy through audited RPC', (
    t,
  ) async {
    var savedPolicy = '';
    final c = await start(
      t,
      salePolicyContext: {
        'branch_id': 'branch-a',
        'policy': 'allow',
        'is_owner': true,
        'policy_options': ['allow', 'warn', 'block'],
      },
      write: (request) async {
        if (request.url.path.endsWith('save_inventory_sale_policy')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          savedPolicy = '${body['p_policy']}';
          return http.Response(
            jsonEncode({'branch_id': 'branch-a', 'policy': savedPolicy}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return ok(request);
      },
    );
    expect(find.text('Sales when stock is short'), findsOneWidget);
    expect(find.text('Allow sale without blocking'), findsOneWidget);
    await t.tap(find.byType(DropdownButtonFormField<String>).first);
    await t.pumpAndSettle();
    await t.tap(find.text('Allow with warning').last);
    await settled(t);
    expect(savedPolicy, 'warn');
    await t.runAsync(c.dispose);
  });

  testWidgets('duplicate purchase option IDs keep the dialog usable', (
    t,
  ) async {
    final c = await start(t, write: (r) async => ok(r));
    await t.tap(find.text('New purchase order'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(DropdownButtonFormField<String>),
      ),
      findsNWidgets(2),
    );
    await t.runAsync(c.dispose);
  });

  testWidgets('Denied inventory context exposes no purchasing controls', (
    t,
  ) async {
    final c = await start(t, denied: true, write: (r) async => ok(r));
    expect(find.text('New purchase order'), findsNothing);
    expect(find.textContaining('not authorized'), findsOneWidget);
    await t.runAsync(c.dispose);
  });

  testWidgets(
    'supplier settlement controls are absent without finance access',
    (t) async {
      final c = await start(t, write: (r) async => ok(r));
      expect(find.text('Supplier settlement reconciliation'), findsNothing);
      expect(
        find.byKey(const ValueKey('record-supplier-settlement-purchase-a')),
        findsNothing,
      );
      await t.runAsync(c.dispose);
    },
  );

  testWidgets(
    'owner settlement records only confirmed external payments within received balance',
    (t) async {
      final finance = {
        'branch_id': 'branch-a',
        'can_record_settlement': true,
        'payment_execution_enabled': false,
        'currency': 'EGP',
        'purchases': [
          {
            'purchase_id': 'purchase-a',
            'supplier_id': 'supplier-a',
            'supplier_name': 'Test supplier',
            'invoice_reference': 'INV-A',
            'status': 'partially_received',
            'received_value': 25.0,
            'settled_value': 5.0,
            'outstanding_received_value': 20.0,
            'settlements': [
              {
                'settlement_id': 'settlement-prior',
                'amount': 5.0,
                'method': 'cash',
                'external_reference': null,
                'reason': 'Prior cash settlement',
                'recorded_at': '2026-11-26T10:00:00Z',
              },
            ],
          },
        ],
      };
      Map<String, dynamic>? recorded;
      final c = await start(
        t,
        partiallyReceived: true,
        supplierSettlementContext: finance,
        write: (r) async {
          if (r.url.path.endsWith('/record_inventory_supplier_settlement')) {
            recorded = jsonDecode(r.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'status': 'recorded',
                'settlement_id': recorded!['p_request'],
                'amount': recorded!['p_amount'],
                'idempotent_replay': false,
              }),
              200,
              headers: {'content-type': 'application/json'},
              request: r,
            );
          }
          return ok(r);
        },
      );
      expect(find.text('Supplier settlement reconciliation'), findsOneWidget);
      expect(find.textContaining('EGP'), findsWidgets);
      await t.ensureVisible(
        find.byKey(const ValueKey('record-supplier-settlement-purchase-a')),
      );
      await t.tap(
        find.byKey(const ValueKey('record-supplier-settlement-purchase-a')),
      );
      await t.pumpAndSettle();
      final save = find.byKey(const ValueKey('save-supplier-settlement'));
      expect(
        t.widget<FilledButton>(save).onPressed,
        isNull,
        reason: 'the UI must not submit before confirming an external payment',
      );
      await t.enterText(
        find.byKey(const ValueKey('supplier-settlement-amount')),
        '12.50',
      );
      await t.enterText(
        find.byKey(const ValueKey('supplier-settlement-reason')),
        'Supplier bank transfer reconciled',
      );
      await t.enterText(
        find.byKey(const ValueKey('supplier-settlement-reference')),
        'BANK-TEST-001',
      );
      await t.tap(find.byKey(const ValueKey('supplier-settlement-confirmed')));
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(save).onPressed, isNotNull);
      await t.tap(save);
      await settled(t);
      expect(recorded, isNotNull);
      expect(recorded!['p_purchase'], 'purchase-a');
      expect(recorded!['p_amount'], 12.5);
      expect(recorded!['p_method'], 'bank_transfer');
      expect(recorded!['p_external_reference'], 'BANK-TEST-001');
      expect(recorded!['p_reason'], 'Supplier bank transfer reconciled');
      expect(recorded!['p_request'], isNotEmpty);
      expect(
        recorded!.containsKey('p_branch'),
        isFalse,
        reason: 'branch is resolved and enforced by the server-owned purchase',
      );
      expect(t.takeException(), isNull);
      await t.runAsync(c.dispose);
    },
  );

  testWidgets('service material recipe control opens owner recipe editor', (
    t,
  ) async {
    final c = await start(
      t,
      write: (r) async {
        if (r.url.path.endsWith('/get_service_material_recipe_context')) {
          return http.Response(
            jsonEncode({
              'branch_id': 'branch-a',
              'services': [
                {'item_id': 'service-a', 'name': 'Wash'},
              ],
              'materials': [
                {
                  'item_id': 'material-a',
                  'name': 'Shampoo',
                  'stock_quantity': 8,
                },
              ],
              'recipes': [],
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }
        return ok(r);
      },
    );
    expect(
      find.byKey(const ValueKey('service_material_recipes')),
      findsOneWidget,
    );
    await t.tap(find.byKey(const ValueKey('service_material_recipes')));
    await settled(t);
    expect(find.text('Service materials & cost'), findsOneWidget);
    expect(find.text('Wash'), findsOneWidget);
    expect(find.text('Material'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.runAsync(c.dispose);
  });

  testWidgets('supplier edit sends all fields with revision and reason', (
    t,
  ) async {
    Map<String, dynamic>? sent;
    final c = await start(
      t,
      write: (r) async {
        if (r.url.path.endsWith('/manage_inventory_supplier')) {
          sent = jsonDecode(r.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'supplier_id': 'supplier-a',
              'updated_at': '2026-01-01T00:00:00Z',
              'is_active': true,
              'action': 'update',
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }
        return ok(r);
      },
    );
    await t.tap(find.byKey(const ValueKey('supplier_edit_supplier-a')));
    await t.pumpAndSettle();
    final dialogFields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await t.enterText(dialogFields.at(0), 'Updated supplier');
    await t.enterText(dialogFields.at(3), 'Buyer name');
    await t.enterText(dialogFields.at(4), 'New address');
    await t.enterText(dialogFields.at(5), 'Keep purchase records');
    await t.enterText(dialogFields.at(6), 'Correct contact details');
    await t.tap(find.text('Save changes'));
    await settled(t);
    expect(sent?['p_action'], 'update');
    expect(sent?['p_supplier'], 'supplier-a');
    expect(sent?['p_expected_updated_at'], isNull);
    expect(sent?['p_payload'], {
      'name': 'Updated supplier',
      'phone': 'LOCAL',
      'tax_reference': '',
      'address': 'New address',
      'contact_name': 'Buyer name',
      'notes': 'Keep purchase records',
    });
    expect(t.takeException(), isNull);
    await t.runAsync(c.dispose);
  });

  testWidgets('supplier archive requires confirmation and records a reason', (
    t,
  ) async {
    Map<String, dynamic>? sent;
    final c = await start(
      t,
      write: (r) async {
        if (r.url.path.endsWith('/manage_inventory_supplier')) {
          sent = jsonDecode(r.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'supplier_id': 'supplier-a',
              'updated_at': '2026-01-01T00:00:00Z',
              'is_active': false,
              'action': 'archive',
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }
        return ok(r);
      },
    );
    await t.tap(find.byKey(const ValueKey('supplier_status_supplier-a')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Duplicate test supplier');
    await t.tap(find.text('Archive').last);
    await settled(t);
    expect(sent?['p_action'], 'archive');
    expect(sent?['p_reason'], 'Duplicate test supplier');
    expect(sent?['p_supplier'], 'supplier-a');
    expect(t.takeException(), isNull);
    await t.runAsync(c.dispose);
  });
  testWidgets(
    'Purchase form retains request ID across a failed retry and sends entered cost',
    (t) async {
      final requests = <Map>[];
      final c = await start(
        t,
        width: 320,
        write: (r) async {
          expect(r.url.path, endsWith('/create_inventory_purchase'));
          requests.add(jsonDecode(r.body) as Map);
          return requests.length == 1
              ? http.Response(
                  '{"message":"retry","code":"P0001"}',
                  503,
                  headers: {'content-type': 'application/json'},
                  request: r,
                )
              : ok(r);
        },
      );
      await t.tap(find.text('New purchase order'));
      await t.pumpAndSettle();
      final dropdown = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byWidgetPredicate(
          (w) => w is DropdownButtonFormField<String>,
        ),
      );
      await t.tap(dropdown.at(0));
      await t.pumpAndSettle();
      await t.tap(find.text('Test supplier').last);
      await t.pumpAndSettle();
      await t.tap(dropdown.at(1));
      await t.pumpAndSettle();
      await t.tap(find.text('Counted product').last);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextFormField).at(0), 'INV-UI');
      await t.enterText(find.byType(TextFormField).at(1), '3');
      await t.enterText(find.byType(TextFormField).at(2), '12.50');
      await t.ensureVisible(find.text('Save purchase order'));
      await t.tap(find.text('Save purchase order'));
      await settled(t);
      await t.tap(find.text('Save purchase order'));
      await settled(t);
      expect(requests.length, 2);
      expect(requests[0]['p_request'], requests[1]['p_request']);
      expect(requests.last['p_branch'], 'branch-a');
      expect(requests.last['p_lines'], [
        {'item_id': 'product-a', 'quantity': 3, 'unit_cost': 12.5},
      ]);
      expect(requests.last.containsKey('p_actor'), isFalse);
      expect(t.takeException(), isNull);
      await t.runAsync(c.dispose);
    },
  );
  testWidgets(
    'Arabic opening count requires explicit quantity and reason before server mutation',
    (t) async {
      var writes = 0, changes = 0, contextReads = 0;
      Map? payload;
      final c = await start(
        t,
        language: 'ar',
        width: 320,
        changed: () => changes++,
        contextRead: () => contextReads++,
        write: (r) async {
          writes++;
          payload = jsonDecode(r.body) as Map;
          return ok(r);
        },
      );
      await t.ensureVisible(find.text('تسجيل الجرد').last);
      await t.tap(find.text('تسجيل الجرد').last);
      await t.pumpAndSettle();
      await t.tap(find.text('تأكيد الجرد'));
      await t.pumpAndSettle();
      expect(writes, 0);
      await t.enterText(find.byType(TextFormField).at(0), '٧');
      await t.enterText(find.byType(TextFormField).at(1), 'جرد فعلي معزول');
      await t.tap(find.text('تأكيد الجرد'));
      await settled(t);
      expect(payload!['p_count'], 7);
      expect(payload!['p_item'], 'product-b');
      expect(changes, 1);
      expect(contextReads, 2);
      expect(t.takeException(), isNull);
      await t.runAsync(c.dispose);
    },
  );
  testWidgets('Receipt lets the operator confirm physical partial quantities', (
    t,
  ) async {
    var changes = 0, contextReads = 0;
    Map? payload;
    final c = await start(
      t,
      changed: () => changes++,
      contextRead: () => contextReads++,
      write: (r) async {
        expect(r.url.path, endsWith('/receive_inventory_purchase'));
        payload = jsonDecode(r.body) as Map;
        return ok(r);
      },
    );
    await t.ensureVisible(find.text('Record physical receipt'));
    await t.tap(find.text('Record physical receipt'));
    await t.pumpAndSettle();
    expect(payload, isNull);
    await t.enterText(
      find.byKey(const ValueKey('receive_quantity_product-a')),
      '2',
    );
    await t.tap(find.text('Confirm receipt'));
    await settled(t);
    expect(payload!['p_purchase'], 'purchase-a');
    expect(payload!['p_lines'], [
      {'item_id': 'product-a', 'quantity': 2},
    ]);
    expect(changes, 1);
    expect(contextReads, 2);
    expect(t.takeException(), isNull);
    await t.runAsync(c.dispose);
  });
  testWidgets('confirming a supplier order records ETA without adding stock', (
    t,
  ) async {
    Map? payload;
    final c = await start(
      t,
      write: (r) async {
        expect(r.url.path, endsWith('/mark_inventory_purchase_ordered'));
        payload = jsonDecode(r.body) as Map;
        return http.Response(
          '"purchase-a"',
          200,
          headers: {'content-type': 'application/json'},
          request: r,
        );
      },
    );
    await t.ensureVisible(find.text('Confirm supplier order'));
    await t.tap(find.text('Confirm supplier order'));
    await t.pumpAndSettle();
    expect(payload, isNull);
    await t.tap(find.text('OK'));
    await settled(t);
    expect(payload!['p_purchase'], 'purchase-a');
    expect(payload!['p_request'], isA<String>());
    expect(payload!['p_eta'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(t.takeException(), isNull);
    await t.runAsync(c.dispose);
  });
  testWidgets('Cancelling a draft requires a reason and never calls receipt', (
    t,
  ) async {
    Map? payload;
    final c = await start(
      t,
      write: (r) async {
        expect(r.url.path, endsWith('/cancel_inventory_purchase'));
        payload = jsonDecode(r.body) as Map;
        return ok(r);
      },
    );
    await t.ensureVisible(find.text('Cancel purchase order'));
    await t.tap(find.text('Cancel purchase order'));
    await t.pumpAndSettle();
    await t.tap(find.text('Confirm cancellation'));
    await t.pumpAndSettle();
    expect(payload, isNull);
    await t.enterText(find.byType(TextFormField), 'Correcting supplier draft');
    await t.tap(find.text('Confirm cancellation'));
    await settled(t);
    expect(payload!['p_purchase'], 'purchase-a');
    expect(payload!['p_reason'], 'Correcting supplier draft');
    expect(find.text('Confirm cancellation'), findsNothing);
    expect(t.takeException(), isNull);
    await t.runAsync(c.dispose);
  });

  testWidgets('Cancelling a partial remainder records reason separately', (
    t,
  ) async {
    Map? payload;
    final c = await start(
      t,
      partiallyReceived: true,
      write: (r) async {
        expect(r.url.path, endsWith('/cancel_inventory_purchase'));
        payload = jsonDecode(r.body) as Map;
        return ok(r);
      },
    );
    await t.ensureVisible(find.text('Cancel remaining quantities'));
    await t.tap(find.text('Cancel remaining quantities'));
    await t.pumpAndSettle();
    expect(
      find.textContaining('already received remain in stock'),
      findsOneWidget,
    );
    expect(find.textContaining('Receipt abcd1234'), findsOneWidget);
    expect(
      find.textContaining('Received by: QA Inventory Operator'),
      findsOneWidget,
    );
    expect(find.textContaining('Counted product × 2'), findsOneWidget);
    await t.enterText(
      find.byType(TextFormField),
      'Supplier cannot deliver rest',
    );
    await t.tap(find.text('Confirm cancellation'));
    await settled(t);
    expect(payload!['p_purchase'], 'purchase-a');
    expect(payload!['p_reason'], 'Supplier cannot deliver rest');
    expect(payload!['p_request'], isA<String>());
    expect(t.takeException(), isNull);
    await t.runAsync(c.dispose);
  });

  testWidgets(
    'supplier return binds physical quantities to a selected receipt lot and credit-note reference',
    (t) async {
      final returns = {
        'branch_id': 'branch-a',
        'can_record_return': true,
        'tax_inferred': false,
        'cash_payment_executed': false,
        'purchases': [
          {
            'purchase_id': 'purchase-a',
            'supplier_name': 'Test supplier',
            'invoice_reference': 'INV-A',
            'returnable_lines': [
              {
                'receipt_id': 'abcd1234-0011-4222-8222-123456789012',
                'item_id': 'product-a',
                'item_name': 'Counted product',
                'unit_cost': 12.5,
                'returnable_quantity': 2,
              },
            ],
            'returns': [],
          },
        ],
      };
      Map? payload;
      var stockChanged = false;
      final c = await start(
        t,
        supplierReturnContext: returns,
        changed: () => stockChanged = true,
        write: (r) async {
          expect(r.url.path, endsWith('/record_inventory_supplier_return'));
          payload = jsonDecode(r.body) as Map;
          return http.Response(
            jsonEncode({
              'status': 'recorded',
              'tax_inferred': false,
              'cash_moved': false,
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        },
      );
      expect(find.text('Supplier returns and credit notes'), findsOneWidget);
      await t.ensureVisible(find.text('Record return and credit note'));
      await t.tap(find.text('Record return and credit note'));
      await t.pumpAndSettle();
      await t.enterText(
        find.byKey(
          const ValueKey(
            'supplier-return-qty-abcd1234-0011-4222-8222-123456789012-product-a',
          ),
        ),
        '1',
      );
      await t.enterText(
        find.byKey(const ValueKey('supplier-return-credit-reference')),
        'CN-QA-001',
      );
      await t.enterText(
        find.byKey(const ValueKey('supplier-return-reason')),
        'Damaged item returned',
      );
      await t.tap(find.byKey(const ValueKey('supplier-return-confirmed')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('save-supplier-return')));
      await settled(t);
      expect(payload!['p_purchase'], 'purchase-a');
      expect(payload!['p_credit_note_reference'], 'CN-QA-001');
      expect(payload!['p_reason'], 'Damaged item returned');
      expect(payload!['p_request'], isA<String>());
      expect(payload!['p_lines'], [
        {
          'receipt_id': 'abcd1234-0011-4222-8222-123456789012',
          'item_id': 'product-a',
          'quantity': 1,
        },
      ]);
      expect(payload!.containsKey('branch_id'), false);
      expect(payload!.containsKey('tax_amount'), false);
      expect(stockChanged, true);
      expect(t.takeException(), isNull);
      await t.runAsync(c.dispose);
    },
  );

  testWidgets(
    'supplier-return controls stay hidden without finance-read authorization',
    (t) async {
      final c = await start(
        t,
        write: (r) async {
          throw StateError('No write is expected without a finance context');
        },
      );
      expect(find.text('Supplier returns and credit notes'), findsNothing);
      expect(
        find.byKey(const ValueKey('record-supplier-return-purchase-a')),
        findsNothing,
      );
      expect(t.takeException(), isNull);
      await t.runAsync(c.dispose);
    },
  );
}
