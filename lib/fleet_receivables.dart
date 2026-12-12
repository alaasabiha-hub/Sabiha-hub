import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'pdf_font_assets.dart';
import 'file_save.dart';
import 'workflow.dart' show newOrderRequestId;

abstract interface class FleetReceivablesGateway {
  String? get actorId;
  Future<Map<String, dynamic>> context();
  Future<Map<String, dynamic>> list({String? branchId, String? partyId});
  Future<Map<String, dynamic>> createStatement({
    required String requestId,
    required String activationId,
    required String from,
    required String to,
    required String reason,
  });
  Future<Map<String, dynamic>> getStatement(String requestId);
  Future<Map<String, dynamic>> transferInvoices({String? branchId});
  Future<Map<String, dynamic>> transferProofs({String? branchId});
  Future<Map<String, dynamic>> submitTransferProof({
    required String requestId,
    required String invoiceId,
    required String reference,
    required num amount,
    required String extension,
    required String contentType,
    required Uint8List bytes,
  });
  Future<Map<String, dynamic>> reviewTransferProof({
    required String requestId,
    required String decision,
    required String reason,
  });
  Future<String> transferProofUrl(String objectPath);
  Future<Map<String, dynamic>> alertState({String? branchId});
  Future<Map<String, dynamic>> updateAlertPolicy({
    required String branchId,
    required bool enabled,
    required int dueSoonDays,
    required List<int> overdueDays,
    required int creditUtilizationPercent,
  });
  Future<Map<String, dynamic>> prepareAlerts(String branchId);
}

class SupabaseFleetReceivablesGateway implements FleetReceivablesGateway {
  SupabaseFleetReceivablesGateway(this.client)
    : actor = client.auth.currentUser?.id,
      token = client.auth.currentSession?.accessToken;
  final SupabaseClient client;
  final String? actor, token;

  @override
  String? get actorId => current ? actor : null;

  bool get current =>
      actor != null &&
      token != null &&
      client.auth.currentUser?.id == actor &&
      client.auth.currentSession?.accessToken == token &&
      client.auth.currentSession?.user.id == actor;

  Future<Map<String, dynamic>> _call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (!current ||
        !const {
          'get_fleet_receivable_context',
          'list_fleet_receivables',
          'create_fleet_billing_statement',
          'get_fleet_billing_statement',
          'list_fleet_bank_transfer_invoices',
          'list_fleet_bank_transfer_proofs',
          'begin_fleet_bank_transfer_proof',
          'submit_fleet_bank_transfer_proof',
          'review_fleet_bank_transfer_proof',
          'get_fleet_receivable_alerts',
          'update_fleet_receivable_alert_policy',
          'prepare_fleet_receivable_alerts',
        }.contains(name)) {
      throw StateError('Company account session unavailable');
    }
    final result = await client
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 25));
    if (!current || result is! Map) throw StateError('Session changed');
    return Map<String, dynamic>.from(result);
  }

  @override
  Future<Map<String, dynamic>> context() =>
      _call('get_fleet_receivable_context', const {});

  @override
  Future<Map<String, dynamic>> list({String? branchId, String? partyId}) =>
      _call('list_fleet_receivables', {
        'p_branch': branchId,
        'p_party': partyId,
        'p_status': null,
        'p_limit': 250,
      });

  @override
  Future<Map<String, dynamic>> createStatement({
    required String requestId,
    required String activationId,
    required String from,
    required String to,
    required String reason,
  }) => _call('create_fleet_billing_statement', {
    'p_request': requestId,
    'p_activation': activationId,
    'p_from': from,
    'p_to': to,
    'p_reason': reason,
  });

  @override
  Future<Map<String, dynamic>> getStatement(String requestId) =>
      _call('get_fleet_billing_statement', {'p_request': requestId});

  @override
  Future<Map<String, dynamic>> transferInvoices({String? branchId}) => _call(
    'list_fleet_bank_transfer_invoices',
    {'p_branch': branchId, 'p_limit': 250},
  );

  @override
  Future<Map<String, dynamic>> transferProofs({String? branchId}) => _call(
    'list_fleet_bank_transfer_proofs',
    {'p_branch': branchId, 'p_state': null, 'p_limit': 250},
  );

  @override
  Future<Map<String, dynamic>> submitTransferProof({
    required String requestId,
    required String invoiceId,
    required String reference,
    required num amount,
    required String extension,
    required String contentType,
    required Uint8List bytes,
  }) async {
    if (!current || bytes.isEmpty || bytes.length > 8 * 1024 * 1024) {
      throw StateError('Transfer proof file or session is invalid');
    }
    final begin = await _call('begin_fleet_bank_transfer_proof', {
      'p_request': requestId,
      'p_invoice': invoiceId,
      'p_reference': reference,
      'p_amount': amount,
      'p_extension': extension,
    });
    if (begin['request_id'] != requestId ||
        begin['bucket_id'] != 'fleet-transfer-proofs' ||
        begin['object_path'] is! String ||
        begin['state'] != 'uploading') {
      throw StateError('Transfer evidence upload request is not open');
    }
    if (begin['idempotent_replay'] == true) {
      try {
        return await _call('submit_fleet_bank_transfer_proof', {
          'p_request': requestId,
        });
      } catch (_) {
        // An interrupted first upload may have left only the authorized
        // upload reservation; continue by retrying the same private path.
      }
    }
    await client.storage
        .from('fleet-transfer-proofs')
        .uploadBinary(
          '${begin['object_path']}',
          bytes,
          fileOptions: FileOptions(contentType: contentType, upsert: false),
        )
        .timeout(const Duration(seconds: 30));
    if (!current) throw StateError('Session changed during file upload');
    return _call('submit_fleet_bank_transfer_proof', {'p_request': requestId});
  }

  @override
  Future<Map<String, dynamic>> reviewTransferProof({
    required String requestId,
    required String decision,
    required String reason,
  }) => _call('review_fleet_bank_transfer_proof', {
    'p_request': requestId,
    'p_decision': decision,
    'p_reason': reason,
  });

  @override
  Future<String> transferProofUrl(String objectPath) async {
    if (!current ||
        !RegExp(r'^[0-9a-f-]{36}/[0-9a-f-]{36}/proof\.(pdf|jpg|jpeg|png)$')
            .hasMatch(objectPath)) {
      throw StateError('Invalid transfer evidence path');
    }
    return client.storage
        .from('fleet-transfer-proofs')
        .createSignedUrl(objectPath, 120)
        .timeout(const Duration(seconds: 20));
  }

  @override
  Future<Map<String, dynamic>> alertState({String? branchId}) => _call(
    'get_fleet_receivable_alerts',
    {'p_branch': branchId, 'p_limit': 250},
  );

  @override
  Future<Map<String, dynamic>> updateAlertPolicy({
    required String branchId,
    required bool enabled,
    required int dueSoonDays,
    required List<int> overdueDays,
    required int creditUtilizationPercent,
  }) => _call('update_fleet_receivable_alert_policy', {
    'p_branch': branchId,
    'p_enabled': enabled,
    'p_due_soon_days': dueSoonDays,
    'p_overdue_days': overdueDays,
    'p_credit_percent': creditUtilizationPercent,
  });

  @override
  Future<Map<String, dynamic>> prepareAlerts(String branchId) =>
      _call('prepare_fleet_receivable_alerts', {'p_branch': branchId});
}

