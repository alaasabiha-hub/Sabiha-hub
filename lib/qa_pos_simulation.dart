import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'invoices.dart' show buildInvoicePdf;
import 'qa_tax_scenarios.dart';
import 'qa_pos_tender_math.dart';
import 'workflow.dart' show newOrderRequestId;

const qaSimulationBranchId = 'cdfebc95-f914-46a7-af66-25feb5e472ee';

/// Rehydrates a historical QA row into the same document shape used at
/// checkout. Keep this independent of the currently selected cart so the
/// history menu can always reprint the row the user chose.
Map<String, dynamic> qaReceiptFromHistoryRow(Map<String, dynamic> row) {
  final snapshot = Map<String, dynamic>.from(row['snapshot'] as Map);
  if (row['test_customer'] is Map) {
    snapshot['test_customer'] = Map<String, dynamic>.from(
      row['test_customer'] as Map,
    );
  }
  return snapshot;
}

class QaPosSimulationScreen extends StatefulWidget {
  const QaPosSimulationScreen({super.key, required this.client});
  final SupabaseClient client;

  @override
  State<QaPosSimulationScreen> createState() => _QaPosSimulationScreenState();
}

class _QaPosSimulationScreenState extends State<QaPosSimulationScreen> {
  final discount = TextEditingController(text: '0');
  final cashTender = TextEditingController();
  final cardTender = TextEditingController();
  final cardReference = TextEditingController();
  final testCustomerName = TextEditingController(text: 'عميل QA تجريبي');
  final testCustomerLookup = TextEditingController(text: 'QA-TEST-0001');
  final GlobalKey _discountFieldKey = GlobalKey();
  final GlobalKey _customerPanelKey = GlobalKey();
  final ExpansibleController _customerPanelController = ExpansibleController();
  Map<String, dynamic>? contextData, report, selectedReceipt;
  final List<Map<String, dynamic>> cart = [];
  List<Map<String, dynamic>> testCustomers = [];
  String? selectedTestCustomerId;
  String catalogType = 'all';
  String taxPreviewMode = 'exclusive';
  String taxPreviewRegistrationScenario = 'not_registered';
  // No statutory rate is preselected. This panel is an optional preview only.
  num taxPreviewRate = 0;
  String? loyaltyNotice;
  String? simulationId, error, notice;
  int version = 0;
  bool loading = true, busy = false;

  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String arabic, String english) => ar ? arabic : english;
  List<Map<String, dynamic>> get catalog =>
      List<Map<String, dynamic>>.from(contextData?['catalog'] ?? const []);
  List<Map<String, dynamic>> get workers =>
      List<Map<String, dynamic>>.from(contextData?['workers'] ?? const []);
  num number(dynamic value) => num.tryParse('$value') ?? 0;
  num priceFor(Map<String, dynamic> line) {
    final item = catalog.firstWhere(
      (row) => row['item_id'] == line['item_id'],
      orElse: () => const {},
    );
    if (item['item_type'] == 'service') {
      return number(
        item[line['vehicle_class_code'] == 'suv' ? 'suv_price' : 'sedan_price'],
      );
    }
    return number(item['price']);
  }

  num get subtotal => cart.fold<num>(
    0,
    (sum, row) => sum + priceFor(row) * number(row['quantity']),
  );
  num get discountAmount =>
      (subtotal * number(discount.text)).roundToDouble() / 100;
  num get total => math.max(0, subtotal - discountAmount);
  num get previewTaxBase => math.max(0, total);
  QaTaxScenarioPreview get taxScenarioPreview => calculateQaTaxScenarioPreview(
    registeredScenario: taxPreviewRegistrationScenario == 'registered',
    priceMode: taxPreviewMode,
    amountAfterDiscount: previewTaxBase,
    exampleRatePercent: taxPreviewRate,
  );
  num get previewTax => taxScenarioPreview.taxAmount;
  num get previewTaxBeforeTax => taxScenarioPreview.taxableBase;
  num get previewTotal => taxScenarioPreview.total;

  @override
  void initState() {
    super.initState();
    unawaited(refresh());
    discount.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    discount.dispose();
    _customerPanelController.dispose();
    cashTender.dispose();
    cardTender.dispose();
    cardReference.dispose();
    testCustomerName.dispose();
    testCustomerLookup.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (!mounted) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final values = await Future.wait([
        widget.client.rpc(
          'get_qa_pos_simulation_context',
          params: {'p_branch': qaSimulationBranchId},
        ),
        widget.client.rpc(
          'get_qa_pos_simulation_report',
          params: {'p_branch': qaSimulationBranchId},
        ),
        widget.client.rpc(
          'get_qa_pos_simulation_customers',
          params: {'p_branch': qaSimulationBranchId},
        ),
      ]);
      if (!mounted) return;
      setState(() {
        contextData = Map<String, dynamic>.from(values[0] as Map);
        report = Map<String, dynamic>.from(values[1] as Map);
        testCustomers = List<Map<String, dynamic>>.from(
          (values[2] as Map)['customers'] ?? const [],
        );
      });
    } catch (e) {
      if (mounted) setState(() => error = safeError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String safeError(Object e) {
    final raw = '$e';
    if (raw.contains('QA simulation branch only')) {
      return t('هذه الشاشة متاحة في بيئة QA فقط.', 'This screen is QA-only.');
    }
    if (raw.contains('not registered')) {
      return t(
        'تغير إقرار حالة QA؛ أوقف النظام مسار المحاكاة لحماية الإعدادات.',
        'The QA status changed; simulation stopped to protect the configuration.',
      );
    }
    if (raw.contains('owner') || raw.contains('42501')) {
      return t(
        'يلزم دخول المالك المصرح به.',
        'An authorized owner session is required.',
      );
    }
    return t(
      'تعذر إكمال المحاكاة. احتُفظ بالطلب الحالي؛ تحقق من الاتصال ثم أعد المحاولة.',
      'Simulation failed. Your current order is preserved; check the connection and retry.',
    );
  }

  Future<void> createTestCustomer() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      loyaltyNotice = null;
    });
    try {
      final result = Map<String, dynamic>.from(
        await widget.client.rpc(
          'create_qa_pos_simulation_customer',
          params: {
            'p_request': newOrderRequestId(),
            'p_branch': qaSimulationBranchId,
            'p_full_name': testCustomerName.text.trim(),
            'p_test_lookup': testCustomerLookup.text.trim().toUpperCase(),
          },
        ) as Map,
      );
      if (!mounted) return;
      selectedTestCustomerId = result['customer_id'] as String;
      loyaltyNotice = t(
        'أُنشئ ملف عميل اختباري ${result['test_lookup']} فقط. لا يوجد رقم هاتف حقيقي أو تحقق هوية، والاستبدال محظور.',
        'Created QA test profile ${result['test_lookup']} only. No real phone or identity verification; redemption is blocked.',
      );
      await refresh();
    } catch (e) {
      if (mounted) setState(() => error = safeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> linkTestCustomer() async {
    final customerId = selectedTestCustomerId;
    if (busy || customerId == null) return;
    final id = simulationId ?? newOrderRequestId();
    setState(() {
      busy = true;
      error = null;
      loyaltyNotice = null;
    });
    try {
      final result = Map<String, dynamic>.from(
        await widget.client.rpc(
          'link_qa_pos_simulation_customer',
          params: {
            'p_request': newOrderRequestId(),
            'p_branch': qaSimulationBranchId,
            'p_simulation': id,
            'p_customer': customerId,
          },
        ) as Map,
      );
      if (!mounted) return;
      setState(() {
        simulationId = id;
        selectedTestCustomerId = result['customer_id'] as String;
        loyaltyNotice = t(
          'رُبط الملف التجريبي بالطلب. الهوية غير متحققة؛ كسب النقاط تجريبي والاستبدال محظور.',
          'QA profile linked to this order. Identity is unverified; points are simulated and redemption is blocked.',
        );
      });
      await refreshReportOnly();
    } catch (e) {
      if (mounted) setState(() => error = safeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> attemptTestRedemption() async {
    final customerId = selectedTestCustomerId;
    if (busy || customerId == null) return;
    setState(() {
      busy = true;
      loyaltyNotice = null;
    });
    try {
      await widget.client.rpc(
        'attempt_qa_pos_simulation_redemption',
        params: {
          'p_branch': qaSimulationBranchId,
          'p_customer': customerId,
          'p_points': 1,
        },
      );
      if (mounted) {
        setState(
          () => error = t(
            'أوقف الخادم محاولة الاستبدال وفق سياسة المحاكاة.',
            'The server blocked redemption under the simulation policy.',
          ),
        );
      }
    } catch (e) {
      final raw = '$e';
      if (mounted) {
        setState(
          () => loyaltyNotice =
              raw.contains('QA_REDEMPTION_BLOCKED_UNVERIFIED_IDENTITY')
              ? t(
                  'اختبار ناجح: رُفض استبدال النقاط لأن هوية ملف QA غير متحققة.',
                  'Guard passed: redemption was denied because the QA profile identity is unverified.',
                )
              : t(
                  'اختبار ناجح: لا يُسمح باستبدال النقاط في سجل المحاكاة.',
                  'Guard passed: redemption is not allowed in the simulation ledger.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> voidPaidSimulation(Map<String, dynamic> row) async {
    if (busy) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('إلغاء بيع QA التجريبي؟', 'Void this QA simulation?')),
        content: Text(
          t(
            'سيُسجل عكس للمخزون التجريبي والعمولات والنقاط؛ لا يتغير أي دفتر حقيقي.',
            'Simulation-only reversals will be recorded for stock, commissions and points; no real ledger changes.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('رجوع', 'Back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('تأكيد الإلغاء', 'Confirm void')),
          ),
        ],
      ),
    );
    if (approved != true) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = Map<String, dynamic>.from(
        await widget.client.rpc(
          'void_qa_pos_simulation',
          params: {
            'p_request': newOrderRequestId(),
            'p_branch': qaSimulationBranchId,
            'p_simulation': row['simulation_id'],
            'p_expected_version': row['version'],
          },
        ) as Map,
      );
      if (mounted) {
        setState(() {
          notice = t(
            'أُلغي ${result['invoice_number']} تجريبيًا، وسُجلت عكوسات المخزون والعمولات والنقاط.',
            '${result['invoice_number']} was voided in simulation; stock, commission and points reversals were recorded.',
          );
          selectedReceipt = result;
          cart.clear();
          simulationId = null;
          version = 0;
        });
      }
      await refresh();
    } catch (e) {
      if (mounted) setState(() => error = safeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void addItem(Map<String, dynamic> item, {String? vehicleClass}) {
    if (busy || hasRecordedPayment) return;
    final service = item['item_type'] == 'service';
    if (service && vehicleClass == null) return;
    setState(() {
      cart.add({
        'item_id': item['item_id'],
        'quantity': 1,
        'vehicle_class_code': service ? vehicleClass : null,
        'worker_ids': service && workers.isNotEmpty
            ? [workers[cart.length % workers.length]['worker_id']]
            : <String>[],
      });
      simulationId ??= newOrderRequestId();
      selectedReceipt = null;
      notice = null;
    });
  }

  Map<String, dynamic> itemFor(Map<String, dynamic> line) => catalog.firstWhere(
    (item) => item['item_id'] == line['item_id'],
    orElse: () => const {},
  );

  List<Map<String, dynamic>> payloadLines() => cart
      .map(
        (line) => {
          'item_id': line['item_id'],
          'quantity': line['quantity'],
          'vehicle_class_code': line['vehicle_class_code'],
          'worker_ids': line['worker_ids'],
        },
      )
      .toList(growable: false);

  Future<Map<String, dynamic>> command(
    String action, {
    bool includeCart = false,
  }) async {
    final id = simulationId ?? newOrderRequestId();
    simulationId = id;
    final response = await widget.client.rpc(
      'save_qa_pos_simulation',
      params: {
        'p_request': newOrderRequestId(),
        'p_simulation': id,
        'p_expected_version': version,
        'p_branch': qaSimulationBranchId,
        'p_action': action,
        'p_items': includeCart ? payloadLines() : null,
        'p_discount_percent': includeCart ? number(discount.text) : 0,
      },
    );
    return Map<String, dynamic>.from(response as Map);
  }

  Future<void> saveDraft() async {
    if (cart.isEmpty || busy) return;
    if (number(discount.text) < 0 || number(discount.text) > 100) {
      setState(
        () => error = t(
          'الخصم يجب أن يكون بين 0 و100٪.',
          'Discount must be between 0 and 100%.',
        ),
      );
      return;
    }
    if (selectedReceipt?['state'] == 'paid_simulated') {
      setState(
        () => error = t(
          'لا يمكن تعديل طلب مدفوع تجريبيًا؛ ابدأ طلبًا جديدًا.',
          'A simulated paid order cannot be edited. Start a new order.',
        ),
      );
      return;
    }
    if (hasRecordedPayment) {
      setState(
        () => error = t(
          'لا يمكن تعديل طلب بعد تسجيل دفعة تجريبية.',
          'An order cannot be edited after a simulated payment is recorded.',
        ),
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final result = await command('save', includeCart: true);
      if (!mounted) return;
      setState(() {
        version = result['version'] as int;
        selectedReceipt = result;
        notice = t(
          'حُفظ طلب المحاكاة ${result['invoice_number']} — لا توجد فاتورة أو دفعة حقيقية.',
          'Simulation draft ${result['invoice_number']} saved — no real invoice or payment was created.',
        );
      });
      await refreshReportOnly();
    } catch (e) {
      if (mounted) setState(() => error = safeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openSimulatedPayment() async {
    if (busy || cart.isEmpty) return;
    final receipt = selectedReceipt;
    final due = receipt == null
        ? total
        : number(receipt['amount_outstanding'] ?? receipt['total']);
    var method = 'cash';
    QaPosTenderPreview preview() => QaPosTenderPreview(
      cashTendered: method == 'card' ? 0 : number(cashTender.text),
      cardAmount: method == 'cash' ? 0 : number(cardTender.text),
      balanceDue: due,
    );
    cashTender.text = due.toStringAsFixed(2);
    cardTender.text = due.toStringAsFixed(2);
    cardReference.clear();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refreshDialog) => AlertDialog(
          title: Text(t('الدفع التجريبي', 'QA simulated payment')),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _moneyRow(t('الإجمالي', 'Total'), total),
                  _moneyRow(
                    t('الخصم', 'Discount'),
                    receipt == null
                        ? discountAmount
                        : number(receipt['discount']),
                  ),
                  _moneyRow(
                    t('المدفوع سابقًا', 'Previously paid'),
                    receipt == null ? 0 : number(receipt['paid_amount']),
                  ),
                  _moneyRow(t('المتبقي', 'Balance due'), due),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(
                        value: 'cash',
                        label: Text(t('نقدي', 'Cash')),
                      ),
                      ButtonSegment(
                        value: 'card',
                        label: Text(t('بطاقة يدوية', 'Manual card')),
                      ),
                      ButtonSegment(
                        value: 'split',
                        label: Text(t('مختلط', 'Split')),
                      ),
                    ],
                    selected: {method},
                    onSelectionChanged: (value) {
                      refreshDialog(() {
                        method = value.first;
                        cashTender.text = method == 'cash'
                            ? due.toStringAsFixed(2)
                            : method == 'split'
                            ? (due / 2).toStringAsFixed(2)
                            : '0';
                        cardTender.text = method == 'card' || method == 'split'
                            ? (method == 'split'
                                  ? (due / 2).toStringAsFixed(2)
                                  : due.toStringAsFixed(2))
                            : '0';
                      });
                    },
                  ),
                  if (method != 'card')
                    TextField(
                      key: const ValueKey('qa_cash_tendered'),
                      controller: cashTender,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: t(
                          'النقد المستلم',
                          'Cash received (tendered)',
                        ),
                      ),
                      onChanged: (_) => refreshDialog(() {}),
                    ),
                  if (method != 'cash') ...[
                    TextField(
                      key: const ValueKey('qa_card_amount'),
                      controller: cardTender,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: t(
                          'مبلغ البطاقة التجريبي',
                          'Simulated card amount',
                        ),
                      ),
                      onChanged: (_) => refreshDialog(() {}),
                    ),
                    TextField(
                      key: const ValueKey('qa_card_reference'),
                      controller: cardReference,
                      maxLength: 80,
                      decoration: InputDecoration(
                        labelText: t('مرجع اختياري', 'Optional reference'),
                      ),
                    ),
                  ],
                  _moneyRow(
                    t('نقد مطبق على الرصيد', 'Cash applied'),
                    preview().cashApplied,
                  ),
                  _moneyRow(
                    t('الباقي النقدي المتوقع', 'Estimated cash change'),
                    preview().change,
                  ),
                  _moneyRow(
                    t('الرصيد بعد هذه الحركة', 'Balance after this tender'),
                    preview().remaining,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    t(
                      'لا تُرسل بيانات البطاقة ولا يتم الاتصال بمزود دفع. يسجل QA حركة محاكاة فقط.',
                      'No card details are collected and no payment provider is called. QA records a simulation only.',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              key: const ValueKey('qa_complete_sale'),
              onPressed: () => Navigator.pop(dialogContext, {
                'method': method,
                'cash': cashTender.text.trim(),
                'card': cardTender.text.trim(),
                'reference': cardReference.text.trim(),
              }),
              child: Text(t('تسجيل الدفع التجريبي', 'Complete simulated sale')),
            ),
          ],
        ),
      ),
    );
    if (values == null || !mounted) return;
    final cash = number(values['cash']);
    final card = number(values['card']);
    final quote = QaPosTenderPreview(
      cashTendered: method == 'card' ? 0 : cash,
      cardAmount: method == 'cash' ? 0 : card,
      balanceDue: due,
    );
    if (!quote.valid) {
      setState(
        () => error = t(
          'راجع مبالغ النقد والبطاقة والمتبقي.',
          'Check cash, card, and balance amounts.',
        ),
      );
      return;
    }
    await recordSimulatedPayment(
      cash: method == 'card' ? 0 : cash,
      card: method == 'cash' ? 0 : card,
      reference: values['reference'] ?? '',
    );
  }

  Future<void> recordSimulatedPayment({
    required num cash,
    required num card,
    required String reference,
  }) async {
    if (busy) return;
    if (version == 0) {
      await saveDraft();
      if (!mounted || version == 0 || error != null) return;
    }
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final result = Map<String, dynamic>.from(
        await widget.client.rpc(
          'record_qa_pos_simulation_payment',
          params: {
            'p_request': newOrderRequestId(),
            'p_simulation': simulationId,
            'p_expected_version': version,
            'p_branch': qaSimulationBranchId,
            'p_cash_tendered': cash,
            'p_card_amount': card,
            'p_card_reference': reference.isEmpty ? null : reference,
          },
        ) as Map,
      );
      if (!mounted) return;
      setState(() {
        version = result['version'] as int;
        final customer = testCustomers
            .where((c) => c['customer_id'] == selectedTestCustomerId)
            .toList();
        selectedReceipt = {
          ...result,
          if (customer.isNotEmpty) 'test_customer': customer.first,
        };
        notice = result['payment_status'] == 'sandbox_succeeded'
            ? t(
                'اكتملت المحاكاة ${result['invoice_number']} — لا يوجد تحصيل حقيقي.',
                'Simulation ${result['invoice_number']} completed — no real payment was taken.',
              )
            : t(
                'سُجل دفع جزئي تجريبي، والمتبقي ${number(result['amount_outstanding']).toStringAsFixed(2)} EGP.',
                'Partial simulated payment recorded; ${number(result['amount_outstanding']).toStringAsFixed(2)} EGP remains.',
              );
      });
      await refreshReportOnly();
    } catch (e) {
      if (mounted) setState(() => error = safeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refreshReportOnly() async {
    final value = await widget.client.rpc(
      'get_qa_pos_simulation_report',
      params: {'p_branch': qaSimulationBranchId},
    );
    if (mounted) {
      setState(() => report = Map<String, dynamic>.from(value as Map));
    }
  }

  Future<void> openSimulation(Map<String, dynamic> row) async {
    final snapshot = Map<String, dynamic>.from(row['snapshot'] as Map);
    final lines = List<Map<String, dynamic>>.from(
      snapshot['lines'] ?? const [],
    );
    setState(() {
      simulationId = row['simulation_id'] as String;
      version = row['version'] is int ? row['version'] as int : 0;
      selectedReceipt = {
        ...snapshot,
        if (row['test_customer'] is Map) 'test_customer': row['test_customer'],
      };
      selectedTestCustomerId =
          (row['test_customer'] as Map?)?['customer_id'] as String?;
      cart
        ..clear()
        ..addAll(
          lines.map(
            (line) => {
              'item_id': line['item_id'],
              'quantity': line['quantity'],
              'vehicle_class_code': line['vehicle_class_code'],
              'worker_ids': List<String>.from(line['worker_ids'] ?? const []),
            },
          ),
        );
      discount.text = subtotal == 0
          ? '0'
          : ((number(row['discount']) / number(row['subtotal'])) * 100)
                .toStringAsFixed(2);
    });
  }

  void newOrder() {
    setState(() {
      simulationId = newOrderRequestId();
      version = 0;
      cart.clear();
      discount.text = '0';
      selectedReceipt = null;
      notice = null;
      error = null;
    });
  }

  Future<Map<String, dynamic>> documentFor(Map<String, dynamic> receipt) async {
    final font = await rootBundle.load('assets/NotoNaskhArabic-Regular.ttf');
    final logo = await rootBundle.load('assets/sabiha_brand_approved.png');
    final rawPaymentMethod = receipt['payment_method'];
    final linkedCustomer = receipt['test_customer'] is Map
        ? Map<String, dynamic>.from(receipt['test_customer'] as Map)
        : null;
    final loyaltyRow = linkedCustomer == null
        ? null
        : List<Map<String, dynamic>>.from(report?['loyalty'] ?? const [])
              .where(
                (row) => row['customer_id'] == linkedCustomer['customer_id'],
              )
              .firstOrNull;
    // The QA database trigger records one point per EGP 10 paid. Only show
    // this estimate for a confirmed simulated-paid receipt with a linked QA
    // profile; voided/open receipts do not earn points.
    final earnedPoints =
        linkedCustomer == null ||
            receipt['state'] != 'paid_simulated' ||
            receipt['payment_status'] != 'sandbox_succeeded'
        ? 0
        : math.max(0, (number(receipt['total']) / 10).floor());
    final actorName =
        widget.client.auth.currentUser?.userMetadata?['full_name'];
    final paymentMethod =
        rawPaymentMethod == null ||
            rawPaymentMethod == '' ||
            rawPaymentMethod == 'not_recorded'
        ? (receipt['payment_status'] == 'sandbox_succeeded'
              ? 'cash_simulated'
              : 'not_recorded')
        : rawPaymentMethod;
    final snapshot = <String, dynamic>{
      ...receipt,
      'payment_method': paymentMethod,
      'document_kind': 'commercial_sales_receipt',
      'qa_simulation': true,
      'tax_status': 'not_charged_owner_attested_not_registered',
      if (earnedPoints > 0)
        'loyalty_earning': {
          'points_earned': earnedPoints,
          if (loyaltyRow?['points_balance'] is num)
            'balance_after': loyaltyRow!['points_balance'],
        },
      if (actorName is String && actorName.trim().isNotEmpty)
        'cashier_name': actorName.trim()
      else
        'cashier_name': ar ? 'مشغل اختبار QA' : 'QA test operator',
    };
    return {
      'invoice_number': receipt['invoice_number'],
      'document_token': receipt['document_token'] ?? receipt['simulation_id'],
      'issued_at': receipt['issued_at'] ?? receipt['simulated_paid_at'],
      'payment_status': receipt['payment_status'] ?? 'unpaid',
      'payment_method': paymentMethod,
      'paid_amount': receipt['paid_amount'] ?? 0,
      'amount_outstanding': receipt['amount_outstanding'] ?? receipt['total'],
      'qa_simulation': true,
      if (receipt['test_customer'] is Map)
        'test_customer': receipt['test_customer'],
      'snapshot': snapshot,
      'fonts': font.buffer.asUint8List(),
      'logo': logo.buffer.asUint8List(),
    };
  }

  Future<void> exportPdf(
    String paper, {
    required bool print,
    Map<String, dynamic>? receiptOverride,
  }) async {
    final receipt = receiptOverride ?? selectedReceipt;
    if (receipt == null || number(receipt['paid_amount']) <= 0) {
      setState(
        () => error = t(
          'سجّل دفعة تجريبية أولًا لإصدار إيصال الدفع.',
          'Record a simulated payment before issuing a payment receipt.',
        ),
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final doc = await documentFor(receipt);
      final bytes = await buildInvoicePdf(
        doc,
        doc['fonts'] as Uint8List,
        doc['logo'] as Uint8List,
        paper: paper,
        arabic: ar,
      );
      if (print) {
        await Printing.layoutPdf(
          name: '${receipt['invoice_number']}-QA-SIM',
          onLayout: (_) async => bytes,
        );
      } else {
        await FilePicker.saveFile(
          dialogTitle: t('حفظ إيصال QA التجريبي', 'Save QA simulation receipt'),
          fileName: '${receipt['invoice_number']}-QA-SIM-$paper.pdf',
          bytes: bytes,
          mimeType: 'application/pdf',
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = safeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: const Color(0xff071a36),
      foregroundColor: Colors.white,
      title: Text(t('محاكاة الكاشير في QA', 'QA cashier simulation')),
      actions: [
        IconButton(
          tooltip: t('تحديث البيانات', 'Refresh data'),
          onPressed: busy ? null : refresh,
          icon: const Icon(Icons.refresh, size: 20),
        ),
      ],
    ),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : error != null && contextData == null
        ? Center(child: Text(error!))
        : LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1050;
              if (wide) {
                return Column(
                  children: [
                    qaBanner(),
                    if (error != null) _message(error!, isError: true),
                    if (notice != null) _message(notice!),
                    if (busy) const LinearProgressIndicator(minHeight: 2),
                    Expanded(
                      child: Directionality(
                        textDirection: TextDirection.ltr,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              flex: 5,
                              child: Directionality(
                                textDirection: Directionality.of(context),
                                child: _ticketPanel(scroll: true),
                              ),
                            ),
                            const VerticalDivider(width: 1),
                            Expanded(
                              flex: 6,
                              child: Directionality(
                                textDirection: Directionality.of(context),
                                child: _catalogPanel(scroll: true),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                      title: Text(
                        t(
                          'الطلبات والتقارير التجريبية',
                          'QA orders and reports',
                        ),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      children: [_historyAndReports()],
                    ),
                  ],
                );
              }
              return RefreshIndicator(
                onRefresh: refresh,
                child: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    qaBanner(),
                    if (error != null) _message(error!, isError: true),
                    if (notice != null) _message(notice!),
                    if (busy) const LinearProgressIndicator(minHeight: 2),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: busy ? null : newOrder,
                            icon: const Icon(Icons.add, size: 18),
                            label: Text(
                              t('طلب Walk-in جديد', 'New Walk-in order'),
                            ),
                          ),
                        ),
                      ],
                    ),
                    _catalogPanel(scroll: false),
                    _ticketPanel(scroll: false),
                    _historyAndReports(),
                  ],
                ),
              );
            },
          ),
  );

  Widget _catalogPanel({required bool scroll}) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                t('الخدمات والمنتجات', 'Services and products'),
                style: _heading,
              ),
            ),
            IconButton(
              tooltip: t('تحديث القائمة', 'Refresh catalogue'),
              onPressed: busy ? null : refresh,
              icon: const Icon(Icons.refresh, size: 18),
            ),
          ],
        ),
        Wrap(
          spacing: 7,
          runSpacing: 6,
          children: [
            for (final tab in [
              ('all', t('الكل', 'All')),
              ('service', t('الخدمات', 'Services')),
              ('product', t('المنتجات', 'Products')),
            ])
              ChoiceChip(
                label: Text(tab.$2, style: const TextStyle(fontSize: 12)),
                visualDensity: VisualDensity.compact,
                selected: catalogType == tab.$1,
                onSelected: busy
                    ? null
                    : (_) => setState(() => catalogType = tab.$1),
              ),
          ],
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, box) {
            final cols = (box.maxWidth / 190).floor().clamp(1, 5);
            final tileWidth = (box.maxWidth - 8 * (cols - 1)) / cols;
            final visible = catalog.where(
              (item) =>
                  catalogType == 'all' || item['item_type'] == catalogType,
            );
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in visible)
                  SizedBox(width: tileWidth, child: _catalogTile(item)),
              ],
            );
          },
        ),
      ],
    );
    if (!scroll) return content;
    return ListView(padding: const EdgeInsets.all(12), children: [content]);
  }

  Widget _ticketPanel({required bool scroll}) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(t('الطلب الحالي', 'Current order'), style: _heading),
            ),
            IconButton(
              tooltip: t('طلب جديد', 'New order'),
              onPressed: busy ? null : newOrder,
              icon: const Icon(Icons.add, size: 19),
            ),
          ],
        ),
        Text(
          simulationId == null
              ? t('عميل نقدي · Walk-in', 'Cash customer · Walk-in')
              : '${t('طلب', 'Order')} ${simulationId!.substring(0, 8)} · Walk-in',
          style: const TextStyle(color: Color(0xff53647b), fontSize: 12),
        ),
        const SizedBox(height: 8),
        QaPosTicketActions(
          disabled: busy,
          arabic: ar,
          onDiscount: _focusDiscount,
          onRedeemPoints: _openRedeemGuard,
          onCustomer: _openCustomerPanel,
        ),
        if (notice != null) _message(notice!),
        const SizedBox(height: 6),
        if (cart.isEmpty)
          _message(
            t(
              'اضغط على خدمة أو منتج لإضافته مباشرة.',
              'Tap a service or product to start a ticket.',
            ),
          ),
        for (var i = 0; i < cart.length; i++) _lineCard(i),
        if (cart.isNotEmpty) ...[
          Padding(
            key: _discountFieldKey,
            padding: EdgeInsets.zero,
            child: TextField(
              key: const ValueKey('qa_simulation_discount'),
              controller: discount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              enabled: !hasRecordedPayment,
              decoration: InputDecoration(
                labelText: t('الخصم التجريبي (%)', 'Simulation discount (%)'),
                suffixText: '%',
                isDense: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(
                  RegExp(r'^\d{0,3}(\.\d{0,2})?$'),
                ),
              ],
            ),
          ),
          _totals(),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const ValueKey('qa_simulation_save'),
                onPressed: busy || hasRecordedPayment ? null : saveDraft,
                icon: const Icon(Icons.save_outlined, size: 17),
                label: Text(t('حفظ الطلب', 'Save order')),
              ),
              FilledButton.icon(
                key: const ValueKey('qa_simulation_confirm_cash'),
                onPressed: busy || hasRecordedPayment && outstandingAmount <= 0
                    ? null
                    : openSimulatedPayment,
                icon: const Icon(Icons.payments_outlined, size: 17),
                label: Text(t('الدفع وإتمام البيع', 'Payment / Complete sale')),
              ),
            ],
          ),
          if (hasRecordedPayment) ...[
            _moneyRow(t('المدفوع', 'Paid'), paidAmount),
            _moneyRow(t('المتبقي', 'Balance due'), outstandingAmount),
            if (number(selectedReceipt?['change_amount']) > 0)
              _moneyRow(
                t('الباقي النقدي', 'Cash change'),
                number(selectedReceipt?['change_amount']),
              ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final size in ['A4', '58', '80'])
                  OutlinedButton.icon(
                    key: ValueKey('qa_download_$size'),
                    onPressed: busy
                        ? null
                        : () => exportPdf(size, print: false),
                    icon: const Icon(Icons.download_outlined, size: 16),
                    label: Text('PDF $size'),
                  ),
                for (final size in ['A4', '58', '80'])
                  OutlinedButton.icon(
                    key: ValueKey('qa_print_$size'),
                    onPressed: busy ? null : () => exportPdf(size, print: true),
                    icon: const Icon(Icons.print_outlined, size: 16),
                    label: Text(t('طباعة $size', 'Print $size')),
                  ),
              ],
            ),
          ],
        ],
        const SizedBox(height: 8),
        ExpansionTile(
          key: _customerPanelKey,
          controller: _customerPanelController,
          tilePadding: EdgeInsets.zero,
          title: Text(
            t(
              'العميل ومعاينة الضرائب الاختيارية',
              'Customer and optional tax preview',
            ),
          ),
          children: [_testCustomerCard(), _taxPreviewCard()],
        ),
      ],
    );
    if (!scroll) return content;
    return ListView(padding: const EdgeInsets.all(12), children: [content]);
  }

  num get paidAmount => number(selectedReceipt?['paid_amount']);
  num get outstandingAmount =>
      number(selectedReceipt?['amount_outstanding'] ?? total);
  bool get hasRecordedPayment => paidAmount > 0;

  Future<void> _focusDiscount() async {
    if (cart.isEmpty || hasRecordedPayment) {
      setState(
        () => notice = t(
          'أضف بندًا قبل الخصم؛ لا يمكن تغيير طلب بعد تسجيل دفعة.',
          'Add an item before applying a discount; a paid order cannot be changed.',
        ),
      );
      return;
    }
    final target = _discountFieldKey.currentContext;
    if (target != null && target.mounted) {
      await Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 220),
        alignment: .1,
      );
    }
  }

  Future<void> _openCustomerPanel() async {
    _customerPanelController.expand();
    await WidgetsBinding.instance.endOfFrame;
    final target = _customerPanelKey.currentContext;
    if (target != null && target.mounted) {
      await Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 220),
        alignment: .08,
      );
    }
  }

  Future<void> _openRedeemGuard() async {
    if (selectedTestCustomerId == null) {
      await _openCustomerPanel();
      if (mounted) {
        setState(
          () => loyaltyNotice = t(
            'اختر ملف QA أولًا. هوية هذا الملف غير متحققة، لذلك سيمنع الخادم الاستبدال.',
            'Select a QA profile first. Its identity is unverified, so the server will block redemption.',
          ),
        );
      }
      return;
    }
    await attemptTestRedemption();
  }

  Widget _historyAndReports() => Padding(
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t('الطلبات السابقة', 'Previous orders'), style: _heading),
        for (final row in List<Map<String, dynamic>>.from(
          report?['rows'] ?? const [],
        ))
          _historyRow(row),
        const SizedBox(height: 12),
        Text(
          t('تقارير QA التجريبية', 'QA simulation reports'),
          style: _heading,
        ),
        _simulationReport(),
      ],
    ),
  );

  Widget _catalogTile(Map<String, dynamic> item) {
    final service = item['item_type'] == 'service';
    final name = ar ? item['name'] : (item['name_en'] ?? item['name']);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(9),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              service
                  ? Icons.local_car_wash_outlined
                  : Icons.shopping_bag_outlined,
              size: 21,
              color: const Color(0xffd4af37),
            ),
            const SizedBox(height: 5),
            Text(
              '$name',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            if (service)
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => addItem(item, vehicleClass: 'sedan'),
                      child: Text(
                        'Sedan ${item['sedan_price'] ?? '—'}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => addItem(item, vehicleClass: 'suv'),
                      child: Text(
                        'SUV ${item['suv_price'] ?? '—'}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                ],
              )
            else
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonal(
                  onPressed: busy ? null : () => addItem(item),
                  child: Text(
                    '${item['price']} EGP',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget qaBanner() => Card(
    color: const Color(0xffffefc2),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Text(
        t(
          'محاكاة QA فقط — ليست بيعًا حقيقيًا ولا مستندًا ضريبيًا. لا تُسجل دفعة أو فاتورة أو حركة مخزون أو عمولة فعلية، ولا تُضاف إلى تقارير المبيعات الحقيقية. VAT وETA متوقفان.',
          'QA SIMULATION ONLY — not a real sale or tax document. No real payment, invoice, inventory movement or earned commission is recorded, and this is excluded from real sales reports. VAT and ETA are off.',
        ),
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          color: Color(0xff3a2c07),
        ),
      ),
    ),
  );

  Widget _testCustomerCard() {
    final lookup = testCustomerLookup.text.trim().toUpperCase();
    final matches = testCustomers
        .where((c) => c['test_lookup'] == lookup)
        .toList();
    final found = matches.isEmpty ? null : matches.first;
    return Card(
      key: const ValueKey('qa_simulation_test_customer'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t('ملف عميل QA اختباري (اختياري)', 'Optional QA test customer'),
              style: _heading,
            ),
            Text(
              t(
                'معرّف غير قابل للاتصال؛ لا يُنشأ حساب أو يُخزن رقم حقيقي. الموافقة وهوية العميل هنا افتراضيتان للاختبار فقط.',
                'Non-routable test identifier; no account or real phone is stored. Consent and identity are simulated for this QA fixture only.',
              ),
            ),
            TextField(
              controller: testCustomerLookup,
              decoration: InputDecoration(
                labelText: t(
                  'معرّف البحث التجريبي QA-TEST-…',
                  'QA test lookup ID',
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: testCustomerName,
              decoration: InputDecoration(
                labelText: t('اسم العميل التجريبي', 'Test customer name'),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () {
                          if (found != null) {
                            setState(() {
                              selectedTestCustomerId =
                                  found['customer_id'] as String;
                              loyaltyNotice = t(
                                'عُثر على ملف QA الاختباري.',
                                'Found the QA test profile.',
                              );
                            });
                          } else {
                            unawaited(createTestCustomer());
                          }
                        },
                  icon: Icon(
                    found == null ? Icons.person_add_alt_1 : Icons.search,
                    size: 18,
                  ),
                  label: Text(
                    found == null
                        ? t(
                            'لا يوجد تطابق — إضافة ملف QA',
                            'No match — create QA profile',
                          )
                        : t(
                            'عُثر على الملف — اختياره',
                            'Match found — select it',
                          ),
                  ),
                ),
                DropdownButton<String>(
                  value:
                      testCustomers.any(
                        (c) => c['customer_id'] == selectedTestCustomerId,
                      )
                      ? selectedTestCustomerId
                      : null,
                  hint: Text(t('ملفات QA التجريبية', 'QA test profiles')),
                  items: [
                    for (final c in testCustomers)
                      DropdownMenuItem<String>(
                        value: c['customer_id'] as String,
                        child: Text('${c['full_name']} · ${c['test_lookup']}'),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (v) => setState(() => selectedTestCustomerId = v),
                ),
                OutlinedButton.icon(
                  onPressed: busy || selectedTestCustomerId == null
                      ? null
                      : linkTestCustomer,
                  icon: const Icon(Icons.link, size: 18),
                  label: Text(t('ربط بالطلب الحالي', 'Link to current order')),
                ),
                OutlinedButton.icon(
                  onPressed: busy || selectedTestCustomerId == null
                      ? null
                      : attemptTestRedemption,
                  icon: const Icon(Icons.verified_user_outlined, size: 18),
                  label: Text(
                    t('اختبار منع استبدال النقاط', 'Test redemption guard'),
                  ),
                ),
              ],
            ),
            if (selectedTestCustomerId != null)
              Text(
                t(
                  'حالة الهوية: غير متحققة · الاستبدال غير مسموح',
                  'Identity: unverified · redemption not allowed',
                ),
              ),
            if (loyaltyNotice != null) _message(loyaltyNotice!),
          ],
        ),
      ),
    );
  }

  Widget _taxPreviewCard() => Card(
    key: const ValueKey('qa_simulation_tax_preview'),
    color: const Color(0xfff3f5f8),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('معاينة حساب ضريبي تجريبية فقط', 'Tax calculation preview only'),
            style: _heading,
          ),
          Text(
            t(
              'سيناريو اصطناعي للاختبار فقط، وليس إقرارًا عن المنشأة ولا تصنيفًا ضريبيًا معتمدًا. لا يغيّر الطلب أو الإيصال أو التحصيل أو التقارير، ولا يرسل بيانات إلى ETA.',
              'Synthetic test scenario only—not an establishment attestation or an approved tax classification. It does not change the order, receipt, payment or reports, and sends nothing to ETA.',
            ),
          ),
          DropdownButtonFormField<String>(
            key: const ValueKey('qa_tax_registration_scenario'),
            initialValue: taxPreviewRegistrationScenario,
            decoration: InputDecoration(
              labelText: t(
                'حالة السيناريو الاصطناعي',
                'Synthetic registration scenario',
              ),
            ),
            items: [
              DropdownMenuItem(
                value: 'registered',
                child: Text(
                  t('مسجل — اختبار اصطناعي', 'Registered — synthetic test'),
                ),
              ),
              DropdownMenuItem(
                value: 'not_registered',
                child: Text(
                  t(
                    'غير مسجل — اختبار اصطناعي',
                    'Not registered — synthetic test',
                  ),
                ),
              ),
            ],
            onChanged: busy
                ? null
                : (value) => setState(
                    () => taxPreviewRegistrationScenario =
                        value ?? 'not_registered',
                  ),
          ),
          Text(
            t(
              'في سيناريو التسجيل، أي نسبة مختارة هنا مثال حسابي فقط؛ لا تعتمدها للمنشأة. وفي سيناريو عدم التسجيل تكون ضريبة المعاينة صفرًا دون تغيير حالة المالك.',
              'In the registered scenario, any rate selected here is arithmetic test data only; do not use it for the establishment. The unregistered scenario previews zero tax without changing the owner status.',
            ),
          ),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: taxPreviewMode,
                  decoration: InputDecoration(
                    labelText: t('طريقة العرض', 'Price mode'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'inclusive',
                      child: Text(
                        t('شامل الضريبة (معاينة)', 'Inclusive (preview)'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'exclusive',
                      child: Text(
                        t('إضافة الضريبة (معاينة)', 'Add tax (preview)'),
                      ),
                    ),
                  ],
                  onChanged: busy
                      ? null
                      : (v) =>
                            setState(() => taxPreviewMode = v ?? 'exclusive'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<num>(
                  initialValue: taxPreviewRate,
                  decoration: InputDecoration(
                    labelText: t('نسبة المثال', 'Example rate'),
                  ),
                  items: [
                    for (final rate in [0, 14])
                      DropdownMenuItem(value: rate, child: Text('$rate%')),
                  ],
                  onChanged: busy
                      ? null
                      : (v) => setState(() => taxPreviewRate = v ?? 0),
                ),
              ),
            ],
          ),
          _moneyRow(
            t('وعاء المعاينة بعد الخصم', 'Preview base after discount'),
            previewTaxBeforeTax,
          ),
          _moneyRow(
            t('ضريبة افتراضية (غير محصلة)', 'Illustrative tax (not charged)'),
            previewTax,
          ),
          _moneyRow(
            t('إجمالي المعاينة فقط', 'Preview total only'),
            previewTotal,
            bold: true,
          ),
          Text(
            t(
              'سيظهر سطر الضريبة في أي إيصال مستقبلي إذا كان مبلغها موجبًا؛ لا يوجد خيار لإخفاء ضريبة واجبة.',
              'A future receipt shows the tax line whenever a positive tax applies; required tax cannot be hidden.',
            ),
          ),
        ],
      ),
    ),
  );

  Widget _lineCard(int index) {
    final line = cart[index];
    final item = itemFor(line);
    final service = item['item_type'] == 'service';
    final assigned = List<String>.from(line['worker_ids'] ?? const []);
    final locked = hasRecordedPayment;
    return Card(
      key: ValueKey('qa_simulation_line_$index'),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${ar ? item['name'] : item['name_en'] ?? item['name']} · ${line['vehicle_class_code'] ?? t('منتج', 'Product')}',
                  ),
                ),
                IconButton(
                  onPressed: busy || locked
                      ? null
                      : () => setState(() => cart.removeAt(index)),
                  icon: const Icon(Icons.delete_outline, size: 19),
                ),
              ],
            ),
            Row(
              children: [
                IconButton(
                  onPressed: busy || locked
                      ? null
                      : () => setState(() {
                          final q = number(line['quantity']);
                          if (q > 1) line['quantity'] = q - 1;
                        }),
                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                ),
                Text('${line['quantity']}'),
                IconButton(
                  onPressed: busy || locked
                      ? null
                      : () => setState(
                          () => line['quantity'] = number(line['quantity']) + 1,
                        ),
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                ),
                const Spacer(),
                Text(
                  '${(priceFor(line) * number(line['quantity'])).toStringAsFixed(2)} EGP',
                ),
              ],
            ),
            if (service)
              DropdownButtonFormField<String>(
                initialValue: assigned.isEmpty ? null : assigned.first,
                decoration: InputDecoration(
                  labelText: t('العامل التجريبي', 'QA test worker'),
                ),
                items: workers
                    .map(
                      (w) => DropdownMenuItem<String>(
                        value: w['worker_id'] as String,
                        child: Text(
                          '${w['full_name']} · ${w['commission_percent']}%',
                        ),
                      ),
                    )
                    .toList(),
                onChanged: busy || locked
                    ? null
                    : (value) => setState(
                        () => line['worker_ids'] = value == null
                            ? <String>[]
                            : [value],
                      ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _totals() => Card(
    color: const Color(0xffedf3fa),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          _moneyRow(t('المجموع قبل الخصم', 'Subtotal'), subtotal),
          _moneyRow(t('الخصم', 'Discount'), discountAmount),
          _moneyRow(t('VAT', 'VAT'), 0),
          const Divider(),
          _moneyRow(
            t('الإجمالي التجريبي', 'Simulation total'),
            total,
            bold: true,
          ),
          Text(
            t(
              'لا يتم تحصيل ضريبة أو تسجيل دفع حقيقي.',
              'No tax is collected and no real payment is recorded.',
            ),
          ),
        ],
      ),
    ),
  );

  Widget _moneyRow(String label, num value, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: bold ? const TextStyle(fontWeight: FontWeight.w800) : null,
          ),
        ),
        Text(
          '${value.toStringAsFixed(2)} EGP',
          style: bold ? const TextStyle(fontWeight: FontWeight.w800) : null,
        ),
      ],
    ),
  );

  Widget _historyRow(Map<String, dynamic> row) {
    final state = row['state'];
    final snapshot = Map<String, dynamic>.from(row['snapshot'] as Map);
    final partiallyPaid =
        snapshot['payment_status'] == 'partially_paid_simulated';
    final hasPayment = number(snapshot['paid_amount']) > 0;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.receipt_long_outlined, size: 20),
        title: Text(
          '${row['reference']} · ${state == 'paid_simulated'
              ? t('مدفوع تجريبيًا', 'Simulated paid')
              : partiallyPaid
              ? t('مدفوع جزئيًا تجريبيًا', 'Partially paid in simulation')
              : state == 'open'
              ? t('معلق', 'Open')
              : t('ملغي', 'Void')}',
        ),
        subtitle: Text(
          '${number(row['total']).toStringAsFixed(2)} EGP · ${t('محاكاة فقط', 'simulation only')}',
        ),
        onTap: state == 'open'
            ? () => openSimulation(row)
            : () => setState(() {
                selectedReceipt = qaReceiptFromHistoryRow(row);
                selectedTestCustomerId =
                    (row['test_customer'] as Map?)?['customer_id'] as String?;
              }),
        trailing: hasPayment
            ? PopupMenuButton<String>(
                onSelected: (format) async {
                  if (format.startsWith('save-')) {
                    await exportPdf(
                      format.substring(5),
                      print: false,
                      receiptOverride: qaReceiptFromHistoryRow(row),
                    );
                  }
                  if (format.startsWith('print-')) {
                    await exportPdf(
                      format.substring(6),
                      print: true,
                      receiptOverride: qaReceiptFromHistoryRow(row),
                    );
                  }
                  if (format == 'void' && state == 'paid_simulated') {
                    await voidPaidSimulation(row);
                  }
                },
                itemBuilder: (_) => [
                  for (final size in ['A4', '58', '80'])
                    PopupMenuItem(
                      value: 'save-$size',
                      child: Text(t('تنزيل PDF $size', 'Download PDF $size')),
                    ),
                  for (final size in ['A4', '58', '80'])
                    PopupMenuItem(
                      value: 'print-$size',
                      child: Text(t('طباعة $size', 'Print $size')),
                    ),
                  if (state == 'paid_simulated')
                    PopupMenuItem(
                      value: 'void',
                      child: Text(
                        t(
                          'إلغاء المحاكاة مع عكس الحركات',
                          'Void simulation and reverse entries',
                        ),
                      ),
                    ),
                ],
              )
            : null,
      ),
    );
  }

  Widget _simulationReport() {
    final data = report ?? const {};
    final chart = List<Map<String, dynamic>>.from(data['chart'] ?? const []);
    final commission = List<Map<String, dynamic>>.from(
      data['commissions'] ?? const [],
    );
    final inventory = List<Map<String, dynamic>>.from(
      data['inventory'] ?? const [],
    );
    final loyalty = List<Map<String, dynamic>>.from(
      data['loyalty'] ?? const [],
    );
    final reversals = List<Map<String, dynamic>>.from(
      data['reversals'] ?? const [],
    );
    final maxValue = chart.fold<num>(
      0,
      (m, row) => math.max(m, number(row['sales'])),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _moneyRow(
              t('المبيعات التجريبية', 'Simulated sales'),
              number(data['sales']),
              bold: true,
            ),
            _moneyRow(
              t('الخصومات التجريبية', 'Simulated discounts'),
              number(data['discounts']),
            ),
            Text(
              t(
                'هذه المؤشرات منفصلة عن ملخص المبيعات الحقيقي.',
                'These measures are separate from real sales summary.',
              ),
            ),
            const SizedBox(height: 10),
            Text(
              t('الرسم اليومي التجريبي', 'Daily simulation chart'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (chart.isEmpty)
              Text(t('لا توجد مبيعات محاكاة بعد.', 'No simulated sales yet.')),
            for (final row in chart)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(width: 92, child: Text('${row['day']}')),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: maxValue == 0
                              ? 0
                              : number(row['sales']) / maxValue,
                          minHeight: 10,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('${number(row['sales']).toStringAsFixed(2)} EGP'),
                  ],
                ),
              ),
            const Divider(),
            Text(
              t(
                'عمولات تقديرية — غير مستحقة',
                'Commission estimates — not payable',
              ),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (commission.isEmpty)
              Text(
                t(
                  'لا توجد عمولات محاكاة بعد.',
                  'No simulated commissions yet.',
                ),
              ),
            for (final row in commission)
              Text(
                '${row['worker_name']}: ${row['service_count']} ${t('خدمة', 'service(s)')} · ${number(row['amount']).toStringAsFixed(2)} EGP',
              ),
            const Divider(),
            Text(
              t(
                'المخزون التجريبي — دون تعديل المخزون الحقيقي',
                'Simulation inventory — real stock unchanged',
              ),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (inventory.isEmpty)
              Text(
                t(
                  'لا توجد مبيعات منتجات محاكاة بعد.',
                  'No simulated product sales yet.',
                ),
              ),
            for (final row in inventory)
              Text(
                '${row['item_id']}: ${t('افتتاحي', 'opening')} ${row['opening_units']} · ${t('مباع', 'sold')} ${row['sold_units']} · ${t('مرتجع', 'returned')} ${row['returned_units']} · ${t('الرصيد التجريبي', 'simulated balance')} ${row['current_simulated_units']}',
              ),
            const Divider(),
            Text(
              t(
                'نقاط الولاء التجريبية — لا تسمح بالاستبدال دون تحقق',
                'QA loyalty points — redemption requires verified identity',
              ),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Text('${data['loyalty_test_rule'] ?? ''}'),
            if (loyalty.isEmpty)
              Text(
                t('لا توجد ملفات ولاء QA بعد.', 'No QA loyalty profiles yet.'),
              ),
            for (final row in loyalty)
              Text(
                '${row['full_name']} · ${row['test_lookup']} · ${t('الرصيد', 'balance')} ${row['points_balance']} · ${row['identity_verified'] == true ? t('متحقق', 'verified') : t('غير متحقق', 'unverified')}',
              ),
            const Divider(),
            Text(
              t('عكوسات العمليات التجريبية', 'Simulation reversals'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (reversals.isEmpty)
              Text(t('لا توجد عمليات ملغاة.', 'No voided simulation sales.')),
            for (final row in reversals)
              Text(
                '${row['reference']}: ${t('مخزون معكوس', 'stock reversed')} ${row['inventory_reversals']} · ${t('عمولات معكوسة', 'commissions reversed')} ${number(row['commission_reversals']).toStringAsFixed(2)} EGP · ${t('نقاط معكوسة', 'points reversed')} ${row['points_reversed']}',
              ),
          ],
        ),
      ),
    );
  }

  Widget _message(String message, {bool isError = false}) => Card(
    color: isError ? const Color(0xffffe6e5) : const Color(0xffeef3f8),
    child: Padding(padding: const EdgeInsets.all(12), child: Text(message)),
  );

  static const _heading = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w800,
    color: Color(0xff071a36),
  );
}

