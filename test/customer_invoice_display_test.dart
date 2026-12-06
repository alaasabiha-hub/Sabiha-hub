import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/invoices.dart';
import 'package:sabiha_hub/printer_device_settings.dart';

class Receipt80PreferenceStore extends PrinterDeviceStore {
  static const profileId = '00000000-0000-4000-8000-000000000080';

  @override
  Future<PrinterDevicePreference?> read(String actor, String branch) async =>
      const PrinterDevicePreference(
        profileId,
        true,
        deviceIdentifier: 'Star_TSP100III',
        paper: '80',
      );
}

void main() {
  testWidgets(
    'Invoice number search opens the authorized receipt and exposes distinct actions',
    (t) async {
      const token = '00000000-0000-4000-8000-000000000123';
      late SupabaseClient client;
      await t.runAsync(() async {
        client = SupabaseClient(
          'http://localhost:54321',
          'test',
          accessToken: () async => 'test',
          httpClient: MockClient((request) async {
            Object result;
            if (request.url.path.endsWith('/list_invoice_documents')) {
              result = [];
            } else if (request.url.path.endsWith('/search_invoice_documents')) {
              expect(request.body, contains('SH-INV-000001'));
              result = [
                {
                  'invoice_id': 'QA-INVOICE-1',
                  'invoice_number': 'SH-INV-000001',
                  'document_token': token,
                  'total': 180,
                  'payment_status': 'paid',
                  'paid_amount': 180,
                  'amount_outstanding': 0,
                },
              ];
            } else if (request.url.path.endsWith('/resolve_invoice_document')) {
              result = {
                'invoice_id': 'QA-INVOICE-1',
                'invoice_number': 'SH-INV-000001',
                'document_token': token,
                'branch_id': '00000000-0000-4000-8000-000000000007',
                'issued_at': '2026-11-29T06:50:00Z',
                'payment_status': 'paid',
                'payment_method': 'cash',
                'service_status': 'confirmed',
                'snapshot': {
                  'branch': {
                    'name_ar': 'فرع QA',
                    'name_en': 'QA Branch',
                    'address_ar': '',
                  },
                  'lines': [
                    {
                      'name': 'خدمة QA',
                      'quantity': 1,
                      'unit_price': 180,
                      'subtotal': 180,
                    },
                  ],
                  'discount': 0,
                  'total': 180,
                },
              };
            } else if (request.url.path.endsWith('/business_branches')) {
              result = {'whatsapp_phone': '+201000000000'};
            } else {
              result = {'can_review': false};
            }
            return http.Response(
              jsonEncode(result),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }),
        );
      });
      addTearDown(() async {
        await t.pumpWidget(const SizedBox());
        await t.runAsync(() => client.dispose());
      });
      await t.pumpWidget(
        MaterialApp(home: InvoiceDocumentsScreen(client: client)),
      );
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await t.pumpAndSettle();
      final search = find
          .byWidgetPredicate(
            (w) =>
                w is TextField &&
                ((w.decoration?.labelText ?? '').contains('الفاتورة') ||
                    (w.decoration?.labelText ?? '').contains('Invoice')),
          )
          .first;
      await t.enterText(search, 'SH-INV-000001');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('SH-INV-000001'), findsAtLeastNWidgets(1));
      expect(find.textContaining('Tax not recorded'), findsNothing);
      expect(find.textContaining('الضريبة غير مسجلة'), findsNothing);
      await t.scrollUntilVisible(
        find.textContaining('+201000000000'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('+201000000000'), findsOneWidget);
      for (final key in const [
        'invoice-download-pdf',
        'invoice-print-preview',
      ]) {
        await t.scrollUntilVisible(
          find.byKey(ValueKey(key)),
          220,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byKey(ValueKey(key)), findsOneWidget);
      }
    },
  );

  testWidgets(
    'invoice row opens directly without token or invoice-number reentry',
    (t) async {
      const token = '00000000-0000-4000-8000-000000000321';
      var searched = false;
      var resolved = false;
      late SupabaseClient client;
      await t.runAsync(() async {
        client = SupabaseClient(
          'http://localhost:54321',
          'test',
          accessToken: () async => 'test',
          httpClient: MockClient((request) async {
            Object result;
            if (request.url.path.endsWith('/list_invoice_documents')) {
              result = [
                {
                  'invoice_id': 'QA-INVOICE-2',
                  'invoice_number': 'SH-INV-000001',
                  'document_token': token,
                  'issued_at': '2026-11-29T08:00:00Z',
                  'total': 180,
                  'status': 'active',
                  'payment_status': 'paid',
                  'paid_amount': 180,
                  'amount_outstanding': 0,
                },
              ];
            } else if (request.url.path.endsWith('/search_invoice_documents')) {
              searched = true;
              result = [];
            } else if (request.url.path.endsWith('/resolve_invoice_document')) {
              resolved = true;
              expect(request.body, contains(token));
              result = {
                'invoice_id': 'QA-INVOICE-2',
                'invoice_number': 'SH-INV-000001',
                'document_token': token,
                'branch_id': '00000000-0000-4000-8000-000000000007',
                'issued_at': '2026-11-29T08:00:00Z',
                'payment_status': 'paid',
                'payment_method': 'cash',
                'service_status': 'confirmed',
                'paid_amount': 180,
                'amount_outstanding': 0,
                'snapshot': {
                  'branch': {
                    'name_ar': 'فرع QA',
                    'name_en': 'QA Branch',
                    'address_ar': '',
                  },
                  'lines': [
                    {
                      'name': 'خدمة QA',
                      'quantity': 1,
                      'unit_price': 180,
                      'subtotal': 180,
                    },
                  ],
                  'discount': 0,
                  'total': 180,
                },
              };
            } else if (request.url.path.endsWith('/business_printers')) {
              result = [
                {
                  'printer_id': Receipt80PreferenceStore.profileId,
                  'paper': '80',
                  'device_identifier': 'Star_TSP100III',
                  'is_active': true,
                },
              ];
            } else {
              result = {'can_review': false};
            }
            return http.Response(
              jsonEncode(result),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }),
        );
      });
      addTearDown(() async {
        await t.pumpWidget(const SizedBox());
        await t.runAsync(() => client.dispose());
      });

      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: InvoiceDocumentsScreen(
            client: client,
            role: 'cashier',
            initialRegisterFilter: 'paid',
            printerDeviceStore: Receipt80PreferenceStore(),
          ),
        ),
      );
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await t.pumpAndSettle();

      // A cashier can open the dedicated paid-invoice section directly.
      expect(find.byKey(const ValueKey('invoice-filter-paid')), findsOneWidget);
      expect(find.textContaining('مدفوع'), findsAtLeastNWidgets(1));
      expect(find.textContaining('180 EGP'), findsOneWidget);
      expect(find.byKey(const ValueKey('invoice-qr-scan')), findsOneWidget);
      expect(find.byKey(const ValueKey('invoice-pdf-$token')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('invoice-print-$token')),
        findsOneWidget,
      );
      await t.tap(find.byKey(const ValueKey('invoice-view-$token')));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await t.pumpAndSettle();

      expect(resolved, isTrue);
      expect(searched, isFalse);
      expect(find.textContaining('أدخل رقم فاتورة صحيحًا'), findsNothing);
      expect(
        find.byKey(const ValueKey('invoice-back-to-list')),
        findsOneWidget,
      );
      expect(find.text('80 mm'), findsOneWidget);
    },
  );

  testWidgets('cashier invoice register searches branch-local dates', (
    t,
  ) async {
    var serverTextSearchCalled = false;
    late SupabaseClient client;
    final rows = [
      {
        'invoice_id': 'QA-INVOICE-DATE-1',
        'invoice_number': 'SH-INV-000041',
        'document_token': '00000000-0000-4000-8000-000000000041',
        'issued_at': '2026-12-04T02:00:00Z',
        'issued_at_branch_local': '2026-12-04T04:00:00',
        'total': 35,
        'status': 'active',
        'payment_status': 'paid',
      },
      {
        'invoice_id': 'QA-INVOICE-DATE-2',
        'invoice_number': 'SH-INV-000042',
        'document_token': '00000000-0000-4000-8000-000000000042',
        'issued_at': '2026-12-03T21:00:00Z',
        'issued_at_branch_local': '2026-12-04T00:00:00',
        'total': 45,
        'status': 'active',
        'payment_status': 'paid',
      },
      {
        'invoice_id': 'QA-INVOICE-DATE-3',
        'invoice_number': 'SH-INV-000043',
        'document_token': '00000000-0000-4000-8000-000000000043',
        'issued_at': '2026-12-03T20:00:00Z',
        'issued_at_branch_local': '2026-12-03T23:00:00',
        'total': 55,
        'status': 'active',
        'payment_status': 'paid',
      },
    ];
    await t.runAsync(() async {
      client = SupabaseClient(
        'http://localhost:54321',
        'test',
        accessToken: () async => 'test',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/search_invoice_documents')) {
            serverTextSearchCalled = true;
            return http.Response('[]', 200, request: request);
          }
          final result = request.url.path.endsWith('/list_invoice_documents')
              ? rows
              : <dynamic>[];
          return http.Response(
            jsonEncode(result),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
    });
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await t.runAsync(() => client.dispose());
    });
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: InvoiceDocumentsScreen(
          client: client,
          role: 'cashier',
          initialRegisterFilter: 'all',
        ),
      ),
    );
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await t.pumpAndSettle();
    final search = find
        .byWidgetPredicate(
          (w) =>
              w is TextField &&
              (w.decoration?.labelText ?? '').contains('Invoice number'),
        )
        .first;
    await t.enterText(search, '04/12/2026');
    await t.tap(find.byTooltip('Search'));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('SH-INV-000041'), findsOneWidget);
    expect(find.textContaining('SH-INV-000042'), findsOneWidget);
    expect(find.textContaining('SH-INV-000043'), findsNothing);
    expect(serverTextSearchCalled, isFalse);
  });

  for (final language in ['ar', 'en']) {
    for (final width in [390.0, 1440.0]) {
      testWidgets(
        'Customer invoice stays readable with full UUID $language $width',
        (t) async {
          t.view.physicalSize = Size(width, 1100);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          const token = '00000000-0000-4000-8000-000000000123';
          const id = 'BOOKING-00000000-0000-4000-8000-000000000456';
          late SupabaseClient client;
          await t.runAsync(() async {
            client = SupabaseClient(
              'http://localhost:54321',
              'test',
              accessToken: () async => 'test',
              httpClient: MockClient((request) async {
                Object result;
                if (request.url.path.endsWith('/list_invoice_documents')) {
                  result = [
                    {'invoice_id': id, 'document_token': token},
                  ];
                } else if (request.url.path.endsWith(
                  '/resolve_invoice_document',
                )) {
                  result = {
                    'invoice_id': id,
                    'document_token': token,
                    'issued_at': '2026-11-14T10:00:00Z',
                    'payment_status': 'unpaid',
                    'payment_method': 'cash_on_receipt',
                    'service_status': 'pending',
                    'snapshot': {
                      'branch': {
                        'name_ar': 'اختبار معزول',
                        'name_en': 'Isolated QA',
                        'address_ar': '',
                      },
                      'lines': [
                        {
                          'name': 'خدمة اختبار / Isolated service',
                          'quantity': 1,
                          'unit_price': 137.45,
                          'subtotal': 137.45,
                        },
                      ],
                      'discount': 0,
                      'total': 137.45,
                    },
                  };
                } else {
                  expect(request.url.path, endsWith('/invoice_review_context'));
                  result = {'can_review': false};
                }
                return http.Response(
                  jsonEncode(result),
                  200,
                  headers: {'content-type': 'application/json'},
                  request: request,
                );
              }),
            );
          });
          addTearDown(() async {
            await t.pumpWidget(const SizedBox());
            await t.runAsync(() => client.dispose());
          });
          await t.pumpWidget(
            MaterialApp(
              locale: Locale(language),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: InvoiceDocumentsScreen(client: client, initialToken: token),
            ),
          );
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await t.pumpAndSettle();
          final title = find.byWidgetPredicate(
            (w) => w is Text && (w.data ?? '').startsWith('$id\n'),
          );
          await t.ensureVisible(title);
          await t.pumpAndSettle();
          final text = t.widget<Text>(title);
          final foreground =
              text.style?.color ??
              DefaultTextStyle.of(t.element(title)).style.color!;
          final background = Theme.of(t.element(title)).scaffoldBackgroundColor;
          final light = foreground.computeLuminance(),
              dark = background.computeLuminance();
          final contrast = (light > dark
              ? (light + .05) / (dark + .05)
              : (dark + .05) / (light + .05));
          expect(
            contrast,
            greaterThanOrEqualTo(4.5),
            reason: 'Invoice identity/payment status must be readable on the customer background',
          );
          final receiptActions = find.byKey(
            const ValueKey('invoice-download-pdf'),
          );
          await t.ensureVisible(receiptActions);
          await t.pumpAndSettle();
          expect(
            t.takeException(),
            isNull,
            reason: 'Long invoice identity must fit both the selected field and dropdown menu',
          );
        },
      );
    }
  }
}