String _fleetDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

String _fleetExcelColumn(int value) {
  var n = value + 1;
  var result = '';
  while (n > 0) {
    final remainder = (n - 1) % 26;
    result = String.fromCharCode(65 + remainder) + result;
    n = (n - 1) ~/ 26;
  }
  return result;
}

Uint8List buildFleetStatementWorkbook(
  Map<String, dynamic> statement, {
  required bool arabic,
}) {
  final rows = (statement['items'] as List? ?? const [])
      .whereType<Map>()
      .map((row) => Map<String, dynamic>.from(row))
      .toList();
  final heading = arabic
      ? [
          'رقم الفاتورة الأصلية',
          'تاريخ الإصدار',
          'تاريخ الاستحقاق',
          'القيمة',
          'المسدد',
          'الرصيد',
          'حركات المصدر',
        ]
      : [
          'Source invoice',
          'Issued',
          'Due',
          'Billed',
          'Settled',
          'Open balance',
          'Source ledger events',
        ];
  final matrix = <List<Object?>>[
    [
      arabic
          ? 'كشف حساب شركة — ليس فاتورة ضريبية'
          : 'Company account statement — not a tax invoice',
    ],
    [
      arabic ? 'من' : 'From',
      statement['period_from'],
      arabic ? 'إلى' : 'To',
      statement['period_to'],
    ],
    [
      arabic ? 'إجمالي الرصيد' : 'Outstanding total',
      statement['total_outstanding'],
      'EGP',
    ],
    heading,
    for (final row in rows)
      [
        row['invoice_number'] ?? row['invoice_id'],
        '${row['issued_at'] ?? ''}',
        '${row['due_on'] ?? ''}',
        row['billed_amount'] ?? 0,
        row['settled_as_of_statement'] ?? 0,
        row['balance_as_of_statement'] ?? 0,
        [
              ...((row['source_transactions'] as List?) ?? const []),
              ...((row['source_payment_events'] as List?) ?? const []),
            ]
            .whereType<Map>()
            .map(
              (event) =>
                  '${event['event_type']}:${event['request_id'] ?? event['payment_id']} (${event['amount']})${event['method'] == null ? '' : ' ${event['method']}'}',
            )
            .join(' | '),
      ],
  ];
  final archive = Archive();
  void add(String path, String contents) {
    final bytes = utf8.encode(contents);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  String escape(Object? value) =>
      const HtmlEscape(HtmlEscapeMode.element)
          .convert('${value ?? ''}')
          .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');
  const ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  const rel =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  add(
    '[Content_Types].xml',
    '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
  );
  add(
    '_rels/.rels',
    '<Relationships xmlns="$rel"><Relationship Id="rId1" Type="$rel/officeDocument" Target="xl/workbook.xml"/></Relationships>',
  );
  add(
    'xl/workbook.xml',
    '<workbook xmlns="$ns" xmlns:r="$rel"><sheets><sheet name="Statement" sheetId="1" r:id="rId1"/></sheets></workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '<Relationships xmlns="$rel"><Relationship Id="rId1" Type="$rel/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
  );
  final sheet = StringBuffer();
  for (var r = 0; r < matrix.length; r++) {
    sheet.write('<row r="${r + 1}">');
    for (var c = 0; c < matrix[r].length; c++) {
      final value = matrix[r][c];
      final cell = '${_fleetExcelColumn(c)}${r + 1}';
      if (value is num && value.isFinite) {
        sheet.write('<c r="$cell"><v>$value</v></c>');
      } else {
        sheet.write(
          '<c r="$cell" t="inlineStr"><is><t xml:space="preserve">${escape(value)}</t></is></c>',
        );
      }
    }
    sheet.write('</row>');
  }
  add(
    'xl/worksheets/sheet1.xml',
    '<worksheet xmlns="$ns"><sheetViews><sheetView workbookViewId="0" rightToLeft="${arabic ? 1 : 0}"/></sheetViews><sheetData>$sheet</sheetData></worksheet>',
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Future<Uint8List> buildFleetStatementPdf(
  Map<String, dynamic> statement, {
  required Uint8List arabicFontBytes,
  required bool arabic,
}) async {
  final arFont = pw.Font.ttf(arabicFontBytes.buffer.asByteData());
  final enFont = await loadSabihaLatinPdfFont();
  final font = arabic ? arFont : enFont;
  final direction = arabic ? pw.TextDirection.rtl : pw.TextDirection.ltr;
  final items = (statement['items'] as List? ?? const [])
      .whereType<Map>()
      .map((row) => Map<String, dynamic>.from(row))
      .toList();
  final doc = pw.Document(title: 'Sabiha Hub company account statement');
  pw.Widget text(String value, {double size = 9, bool bold = false}) => pw.Text(
    value,
    textDirection: direction,
    style: pw.TextStyle(
      font: font,
      fontFallback: [arabic ? enFont : arFont],
      fontSize: size,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    ),
  );
  String money(Object? value) =>
      value is num && value.isFinite ? '${value.toStringAsFixed(2)} EGP' : '—';
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (_) => [
        text(
          arabic
              ? 'كشف حساب شركة / أسطول'
              : 'Company / Fleet Account Statement',
          size: 18,
          bold: true,
        ),
        pw.SizedBox(height: 5),
        text(
          arabic
              ? 'كشف متابعة للذمم وليس فاتورة ضريبية جديدة.'
              : 'Account statement only; this is not a new tax invoice.',
          size: 9,
        ),
        pw.SizedBox(height: 10),
        text(
          '${arabic ? 'الفترة' : 'Period'}: ${statement['period_from']} — ${statement['period_to']}',
        ),
        text(
          '${arabic ? 'الإجمالي المستحق' : 'Outstanding total'}: ${money(statement['total_outstanding'])}',
          size: 13,
          bold: true,
        ),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headers: arabic
              ? [
                  'الفاتورة الأصلية',
                  'الإصدار',
                  'الاستحقاق',
                  'القيمة',
                  'المسدد',
                  'الرصيد',
                  'حركات المصدر',
                ]
              : [
                  'Source invoice',
                  'Issued',
                  'Due',
                  'Billed',
                  'Settled',
                  'Balance',
                  'Source events',
                ],
          data: [
            for (final row in items)
              [
                '${row['invoice_number'] ?? row['invoice_id']}',
                '${row['issued_at'] ?? ''}'.split('T').first,
                '${row['due_on'] ?? ''}'.split('T').first,
                money(row['billed_amount']),
                money(row['settled_as_of_statement']),
                money(row['balance_as_of_statement']),
                [
                      ...((row['source_transactions'] as List?) ?? const []),
                      ...((row['source_payment_events'] as List?) ?? const []),
                    ]
                    .whereType<Map>()
                    .map(
                      (event) =>
                          '${event['event_type']} ${event['request_id'] ?? event['payment_id']} · ${money(event['amount'])}${event['method'] == null ? '' : ' · ${event['method']}'}',
                    )
                    .join('\n'),
              ],
          ],
          headerStyle: pw.TextStyle(
            font: font,
            fontFallback: [arabic ? enFont : arFont],
            fontSize: 8,
            fontWeight: pw.FontWeight.bold,
          ),
          cellStyle: pw.TextStyle(
            font: font,
            fontFallback: [arabic ? enFont : arFont],
            fontSize: 8,
          ),
          headerDecoration: const pw.BoxDecoration(
            color: PdfColor.fromInt(0xff174b83),
          ),
          headerAlignment: pw.Alignment.center,
          cellAlignment: pw.Alignment.center,
          cellHeight: 28,
        ),
      ],
    ),
  );
  return doc.save();
}

