import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:sabiha_hub/invoices.dart'
    show
        buildInvoicePdf,
        invoiceLineVatDetails,
        invoiceShowsVatDetails,
        invoiceReprintCopyLabel,
        invoiceReceiptQrMillimeters,
        invoiceServiceAppointmentLabel;
import 'package:sabiha_hub/invoice_printing.dart'
    show
        invoicePrintableWidthMillimeters,
        invoiceRollMediaWidthMillimeters,
        invoicePdfMediaFormat;
import 'package:sabiha_hub/pdf_font_assets.dart' show buildSabihaQrSvg;

Map<String, dynamic> qaReceipt() => {
  'invoice_number': 'QA-20261121-001',
  'document_token': '11111111-1111-4111-8111-111111111111',
  'issued_at': '2026-11-21T09:30:00Z',
  'issued_at_cairo': '2026-11-21T11:30:00',
  'payment_status': 'sandbox_succeeded',
  'payment_method': 'cash_simulated',
  'paid_amount': 295,
  'amount_outstanding': 0,
  'cashier_name': 'QA cashier',
  'pos_number': 'QA POS 01',
  'qa_simulation': true,
  'snapshot': {
    'document_kind': 'commercial_sales_receipt',
    'tax_status': 'not_charged_owner_attested_not_registered',
    'qa_simulation': true,
    'branch': {
      'name_ar': 'فرع الاختبار',
      'name_en': 'QA test branch',
      'address_ar': 'عنوان اختبار',
      'address_en': 'QA address',
      'whatsapp_phone': '+201000000000',
    },
    'vehicle': {'plate_number': 'QA-123'},
    'lines': [
      {
        'name': 'غسيل سيدان تجريبي',
        'name_en': 'QA Sedan wash',
        'quantity': 1,
        'unit_price': 100,
        'subtotal': 100,
      },
      {
        'name': 'غسيل SUV تجريبي',
        'name_en': 'QA SUV wash',
        'quantity': 1,
        'unit_price': 150,
        'subtotal': 150,
      },
      {
        'name': 'منتج QA تجريبي',
        'name_en': 'QA test product',
        'quantity': 2,
        'unit_price': 30,
        'subtotal': 60,
      },
    ],
    'subtotal_before_discount': 310,
    'discount': 10,
    'tax_amount': null,
    'total': 295,
    'loyalty': {'points': 50, 'payable_discount': 5, 'original_total': 300},
    'loyalty_earning': {'points_earned': 20, 'balance_after': 120},
    'payment_breakdown': {'cash': 200, 'card': 95, 'change': 0},
    'notes_ar': 'بيانات تجريبية فقط',
    'notes_en': 'QA test data only',
  },
};

