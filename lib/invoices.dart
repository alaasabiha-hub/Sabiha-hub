import 'dart:async';
import 'dart:math' as math;

import 'app_config.dart';
import 'customer_visuals.dart';
import 'invoice_presentation.dart';
import 'file_save.dart';
import 'payment_checkout.dart';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'pdf_font_assets.dart';

import 'invoice_printing.dart';
import 'printer_device_settings.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'workflow.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// A new GoTrue subscriber receives its last event asynchronously. Only the
/// first event matching the already captured session is an initial replay.
bool matchesInitialAuthReplay(AuthState event, Session? initialSession) =>
    event.session?.accessToken == initialSession?.accessToken &&
    event.session?.user.id == initialSession?.user.id &&
    (event.event == AuthChangeEvent.initialSession ||
        event.event == AuthChangeEvent.signedIn ||
        event.event == AuthChangeEvent.tokenRefreshed);

final invoiceTokenPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
const String invoicePortalOriginFromBuild = String.fromEnvironment(
  'INVOICE_PORTAL_ORIGIN',
);
String? invoiceTokenFromInput(String input) {
  final value = input.trim();
  if (invoiceTokenPattern.hasMatch(value)) return value.toLowerCase();
  final uri = Uri.tryParse(value);
  if (uri == null) return null;
  if (uri.scheme == 'sabiha-invoice' && uri.host == 'invoice') {
    final token = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    return invoiceTokenPattern.hasMatch(token) ? token.toLowerCase() : null;
  }
  if (!['https', 'http'].contains(uri.scheme)) return null;
  final token = uri.queryParameters['invoice'];
  return token != null && invoiceTokenPattern.hasMatch(token)
      ? token.toLowerCase()
      : null;
}

String invoiceDocumentUrl(
  Map<String, dynamic> document, {
  String? configuredPortalOrigin,
}) {
  if (document['qa_simulation'] == true) {
    throw const FormatException(
      'Synthetic QA receipts do not have a scannable invoice link',
    );
  }
  final storedOrigin = (document['portal_origin'] as String? ?? '').trim();
  final buildOrigin = configuredPortalOrigin ?? invoicePortalOriginFromBuild;
  final origin = (storedOrigin.isNotEmpty ? storedOrigin : buildOrigin)
      .replaceFirst(RegExp(r'/$'), '');
  final token = '${document['document_token'] ?? ''}';
  if (!invoiceTokenPattern.hasMatch(token)) {
    throw const FormatException('Invalid invoice document reference');
  }
  // Preserve an invoice's immutable origin, but let an approved HTTPS app
  // origin be supplied at build time for older rows created before the owner
  // configured the portal. Never emit a device-only URI for a printed QR:
  // phone cameras need a secure HTTPS URL that can hand off to the app or web.
  if (origin.isEmpty) {
    throw const FormatException(
      'Invoice website HTTPS origin is not configured',
    );
  }
  final parsedOrigin = Uri.tryParse(origin);
  if (parsedOrigin == null ||
      parsedOrigin.scheme != 'https' ||
      !parsedOrigin.hasAuthority ||
      parsedOrigin.userInfo.isNotEmpty ||
      parsedOrigin.path.isNotEmpty && parsedOrigin.path != '/' ||
      parsedOrigin.hasQuery ||
      parsedOrigin.hasFragment ||
      parsedOrigin.host == 'localhost' ||
      parsedOrigin.host == '127.0.0.1') {
    throw const FormatException(
      'Invoice link requires an approved HTTPS origin',
    );
  }
  return parsedOrigin
      .replace(path: '/', queryParameters: {'invoice': token.toLowerCase()})
      .toString();
}

/// QR symbol size for a receipt, leaving the 3 mm side margins and a small
/// printer tolerance on narrow thermal rolls.
double invoiceReceiptQrMillimeters(String paper) => switch (paper) {
  // Keep the scannable mark compact so item lines stay legible on both
  // thermal widths without extending the roll unnecessarily.
  '58' => 30,
  // The Star 80 mm roll has 72 mm printable width, leaving ample clearance
  // for a larger, phone-camera-friendly symbol at native print scale.
  '80' => 40,
  'A4' => 35,
  _ => throw const FormatException('Unsupported paper'),
};

String invoiceReprintCopyLabel(bool arabic) =>
    arabic ? 'نسخة إعادة طباعة' : 'REPRINT COPY';

String _compactReceiptDate(Map<dynamic, dynamic> document) {
  final raw =
      document['issued_at_branch_local'] as String? ??
      document['issued_at_cairo'] as String? ??
      document['issued_at'] as String?;
  final date = DateTime.tryParse(raw ?? '');
  if (date == null) return 'Date not recorded';
  return '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')} '
      '${date.hour.toString().padLeft(2, '0')}:'
      '${date.minute.toString().padLeft(2, '0')}';
}

String invoiceServiceAppointmentLabel(
  Map<dynamic, dynamic> appointment,
  bool ar,
) {
  final date = '${appointment['service_date'] ?? ''}'.trim();
  final time = '${appointment['service_time'] ?? ''}'.trim();
  if (date.isEmpty || time.isEmpty) {
    return ar ? 'موعد الخدمة غير مسجل' : 'Service appointment not recorded';
  }
  return ar
      ? 'موعد الخدمة · القاهرة\n$date · $time'
      : 'Service appointment · Cairo\n$date · $time';
}

/// Only customer-facing, snapshotted VAT amounts are printed. Registration
/// and ETA integration metadata remains internal to the invoice record.
bool invoiceShowsVatDetails(Map<dynamic, dynamic> snapshot) =>
    snapshot['tax_amount'] != null &&
    snapshot['tax_status'] != 'not_charged_owner_attested_not_registered';

Map<String, dynamic> invoiceLineVatDetails(Map<dynamic, dynamic> line) {
  final classification = line['classification'] is Map
      ? Map<String, dynamic>.from(line['classification'] as Map)
      : const <String, dynamic>{};
  return {
    'rate_percent':
        line['tax_rate'] ??
        line['tax_rate_percent'] ??
        classification['rate_percent'],
    'tax_amount': line['tax_amount_exact'] ?? line['tax_amount'],
  };
}

