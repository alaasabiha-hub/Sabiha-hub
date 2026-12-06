import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/owner_finance_excel.dart';

void main() {
  test('owner finance workbook exports read-only branch snapshot sections', () {
    final bytes = buildOwnerFinanceWorkbook(
      report: {
        'as_of': '2026-11-23T08:00:00Z',
        'time_zone': 'Africa/Cairo',
        'currency': 'EGP',
        'sales': {
          'active_invoice_count': 2,
          'billed_net_after_refunds': 130.5,
          'discounts': 10,
          'manual_discounts': 4,
          'loyalty_discount_payable': 6,
          'loyalty_discount_gross': 6.6,
          'loyalty_points_redeemed': 12,
          'refunds': 0,
          'revenue_ex_vat': 114.47,
        },
        'collections': {
          'paid_net': 100,
          'pending_invoice_balance': 30.5,
          'methods': [
            {'method': 'cash', 'amount': 100, 'count': 1},
          ],
        },
        'operations': {'verified_cars_serviced': 1},
        'expenses': {'incurred_total': 0},
        'pnl': {
          'net_profit': null,
          'inventory_cogs_known': 45,
          'inventory_cost_coverage_percent': 80,
          'inventory_cogs_unknown_units': 1,
          'status': 'cost_incomplete',
          'reason': 'Costs unavailable',
        },
        'payroll': {'net_snapshot': null},
        'limitations': ['inventory_costs_incomplete'],
        'daily': [
          {'date': '2026-11-23', 'billed': 130.5, 'collected': 100, 'cars': 1},
        ],
        'commissions': [
          {
            'staff_id': 'staff-qa',
            'full_name': 'QA Worker',
            'commission_earned': 8,
          },
        ],
      },
      expenseContext: {
        'expenses': [
          {
            'expense_date': '2026-11-23',
            'category': 'supplies',
            'amount': 20,
            'status': 'unpaid',
          },
        ],
      },
      branch: 'branch-qa',
      from: DateTime(2026, 11, 23),
      to: DateTime(2026, 11, 23),
      rtl: true,
    );

    final archive = ZipDecoder().decodeBytes(bytes);
    final workbook = utf8.decode(
      archive.findFile('xl/workbook.xml')!.content as List<int>,
    );
    expect(workbook, contains('Summary'));
    expect(workbook, contains('Payment methods'));
    expect(workbook, contains('Profit and loss'));
    final summary = utf8.decode(
      archive.findFile('xl/worksheets/sheet1.xml')!.content as List<int>,
    );
    final daily = utf8.decode(
      archive.findFile('xl/worksheets/sheet2.xml')!.content as List<int>,
    );
    final worksheets = archive.files
        .where(
          (file) =>
              file.name.startsWith('xl/worksheets/sheet') &&
              file.name.endsWith('.xml'),
        )
        .map((file) => utf8.decode(file.content as List<int>))
        .join('\n');
    expect(summary, contains('branch-qa'));
    expect(summary, contains('130.5'));
    expect(summary, contains('Manual discounts'));
    expect(summary, contains('Redeemed-points discount'));
    expect(summary, contains('<v>4</v>'));
    expect(summary, contains('<v>6</v>'));
    expect(summary, contains('<v>12</v>'));
    expect(summary, contains('غير مسجل / غير متاح'));
    expect(daily, contains('100'));
    expect(worksheets, contains('cost_incomplete'));
    expect(worksheets, contains('inventory_cogs_known'));
    expect(worksheets, contains('80'));
    expect(worksheets, contains('45'));
    expect(daily, contains('rightToLeft="1"'));
  });
}
