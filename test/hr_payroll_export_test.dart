import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:archive/archive.dart';
import 'package:sabiha_hub/hr_payroll_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'missing or invalid payout ledger stays unavailable in both languages',
    () {
      expect(
        hrPayrollPayoutSummary({'net': 3150}, arabic: false),
        'Paid recorded Unavailable · Remaining recorded Unavailable',
      );
      expect(
        hrPayrollPayoutSummary({
          'paid_amount': double.infinity,
          'remaining_amount': -5,
        }, arabic: true),
        'المدفوع المسجل غير متاح · المتبقي المسجل غير متاح',
      );
      expect(
        hrPayrollPayoutSummary({
          'paid_amount': 70,
          'remaining_amount': 80,
          'currency': 'EGP',
        }, arabic: false),
        'Paid recorded 70.00 EGP · Remaining recorded 80.00 EGP',
      );
    },
  );

  test('payroll workbook contains reconciled sheets and hides owner reason from employees', () {
    final payroll = {
      'from_date': '2026-11-01',
      'to_date': '2026-11-30',
      'paid_amount': 70,
      'remaining_amount': 80,
      'branch_allocation_override': {
        'allocations': [
          {
            'branch_id': 'branch-a',
            'branch_name_en': 'Main Branch',
            'base_amount': 100,
            'adjustment_amount': -5,
            'actual_minutes': 300,
          },
        ],
        'reason': 'Owner corrected missing branch clock-out',
      },
      'snapshot': {
        'base_earned': 100,
        'commission': 10,
        'adjustments': -5,
        'net': 105,
        'currency': 'EGP',
        'actual_minutes': 300,
        'scheduled_minutes': 320,
        'branch_allocation': {
          'unallocated_base': 60,
          'unallocated_adjustments': -3,
        },
        'commission_lines': [
          {
            'invoice_id': 'QA-001',
            'before_discount': 100,
            'rate_percent': 10,
            'assigned_count': 1,
            'commission': 10,
          },
        ],
      },
    };
    final employeeBytes = buildHrPayrollWorkbook(payroll, arabic: false);
    final ownerBytes = buildHrPayrollWorkbook(
      payroll,
      arabic: false,
      includeOwnerAuditDetails: true,
    );
    final employeeArchive = ZipDecoder().decodeBytes(employeeBytes);
    final ownerArchive = ZipDecoder().decodeBytes(ownerBytes);
    final employeeSummary = String.fromCharCodes(
      employeeArchive.findFile('xl/worksheets/sheet1.xml')!.content
          as List<int>,
    );
    final employeeCommissions = String.fromCharCodes(
      employeeArchive.findFile('xl/worksheets/sheet3.xml')!.content
          as List<int>,
    );
    final ownerSummary = String.fromCharCodes(
      ownerArchive.findFile('xl/worksheets/sheet1.xml')!.content as List<int>,
    );
    final branchSheet = String.fromCharCodes(
      employeeArchive.findFile('xl/worksheets/sheet2.xml')!.content
          as List<int>,
    );

    expect(employeeSummary, contains('Paid recorded'));
    expect(employeeSummary, contains('70.00 EGP'));
    expect(employeeSummary, contains('Remaining per payout ledger'));
    expect(employeeSummary, contains('80.00 EGP'));
    expect(employeeSummary, isNot(contains('Owner corrected')));
    expect(ownerSummary, contains('Owner allocation reason'));
    expect(ownerSummary, contains('Owner corrected missing branch clock-out'));
    expect(branchSheet, contains('Main Branch'));
    expect(branchSheet, contains('Unallocated'));
    expect(branchSheet, contains('<v>0.0</v>'));
    expect(employeeCommissions, contains('QA-001'));
    expect(employeeCommissions, contains('10'));
  });

  test(
    'approved payroll snapshot creates Arabic and English PDF bytes',
    () async {
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final payroll = {
        'from_date': '2026-11-01',
        'to_date': '2026-11-15',
        'paid_amount': 70,
        'remaining_amount': 80,
        'snapshot': {
          'base_earned': 3000,
          'commission': 250,
          'adjustments': -100,
          'net': 3150,
          'actual_minutes': 8000,
          'scheduled_minutes': 8000,
          'commission_lines': [
            {
              'invoice_id': 'QA-INV-1',
              'before_discount': 2500,
              'rate_percent': 10,
              'commission': 250,
            },
          ],
        },
      };
      for (final arabic in [true, false]) {
        final bytes = await buildHrPayrollPdf(
          payroll,
          arabicFontBytes: font.buffer.asUint8List(),
          arabic: arabic,
        );
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        expect(bytes.length, greaterThan(1000));
      }
    },
  );

  test(
    'payroll PDF separates branch base, adjustments, and unallocated costs',
    () async {
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final payroll = {
        'from_date': '2026-11-01',
        'to_date': '2026-11-30',
        'paid_amount': 0,
        'snapshot': {
          'base_earned': 100,
          'adjustments': -10,
          'commission': 0,
          'net': 90,
          'actual_minutes': 300,
          'scheduled_minutes': 400,
          'commission_lines': const [],
          'branch_allocation': {
            'rows': [
              {
                'branch_id': 'branch-a',
                'branch_name_en': 'Branch A',
                'base_amount': 75,
                'adjustment_amount': -7.5,
                'actual_minutes': 300,
              },
            ],
            'unallocated_base': 25,
            'unallocated_adjustments': -2.5,
          },
        },
      };
      final bytes = await buildHrPayrollPdf(
        payroll,
        arabicFontBytes: font.buffer.asUint8List(),
        arabic: false,
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');

      final overridePayroll = {
        ...payroll,
        'branch_allocation_override': {
          'allocations': [
            {
              'branch_id': 'branch-a',
              'branch_name_en': 'Branch A',
              'base_amount': 60,
              'adjustment_amount': -6,
            },
          ],
          'reason': 'Approved manual allocation after attendance review',
        },
      };
      final employeePdf = await buildHrPayrollPdf(
        overridePayroll,
        arabicFontBytes: font.buffer.asUint8List(),
        arabic: false,
      );
      final ownerPdf = await buildHrPayrollPdf(
        overridePayroll,
        arabicFontBytes: font.buffer.asUint8List(),
        arabic: false,
        includeOwnerAuditDetails: true,
      );
      expect(String.fromCharCodes(employeePdf.take(5)), '%PDF-');
      expect(String.fromCharCodes(ownerPdf.take(5)), '%PDF-');
      expect(ownerPdf.length, greaterThan(employeePdf.length));
    },
  );
}