Future<Uint8List> buildInvoicePdf(
  Map<String, dynamic> document,
  Uint8List fontBytes,
  Uint8List logo, {
  String paper = 'A4',
  bool reprint = false,
  bool arabic = true,
  bool includeInvoiceQr = true,
}) async {
  if (!['A4', '58', '80'].contains(paper)) {
    throw const FormatException('Unsupported paper');
  }
  final snapshot = Map<String, dynamic>.from(document['snapshot']);
  // Synthetic QA receipts have no server-side invoice record or authorized
  // HTTPS destination. Keep them usable for local layout previews, but never
  // encode a private/custom or misleading link into an exported receipt.
  final invoiceUrl =
      includeInvoiceQr &&
          document['qa_simulation'] != true &&
          snapshot['qa_simulation'] != true
      ? invoiceDocumentUrl(document)
      : null;
  final commercialReceipt =
      snapshot['document_kind'] == 'commercial_sales_receipt';
  final showVatDetails = invoiceShowsVatDetails(snapshot);
  final refundReceipt = document['refund_receipt'] is Map
      ? Map<String, dynamic>.from(document['refund_receipt'] as Map)
      : null;
  final serviceReturnHistory = document['service_return_history'] is Map
      ? Map<String, dynamic>.from(document['service_return_history'] as Map)
      : null;
  if (serviceReturnHistory != null &&
      serviceReturnHistory['history_unavailable'] != true &&
      serviceReturnHistory['invoice_id'] != document['invoice_id']) {
    throw const FormatException('Service return history invoice mismatch');
  }
  final serviceReturns =
      (serviceReturnHistory?['service_returns'] as List?)
          ?.whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList() ??
      const <Map<String, dynamic>>[];
  final lines = List<Map<String, dynamic>>.from(
    refundReceipt?['lines'] ?? snapshot['lines'],
  );
  final dateDocument = refundReceipt == null
      ? document
      : {...document, 'issued_at': refundReceipt['created_at']};
  num requiredAmount(dynamic value) {
    final parsed = num.tryParse('$value');
    if (parsed == null || !parsed.isFinite || parsed < 0) {
      throw const FormatException('Missing or invalid refund amount');
    }
    return parsed;
  }

  String money(dynamic value) => requiredAmount(value).toStringAsFixed(2);
  bool isPositive(dynamic value) {
    final amount = num.tryParse('$value');
    return amount != null && amount.isFinite && amount > 0;
  }

  String exactInvoiceAmount(dynamic value) {
    final amount = requiredAmount(value);
    return amount == num.parse(amount.toStringAsFixed(2))
        ? amount.toStringAsFixed(2)
        : amount.toStringAsFixed(5);
  }

  String invoiceAmount(dynamic value) {
    if (snapshot['tax_configuration'] != 'owner_reviewed_versioned' &&
        snapshot['tax_configuration'] != 'owner_attested_non_registered') {
      return '$value';
    }
    final amount = requiredAmount(value);
    return amount == num.parse(amount.toStringAsFixed(2))
        ? amount.toStringAsFixed(2)
        : amount.toStringAsFixed(5);
  }

  String refundExactSum(String key) => lines
      .fold<double>(
        0,
        (sum, line) => sum + requiredAmount(line[key]).toDouble(),
      )
      .toStringAsFixed(5);
  if (refundReceipt != null) {
    if (lines.isEmpty ||
        '${refundReceipt['refund_number'] ?? ''}'.isEmpty ||
        lines.any((line) => requiredAmount(line['quantity']) <= 0)) {
      throw const FormatException('Incomplete refund receipt');
    }
    final lineTotal = lines.fold<double>(
      0,
      (sum, line) => sum + requiredAmount(line['amount']).toDouble(),
    );
    if (lineTotal.toStringAsFixed(2) != money(refundReceipt['amount'])) {
      throw const FormatException(
        'Refund receipt total does not match its lines',
      );
    }
    refundExactSum('tax_amount_exact');
    refundExactSum('discount_exact');
  }

  final credits =
      refundReceipt == null && document['unpaid_service_credits'] is List
      ? List<Map<String, dynamic>>.from(document['unpaid_service_credits'])
      : <Map<String, dynamic>>[];
  if (credits.isNotEmpty) {
    final amount = credits.fold<num>(
      0,
      (sum, row) => sum + requiredAmount(row['amount']),
    );
    final tax = credits.fold<num>(
      0,
      (sum, row) => sum + requiredAmount(row['tax_amount_exact']),
    );
    if (credits.any(
          (row) =>
              '${row['number'] ?? ''}'.isEmpty ||
              requiredAmount(row['quantity']) != 1 ||
              requiredAmount(row['unit_number']) < 1,
        ) ||
        amount.toStringAsFixed(2) != money(document['unpaid_credit_amount']) ||
        tax.toStringAsFixed(5) !=
            requiredAmount(document['unpaid_credit_tax_amount_exact'])
                .toStringAsFixed(5) ||
        (requiredAmount(snapshot['total']) - amount).toStringAsFixed(2) !=
            money(document['adjusted_invoice_total'])) {
      throw const FormatException('Inconsistent unpaid service credit annex');
    }
    requiredAmount(document['amount_outstanding']);
  }

  final thermal = paper != 'A4';
  final thermalMargin = 1 * PdfPageFormat.mm;
  const thermalQrBottomClearanceMm = 10.0;
  const thermalBottomMargin = 2.0;
  final thermalRollWidthMm = thermal
      ? invoiceRollMediaWidthMillimeters(paper)
      : 0.0;
  final thermalHorizontalMargin = thermal
      ? thermalMargin +
            math.max(
              0,
              (thermalRollWidthMm - invoicePrintableWidthMillimeters(paper)) *
                  PdfPageFormat.mm /
                  2,
            )
      : thermalMargin;
  // The A4 invoice is still a separate layout, but compact document spacing
  // keeps ordinary receipts (including the QR) on one sheet when they fit.
  const a4Margin = 10.0;
  const a4LogoWidth = 78.0;
  final thermalTextCharacters = paper == '58' ? 24 : 40;
  final fieldLabelCharacters = paper == '58' ? 8 : 13;
  final fieldValueCharacters = paper == '58' ? 12 : 22;
  var measuredThermalContentMm = 0.0;
  late final PdfPageFormat format;
  final ar = pw.Font.ttf(fontBytes.buffer.asByteData());
  final en = await loadSabihaLatinPdfFont();
  int estimatedTextLines(String value, int charactersPerLine) =>
      value.split('\n').fold<int>(0, (sum, line) {
        final length = line.trim().length;
        return sum + math.max(1, (length / charactersPerLine).ceil());
      });

  double estimatedTextHeightMm(
    String value,
    double fontSize,
    int charactersPerLine,
  ) {
    final lines = estimatedTextLines(value, charactersPerLine);
    // Font sizes are PDF points; PdfPageFormat.mm is points per millimeter.
    // Divide to convert points into roll millimeters. Multiplying by mm/72
    // under-estimated content by almost nine times and clipped long receipts.
    final lineHeightMm = (fontSize * 1.2 / PdfPageFormat.mm) + .35;
    return math.max(1, lines) * lineHeightMm;
  }

  double estimatedColumnTextHeightMm(
    String value,
    double fontSize,
    int baseCharacters,
  ) {
    final scaledCharacters = math.max(
      6,
      (baseCharacters * 9 / fontSize).floor(),
    );
    return estimatedTextHeightMm(value, fontSize, scaledCharacters);
  }

  final thermalLogoBytes = thermal
      ? (await rootBundle.load('assets/sabiha_brand_thermal_mono.png')).buffer
            .asUint8List()
      : logo;
  // A larger centered monochrome derivative of the approved mark keeps the
  // brand readable on a thermal head without changing the color source asset.
  final thermalLogoWidth = paper == '58' ? 122.0 : 145.0;
  double logoHeightMm = thermalLogoWidth / PdfPageFormat.mm;
  if (thermalLogoBytes.length >= 24) {
    final png = ByteData.sublistView(thermalLogoBytes);
    final imageWidth = png.getUint32(16);
    final imageHeight = png.getUint32(20);
    if (imageWidth > 0 && imageHeight > 0) {
      logoHeightMm *= imageHeight / imageWidth;
    }
  }
  if (thermal) measuredThermalContentMm += logoHeightMm + 1;

  pw.Widget text(
    String value, {
    double? size,
    bool measureHeight = true,
    bool bold = false,
  }) {
    value = value.replaceAll('—', '-').replaceAll('–', '-');
    final runs = RegExp(r'[\u0600-\u06ff]+|[^\u0600-\u06ff]+')
        .allMatches(value)
        .map((match) => match[0]!)
        .toList(growable: false);
    final fontSize = size ?? (thermal ? 11 : 10);
    if (thermal && measureHeight) {
      final charsPerLine = math.max(
        6,
        (thermalTextCharacters * 9 / fontSize).floor(),
      );
      measuredThermalContentMm += estimatedTextHeightMm(
        value,
        fontSize,
        charsPerLine,
      );
    }
    return pw.Align(
      alignment: arabic ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
      child: pw.RichText(
        textAlign: arabic ? pw.TextAlign.right : pw.TextAlign.left,
        textDirection: arabic ? pw.TextDirection.rtl : pw.TextDirection.ltr,
        text: pw.TextSpan(
          children: [
            for (final run in runs)
              pw.TextSpan(
                text: run,
                style: pw.TextStyle(
                  font: RegExp(r'[\u0600-\u06ff]').hasMatch(run) ? ar : en,
                  fontFallback: [ar, en],
                  fontSize: fontSize,
                  fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
                ),
              ),
          ],
        ),
      ),
    );
  }

  pw.Widget field(
    String label,
    String value, {
    double? size,
    bool bold = false,
    bool emphasize = false,
  }) {
    final fontSize = size ?? (thermal ? 10 : 10);
    if (thermal) {
      final labelHeight = estimatedColumnTextHeightMm(
        label,
        fontSize,
        fieldLabelCharacters,
      );
      final valueHeight = estimatedColumnTextHeightMm(
        value,
        fontSize,
        fieldValueCharacters,
      );
      measuredThermalContentMm +=
          math.max(labelHeight, valueHeight) + (emphasize ? 1.4 : .25);
    }
    return pw.Container(
      padding: pw.EdgeInsets.symmetric(
        horizontal: emphasize ? 2 : 0,
        vertical: emphasize ? 1.5 : 0,
      ),
      decoration: emphasize
          ? pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(width: .8, color: PdfColors.black),
                bottom: pw.BorderSide(width: .8, color: PdfColors.black),
              ),
            )
          : null,
      child: pw.Padding(
        padding: pw.EdgeInsets.only(bottom: thermal ? .6 : 0),
        child: pw.Directionality(
          textDirection: arabic ? pw.TextDirection.rtl : pw.TextDirection.ltr,
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 5,
                child: text(
                  label,
                  size: size,
                  measureHeight: false,
                  bold: bold || emphasize,
                ),
              ),
              pw.SizedBox(width: 8),
              pw.Expanded(
                flex: 6,
                child: text(
                  value,
                  size: size,
                  measureHeight: false,
                  bold: bold || emphasize,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  pw.Widget receiptItem(Map<String, dynamic> row) {
    final name = '${arabic ? row['name'] : row['name_en'] ?? row['name']}';
    final rightValue = refundReceipt == null
        ? '${invoiceAmount(row['subtotal'])} EGP'
        : '${money(row['amount'])} EGP';
    final detail = refundReceipt == null
        ? '${row['quantity']} × ${invoiceAmount(row['unit_price'])} EGP'
        : (arabic ? 'المبلغ المسترد' : 'Refunded amount');
    final baseSize = thermal ? 10.5 : 10.0;
    if (thermal) {
      final stackedNameAndQuantityMm =
          estimatedTextHeightMm(name, baseSize, thermalTextCharacters) +
          estimatedTextHeightMm(detail, 9, thermalTextCharacters);
      final adjacentAmountMm = estimatedTextHeightMm(
        rightValue,
        10,
        fieldValueCharacters,
      );
      measuredThermalContentMm +=
          math.max(stackedNameAndQuantityMm, adjacentAmountMm) + .8;
    }
    return pw.Padding(
      padding: pw.EdgeInsets.only(bottom: thermal ? 1.0 : 2.5),
      child: pw.Directionality(
        textDirection: arabic ? pw.TextDirection.rtl : pw.TextDirection.ltr,
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              flex: 7,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  text(name, size: baseSize, measureHeight: false, bold: true),
                  text(detail, size: 9, measureHeight: false),
                ],
              ),
            ),
            pw.SizedBox(width: 3),
            pw.Expanded(
              flex: 3,
              child: pw.Align(
                alignment: arabic
                    ? pw.Alignment.topLeft
                    : pw.Alignment.topRight,
                child: text(
                  rightValue,
                  size: 10,
                  measureHeight: false,
                  bold: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  final pdf = pw.Document(
    title: commercialReceipt
        ? 'Sabiha Hub Commercial Receipt ${invoiceNumber(document)}'
        : 'Sabiha Hub Invoice ${invoiceNumber(document)}',
  );
  final branch = Map<String, dynamic>.from(snapshot['branch']);
  final customer = document['customer'] is Map
      ? Map<String, dynamic>.from(document['customer'] as Map)
      : snapshot['customer'] is Map
      ? Map<String, dynamic>.from(snapshot['customer'] as Map)
      : document['test_customer'] is Map
      ? Map<String, dynamic>.from(document['test_customer'] as Map)
      : null;
  final cashier =
      document['cashier_name'] ??
      snapshot['cashier_name'] ??
      document['cashier'] ??
      snapshot['cashier'];
  final cashierName = cashier is Map
      ? (cashier['name'] ?? cashier['name_ar'] ?? cashier['name_en'])
      : cashier;
  final station =
      document['pos_number'] ??
      document['station_number'] ??
      snapshot['pos_number'] ??
      snapshot['station_number'];
  final subtotalBeforeDiscount =
      snapshot['subtotal_before_discount'] ??
      snapshot['subtotal'] ??
      (refundReceipt == null &&
              lines.every(
                (line) => line['quantity'] is num && line['unit_price'] is num,
              )
          ? lines.fold<num>(
              0,
              (sum, line) =>
                  sum + (line['quantity'] as num) * (line['unit_price'] as num),
            )
          : null);
  final invoiceNotes = arabic
      ? snapshot['invoice_notes_ar'] ??
            snapshot['notes_ar'] ??
            snapshot['invoice_notes'] ??
            snapshot['notes']
      : snapshot['invoice_notes_en'] ??
            snapshot['notes_en'] ??
            snapshot['invoice_notes'] ??
            snapshot['notes'];
  final loyaltyEarned = snapshot['loyalty_earning'] is Map
      ? Map<String, dynamic>.from(snapshot['loyalty_earning'] as Map)
      : null;
  final paymentBreakdown = validatedInvoicePaymentBreakdown(
    document['payment_breakdown'] ?? snapshot['payment_breakdown'],
    paidAmount: document['paid_amount'],
  );
  final collectionReturnsSource =
      document['collection_returns'] ??
      (document['payment_breakdown'] is Map
          ? (document['payment_breakdown'] as Map)['collection_returns']
          : null);
  final collectionReturns = collectionReturnsSource is List
      ? collectionReturnsSource
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList(growable: false)
      : const <Map<String, dynamic>>[];
  final vehicle = document['vehicle'] is Map
      ? Map<String, dynamic>.from(document['vehicle'] as Map)
      : snapshot['vehicle'] is Map
      ? Map<String, dynamic>.from(snapshot['vehicle'] as Map)
      : null;
  final businessName =
      '${snapshot['business_name_ar'] ?? snapshot['business_name'] ?? ''}'
          .trim();
  final branchPhone =
      '${branch['whatsapp_phone'] ?? branch['contact_phone'] ?? document['branch_phone'] ?? ''}'
          .trim();
  final paymentStatus = document['payment_status'] == 'sandbox_succeeded'
      ? (arabic
            ? 'محاكاة فقط — لا تحصيل حقيقي'
            : 'QA simulation — no real collection')
      : invoiceState(document['payment_status'], arabic);
  final paymentMethod = document['payment_method'] == 'cash_simulated'
      ? (arabic ? 'نقدي تجريبي' : 'Simulated cash')
      : invoiceState(document['payment_method'], arabic);
  final receiptContent = <pw.Widget>[
    pw.Center(
      child: pw.Image(
        pw.MemoryImage(thermal ? thermalLogoBytes : logo),
        width: thermal ? thermalLogoWidth : a4LogoWidth,
      ),
    ),
    if (businessName.isNotEmpty && businessName.toLowerCase() != 'sabiha hub')
      text(businessName, size: thermal ? 10 : 12),
    if (reprint)
      text(
        invoiceReprintCopyLabel(arabic),
        size: thermal ? 11 : 14,
        bold: true,
      ),
    if (document['qa_simulation'] == true || snapshot['qa_simulation'] == true)
      text(
        arabic
            ? 'نسخة اختبار فقط — ليست إيصالًا ضريبيًا'
            : 'QA TEST ONLY — NOT A TAX RECEIPT',
        size: thermal ? 10 : 12,
      ),
    text(
      refundReceipt == null
          ? commercialReceipt
                ? (arabic ? 'إيصال بيع تجاري' : 'Commercial sales receipt')
                : (arabic ? 'فاتورة' : 'Invoice')
          : (arabic ? 'إيصال استرداد داخلي' : 'Internal refund receipt'),
    ),
    text(
      refundReceipt == null
          ? invoiceNumber(document)
          : '${refundReceipt['refund_number']}',
    ),
    if (refundReceipt != null)
      field(
        arabic ? 'الفاتورة الأصلية' : 'Original invoice',
        invoiceNumber(document),
      ),
    field(
      arabic
          ? 'التاريخ والوقت · ${dateDocument['issued_at_branch_local'] != null
                ? 'توقيت الفرع'
                : dateDocument['issued_at_cairo'] != null
                ? 'القاهرة'
                : 'UTC'}'
          : 'Date & time · ${dateDocument['issued_at_branch_local'] != null
                ? 'Branch time'
                : dateDocument['issued_at_cairo'] != null
                ? 'Cairo'
                : 'UTC'}',
      _compactReceiptDate(dateDocument),
    ),
    if (snapshot['service_appointments'] is List)
      for (final appointment in snapshot['service_appointments'] as List)
        if (appointment is Map)
          text(
            invoiceServiceAppointmentLabel(appointment, arabic),
            size: thermal ? 8 : 10,
          ),
    for (final key in [
      if (arabic) 'name_ar' else 'name_en',
      if (arabic) 'address_ar' else 'address_en',
    ])
      if ((branch[key] ?? '').toString().isNotEmpty) text('${branch[key]}'),
    if (branchPhone.isNotEmpty)
      field(arabic ? 'رقم التواصل' : 'Contact', branchPhone),
    if (cashierName is String && cashierName.trim().isNotEmpty)
      field(arabic ? 'الكاشير' : 'Cashier', cashierName.trim()),
    if (!commercialReceipt && station is String && station.trim().isNotEmpty)
      field(arabic ? 'نقطة البيع' : 'POS station', station.trim()),
    if (customer != null) ...[
      if ((customer['name'] ?? customer['full_name']) is String)
        field(
          arabic ? 'العميل' : 'Customer',
          '${customer['name'] ?? customer['full_name']}',
        ),
      if ((customer['phone'] ?? customer['phone_number']) is String)
        field(
          arabic ? 'الهاتف' : 'Phone',
          '${customer['phone'] ?? customer['phone_number']}',
        ),
    ],
    if (vehicle != null &&
        (vehicle['plate_number'] ?? vehicle['plate']) is String)
      field(
        arabic ? 'السيارة / اللوحة' : 'Vehicle / plate',
        '${vehicle['plate_number'] ?? vehicle['plate']}',
      ),
    if ((document['plate_number'] ?? snapshot['plate_number']) is String &&
        (document['plate_number'] ?? snapshot['plate_number'])
            .toString()
            .trim()
            .isNotEmpty)
      field(
        arabic ? 'لوحة السيارة' : 'Vehicle plate',
        '${document['plate_number'] ?? snapshot['plate_number']}',
      ),
    field(arabic ? 'حالة الدفع' : 'Payment status', paymentStatus),
    field(arabic ? 'وسيلة الدفع' : 'Payment method', paymentMethod),
    for (final row in lines) ...[
      receiptItem(row),
      if (refundReceipt == null && showVatDetails) ...[
        if (snapshot['tax_rate_percent'] == null &&
            invoiceLineVatDetails(row)['rate_percent'] != null)
          field(
            arabic ? 'نسبة ضريبة البند' : 'Item VAT rate',
            '${invoiceLineVatDetails(row)['rate_percent']}%',
            size: thermal ? 8 : 10,
          ),
        if (invoiceLineVatDetails(row)['tax_amount'] != null)
          field(
            arabic ? 'ضريبة البند' : 'Item VAT',
            '${invoiceAmount(invoiceLineVatDetails(row)['tax_amount'])} EGP',
            size: thermal ? 8 : 10,
          ),
      ],
      if (refundReceipt == null &&
          isPositive(row['discount'] ?? row['discount_exact']))
        field(
          arabic ? 'خصم البند' : 'Line discount',
          '${invoiceAmount(row['discount'] ?? row['discount_exact'])} EGP',
          size: thermal ? 8 : 10,
        ),
    ],
    if (refundReceipt == null) ...[
      if (isPositive(snapshot['discount']) && subtotalBeforeDiscount != null)
        field(
          arabic ? 'الإجمالي قبل الخصم' : 'Subtotal before discount',
          '${invoiceAmount(subtotalBeforeDiscount)} EGP',
        ),
      if (isPositive(snapshot['discount']))
        field(
          arabic ? 'الخصم' : 'Discount',
          '${invoiceAmount(snapshot['discount'])} EGP',
        ),
      if (snapshot['loyalty'] is Map) ...[
        if ((snapshot['loyalty'] as Map)['original_total'] != null)
          field(
            arabic
                ? 'الإجمالي قبل استبدال النقاط'
                : 'Total before points redeemed',
            '${invoiceAmount((snapshot['loyalty'] as Map)['original_total'])} EGP',
          ),
        field(
          arabic ? 'نقاط الولاء المستبدلة' : 'Loyalty points redeemed',
          '${(snapshot['loyalty'] as Map)['points']}',
        ),
        field(
          arabic ? 'خصم الولاء' : 'Loyalty discount',
          '${invoiceAmount((snapshot['loyalty'] as Map)['payable_discount'])} EGP',
        ),
      ],
      if (loyaltyEarned != null) ...[
        if (loyaltyEarned['points_earned'] != null)
          field(
            arabic ? 'نقاط مكتسبة من العملية' : 'Points earned on this sale',
            '${loyaltyEarned['points_earned']}',
          ),
        if (loyaltyEarned['balance_after'] != null)
          field(
            arabic ? 'رصيد النقاط الجديد' : 'New points balance',
            '${loyaltyEarned['balance_after']}',
          ),
      ],
      if (snapshot['visit_loyalty'] is Map) ...[
        text(
          arabic
              ? 'مكافأة الزيارات: ${(snapshot['visit_loyalty'] as Map)['visits_redeemed']} زيارة تغطي ${(snapshot['visit_loyalty'] as Map)['covered_service_units']} وحدة خدمة'
              : 'Visit reward: ${(snapshot['visit_loyalty'] as Map)['visits_redeemed']} visit(s), ${(snapshot['visit_loyalty'] as Map)['covered_service_units']} service unit(s)',
          size: thermal ? 8 : 10,
        ),
        field(
          arabic ? 'التغطية قبل الضريبة' : 'Coverage before tax',
          '${invoiceAmount((snapshot['visit_loyalty'] as Map)['net_coverage_exact'])} EGP',
          size: thermal ? 8 : 10,
        ),
        text(
          arabic
              ? 'تخفيض الإجمالي شامل أثر الضريبة: ${invoiceAmount((snapshot['visit_loyalty'] as Map)['payable_discount'])} جنيه'
              : 'Total reduction including tax effect: ${invoiceAmount((snapshot['visit_loyalty'] as Map)['payable_discount'])} EGP',
          size: thermal ? 8 : 10,
        ),
      ],
      if (snapshot['delivery_fee'] != null)
        field(
          arabic ? 'التوصيل' : 'Delivery',
          '${snapshot['delivery_fee']} EGP',
        ),
      if (showVatDetails) ...[
        if (snapshot['tax_rate_percent'] != null)
          field(
            arabic ? 'نسبة الضريبة' : 'Tax rate',
            '${snapshot['tax_rate_percent']}%',
          ),
        field(
          arabic ? 'الضريبة' : 'Tax',
          '${invoiceAmount(snapshot['tax_amount'])} EGP',
        ),
      ],
      if (document['paid_amount'] != null && paymentBreakdown == null)
        field(
          arabic ? 'المبلغ المدفوع' : 'Amount paid',
          '${invoiceAmount(document['paid_amount'])} EGP',
        ),
      if (paymentBreakdown != null) ...[
        if (isPositive(paymentBreakdown['cash']))
          field(
            arabic ? 'المدفوع نقدًا' : 'Cash paid',
            '${invoiceAmount(paymentBreakdown['cash'])} EGP',
          ),
        if (isPositive(paymentBreakdown['cash']) &&
            paymentBreakdown['tendered_cash'] != null)
          field(
            arabic ? 'المبلغ النقدي المستلم' : 'Cash received',
            '${invoiceAmount(paymentBreakdown['tendered_cash'])} EGP',
          ),
        if (isPositive(paymentBreakdown['card']))
          field(
            arabic ? 'المدفوع بالبطاقة' : 'Card paid',
            '${invoiceAmount(paymentBreakdown['card'])} EGP',
          ),
        if (isPositive(paymentBreakdown['cash']) &&
            paymentBreakdown['change'] != null)
          field(
            arabic ? 'الباقي النقدي' : 'Cash change',
            '${invoiceAmount(paymentBreakdown['change'])} EGP',
          ),
      ],
      if (collectionReturns.isNotEmpty) ...[
        text(arabic ? 'ردود دفعات التحصيل' : 'Installment returns'),
        for (final returned in collectionReturns) ...[
          text('${returned['refund_number'] ?? returned['refund_id'] ?? ''}'),
          field(
            arabic ? 'طريقة الرد' : 'Return method',
            invoiceState('${returned['method'] ?? ''}', arabic),
          ),
          field(
            arabic ? 'قيمة الرد' : 'Returned amount',
            '${invoiceAmount(returned['amount'])} EGP',
          ),
          if ('${returned['reason'] ?? ''}'.trim().isNotEmpty)
            field(
              arabic ? 'سبب الرد' : 'Return reason',
              '${returned['reason']}',
            ),
        ],
      ],
      if (serviceReturnHistory?['history_unavailable'] == true)
        text(
          arabic
              ? 'تعذر تحميل سجل إلغاء واسترداد الخدمات وقت إنشاء هذا الإيصال.'
              : 'Service cancellation and return history was unavailable when this receipt was created.',
          size: thermal ? 8 : 10,
        ),
      if (serviceReturns.isNotEmpty) ...[
        text(
          arabic
              ? 'إلغاءات واستردادات الخدمات على الفاتورة الأصلية'
              : 'Service cancellations and returns on the original invoice',
        ),
        for (final returned in serviceReturns) ...[
          text(
            '${returned['return_number'] ?? ''} · ${arabic ? returned['service_name'] ?? '' : returned['service_name_en'] ?? returned['service_name'] ?? ''}',
          ),
          field(
            arabic ? 'الحالة' : 'Status',
            '${returned['customer_status'] ?? (returned['cancelled'] == true ? (arabic ? 'ملغي' : 'Cancelled') : (arabic ? 'مسترد' : 'Returned'))}',
          ),
          field(
            arabic ? 'المبلغ المسترد' : 'Refunded amount',
            '${money(returned['refund_amount'])} EGP',
          ),
          field(
            arabic
                ? 'الضريبة المستردة المسجلة بدقة'
                : 'Recorded refunded tax (exact)',
            '${exactInvoiceAmount(returned['tax_amount_exact'])} EGP',
          ),
          field(
            arabic ? 'النقاط المستخدمة / المعادة' : 'Points spent / restored',
            '${requiredAmount(returned['points_spent']).toInt()} / ${requiredAmount(returned['points_restored']).toInt()}',
          ),
        ],
        if (serviceReturnHistory?['refunded_amount'] != null)
          field(
            arabic ? 'إجمالي استردادات الخدمات' : 'Service return total',
            '${money(serviceReturnHistory?['refunded_amount'])} EGP',
          ),
      ],
      if (isPositive(document['amount_outstanding']))
        field(
          arabic ? 'المتبقي' : 'Outstanding balance',
          '${invoiceAmount(document['amount_outstanding'])} EGP',
        ),
      if (snapshot['payable_rounding'] is num &&
          snapshot['payable_rounding'] != 0)
        field(
          arabic ? 'تسوية التقريب' : 'Rounding adjustment',
          '${(snapshot['payable_rounding'] as num).toStringAsFixed(5)} EGP',
        ),
      if (credits.isNotEmpty) ...[
        text(arabic ? 'تسويات الخدمات غير المدفوعة' : 'Unpaid service credits'),
        for (final credit in credits) ...[
          text('${credit['number']}'),
          text(
            '${arabic ? credit['name'] : credit['name_en'] ?? credit['name']}',
          ),
          field(
            arabic ? 'وحدة الخدمة' : 'Service unit',
            '${credit['unit_number']}',
          ),
          field(
            arabic ? 'قيمة التسوية' : 'Credit amount',
            '${money(credit['amount'])} EGP',
          ),
        ],
        field(
          arabic ? 'إجمالي التسويات' : 'Total credits',
          '${money(document['unpaid_credit_amount'])} EGP',
        ),
        field(
          arabic ? 'الضريبة ضمن التسويات' : 'Tax included in credits',
          '${requiredAmount(document['unpaid_credit_tax_amount_exact']).toStringAsFixed(5)} EGP',
        ),
        field(
          arabic ? 'الإجمالي بعد التسويات' : 'Total after credits',
          '${money(document['adjusted_invoice_total'])} EGP',
        ),
        field(
          arabic ? 'المبلغ المستحق' : 'Amount outstanding',
          '${money(document['amount_outstanding'])} EGP',
        ),
        text(
          arabic
              ? 'تسوية داخلية؛ الفاتورة الأصلية محفوظة. ليست مستندًا معتمدًا من مصلحة الضرائب.'
              : 'Internal credit; original invoice preserved. Not an ETA-approved document.',
        ),
      ],
      if ((num.tryParse('${document['refund_amount']}') ?? 0) > 0) ...[
        field(
          arabic ? 'إجمالي المبلغ المسترد' : 'Total refunded',
          '${money(document['refund_amount'])} EGP',
        ),
        field(
          arabic ? 'صافي التحصيل' : 'Net collected',
          '${money(document['net_collected'])} EGP',
        ),
      ],
    ] else ...[
      field(
        arabic ? 'الخصم الأصلي المخصص' : 'Allocated original discount',
        '${refundExactSum('discount_exact')} EGP',
      ),
      field(
        arabic ? 'الضريبة المستردة' : 'Refunded tax',
        '${refundExactSum('tax_amount_exact')} EGP',
      ),
      if (refundReceipt['payment_event_recorded'] == false)
        text(
          arabic
              ? 'لا توجد حركة مالية لهذا الإيصال'
              : 'No payment movement for this receipt',
        ),
      text(
        arabic
            ? 'إيصال داخلي غير معتمد من ETA'
            : 'Internal receipt, not ETA approved',
      ),
    ],
    if (document['service_status'] != null &&
        invoiceSnapshotHasServices(snapshot))
      field(
        arabic ? 'حالة الخدمة' : 'Service status',
        invoiceState(document['service_status'], arabic),
      ),
    if (invoiceNotes is String && invoiceNotes.trim().isNotEmpty)
      text('${arabic ? 'ملاحظات' : 'Notes'}: ${invoiceNotes.trim()}'),
    if (refundReceipt == null)
      field(
        arabic ? 'الإجمالي' : 'Total',
        '${invoiceAmount(snapshot['total'])} EGP',
        size: thermal ? 17 : 16,
        emphasize: thermal,
        bold: true,
      )
    else
      field(
        arabic ? 'إجمالي الاسترداد' : 'Refund total',
        '${money(refundReceipt['amount'])} EGP',
        size: thermal ? 17 : 16,
        emphasize: thermal,
        bold: true,
      ),
    text(
      arabic ? 'شكرًا لزيارتكم' : 'Thank you for visiting',
      size: thermal ? 9 : 12,
    ),
    if (invoiceUrl != null)
      pw.Inseparable(
        child: pw.Column(
          children: [
            pw.Center(
              child: pw.SvgImage(
                svg: buildSabihaQrSvg(invoiceUrl),
                width: invoiceReceiptQrMillimeters(paper) * PdfPageFormat.mm,
                height: invoiceReceiptQrMillimeters(paper) * PdfPageFormat.mm,
              ),
            ),
            if (refundReceipt != null)
              text(
                arabic
                    ? 'QR يفتح الفاتورة الأصلية وسجل الاسترداد'
                    : 'QR opens the original invoice and refund history',
              ),
          ],
        ),
      ),
    if (thermal && invoiceUrl != null)
      pw.SizedBox(height: thermalQrBottomClearanceMm * PdfPageFormat.mm),
  ];
  if (thermal) {
    final qrHeightMm = invoiceReceiptQrMillimeters(paper);
    // The roll grows from measured receipt content and QR size. One Page is
    // deliberate: MultiPage can move the inseparable QR block to a new sheet
    // when a printer preview applies its fixed fallback paper length.
    final estimatedHeightMm =
        measuredThermalContentMm +
        qrHeightMm +
        (thermalMargin / PdfPageFormat.mm) +
        thermalBottomMargin +
        thermalQrBottomClearanceMm +
        // Allow only a small shaping tolerance. The proportional reserve
        // previously left a long blank tail after the QR on short receipts;
        // the explicit QR clearance and bottom margin above already protect
        // its quiet zone before the printer cut.
        4.0;
    final rollHeightMm = math.max(
      paper == '58' ? 58.0 : 72.0,
      estimatedHeightMm,
    );
    format = PdfPageFormat(
      thermalRollWidthMm * PdfPageFormat.mm,
      rollHeightMm * PdfPageFormat.mm,
      marginAll: thermalMargin,
    );
    pdf.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.only(
          left: thermalHorizontalMargin,
          right: thermalHorizontalMargin,
          top: thermalMargin,
          bottom: thermalBottomMargin * PdfPageFormat.mm,
        ),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: receiptContent,
        ),
      ),
    );
  } else {
    format = PdfPageFormat.a4;
    pdf.addPage(
      pw.MultiPage(
        pageFormat: format,
        margin: const pw.EdgeInsets.all(a4Margin),
        build: (_) => receiptContent,
      ),
    );
  }
  return pdf.save();
}

/// Only an explicit authorization denial permits the typed customer fallback.
Future<Map<String, dynamic>> resolveInvoiceForViewer(
  SupabaseClient client,
  String token,
  String role,
) async {
  try {
    return Map<String, dynamic>.from(
      await client.rpc('resolve_invoice_document', params: {'p_token': token}),
    );
  } on PostgrestException catch (error) {
    if (role != 'customer' || error.code != '42501') rethrow;
    return reauthorizeOfflineInvoice(client, token);
  }
}

bool isOfflineHistoryInvoice(Map document) =>
    document['schema_version'] == 'offline-customer-invoice-v1' &&
    document['source_kind'] == 'offline_walk_in';

Future<Map<String, dynamic>> reauthorizeOfflineInvoice(
  SupabaseClient client,
  String token,
) async {
  final result = Map<String, dynamic>.from(
    await client.rpc(
      'get_my_offline_invoice_by_token',
      params: {'p_token': token},
    ),
  );
  if (!isOfflineHistoryInvoice(result) || result['document_token'] != token) {
    throw const FormatException('Typed invoice unavailable');
  }
  return result;
}

/// Cold/warm links are held until authentication; the database still verifies ownership.
class InvoiceLinkCoordinator {
  static final _links = AppLinks();
  static SupabaseClient? _client;
  static String? _pending;
  static bool _opening = false;
  static bool _authenticationPrompted = false;
  static bool _authNavigationReady = false;
  static VoidCallback? _onAuthenticationRequired;
  static const _origin = invoicePortalOriginFromBuild;
  static void initialize(
    SupabaseClient client,
    GlobalKey<NavigatorState> navigator, {
    VoidCallback? onAuthenticationRequired,
  }) {
    _client = client;
    _onAuthenticationRequired = onAuthenticationRequired;
    _authNavigationReady = client.auth.currentUser != null;
    void receive(Uri uri) {
      final token = invoiceTokenFromInput(uri.toString());
      if (uri.scheme == 'sabiha-invoice' && token != null) {
        if (_pending != token) _authenticationPrompted = false;
        _pending = token;
        flush(client, navigator);
        return;
      }
      final configured = Uri.tryParse(_origin);
      final qaCurrentOrigin =
          AppConfig.isQaStaging && kIsWeb && uri.origin == Uri.base.origin;
      if (!['https', 'http'].contains(uri.scheme) ||
          !(qaCurrentOrigin ||
              configured != null &&
                  configured.hasAuthority &&
                  _origin.isNotEmpty &&
                  uri.origin == configured.origin)) {
        return;
      }
      final nextToken = invoiceTokenFromInput(uri.toString());
      if (_pending != nextToken) _authenticationPrompted = false;
      _pending = nextToken;
      // A cold QR link is delivered before MaterialApp's first frame. At that
      // point `initialize` intentionally leaves navigation unready, so a
      // signed-out visitor would otherwise remain on the home page forever.
      // Mark navigation ready once the first route exists; flush() will send
      // the visitor through the normal login flow and retain the pending
      // token. Authorization still happens in the invoice RPC after login.
      if (kIsWeb && client.auth.currentUser == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_client == client && navigator.currentState != null) {
            _authNavigationReady = true;
            flush(client, navigator);
          }
        });
        return;
      }
      flush(client, navigator);
    }

    _links.uriLinkStream.listen(receive, onError: (_) {});
    _links.getInitialLink().then((uri) {
      if (uri != null) receive(uri);
    });
    // Web cold links use the same authenticated resolver as mobile links.
    // The database still checks the signed-in customer's ownership or staff
    // branch permission before returning invoice data.
    if (kIsWeb && Uri.base.queryParameters.containsKey('invoice')) {
      receive(Uri.base);
    }
    client.auth.onAuthStateChange.listen((event) {
      if (event.event == AuthChangeEvent.signedIn ||
          event.event == AuthChangeEvent.signedOut) {
        _authNavigationReady = false;
      }
      flush(client, navigator);
    });
  }

  static void markNavigationReady(GlobalKey<NavigatorState> navigator) {
    _authNavigationReady = true;
    flushIfInitialized(navigator);
  }

  static void flushIfInitialized(GlobalKey<NavigatorState> navigator) {
    final client = _client;
    if (client != null) flush(client, navigator);
  }

  static void flush(
    SupabaseClient client,
    GlobalKey<NavigatorState> navigator,
  ) {
    if (_pending == null || _opening || !_authNavigationReady) {
      return;
    }
    if (client.auth.currentUser == null) {
      if (!_authenticationPrompted && _onAuthenticationRequired != null) {
        _authenticationPrompted = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_pending != null &&
              !_opening &&
              _authNavigationReady &&
              client.auth.currentUser == null) {
            _onAuthenticationRequired?.call();
          }
        });
      }
      return;
    }
    _authenticationPrompted = false;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (navigator.currentState == null ||
          _opening ||
          _pending == null ||
          !_authNavigationReady ||
          client.auth.currentUser == null) {
        return;
      }
      _opening = true;
      final token = _pending;
      _pending = null;
      try {
        var role = 'customer';
        try {
          final staff = await client
              .from('staff_profiles')
              .select('role,is_active,permissions')
              .eq('user_id', client.auth.currentUser!.id)
              .maybeSingle();
          if (staff != null &&
              staff['is_active'] == true &&
              (staff['role'] == 'owner' ||
                  staff['role'] == 'manager' ||
                  staff['role'] == 'employee' &&
                      staff['permissions'] is Map &&
                      staff['permissions']['cashier'] == true)) {
            role = staff['role'];
          }
        } catch (_) {}
        if (navigator.currentState == null) return;
        await navigator.currentState!.push(
          MaterialPageRoute(
            builder: (_) => InvoiceDocumentsScreen(
              client: client,
              initialToken: token,
              role: role,
            ),
          ),
        );
      } finally {
        _opening = false;
      }
    });
  }
}