class FleetReceivablesScreen extends StatefulWidget {
  const FleetReceivablesScreen({super.key, this.client, this.gateway});
  final SupabaseClient? client;
  final FleetReceivablesGateway? gateway;
  @override
  State<FleetReceivablesScreen> createState() => _FleetReceivablesScreenState();
}

class _FleetReceivablesScreenState extends State<FleetReceivablesScreen> {
  late FleetReceivablesGateway gateway;
  Map<String, dynamic> contextData = {};
  List<Map<String, dynamic>> rows = [], accounts = [], branches = [];
  List<Map<String, dynamic>> transferInvoices = [], transferProofs = [];
  List<Map<String, dynamic>> alertPolicies = [], preparedAlerts = [];
  String? branchId;
  String error = '';
  bool busy = false;
  int epoch = 0;
  bool get ar =>
      Localizations.localeOf(context).languageCode
          .toLowerCase()
          .startsWith('ar');
  String t(String a, String e) => ar ? a : e;

  @override
  void initState() {
    super.initState();
    gateway =
        widget.gateway ??
        SupabaseFleetReceivablesGateway(
          widget.client ?? (throw StateError('Client or gateway required')),
        );
    load();
  }

  @override
  void didUpdateWidget(covariant FleetReceivablesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gateway != widget.gateway ||
        oldWidget.client != widget.client) {
      epoch++;
      gateway =
          widget.gateway ??
          SupabaseFleetReceivablesGateway(
            widget.client ?? (throw StateError('Client or gateway required')),
          );
      load();
    }
  }

  Future<void> load() async {
    final run = ++epoch, actor = gateway.actorId;
    if (actor == null) {
      setState(
        () => error = t('جلسة المالك غير متاحة.', 'Owner session unavailable.'),
      );
      return;
    }
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final ctx = await gateway.context();
      if (!mounted || run != epoch || gateway.actorId != actor) return;
      if (ctx['module'] != 'fleet_receivables_v1' ||
          ctx['branches'] is! List ||
          ctx['credit_accounts'] is! List) {
        throw StateError('Invalid account context');
      }
      final nextBranches = (ctx['branches'] as List)
          .whereType<Map>()
          .map((x) => Map<String, dynamic>.from(x))
          .toList();
      final nextAccounts = (ctx['credit_accounts'] as List)
          .whereType<Map>()
          .map((x) => Map<String, dynamic>.from(x))
          .toList();
      if (nextBranches.any((x) => x['branch_id'] is! String) ||
          nextAccounts.any(
            (x) => x['activation_id'] is! String || x['party_id'] is! String,
          )) {
        throw StateError('Invalid account directory');
      }
      final nextBranch =
          branchId != null &&
              nextBranches.any((x) => x['branch_id'] == branchId)
          ? branchId
          : null;
      final data = await gateway.list(branchId: nextBranch);
      final invoiceData = await gateway.transferInvoices(branchId: nextBranch);
      final proofData = await gateway.transferProofs(branchId: nextBranch);
      final alertData = await gateway.alertState(branchId: nextBranch);
      if (!mounted || run != epoch || gateway.actorId != actor) return;
      if (data['read_only'] != true || data['items'] is! List) {
        throw StateError('Invalid receivables response');
      }
      if (invoiceData['read_only'] != true ||
          invoiceData['items'] is! List ||
          proofData['read_only'] != true ||
          proofData['items'] is! List ||
          alertData['read_only'] != true ||
          alertData['policies'] is! List ||
          alertData['alerts'] is! List) {
        throw StateError('Invalid bank-transfer review response');
      }
      final nextRows = (data['items'] as List)
          .whereType<Map>()
          .map((x) => Map<String, dynamic>.from(x))
          .toList();
      if (nextRows.any(
        (x) =>
            x['invoice_id'] is! String ||
            x['balance'] is! num ||
            x['party_id'] is! String ||
            x['branch_id'] is! String,
      )) {
        throw StateError('Invalid receivable row');
      }
      setState(() {
        contextData = ctx;
        branches = nextBranches;
        accounts = nextAccounts;
        rows = nextRows;
        transferInvoices = (invoiceData['items'] as List)
            .whereType<Map>()
            .map((x) => Map<String, dynamic>.from(x))
            .toList();
        transferProofs = (proofData['items'] as List)
            .whereType<Map>()
            .map((x) => Map<String, dynamic>.from(x))
            .toList();
        alertPolicies = (alertData['policies'] as List)
            .whereType<Map>()
            .map((x) => Map<String, dynamic>.from(x))
            .toList();
        preparedAlerts = (alertData['alerts'] as List)
            .whereType<Map>()
            .map((x) => Map<String, dynamic>.from(x))
            .toList();
        branchId = nextBranch;
        busy = false;
      });
    } catch (_) {
      if (mounted && run == epoch) {
        setState(() {
          error = t(
            'تعذر تحميل حسابات الشركات. تحقق من صلاحية المالك والفرع.',
            'Could not load company accounts. Check owner access and branch.',
          );
          busy = false;
        });
      }
    }
  }

  Future<void> createStatement(Map<String, dynamic> account) async {
    if (busy || gateway.actorId == null) return;
    final branchBusinessDay = DateTime.tryParse(
      '${account['business_day'] ?? ''}',
    );
    final now = branchBusinessDay ?? DateTime.now();
    DateTime from = DateTime(now.year, now.month),
        to = DateTime(now.year, now.month + 1, 0);
    final interval = account['billing_interval_days'];
    if (account['billing_cycle'] == 'weekly') {
      from = DateTime(now.year, now.month, now.day - (now.weekday - 1));
      to = from.add(const Duration(days: 6));
    } else if (account['billing_cycle'] == 'custom_days' &&
        interval is num &&
        interval > 0) {
      from = DateTime(now.year, now.month, now.day);
      to = from.add(Duration(days: interval.toInt() - 1));
    }
    final selectedFrom = await showDatePicker(
      context: context,
      initialDate: from,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      helpText: t('بداية فترة الكشف', 'Statement period start'),
    );
    if (selectedFrom == null || !mounted) return;
    final selectedTo = await showDatePicker(
      context: context,
      initialDate: to.isBefore(selectedFrom) ? selectedFrom : to,
      firstDate: selectedFrom,
      lastDate: DateTime(2100),
      helpText: t('نهاية فترة الكشف', 'Statement period end'),
    );
    if (selectedTo == null || !mounted) return;
    final reason = TextEditingController(
      text: t(
        'كشف دوري لمراجعة الذمم القائمة',
        'Periodic statement of outstanding receivables',
      ),
    );
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('إنشاء كشف حساب', 'Create account statement')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${account['company_name'] ?? ''} · ${account['billing_cycle']}\n${_fleetDate(selectedFrom)} — ${_fleetDate(selectedTo)}\n${t('سيبقى كل أصل فاتورة كما هو؛ الكشف ليس فاتورة ضريبية جديدة.', 'Source invoices stay authoritative; this is not a new tax invoice.')}',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reason,
              maxLength: 500,
              decoration: InputDecoration(
                labelText: t('سبب الإنشاء', 'Reason'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, reason.text.trim().length >= 10),
            child: Text(t('إنشاء', 'Create')),
          ),
        ],
      ),
    );
    final why = reason.text.trim();
    reason.dispose();
    if (approved != true || why.length < 10 || !mounted) return;
    final actor = gateway.actorId;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final result = await gateway.createStatement(
        requestId: newOrderRequestId(),
        activationId: '${account['activation_id']}',
        from: _fleetDate(selectedFrom),
        to: _fleetDate(selectedTo),
        reason: why,
      );
      if (!mounted ||
          gateway.actorId != actor ||
          result['kind'] != 'fleet_account_statement_v1' ||
          result['tax_invoice_created'] != false ||
          result['items'] is! List) {
        throw StateError('Invalid statement result');
      }
      await _showStatement(result);
      await load();
    } catch (_) {
      if (mounted) {
        setState(() {
          error = t(
            'تعذر إنشاء الكشف. راجع دورة الفوترة والمدة المحددة.',
            'Could not create the statement. Check the billing cycle and selected period.',
          );
          busy = false;
        });
      }
    }
  }

  Future<void> _showStatement(Map<String, dynamic> snapshot) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('كشف حساب الشركة', 'Company account statement')),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${snapshot['period_from']} — ${snapshot['period_to']}'),
                Text(
                  '${snapshot['invoice_count']} ${t('فاتورة أصلية', 'source invoices')}',
                ),
                Text(
                  '${t('الرصيد المفتوح', 'Outstanding balance')}: ${snapshot['total_outstanding']} EGP',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  t(
                    'هذا كشف متابعة وليس فاتورة ضريبية جديدة. أصول الفواتير تبقى المستندات المعتمدة.',
                    'This is an account statement, not a new tax invoice. Original invoices remain authoritative.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                for (final raw in (snapshot['items'] as List).whereType<Map>())
                  ListTile(
                    dense: true,
                    title: Text(
                      '${raw['invoice_number'] ?? raw['invoice_id']}',
                    ),
                    subtitle: Text(
                      '${raw['due_on'] ?? t('غير محدد', 'not set')} · ${t('المتبقي', 'Balance')} ${raw['balance_as_of_statement']} EGP${_statementSourceSummary(raw)}',
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _exportPdf(snapshot),
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: Text(t('PDF', 'PDF')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _exportExcel(snapshot),
                      icon: const Icon(Icons.table_view_outlined),
                      label: Text(t('Excel', 'Excel')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(t('إغلاق', 'Close')),
          ),
        ],
      ),
    );
  }

  Future<void> _exportPdf(Map<String, dynamic> data) async {
    final actor = gateway.actorId;
    try {
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final bytes = await buildFleetStatementPdf(
        data,
        arabicFontBytes: font.buffer.asUint8List(),
        arabic: ar,
      );
      if (!mounted || gateway.actorId != actor) return;
      await saveGeneratedFile(
        fileName: 'sabiha_company_statement_${data['request_id']}.pdf',
        bytes: bytes,
        mimeType: 'application/pdf',
      );
    } catch (_) {
      if (mounted) _message(t('تعذر تنزيل PDF.', 'Could not save the PDF.'));
    }
  }

  Future<void> _exportExcel(Map<String, dynamic> data) async {
    final actor = gateway.actorId;
    try {
      final bytes = buildFleetStatementWorkbook(data, arabic: ar);
      if (!mounted || gateway.actorId != actor) return;
      await saveGeneratedFile(
        fileName: 'sabiha_company_statement_${data['request_id']}.xlsx',
        bytes: bytes,
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
    } catch (_) {
      if (mounted) {
        _message(t('تعذر تنزيل Excel.', 'Could not save the Excel workbook.'));
      }
    }
  }

  Future<void> _submitTransferProof(Map<String, dynamic> invoice) async {
    if (busy ||
        invoice['can_submit'] != true ||
        !const {'unsubmitted', 'uploading'}.contains(invoice['state'])) {
      return;
    }
    final reference = TextEditingController();
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('تسجيل إثبات تحويل', 'Submit bank transfer proof')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${invoice['invoice_number']} · ${invoice['company_name']}\n${invoice['amount']} EGP\n${t('لن تُعد الفاتورة مدفوعة قبل مراجعة مستقلة.', 'The invoice stays unpaid until independent review.')}',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reference,
              maxLength: 120,
              decoration: InputDecoration(
                labelText: t('مرجع التحويل البنكي', 'Bank transfer reference'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, reference.text.trim().length >= 3),
            child: Text(t('اختيار الإثبات', 'Choose proof')),
          ),
        ],
      ),
    );
    final ref = reference.text.trim();
    reference.dispose();
    if (approved != true || ref.length < 3 || !mounted) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
    );
    if (picked.isEmpty || !mounted) return;
    final file = picked.single;
    final extension = (file.extension ?? '').toLowerCase();
    const mimeTypes = {
      'pdf': 'application/pdf',
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'png': 'image/png',
    };
    final size = await file.length();
    if (size == null ||
        size < 1 ||
        size > 8 * 1024 * 1024 ||
        !mimeTypes.containsKey(extension)) {
      _message(
        t(
          'اختر PDF أو JPG أو PNG بحجم لا يتجاوز 8 ميجابايت.',
          'Choose a PDF, JPG, or PNG no larger than 8 MB.',
        ),
      );
      return;
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > 8 * 1024 * 1024) {
      _message(
        t(
          'ملف الإثبات فارغ أو يتجاوز 8 ميجابايت.',
          'Proof file is empty or larger than 8 MB.',
        ),
      );
      return;
    }
    final actor = gateway.actorId;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final result = await gateway.submitTransferProof(
        requestId: invoice['state'] == 'uploading'
            ? '${invoice['request_id']}'
            : newOrderRequestId(),
        invoiceId: '${invoice['invoice_id']}',
        reference: ref,
        amount: invoice['amount'] as num,
        extension: extension,
        contentType: mimeTypes[extension]!,
        bytes: bytes,
      );
      if (!mounted ||
          gateway.actorId != actor ||
          result['state'] != 'pending' ||
          result['paid'] != false) {
        throw StateError('Invalid pending transfer result');
      }
      _message(
        t(
          'تم حفظ الإثبات للمراجعة. الفاتورة لم تُسدد بعد.',
          'Proof saved for review. The invoice is still unpaid.',
        ),
      );
      await load();
    } catch (_) {
      if (mounted) {
        setState(() {
          error = t(
            'تعذر إرسال الإثبات. لم تُسجل عملية تحصيل؛ تحقق من اتصال التخزين وصلاحية الفرع.',
            'Could not submit proof. No payment was recorded; check storage and branch access.',
          );
          busy = false;
        });
      }
    }
  }

  Future<void> _reviewTransferProof(
    Map<String, dynamic> proof,
    String decision,
  ) async {
    if (busy || proof['can_review'] != true || proof['state'] != 'pending') {
      return;
    }
    final reason = TextEditingController(
      text: decision == 'approve'
          ? t('تمت مطابقة إثبات التحويل.', 'Transfer proof matched.')
          : '',
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          decision == 'approve'
              ? t('اعتماد التحويل', 'Approve transfer')
              : t('رفض إثبات التحويل', 'Reject transfer proof'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${proof['invoice_number']} · ${proof['amount']} EGP · ${proof['bank_reference']}\n${t('لا يمكن للمُرسل اعتماد إثباته.', 'The submitter cannot approve their own proof.')}',
            ),
            const SizedBox(height: 10),
            TextField(
              controller: reason,
              minLines: 2,
              maxLines: 4,
              maxLength: 500,
              decoration: InputDecoration(
                labelText: t(
                  'سبب ونتيجة المطابقة',
                  'Review reason and outcome',
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, reason.text.trim().length >= 5),
            child: Text(
              decision == 'approve'
                  ? t('اعتماد', 'Approve')
                  : t('رفض', 'Reject'),
            ),
          ),
        ],
      ),
    );
    final why = reason.text.trim();
    reason.dispose();
    if (confirmed != true || why.length < 5 || !mounted) return;
    final actor = gateway.actorId;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final result = await gateway.reviewTransferProof(
        requestId: '${proof['request_id']}',
        decision: decision,
        reason: why,
      );
      if (!mounted ||
          gateway.actorId != actor ||
          result['state'] !=
              (decision == 'approve' ? 'approved' : 'rejected') ||
          result['paid'] != (decision == 'approve')) {
        throw StateError('Invalid transfer review result');
      }
      _message(
        decision == 'approve'
            ? t(
                'تم اعتماد التحويل وتسجيل البيع مرة واحدة.',
                'Transfer approved and sale recorded once.',
              )
            : t(
                'رُفض الإثبات، والفاتورة ما زالت غير مدفوعة.',
                'Proof rejected; invoice remains unpaid.',
              ),
      );
      await load();
    } catch (_) {
      if (mounted) {
        setState(() {
          error = t(
            'تعذر إتمام المراجعة. قد يكون الرصيد تغير أو لا تتوفر صلاحية الاعتماد.',
            'Review failed. The balance may have changed or approval permission may be missing.',
          );
          busy = false;
        });
      }
    }
  }

  Future<void> _openTransferEvidence(Map<String, dynamic> proof) async {
    try {
      final url = await gateway.transferProofUrl('${proof['object_path']}');
      if (!mounted) return;
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) throw StateError('Could not open signed proof URL');
    } catch (_) {
      _message(
        t(
          'تعذر فتح الإثبات أو انتهت صلاحيته.',
          'Could not open evidence or its link expired.',
        ),
      );
    }
  }

  Future<void> _editAlertPolicy(Map<String, dynamic> policy) async {
    if (policy['can_manage'] != true || busy) return;
    final dueSoon = TextEditingController(text: '${policy['due_soon_days']}');
    final overdueDays = TextEditingController(
      text: ((policy['overdue_days'] as List?) ?? const [1, 7, 30]).join(','),
    );
    final utilization = TextEditingController(
      text: '${policy['credit_utilization_percent']}',
    );
    var enabled = policy['enabled'] == true;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(t('إعداد تنبيهات الذمم', 'Receivables alert settings')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  t('تفعيل التنبيهات الداخلية', 'Enable internal alerts'),
                ),
                value: enabled,
                onChanged: (value) => setDialogState(() => enabled = value),
              ),
              TextField(
                controller: dueSoon,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: t(
                    'أيام قبل الاستحقاق (0–30)',
                    'Days before due (0–30)',
                  ),
                ),
              ),
              TextField(
                controller: overdueDays,
                decoration: InputDecoration(
                  labelText: t(
                    'أيام التأخير للتنبيه، مفصولة بفواصل',
                    'Overdue day thresholds, comma separated',
                  ),
                ),
              ),
              TextField(
                controller: utilization,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: t(
                    'تنبيه استخدام حد الائتمان % (50–100)',
                    'Credit-limit utilization alert % (50–100)',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                t(
                  'تُجهز الإشعارات للمراجعة فقط؛ لا يُرسل SMS أو بريد أو Push.',
                  'Alerts are queued for review only; no SMS, email, or push is sent.',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: () {
                final due = int.tryParse(dueSoon.text.trim());
                final percent = int.tryParse(utilization.text.trim());
                final days = overdueDays.text
                    .split(',')
                    .map((x) => int.tryParse(x.trim()))
                    .toList();
                if (due == null ||
                    percent == null ||
                    days.isEmpty ||
                    days.any((x) => x == null)) {
                  return;
                }
                Navigator.pop(dialogContext, true);
              },
              child: Text(t('حفظ', 'Save')),
            ),
          ],
        ),
      ),
    );
    final due = int.tryParse(dueSoon.text.trim());
    final percent = int.tryParse(utilization.text.trim());
    final days = overdueDays.text
        .split(',')
        .map((x) => int.tryParse(x.trim()))
        .toList();
    dueSoon.dispose();
    overdueDays.dispose();
    utilization.dispose();
    if (saved != true ||
        due == null ||
        percent == null ||
        days.any((x) => x == null) ||
        !mounted) {
      return;
    }
    final actor = gateway.actorId;
    setState(() => busy = true);
    try {
      await gateway.updateAlertPolicy(
        branchId: '${policy['branch_id']}',
        enabled: enabled,
        dueSoonDays: due,
        overdueDays: days.cast<int>(),
        creditUtilizationPercent: percent,
      );
      if (!mounted || gateway.actorId != actor) return;
      await load();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = t(
            'تعذر حفظ السياسة. تحقق من القيم وصلاحية الإدارة المالية.',
            'Could not save policy. Check thresholds and finance write access.',
          );
        });
      }
    }
  }

  Future<void> _prepareFleetAlerts(Map<String, dynamic> policy) async {
    if (policy['can_manage'] != true || policy['enabled'] != true || busy) {
      return;
    }
    final actor = gateway.actorId;
    setState(() => busy = true);
    try {
      final result = await gateway.prepareAlerts('${policy['branch_id']}');
      if (!mounted ||
          gateway.actorId != actor ||
          result['external_notifications_sent'] != false) {
        return;
      }
      _message(
        t(
          'تم تجهيز ${result['new_alerts']} تنبيهًا داخليًا. لم يُرسل أي إشعار خارجي.',
          'Prepared ${result['new_alerts']} internal alerts. No external notification was sent.',
        ),
      );
      await load();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = t(
            'تعذر تجهيز التنبيهات لهذا الفرع.',
            'Could not prepare alerts for this branch.',
          );
        });
      }
    }
  }

  String _statementSourceSummary(Map<dynamic, dynamic> row) {
    final events = [
      ...((row['source_transactions'] as List?) ?? const []),
      ...((row['source_payment_events'] as List?) ?? const []),
    ].whereType<Map>().toList();
    if (events.isEmpty) return '';
    return '\n${t('الحركات الأصلية', 'Source events')}: ${events.map((event) => '${event['event_type']} ${event['request_id'] ?? event['payment_id']}').join(' · ')}';
  }

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final branchesById = {
      for (final row in branches) '${row['branch_id']}': row,
    };
    final visibleRows = rows
        .where((row) => branchId == null || row['branch_id'] == branchId)
        .toList();
    final open = visibleRows
        .where((row) => (row['balance'] as num).toDouble() > 0)
        .fold<double>(
          0,
          (sum, row) => sum + (row['balance'] as num).toDouble(),
        );
    final overdue = visibleRows
        .where((row) => row['status'] == 'overdue')
        .length;
    final unpaidTransfers = transferInvoices
        .where(
          (row) =>
              (branchId == null || row['branch_id'] == branchId) &&
              row['payment_method'] == 'bank_transfer' &&
              row['paid'] != true,
        )
        .fold<double>(
          0,
          (sum, row) => sum + ((row['amount'] as num?)?.toDouble() ?? 0),
        );
    final pendingTransfers = transferProofs
        .where(
          (row) =>
              (branchId == null || row['branch_id'] == branchId) &&
              row['state'] == 'pending',
        )
        .length;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('حسابات الشركات والأساطيل', 'Company & fleet accounts')),
        actions: [
          IconButton(
            tooltip: t('تحديث', 'Refresh'),
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: busy && rows.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (error.isNotEmpty)
                    Card(
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(error),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String?>(
                          initialValue: branchId,
                          decoration: InputDecoration(
                            labelText: t('الفرع', 'Branch'),
                          ),
                          items: [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text(t('كل الفروع', 'All branches')),
                            ),
                            for (final branch in branches)
                              DropdownMenuItem<String?>(
                                value: '${branch['branch_id']}',
                                child: Text(
                                  '${ar ? branch['name_ar'] : branch['name_en']}',
                                ),
                              ),
                          ],
                          onChanged: busy
                              ? null
                              : (value) {
                                  setState(() => branchId = value);
                                  load();
                                },
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.tonalIcon(
                        onPressed: busy ? null : load,
                        icon: const Icon(Icons.refresh),
                        label: Text(t('تحديث', 'Refresh')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      _metric(
                        t('الرصيد المفتوح', 'Open balance'),
                        '${open.toStringAsFixed(2)} EGP',
                      ),
                      _metric(t('المتأخر', 'Overdue'), '$overdue'),
                      _metric(
                        t('تحويلات غير معتمدة', 'Unapproved transfers'),
                        '${unpaidTransfers.toStringAsFixed(2)} EGP · $pendingTransfers ${t('قيد المراجعة', 'pending')}',
                      ),
                      _metric(
                        t('حسابات ائتمان سارية', 'Active credit accounts'),
                        '${accounts.where((x) => branchId == null || x['branch_id'] == branchId).length}',
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    t('الفواتير والذمم', 'Invoices & receivables'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (visibleRows.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Text(
                        t(
                          'لا توجد ذمم مسجلة ضمن هذا النطاق.',
                          'No receivables are recorded in this scope.',
                        ),
                      ),
                    ),
                  for (final row in visibleRows)
                    Card(
                      child: ListTile(
                        leading: Icon(
                          row['status'] == 'overdue'
                              ? Icons.warning_amber_rounded
                              : row['status'] == 'settled'
                              ? Icons.check_circle_outline
                              : Icons.receipt_long,
                        ),
                        title: Text(
                          '${row['company_name'] ?? ''} · ${row['invoice_number']}',
                        ),
                        subtitle: Text(
                          '${branchesById[row['branch_id']]?[ar ? 'name_ar' : 'name_en'] ?? row['branch_name'] ?? ''} · ${row['vehicle_plate'] ?? ''}\n${t('استحقاق', 'Due')}: ${row['due_on']} · ${t('مسدد', 'Settled')}: ${row['settled_amount']} EGP\n${t('المتاح من الحد', 'Credit available')}: ${row['credit_available_egp']} EGP',
                        ),
                        isThreeLine: true,
                        trailing: Text(
                          '${row['balance']} EGP',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: row['status'] == 'overdue'
                                ? Theme.of(context).colorScheme.error
                                : null,
                          ),
                        ),
                        onTap: () => showDialog<void>(
                          context: context,
                          builder: (dialogContext) => AlertDialog(
                            title: Text('${row['invoice_number']}'),
                            content: Text(
                              '${t('الشركة', 'Company')}: ${row['company_name']}\n${t('الفرع', 'Branch')}: ${row['branch_name']}\n${t('الفاتورة الأصلية', 'Source invoice')}: ${row['billed_amount']} EGP\n${t('المسدد', 'Settled')}: ${row['settled_amount']} EGP\n${t('الرصيد', 'Balance')}: ${row['balance']} EGP\n${t('الاستحقاق', 'Due')}: ${row['due_on']}\n${t('التحصيل النقدي يتم من وردية كاشير مفتوحة عبر مسار الذمم.', 'Cash collection must be recorded from an open cashier shift through the receivables path.')}',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dialogContext),
                                child: Text(t('إغلاق', 'Close')),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 18),
                  Text(
                    t('إثباتات التحويل البنكي', 'Bank-transfer proofs'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text(
                    t(
                      'إثبات التحويل لا يسدد الفاتورة. اعتماد مراجع مالي مستقل فقط هو الذي يسجل التحصيل مرة واحدة.',
                      'Transfer proof does not settle an invoice. Only an independent finance reviewer records the payment once.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  for (final invoice in transferInvoices.where(
                    (x) => branchId == null || x['branch_id'] == branchId,
                  ))
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.account_balance_outlined),
                        title: Text(
                          '${invoice['company_name']} · ${invoice['invoice_number']}',
                        ),
                        subtitle: Text(
                          '${invoice['amount']} EGP · ${invoice['payment_method']} · ${t('الحالة', 'Status')}: ${invoice['state']}',
                        ),
                        trailing: invoice['state'] == 'unsubmitted'
                            ? OutlinedButton.icon(
                                onPressed: busy || invoice['can_submit'] != true
                                    ? null
                                    : () => _submitTransferProof(invoice),
                                icon: const Icon(Icons.attach_file),
                                label: Text(
                                  invoice['state'] == 'uploading'
                                      ? t('استكمال الرفع', 'Resume upload')
                                      : t('إرفاق إثبات', 'Attach proof'),
                                ),
                              )
                            : invoice['state'] == 'uploading'
                            ? OutlinedButton.icon(
                                onPressed: busy || invoice['can_submit'] != true
                                    ? null
                                    : () => _submitTransferProof(invoice),
                                icon: const Icon(Icons.upload_file),
                                label: Text(
                                  t('استكمال الرفع', 'Resume upload'),
                                ),
                              )
                            : Text(
                                invoice['state'] == 'pending'
                                    ? t('قيد المراجعة', 'Pending review')
                                    : '${invoice['state']}',
                              ),
                      ),
                    ),
                  for (final proof in transferProofs.where(
                    (x) => branchId == null || x['branch_id'] == branchId,
                  ))
                    Card(
                      child: ListTile(
                        leading: Icon(
                          proof['state'] == 'approved'
                              ? Icons.verified_outlined
                              : proof['state'] == 'rejected'
                              ? Icons.cancel_outlined
                              : Icons.pending_actions,
                        ),
                        title: Text(
                          '${proof['invoice_number']} · ${proof['company_name']}',
                        ),
                        subtitle: Text(
                          '${proof['bank_reference']} · ${proof['amount']} EGP · ${proof['state']}${proof['reviewer_id'] == null ? '' : '\n${t('المراجع', 'Reviewer')}: ${proof['reviewer_id']} · ${proof['review_reason'] ?? ''}'}',
                        ),
                        isThreeLine: proof['reviewer_id'] != null,
                        trailing: Wrap(
                          spacing: 4,
                          children: [
                            IconButton(
                              tooltip: t('عرض إثبات خاص', 'Open private proof'),
                              onPressed: () => _openTransferEvidence(proof),
                              icon: const Icon(Icons.open_in_new),
                            ),
                            if (proof['state'] == 'pending' &&
                                proof['can_review'] == true) ...[
                              IconButton(
                                tooltip: t('رفض الإثبات', 'Reject proof'),
                                onPressed: busy
                                    ? null
                                    : () =>
                                          _reviewTransferProof(proof, 'reject'),
                                icon: const Icon(Icons.close),
                              ),
                              IconButton(
                                tooltip: t(
                                  'اعتماد التحويل',
                                  'Approve transfer',
                                ),
                                onPressed: busy
                                    ? null
                                    : () => _reviewTransferProof(
                                        proof,
                                        'approve',
                                      ),
                                icon: const Icon(Icons.check_circle_outline),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 18),
                  Text(
                    t(
                      'تنبيهات الاستحقاق والائتمان',
                      'Due-date and credit alerts',
                    ),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text(
                    t(
                      'التنبيهات مرتبطة بإعدادات كل فرع وتُحفظ كمسودات داخلية. الإرسال الخارجي متوقف.',
                      'Alerts use per-branch settings and are stored as internal drafts. External dispatch is disabled.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  for (final policy in alertPolicies.where(
                    (x) => branchId == null || x['branch_id'] == branchId,
                  ))
                    Card(
                      child: ListTile(
                        leading: const Icon(
                          Icons.notifications_active_outlined,
                        ),
                        title: Text(
                          '${branchesById[policy['branch_id']]?[ar ? 'name_ar' : 'name_en'] ?? policy['branch_id']}',
                        ),
                        subtitle: Text(
                          '${policy['enabled'] == true ? t('مفعلة', 'Enabled') : t('متوقفة', 'Disabled')} · ${t('قبل الاستحقاق', 'Due soon')}: ${policy['due_soon_days']} ${t('يوم', 'days')} · ${t('التأخير', 'Overdue')}: ${(policy['overdue_days'] as List? ?? const []).join(', ')} · ${t('حد الائتمان', 'Credit limit')}: ${policy['credit_utilization_percent']}%',
                        ),
                        trailing: Wrap(
                          spacing: 4,
                          children: [
                            IconButton(
                              tooltip: t('إعداد السياسة', 'Edit policy'),
                              onPressed: busy || policy['can_manage'] != true
                                  ? null
                                  : () => _editAlertPolicy(policy),
                              icon: const Icon(Icons.settings_outlined),
                            ),
                            IconButton(
                              tooltip: t('تجهيز التنبيهات', 'Prepare alerts'),
                              onPressed:
                                  busy ||
                                      policy['can_manage'] != true ||
                                      policy['enabled'] != true
                                  ? null
                                  : () => _prepareFleetAlerts(policy),
                              icon: const Icon(Icons.playlist_add_check),
                            ),
                          ],
                        ),
                      ),
                    ),
                  for (final alert in preparedAlerts.where(
                    (x) => branchId == null || x['branch_id'] == branchId,
                  ))
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.notifications_none),
                        title: Text(
                          '${alert['category']} · ${alert['invoice_id'] ?? alert['activation_id'] ?? ''}',
                        ),
                        subtitle: Text(
                          '${alert['details']}\n${t('جاهز داخليًا فقط', 'Prepared internally only')} · ${alert['prepared_channels']} · ${t('إرسال خارجي متوقف', 'External dispatch disabled')}',
                        ),
                        isThreeLine: true,
                      ),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    t(
                      'إنشاء كشف دوري للحساب',
                      'Create account billing statement',
                    ),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text(
                    t(
                      'يُنشأ الكشف فقط للحسابات الآجلة ذات دورة أسبوعية أو شهرية أو مخصصة. لا ينشئ فاتورة ضريبية ثانية ولا يكرر الذمم.',
                      'Statements are available for credit accounts with weekly, monthly or custom cycles. They do not create a second tax invoice or receivable.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  for (final account in accounts.where(
                    (x) => branchId == null || x['branch_id'] == branchId,
                  ))
                    Card(
                      child: ListTile(
                        title: Text(
                          '${account['company_name']} · ${branchesById[account['branch_id']]?[ar ? 'name_ar' : 'name_en'] ?? ''}',
                        ),
                        subtitle: Text(
                          '${account['billing_cycle']}${account['billing_interval_days'] == null ? '' : ' · ${account['billing_interval_days']} ${t('يوم', 'days')}'} · ${account['payment_method']}',
                        ),
                        trailing: IconButton(
                          tooltip: t('إنشاء كشف', 'Create statement'),
                          onPressed:
                              busy ||
                                  account['status'] != 'active' ||
                                  account['billing_cycle'] == 'per_visit'
                              ? null
                              : () => createStatement(account),
                          icon: const Icon(Icons.summarize_outlined),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _metric(String title, String value) => SizedBox(
    width: 210,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Text(value, style: Theme.of(context).textTheme.titleLarge),
          ],
        ),
      ),
    ),
  );
}
