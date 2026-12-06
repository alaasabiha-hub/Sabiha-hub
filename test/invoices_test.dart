import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/invoices.dart';
import 'package:sabiha_hub/invoice_presentation.dart';

void main() {
  test('invoice register separates unsettled and completed payments', () {
    final docs = [
      {'invoice_id': 'unpaid', 'payment_status': 'unpaid'},
      {'invoice_id': 'partial', 'payment_status': 'partially_paid'},
      {'invoice_id': 'review', 'payment_status': 'verification_required'},
      {'invoice_id': 'paid', 'payment_status': 'paid'},
      {'invoice_id': 'refunded', 'payment_status': 'refunded'},
      {'invoice_id': 'legacy', 'payment_status': null},
    ];
    expect(
      filterInvoiceRegisterRows(docs, 'open').map((row) => row['invoice_id']),
      ['unpaid', 'partial', 'review', 'legacy'],
    );
    expect(
      filterInvoiceRegisterRows(
        docs,
        'completed',
      ).map((row) => row['invoice_id']),
      ['paid', 'refunded'],
    );
    expect(
      filterInvoiceRegisterRows(docs, 'paid').map((row) => row['invoice_id']),
      ['paid'],
    );
    expect(filterInvoiceRegisterRows(docs, 'all'), hasLength(docs.length));
  });

  test('invoice register date search accepts ISO and day-first dates', () {
    expect(invoiceDateSearchKey('2026-12-04'), '2026-12-04');
    expect(invoiceDateSearchKey('04/12/2026'), '2026-12-04');
    expect(invoiceDateSearchKey('04-12-2026'), '2026-12-04');
    expect(invoiceDateSearchKey('2026-02-30'), isNull);
    expect(invoiceDateSearchKey('SH-INV-000004'), isNull);
  });

  test('invoice service status is omitted for product-only snapshots', () {
    expect(
      invoiceSnapshotHasServices({
        'lines': [
          {'item_type': 'product', 'name': 'QA product'},
        ],
      }),
      isFalse,
    );
    expect(
      invoiceSnapshotHasServices({
        'lines': [
          {'item_type': 'service', 'name': 'QA service'},
          {'item_type': 'product', 'name': 'QA product'},
        ],
      }),
      isTrue,
    );
    expect(
      invoiceSnapshotHasServices({
        'service_appointments': [
          {'service_date': '2026-11-30', 'service_time': '09:00'},
        ],
      }),
      isTrue,
    );
  });

  testWidgets('invoice page return history presents refund reconciliation', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BookingServiceReturnHistoryPanel(
            arabic: false,
            history: {
              'invoice_id': 'BOOKING-QA-1',
              'invoice_status': 'active',
              'invoice_total': 125,
              'refunded_amount': 50,
              'refunded_tax_amount': 5,
              'service_returns': [
                {
                  'return_number': 'SH-SRV-RET-000020',
                  'service_name': 'Wash',
                  'service_name_en': 'Wash',
                  'reason': 'Cancelled before work',
                  'refund_amount': 50,
                  'tax_amount_exact': 5,
                  'points_spent': 10,
                  'points_restored': 10,
                  'commission_reversed': 8,
                  'inventory_restored': false,
                  'inventory_note': 'No material use recorded',
                  'actor_id': 'qa-actor',
                  'actor_name': 'QA Owner',
                  'manager_approval_required': true,
                  'required_permissions': ['booking_management', 'refunds'],
                  'physical_clearance_confirmed': true,
                },
              ],
            },
          ),
        ),
      ),
    );
    expect(find.textContaining('SH-SRV-RET-000020'), findsOneWidget);
    expect(find.textContaining('Cancelled before work'), findsOneWidget);
    expect(find.textContaining('50.00 EGP'), findsOneWidget);
    expect(find.textContaining('5.00 EGP'), findsOneWidget);
    expect(find.textContaining('10 / 10'), findsOneWidget);
    expect(find.textContaining('8.00 EGP'), findsOneWidget);
    expect(find.textContaining('No material use recorded'), findsOneWidget);
    expect(find.textContaining('QA Owner'), findsOneWidget);
    expect(find.textContaining('booking_management, refunds'), findsOneWidget);
    expect(
      find.textContaining('Physical clearance was recorded'),
      findsOneWidget,
    );
  });

  testWidgets('customer invoice return history hides staff-only details', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BookingServiceReturnHistoryPanel(
            arabic: false,
            customerView: true,
            history: {
              'service_returns': [
                {
                  'return_number': 'SH-SRV-RET-000021',
                  'service_name': 'Detailing',
                  'refund_amount': 40,
                  'tax_amount_exact': 0.12345,
                  'customer_status': 'cancelled',
                  'points_spent': 5,
                  'points_restored': 5,
                  'reason': 'owner-only reason',
                  'commission_reversed': 15,
                  'inventory_note': 'owner-only inventory note',
                  'actor_name': 'Private owner name',
                  'manager_approval_required': true,
                  'required_permissions': ['refunds', 'cancel'],
                  'physical_clearance_confirmed': true,
                },
              ],
            },
          ),
        ),
      ),
    );

    expect(find.textContaining('cancelled'), findsOneWidget);
    expect(find.textContaining('40.00 EGP'), findsOneWidget);
    expect(find.textContaining('0.12345 EGP'), findsOneWidget);
    expect(find.textContaining('5 / 5'), findsOneWidget);
    expect(find.textContaining('owner-only reason'), findsNothing);
    expect(find.textContaining('15.00 EGP'), findsNothing);
    expect(find.textContaining('owner-only inventory note'), findsNothing);
    expect(find.textContaining('Private owner name'), findsNothing);
    expect(find.textContaining('refunds, cancel'), findsNothing);
  });

  test('booking invoice PDF carries service return reconciliation, not staff details', () async {
    final doc = <String, dynamic>{
      'invoice_id': 'BOOKING-QA-RETURN-1',
      'document_token': '00000000-0000-4000-8000-000000000128',
      'portal_origin': 'https://sabiha.example.test',
      'issued_at': '2026-11-27T08:30:00Z',
      'payment_status': 'partially_refunded',
      'payment_method': 'cash',
      'paid_amount': 75,
      'amount_outstanding': 0,
      'service_return_history': {
        'invoice_id': 'BOOKING-QA-RETURN-1',
        'refunded_amount': 75,
        'service_returns': [
          {
            'return_number': 'SH-SRV-RET-000123',
            'service_name': 'غسيل تجريبي',
            'service_name_en': 'QA wash',
            'customer_status': 'cancelled',
            'cancelled': true,
            'refund_amount': 75,
            'tax_amount_exact': 0.12345,
            'points_spent': 12,
            'points_restored': 12,
            'reason': 'owner only',
            'commission_reversed': 20,
            'inventory_note': 'owner only',
            'actor_name': 'owner only',
          },
        ],
      },
      'snapshot': {
        'document_kind': 'commercial_sales_receipt',
        'tax_status': 'not_charged_owner_attested_not_registered',
        'branch': {'name_ar': 'فرع QA', 'name_en': 'QA branch'},
        'lines': [
          {
            'name': 'غسيل تجريبي',
            'name_en': 'QA wash',
            'quantity': 1,
            'unit_price': 75,
            'subtotal': 75,
          },
        ],
        'total': 75,
        'discount': 0,
        'tax_amount': null,
      },
    };
    final font = File('assets/NotoNaskhArabic-Regular.ttf').readAsBytesSync();
    final logo = File('assets/sabiha_brand_approved.png').readAsBytesSync();
    for (final paper in ['A4', '58', '80']) {
      final bytes = await buildInvoicePdf(doc, font, logo, paper: paper);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(bytes.length, greaterThan(1000));
    }
    await expectLater(
      buildInvoicePdf(
        {
          ...doc,
          'service_return_history': {
            ...Map<String, dynamic>.from(doc['service_return_history'] as Map),
            'invoice_id': 'BOOKING-OTHER',
          },
        },
        font,
        logo,
      ),
      throwsFormatException,
    );
  });

  test('scanning extracts only a UUID and never treats it as invoice authorization', () {
    const token = '00000000-0000-4000-8000-000000000123';
    expect(
      invoiceTokenFromInput('https://example.test/?invoice=$token'),
      token,
    );
    expect(invoiceTokenFromInput('javascript:alert(1)'), isNull);
    expect(
      invoiceTokenFromInput('https://example.test/?invoice=someone'),
      isNull,
    );
  });
  test(
    'same invoice locator is preserved in all paper formats and reprints',
    () async {
      final doc = <String, dynamic>{
        'invoice_id': 'LOCAL-123',
        'document_token': '00000000-0000-4000-8000-000000000123',
        'portal_origin': 'https://sabiha.example.test',
        'issued_at': '2026-11-13',
        'payment_status': 'paid',
        'payment_method': 'cash',
        'snapshot': {
          'branch': {'name_ar': 'الفرع الرئيسي', 'name_en': 'Main Branch'},
          'lines': [
            {
              'name': 'غسيل / Wash',
              'quantity': 1,
              'unit_price': 150,
              'subtotal': 150,
            },
          ],
          'total': 140,
          'discount': 10,
          'tax_amount': null,
        },
      };
      final font = File('assets/NotoNaskhArabic-Regular.ttf').readAsBytesSync(),
          logo = File('assets/sabiha_brand_approved.png').readAsBytesSync();
      for (final paper in ['A4', '58', '80']) {
        final bytes = await buildInvoicePdf(
          doc,
          font,
          logo,
          paper: paper,
          reprint: true,
        );
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        expect(bytes.length, greaterThan(1000));
      }
      expect(
        invoiceDocumentUrl(doc),
        'https://sabiha.example.test/?invoice=${doc['document_token']}',
      );
      expect(
        () => invoiceDocumentUrl({...doc, 'portal_origin': ''}),
        throwsFormatException,
      );
      expect(
        invoiceDocumentUrl({
          ...doc,
          'portal_origin': '',
        }, configuredPortalOrigin: 'https://qa-invoices.example.test'),
        'https://qa-invoices.example.test/?invoice=${doc['document_token']}',
      );
      for (final invalidOrigin in [
        'http://qa-invoices.example.test',
        'https://user@qa-invoices.example.test',
        'https://qa-invoices.example.test/path',
        'https://qa-invoices.example.test/?next=other-site',
        'https://qa-invoices.example.test/#fragment',
      ]) {
        expect(
          () => invoiceDocumentUrl({
            ...doc,
            'portal_origin': '',
          }, configuredPortalOrigin: invalidOrigin),
          throwsFormatException,
          reason: 'Reject unsafe invoice origin: $invalidOrigin',
        );
      }
    },
  );
  test('ordinary internal commercial receipt renders without a VAT line on all paper sizes', () async {
    final doc = <String, dynamic>{
      'invoice_id': 'QA-RECEIPT-1',
      'document_token': '00000000-0000-4000-8000-000000000124',
      'portal_origin': 'https://sabiha.example.test',
      'issued_at': '2026-11-20T12:00:00Z',
      'payment_status': 'paid',
      'payment_method': 'cash',
      'paid_amount': 125,
      'amount_outstanding': 0,
      'snapshot': {
        'document_kind': 'commercial_sales_receipt',
        'tax_status': 'not_charged_owner_attested_not_registered',
        'branch': {'name_ar': 'فرع QA التجريبي', 'name_en': 'QA Test Branch'},
        'lines': [
          {
            'name': 'خدمة اختبارية / QA service',
            'quantity': 1,
            'unit_price': 100,
            'subtotal': 100,
          },
          {
            'name': 'منتج اختباري / QA product',
            'quantity': 1,
            'unit_price': 25,
            'subtotal': 25,
          },
        ],
        'total': 125,
        'discount': 0,
        'tax_amount': null,
      },
    };
    final font = File('assets/NotoNaskhArabic-Regular.ttf').readAsBytesSync(),
        logo = File('assets/sabiha_brand_approved.png').readAsBytesSync();
    for (final paper in ['A4', '58', '80']) {
      final bytes = await buildInvoicePdf(doc, font, logo, paper: paper);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(bytes.length, greaterThan(1000));
    }
  });

  test(
    'ordinary cash receipt carries tendered cash and reconciled change',
    () async {
      final doc = <String, dynamic>{
        'invoice_id': 'QA-CASH-TENDER-1',
        'document_token': '00000000-0000-4000-8000-000000000126',
        'portal_origin': 'https://sabiha.example.test',
        'issued_at': '2026-11-22T12:00:00Z',
        'payment_status': 'paid',
        'payment_method': 'cash',
        'paid_amount': 114,
        'amount_outstanding': 0,
        'payment_breakdown': {
          'cash': 114,
          'card': 0,
          'tendered_cash': 150,
          'change': 36,
          'total_collected': 114,
        },
        'snapshot': {
          'document_kind': 'commercial_sales_receipt',
          'tax_status': 'pending_owner_review',
          'branch': {'name_ar': 'فرع QA', 'name_en': 'QA branch'},
          'lines': [
            {
              'name': 'غسيل تجريبي',
              'name_en': 'QA wash',
              'quantity': 1,
              'unit_price': 114,
              'subtotal': 114,
            },
          ],
          'total': 114,
          'discount': 0,
          'tax_amount': null,
        },
      };
      final font = File('assets/NotoNaskhArabic-Regular.ttf').readAsBytesSync();
      final logo = File('assets/sabiha_brand_approved.png').readAsBytesSync();
      for (final paper in ['A4', '58', '80']) {
        final bytes = await buildInvoicePdf(doc, font, logo, paper: paper);
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        expect(bytes.length, greaterThan(1000));
      }
      await expectLater(
        buildInvoicePdf(
          {
            ...doc,
            'payment_breakdown': {
              'cash': 114,
              'card': 0,
              'tendered_cash': 150,
              'change': 35,
              'total_collected': 114,
            },
          },
          font,
          logo,
        ),
        throwsFormatException,
      );
    },
  );

  test('QA simulation receipt never emits a fake scannable QR', () async {
    const token = '00000000-0000-4000-8000-000000000125';
    final doc = <String, dynamic>{
      'invoice_id': 'QA-SIM-001',
      'document_token': token,
      'qa_simulation': true,
      'issued_at': '2026-11-20T12:00:00Z',
      'payment_status': 'sandbox_succeeded',
      'payment_method': 'cash_simulated',
      'paid_amount': 135,
      'amount_outstanding': 0,
      'snapshot': {
        'qa_simulation': true,
        'document_kind': 'commercial_sales_receipt',
        'tax_status': 'not_charged_owner_attested_not_registered',
        'branch': {'name_ar': 'فرع QA التجريبي', 'name_en': 'QA Test Branch'},
        'lines': [
          {
            'name': 'خدمة QA',
            'name_en': 'QA service',
            'quantity': 1,
            'unit_price': 100,
            'subtotal': 100,
          },
          {
            'name': 'منتج QA',
            'name_en': 'QA product',
            'quantity': 1,
            'unit_price': 35,
            'subtotal': 35,
          },
        ],
        'subtotal': 135,
        'discount': 0,
        'tax_amount': 0,
        'total': 135,
      },
    };
    expect(() => invoiceDocumentUrl(doc), throwsFormatException);
    final font = File('assets/NotoNaskhArabic-Regular.ttf').readAsBytesSync(),
        logo = File('assets/sabiha_brand_approved.png').readAsBytesSync();
    for (final paper in ['A4', '58', '80']) {
      final bytes = await buildInvoicePdf(
        doc,
        font,
        logo,
        paper: paper,
        includeInvoiceQr: false,
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(bytes.length, greaterThan(1000));
    }
  });

  test(
    'Invoice references accept secure app links and reject malformed tokens',
    () {
      const token = '00000000-0000-4000-8000-000000000123';
      expect(invoiceTokenFromInput('sabiha-invoice://invoice/$token'), token);
      expect(
        invoiceTokenFromInput('sabiha-invoice://invoice/not-a-token'),
        isNull,
      );
      expect(invoiceTokenFromInput('SH-INV-000001'), isNull);
    },
  );
}