abstract class BookingServiceReturnHistoryGateway {
  Future<Map<String, dynamic>> read(String invoice);
}

class SupabaseBookingServiceReturnHistoryGateway
    implements BookingServiceReturnHistoryGateway {
  SupabaseBookingServiceReturnHistoryGateway(this.client);
  final SupabaseClient client;

  @override
  Future<Map<String, dynamic>> read(String invoice) async =>
      Map<String, dynamic>.from(
        await client.rpc(
          'list_customer_booking_service_returns',
          params: {'p_invoice': invoice},
        ) as Map,
      );
}

class BookingServiceReturnHistoryPanel extends StatelessWidget {
  const BookingServiceReturnHistoryPanel({
    super.key,
    required this.history,
    required this.arabic,
    this.customerView = false,
  });

  final Map<String, dynamic>? history;
  final bool arabic;
  final bool customerView;

  String _money(Object? value) =>
      '${value is num ? value.toStringAsFixed(2) : '0.00'} EGP';

  String _exactTax(Object? value) {
    final amount = value is num ? value : num.tryParse('$value');
    if (amount == null || !amount.isFinite || amount < 0) return '— EGP';
    return '${amount == num.parse(amount.toStringAsFixed(2)) ? amount.toStringAsFixed(2) : amount.toStringAsFixed(5)} EGP';
  }

