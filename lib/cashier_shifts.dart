import 'app_config.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'branch_settings.dart';
import 'delivery_support.dart';
import 'shift_pdf.dart';
import 'invoices.dart';
import 'offline_customer_registration.dart';
import 'offline_walk_in.dart';
import 'safe_route_replacement.dart';

String cashierShiftStatusLabel(String status, Locale locale) {
  final arabic = locale.languageCode == 'ar';
  return switch (status) {
    'open' => arabic ? 'مفتوحة' : 'Open',
    'awaiting_approval' =>
      arabic ? 'بانتظار اعتماد المالك' : 'Awaiting owner approval',
    'closed' => arabic ? 'مغلقة ومعتمدة' : 'Closed and approved',
    _ => arabic ? 'حالة غير معروفة' : 'Unknown status',
  };
}

bool isProductFulfillmentRefund(Map<String, dynamic> invoice, String event) =>
    event == 'refund' &&
    invoice['order_type'] == 'product' &&
    invoice['fulfillment_status'] == 'delivered';

List<Map<String, dynamic>> cashierShiftsForBranch(
  Iterable<Map<String, dynamic>> shifts,
  String? branchId,
) {
  if (branchId == null || branchId.isEmpty) return const [];
  return shifts
      .where((shift) => shift['branch_id']?.toString() == branchId)
      .toList(growable: false);
}

String cashierShiftClosePreview(Map<String, dynamic> totals, Locale locale) {
  final ar = locale.languageCode == 'ar';
  String value(String key) {
    final raw = totals[key];
    if (raw is! num || !raw.isFinite) return ar ? 'غير متاح' : 'Unavailable';
    return raw.toStringAsFixed(2);
  }

  final missing = totals['cash_tender_missing_records'];
  final missingCount = missing is num && missing.isFinite ? missing.toInt() : 0;
  final lines = <String>[
    '${ar ? 'النقدية الافتتاحية' : 'Opening cash'}: ${value('opening_cash')} EGP',
    '${ar ? 'صافي النقد المسجل' : 'Recorded net cash'}: ${value('cash_payments_net')} EGP',
    '${ar ? 'المبلغ المستلم' : 'Cash tendered'}: ${value('cash_tendered_total')} EGP',
    '${ar ? 'الباقي المسجل' : 'Recorded change'}: ${value('change_given_total')} EGP',
    '${ar ? 'صافي المقبوض النقدي المفصل' : 'Net cash with tender detail'}: ${value('cash_collected_tender_total')} EGP',
    '${ar ? 'صافي البطاقة' : 'Net card'}: ${value('electronic_payments_net')} EGP',
    '${ar ? 'حركات الصندوق' : 'Till movements'}: ${value('cash_movements_net')} EGP',
    '${ar ? 'المتوقع في الصندوق' : 'Expected till cash'}: ${value('expected_cash')} EGP',
  ];
  if (missingCount > 0) {
    lines.add(
      ar
          ? 'تنبيه: $missingCount إيصال نقدي قديم يفتقد تفاصيل المستلم والباقي؛ يعتمد المتوقع على دفتر صافي المدفوعات.'
          : 'Notice: $missingCount legacy cash receipt(s) lack tender/change detail; expected cash follows the net payment ledger.',
    );
  }
  return lines.join('\n');
}

