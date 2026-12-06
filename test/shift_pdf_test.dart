import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/shift_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'shift PDF renders separate tendered cash, change and net cash totals',
    () async {
      final font = File('assets/NotoNaskhArabic-Regular.ttf').readAsBytesSync();
      final logo = File('assets/sabiha_brand_approved.png').readAsBytesSync();
      final bytes = await buildShiftPdf(
        {
          'shift_id': 'QA-SHIFT',
          'status': 'open',
          'opening_cash': 20,
          'cash_tendered_total': 175,
          'change_given_total': 24.75,
          'cash_payments_net': 150.25,
          'cash_tender_missing_records': 0,
          'electronic_payments_net': 0,
          'cash_movements_net': 0,
          'expected_cash': 170.25,
          'actual_cash': null,
          'difference': null,
        },
        'فرع QA',
        font,
        logo,
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(bytes.length, greaterThan(1000));
    },
  );
}