  @override
  Widget build(BuildContext context) {
    String t(String ar, String en) => arabic ? ar : en;
    final entries =
        (history?['service_returns'] as List?)
            ?.whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList() ??
        const <Map<String, dynamic>>[];
    return Card(
      key: const ValueKey('invoice-booking-service-return-history'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t('استردادات الخدمات', 'Service returns'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (history?['history_unavailable'] == true)
              Text(
                t(
                  'سجل استردادات الخدمات غير متاح لهذه الجلسة أو الصلاحية.',
                  'Service return history is unavailable to this session or permission.',
                ),
              ),
            if (history?['history_unavailable'] != true && entries.isEmpty)
              Text(
                t(
                  'لا توجد استردادات خدمات مسجلة.',
                  'No service returns recorded.',
                ),
              ),
            for (final entry in entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.assignment_return_outlined),
                title: Text(
                  '${entry['return_number'] ?? ''} · ${arabic ? entry['service_name'] ?? '' : entry['service_name_en'] ?? entry['service_name'] ?? ''}',
                ),
                subtitle: Text(
                  [
                    '${t('المبلغ المسترد', 'Refund amount')}: ${_money(entry['refund_amount'])}',
                    '${t('الضريبة المسجلة بدقة', 'Recorded tax (exact)')}: ${_exactTax(entry['tax_amount_exact'])}',
                    '${t('النقاط المستخدمة / المعادة', 'Points spent / restored')}: ${entry['points_spent'] ?? 0} / ${entry['points_restored'] ?? 0}',
                    if (customerView)
                      '${t('الحالة', 'Status')}: ${entry['customer_status'] ?? (entry['cancelled'] == true ? t('ملغي', 'Cancelled') : t('مسترد', 'Returned'))}',
                    if (!customerView &&
                        entry['manager_approval_required'] == true)
                      t(
                        'الاعتماد: مالك أو مدير مخوّل صراحةً',
                        'Approval: owner or explicitly authorized manager',
                      ),
                    if (!customerView && entry['required_permissions'] is List)
                      '${t('الصلاحيات وقت العملية', 'Permissions at action time')}: ${(entry['required_permissions'] as List).join(', ')}',
                    if (!customerView &&
                        entry['physical_clearance_confirmed'] == true)
                      t(
                        'تم توثيق الإخلاء المادي قبل الإلغاء',
                        'Physical clearance was recorded before cancellation',
                      ),
                    if (!customerView && entry['reason'] != null)
                      '${t('السبب', 'Reason')}: ${entry['reason']}',
                    if (!customerView && entry['commission_reversed'] != null)
                      '${t('العمولة المعكوسة', 'Commission reversed')}: ${_money(entry['commission_reversed'])}',
                    if (!customerView)
                      '${t('المخزون', 'Inventory')}: ${entry['inventory_note'] ?? (entry['inventory_restored'] == true ? t('أعيد', 'Restored') : t('لم يُعد تلقائيًا', 'Not restored automatically'))}',
                    if (!customerView &&
                        (entry['actor_name'] ?? entry['actor_id']) != null)
                      '${t('المنفذ', 'Actor')}: ${entry['actor_name'] ?? entry['actor_id']}',
                  ].join('\n'),
                ),
                isThreeLine: true,
              ),
          ],
        ),
      ),
    );
  }
}

class InvoiceDocumentsScreen extends StatefulWidget {
  final SupabaseClient client;
  final String? initialToken;
  final String? initialOrderId;
  final String? initialRegisterFilter;
  final String? initialSearch;
  final String role;
  final InvoicePrintingService? printingService;
  final PrinterDeviceStore? printerDeviceStore;
  final BookingServiceReturnHistoryGateway? bookingReturnHistoryGateway;
  const InvoiceDocumentsScreen({
    super.key,
    required this.client,
    this.initialToken,
    this.initialOrderId,
    this.initialRegisterFilter,
    this.initialSearch,
    this.role = 'customer',
    this.printingService,
    this.printerDeviceStore,
    this.bookingReturnHistoryGateway,
  });
  @override
  State<InvoiceDocumentsScreen> createState() => _InvoiceDocumentsScreenState();
}

/// Restricts an order-originated receipt view to that order's authorized
/// invoice rows. A missing match stays empty instead of falling back to the
/// customer's general invoice history.
List<Map<String, dynamic>> invoiceDocumentsForOrder(
  Iterable<Map<String, dynamic>> documents,
  String? orderId,
) {
  final rows = documents.toList(growable: false);
  if (orderId == null) return rows;
  return rows
      .where((row) => row['order_id']?.toString() == orderId)
      .toList(growable: false);
}

/// Accepts ISO dates and common day-first date entry for invoice register
/// searches. The database list RPC supplies branch-local timestamps, which
/// are used to match the selected business date.
String? invoiceDateSearchKey(String input) {
  final value = input.trim();
  final iso = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$').firstMatch(value);
  final dayFirst = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$')
      .firstMatch(value);
  final year = int.tryParse(iso?.group(1) ?? dayFirst?.group(3) ?? '');
  final month = int.tryParse(iso?.group(2) ?? dayFirst?.group(2) ?? '');
  final day = int.tryParse(iso?.group(3) ?? dayFirst?.group(1) ?? '');
  if (year == null || month == null || day == null) return null;
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';
}

bool invoicePaymentStatusIsOpen(dynamic rawStatus) {
  final status = rawStatus?.toString();
  return status == null ||
      const {
        'unpaid',
        'partially_paid',
        'verification_required',
      }.contains(status);
}

bool invoicePaymentStatusIsCompleted(dynamic rawStatus) => const {
  'paid',
  'refunded',
  'partially_refunded',
  'cancelled',
  'settled_by_credit',
  'covered_by_reward',
}.contains(rawStatus?.toString());

List<Map<String, dynamic>> filterInvoiceRegisterRows(
  Iterable<Map<String, dynamic>> documents,
  String filter,
) {
  final rows = documents.toList(growable: false);
  return switch (filter) {
    'paid' =>
      rows
          .where((row) => row['payment_status']?.toString() == 'paid')
          .toList(growable: false),
    'completed' =>
      rows
          .where(
            (row) => invoicePaymentStatusIsCompleted(row['payment_status']),
          )
          .toList(growable: false),
    'all' => rows,
    _ =>
      rows
          .where((row) => invoicePaymentStatusIsOpen(row['payment_status']))
          .toList(growable: false),
  };
}

