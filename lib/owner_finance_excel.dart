import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Exports the same read-only owner snapshot used by the finance dashboard.
/// Missing cost or payout data stays explicit rather than being inferred.
Uint8List buildOwnerFinanceWorkbook({
  required Map<String, dynamic> report,
  required Map<String, dynamic>? expenseContext,
  required String branch,
  required DateTime from,
  required DateTime to,
  required bool rtl,
}) {
  Map<String, dynamic> map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
  List<Map<String, dynamic>> rows(Object? value) => value is List
      ? value.whereType<Map>().map(Map<String, dynamic>.from).toList()
      : <Map<String, dynamic>>[];
  String date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
  Object cell(Object? value) {
    if (value is num && value.isFinite) return value;
    if (value == null || value == '') return 'غير مسجل / غير متاح';
    if (value is Map || value is List) return jsonEncode(value);
    return value.toString();
  }

  final sales = map(report['sales']);
  final collections = map(report['collections']);
  final operations = map(report['operations']);
  final expenses = map(report['expenses']);
  final pnl = map(report['pnl']);
  final payroll = map(report['payroll']);
  final inventoryPurchases = map(report['inventory_purchases']);
  final sheets = <(String, List<List<Object?>>)>[
    (
      'Summary',
      [
        ['Metric', 'Value', 'المؤشر', 'القيمة'],
        ['Branch ID', branch, 'الفرع', branch],
        ['From', date(from), 'من', date(from)],
        ['To', date(to), 'إلى', date(to)],
        [
          'Snapshot as of',
          cell(report['as_of']),
          'تاريخ اللقطة',
          cell(report['as_of']),
        ],
        [
          'Time zone',
          cell(report['time_zone']),
          'المنطقة الزمنية',
          cell(report['time_zone']),
        ],
        [
          'Currency',
          cell(report['currency'] ?? 'EGP'),
          'العملة',
          cell(report['currency'] ?? 'EGP'),
        ],
        [
          'Active invoices',
          cell(sales['active_invoice_count']),
          'الفواتير النشطة',
          cell(sales['active_invoice_count']),
        ],
        [
          'Billed net after refunds',
          cell(sales['billed_net_after_refunds']),
          'صافي الفواتير بعد المرتجعات',
          cell(sales['billed_net_after_refunds']),
        ],
        [
          'Discounts',
          cell(sales['discounts']),
          'الخصومات',
          cell(sales['discounts']),
        ],
        if (sales.containsKey('manual_discounts')) ...[
          [
            'Manual discounts',
            cell(sales['manual_discounts']),
            'الخصم اليدوي',
            cell(sales['manual_discounts']),
          ],
          [
            'Redeemed-points discount',
            cell(sales['loyalty_discount_payable']),
            'خصم النقاط المستبدلة',
            cell(sales['loyalty_discount_payable']),
          ],
          [
            'Gross loyalty discount',
            cell(sales['loyalty_discount_gross']),
            'قيمة خصم الولاء قبل الضريبة',
            cell(sales['loyalty_discount_gross']),
          ],
          [
            'Points redeemed',
            cell(sales['loyalty_points_redeemed']),
            'النقاط المستبدلة',
            cell(sales['loyalty_points_redeemed']),
          ],
        ],
        [
          'Refunds',
          cell(sales['refunds']),
          'المرتجعات',
          cell(sales['refunds']),
        ],
        [
          'Revenue excluding VAT',
          cell(sales['revenue_ex_vat']),
          'الإيراد دون ضريبة القيمة المضافة',
          cell(sales['revenue_ex_vat']),
        ],
        [
          'Collected net',
          cell(collections['paid_net']),
          'صافي التحصيل',
          cell(collections['paid_net']),
        ],
        [
          'Pending invoice balance',
          cell(collections['pending_invoice_balance']),
          'الرصيد المستحق',
          cell(collections['pending_invoice_balance']),
        ],
        [
          'Recorded expenses',
          cell(expenses['incurred_total']),
          'المصروفات المسجلة',
          cell(expenses['incurred_total']),
        ],
        [
          'Received inventory value (not operating expense)',
          cell(inventoryPurchases['received_inventory_value']),
          'قيمة المخزون المستلم (ليست مصروف تشغيل)',
          cell(inventoryPurchases['received_inventory_value']),
        ],
        [
          'Unreceived draft purchase orders (not payables)',
          cell(inventoryPurchases['draft_order_value']),
          'أوامر شراء مسودة غير مستلمة (ليست ذممًا مثبتة)',
          cell(inventoryPurchases['draft_order_value']),
        ],
        [
          'Verified serviced cars',
          cell(operations['verified_cars_serviced']),
          'السيارات المخدومة الموثقة',
          cell(operations['verified_cars_serviced']),
        ],
        [
          'Actual profit',
          cell(pnl['net_profit']),
          'صافي الربح الفعلي',
          cell(pnl['net_profit']),
        ],
        [
          'Operational worker commissions outside payroll',
          cell(pnl['operational_worker_commission_cost']),
          'عمولات عمال التشغيل خارج مسير الرواتب',
          cell(pnl['operational_worker_commission_cost']),
        ],
        [
          'Payroll base earned',
          cell(pnl['payroll_base_earned']),
          'الأجر الأساسي المستحق',
          cell(pnl['payroll_base_earned']),
        ],
        [
          'Payroll commission included once',
          cell(pnl['payroll_commission_earned']),
          'العمولة ضمن مسير الرواتب وتحتسب مرة واحدة',
          cell(pnl['payroll_commission_earned']),
        ],
        [
          'Profit status',
          cell(pnl['status']),
          'حالة الربح',
          cell(pnl['status']),
        ],
        [
          'Limitations',
          cell(report['limitations']),
          'القيود',
          cell(report['limitations']),
        ],
      ],
    ),
    (
      'Daily',
      [
        [
          'Date',
          'Billed',
          'Collected',
          'Completed cars',
          'التاريخ',
          'الفواتير',
          'التحصيل',
          'السيارات المكتملة',
        ],
        for (final row in rows(report['daily']))
          [
            cell(row['date']),
            cell(row['billed']),
            cell(row['collected']),
            cell(row['cars']),
            cell(row['date']),
            cell(row['billed']),
            cell(row['collected']),
            cell(row['cars']),
          ],
      ],
    ),
    (
      'Payment methods',
      [
        ['Method', 'Amount', 'Count', 'طريقة الدفع', 'المبلغ', 'العدد'],
        for (final row in rows(collections['methods']))
          [
            cell(row['method']),
            cell(row['amount'] ?? row['paid_net']),
            cell(row['count']),
            cell(row['method']),
            cell(row['amount'] ?? row['paid_net']),
            cell(row['count']),
          ],
      ],
    ),
    (
      'Inventory purchases',
      [
        ['Metric', 'Value', 'المؤشر', 'القيمة'],
        [
          'Received orders',
          cell(inventoryPurchases['received_order_count']),
          'أوامر مستلمة',
          cell(inventoryPurchases['received_order_count']),
        ],
        [
          'Received units',
          cell(inventoryPurchases['received_units']),
          'وحدات مستلمة',
          cell(inventoryPurchases['received_units']),
        ],
        [
          'Received inventory value; not expense or cash paid',
          cell(inventoryPurchases['received_inventory_value']),
          'قيمة مخزون مستلم؛ ليست مصروفًا أو إثبات سداد',
          cell(inventoryPurchases['received_inventory_value']),
        ],
        [
          'Unreceived drafts; not payables',
          cell(inventoryPurchases['draft_order_value']),
          'أوامر مسودة غير مستلمة؛ ليست ذممًا',
          cell(inventoryPurchases['draft_order_value']),
        ],
        [
          'Supplier',
          'Orders',
          'Inventory value EGP',
          'المورد',
          'الأوامر',
          'قيمة المخزون جنيه',
        ],
        for (final row in rows(inventoryPurchases['by_supplier']))
          [
            cell(row['supplier_name']),
            cell(row['received_order_count']),
            cell(row['received_inventory_value']),
            cell(row['supplier_name']),
            cell(row['received_order_count']),
            cell(row['received_inventory_value']),
          ],
      ],
    ),
    (
      'Commissions',
      [
        [
          'Staff ID',
          'Employee',
          'Cars',
          'Services',
          'Earned',
          'Paid',
          'Remaining',
          'معرف الموظف',
          'الموظف',
          'السيارات',
          'الخدمات',
          'المستحق',
          'المدفوع',
          'المتبقي',
        ],
        for (final row in rows(report['commissions']))
          [
            cell(row['staff_id']),
            cell(row['full_name']),
            cell(row['cars_serviced']),
            cell(row['completed_services']),
            cell(row['commission_earned']),
            cell(row['commission_paid']),
            cell(row['commission_remaining']),
            cell(row['staff_id']),
            cell(row['full_name']),
            cell(row['cars_serviced']),
            cell(row['completed_services']),
            cell(row['commission_earned']),
            cell(row['commission_paid']),
            cell(row['commission_remaining']),
          ],
      ],
    ),
    (
      'Branch payroll allocation',
      [
        ['Branch component', 'Amount', 'مكون الفرع', 'القيمة'],
        for (final key in [
          'base_earned',
          'commission_earned',
          'net_adjustments',
          'branch_payroll_cost',
          'unallocated_base',
          'unallocated_adjustments',
          'unallocated_commission',
          'unallocated_payroll_cost',
          'paid_amount',
          'employee_wide_remaining_liability',
        ])
          [key, cell(payroll[key]), key, cell(payroll[key])],
        [
          'Payout ledger status',
          cell(payroll['payout_status']),
          'حالة دفتر الصرف',
          cell(payroll['payout_status']),
        ],
        [
          'Employee-wide remaining liability; not branch cost',
          cell(payroll['employee_wide_remaining_liability']),
          'التزام الموظف المتبقي بكل الفروع وليس تكلفة الفرع',
          cell(payroll['employee_wide_remaining_liability']),
        ],
        [
          'Allocation basis',
          cell(payroll['allocation_basis']),
          'أساس التوزيع',
          cell(payroll['allocation_basis']),
        ],
        [
          'Period overlap',
          cell(payroll['period_overlap']),
          'تداخل الفترة',
          cell(payroll['period_overlap']),
        ],
      ],
    ),
    (
      'Profit and loss',
      [
        ['Component', 'Value', 'المكون', 'القيمة'],
        for (final key in [
          'revenue_ex_vat',
          'inventory_cogs',
          'inventory_cogs_known',
          'service_material_cogs_known',
          'service_material_unknown_cost_units',
          'service_material_unconfigured_units',
          'inventory_cost_coverage_percent',
          'inventory_cogs_unknown_units',
          'gross_profit',
          'payroll_cost',
          'payroll_base_earned',
          'payroll_commission_earned',
          'operational_worker_commission_cost',
          'operating_expenses',
          'net_profit',
        ])
          [key, cell(pnl[key]), key, cell(pnl[key])],
        ['Status', cell(pnl['status']), 'الحالة', cell(pnl['status'])],
        ['Reason', cell(pnl['reason']), 'السبب', cell(pnl['reason'])],
        [
          'Profit blockers',
          cell(pnl['blockers']),
          'أسباب عدم تأكيد الربح',
          cell(pnl['blockers']),
        ],
      ],
    ),
    (
      'Expenses',
      [
        [
          'Date',
          'Category',
          'Amount',
          'Status',
          'Due date',
          'التاريخ',
          'التصنيف',
          'المبلغ',
          'الحالة',
          'تاريخ الاستحقاق',
        ],
        for (final row in rows(expenseContext?['expenses']))
          [
            cell(row['expense_date']),
            cell(row['custom_category'] ?? row['category']),
            cell(row['amount']),
            cell(row['status']),
            cell(row['due_date']),
            cell(row['expense_date']),
            cell(row['custom_category'] ?? row['category']),
            cell(row['amount']),
            cell(row['status']),
            cell(row['due_date']),
          ],
      ],
    ),
  ];

  final archive = Archive();
  void add(String path, String contents) {
    final bytes = utf8.encode(contents);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  String xml(Object? value) =>
      const HtmlEscape(HtmlEscapeMode.element)
          .convert('${value ?? ''}')
          .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');
  const ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  add(
    '[Content_Types].xml',
    '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>${[for (var i = 1; i <= sheets.length; i++) '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'].join()}</Types>',
  );
  add(
    '_rels/.rels',
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
  );
  add(
    'xl/workbook.xml',
    '<workbook xmlns="$ns" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>${[for (var i = 0; i < sheets.length; i++) '<sheet name="${sheets[i].$1}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}</sheets></workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${[for (var i = 1; i <= sheets.length; i++) '<Relationship Id="rId$i" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$i.xml"/>'].join()}<Relationship Id="rId${sheets.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>',
  );
  add(
    'xl/styles.xml',
    '<styleSheet xmlns="$ns"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF174B83"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border/></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"><alignment wrapText="1" vertical="top"/></xf><xf numFmtId="2" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFill="1" applyFont="1"><alignment wrapText="1"/></xf></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>',
  );
  for (var s = 0; s < sheets.length; s++) {
    final data = StringBuffer();
    final dataRows = sheets[s].$2;
    for (var r = 0; r < dataRows.length; r++) {
      data.write('<row r="${r + 1}" ht="32" customHeight="1">');
      for (var c = 0; c < dataRows[r].length; c++) {
        final value = dataRows[r][c];
        final ref = '${String.fromCharCode(65 + c)}${r + 1}';
        if (value is num && value.isFinite) {
          data.write('<c r="$ref" s="${r == 0 ? 2 : 1}"><v>$value</v></c>');
        } else {
          data.write(
            '<c r="$ref" t="inlineStr" s="${r == 0 ? 2 : 0}"><is><t xml:space="preserve">${xml(value)}</t></is></c>',
          );
        }
      }
      data.write('</row>');
    }
    add(
      'xl/worksheets/sheet${s + 1}.xml',
      '<worksheet xmlns="$ns"><sheetViews><sheetView workbookViewId="0" rightToLeft="${rtl ? 1 : 0}"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><sheetData>$data</sheetData></worksheet>',
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}
