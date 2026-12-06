import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:archive/archive.dart';
import 'package:sabiha_hub/owner_finance_pdf.dart';
import 'package:sabiha_hub/owner_finance_excel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'owner finance PDF exports unavailable P&L without inventing profit',
    () async {
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
      final bytes = await buildOwnerFinancePdf(
        report: {
          'time_zone': 'Africa/Cairo',
          'sales': {
            'billed_net_after_refunds': 1200,
            'revenue_ex_vat': 1052.63,
            'discounts': 50,
            'manual_discounts': 20,
            'loyalty_discount_payable': 30,
            'loyalty_discount_gross': 33,
            'loyalty_points_redeemed': 60,
            'refunds': 0,
            'average_invoice': 600,
          },
          'collections': {'paid_net': 900, 'pending_invoice_balance': 300},
          'operations': {'verified_cars_serviced': 2},
          'commissions': [
            {
              'full_name': 'QA Worker',
              'cars_serviced': 2,
              'completed_services': 3,
              'commission_earned': 90,
              'commission_paid': null,
              'commission_remaining': null,
            },
          ],
          'payroll': {'period_complete': false},
          'expenses': {'incurred_total': 100},
          'pnl': {
            'gross_profit': null,
            'inventory_cogs': null,
            'payroll_cost': null,
            'operating_expenses': null,
            'net_profit': null,
            'status': 'unconfirmed_incomplete_period_coverage',
            'operational_worker_commission_cost': 25,
            'payroll_base_earned': 100,
            'payroll_commission_earned': 15,
            'blockers': ['tax_basis_incomplete'],
          },
          'inventory_purchases': {
            'received_order_count': 1,
            'received_inventory_value': 42,
            'received_units': 6,
            'draft_order_count': 0,
            'draft_order_value': 0,
            'by_supplier': [
              {
                'supplier_name': 'QA supplier',
                'received_order_count': 1,
                'received_inventory_value': 42,
              },
            ],
          },
        },
        expenseContext: {
          'expenses': [
            {
              'expense_date': '2026-11-18',
              'category': 'utilities',
              'amount': 100,
              'status': 'paid',
            },
          ],
        },
        branch: 'qa-branch',
        from: DateTime(2026, 11, 18),
        to: DateTime(2026, 11, 18),
        fontBytes: font.buffer.asUint8List(),
        logoBytes: logo.buffer.asUint8List(),
        arabic: true,
      );

      expect(bytes.length, greaterThan(5000));
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');

      final workbook = buildOwnerFinanceWorkbook(
        report: {
          'sales': {},
          'collections': {},
          'operations': {},
          'expenses': {},
          'payroll': {},
          'pnl': {
            'net_profit': null,
            'status': 'unconfirmed_incomplete_period_coverage',
            'operational_worker_commission_cost': 25,
            'payroll_base_earned': 100,
            'payroll_commission_earned': 15,
            'blockers': ['tax_basis_incomplete'],
          },
          'inventory_purchases': {
            'received_order_count': 1,
            'received_inventory_value': 42,
            'received_units': 6,
            'draft_order_count': 1,
            'draft_order_value': 9,
            'by_supplier': [
              {
                'supplier_name': 'QA supplier',
                'received_order_count': 1,
                'received_inventory_value': 42,
              },
            ],
          },
        },
        expenseContext: null,
        branch: 'qa-branch',
        from: DateTime(2026, 11, 18),
        to: DateTime(2026, 11, 18),
        rtl: true,
      );
      final archive = ZipDecoder().decodeBytes(workbook);
      final summary = String.fromCharCodes(
        archive.findFile('xl/worksheets/sheet1.xml')!.content as List<int>,
      );
      final pnlSheet = String.fromCharCodes(
        archive.findFile('xl/worksheets/sheet7.xml')!.content as List<int>,
      );
      final purchaseSheet = String.fromCharCodes(
        archive.findFile('xl/worksheets/sheet4.xml')!.content as List<int>,
      );
      expect(summary, contains('25'));
      expect(
        summary,
        contains('Operational worker commissions outside payroll'),
      );
      expect(pnlSheet, contains('tax_basis_incomplete'));
      expect(purchaseSheet, contains('Received inventory value'));
      expect(purchaseSheet, contains('QA supplier'));
    },
  );
}