class _InvoiceDocumentsScreenState extends State<InvoiceDocumentsScreen> {
  final searchInput = TextEditingController();
  final GlobalKey _invoiceDetailAnchor = GlobalKey();
  List<Map<String, dynamic>> rows = [];
  Map<String, dynamic>? document;
  String paper = 'A4';
  bool busy = false;
  String registerFilter = 'open';
  String? error;
  String? notice;
  Map<String, dynamic>? bookingReturnHistory;
  StreamSubscription<AuthState>? _authSubscription;
  int _authorizationEpoch = 0;
  String? get _currentActor {
    try {
      return widget.client.auth.currentUser?.id;
    } on AuthException {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    registerFilter =
        widget.initialRegisterFilter ??
        (widget.role == 'customer' ? 'all' : 'open');
    if (!const {'open', 'paid', 'completed', 'all'}.contains(registerFilter)) {
      registerFilter = widget.role == 'customer' ? 'all' : 'open';
    }
    searchInput.text = widget.initialSearch?.trim() ?? '';
    try {
      final initialSession = widget.client.auth.currentSession;
      var replayPending = true;
      _authSubscription = widget.client.auth.onAuthStateChange.listen((event) {
        // GoTrue replays its latest event to a new subscriber. The session
        // captured before load already accounts for this one event; it is not
        // a new sign-in. Live sign-out, actor changes and later events still
        // invalidate every pending result and sensitive document.
        final sameInitialSession =
            replayPending && matchesInitialAuthReplay(event, initialSession);
        replayPending = false;
        if (sameInitialSession) return;
        if (event.event != AuthChangeEvent.initialSession) {
          _authorizationEpoch++;
          if (mounted &&
              (event.event == AuthChangeEvent.signedOut ||
                  event.event == AuthChangeEvent.signedIn ||
                  document != null && isOfflineHistoryInvoice(document!))) {
            setState(() {
              document = null;
              bookingReturnHistory = null;
              rows = [];
            });
          }
        }
      });
    } on AuthException {
      // External-token clients can still use their existing generic invoice path.
    }
    load();
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    searchInput.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final epoch = _authorizationEpoch, actor = _currentActor;
    try {
      final data = List<Map<String, dynamic>>.from(
        await widget.client.rpc('list_invoice_documents'),
      );
      if (!mounted || epoch != _authorizationEpoch || actor != _currentActor) {
        return;
      }
      final visibleRows = invoiceDocumentsForOrder(data, widget.initialOrderId);
      if (mounted) setState(() => rows = visibleRows);
      if ((widget.initialSearch ?? '').trim().isNotEmpty) {
        await search();
        return;
      }
      // A regular invoice-register visit should start at the register. Only
      // deep links and order-specific history automatically open a document.
      final token =
          widget.initialToken ??
          (widget.initialOrderId != null && visibleRows.isNotEmpty
              ? visibleRows.first['document_token'] as String?
              : null);
      if (token != null) await _openToken(token);
    } catch (_) {
      if (!mounted || epoch != _authorizationEpoch || actor != _currentActor) {
        return;
      }
      if (widget.initialToken != null) {
        await _openToken(widget.initialToken!);
        return;
      }
      if (mounted) {
        setState(() => error = 'تعذر تحميل الفواتير / Unable to load invoices');
      }
    }
  }

  Future<void> open(String value) async {
    final token = invoiceTokenFromInput(value);
    if (token == null) {
      if (mounted) {
        setState(() {
          error = customerText(
            context,
            'تعذر قراءة رمز الفاتورة. اخترها من القائمة أو امسح QR صالحًا.',
            'The invoice QR could not be read. Select it from the list or scan a valid QR.',
          );
          notice = null;
        });
      }
      return;
    }
    await _openToken(token);
  }

  Future<void> _openToken(String token) async {
    if (invoiceTokenFromInput(token) == null) {
      if (mounted) {
        setState(() {
          error = customerText(
            context,
            'تعذر فتح الفاتورة المحددة. حدّث القائمة وحاول مرة أخرى.',
            'Could not open the selected invoice. Refresh the list and try again.',
          );
          notice = null;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
      document = null;
      bookingReturnHistory = null;
    });
    try {
      final epoch = _authorizationEpoch;
      var result = await resolveInvoiceForViewer(
        widget.client,
        token,
        widget.role == 'customer' && _authSubscription == null
            ? 'external'
            : widget.role,
      );
      // Branch contact is public business information. Resolve it only after
      // the invoice RPC has authorized the viewer, and attach it to the
      // in-memory document rather than mutating the immutable invoice snapshot.
      final branchId = result['branch_id'];
      if (branchId is String && branchId.isNotEmpty) {
        try {
          final branchContact = await widget.client
              .from('business_branches')
              .select('whatsapp_phone')
              .eq('branch_id', branchId)
              .maybeSingle();
          final phone = '${branchContact?['whatsapp_phone'] ?? ''}'.trim();
          if (phone.isNotEmpty) result = {...result, 'branch_phone': phone};
        } catch (_) {
          // A missing public contact must not prevent invoice viewing or print.
        }
      }
      Map<String, dynamic>? returnHistory;
      if ('${result['invoice_id'] ?? ''}'.startsWith('BOOKING-')) {
        try {
          returnHistory =
              await (widget.bookingReturnHistoryGateway ??
                      SupabaseBookingServiceReturnHistoryGateway(widget.client))
                  .read('${result['invoice_id']}');
        } catch (_) {
          returnHistory = {'history_unavailable': true};
        }
      }
      final savedPaper = await _savedDevicePaper(result, epoch);
      if (mounted && epoch == _authorizationEpoch) {
        setState(() {
          document = result;
          bookingReturnHistory = returnHistory;
          if (savedPaper != null) paper = savedPaper;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final target = _invoiceDetailAnchor.currentContext;
          if (mounted && target != null) {
            Scrollable.ensureVisible(
              target,
              duration: const Duration(milliseconds: 220),
              alignment: 0.04,
            );
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          document = null;
          bookingReturnHistory = null;
          error = 'الفاتورة غير متاحة أو غير مصرح بها / Invoice unavailable or not authorized';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Keeps preview/download on the configured device paper. The print RPC
  /// still resolves and validates the active server profile at print time;
  /// this read only aligns the visible/exported PDF with that saved choice.
  Future<String?> _savedDevicePaper(
    Map<String, dynamic> invoice,
    int epoch,
  ) async {
    if (widget.role == 'customer') return null;
    final actor = _currentActor;
    final branchId = invoice['branch_id'];
    if (branchId is! String || branchId.isEmpty) return null;
    try {
      final preference =
          await (widget.printerDeviceStore ?? PrinterDeviceStore()).read(
            actor ?? 'cashier-device',
            branchId,
          );
      if (!mounted ||
          epoch != _authorizationEpoch ||
          actor != _currentActor ||
          preference?.direct != true ||
          preference?.profileId == null ||
          !const ['58', '80', 'A4'].contains(preference?.paper)) {
        return null;
      }
      final profile = await widget.client
          .from('business_printers')
          .select('printer_id,paper,device_identifier,is_active')
          .eq('printer_id', preference!.profileId!)
          .eq('branch_id', branchId)
          .eq('is_active', true)
          .maybeSingle();
      if (!mounted ||
          epoch != _authorizationEpoch ||
          actor != _currentActor ||
          profile == null ||
          profile['paper'] != preference.paper ||
          profile['device_identifier'] != preference.deviceIdentifier) {
        return null;
      }
      return preference.paper;
    } catch (_) {
      // Invoice viewing remains available when device settings cannot be
      // reached; the normal paper selector remains explicit in that case.
      return null;
    }
  }

  Future<void> _openListedInvoice(
    Map<String, dynamic> row, {
    required String action,
  }) async {
    final token = row['document_token']?.toString() ?? '';
    await _openToken(token);
    if (!mounted || error != null || document?['document_token'] != token) {
      return;
    }
    if (action == 'pdf') {
      await save();
    } else if (action == 'print') {
      // Preview is available even when the device has no physical printer.
      await previewPdf();
    }
  }

  Future<void> search() async {
    final epoch = _authorizationEpoch, actor = _currentActor;
    try {
      final query = searchInput.text.trim();
      final dateKey = invoiceDateSearchKey(query);
      final found = dateKey == null
          ? List<Map<String, dynamic>>.from(
              await widget.client.rpc(
                'search_invoice_documents',
                params: {'p_query': query},
              ),
            )
          : List<Map<String, dynamic>>.from(
                  await widget.client.rpc('list_invoice_documents'),
                )
                .where((row) {
                  final raw =
                      row['issued_at_branch_local'] ??
                      row['issued_at_cairo'] ??
                      row['issued_at'];
                  return raw is String && raw.startsWith(dateKey);
                })
                .toList(growable: false);
      if (!mounted || epoch != _authorizationEpoch || actor != _currentActor) {
        return;
      }
      setState(() {
        rows = found;
        document = null;
        bookingReturnHistory = null;
        error = null;
        notice = found.length > 1
            ? customerText(
                context,
                'اختر الفاتورة المطلوبة من النتائج.',
                'Select the intended invoice from the results.',
              )
            : null;
      });
      if (found.length == 1) {
        await _openToken(found.first['document_token'].toString());
      }
    } catch (_) {
      if (mounted && epoch == _authorizationEpoch && actor == _currentActor) {
        setState(() {
          if (document != null && isOfflineHistoryInvoice(document!)) {
            document = null;
            bookingReturnHistory = null;
            rows = [];
          }
          error = customerText(context, 'تعذر البحث', 'Search unavailable');
        });
      }
    }
  }

  Future<Uint8List> pdf(
    Map<String, dynamic> doc, {
    String? size,
    bool reprint = false,
  }) async {
    final exportEpoch = _authorizationEpoch;
    final exportActor = _currentActor;
    final arabic = Localizations.localeOf(context).languageCode == 'ar';
    final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf'),
        logo = await rootBundle.load('assets/sabiha_brand_approved.png');
    var fresh = doc;
    if (isOfflineHistoryInvoice(doc) &&
        (!mounted ||
            exportEpoch != _authorizationEpoch ||
            _currentActor != exportActor)) {
      if (mounted) {
        setState(() {
          document = null;
          rows = [];
        });
      }
      throw StateError('Invoice authorization changed');
    }
    if (isOfflineHistoryInvoice(doc)) {
      final epoch = _authorizationEpoch;
      try {
        fresh = await reauthorizeOfflineInvoice(
          widget.client,
          doc['document_token'] as String,
        );
        if (!mounted || epoch != _authorizationEpoch) {
          throw StateError('Invoice authorization changed');
        }
        setState(() => document = fresh);
      } catch (_) {
        if (mounted) {
          setState(() {
            document = null;
            rows = [];
          });
        }
        rethrow;
      }
    }
    final invoiceId = '${fresh['invoice_id'] ?? ''}';
    if (invoiceId.startsWith('BOOKING-')) {
      Map<String, dynamic> returnHistory;
      try {
        final loaded =
            await (widget.bookingReturnHistoryGateway ??
                    SupabaseBookingServiceReturnHistoryGateway(widget.client))
                .read(invoiceId);
        returnHistory = loaded['invoice_id'] == invoiceId
            ? loaded
            : {'invoice_id': invoiceId, 'history_unavailable': true};
      } catch (_) {
        returnHistory = {'invoice_id': invoiceId, 'history_unavailable': true};
      }
      if (!mounted ||
          exportEpoch != _authorizationEpoch ||
          exportActor != _currentActor) {
        throw StateError('Invoice authorization changed');
      }
      fresh = {...fresh, 'service_return_history': returnHistory};
    }
    final pdfDocument = Map<String, dynamic>.from(fresh);
    // A missing public-domain setting must not accidentally turn the local
    // cashier origin (for example localhost:8768) into a printed QR URL.
    // QA builds have an explicitly approved HTTPS Pages origin; use only that
    // build-time origin as the fallback. Otherwise leave it unset so the URL
    // builder fails closed instead of emitting a local or misleading link.
    if ('${pdfDocument['portal_origin'] ?? ''}'.isEmpty &&
        AppConfig.isQaStaging &&
        invoicePortalOriginFromBuild.isNotEmpty) {
      pdfDocument['portal_origin'] = invoicePortalOriginFromBuild;
    }
    final bytes = await buildInvoicePdf(
      pdfDocument,
      font.buffer.asUint8List(),
      logo.buffer.asUint8List(),
      paper: size ?? paper,
      reprint: reprint,
      arabic: arabic,
    );
    if (isOfflineHistoryInvoice(doc) &&
        (!mounted ||
            exportEpoch != _authorizationEpoch ||
            _currentActor != exportActor)) {
      if (mounted) {
        setState(() {
          document = null;
          rows = [];
        });
      }
      throw StateError('Invoice authorization changed');
    }
    return bytes;
  }

  Future<void> save() async {
    if (document == null || busy) return;
    final typed = isOfflineHistoryInvoice(document!);
    final exportEpoch = _authorizationEpoch;
    setState(() => busy = true);
    try {
      final bytes = await pdf(document!);
      if (typed &&
          (!mounted ||
              exportEpoch != _authorizationEpoch ||
              document == null)) {
        throw StateError('Invoice authorization changed');
      }
      await saveGeneratedFile(
        dialogTitle: 'Invoice PDF',
        fileName: '${invoiceNumber(document!)}.pdf',
        bytes: bytes,
        mimeType: 'application/pdf',
      );
      if (typed && mounted && exportEpoch != _authorizationEpoch) {
        setState(() {
          document = null;
          rows = [];
        });
      }
    } catch (_) {
      if (typed && mounted) {
        setState(() {
          document = null;
          rows = [];
        });
      }
      if (mounted) {
        setState(
          () => error = customerText(
            context,
            'تعذر إنشاء أو تنزيل PDF. الفاتورة والتحصيل محفوظان؛ أعد المحاولة أو استخدم المعاينة.',
            'Could not create or download the PDF. The invoice and payment remain saved; retry or open preview.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> previewPdf() async {
    if (document == null || busy) return;
    setState(() => busy = true);
    try {
      final bytes = await pdf(document!);
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(
              title: Text(
                customerText(context, 'معاينة الطباعة', 'Print preview'),
              ),
            ),
            body: PdfPreview(
              build: (_) async => bytes,
              allowSharing: false,
              canChangeOrientation: false,
              canChangePageFormat: false,
              pdfFileName: '${invoiceNumber(document!)}.pdf',
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => error = customerText(
            context,
            'تعذر تجهيز المعاينة. لم تتغير الفاتورة أو عملية التحصيل.',
            'Could not prepare the preview. The invoice and payment are unchanged.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> printReceipt() async {
    if (busy || document == null) return;
    final printDocument = Map<String, dynamic>.from(document!);
    final actor = _currentActor;
    final epoch = _authorizationEpoch;
    final token = widget.client.auth.currentSession?.accessToken;
    bool authorized() =>
        mounted &&
        actor != null &&
        _currentActor == actor &&
        epoch == _authorizationEpoch &&
        widget.client.auth.currentSession?.accessToken == token;
    setState(() => busy = true);
    String? job, lease;
    var submissionUncertain = false;
    try {
      final rows = List<Map<String, dynamic>>.from(
        await widget.client
            .from('business_printers')
            .select()
            .eq('branch_id', printDocument['branch_id'])
            .eq('is_active', true)
            .order('is_default', ascending: false),
      );
      final targets = rows.map(InvoicePrintTarget.fromProfile).toList();
      if (targets.isEmpty || !authorized()) {
        throw StateError('Authorized printer required');
      }
      final store = PrinterDeviceStore();
      final preference = await store.read(actor!, printDocument['branch_id']);
      if (!mounted || !authorized()) {
        throw StateError('Invoice authorization changed');
      }
      final chosen =
          targets
              .where(
                (target) =>
                    preference?.profileId == target.profileId &&
                    (preference?.deviceIdentifier == null ||
                        preference?.deviceIdentifier ==
                            target.deviceIdentifier) &&
                    (preference?.paper == null ||
                        preference?.paper == target.paper),
              )
              .firstOrNull ??
          targets
              .where(
                (target) =>
                    preference?.deviceIdentifier == target.deviceIdentifier &&
                    preference?.paper == target.paper,
              )
              .firstOrNull;
      if (chosen == null ||
          preference?.direct != true ||
          (kIsWeb && preference?.bridgeConfig == null)) {
        if (mounted) {
          setState(
            () => error = customerText(
              context,
              'لم تُضبط طابعة مباشرة لهذا الجهاز. اختر الطابعة والمقاس مرة واحدة من إعدادات الطباعة؛ لن تُفتح نافذة متصفح بديلة.',
              'No direct printer is configured for this device. Select the printer and paper once in print settings; no browser dialog will be opened.',
            ),
          );
        }
        return;
      }
      if (!authorized()) throw StateError('Invoice authorization changed');
      final selected = chosen;
      const direct = true;
      if (!authorized()) throw StateError('Invoice authorization changed');
      job = await widget.client.rpc(
        'request_invoice_print',
        params: {
          'p_request': newOrderRequestId(),
          'p_invoice': printDocument['invoice_id'],
          'p_printer': selected.profileId,
        },
      );
      final claim = Map<String, dynamic>.from(
        await widget.client.rpc('claim_invoice_print', params: {'p_job': job}),
      );
      lease = claim['lease_token'];
      final bytes = await pdf(
        Map<String, dynamic>.from(claim['invoice']),
        size: claim['paper'],
        reprint: claim['is_reprint'] == true,
      );
      if (!authorized()) throw StateError('Invoice authorization changed');
      final result =
          await (widget.printingService ??
                  invoicePrintingServiceForDevice(preference))
              .submit(
                bytes,
                invoiceTargetForDevice(
                  selected.withClaim(claim).withPrintJob('$job'),
                  preference,
                ),
                documentName: 'Sabiha Hub ${invoiceNumber(printDocument)}',
                preferDirect: direct,
              );
      submissionUncertain =
          result.status == PrintSubmission.submitted ||
          result.status == PrintSubmission.unknown;
      await widget.client.rpc(
        'finish_invoice_print',
        params: {
          'p_job': job,
          'p_lease': lease,
          'p_outcome': result.status == PrintSubmission.submitted
              ? 'submitted'
              : 'failed',
          'p_error': result.status == PrintSubmission.submitted
              ? null
              : result.code,
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(switch (result.status) {
              PrintSubmission.submitted => customerText(
                context,
                'أُرسل المستند إلى وسيط الطباعة؛ تحقق من خروج الورق.',
                'Document submitted to the print bridge; check physical output.',
              ),
              PrintSubmission.cancelled => customerText(
                context,
                'أُلغيت الطباعة؛ لم تتغير المعاملة.',
                'Printing cancelled; payment unchanged.',
              ),
              PrintSubmission.unknown => customerText(
                context,
                'نتيجة الإرسال غير مؤكدة؛ افحص الطابعة قبل إعادة الطباعة.',
                'Submission is uncertain; check the printer before reprinting.',
              ),
              PrintSubmission.unavailable => customerText(
                context,
                'تعريف الطابعة أو الإرسال المحدد غير متاح. راجع إعدادات هذا الجهاز.',
                'Printer driver or selected submission mode is unavailable. Check device settings.',
              ),
            }),
          ),
        );
      }
    } catch (_) {
      if (job != null && lease != null) {
        try {
          await widget.client.rpc(
            'finish_invoice_print',
            params: {
              'p_job': job,
              'p_lease': lease,
              'p_outcome': 'failed',
              'p_error': submissionUncertain
                  ? 'device_submission_unknown'
                  : 'device_print_unavailable',
            },
          );
        } catch (_) {}
      }
      if (mounted) {
        setState(
          () => error = submissionUncertain
              ? customerText(
                  context,
                  'التحصيل محفوظ. تحقق من الطابعة قبل إعادة الطباعة؛ نتيجة الإرسال غير مؤكدة.',
                  'Payment is saved. Check the printer before reprinting; submission is uncertain.',
                )
              : customerText(
                  context,
                  'تعذرت الطباعة؛ التحصيل محفوظ. راجع الطابعة والصلاحيات.',
                  'Print failed; payment is saved. Check printer and permissions.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = document,
        snap = doc == null ? null : Map<String, dynamic>.from(doc['snapshot']);
    final paymentBreakdown = doc == null
        ? null
        : validatedInvoicePaymentBreakdown(
            doc['payment_breakdown'] ?? snap?['payment_breakdown'],
            paidAmount: doc['paid_amount'],
          );
    return CustomerAdaptiveFrame(
      enabled: widget.role == 'customer',
      title: customerText(context, 'الفواتير الآمنة', 'Secure invoices'),
      selected: 2,
      appBar: AppBar(
        title: Text(customerText(context, 'الفواتير', 'Invoices')),
        actions: [
          if (widget.role != 'customer')
            IconButton(
              tooltip: customerText(
                context,
                'طباعة هذا الجهاز',
                'Printing on this device',
              ),
              icon: const Icon(Icons.print_outlined),
              onPressed: busy
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DevicePrinterSettingsScreen(
                          gateway: SupabaseDevicePrinterGateway(widget.client),
                        ),
                      ),
                    ),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          TextField(
            controller: searchInput,
            onSubmitted: (_) => search(),
            decoration: InputDecoration(
              labelText: customerText(
                context,
                'رقم الفاتورة أو هاتف العميل أو التاريخ (YYYY-MM-DD)',
                'Invoice number, customer phone, or date (YYYY-MM-DD)',
              ),
              suffixIcon: IconButton(
                onPressed: search,
                tooltip: customerText(context, 'بحث', 'Search'),
                icon: const Icon(Icons.search),
              ),
            ),
          ),
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(8),
            child: Image.asset('assets/sabiha_brand_approved.png', height: 125),
          ),
          if (widget.role != 'customer')
            OutlinedButton.icon(
              key: const ValueKey('invoice-qr-scan'),
              icon: const Icon(Icons.qr_code_scanner),
              label: Text(customerText(context, 'مسح QR', 'Scan QR')),
              onPressed: busy
                  ? null
                  : () async {
                      final result = await Navigator.push<String>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const InvoiceQrScannerScreen(),
                        ),
                      );
                      if (result != null && mounted) await open(result);
                    },
            ),
          if (widget.role != 'customer') ...[
            Wrap(
              spacing: 8,
              children: [
                for (final entry in const [
                  ('open', 'مفتوحة', 'Open'),
                  ('paid', 'مدفوعة', 'Paid'),
                  ('completed', 'مكتملة', 'Completed'),
                  ('all', 'الكل', 'All'),
                ])
                  ChoiceChip(
                    key: ValueKey('invoice-filter-${entry.$1}'),
                    label: Text(customerText(context, entry.$2, entry.$3)),
                    selected: registerFilter == entry.$1,
                    onSelected: busy
                        ? null
                        : (_) => setState(() => registerFilter = entry.$1),
                  ),
              ],
            ),
          ],
          if (filterInvoiceRegisterRows(rows, registerFilter).isNotEmpty)
            ...filterInvoiceRegisterRows(rows, registerFilter).map((row) {
              final token = row['document_token']?.toString() ?? '';
              final arabic =
                  Localizations.localeOf(context).languageCode == 'ar';
              final paymentStatus = row['payment_status']?.toString();
              final total = row['total'] ?? row['amount'] ?? '—';
              return Card(
                key: ValueKey('invoice-row-$token'),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: busy
                      ? null
                      : () => _openListedInvoice(row, action: 'view'),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.receipt_long_outlined),
                          title: Text(invoiceNumber(row)),
                          subtitle: Text(
                            '${invoiceDate(row, arabic)}\n${customerText(context, 'الإجمالي', 'Total')}: $total EGP · ${paymentStatus == null ? customerText(context, 'حالة الدفع غير متاحة', 'Payment status unavailable') : invoiceState(paymentStatus, arabic)}',
                          ),
                          isThreeLine: true,
                          trailing: const Icon(Icons.open_in_new),
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            TextButton.icon(
                              key: ValueKey('invoice-view-$token'),
                              onPressed: busy
                                  ? null
                                  : () =>
                                        _openListedInvoice(row, action: 'view'),
                              icon: const Icon(Icons.visibility_outlined),
                              label: Text(customerText(context, 'عرض', 'View')),
                            ),
                            TextButton.icon(
                              key: ValueKey('invoice-pdf-$token'),
                              onPressed: busy
                                  ? null
                                  : () =>
                                        _openListedInvoice(row, action: 'pdf'),
                              icon: const Icon(Icons.download_outlined),
                              label: Text(
                                customerText(
                                  context,
                                  'تنزيل PDF',
                                  'Download PDF',
                                ),
                              ),
                            ),
                            TextButton.icon(
                              key: ValueKey('invoice-print-$token'),
                              onPressed: busy
                                  ? null
                                  : () => _openListedInvoice(
                                      row,
                                      action: 'print',
                                    ),
                              icon: const Icon(Icons.print_outlined),
                              label: Text(
                                customerText(context, 'طباعة', 'Print'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          if (rows.isNotEmpty &&
              filterInvoiceRegisterRows(rows, registerFilter).isEmpty)
            Text(
              customerText(
                context,
                registerFilter == 'open'
                    ? 'لا توجد فواتير غير مسددة.'
                    : registerFilter == 'paid'
                    ? 'لا توجد فواتير مدفوعة.'
                    : 'لا توجد فواتير في هذا القسم.',
                registerFilter == 'open'
                    ? 'No unpaid invoices.'
                    : registerFilter == 'paid'
                    ? 'No paid invoices.'
                    : 'No invoices in this section.',
              ),
            ),
          if (busy) const LinearProgressIndicator(),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.red)),
          if (notice != null)
            Text(notice!, style: Theme.of(context).textTheme.bodyMedium),
          if (doc != null && snap != null) ...[
            TextButton.icon(
              key: const ValueKey('invoice-back-to-list'),
              onPressed: busy
                  ? null
                  : () => setState(() {
                      document = null;
                      bookingReturnHistory = null;
                      error = null;
                      notice = null;
                    }),
              icon: const Icon(Icons.arrow_back),
              label: Text(
                customerText(
                  context,
                  'العودة إلى الفواتير',
                  'Back to invoices',
                ),
              ),
            ),
            SizedBox(key: _invoiceDetailAnchor, height: 1),
            if (widget.role == 'customer' &&
                !isOfflineHistoryInvoice(doc) &&
                doc['payment_status'] == 'unpaid')
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PaymentCheckoutScreen(
                      client: widget.client,
                      invoiceId: doc['invoice_id'],
                    ),
                  ),
                ),
                icon: const Icon(Icons.payments_outlined),
                label: Text(
                  customerText(
                    context,
                    'خيارات الدفع والأسعار',
                    'Payment options & prices',
                  ),
                ),
              ),
            Text(
              '${invoiceNumber(doc)}\n${invoiceDate(doc, Localizations.localeOf(context).languageCode == 'ar')}\n${invoiceState(doc['payment_status'], Localizations.localeOf(context).languageCode == 'ar')} · ${invoiceState(doc['payment_method'], Localizations.localeOf(context).languageCode == 'ar')}',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: widget.role == 'customer' ? Colors.white : null,
              ),
            ),
            Text(
              '${snap['branch']['name_ar']} · ${snap['branch']['name_en']}\n${snap['branch']['address_ar']}',
            ),
            if ('${doc['branch_phone'] ?? snap['branch']['whatsapp_phone'] ?? snap['branch']['contact_phone'] ?? ''}'
                .trim()
                .isNotEmpty)
              Text(
                '${customerText(context, 'رقم التواصل', 'Contact')}: ${doc['branch_phone'] ?? snap['branch']['whatsapp_phone'] ?? snap['branch']['contact_phone']}',
              ),
            for (final row in List<Map<String, dynamic>>.from(
              snap['lines'],
            )) ...[
              ListTile(
                title: Text('${row['name']}'),
                subtitle: Text('${row['quantity']} x ${row['unit_price']} EGP'),
                trailing: Text('${row['subtotal']} EGP'),
              ),
              if (invoiceShowsVatDetails(snap)) ...[
                if (snap['tax_rate_percent'] == null &&
                    invoiceLineVatDetails(row)['rate_percent'] != null)
                  Text(
                    '${customerText(context, 'نسبة ضريبة البند', 'Item VAT rate')}: ${invoiceLineVatDetails(row)['rate_percent']}%',
                  ),
                if (invoiceLineVatDetails(row)['tax_amount'] != null)
                  Text(
                    '${customerText(context, 'ضريبة البند', 'Item VAT')}: ${invoiceLineVatDetails(row)['tax_amount']} EGP',
                  ),
              ],
            ],
            Text(
              '${customerText(context, 'الخصم', 'Discount')}: ${snap['discount']} EGP\n${customerText(context, 'الإجمالي', 'Total')}: ${snap['total']} EGP',
            ),
            if (doc['service_status'] != null &&
                invoiceSnapshotHasServices(snap))
              Text(
                '${customerText(context, 'حالة الخدمة', 'Service status')}: ${invoiceState(doc['service_status'], Localizations.localeOf(context).languageCode == 'ar')}',
              ),
            if (doc['paid_amount'] != null || doc['amount_outstanding'] != null)
              Text(
                '${customerText(context, 'المدفوع', 'Paid')}: ${doc['paid_amount'] ?? 0} EGP\n${customerText(context, 'المتبقي', 'Balance due')}: ${doc['amount_outstanding'] ?? 0} EGP',
              ),
            if (paymentBreakdown?['tendered_cash'] != null)
              Text(
                '${customerText(context, 'النقد المستلم', 'Cash received')}: ${paymentBreakdown!['tendered_cash']} EGP\n${customerText(context, 'صافي النقد المحصل', 'Cash collected')}: ${paymentBreakdown['cash']} EGP\n${customerText(context, 'الباقي', 'Change')}: ${paymentBreakdown['change']} EGP',
              ),
            if (snap['loyalty'] is Map)
              Text(
                '${customerText(context, 'خصم الولاء', 'Loyalty discount')}: ${(snap['loyalty'] as Map)['payable_discount']} EGP · ${(snap['loyalty'] as Map)['points']} ${customerText(context, 'نقطة', 'points')}',
              ),
            if (snap['loyalty_earning'] is Map)
              Text(
                '${customerText(context, 'نقاط مكتسبة', 'Points earned')}: ${(snap['loyalty_earning'] as Map)['points_earned'] ?? 0} · ${customerText(context, 'الرصيد الجديد', 'New balance')}: ${(snap['loyalty_earning'] as Map)['balance_after'] ?? '—'}',
              ),
            if (snap['visit_loyalty'] is Map)
              Text(
                '${customerText(context, 'خصم مكافأة الزيارات', 'Visit reward discount')}: ${(snap['visit_loyalty'] as Map)['payable_discount']} EGP · ${(snap['visit_loyalty'] as Map)['visits_redeemed']} ${customerText(context, 'زيارة', 'visits')}',
              ),
            if (invoiceShowsVatDetails(snap)) ...[
              if (snap['tax_rate_percent'] != null)
                Text(
                  '${customerText(context, 'نسبة الضريبة', 'Tax rate')}: ${snap['tax_rate_percent']}%',
                ),
              Text(
                '${customerText(context, 'ضريبة القيمة المضافة', 'VAT')}: ${snap['tax_amount']} EGP',
              ),
            ],
            if ('${doc['invoice_id'] ?? ''}'.startsWith('BOOKING-') &&
                bookingReturnHistory != null)
              BookingServiceReturnHistoryPanel(
                history: bookingReturnHistory,
                customerView: widget.role == 'customer',
                arabic: Localizations.localeOf(context).languageCode == 'ar',
              ),
            DropdownButtonFormField<String>(
              initialValue: paper,
              items: ['A4', '80', '58']
                  .map(
                    (x) => DropdownMenuItem(
                      value: x,
                      child: Text(x == 'A4' ? x : '$x mm'),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => paper = v);
              },
            ),
            FilledButton.icon(
              key: const ValueKey('invoice-download-pdf'),
              onPressed: busy ? null : save,
              icon: const Icon(Icons.download_outlined),
              label: Text(customerText(context, 'تنزيل PDF', 'Download PDF')),
            ),
            OutlinedButton.icon(
              key: const ValueKey('invoice-print-preview'),
              onPressed: busy ? null : previewPdf,
              icon: const Icon(Icons.preview_outlined),
              label: Text(
                customerText(context, 'معاينة الطباعة', 'Print preview'),
              ),
            ),
            if (widget.role == 'customer' && !isOfflineHistoryInvoice(doc))
              InvoiceReviewPanel(
                key: ValueKey(doc['document_token']),
                client: widget.client,
                document: doc,
              ),
            if (widget.role != 'customer')
              OutlinedButton(
                key: const ValueKey('invoice-print'),
                onPressed: busy ? null : printReceipt,
                child: Text(
                  customerText(context, 'طباعة الفاتورة', 'Print invoice'),
                ),
              ),
            if (widget.role != 'customer')
              OutlinedButton.icon(
                key: const ValueKey('invoice-reprint'),
                onPressed: busy ? null : printReceipt,
                icon: const Icon(Icons.print_outlined),
                label: Text(customerText(context, 'إعادة الطباعة', 'Reprint')),
              ),
          ],
        ],
      ),
    );
  }
}

class InvoiceQrScannerScreen extends StatefulWidget {
  const InvoiceQrScannerScreen({super.key});
  @override
  State<InvoiceQrScannerScreen> createState() => _InvoiceQrScannerScreenState();
}

class _InvoiceQrScannerScreenState extends State<InvoiceQrScannerScreen> {
  final controller = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool found = false;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('مسح الفاتورة / Scan Invoice')),
    body: Column(
      children: [
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text(
            'المسح يفتح الفاتورة بعد التحقق من صلاحيتك؛ لا ينشئ دفعة. / Scanning only opens an authorized invoice; it never records payment.',
          ),
        ),
        Expanded(
          child: MobileScanner(
            controller: controller,
            onDetect: (capture) {
              if (found) return;
              for (final barcode in capture.barcodes) {
                final value = barcode.rawValue;
                if (value != null && invoiceTokenFromInput(value) != null) {
                  found = true;
                  controller.stop();
                  Navigator.pop(context, value);
                  return;
                }
              }
            },
          ),
        ),
      ],
    ),
  );
}

class PrinterSettingsScreen extends StatefulWidget {
  final SupabaseClient client;
  const PrinterSettingsScreen({super.key, required this.client});
  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  List<Map<String, dynamic>> branches = [], printers = [];
  String? branch;
  String? error;
  bool deviceAuto = false;
  bool devicePrintReady = false;
  final portalOrigin = TextEditingController();
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final settings = await widget.client
          .from('business_invoice_portal_settings')
          .select('public_origin')
          .eq('id', true)
          .single();
      portalOrigin.text = settings['public_origin'];
      final b = List<Map<String, dynamic>>.from(
        await widget.client
            .from('business_branches')
            .select('branch_id,name_ar,name_en,is_default')
            .order('is_default', ascending: false),
      );
      if (!AppConfig.multiBranchEnabled) {
        branch = b
            .where((r) => r['is_default'] == true)
            .firstOrNull?['branch_id'];
      }
      branch ??= AppConfig.multiBranchEnabled && b.isNotEmpty
          ? b.first['branch_id']
          : null;
      if (!b.any((row) => row['branch_id'] == branch)) {
        branch = b
            .where((row) => row['is_default'] == true)
            .firstOrNull?['branch_id'];
      }
      final p = branch == null
          ? <Map<String, dynamic>>[]
          : List<Map<String, dynamic>>.from(
              await widget.client
                  .from('business_printers')
                  .select()
                  .eq('branch_id', branch!),
            );
      final actor = widget.client.auth.currentUser?.id;
      final devicePreference = actor == null || branch == null
          ? null
          : await PrinterDeviceStore().read(actor, branch!);
      if (mounted) {
        setState(() {
          branches = b;
          printers = p;
          deviceAuto = devicePreference?.autoPrint ?? false;
          devicePrintReady =
              devicePreference?.direct == true &&
              devicePreference?.profileId != null &&
              devicePreference?.deviceIdentifier != null &&
              devicePreference?.paper != null &&
              (!kIsWeb || devicePreference?.bridgeConfig != null);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = customerText(
            context,
            'يلزم حساب المالك الحالي.',
            'A current owner account is required.',
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    portalOrigin.dispose();
    super.dispose();
  }

  Future<void> edit([Map<String, dynamic>? printer]) async {
    if (branch == null) return;
    final name = TextEditingController(text: printer?['name'] ?? ''),
        identifier = TextEditingController(
          text: printer?['device_identifier'] ?? '',
        );
    var paper = printer?['paper'] as String? ?? 'A4',
        transport = printer?['transport'] as String? ?? 'system',
        active = printer?['is_active'] as bool? ?? true,
        auto = printer?['auto_print'] as bool? ?? false,
        defaultPrinter = printer?['is_default'] as bool? ?? printers.isEmpty;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(
            customerText(c, 'إعداد ملف الطابعة', 'Printer profile setup'),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: InputDecoration(
                    labelText: customerText(c, 'اسم الطابعة', 'Printer name'),
                  ),
                ),
                TextField(
                  controller: identifier,
                  decoration: InputDecoration(
                    labelText: customerText(
                      c,
                      'اسم أو معرّف الطابعة المثبتة بالنظام',
                      'Installed OS printer name or identifier',
                    ),
                  ),
                ),
                DropdownButtonFormField<String>(
                  initialValue: transport,
                  decoration: InputDecoration(
                    labelText: customerText(
                      c,
                      'طريقة الاتصال عبر تعريف النظام',
                      'Connection through system driver',
                    ),
                  ),
                  items:
                      const {
                            'system': PrinterConnection.system,
                            'usb': PrinterConnection.usb,
                            'bluetooth': PrinterConnection.bluetooth,
                            'wifi': PrinterConnection.wifi,
                            'network': PrinterConnection.lan,
                          }.entries
                          .map(
                            (e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(printerConnectionLabel(c, e.value)),
                            ),
                          )
                          .toList(),
                  isExpanded: true,
                  onChanged: (v) {
                    if (v != null) set(() => transport = v);
                  },
                ),
                DropdownButtonFormField<String>(
                  decoration: InputDecoration(
                    labelText: customerText(c, 'مقاس الورق', 'Paper size'),
                  ),
                  initialValue: paper,
                  items: ['A4', '80', '58']
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (s) {
                    if (s != null) set(() => paper = s);
                  },
                ),
                SwitchListTile(
                  title: Text(customerText(c, 'مفعلة', 'Active')),
                  value: active,
                  onChanged: (v) => set(() => active = v),
                ),
                SwitchListTile(
                  title: Text(
                    customerText(c, 'تلقائية بعد الدفع', 'Auto after payment'),
                  ),
                  value: auto,
                  onChanged: (v) => set(() => auto = v),
                ),
                SwitchListTile(
                  title: Text(
                    customerText(c, 'افتراضية للفرع', 'Branch default'),
                  ),
                  value: defaultPrinter,
                  onChanged: (v) => set(() => defaultPrinter = v),
                ),
                Text(
                  customerText(
                    c,
                    'أوقف الافتراضية السابقة قبل اختيار أخرى. طرق الاتصال تعتمد على تعريف متوافق، وليست دعمًا مباشرًا عامًا من التطبيق.',
                    'Unset the previous default before selecting another. Connections require compatible drivers, not generic raw device access.',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(customerText(c, 'إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(customerText(c, 'حفظ', 'Save')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      try {
        final values = {
          'branch_id': branch,
          'name': name.text.trim(),
          'device_identifier': identifier.text.trim(),
          'paper': paper,
          'transport': transport,
          'is_active': active,
          'auto_print': auto,
          'is_default': defaultPrinter,
        };
        Map<String, dynamic>? savedProfile;
        if (printer == null) {
          savedProfile = await widget.client
              .from('business_printers')
              .insert(values)
              .select('printer_id,auto_print,is_default')
              .maybeSingle();
        } else {
          savedProfile = await widget.client
              .from('business_printers')
              .update(values)
              .eq('printer_id', printer['printer_id'])
              .select('printer_id,auto_print,is_default')
              .maybeSingle();
        }
        if (savedProfile == null ||
            savedProfile['auto_print'] != auto ||
            savedProfile['is_default'] != defaultPrinter) {
          throw StateError(
            'Printer profile update was not authorized or saved',
          );
        }
        await load();
      } catch (_) {
        if (mounted) {
          setState(
            () => error = customerText(
              context,
              'راجع صلاحيات المالك والاسم والطابعة الافتراضية.',
              'Check owner permission, name and unique branch default.',
            ),
          );
        }
      }
    }
    name.dispose();
    identifier.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        customerText(
          context,
          'ملفات الطابعات وإعداداتها',
          'Printer profiles and settings',
        ),
      ),
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (error != null)
          Text(error!, style: const TextStyle(color: Colors.red)),
        TextField(
          controller: portalOrigin,
          decoration: InputDecoration(
            labelText: customerText(
              context,
              'رابط موقع الفواتير',
              'Invoice website origin',
            ),
          ),
        ),
        OutlinedButton(
          onPressed: () async {
            try {
              await widget.client
                  .from('business_invoice_portal_settings')
                  .update({
                    'public_origin': portalOrigin.text.trim().replaceFirst(
                      RegExp(r'/$'),
                      '',
                    ),
                  })
                  .eq('id', true);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      customerText(context, 'تم حفظ الرابط.', 'Origin saved.'),
                    ),
                  ),
                );
              }
            } catch (_) {
              if (mounted) {
                setState(
                  () => error = customerText(
                    context,
                    'يلزم رابط HTTPS صالح دون مسار.',
                    'A valid HTTPS origin without a path is required.',
                  ),
                );
              }
            }
          },
          child: Text(customerText(context, 'حفظ الرابط', 'Save origin')),
        ),
        SwitchListTile(
          title: Text(
            customerText(
              context,
              'تشغيل الطباعة التلقائية على هذا الجهاز',
              'Enable auto print on this device',
            ),
          ),
          subtitle: Text(
            customerText(
              context,
              'تُرسل تلقائيًا إلى الطابعة المحفوظة لهذا الجهاز بعد نجاح التحصيل. لا تُفتح نافذة متصفح؛ يلزم إعداد الطباعة المباشرة.',
              'Automatically sends to this device’s saved printer after payment succeeds. No browser dialog is opened; direct printing must be configured.',
            ),
          ),
          value: deviceAuto,
          onChanged: devicePrintReady && branch != null
              ? (v) async {
                  final actor = widget.client.auth.currentUser?.id;
                  if (actor == null || branch == null) return;
                  try {
                    await PrinterDeviceStore().setAutoPrint(actor, branch!, v);
                    if (mounted) setState(() => deviceAuto = v);
                  } catch (_) {
                    if (mounted) {
                      setState(() {
                        error = customerText(
                          context,
                          'تعذر حفظ إعداد الطباعة لهذا الجهاز. تحقق من إعداد الطابعة والوسيط المحلي.',
                          'Could not save this device’s print setting. Check printer setup and the local bridge.',
                        );
                      });
                    }
                  }
                }
              : null,
        ),
        if (AppConfig.multiBranchEnabled)
          DropdownButtonFormField<String>(
            initialValue: branch,
            items: branches
                .map(
                  (b) => DropdownMenuItem(
                    value: b['branch_id'] as String,
                    child: Text('${b['name_ar']} · ${b['name_en']}'),
                  ),
                )
                .toList(),
            onChanged: (v) {
              setState(() => branch = v);
              load();
            },
          ),
        Text(
          customerText(
            context,
            'A4 · 58 mm · 80 mm\nUSB / Bluetooth / Wi-Fi / LAN عبر تعريف أو خدمة نظام متوافقة فقط. يلزم اختبار فعلي قبل اعتماد أي اتصال أو قص ورق.',
            'A4 · 58 mm · 80 mm\nUSB / Bluetooth / Wi-Fi / LAN require compatible OS drivers/services. Physical connection and cutting require real-printer testing.',
          ),
        ),
        for (final p in printers)
          Card(
            child: ListTile(
              title: Text('${p['name']} · ${p['paper']}'),
              subtitle: Text(
                '${customerText(context, 'تلقائية', 'Automatic')}: ${p['auto_print'] == true ? customerText(context, 'نعم', 'Yes') : customerText(context, 'لا', 'No')} · ${customerText(context, 'افتراضية', 'Default')}: ${p['is_default'] == true ? customerText(context, 'نعم', 'Yes') : customerText(context, 'لا', 'No')}',
              ),
              onTap: () => edit(p),
            ),
          ),
        OutlinedButton.icon(
          icon: const Icon(Icons.print_outlined),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DevicePrinterSettingsScreen(
                gateway: SupabaseDevicePrinterGateway(widget.client),
              ),
            ),
          ),
          label: Text(
            customerText(
              context,
              'اختيار طابعة هذا الجهاز واختبارها',
              'Choose and test this device’s printer',
            ),
          ),
        ),
        FilledButton(
          onPressed: () => edit(),
          child: Text(
            customerText(context, 'إضافة ملف طابعة', 'Add printer profile'),
          ),
        ),
      ],
    ),
  );
}

enum AutoPrintOutcome { submitted, noJob, unavailable, failed }

/// Called only after the payment RPC has committed. This function never collects
/// money and all failures are isolated from the original payment result.
Future<AutoPrintOutcome> autoPrintCommittedPayment(
  SupabaseClient client,
  String paymentId, {
  InvoicePrintingService? printingService,
}) async {
  final actor = client.auth.currentUser?.id;
  final token = client.auth.currentSession?.accessToken;
  bool authorized() =>
      actor != null &&
      token != null &&
      client.auth.currentUser?.id == actor &&
      client.auth.currentSession?.accessToken == token;
  if (!authorized()) return AutoPrintOutcome.unavailable;
  try {
    final prefs = await SharedPreferences.getInstance();
    final jobs = List<Map<String, dynamic>>.from(
      await client
          .from('business_print_jobs')
          .select('job_id,printer_id,branch_id')
          .eq('payment_id', paymentId)
          .eq('status', 'pending'),
    );
    if (jobs.isEmpty) return AutoPrintOutcome.noJob;
    var submittedAny = false;
    var failedAny = false;
    for (final job in jobs) {
      if (!authorized()) return AutoPrintOutcome.unavailable;
      Map<String, dynamic>? claim;
      var uncertain = false;
      try {
        final preference = await PrinterDeviceStore().read(
          actor!,
          '${job['branch_id']}',
        );
        if (preference == null ||
            preference.autoPrint != true ||
            preference.direct != true ||
            preference.profileId != job['printer_id'] ||
            preference.deviceIdentifier == null ||
            preference.paper == null ||
            (kIsWeb && preference.bridgeConfig == null) ||
            !authorized()) {
          continue;
        }
        final selectedPreference = preference;
        claim = Map<String, dynamic>.from(
          await client.rpc(
            'claim_invoice_print',
            params: {'p_job': job['job_id']},
          ),
        );
        final font = await rootBundle.load(
              'assets/NotoNaskhArabic-Regular.ttf',
            ),
            logo = await rootBundle.load('assets/sabiha_brand_approved.png');
        final bytes = await buildInvoicePdf(
          Map<String, dynamic>.from(claim['invoice']),
          font.buffer.asUint8List(),
          logo.buffer.asUint8List(),
          paper: claim['paper'],
          reprint: claim['is_reprint'] == true,
          arabic: prefs.getString('app_language') != 'en',
        );
        if (!authorized()) throw StateError('Print authorization changed');
        final target = InvoicePrintTarget.fromProfile({
          'printer_id': job['printer_id'],
          'branch_id': job['branch_id'],
          'name': 'Sabiha Hub',
          'paper': claim['paper'],
          'transport': claim['transport'],
          'device_identifier': claim['device_identifier'],
        });
        if (target.deviceIdentifier != selectedPreference.deviceIdentifier ||
            target.paper != selectedPreference.paper) {
          throw StateError('Printer profile changed after payment');
        }
        if (!authorized()) throw StateError('Print authorization changed');
        final printTarget = invoiceTargetForDevice(
          target.withPrintJob('${job['job_id']}'),
          selectedPreference,
        );
        final result =
            await (printingService ??
                    invoicePrintingServiceForDevice(selectedPreference))
                .submit(
                  bytes,
                  printTarget,
                  documentName:
                      'Sabiha Hub ${invoiceNumber(Map<String, dynamic>.from(claim['invoice']))}',
                  preferDirect: true,
                );
        final submitted = result.status == PrintSubmission.submitted;
        uncertain = submitted || result.status == PrintSubmission.unknown;
        await client.rpc(
          'finish_invoice_print',
          params: {
            'p_job': job['job_id'],
            'p_lease': claim['lease_token'],
            'p_outcome': submitted ? 'submitted' : 'failed',
            'p_error': submitted ? null : result.code,
          },
        );
        submittedAny = submittedAny || submitted;
        failedAny = failedAny || !submitted;
      } catch (_) {
        if (claim != null) {
          try {
            await client.rpc(
              'finish_invoice_print',
              params: {
                'p_job': job['job_id'],
                'p_lease': claim['lease_token'],
                'p_outcome': 'failed',
                'p_error': uncertain
                    ? 'device_submission_unknown'
                    : 'device_print_unavailable',
              },
            );
          } catch (_) {}
        }
        failedAny = true;
      }
    }
    if (submittedAny) return AutoPrintOutcome.submitted;
    return failedAny ? AutoPrintOutcome.failed : AutoPrintOutcome.unavailable;
  } catch (_) {
    // Payment is already committed. Queue/retry remains authoritative.
    return AutoPrintOutcome.failed;
  }
}

/// Runs a queued invoice print or routes a failed job to another active printer
/// in the same branch. This path is print-only: it does not call payment RPCs.
Future<AutoPrintOutcome> dispatchCashierPrintQueueJob(
  SupabaseClient client,
  String jobId, {
  String? redirectPrinterId,
  InvoicePrintingService? printingService,
}) async {
  final actor = client.auth.currentUser?.id;
  final token = client.auth.currentSession?.accessToken;
  bool authorized() =>
      actor != null &&
      token != null &&
      client.auth.currentUser?.id == actor &&
      client.auth.currentSession?.accessToken == token;
  if (!authorized()) return AutoPrintOutcome.unavailable;
  Map<String, dynamic>? claim;
  var uncertain = false;
  String? activeJobId;
  try {
    final source = Map<String, dynamic>.from(
      await client
          .from('business_print_jobs')
          .select(
            'job_id,invoice_id,branch_id,printer_id,purpose,status,last_error',
          )
          .eq('job_id', jobId)
          .single(),
    );
    if (source['status'] == 'submitted' || source['status'] == 'processing') {
      return AutoPrintOutcome.unavailable;
    }
    activeJobId = jobId;
    if (redirectPrinterId != null) {
      final profile = await client
          .from('business_printers')
          .select('printer_id')
          .eq('printer_id', redirectPrinterId)
          .eq('branch_id', source['branch_id'])
          .eq('is_active', true)
          .maybeSingle();
      if (profile == null || !authorized()) {
        return AutoPrintOutcome.unavailable;
      }
      activeJobId =
          '${await client.rpc('request_invoice_print', params: {'p_request': newOrderRequestId(), 'p_invoice': source['invoice_id'], 'p_printer': redirectPrinterId})}';
    } else if (source['status'] == 'failed') {
      await client.rpc('retry_invoice_print', params: {'p_job': jobId});
    }
    if (!authorized()) return AutoPrintOutcome.unavailable;
    final job = Map<String, dynamic>.from(
      await client
          .from('business_print_jobs')
          .select('job_id,invoice_id,branch_id,printer_id,status')
          .eq('job_id', activeJobId)
          .single(),
    );
    if (job['status'] != 'pending') return AutoPrintOutcome.unavailable;
    final profile = await client
        .from('business_printers')
        .select()
        .eq('printer_id', job['printer_id'])
        .eq('branch_id', job['branch_id'])
        .eq('is_active', true)
        .single();
    final target = InvoicePrintTarget.fromProfile(profile);
    final saved = await PrinterDeviceStore().read(
      actor!,
      '${job['branch_id']}',
    );
    if (saved == null || !saved.direct || !authorized()) {
      return AutoPrintOutcome.unavailable;
    }
    if (redirectPrinterId == null &&
        (saved.profileId != target.profileId ||
            saved.deviceIdentifier != target.deviceIdentifier ||
            saved.paper != target.paper)) {
      return AutoPrintOutcome.unavailable;
    }
    final effective = redirectPrinterId == null
        ? saved
        : PrinterDevicePreference(
            target.profileId,
            saved.direct,
            bridgeEndpoint: saved.bridgeEndpoint,
            bridgeToken: saved.bridgeToken,
            deviceIdentifier: target.deviceIdentifier,
            paper: target.paper,
            autoPrint: saved.autoPrint,
          );
    if (kIsWeb && effective.bridgeConfig == null) {
      return AutoPrintOutcome.unavailable;
    }
    claim = Map<String, dynamic>.from(
      await client.rpc('claim_invoice_print', params: {'p_job': activeJobId}),
    );
    final prefs = await SharedPreferences.getInstance();
    final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
    final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
    final invoice = Map<String, dynamic>.from(claim['invoice']);
    final bytes = await buildInvoicePdf(
      invoice,
      font.buffer.asUint8List(),
      logo.buffer.asUint8List(),
      paper: claim['paper'],
      reprint: claim['is_reprint'] == true,
      arabic: prefs.getString('app_language') != 'en',
    );
    if (!authorized() ||
        claim['paper'] != target.paper ||
        claim['device_identifier'] != target.deviceIdentifier) {
      throw StateError('Printer profile or authorization changed');
    }
    final result =
        await (printingService ?? invoicePrintingServiceForDevice(effective))
            .submit(
              bytes,
              invoiceTargetForDevice(
                target.withPrintJob(activeJobId),
                effective,
              ),
              documentName: 'Sabiha Hub ${invoiceNumber(invoice)}',
              preferDirect: true,
            );
    final submitted = result.status == PrintSubmission.submitted;
    uncertain = result.status == PrintSubmission.unknown;
    await client.rpc(
      'finish_invoice_print',
      params: {
        'p_job': activeJobId,
        'p_lease': claim['lease_token'],
        'p_outcome': submitted ? 'submitted' : 'failed',
        'p_error': submitted ? null : result.code,
      },
    );
    return submitted ? AutoPrintOutcome.submitted : AutoPrintOutcome.failed;
  } catch (_) {
    if (claim != null && activeJobId != null) {
      try {
        await client.rpc(
          'finish_invoice_print',
          params: {
            'p_job': activeJobId,
            'p_lease': claim['lease_token'],
            'p_outcome': 'failed',
            'p_error': uncertain
                ? 'device_submission_unknown'
                : 'device_print_unavailable',
          },
        );
      } catch (_) {}
    }
    return AutoPrintOutcome.failed;
  }
}

String cashierPrintErrorDescription(String? code, {required bool arabic}) {
  final error = (code ?? '').toLowerCase();
  if (error.contains('device_submission_unknown') ||
      error.contains('submission_outcome_uncertain')) {
    return arabic
        ? 'تعذر تأكيد استلام الطابعة للأمر. افحص الطابعة قبل إعادة المحاولة؛ لا تتوفر قراءة مؤكدة لحالة الورق أو الغطاء.'
        : 'The printer did not confirm receipt. Check it before retrying; paper and cover status are not available.';
  }
  if (error.contains('printer_offline') || error.contains('not_responding')) {
    return arabic
        ? 'الطابعة المحددة غير متصلة أو لا تستجيب. لم تتوفر قراءة مؤكدة لحالة الورق أو الغطاء.'
        : 'The selected printer is offline or not responding. Paper and cover status are not available.';
  }
  return arabic
      ? 'فشل إرسال أمر الطباعة أو تعذر الوصول إلى وسيط الطباعة. الفاتورة والتحصيل محفوظان.'
      : 'The print command could not be sent or the print bridge is unavailable. The invoice and payment are saved.';
}

bool cashierPrintRetryRequiresPhysicalCheck(String? code) {
  final value = (code ?? '').toLowerCase();
  return value.contains('unknown') || value.contains('uncertain');
}

class CashierPrintQueueScreen extends StatefulWidget {
  const CashierPrintQueueScreen({super.key, required this.client});
  final SupabaseClient client;
  @override
  State<CashierPrintQueueScreen> createState() =>
      _CashierPrintQueueScreenState();
}

class _CashierPrintQueueScreenState extends State<CashierPrintQueueScreen> {
  List<Map<String, dynamic>> jobs = [];
  List<Map<String, dynamic>> printers = [];
  bool loading = true;
  String? error;
  String? busyJob;
  bool get arabic => Localizations.localeOf(context).languageCode == 'ar';
  String t(String ar, String en) => arabic ? ar : en;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final loaded = List<Map<String, dynamic>>.from(
        await widget.client
            .from('business_print_jobs')
            .select(
              'job_id,invoice_id,branch_id,printer_id,payment_id,purpose,is_reprint,status,created_at,last_error,attempt_count',
            )
            .inFilter('status', ['pending', 'failed', 'processing'])
            .order('created_at', ascending: false)
            .limit(100),
      );
      final profileRows = List<Map<String, dynamic>>.from(
        await widget.client
            .from('business_printers')
            .select('printer_id,branch_id,name,paper,is_active')
            .eq('is_active', true),
      );
      if (!mounted) return;
      setState(() {
        printers = profileRows;
        jobs = [
          for (final row in loaded)
            {
              ...row,
              'printer_name': profileRows
                  .where((p) => p['printer_id'] == row['printer_id'])
                  .firstOrNull?['name'],
            },
        ];
        loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          error = t(
            'تعذر تحميل طابور الطباعة.',
            'Could not load the print queue.',
          );
        });
      }
    }
  }

  Future<void> retry(Map<String, dynamic> row) async {
    if (busyJob != null || row['status'] == 'processing') return;
    setState(() => busyJob = '${row['job_id']}');
    try {
      if (row['status'] == 'failed') {
        await widget.client.rpc(
          'retry_invoice_print',
          params: {'p_job': row['job_id']},
        );
      }
      final outcome = await dispatchCashierPrintQueueJob(
        widget.client,
        '${row['job_id']}',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              outcome == AutoPrintOutcome.submitted
                  ? t(
                      'أُرسل أمر الطباعة. تحقق من خروج الورقة.',
                      'Print command submitted. Check physical output.',
                    )
                  : t(
                      'لم يكتمل الإرسال. الفاتورة والتحصيل محفوظان.',
                      'Print did not complete. Invoice and payment remain saved.',
                    ),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'تعذرت إعادة الطباعة. لم يتغير التحصيل.',
                'Retry failed. Payment is unchanged.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => busyJob = null);
        await load();
      }
    }
  }

  Future<void> redirect(Map<String, dynamic> row) async {
    if (busyJob != null || row['status'] == 'processing') return;
    final alternatives = printers
        .where(
          (p) =>
              p['branch_id'] == row['branch_id'] &&
              p['printer_id'] != row['printer_id'] &&
              p['is_active'] == true,
        )
        .toList();
    if (alternatives.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t(
              'لا توجد طابعة أخرى مفعلة لهذا الفرع.',
              'No other active printer is configured for this branch.',
            ),
          ),
        ),
      );
      return;
    }
    String? selected = '${alternatives.first['printer_id']}';
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, setDialog) => AlertDialog(
          title: Text(t('تحويل الطباعة', 'Redirect print')),
          content: DropdownButtonFormField<String>(
            initialValue: selected,
            items: alternatives
                .map(
                  (p) => DropdownMenuItem<String>(
                    value: '${p['printer_id']}',
                    child: Text('${p['name']} · ${p['paper']} mm'),
                  ),
                )
                .toList(),
            onChanged: (v) => setDialog(() => selected = v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: selected == null
                  ? null
                  : () => Navigator.pop(dialog, selected),
              child: Text(t('تحويل', 'Redirect')),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => busyJob = '${row['job_id']}');
    try {
      final outcome = await dispatchCashierPrintQueueJob(
        widget.client,
        '${row['job_id']}',
        redirectPrinterId: chosen,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              outcome == AutoPrintOutcome.submitted
                  ? t(
                      'أُرسل إلى الطابعة البديلة. تحقق من خروج الورقة.',
                      'Sent to the alternate printer. Check physical output.',
                    )
                  : t(
                      'تعذر التحويل باستخدام إعدادات هذا الجهاز.',
                      'Could not redirect using this device’s saved print setup.',
                    ),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'تعذر تحويل الطباعة. لم يتغير التحصيل.',
                'Redirect failed. Payment is unchanged.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => busyJob = null);
        await load();
      }
    }
  }

  Future<void> viewInvoice(Map<String, dynamic> row) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => InvoiceDocumentsScreen(
          client: widget.client,
          role: 'cashier',
          initialSearch: '${row['invoice_id']}',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(t('مهام الطباعة', 'Print queue')),
      actions: [
        IconButton(
          onPressed: loading ? null : load,
          icon: const Icon(Icons.refresh),
          tooltip: t('تحديث', 'Refresh'),
        ),
      ],
    ),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : error != null
        ? Center(child: Text(error!))
        : jobs.isEmpty
        ? Center(
            child: Text(
              t(
                'لا توجد مهام طباعة معلقة أو فاشلة.',
                'No pending or failed print jobs.',
              ),
            ),
          )
        : ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: jobs.length,
            itemBuilder: (context, index) {
              final row = jobs[index];
              final uncertain = cashierPrintRetryRequiresPhysicalCheck(
                '${row['last_error'] ?? ''}',
              );
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${row['invoice_id']} · ${row['printer_name'] ?? t('طابعة غير متاحة', 'Printer unavailable')}',
                      ),
                      Text(
                        '${t('الحالة', 'Status')}: ${row['status']} · ${row['purpose']} · ${t('المحاولات', 'Attempts')}: ${row['attempt_count']}',
                      ),
                      if (row['status'] == 'failed')
                        Text(
                          cashierPrintErrorDescription(
                            '${row['last_error'] ?? ''}',
                            arabic: arabic,
                          ),
                        ),
                      if (uncertain)
                        Text(
                          t(
                            'تحقق من الطابعة قبل الإعادة؛ قد يكون الأمر السابق وصل إليها.',
                            'Check the printer before retrying; the previous command may have reached it.',
                          ),
                        ),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: busyJob == null
                                ? () => viewInvoice(row)
                                : null,
                            child: Text(t('عرض الفاتورة', 'View invoice')),
                          ),
                          FilledButton(
                            onPressed: busyJob == null && !uncertain
                                ? () => retry(row)
                                : null,
                            child: Text(t('إعادة المحاولة', 'Retry')),
                          ),
                          OutlinedButton(
                            onPressed: busyJob == null
                                ? () => redirect(row)
                                : null,
                            child: Text(t('تحويل', 'Redirect')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
  );
}

class InvoiceReviewPanel extends StatefulWidget {
  final SupabaseClient client;
  final Map<String, dynamic> document;
  const InvoiceReviewPanel({
    super.key,
    required this.client,
    required this.document,
  });
  @override
  State<InvoiceReviewPanel> createState() => _InvoiceReviewPanelState();
}

class _InvoiceReviewPanelState extends State<InvoiceReviewPanel> {
  late Future<Map<String, dynamic>> contextFuture;
  @override
  void initState() {
    super.initState();
    refresh();
  }

  void refresh() {
    contextFuture = widget.client
        .rpc(
          'invoice_review_context',
          params: {'p_token': widget.document['document_token']},
        )
        .then((v) => Map<String, dynamic>.from(v));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: contextFuture,
    builder: (c, s) {
      if (s.hasError) {
        return const Text('تعذر تحميل التقييم / Unable to load reviews');
      }
      if (!s.hasData) return const LinearProgressIndicator();
      final data = s.data!;
      if (data['can_review'] != true) {
        return const Text(
          'التقييم بعد اكتمال خدمتك فقط / Reviews are available after your service is completed',
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('تقييم الخدمة والموظفين / Service & Staff Reviews'),
          const Text(
            'التعديل متاح 7 أيام من أول تقييم، والتعليقات تخضع للمراجعة. / Edits are allowed for 7 days; comments are moderated.',
          ),
          InvoiceReviewForm(
            key: ValueKey('overall_${widget.document['document_token']}'),
            client: widget.client,
            token: widget.document['document_token'],
            booking: data['booking_id'],
            initialStars: (data['stars'] as num?)?.toInt() ?? 5,
            initialComment: data['comment'] ?? '',
            editable: data['editable'] == true,
            title: 'تقييم الخدمة / Service Rating',
            onSaved: () {
              setState(refresh);
            },
          ),
          for (final employee in List<Map<String, dynamic>>.from(
            data['employees'] ?? [],
          ))
            InvoiceReviewForm(
              key: ValueKey(employee['employee_id']),
              client: widget.client,
              token: widget.document['document_token'],
              booking: data['booking_id'],
              employee: employee['employee_id'],
              initialStars: (employee['stars'] as num?)?.toInt() ?? 5,
              initialComment: employee['comment'] ?? '',
              editable: employee['editable'] == true,
              title: employee['display_name'],
              onSaved: () {
                setState(refresh);
              },
            ),
        ],
      );
    },
  );
}

class InvoiceReviewForm extends StatefulWidget {
  final SupabaseClient client;
  final String token, booking, title, initialComment;
  final String? employee;
  final int initialStars;
  final bool editable;
  final VoidCallback onSaved;
  const InvoiceReviewForm({
    super.key,
    required this.client,
    required this.token,
    required this.booking,
    required this.title,
    required this.initialComment,
    required this.initialStars,
    required this.editable,
    required this.onSaved,
    this.employee,
  });
  @override
  State<InvoiceReviewForm> createState() => _InvoiceReviewFormState();
}

class _InvoiceReviewFormState extends State<InvoiceReviewForm> {
  late int stars;
  late TextEditingController comment;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    stars = widget.initialStars;
    comment = TextEditingController(text: widget.initialComment);
  }

  @override
  void dispose() {
    comment.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() => busy = true);
    try {
      if (widget.employee == null) {
        await widget.client.rpc(
          'save_invoice_service_review',
          params: {
            'p_token': widget.token,
            'p_stars': stars,
            'p_comment': comment.text.trim(),
          },
        );
      } else {
        await widget.client.rpc(
          'save_service_review',
          params: {
            'p_booking': widget.booking,
            'p_employee': widget.employee,
            'p_stars': stars,
            'p_comment': comment.text.trim(),
          },
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم حفظ التقييم / Review saved')),
        );
        widget.onSaved();
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'تعذر حفظ التقييم؛ راجع اكتمال الخدمة وفترة التعديل / Check completed service and edit window',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Text(widget.title),
          Slider(
            value: stars.toDouble(),
            min: 1,
            max: 5,
            divisions: 4,
            label: '$stars ★',
            onChanged: widget.editable && !busy
                ? (v) => setState(() => stars = v.toInt())
                : null,
          ),
          TextField(
            controller: comment,
            maxLength: 1000,
            maxLines: 3,
            enabled: widget.editable && !busy,
            decoration: const InputDecoration(
              labelText: 'تعليق اختياري / Optional comment',
            ),
          ),
          if (error != null) Text(error!),
          FilledButton(
            onPressed: widget.editable && !busy ? save : null,
            child: const Text('حفظ التقييم / Save Review'),
          ),
        ],
      ),
    ),
  );
}