String? cashierShiftCloseInputError({
  required String actualText,
  required Object? expectedValue,
  required String reason,
  required Locale locale,
}) {
  final ar = locale.languageCode == 'ar';
  final raw = actualText.trim();
  final expected = expectedValue;
  if (expected is! num || !expected.isFinite || expected < 0) {
    return ar
        ? 'تعذر التحقق من المبلغ المتوقع.'
        : 'Expected cash is unavailable.';
  }
  if (!RegExp(r'^\d+(?:\.\d{1,2})?$').hasMatch(raw)) {
    return ar
        ? 'أدخل النقدية الفعلية برقم صحيح وبحد أقصى منزلتين عشريتين.'
        : 'Enter counted cash as a valid amount with at most two decimals.';
  }
  final actual = double.tryParse(raw);
  if (actual == null || !actual.isFinite || actual < 0) {
    return ar ? 'النقدية الفعلية غير صالحة.' : 'Counted cash is invalid.';
  }
  // Cash is recorded to cents. Comparing binary floating-point values directly
  // can report a variance for equal monetary amounts (for example, 0.1 + 0.2
  // versus 0.30), so compare the rounded minor-unit values instead.
  final actualMinorUnits = actual * 100;
  final expectedMinorUnits = expected.toDouble() * 100;
  // Reject values outside exact integer-cent arithmetic instead of allowing
  // overflow or a platform-dependent int conversion to affect the close.
  const maxExactInteger = 9007199254740991.0;
  if (!actualMinorUnits.isFinite || actualMinorUnits > maxExactInteger) {
    return ar
        ? 'النقدية الفعلية خارج النطاق.'
        : 'Counted cash is out of range.';
  }
  if (!expectedMinorUnits.isFinite || expectedMinorUnits > maxExactInteger) {
    return ar
        ? 'تعذر التحقق من المبلغ المتوقع.'
        : 'Expected cash is unavailable.';
  }
  final actualCents = actualMinorUnits.round();
  final expectedCents = expectedMinorUnits.round();
  if (actualCents != expectedCents && reason.trim().length < 5) {
    return ar
        ? 'أدخل سببًا من 5 أحرف على الأقل لأي فرق في الصندوق.'
        : 'Enter at least 5 characters explaining any till difference.';
  }
  if (reason.trim().length > 1000) {
    return ar ? 'السبب أطول من الحد المسموح.' : 'The explanation is too long.';
  }
  return null;
}

class CashierShiftsScreen extends StatefulWidget {
  final SupabaseClient client;
  final String role;
  final String? initialWalkInPriority;
  const CashierShiftsScreen({
    super.key,
    required this.client,
    required this.role,
    this.initialWalkInPriority,
  }) : assert(
         initialWalkInPriority == null ||
             initialWalkInPriority == 'normal' ||
             initialWalkInPriority == 'vip',
       );
  @override
  State<CashierShiftsScreen> createState() => _CashierShiftsScreenState();
}