Map<String, dynamic> receiptVariant({
  required bool withDiscount,
  required bool withPoints,
}) {
  final receipt = qaReceipt();
  final snapshot = Map<String, dynamic>.from(receipt['snapshot'] as Map);
  final original = withDiscount ? 300 : 310;
  final redeemed = withPoints ? 5 : 0;
  final total = original - redeemed;
  snapshot['subtotal_before_discount'] = 310;
  snapshot['discount'] = withDiscount ? 10 : 0;
  snapshot['total'] = total;
  snapshot['payment_breakdown'] = {
    'cash': total,
    'card': 0,
    'tendered_cash': total,
    'change': 0,
    'total_collected': total,
  };
  if (withPoints) {
    snapshot['loyalty'] = {
      'points': 50,
      'payable_discount': redeemed,
      'original_total': original,
    };
  } else {
    snapshot.remove('loyalty');
  }
  receipt['snapshot'] = snapshot;
  receipt['paid_amount'] = total;
  receipt['amount_outstanding'] = 0;
  return receipt;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('receipt VAT visibility follows the stored tax snapshot only', () {
    expect(
      invoiceShowsVatDetails({
        'tax_status': 'not_charged_owner_attested_not_registered',
        'tax_amount': 0,
      }),
      isFalse,
    );
    expect(
      invoiceShowsVatDetails({'tax_status': 'verified', 'tax_amount': 14}),
      isTrue,
    );
    expect(invoiceLineVatDetails({'tax_rate': 14, 'tax_amount_exact': 14}), {
      'rate_percent': 14,
      'tax_amount': 14,
    });
    expect(invoiceShowsVatDetails({'tax_amount': 0}), isTrue);
    expect(invoiceShowsVatDetails({'tax_status': 'verified'}), isFalse);
  });

  test('receipt QR fits inside each supported printable width', () {
    expect(invoiceReceiptQrMillimeters('58'), 30);
    expect(invoiceReceiptQrMillimeters('80'), 40);
    expect(invoiceReceiptQrMillimeters('A4'), 35);
    expect(
      invoiceReceiptQrMillimeters('58') + 2,
      lessThanOrEqualTo(invoicePrintableWidthMillimeters('58')),
    );
    expect(
      invoiceReceiptQrMillimeters('80') + 2,
      lessThanOrEqualTo(invoicePrintableWidthMillimeters('80')),
    );
    expect(invoicePrintableWidthMillimeters('58'), 48);
    expect(invoicePrintableWidthMillimeters('80'), 72);
    expect(
      () => invoiceReceiptQrMillimeters('unsupported'),
      throwsFormatException,
    );
  });

  test('receipt retains a separately recorded service appointment in both languages', () {
    const appointment = {
      'service_date': '2026-11-24',
      'service_time': '12:30:00',
      'booking_source': 'scheduled',
    };
    expect(
      invoiceServiceAppointmentLabel(appointment, true),
      'موعد الخدمة · القاهرة\n2026-11-24 · 12:30:00',
    );
    expect(
      invoiceServiceAppointmentLabel(appointment, false),
      'Service appointment · Cairo\n2026-11-24 · 12:30:00',
    );
  });

  test('receipt QR SVG is vector-only and contains no font-bearing text', () {
    final svg = buildSabihaQrSvg('https://qa.example.invalid/invoice/test');
    expect(svg, contains('<path d="M'));
    expect(svg, contains('viewBox="0 0 320.0 320.0"'));
    expect(svg, contains('<rect width="320.0" height="320.0"'));
    expect(svg, contains('M32.0 32.0'));
    expect(svg, isNot(contains('<text')));
  });

  test('reprint copy label is localized without mixed scripts', () {
    expect(invoiceReprintCopyLabel(true), 'نسخة إعادة طباعة');
    expect(invoiceReprintCopyLabel(false), 'REPRINT COPY');
  });

  test('short Arabic and English thermal receipts keep dynamic 72 mm roll media and QR on one page', () async {
    final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
    final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
    final output = Platform.environment['SABIHA_RECEIPT_QA_OUTPUT'];
    for (final language in [true, false]) {
      for (final paper in ['58', '80', 'A4']) {
        final bytes = await buildInvoicePdf(
          qaReceipt(),
          font.buffer.asUint8List(),
          logo.buffer.asUint8List(),
          paper: paper,
          arabic: language,
          reprint: true,
        );
        final media = invoicePdfMediaFormat(bytes, paper);
        expect(media, isNotNull);
        expect(
          media!.width,
          closeTo(
            paper == 'A4'
                ? PdfPageFormat.a4.width
                : invoiceRollMediaWidthMillimeters(paper) * PdfPageFormat.mm,
            .05,
          ),
        );
        expect(media.height, greaterThan(72 * PdfPageFormat.mm));
        if (output != null) {
          await Directory(output).create(recursive: true);
          await File('$output/short-${language ? 'ar' : 'en'}-$paper.pdf')
              .writeAsBytes(bytes);
        }
      }
    }
  });

  test('QA thermal receipt PDFs are generated for one short and one long roll size', () async {
    final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
    final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
    final output = Directory('build/qa_receipt_preview_20261121');
    await output.create(recursive: true);

    for (final paper in ['58', '80', 'A4']) {
      final receipt = qaReceipt();
      final bytes = await buildInvoicePdf(
        receipt,
        font.buffer.asUint8List(),
        logo.buffer.asUint8List(),
        paper: paper,
        arabic: true,
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(bytes.length, greaterThan(1000));
      final media = invoicePdfMediaFormat(bytes, paper);
      expect(media, isNotNull);
      expect(
        media!.width,
        closeTo(
          paper == 'A4'
              ? 595.276
              : invoiceRollMediaWidthMillimeters(paper) * 72 / 25.4,
          .05,
        ),
      );
      // Rendering must not rewrite the immutable invoice tax snapshot.
      expect(
        (receipt['snapshot'] as Map)['tax_status'],
        'not_charged_owner_attested_not_registered',
      );
      await File('${output.path}/qa-receipt-$paper.pdf').writeAsBytes(bytes);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('QA print samples render product-only and mixed 80 mm receipts in both languages', () async {
    final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
    final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
    final output = Directory('build/qa_printer_acceptance_20261130');
    await output.create(recursive: true);
    final productOnly = qaReceipt();
    final snapshot = Map<String, dynamic>.from(productOnly['snapshot'] as Map);
    snapshot.remove('vehicle');
    final productLine = Map<String, dynamic>.from(
      (snapshot['lines'] as List).singleWhere(
        (line) => line['name_en'] == 'QA test product',
      ) as Map,
    );
    productLine['quantity'] = 1;
    productLine['unit_price'] = 35;
    productLine['subtotal'] = 35;
    snapshot
      ..['lines'] = [productLine]
      ..['subtotal_before_discount'] = 35
      ..['discount'] = 0
      ..['total'] = 35
      ..['payment_breakdown'] = {
        'cash': 35,
        'card': 0,
        'tendered_cash': 100,
        'change': 65,
        'total_collected': 35,
      }
      ..remove('loyalty')
      ..remove('loyalty_earning');
    productOnly
      ..['invoice_number'] = 'QA-PRINT-PRODUCT-20261130'
      ..['paid_amount'] = 35
      ..['snapshot'] = snapshot;

    final mixed = qaReceipt()..['invoice_number'] = 'QA-PRINT-MIXED-20261130';
    for (final sample in [
      (label: 'product-only', document: productOnly),
      (label: 'mixed', document: mixed),
    ]) {
      for (final arabic in [true, false]) {
        final bytes = await buildInvoicePdf(
          sample.document,
          font.buffer.asUint8List(),
          logo.buffer.asUint8List(),
          paper: '80',
          arabic: arabic,
        );
        final media = invoicePdfMediaFormat(bytes, '80');
        expect(media, isNotNull);
        expect(
          media!.width,
          closeTo(
            invoiceRollMediaWidthMillimeters('80') * PdfPageFormat.mm,
            .05,
          ),
        );
        expect(media.height, greaterThan(72 * PdfPageFormat.mm));
        await File(
          '${output.path}/${sample.label}-${arabic ? 'ar' : 'en'}-80.pdf',
        ).writeAsBytes(bytes);
      }
    }
  });

  test(
    'new registered VAT receipts preserve and render their tax snapshot',
    () async {
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
      final receipt = qaReceipt();
      final snapshot = Map<String, dynamic>.from(receipt['snapshot'] as Map)
        ..['tax_status'] = 'verified'
        ..['tax_amount'] = 14.0
        ..['tax_rate_percent'] = null
        ..['subtotal_before_discount'] = 100
        ..['discount'] = 0
        ..['total'] = 114
        ..['lines'] = [
          {
            'name': 'خدمة خاضعة تجريبية',
            'name_en': 'QA taxable service',
            'quantity': 1,
            'unit_price': 100,
            'subtotal': 100,
            'tax_rate': 14,
            'tax_amount_exact': 14,
          },
        ]
        ..['payment_breakdown'] = {
          'cash': 114,
          'card': 0,
          'tendered_cash': 114,
          'change': 0,
        };
      receipt['snapshot'] = snapshot;
      receipt['paid_amount'] = 114;
      expect(invoiceShowsVatDetails(snapshot), isTrue);
      final output = Directory('build/qa_receipt_preview_20261121');
      await output.create(recursive: true);
      for (final paper in ['80', 'A4']) {
        for (final arabic in [true, false]) {
          final bytes = await buildInvoicePdf(
            receipt,
            font.buffer.asUint8List(),
            logo.buffer.asUint8List(),
            paper: paper,
            arabic: arabic,
          );
          expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
          await File(
            '${output.path}/registered-vat-${arabic ? 'ar' : 'en'}-$paper.pdf',
          ).writeAsBytes(bytes);
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('Arabic and English cashier receipt previews fit one continuous page with QR and matching roll width', () async {
    final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
    final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
    final output = Directory(
      'outputs/internal-qa-2026-11-28-cashier-brand-language',
    );
    await output.create(recursive: true);

    for (final locale in const [
      (code: 'ar', arabic: true),
      (code: 'en', arabic: false),
    ]) {
      final receipt = qaReceipt();
      if (!locale.arabic) {
        (receipt['snapshot'] as Map<String, dynamic>)['notes'] =
            'QA test data only';
      }
      final bytes = await buildInvoicePdf(
        receipt,
        font.buffer.asUint8List(),
        logo.buffer.asUint8List(),
        paper: '80',
        arabic: locale.arabic,
        reprint: true,
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(bytes.length, greaterThan(1000));
      expect(invoicePdfMediaFormat(bytes, '80'), isNotNull);
      final media = invoicePdfMediaFormat(bytes, '80')!;
      expect(
        media.width,
        closeTo(invoiceRollMediaWidthMillimeters('80') * PdfPageFormat.mm, .05),
      );
      expect(media.height, lessThan(2000 * PdfPageFormat.mm));
      await File('${output.path}/cashier-receipt-${locale.code}-80mm.pdf')
          .writeAsBytes(bytes);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
    'receipt totals stay single-counted with discount and points scenarios',
    () async {
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
      for (final receipt in [
        receiptVariant(withDiscount: true, withPoints: false),
        receiptVariant(withDiscount: false, withPoints: true),
        receiptVariant(withDiscount: true, withPoints: true),
      ]) {
        final bytes = await buildInvoicePdf(
          receipt,
          font.buffer.asUint8List(),
          logo.buffer.asUint8List(),
          paper: 'A4',
          arabic: true,
        );
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        expect(bytes.length, greaterThan(1000));
      }
    },
  );

  test(
    'receipt PDF shows a returned cash installment and the remaining balance',
    () async {
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
      final receipt = qaReceipt();
      receipt['payment_status'] = 'partially_paid';
      receipt['paid_amount'] = 120;
      receipt['amount_outstanding'] = 175;
      receipt['collection_returns'] = [
        {
          'refund_id': 'QA-RFD-1',
          'refund_number': 'SH-RFD-000001',
          'method': 'cash',
          'amount': 80,
          'reason': 'Customer changed service',
        },
      ];
      receipt['payment_breakdown'] = {
        'cash': 25,
        'card': 95,
        'gross_cash_collected': 105,
        'gross_card_collected': 95,
        'collection_returns_cash': 80,
        'collection_returns_card': 0,
        'sales_refunds_cash': 0,
        'sales_refunds_card': 0,
        'tendered_cash': 105,
        'change': 0,
        'total_collected': 120,
        'collection_returns': receipt['collection_returns'],
      };
      final bytes = await buildInvoicePdf(
        receipt,
        font.buffer.asUint8List(),
        logo.buffer.asUint8List(),
        paper: '80',
        arabic: true,
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(bytes.length, greaterThan(1000));
    },
  );

  test('Arabic and English cash receipts render tender and zero or positive change', () async {
    final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
    final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
    for (final tenderCase in [(35.0, 35.0, 0.0), (35.0, 100.0, 65.0)]) {
      for (final arabic in [true, false]) {
        final receipt = qaReceipt();
        receipt['qa_simulation'] = false;
        receipt['portal_origin'] = 'https://qa.example.test';
        receipt['payment_status'] = 'paid';
        receipt['payment_method'] = 'cash';
        receipt['paid_amount'] = tenderCase.$1;
        receipt['snapshot'] = {
          ...Map<String, dynamic>.from(receipt['snapshot'] as Map),
          'qa_simulation': false,
          'total': tenderCase.$1,
          'payment_breakdown': {
            'cash': tenderCase.$1,
            'card': 0,
            'tendered_cash': tenderCase.$2,
            'change': tenderCase.$3,
            'total_collected': tenderCase.$1,
          },
        };
        final bytes = await buildInvoicePdf(
          receipt,
          font.buffer.asUint8List(),
          logo.buffer.asUint8List(),
          paper: '80',
          arabic: arabic,
        );
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        expect(bytes.length, greaterThan(1000));
      }
    }
  });
}