class ServiceReviewAdminScreen extends StatefulWidget {
  final SupabaseClient client;
  const ServiceReviewAdminScreen({super.key, required this.client});
  @override
  State<ServiceReviewAdminScreen> createState() =>
      _ServiceReviewAdminScreenState();
}

class _ServiceReviewAdminScreenState extends State<ServiceReviewAdminScreen> {
  late Future<List<Map<String, dynamic>>> future;
  @override
  void initState() {
    super.initState();
    load();
  }

  void load() {
    future = widget.client
        .from('completed_service_reviews')
        .select()
        .order('created_at', ascending: false)
        .limit(100)
        .then((v) => List<Map<String, dynamic>>.from(v));
  }

  Future<void> moderate(Map<String, dynamic> review) async {
    final reason = TextEditingController();
    bool publish = review['comment_published'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('مراجعة التعليق / Moderate Comment'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${review['stars']} ★ · ${review['comment']}'),
              SwitchListTile(
                title: const Text('نشر التعليق / Publish Comment'),
                value: publish,
                onChanged: (v) => set(() => publish = v),
              ),
              TextField(
                controller: reason,
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: 'سبب المراجعة / Reason',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('إلغاء / Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('حفظ / Save'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      try {
        await widget.client.rpc(
          'moderate_invoice_service_review',
          params: {
            'p_review': review['review_id'],
            'p_publish': publish,
            'p_reason': reason.text.trim(),
          },
        );
        if (mounted) setState(load);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'يلزم حساب المالك وسبب واضح للمراجعة / Owner permission and a clear reason are required',
              ),
            ),
          );
        }
      }
    }
    reason.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('تقييمات الخدمات / Service Reviews')),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (c, s) {
        if (s.hasError) {
          return const Center(
            child: Text('تعذر تحميل التقييمات / Unable to load reviews'),
          );
        }
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'إخفاء التعليق لا يغيّر النجوم. / Hiding a comment never changes the stars.',
            ),
            for (final r in s.data!)
              Card(
                child: ListTile(
                  title: Text('${r['stars']} ★ · ${r['invoice_id']}'),
                  subtitle: Text('${r['comment']}'),
                  trailing: Icon(
                    r['comment_published'] == true
                        ? Icons.visibility
                        : Icons.visibility_off,
                  ),
                  onTap: () => moderate(r),
                ),
              ),
          ],
        );
      },
    ),
  );
}