class QaPosTicketActions extends StatelessWidget {
  const QaPosTicketActions({
    super.key,
    required this.disabled,
    required this.arabic,
    required this.onDiscount,
    required this.onRedeemPoints,
    required this.onCustomer,
  });

  final bool disabled;
  final bool arabic;
  final VoidCallback onDiscount;
  final VoidCallback onRedeemPoints;
  final VoidCallback onCustomer;

  @override
  Widget build(BuildContext context) {
    final color = const Color(0xff174b83);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('cashier_discount_action'),
          onPressed: disabled ? null : onDiscount,
          icon: const Icon(Icons.percent, size: 19),
          label: Text(arabic ? 'خصم' : 'Discount'),
          style: OutlinedButton.styleFrom(
            foregroundColor: color,
            side: const BorderSide(color: Color(0xffb18a16)),
            minimumSize: const Size(0, 52),
          ),
        ),
        OutlinedButton.icon(
          key: const ValueKey('cashier_redeem_points_action'),
          onPressed: disabled ? null : onRedeemPoints,
          icon: const Icon(Icons.stars_outlined, size: 19),
          label: Text(arabic ? 'استبدال النقاط' : 'Redeem points'),
          style: OutlinedButton.styleFrom(
            foregroundColor: color,
            side: const BorderSide(color: Color(0xffb18a16)),
            minimumSize: const Size(0, 52),
          ),
        ),
        OutlinedButton.icon(
          key: const ValueKey('cashier_customer_action'),
          onPressed: disabled ? null : onCustomer,
          icon: const Icon(Icons.person_search_outlined, size: 19),
          label: Text(arabic ? 'العميل' : 'Customer'),
          style: OutlinedButton.styleFrom(
            foregroundColor: color,
            minimumSize: const Size(0, 52),
          ),
        ),
      ],
    );
  }
}