class _CashierShiftsScreenState extends State<CashierShiftsScreen> {
  List<Map<String, dynamic>> branches = [],
      shifts = [],
      invoices = [],
      staff = [];
  String? branch, error;
  int _loadGeneration = 0;
  bool loading = true, busy = false;
  bool initialIntakeOpened = false;
  String openRequest = newOrderRequestId();
  final opening = TextEditingController(text: '0');
  String tr(String ar, String en) =>
      Localizations.localeOf(context).languageCode == 'ar' ? ar : en;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    opening.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final generation = ++_loadGeneration;
    final requestedBranch = branch;
    final actor = widget.client.auth.currentUser?.id;
    bool current() =>
        mounted &&
        generation == _loadGeneration &&
        widget.client.auth.currentUser?.id == actor &&
        (requestedBranch == null || branch == requestedBranch);
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
        shifts = [];
        invoices = [];
        if (widget.role != 'owner') staff = [];
      });
    }
    try {
      final loadedBranches = List<Map<String, dynamic>>.from(
        await widget.client
            .from('business_branches')
            .select()
            .eq('is_active', true),
      );
      if (loadedBranches.isEmpty) {
        throw StateError('No active branch is available to this cashier.');
      }
      final defaultBranch = loadedBranches.firstWhere(
        (b) => b['is_default'] == true,
        orElse: () => loadedBranches.first,
      );
      final preferredBranch = AppConfig.multiBranchEnabled
          ? requestedBranch ?? BranchSelection.current
          : null;
      final selectedBranch =
          loadedBranches.any((b) => b['branch_id'] == preferredBranch)
          ? preferredBranch!
          : defaultBranch['branch_id'].toString();
      if (!current()) return;
      final loadedShifts = List<Map<String, dynamic>>.from(
        await widget.client
            .from('business_cashier_shifts')
            .select()
            .eq('branch_id', selectedBranch)
            .order('opened_at', ascending: false)
            .limit(50),
      );
      var loadedStaff = <Map<String, dynamic>>[];
      if (widget.role == 'owner') {
        loadedStaff = List<Map<String, dynamic>>.from(
          await widget.client
              .from('staff_profiles')
              .select('user_id,full_name,permissions')
              .eq('is_active', true),
        );
      }
      if (!current()) return;
      if (loadedShifts.any(
        (s) => s['shift_id'] == openRequest && s['status'] == 'closed',
      )) {
        openRequest = newOrderRequestId();
      }
      setState(() {
        branches = loadedBranches;
        branch = selectedBranch;
        shifts = loadedShifts;
        staff = loadedStaff;
        loading = false;
        error = null;
      });
      if (mounted) {
        if (widget.initialWalkInPriority != null && !initialIntakeOpened) {
          initialIntakeOpened = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || branch == null) return;
            Navigator.of(context).push(
              registrationRoute(
                branch!,
                priority: widget.initialWalkInPriority!,
              ),
            );
          });
        }
      }
    } catch (_) {
      if (current()) {
        setState(() {
          loading = false;
          shifts = [];
          invoices = [];
          error = tr(
            'تعذر تحميل الورديات. تحقق من صلاحية الكاشير والفرع.',
            'Could not load shifts. Check cashier and branch access.',
          );
        });
      }
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      await load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'تعذر التنفيذ. تحقق من الصلاحية وحالة الوردية والبيانات.',
                'Could not complete the action. Check access, shift status, and data.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> report(Map<String, dynamic> s) async {
    await run(() async {
      final t = Map<String, dynamic>.from(
        await widget.client.rpc(
          'cashier_shift_totals',
          params: {'p_shift': s['shift_id']},
        ),
      );
      final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
      final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
      final bytes = await buildShiftPdf(
        t,
        branches.firstWhere((b) => b['branch_id'] == s['branch_id'])['name_ar'],
        font.buffer.asUint8List(),
        logo.buffer.asUint8List(),
      );
      await FilePicker.saveFile(
        fileName: 'Sabiha-shift-${s['shift_id']}.pdf',
        bytes: bytes,
        mimeType: 'application/pdf',
      );
    });
  }

  Future<void> inspect(Map<String, dynamic> shift) async {
    try {
      final t = Map<String, dynamic>.from(
        await widget.client.rpc(
          'cashier_shift_totals',
          params: {'p_shift': shift['shift_id']},
        ),
      );
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('ملخص الوردية', 'Shift summary')),
          content: Text(
            tr(
              'الافتتاحية: ${t['opening_cash']} EGP\nنقد مستلم مسجل: ${t['cash_tendered_total'] ?? '—'}\nصافي نقد مفصل: ${t['cash_collected_tender_total'] ?? '—'}\nباقي مسجل: ${t['change_given_total'] ?? '—'}\nصافي النقد المحصل: ${t['cash_payments_net']}\nإيصالات نقدية بلا تفاصيل مستلم/باقٍ: ${t['cash_tender_missing_records'] ?? '—'}\nصافي الإلكتروني: ${t['electronic_payments_net']}\nحركات النقدية: ${t['cash_movements_net']}\nالمتوقع بالصندوق: ${t['expected_cash']}\nالفعلي: ${t['actual_cash'] ?? '—'}\nالفرق: ${t['difference'] ?? '—'}\nالسبب: ${t['difference_reason'] ?? '—'}',
              'Opening cash: ${t['opening_cash']} EGP\nCash received recorded: ${t['cash_tendered_total'] ?? '—'}\nNet cash with tender detail: ${t['cash_collected_tender_total'] ?? '—'}\nChange recorded: ${t['change_given_total'] ?? '—'}\nNet cash collected: ${t['cash_payments_net']}\nCash receipts missing tender/change details: ${t['cash_tender_missing_records'] ?? '—'}\nNet card payments: ${t['electronic_payments_net']}\nCash movements: ${t['cash_movements_net']}\nExpected till cash: ${t['expected_cash']}\nCounted: ${t['actual_cash'] ?? '—'}\nDifference: ${t['difference'] ?? '—'}\nReason: ${t['difference_reason'] ?? '—'}',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tr('إغلاق', 'Close')),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('تعذر تحميل الملخص.', 'Could not load shift summary.'),
            ),
          ),
        );
      }
    }
  }

  Future<void> payment(Map<String, dynamic> shift) async {
    try {
      final options = List<Map<String, dynamic>>.from(
        await widget.client.rpc(
          'shift_invoice_options',
          params: {'p_branch': shift['branch_id']},
        ),
      );
      if (options.isEmpty || !mounted) return;
      String invoice = options.first['invoice_id'];
      String method = 'cash', event = 'sale';
      bool restock = false;
      final reason = TextEditingController();
      final request = newOrderRequestId();
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => StatefulBuilder(
          builder: (c, update) {
            final selected = options.firstWhere(
              (i) => i['invoice_id'] == invoice,
            );
            final deliveredProduct = isProductFulfillmentRefund(
              selected,
              event,
            );
            return AlertDialog(
              title: Text(
                tr(
                  'تسجيل تحصيل أو استرداد محلي',
                  'Record a local collection or refund',
                ),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: invoice,
                    isExpanded: true,
                    items: options
                        .map(
                          (i) => DropdownMenuItem(
                            value: i['invoice_id'] as String,
                            child: Text(
                              '${i['invoice_number'] ?? i['invoice_id']} · ${i['total']} EGP',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => update(() {
                      invoice = v!;
                      final changed = options.firstWhere(
                        (i) => i['invoice_id'] == invoice,
                      );
                      if (isProductFulfillmentRefund(changed, event)) {
                        method = 'cash';
                      }
                    }),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: event,
                    items: [
                      DropdownMenuItem(
                        value: 'sale',
                        child: Text(tr('تحصيل', 'Collection')),
                      ),
                      DropdownMenuItem(
                        value: 'refund',
                        child: Text(
                          tr('استرداد دفعة مسجلة', 'Refund a recorded payment'),
                        ),
                      ),
                    ],
                    onChanged: (v) => update(() {
                      event = v!;
                      if (event == 'refund') {
                        final changed = options.firstWhere(
                          (i) => i['invoice_id'] == invoice,
                        );
                        if (isProductFulfillmentRefund(changed, event)) {
                          method = 'cash';
                        }
                      }
                    }),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: method,
                    items: [
                      DropdownMenuItem(
                        value: 'cash',
                        child: Text(tr('نقدي', 'Cash')),
                      ),
                      if (!(deliveredProduct && event == 'refund'))
                        DropdownMenuItem(
                          value: 'electronic',
                          child: Text(
                            tr('بطاقة مسجلة', 'Recorded card payment'),
                          ),
                        ),
                    ],
                    onChanged: (v) => update(() => method = v ?? 'cash'),
                  ),
                  if (deliveredProduct && event == 'refund') ...[
                    TextField(
                      controller: reason,
                      maxLength: 500,
                      decoration: InputDecoration(
                        labelText: tr(
                          'سبب الاسترداد (5 أحرف على الأقل)',
                          'Refund reason (at least 5 characters)',
                        ),
                      ),
                    ),
                    CheckboxListTile(
                      value: restock,
                      onChanged: (value) =>
                          update(() => restock = value ?? false),
                      title: Text(
                        tr(
                          'إعادة المنتجات إلى مخزون الفرع',
                          'Return products to branch stock',
                        ),
                      ),
                      subtitle: Text(
                        tr(
                          'فعّلها فقط إذا تم فحص المنتجات وأصبحت صالحة للبيع.',
                          'Select only after checking the returned products are resalable.',
                        ),
                      ),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ],
                  Text(
                    tr(
                      deliveredProduct && event == 'refund'
                          ? 'الاسترداد النقدي الكامل فقط. استرداد البطاقة يحتاج تأكيد مزود الدفع.'
                          : 'المبلغ من الفاتورة على الخادم. لا يُنفّذ دفع حقيقي.',
                      deliveredProduct && event == 'refund'
                          ? 'Full cash refund only. Card refunds require provider confirmation.'
                          : 'The server supplies the invoice amount. No real payment is processed.',
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: Text(tr('إلغاء', 'Cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: Text(tr('تسجيل مرة واحدة', 'Record once')),
                ),
              ],
            );
          },
        ),
      );
      final refundReason = reason.text.trim();
      reason.dispose();
      if (ok == true) {
        await run(() async {
          final selected = options.firstWhere(
            (i) => i['invoice_id'] == invoice,
          );
          final deliveredProduct = isProductFulfillmentRefund(selected, event);
          final dynamic result = deliveredProduct && event == 'refund'
              ? await widget.client.rpc(
                  'refund_product_fulfillment',
                  params: {
                    'p_request': request,
                    'p_shift': shift['shift_id'],
                    'p_order': selected['order_id'],
                    'p_restock': restock,
                    'p_reason': refundReason,
                  },
                )
              : await widget.client.rpc(
                  'record_shift_payment',
                  params: {
                    'p_request': request,
                    'p_shift': shift['shift_id'],
                    'p_invoice': invoice,
                    'p_event': event,
                    'p_method': method,
                  },
                );
          final paymentId = result is Map ? result['payment_id'] : result;
          await autoPrintCommittedPayment(widget.client, paymentId.toString());
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'تعذر تحميل الفواتير المصرح بها.',
                'Could not load invoices available to this cashier.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> movement(Map<String, dynamic> shift) async {
    String type = 'expense';
    final amount = TextEditingController(), reason = TextEditingController();
    final request = newOrderRequestId();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: Text(tr('حركة نقدية موثقة', 'Recorded cash movement')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: type,
                items: [
                  DropdownMenuItem(
                    value: 'expense',
                    child: Text(tr('مصروف', 'Expense')),
                  ),
                  DropdownMenuItem(
                    value: 'withdrawal',
                    child: Text(tr('سحب', 'Withdrawal')),
                  ),
                  DropdownMenuItem(
                    value: 'deposit',
                    child: Text(tr('إيداع', 'Deposit')),
                  ),
                ],
                onChanged: (v) => update(() => type = v!),
              ),
              TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: tr('المبلغ EGP', 'Amount EGP'),
                ),
              ),
              TextField(
                controller: reason,
                maxLength: 500,
                decoration: InputDecoration(labelText: tr('السبب', 'Reason')),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('حفظ الحركة', 'Save movement')),
            ),
          ],
        ),
      ),
    );
    final value = double.tryParse(amount.text), note = reason.text;
    amount.dispose();
    reason.dispose();
    if (ok == true) {
      await run(() async {
        await widget.client.rpc(
          'record_shift_movement',
          params: {
            'p_request': request,
            'p_shift': shift['shift_id'],
            'p_type': type,
            'p_amount': value,
            'p_reason': note,
          },
        );
      });
    }
  }

  Future<void> close(Map<String, dynamic> shift) async {
    Map<String, dynamic> totals;
    try {
      totals = Map<String, dynamic>.from(
        await widget.client.rpc(
          'cashier_shift_totals',
          params: {'p_shift': shift['shift_id']},
        ),
      );
      final expected = totals['expected_cash'];
      if (expected is! num || !expected.isFinite || expected < 0) {
        throw const FormatException('Invalid shift totals');
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'تعذر تحميل مطابقة الوردية من الخادم؛ لم يُغلق الصندوق.',
                'Could not load server shift reconciliation; the till was not closed.',
              ),
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    final amount = TextEditingController(), reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          tr('إغلاق الوردية للمراجعة', 'Submit shift close for review'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(
              cashierShiftClosePreview(totals, Localizations.localeOf(context)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: amount,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'\d*\.?\d{0,2}')),
              ],
              decoration: InputDecoration(
                labelText: tr('النقدية الفعلية EGP', 'Counted cash EGP'),
              ),
            ),
            TextField(
              controller: reason,
              maxLength: 1000,
              decoration: InputDecoration(
                labelText: tr(
                  'تفسير العجز أو الزيادة',
                  'Explain any cash difference',
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () {
              final validationError = cashierShiftCloseInputError(
                actualText: amount.text,
                expectedValue: totals['expected_cash'],
                reason: reason.text,
                locale: Localizations.localeOf(context),
              );
              if (validationError != null) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(validationError)));
                return;
              }
              Navigator.pop(c, true);
            },
            child: Text(
              tr('إغلاق وإرسال للاعتماد', 'Seal and submit for approval'),
            ),
          ),
        ],
      ),
    );
    final actual = double.tryParse(amount.text), note = reason.text;
    amount.dispose();
    reason.dispose();
    if (ok == true) {
      await run(() async {
        await widget.client.rpc(
          'close_cashier_shift',
          params: {
            'p_shift': shift['shift_id'],
            'p_actual': actual,
            'p_reason': note,
          },
        );
      });
    }
  }

  Route<void> registrationRoute(String branchId, {String priority = 'normal'}) {
    final handoff = SharedOfflineWalkInHandoffStore(widget.client, branchId);
    // Resolve the navigator while the cashier screen is active. Do not retain a
    // BuildContext owned by the registration route across its async handoff.
    final navigator = Navigator.of(context);
    final handoffReplacement = SafeRouteReplacement();
    return MaterialPageRoute<void>(
      builder: (_) => OfflineCustomerRegistrationScreen(
        client: widget.client,
        branchId: branchId,
        role: widget.role,
        onStageReceiveWork: handoff.stage,
        onDiscardReceiveWork: handoff.discardSource,
        intakePriority: priority,
        onReceiveWork: (registrationRequest) {
          handoffReplacement.replaceOnce(
            navigator,
            walkInRoute(
              branchId,
              registrationRequest: registrationRequest,
              priority: priority,
            ),
          );
        },
      ),
    );
  }

  Route<void> walkInRoute(
    String branchId, {
    String? registrationRequest,
    String priority = 'normal',
  }) {
    // The navigator belongs to the still-mounted cashier route, so callbacks
    // remain safe when the walk-in route is being removed/replaced.
    final navigator = Navigator.of(context);
    final resumeReplacement = SafeRouteReplacement();
    var ledgerOpened = false;
    return MaterialPageRoute<void>(
      builder: (_) => OfflineWalkInScreen(
        client: widget.client,
        role: widget.role,
        priority: priority,
        initialRegistrationRequestId: registrationRequest,
        handoff: SharedOfflineWalkInHandoffStore(widget.client, branchId),
        onResumeRegistration: () {
          resumeReplacement.replaceOnce(navigator, registrationRoute(branchId));
        },
        onOpenCashierLedger: () {
          if (ledgerOpened || !navigator.mounted) return;
          ledgerOpened = true;
          navigator.pop();
          load();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visibleShifts = cashierShiftsForBranch(shifts, branch);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tr('ورديات الكاشير والمدفوعات', 'Cashier shifts and payments'),
        ),
        actions: [
          IconButton(
            tooltip: Localizations.localeOf(context).languageCode == 'ar'
                ? 'تسجيل عميل بدون تطبيق'
                : 'Register customer without the app',
            onPressed: loading || busy || branch == null
                ? null
                : () => Navigator.of(context).push(registrationRoute(branch!)),
            icon: const Icon(Icons.person_add_alt_1),
          ),
          IconButton(
            tooltip: Localizations.localeOf(context).languageCode == 'ar'
                ? 'استقبال خدمة مباشرة'
                : 'Walk-in reception',
            onPressed: loading || busy || branch == null
                ? null
                : () => Navigator.of(context).push(walkInRoute(branch!)),
            icon: const Icon(Icons.local_car_wash_outlined),
          ),
          IconButton(onPressed: load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (error != null) Text(error!),
                if (busy) const LinearProgressIndicator(),
                if (AppConfig.multiBranchEnabled && branches.isNotEmpty)
                  DropdownButtonFormField<String>(
                    key: ValueKey(branch),
                    isExpanded: true,
                    initialValue: branch,
                    items: branches
                        .map(
                          (b) => DropdownMenuItem(
                            value: b['branch_id'] as String,
                            child: Text(
                              branchName(b, context),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      setState(() {
                        branch = v;
                        shifts = [];
                        invoices = [];
                        error = null;
                        loading = true;
                        opening.text = '0';
                        openRequest = newOrderRequestId();
                      });
                      load();
                    },
                  ),
                TextField(
                  controller: opening,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: tr('النقدية الافتتاحية EGP', 'Opening cash EGP'),
                  ),
                ),
                FilledButton(
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          await widget.client.rpc(
                            'open_cashier_shift',
                            params: {
                              'p_request': openRequest,
                              'p_branch': branch,
                              'p_opening': double.tryParse(opening.text),
                            },
                          );
                        }),
                  child: Text(
                    tr(
                      'فتح ورديتي في هذا الفرع',
                      'Open my shift at this branch',
                    ),
                  ),
                ),
                ...visibleShifts.map(
                  (s) => Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${s['opened_at']} · ${cashierShiftStatusLabel('${s['status']}', Localizations.localeOf(context))}',
                          ),
                          if (s['difference'] != null)
                            Text(
                              tr(
                                'العجز أو الزيادة: ${s['difference']} EGP',
                                'Cash difference: ${s['difference']} EGP',
                              ),
                              style: TextStyle(
                                color: (s['difference'] as num).abs() >= 100
                                    ? Colors.red
                                    : null,
                              ),
                            ),
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton(
                                onPressed: () => inspect(s),
                                child: Text(tr('الملخص', 'Summary')),
                              ),
                              TextButton(
                                onPressed: () => report(s),
                                child: Text(tr('تقرير PDF', 'PDF report')),
                              ),
                              if (s['status'] == 'open') ...[
                                TextButton(
                                  onPressed: busy ? null : () => payment(s),
                                  child: Text(
                                    tr('تحصيل / استرداد', 'Collect / refund'),
                                  ),
                                ),
                                TextButton(
                                  onPressed: busy ? null : () => movement(s),
                                  child: Text(
                                    tr('حركة نقدية', 'Cash movement'),
                                  ),
                                ),
                                TextButton(
                                  onPressed: busy ? null : () => close(s),
                                  child: Text(
                                    tr('إغلاق الوردية', 'Close shift'),
                                  ),
                                ),
                              ],
                              if (s['status'] == 'awaiting_approval' &&
                                  widget.role == 'owner')
                                FilledButton(
                                  onPressed: busy
                                      ? null
                                      : () => run(() async {
                                          await widget.client.rpc(
                                            'approve_cashier_shift',
                                            params: {'p_shift': s['shift_id']},
                                          );
                                        }),
                                  child: Text(
                                    tr('اعتماد المالك', 'Owner approval'),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (widget.role == 'owner') ...[
                  const Divider(),
                  Text(tr('تفويض صلاحية الكاشير', 'Cashier access delegation')),
                  ...staff.map(
                    (s) => SwitchListTile(
                      title: Text(s['full_name']),
                      value:
                          s['permissions'] is Map &&
                          (s['permissions'] as Map)['cashier'] == true,
                      onChanged: busy
                          ? null
                          : (v) => run(() async {
                              await widget.client.rpc(
                                'set_cashier_permission',
                                params: {
                                  'p_user': s['user_id'],
                                  'p_enabled': v,
                                },
                              );
                            }),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
