import 'dart:typed_data';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'pdf_font_assets.dart';

String hrPayrollPayoutSummary(
  Map<String, dynamic> payroll, {
  required bool arabic,
}) {
  String amount(String key) {
    final value = payroll[key];
    if (value is! num || !value.isFinite || value < 0) {
      return arabic ? 'غير متاح' : 'Unavailable';
    }
    return '${value.toStringAsFixed(2)} ${payroll['currency'] ?? 'EGP'}';
  }

  return arabic
      ? 'المدفوع المسجل ${amount('paid_amount')} · المتبقي المسجل ${amount('remaining_amount')}'
      : 'Paid recorded ${amount('paid_amount')} · Remaining recorded ${amount('remaining_amount')}';
}

String _recordedPayoutAmount(dynamic value, {required bool arabic}) {
  if (value is! num || !value.isFinite || value < 0) {
    return arabic ? 'غير متاح' : 'Unavailable';
  }
  return '${value.toStringAsFixed(2)} EGP';
}

Uint8List buildHrPayrollWorkbook(
  Map<String, dynamic> payroll, {
  required bool arabic,
  bool includeOwnerAuditDetails = false,
}) {
  final snapshot = payroll['snapshot'] is Map
      ? Map<String, dynamic>.from(payroll['snapshot'] as Map)
      : <String, dynamic>{};
  final allocationOverride = payroll['branch_allocation_override'] is Map
      ? Map<String, dynamic>.from(payroll['branch_allocation_override'] as Map)
      : null;
  final snapshotAllocation = snapshot['branch_allocation'] is Map
      ? Map<String, dynamic>.from(snapshot['branch_allocation'] as Map)
      : <String, dynamic>{};
  final allocationRows = allocationOverride?['allocations'] is List
      ? (allocationOverride!['allocations'] as List)
      : snapshotAllocation['rows'] is List
      ? snapshotAllocation['rows'] as List
      : const [];
  double? recorded(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : null;
  double? sumBranchAmounts(String key, {String? fallbackKey}) {
    var total = 0.0;
    for (final raw in allocationRows) {
      if (raw is! Map) return null;
      final amount = recorded(
        raw[key] ?? (fallbackKey == null ? null : raw[fallbackKey]),
      );
      if (amount == null) return null;
      total += amount;
      if (!total.isFinite) return null;
    }
    return total;
  }

  final baseEarned = recorded(snapshot['base_earned']);
  final overrideBaseAllocated = allocationOverride == null
      ? null
      : sumBranchAmounts('base_amount', fallbackKey: 'amount');
  final overrideUnallocatedBase =
      baseEarned == null || overrideBaseAllocated == null
      ? null
      : (baseEarned - overrideBaseAllocated).clamp(0, baseEarned).toDouble();
  final hasAdjustmentOverride =
      allocationOverride != null &&
      allocationRows.every(
        (row) => row is Map && row.containsKey('adjustment_amount'),
      );
  final adjustmentTotal = recorded(snapshot['adjustments']);
  final overrideAdjustmentAllocated = hasAdjustmentOverride
      ? sumBranchAmounts('adjustment_amount')
      : null;
  final overrideUnallocatedAdjustment =
      !hasAdjustmentOverride ||
          adjustmentTotal == null ||
          overrideAdjustmentAllocated == null
      ? null
      : adjustmentTotal - overrideAdjustmentAllocated;
  Object cell(Object? value) {
    if (value is num && value.isFinite) return value;
    if (value == null || value == '') {
      return arabic ? 'غير مسجل / غير متاح' : 'Not recorded / unavailable';
    }
    if (value is Map || value is List) return jsonEncode(value);
    return value.toString();
  }

  final fields = <(String, Object?)>[
    (arabic ? 'من' : 'From', payroll['from_date']),
    (arabic ? 'إلى' : 'To', payroll['to_date']),
    (arabic ? 'العملة' : 'Currency', snapshot['currency'] ?? 'EGP'),
    (arabic ? 'الأجر الأساسي المستحق' : 'Base earned', snapshot['base_earned']),
    (arabic ? 'العمولات' : 'Commissions', snapshot['commission']),
    (arabic ? 'التسويات' : 'Adjustments', snapshot['adjustments']),
    (arabic ? 'صافي المستحق' : 'Net payable', snapshot['net']),
    (
      arabic ? 'المدفوع المسجل' : 'Paid recorded',
      _recordedPayoutAmount(payroll['paid_amount'], arabic: arabic),
    ),
    (
      arabic ? 'المتبقي حسب دفتر الصرف' : 'Remaining per payout ledger',
      _recordedPayoutAmount(payroll['remaining_amount'], arabic: arabic),
    ),
    (
      arabic ? 'أساس التوزيع' : 'Allocation basis',
      payroll['allocation_basis'] ?? snapshotAllocation['basis'],
    ),
    (
      arabic ? 'راتب أساسي غير موزع' : 'Unallocated base salary',
      overrideUnallocatedBase ?? snapshotAllocation['unallocated_base'],
    ),
    (
      arabic ? 'تسويات غير موزعة' : 'Unallocated adjustments',
      overrideUnallocatedAdjustment ??
          snapshotAllocation['unallocated_adjustments'],
    ),
    (
      arabic ? 'دقائق الحضور الفعلية' : 'Actual attendance minutes',
      snapshot['actual_minutes'],
    ),
    (
      arabic ? 'دقائق العمل المقررة' : 'Scheduled minutes',
      snapshot['scheduled_minutes'],
    ),
    if (includeOwnerAuditDetails && allocationOverride?['reason'] != null)
      (
        arabic ? 'سبب تعديل توزيع المالك' : 'Owner allocation reason',
        allocationOverride?['reason'],
      ),
  ];
  final sheets = <(String, List<List<Object?>>)>[
    (
      'Payroll',
      [
        [arabic ? 'البند' : 'Field', arabic ? 'القيمة' : 'Value'],
        for (final entry in fields) [entry.$1, cell(entry.$2)],
      ],
    ),
    (
      'Branch allocation',
      [
        [
          arabic ? 'الفرع' : 'Branch',
          arabic ? 'الراتب الأساسي الموزع' : 'Base allocated',
          arabic ? 'التسويات الصافية' : 'Net adjustments',
          arabic ? 'دقائق الحضور' : 'Attendance minutes',
        ],
        for (final raw in allocationRows)
          if (raw is Map)
            [
              cell(
                raw[arabic ? 'branch_name_ar' : 'branch_name_en'] ??
                    raw['branch_id'],
              ),
              cell(raw['base_amount'] ?? raw['amount']),
              cell(raw['adjustment_amount']),
              cell(raw['actual_minutes']),
            ],
        [
          arabic ? 'غير موزع' : 'Unallocated',
          cell(
            overrideUnallocatedBase ?? snapshotAllocation['unallocated_base'],
          ),
          cell(
            overrideUnallocatedAdjustment ??
                snapshotAllocation['unallocated_adjustments'],
          ),
          '',
        ],
      ],
    ),
    (
      'Commissions',
      [
        [
          arabic ? 'الفاتورة / الطلب' : 'Invoice / order',
          arabic ? 'أساس العمولة' : 'Commission basis',
          arabic ? 'النسبة %' : 'Rate %',
          arabic ? 'عدد الموظفين المكلفين' : 'Assigned staff count',
          arabic ? 'العمولة المكتسبة' : 'Commission earned',
        ],
        for (final raw in snapshot['commission_lines'] as List? ?? const [])
          if (raw is Map)
            [
              cell(raw['invoice_id'] ?? raw['order_id']),
              cell(raw['before_discount']),
              cell(raw['rate_percent'] ?? raw['allocation_share_percent']),
              cell(raw['assigned_count']),
              cell(raw['commission']),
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
  String column(int index) {
    var value = index + 1;
    final result = StringBuffer();
    while (value > 0) {
      final remainder = (value - 1) % 26;
      result.writeCharCode(65 + remainder);
      value = (value - 1) ~/ 26;
    }
    return result.toString().split('').reversed.join();
  }

  for (var sheetIndex = 0; sheetIndex < sheets.length; sheetIndex++) {
    final data = StringBuffer();
    final rows = sheets[sheetIndex].$2;
    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
      data.write('<row r="${rowIndex + 1}" ht="32" customHeight="1">');
      for (
        var columnIndex = 0;
        columnIndex < rows[rowIndex].length;
        columnIndex++
      ) {
        final value = rows[rowIndex][columnIndex];
        final reference = '${column(columnIndex)}${rowIndex + 1}';
        if (value is num && value.isFinite) {
          data.write(
            '<c r="$reference" s="${rowIndex == 0 ? 2 : 1}"><v>$value</v></c>',
          );
        } else {
          data.write(
            '<c r="$reference" t="inlineStr" s="${rowIndex == 0 ? 2 : 0}"><is><t xml:space="preserve">${xml(value)}</t></is></c>',
          );
        }
      }
      data.write('</row>');
    }
    add(
      'xl/worksheets/sheet${sheetIndex + 1}.xml',
      '<worksheet xmlns="$ns"><sheetViews><sheetView workbookViewId="0" rightToLeft="${arabic ? 1 : 0}"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><sheetData>$data</sheetData></worksheet>',
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Future<Uint8List> buildHrPayrollPdf(
  Map<String, dynamic> payroll, {
  required Uint8List arabicFontBytes,
  required bool arabic,
  bool includeOwnerAuditDetails = false,
}) async {
  final snapshot = Map<String, dynamic>.from(payroll['snapshot'] as Map);
  final document = pw.Document(title: 'Sabiha Hub payroll statement');
  final arabicFont = pw.Font.ttf(arabicFontBytes.buffer.asByteData());
  final latin = await loadSabihaLatinPdfFont();
  final font = arabic ? arabicFont : latin;
  final direction = arabic ? pw.TextDirection.rtl : pw.TextDirection.ltr;
  pw.Widget text(String value, {bool bold = false, double size = 10}) =>
      pw.Text(
        value,
        textDirection: direction,
        style: pw.TextStyle(
          font: font,
          fontFallback: [arabic ? latin : arabicFont],
          fontSize: size,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      );
  final allocationOverride = payroll['branch_allocation_override'] as Map?;
  final snapshotAllocation = snapshot['branch_allocation'] as Map?;
  final attendanceRows = ((snapshotAllocation?['rows'] as List?) ?? const [])
      .whereType<Map>()
      .map((row) => Map<String, dynamic>.from(row))
      .toList();
  final attendanceByBranch = <String, Map<String, dynamic>>{
    for (final row in attendanceRows)
      if (row['branch_id'] != null) row['branch_id'].toString(): row,
  };
  final allocationRows =
      ((allocationOverride?['allocations'] as List?) ?? attendanceRows);
  final hasAdjustmentOverride =
      allocationOverride != null &&
      allocationRows.any(
        (row) => (row as Map).containsKey('adjustment_amount'),
      );
  final allocatedBase = allocationRows.fold<double>(0, (sum, row) {
    final value = row as Map;
    final amount = double.tryParse(
      '${value['base_amount'] ?? value['amount'] ?? 0}',
    );
    return sum + (amount ?? 0);
  });
  final baseEarned = double.tryParse('${snapshot['base_earned']}') ?? 0;
  final unallocatedBase = allocationOverride != null
      ? (baseEarned - allocatedBase).clamp(0, baseEarned)
      : (double.tryParse(
              '${snapshotAllocation?['unallocated_base'] ?? baseEarned}',
            ) ??
            baseEarned);
  final adjustmentTotal =
      double.tryParse('${snapshot['adjustments'] ?? 0}') ?? 0;
  final allocatedAdjustments = allocationRows.fold<double>(0, (sum, row) {
    final value = row as Map;
    final branch = value['branch_id']?.toString();
    final amount = hasAdjustmentOverride
        ? (double.tryParse('${value['adjustment_amount'] ?? 0}') ?? 0)
        : (double.tryParse(
                '${attendanceByBranch[branch]?['adjustment_amount'] ?? 0}',
              ) ??
              0);
    return sum + amount;
  });
  final automaticUnallocatedAdjustments =
      double.tryParse('${snapshotAllocation?['unallocated_adjustments']}') ??
      adjustmentTotal;
  final unallocatedAdjustments = hasAdjustmentOverride
      ? adjustmentTotal - allocatedAdjustments
      : automaticUnallocatedAdjustments;
  final rows = <List<String>>[
    [
      arabic ? 'الأجر الأساسي المستحق' : 'Base earned',
      '${snapshot['base_earned'] ?? '-'} EGP',
    ],
    [
      arabic ? 'العمولات' : 'Commissions',
      '${snapshot['commission'] ?? '-'} EGP',
    ],
    [
      arabic ? 'التسويات' : 'Adjustments',
      '${snapshot['adjustments'] ?? '-'} EGP',
    ],
    [arabic ? 'صافي المستحق' : 'Net payable', '${snapshot['net'] ?? '-'} EGP'],
    [
      arabic ? 'المدفوع المسجل' : 'Paid recorded in Sabiha Hub',
      _recordedPayoutAmount(payroll['paid_amount'], arabic: arabic),
    ],
    [
      arabic ? 'المتبقي حسب سجل الصرف' : 'Remaining per payout ledger',
      _recordedPayoutAmount(payroll['remaining_amount'], arabic: arabic),
    ],
    ...[
      for (final row in allocationRows) ...[
        [
          '${arabic ? (row as Map)['branch_name_ar'] ?? 'Branch' : row['branch_name_en'] ?? 'Branch'} · ${arabic ? 'راتب أساسي' : 'Base salary'}${allocationOverride == null ? ' · ${row['actual_minutes'] ?? '-'} ${arabic ? 'دقيقة فعلية' : 'actual min'}' : ''}',
          '${row['base_amount'] ?? row['amount'] ?? 0} EGP',
        ],
        [
          '${arabic ? row['branch_name_ar'] ?? 'Branch' : row['branch_name_en'] ?? 'Branch'} · ${arabic ? 'تسويات صافية' : 'Net adjustments'}',
          '${hasAdjustmentOverride ? row['adjustment_amount'] ?? 0 : attendanceByBranch[row['branch_id']?.toString()]?['adjustment_amount'] ?? 0} EGP',
        ],
      ],
      [
        arabic ? 'راتب غير موزع' : 'Unallocated base salary',
        '$unallocatedBase EGP',
      ],
      [
        arabic ? 'تسويات غير موزعة' : 'Unallocated adjustments',
        '$unallocatedAdjustments EGP',
      ],
      if (includeOwnerAuditDetails && allocationOverride?['reason'] != null)
        [
          arabic ? 'سبب تعديل المالك' : 'Owner adjustment reason',
          '${allocationOverride?['reason']}',
        ],
      [
        arabic ? 'دقائق الحضور' : 'Attendance minutes',
        '${snapshot['actual_minutes'] ?? '-'} / ${snapshot['scheduled_minutes'] ?? '-'}',
      ],
    ],
  ];
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (_) => [
        text(
          arabic
              ? 'كشف حساب الراتب والعمولات'
              : 'Salary & Commission Statement',
          bold: true,
          size: 18,
        ),
        text(
          'Sabiha Hub - EGP - ${arabic ? 'ملخص داخلي غير رسمي' : 'Internal statement, not an official tax invoice'}',
        ),
        text(
          allocationOverride == null
              ? (arabic
                    ? 'أساس التوزيع: دقائق الحضور الفعلية المسجلة لكل فرع؛ المتبقي غير موزع ظاهر أدناه.'
                    : 'Allocation basis: actual recorded attendance minutes by branch; any remainder stays unallocated below.')
              : (arabic
                    ? 'أساس التوزيع: تعديل مالك مسجل؛ أي متبقٍ غير موزع ظاهر أدناه.'
                    : 'Allocation basis: owner-recorded allocation; any remainder stays unallocated below.'),
        ),
        text('${payroll['from_date'] ?? '-'} - ${payroll['to_date'] ?? '-'}'),
        pw.SizedBox(height: 14),
        pw.TableHelper.fromTextArray(
          headers: [
            arabic ? 'البند' : 'Component',
            arabic ? 'القيمة' : 'Amount',
          ],
          data: rows,
          cellStyle: pw.TextStyle(
            font: font,
            fontFallback: [arabic ? latin : arabicFont],
            fontSize: 10,
          ),
          headerStyle: pw.TextStyle(
            font: font,
            fontFallback: [arabic ? latin : arabicFont],
            fontSize: 10,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(
            color: PdfColor.fromInt(0xff174b83),
          ),
          cellAlignment: direction == pw.TextDirection.rtl
              ? pw.Alignment.centerRight
              : pw.Alignment.centerLeft,
        ),
        pw.SizedBox(height: 18),
        text(
          arabic ? 'تفاصيل العمولات المكتسبة' : 'Earned commission details',
          bold: true,
          size: 13,
        ),
        for (final raw in snapshot['commission_lines'] as List? ?? const [])
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 4),
            child: text(
              '${raw['invoice_id'] ?? raw['order_id'] ?? '-'} - ${raw['before_discount'] ?? '-'} x ${raw['rate_percent'] ?? raw['allocation_share_percent'] ?? '-'}% - ${raw['commission'] ?? '-'} EGP',
            ),
          ),
        if ((snapshot['commission_lines'] as List? ?? const []).isEmpty)
          text(
            arabic
                ? 'لا توجد عمولات مسجلة في هذا الكشف.'
                : 'No commission entries are recorded in this statement.',
          ),
        pw.SizedBox(height: 14),
        text(
          arabic
              ? 'تم توليد الكشف من لقطة الرواتب المعتمدة. المدفوع هو ما سجله المالك في دفتر الصرف؛ لا ينفذ النظام تحويلًا ماليًا.'
              : 'Generated from the approved payroll snapshot. Paid amounts reflect entries recorded by the owner; the system does not transfer funds.',
        ),
      ],
    ),
  );
  return document.save();
}
