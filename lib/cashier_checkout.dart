import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cashier_points_verbal.dart';
import 'cashier_visits_verbal.dart';
import 'cashier_invoice_draft.dart' show CashierCartGateway;
import 'cashier_session_binding.dart' show cashierPinSessionRejected;
import 'invoice_presentation.dart';
import 'workflow.dart' show newOrderRequestId;

/// The gateway rejected a command locally, before starting an HTTP request.
/// It is therefore safe to clear the pending request and explain the cause.
class CashierCommandNotSent implements Exception {
  const CashierCommandNotSent(this.message);
  final String message;
}

/// A fresh server-side check/renewal immediately before cashier mutations.
/// This prevents an expired PIN session from leaving checkout controls active
/// while the first protected read fails silently in a stale modal.
abstract interface class CashierCheckoutSessionGateway {
  Future<void> ensureCashierPinSession(String branch);
}

class CashierCheckoutPanel extends StatefulWidget {
  const CashierCheckoutPanel({
    super.key,
    required this.gateway,
    required this.branch,
    required this.draft,
    required this.version,
    required this.draftTotal,
    required this.hasServices,
    required this.onMutationBusy,
    required this.onIssued,
    this.onCashSaleCompleted,
    this.onInvoicePaymentUpdated,
    this.cashSaleHandledByParent = false,
    this.onPinSessionRejected,
    this.issueAllowed = true,
    this.issueBlockedMessageAr,
    this.issueBlockedMessageEn,
    this.inventoryShortageWarning = false,
    this.loyaltyAnchor,
    this.bindingRevision = 0,
    this.externalBusy = false,
    this.compactPayment = false,
    this.onOpenInvoice,
    this.onOpenWork,
    this.onManageShifts,
    this.onDownloadRefund,
  });
  final CashierCartGateway gateway;
  final String branch, draft;
  final int version, bindingRevision;
  final num draftTotal;
  final bool hasServices, externalBusy;
  final bool compactPayment;
  final bool issueAllowed;
  final String? issueBlockedMessageAr, issueBlockedMessageEn;
  final bool inventoryShortageWarning;
  final GlobalKey? loyaltyAnchor;
  final ValueChanged<bool> onMutationBusy;
  final VoidCallback onIssued;
  final ValueChanged<Map<String, dynamic>>? onCashSaleCompleted;
  final ValueChanged<Map<String, dynamic>>? onInvoicePaymentUpdated;
  final bool cashSaleHandledByParent;
  final VoidCallback? onPinSessionRejected;
  final Future<void> Function(String token, String role)? onOpenInvoice;
  final Future<void> Function(String order)? onOpenWork;
  final Future<void> Function(String role)? onManageShifts;
  final Future<void> Function(String request, String paper)? onDownloadRefund;
  @override
  State<CashierCheckoutPanel> createState() => _CashierCheckoutPanelState();
}

class _CashierCheckoutPanelState extends State<CashierCheckoutPanel> {
  final reason = TextEditingController();
  final cashTender = TextEditingController();
  final collectionAmount = TextEditingController();
  final installmentRefundAmount = TextEditingController();
  final quantities = <String, TextEditingController>{};
  final selected = <String>{};
  final restock = <String, bool>{};
  Map<String, dynamic>? data, preview, pending, pointsApproval, visitsApproval;
  List<Map<String, dynamic>> previewLines = [];
  String? shift, error;
  String refundTender = 'cash';
  String paymentMode = 'cash';
  bool showDetailedActions = false;
  // Direct cashier service sales are the default; a booking is created only
  // when the cashier explicitly chooses an advance appointment.
  bool scheduleService = false;
  String? cashTenderInvoiceId;
  String? collectionAmountInvoiceId;
  String paper = 'A4';
  DateTime? day;
  TimeOfDay? time;
  bool busy = true,
      ack = false,
      pointsSelectionPending = false,
      visitsSelectionPending = false,
      cashTenderManuallyEdited = false,
      collectionAmountManuallyEdited = false;
  int epoch = 0;
  bool get active => mounted && widget.gateway.current;
  bool get editable =>
      active && !busy && !widget.externalBusy && pending == null;

  bool get _unboundCashSale {
    final binding = data?['binding'];
    final unbound =
        binding is Map &&
        binding['state'] == 'unbound' &&
        (binding['binding_version'] as num? ?? 0) == 0 &&
        binding['subject'] == null;
    if (!unbound) return false;
    if (!widget.hasServices) return true;
    return !scheduleService &&
        data?['cashier_walk_in_services_enabled'] == true &&
        data?['can_collect'] == true &&
        shift != null;
  }

  bool get _supportedCustomerBinding {
    final binding = data?['binding'];
    if (binding is! Map || binding['state'] != 'bound') return false;
    final subject = binding['subject'];
    if (subject is! Map) return false;
    return subject['kind'] == 'app_customer' ||
        (subject['kind'] == 'offline_profile' &&
            data?['offline_profile_issue_supported'] == true);
  }

  bool get canConfirmNewCash =>
      editable &&
      widget.issueAllowed &&
      (!widget.hasServices ||
          scheduleService ||
          data?['cashier_walk_in_services_enabled'] == true) &&
      invoice == null &&
      data?['can_collect'] == true &&
      data != null &&
      (_supportedCustomerBinding || _unboundCashSale) &&
      shift != null &&
      collectionAmountValue != null &&
      collectionAmountValue! > 0 &&
      collectionAmountValue! <= widget.draftTotal &&
      cashTenderValue != null &&
      cashTenderValue! >= collectionAmountValue! &&
      !pointsSelectionPending &&
      !visitsSelectionPending;

  bool get canConfirmInvoiceCash =>
      editable &&
      invoice != null &&
      data?['can_collect'] == true &&
      shift != null &&
      collectionAmountValue != null &&
      collectionAmountValue! > 0 &&
      collectionAmountValue! <= remainingDue &&
      cashTenderValue != null &&
      cashTenderValue! >= collectionAmountValue! &&
      (invoice!['payment_status'] == 'unpaid' ||
          invoice!['payment_status'] == 'partially_paid');

  bool get isFullyPaid => invoice?['payment_status'] == 'paid';

  KeyEventResult _handleCheckoutKeyboard(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        (event.logicalKey != LogicalKeyboardKey.enter &&
            event.logicalKey != LogicalKeyboardKey.numpadEnter)) {
      return KeyEventResult.ignored;
    }
    if (paymentMode == 'cash' && (canConfirmNewCash || canConfirmInvoiceCash)) {
      unawaited(_confirmSelectedPayment());
      return KeyEventResult.handled;
    }
    if (paymentMode == 'pay_later' && canIssueUnpaid) {
      unawaited(_confirmSelectedPayment());
      return KeyEventResult.handled;
    }
    if (paymentMode == 'card' && canUseCard) {
      unawaited(_confirmSelectedPayment());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  List<double> _quickCashAmounts(num due) {
    final exact = due.toDouble();
    final amounts = <double>{exact};
    for (final increment in [50, 100, 200, 500, 1000]) {
      amounts.add((exact / increment).ceil() * increment.toDouble());
    }
    return amounts.where((amount) => amount >= exact).take(5).toList();
  }

  String _quickCashKey(double amount) {
    final fixed = amount.toStringAsFixed(2);
    return fixed.endsWith('.00')
        ? fixed.substring(0, fixed.length - 3)
        : fixed.replaceAll('.', '_');
  }

  void _setCashTender(String value) {
    cashTender.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    cashTenderManuallyEdited = true;
    _syncCollectedAmountFromTender();
    setState(() {});
  }

  void _syncCollectedAmountFromTender() {
    if (collectionAmountManuallyEdited) return;
    final tender = cashTenderValue;
    if (tender == null || tender < 0) return;
    final due = invoice == null ? widget.draftTotal : remainingDue;
    final collected = tender < due ? tender : due;
    collectionAmount.value = TextEditingValue(
      text: collected.toStringAsFixed(2),
      selection: TextSelection.collapsed(
        offset: collected.toStringAsFixed(2).length,
      ),
    );
  }

  bool get canIssueUnpaid =>
      editable &&
      invoice == null &&
      widget.issueAllowed &&
      (_supportedCustomerBinding || _unboundCashSale) &&
      (!widget.hasServices ||
          (scheduleService ||
              (data?['cashier_walk_in_services_enabled'] == true &&
                  data?['can_collect'] == true &&
                  shift != null))) &&
      !pointsSelectionPending &&
      !visitsSelectionPending;

  bool get canUseCard =>
      data?['terminal_manual_enabled'] == true &&
      editable &&
      (invoice == null ||
          invoice!['payment_status'] == 'unpaid' ||
          invoice!['payment_status'] == 'partially_paid');

  bool get canUseSplit => data?['split_tender_enabled'] == true && canUseCard;

  String paymentBlocker() {
    if (busy || widget.externalBusy) {
      return t('جارٍ التحقق من بيانات البيع…', 'Checking checkout status…');
    }
    if (pending != null) {
      return t(
        'نتيجة المحاولة السابقة غير مؤكدة. أعد نفس الطلب بأمان قبل أي عملية جديدة.',
        'The previous result is uncertain. Reconcile that same request before starting another operation.',
      );
    }
    if (error != null) return error!;
    if (data == null) {
      return t(
        'تعذر قراءة حالة البيع من الخادم. لم يُسجل أي تحصيل.',
        'The server checkout status is unavailable. No payment was recorded.',
      );
    }
    if (paymentMode == 'card' && !canUseCard) {
      return t(
        'البطاقة غير متاحة حتى تفعيل إعدادات جهاز التاجر من لوحة المالك.',
        'Card is unavailable until the owner enables the merchant terminal settings.',
      );
    }
    if (invoice == null &&
        widget.hasServices &&
        !scheduleService &&
        data?['cashier_walk_in_services_enabled'] != true) {
      return t(
        'البيع المباشر للخدمات غير مفعّل لهذا الفرع. يفعّله المالك من إعدادات الفرع، أو اختر موعدًا مسبقًا.',
        'Direct service sales are disabled for this branch. The owner can enable them in branch settings, or choose an advance appointment.',
      );
    }
    if (invoice == null &&
        widget.hasServices &&
        !scheduleService &&
        (data?['can_collect'] != true || shift == null)) {
      return t(
        'البيع المباشر للخدمات يتطلب وردية نشطة وصلاحية تحصيل في هذا الفرع.',
        'Direct service sales require an active shift and collection permission at this branch.',
      );
    }
    if (paymentMode == 'split' && !canUseSplit) {
      return t(
        'الدفع المختلط غير متاح حتى تفعيل البطاقة وتقسيم الدفعات من لوحة المالك.',
        'Split payment is unavailable until card and split tender are enabled by the owner.',
      );
    }
    if (paymentMode == 'pay_later') {
      if (canIssueUnpaid) return '';
      return t(
        'الفاتورة الآجلة غير متاحة لهذا الطلب أو الحساب.',
        'Pay Later is unavailable for this order or account.',
      );
    }
    if (!widget.issueAllowed && invoice == null) {
      return widget.issueBlockedMessageAr != null && ar
          ? widget.issueBlockedMessageAr!
          : (widget.issueBlockedMessageEn ??
                'The reviewed price or tax classification is not ready.');
    }
    if (data?['can_collect'] != true || shift == null) {
      final reason = data?['collection_block_reason'];
      if (reason == 'multiple_open_shifts_for_employee') {
        return t(
          'لدى الموظف أكثر من وردية مفتوحة. اطلب من المالك مراجعة الورديات قبل التحصيل.',
          'This employee has multiple open shifts. Ask the owner to review shifts before collecting.',
        );
      }
      if (reason == 'open_shift_required' || shift == null) {
        return t(
          'لا توجد وردية مفتوحة للموظف الحالي في هذا الفرع. افتح وردية باسم الموظف من شاشة الوردية.',
          'This employee has no open shift at this branch. Open a shift for the signed-in employee from the Shift screen.',
        );
      }
      return t(
        'التحصيل غير متاح لصلاحيات هذه الجلسة. راجع صلاحية الكاشير لدى المالك.',
        'Collection is unavailable for this session. Ask the owner to review cashier access.',
      );
    }
    final binding = data?['binding'];
    final subject = binding is Map ? binding['subject'] : null;
    final kind = subject is Map ? subject['kind'] : null;
    if (invoice == null && !_supportedCustomerBinding && !_unboundCashSale) {
      return t(
        'اربط العميل وسيارته قبل إصدار الفاتورة.',
        'Link the customer and vehicle before issuing the invoice.',
      );
    }
    if (invoice == null &&
        kind == 'offline_profile' &&
        data?['offline_profile_issue_supported'] != true) {
      return t(
        'إصدار الفاتورة لملف عميل دون التطبيق غير مفعّل بعد.',
        'Invoice issuance for an offline customer profile is not enabled yet.',
      );
    }
    if (pointsSelectionPending || visitsSelectionPending) {
      return t(
        'انتظر اكتمال اعتماد المكافأة قبل التحصيل.',
        'Wait for reward approval to finish before collecting.',
      );
    }
    final amount = collectionAmountValue;
    final tender = cashTenderValue;
    final due = invoice == null ? widget.draftTotal : remainingDue;
    if (amount == null || amount <= 0 || amount > due) {
      return t(
        'أدخل مبلغًا صحيحًا لا يتجاوز الرصيد المستحق.',
        'Enter a valid amount within the remaining balance.',
      );
    }
    if (tender == null || tender < amount) {
      return t(
        'المبلغ المستلم أقل من المبلغ المطلوب تحصيله.',
        'Cash received is less than the amount to collect.',
      );
    }
    return '';
  }

  void _pressCashKey(String key) {
    final current = cashTender.text;
    if (key == 'back') {
      if (current.isNotEmpty) {
        _setCashTender(current.substring(0, current.length - 1));
      }
      return;
    }
    if (key == '.') {
      if (!current.contains('.')) {
        _setCashTender(current.isEmpty ? '0.' : '$current.');
      }
      return;
    }
    if (RegExp(r'^\d{0,9}(?:\.\d{0,2})?$').hasMatch('$current$key')) {
      _setCashTender('$current$key');
    }
  }

  Widget _paymentMethodTile({
    required String mode,
    required String title,
    required String subtitle,
    required IconData icon,
    required bool enabled,
    required double size,
  }) {
    final selectedMethod = paymentMode == mode;
    const blue = Color(0xff174b83);
    const gold = Color(0xffb18a16);
    final unavailable = mode == 'card'
        ? t('إعداد التاجر مطلوب', 'Merchant setup required')
        : mode == 'split'
        ? t('بانتظار تفعيل البطاقة', 'Waiting for card setup')
        : t('يتطلب ملف عميل معتمدًا', 'Requires an eligible customer profile');
    return Tooltip(
      message: enabled ? subtitle : unavailable,
      child: InkWell(
        key: ValueKey('cashier_payment_method_$mode'),
        borderRadius: BorderRadius.circular(12),
        onTap: enabled ? () => setState(() => paymentMode = mode) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: size,
          height: size,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: selectedMethod
                ? const Color(0xfffff7dc)
                : enabled
                ? Colors.white
                : const Color(0xfff2f4f7),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selectedMethod ? gold : const Color(0xffd4dce5),
              width: selectedMethod ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: size * .27, color: enabled ? blue : Colors.grey),
              const SizedBox(height: 3),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: size < 82 ? 10 : 12,
                  fontWeight: FontWeight.w800,
                  color: enabled ? const Color(0xff071a36) : Colors.grey[700],
                ),
              ),
              Text(
                enabled
                    ? subtitle
                    : mode == 'card'
                    ? t('الإعداد مطلوب', 'Setup required')
                    : mode == 'split'
                    ? t('يتطلب البطاقة', 'Needs card')
                    : t('غير متاح', 'Unavailable'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: size < 82 ? 8 : 9,
                  color: Colors.grey[700],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cashKeypad(double keySize) {
    final rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ar ? ['back', '0', '.'] : ['.', '0', 'back'],
    ];
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final row in rows)
            Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.sizeOf(context).width < 620 ? 2 : 5,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final key in row)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: SizedBox.square(
                        dimension: keySize,
                        child: OutlinedButton(
                          key: ValueKey(
                            'cashier_payment_key_${key == 'back' ? 'backspace' : key}',
                          ),
                          onPressed: editable ? () => _pressCashKey(key) : null,
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            foregroundColor: const Color(0xff071a36),
                            side: const BorderSide(color: Color(0xffc6d2df)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: key == 'back'
                              ? const Icon(Icons.backspace_outlined, size: 20)
                              : Text(
                                  key,
                                  style: const TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmSelectedPayment() async {
    if (paymentMode == 'pay_later') {
      if (canIssueUnpaid) await mutate('issue');
      return;
    }
    if (paymentMode == 'card') {
      if (!canUseCard) return;
      if (invoice == null) {
        await mutate('issue');
        if (active &&
            invoice != null &&
            invoice!['payment_status'] == 'unpaid') {
          await verifyTerminalReceipt();
        }
      } else {
        await verifyTerminalReceipt();
      }
      return;
    }
    if (paymentMode != 'cash') return;
    if (canConfirmNewCash) {
      await mutate('issue_cash');
    } else if (canConfirmInvoiceCash) {
      final kind =
          collectionAmountValue == remainingDue &&
              (invoice?['payment_parts'] as List? ?? []).isEmpty
          ? 'cash'
          : 'installment_cash';
      await mutate(kind);
    }
  }

  Widget _cashAmountPad(String keyPrefix) {
    void append(String digit) {
      final current = cashTender.text;
      if (digit == '.' && current.contains('.')) return;
      final next = '$current$digit';
      if (RegExp(r'^\d{0,9}(?:\.\d{0,2})?$').hasMatch(next)) {
        _setCashTender(next);
      }
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final digit in [
              '1',
              '2',
              '3',
              '4',
              '5',
              '6',
              '7',
              '8',
              '9',
              '.',
              '0',
            ])
              SizedBox(
                width: 62,
                height: 42,
                child: OutlinedButton(
                  key: ValueKey('${keyPrefix}_key_$digit'),
                  onPressed: editable ? () => append(digit) : null,
                  child: Text(digit),
                ),
              ),
            SizedBox(
              width: 62,
              height: 42,
              child: OutlinedButton(
                key: ValueKey('${keyPrefix}_key_back'),
                onPressed: !editable || cashTender.text.isEmpty
                    ? null
                    : () => _setCashTender(
                        cashTender.text.substring(
                          0,
                          cashTender.text.length - 1,
                        ),
                      ),
                child: const Text('⌫'),
              ),
            ),
            SizedBox(
              height: 42,
              child: TextButton(
                key: ValueKey('${keyPrefix}_key_clear'),
                onPressed: editable ? () => _setCashTender('') : null,
                child: Text(t('مسح', 'Clear')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickCashPad(String keyPrefix, num due) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final amount in _quickCashAmounts(due))
        OutlinedButton(
          key: ValueKey('${keyPrefix}_quick_${_quickCashKey(amount)}'),
          onPressed: editable
              ? () => _setCashTender(_quickCashKey(amount).replaceAll('_', '.'))
              : null,
          child: Text('${_quickCashKey(amount).replaceAll('_', '.')} EGP'),
        ),
    ],
  );
  double? get cashTenderValue {
    final normalized = digits(cashTender.text)
        .replaceAll('٫', '.')
        .replaceAll('٬', '')
        .replaceAll(',', '.');
    if (!RegExp(r'^\d+(?:\.\d{0,2})?$').hasMatch(normalized)) return null;
    final value = double.tryParse(normalized);
    return value != null && value.isFinite ? value : null;
  }

  double? get collectionAmountValue {
    final normalized = digits(collectionAmount.text)
        .replaceAll('٫', '.')
        .replaceAll('٬', '')
        .replaceAll(',', '.');
    if (!RegExp(r'^\d+(?:\.\d{0,2})?$').hasMatch(normalized)) return null;
    final value = double.tryParse(normalized);
    return value != null && value.isFinite ? value : null;
  }

  num get remainingDue =>
      (invoice?['remaining_amount'] ?? invoice?['payable'] ?? invoice?['total'])
          as num? ??
      0;

  bool moneyMatches(dynamic actual, num expected) =>
      actual is num &&
      actual.isFinite &&
      (actual * 100 - expected * 100).abs() < 0.5;

  num get refundableInstallmentCash => (invoice?['cash_collected'] ?? 0) as num;

  double? get installmentRefundValue {
    final normalized = digits(installmentRefundAmount.text)
        .replaceAll('٫', '.')
        .replaceAll('٬', '')
        .replaceAll(',', '.');
    if (!RegExp(r'^\d+(?:\.\d{0,2})?$').hasMatch(normalized)) return null;
    final value = double.tryParse(normalized);
    return value != null && value.isFinite ? value : null;
  }

  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  bool renewPinAfterRejection(Object error) {
    if (!cashierPinSessionRejected(error) ||
        widget.onPinSessionRejected == null) {
      return false;
    }
    widget.onPinSessionRejected!.call();
    return true;
  }

  String money(dynamic value) => value is num ? value.toStringAsFixed(2) : '—';
  String shiftTime(dynamic raw) {
    final date = DateTime.tryParse('$raw');
    if (date == null) return t('الوقت غير مسجل', 'Time not recorded');
    final labels = MaterialLocalizations.of(context);
    return '${labels.formatMediumDate(date)} · ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }

  Map<String, dynamic>? get invoice => data?['invoice'] is Map
      ? Map<String, dynamic>.from(data!['invoice'] as Map)
      : null;
  List<Map<String, dynamic>> rows(String key) =>
      List<Map<String, dynamic>>.from(data?[key] as List? ?? []);
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void didUpdateWidget(covariant CashierCheckoutPanel old) {
    super.didUpdateWidget(old);
    if (old.bindingRevision != widget.bindingRevision &&
        pending == null &&
        !busy) {
      pointsApproval = null;
      pointsSelectionPending = false;
      visitsApproval = null;
      visitsSelectionPending = false;
      unawaited(load());
    }
  }

  @override
  void dispose() {
    epoch++;
    reason.dispose();
    cashTender.dispose();
    collectionAmount.dispose();
    installmentRefundAmount.dispose();
    for (final c in quantities.values) {
      c.dispose();
    }
    super.dispose();
  }

  String failure(Object e) {
    if (e is CashierCommandNotSent) return e.message;
    if (e is PostgrestException) {
      final message = '${e.message} ${e.details ?? ''} ${e.hint ?? ''}'
          .toLowerCase();
      if (message.contains('prices, stock or classification changed')) {
        return t(
          'لم يُسجّل التحصيل: تغيّر السعر أو المخزون أو التصنيف منذ حفظ المعاينة. حدّث الطلب وراجعه قبل تأكيد جديد.',
          'No payment was recorded: price, stock, or classification changed after the quote was saved. Refresh and review the order before confirming again.',
        );
      }
      if (e.code == '40001' && message.contains('classification')) {
        return t(
          'لم يُسجّل التحصيل: تغيّر التصنيف أو السعر المعتمد. حدّث المسودة وراجعها قبل التأكيد.',
          'No payment was recorded: the approved classification or price changed. Refresh and review the draft before confirming.',
        );
      }
      if (e.code == '40001' || message.contains('data changed')) {
        return t(
          'تغيرت البيانات. حدّثها وراجع المعاينة قبل التأكيد.',
          'Data changed. Refresh and review the preview before confirming.',
        );
      }
      if (message.contains('active owner-reviewed item tax classification')) {
        return t(
          'لا يمكن إصدار الفاتورة: يلزم اعتماد تصنيف ضريبي لكل بند من المالك. هذا مستقل عن ربط ETA.',
          'Invoice cannot be issued: the owner must review a tax classification for each item. This is separate from ETA connectivity.',
        );
      }
      if (message.contains('insufficient stock')) {
        return t(
          'أوقف المالك البيع عند نقص المخزون لهذا الفرع. لم تُسجّل فاتورة أو دفعة؛ راجع سياسة المخزون أو سجّل العجز عبر المسار المعتمد.',
          'The owner has blocked sales during stock shortages for this branch. No invoice or payment was recorded; review the inventory policy or record the shortage through the approved workflow.',
        );
      }
      if (message.contains('insufficient actual stock')) {
        return t(
          'رفض الخادم الطلب بسبب كمية المخزون وقت التسعير. لم تُسجّل فاتورة أو دفعة. حدّث المسودة؛ إذا كانت سياسة الفرع «السماح» فهذا يعني أن نسخة الخادم تحتاج تحديثًا.',
          'The server rejected this quote because of the stock quantity at pricing time. No invoice or payment was recorded. Refresh the draft; if this branch is set to Allow, the server build needs updating.',
        );
      }
      if (message.contains(
        'discount exceeds employee permission or configured limit',
      )) {
        return t(
          'لم يُعتمد الخصم لهذه المسودة أو لم تعد تفاصيله مطابقة. لم يُسجّل تحصيل؛ أعد اعتماد الخصم من نافذة موافقة المدير ثم راجع الإجمالي.',
          'This draft does not have a matching approved discount. No payment was recorded; approve the discount again, then review the total.',
        );
      }
      if (message.contains('offline invoice history adapter is not ready') ||
          message.contains('offline-profile invoice')) {
        return t(
          'ملف العميل التجريبي محفوظ، لكن إصدار الفاتورة له غير متاح حتى يكتمل مسار سجل العملاء دون التطبيق.',
          'The walk-in customer profile is saved, but invoice issuance is unavailable until the offline-customer history path is complete.',
        );
      }
      if (message.contains('current app customer and owned car required')) {
        return t(
          'تعذر إصدار الفاتورة: اربط حساب عميل مؤكدًا وسيارته عبر المسار المعتمد.',
          'Invoice cannot be issued: bind a verified app customer and their car through the approved flow.',
        );
      }
      if (message.contains('assign an active service worker')) {
        return t(
          'تم فصل تعيين العامل عن الفاتورة. يمكن إصدارها الآن؛ عيّن عاملًا مؤهلًا قبل بدء الخدمة لاحتساب العمولة وتسجيل التنفيذ.',
          'Worker assignment is separate from invoice issuance. The invoice can be issued now; assign an eligible worker before service starts to record fulfillment and calculate commission.',
        );
      }
      if (message.contains('cashier permission required') ||
          message.contains('cashier booking-management permission required') ||
          message.contains('explicit booking-management permission required')) {
        return t(
          'لا يملك الموظف صلاحية هذه العملية في هذا الفرع. اطلب من المالك منحه الصلاحية المطلوبة.',
          'This employee lacks permission for this action at this branch. Ask the owner to grant the required permission.',
        );
      }
      if (message.contains('open cashier shift required') ||
          message.contains('authorized open branch shift required') ||
          message.contains('open same-branch cashier shift required')) {
        return t(
          'لا توجد وردية مفتوحة ومصرح بها لهذا الموظف في الفرع. افتح الوردية من شاشة الورديات أولًا.',
          'No authorized open shift exists for this employee at this branch. Open a shift from the shifts screen first.',
        );
      }
      if (message.contains('cashier walk-in service sales are disabled')) {
        return t(
          'البيع المباشر للخدمات غير مفعّل لهذا الفرع. يفعّله المالك من إعدادات الفرع.',
          'Direct service sales are disabled for this branch. The owner can enable them in branch settings.',
        );
      }
      if (message.contains(
        'walk-in service sale requires an open cashier shift',
      )) {
        return t(
          'البيع المباشر للخدمات يتطلب وردية نشطة وصلاحية تحصيل للموظف في هذا الفرع.',
          'A direct service sale requires an active cashier shift and collection permission for this employee at this branch.',
        );
      }
      if (message.contains('vehicle price') ||
          message.contains('vehicle pricing')) {
        return t(
          'سعر الخدمة غير مضبوط لفئة السيارة في هذا الفرع. راجع سعر الخدمة قبل المتابعة.',
          'The service price is not configured for this vehicle class at this branch. Review the service price before continuing.',
        );
      }
    }
    if (e is FormatException) {
      final message = e.message.toLowerCase();
      if (message.contains('services require a confirmed customer')) {
        return t(
          'الخدمات تتطلب ربط العميل وسيارته أولًا. بيع المنتجات وحدها لا يحتاج إلى عميل أو سيارة.',
          'Services require a confirmed customer and vehicle. Product-only sales do not need either.',
        );
      }
      if (message.contains(
        'walk-in service sale requires an enabled owner policy',
      )) {
        return t(
          'البيع المباشر للخدمات غير مفعّل أو لا توجد وردية نشطة بصلاحية التحصيل. راجع إعداد الفرع والوردية.',
          'Direct service sales are disabled or there is no authorized active collection shift. Check branch settings and the shift.',
        );
      }
      if (message.contains('current app customer and owned car')) {
        return t(
          'تعذر إصدار الفاتورة: ملف العميل دون التطبيق غير مفعّل للفوترة بعد. لا يلزم بريد إلكتروني، لكن يلزم إكمال مسار الملف دون التطبيق.',
          'Invoice cannot be issued: walk-in profile invoicing is not enabled yet. An email is not required, but the offline-profile invoice flow must be completed.',
        );
      }
      if (message.contains('choose the centre appointment')) {
        return t(
          'اختر موعد الخدمة بتوقيت الفرع قبل إصدار الفاتورة.',
          'Choose the service appointment in the branch timezone before issuing the invoice.',
        );
      }
    }
    return t(
      'تعذر تأكيد النتيجة. لا تعاود الدفع الآن؛ تحقّق من حالة الفاتورة والمدفوعات قبل إعادة المحاولة.',
      'The result could not be confirmed. Do not pay again yet; check the invoice and payment status before retrying.',
    );
  }

  void resetPreview() {
    preview = null;
    previewLines = [];
    ack = false;
  }

  Future<Map<String, dynamic>> readState() async {
    final result = await widget.gateway.call('get_cashier_checkout_state', {
      'p_branch': widget.branch,
      'p_draft': widget.draft,
    });
    if (result['kind'] != 'cashier_checkout_state_v1' ||
        result['draft_id'] != widget.draft ||
        result['draft_version'] != widget.version ||
        result['branch_id'] != widget.branch) {
      throw StateError('Invalid checkout context');
    }
    return result;
  }

  Future<void> load() async {
    if (!active || pending != null) return;
    final generation = ++epoch;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await readState();
      if (!active || generation != epoch) return;
      final invoiceData = result['invoice'];
      if (invoiceData is Map) {
        widget.onInvoicePaymentUpdated?.call(
          Map<String, dynamic>.from(invoiceData),
        );
      }
      if (invoiceData is Map && invoiceData['payment_status'] == 'paid') {
        try {
          final tender = await widget.gateway.call('get_cashier_cash_tender', {
            'p_invoice': invoiceData['id'],
          });
          if (!active || generation != epoch) return;
          if (tender['exists'] == true) {
            invoiceData['cash_tender'] = tender;
          }
        } catch (_) {
          // Legacy cash payments may predate tender/change evidence. Keep the
          // canonical paid state visible while leaving the extra evidence blank.
        }
      } else if (invoiceData is Map &&
          (invoiceData['payment_status'] == 'unpaid' ||
              invoiceData['payment_status'] == 'partially_paid')) {
        final currentInvoiceId = '${invoiceData['id']}';
        final balance =
            invoiceData['remaining_amount'] ??
            invoiceData['payable'] ??
            invoiceData['total'] ??
            '';
        if (collectionAmountInvoiceId != currentInvoiceId) {
          collectionAmountInvoiceId = currentInvoiceId;
          collectionAmountManuallyEdited = false;
          collectionAmount.text = '$balance';
        } else if (!collectionAmountManuallyEdited) {
          collectionAmount.text = '$balance';
        }
        if (cashTenderInvoiceId != currentInvoiceId) {
          cashTenderInvoiceId = currentInvoiceId;
          cashTenderManuallyEdited = false;
          cashTender.text = '$balance';
        } else if (!cashTenderManuallyEdited) {
          cashTender.text = collectionAmount.text;
        }
      } else if (invoiceData == null) {
        if (!collectionAmountManuallyEdited) {
          collectionAmount.text = widget.draftTotal.toStringAsFixed(2);
        }
        if (!cashTenderManuallyEdited) {
          cashTender.text = collectionAmount.text;
        }
      }
      data = result;
      if (result['state'] == 'issued') widget.onIssued();
      final local = DateTime.parse(result['local_now'] as String)
          .add(const Duration(minutes: 10));
      day ??= DateTime(local.year, local.month, local.day);
      time ??= TimeOfDay.fromDateTime(local);
      final shifts = rows('open_shifts');
      if (result.containsKey('current_shift_id')) {
        final currentShift = result['current_shift_id'];
        shift =
            currentShift is String && shifts.any((s) => s['id'] == currentShift)
            ? currentShift
            : null;
      } else if (!shifts.any((s) => s['id'] == shift)) {
        shift = shifts.length == 1 ? shifts.single['id'] as String : null;
      }
      selected.clear();
      restock.clear();
      resetPreview();
      for (final c in quantities.values) {
        c.dispose();
      }
      quantities.clear();
      for (final row in rows('refundable_lines')) {
        final id = row['line_id'] as String;
        quantities[id] = TextEditingController(text: '1');
        restock[id] = false;
      }
    } catch (e) {
      if (active && generation == epoch) {
        if (!renewPinAfterRejection(e)) {
          error = failure(e);
        }
      }
    } finally {
      if (active && generation == epoch) setState(() => busy = false);
    }
  }

  String digits(String s) =>
      s.trim().replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (m) {
        final c = m[0]!.runes.single;
        return '${c >= 0x6f0 ? c - 0x6f0 : c - 0x660}';
      });
  List<Map<String, dynamic>> refundSelection() {
    final result = <Map<String, dynamic>>[];
    for (final row in rows('refundable_lines')) {
      final id = row['line_id'] as String;
      if (!selected.contains(id)) continue;
      final n = int.tryParse(digits(quantities[id]!.text));
      if (n == null || n < 1 || n > (row['refundable_quantity'] as num)) {
        throw const FormatException('Invalid original quantity');
      }
      result.add({
        'line_id': id,
        'quantity': n,
        'restock': row['item_type'] == 'product' && restock[id] == true,
      });
    }
    if (result.isEmpty) throw const FormatException('Select original lines');
    return result;
  }

  Future<void> previewRefund() async {
    if (!editable || invoice == null) return;
    final generation = ++epoch;
    setState(() {
      busy = true;
      error = null;
      resetPreview();
    });
    try {
      final lines = refundSelection();
      final result = await widget.gateway.call('preview_cashier_refund_lines', {
        'p_invoice': invoice!['id'],
        'p_lines': lines,
      });
      if (!active || generation != epoch) return;
      if (result['quote_only'] != true ||
          result['financial_event_created'] != false ||
          result['amount'] is! num ||
          result['quote_hash'] is! String) {
        throw StateError('Invalid refund preview');
      }
      preview = result;
      previewLines = List<Map<String, dynamic>>.from(
        jsonDecode(jsonEncode(lines)) as List,
      );
    } catch (e) {
      if (active && generation == epoch && !renewPinAfterRejection(e)) {
        error = failure(e);
      }
    } finally {
      if (active && generation == epoch) setState(() => busy = false);
    }
  }

  Future<void> previewInstallmentRefund() async {
    if (!editable || invoice == null) return;
    final amount = installmentRefundValue;
    if (amount == null || amount <= 0 || amount > refundableInstallmentCash) {
      setState(
        () => error = t(
          'أدخل مبلغًا ضمن النقد المحصل وغير المسترد.',
          'Enter an amount within the retained cash collected.',
        ),
      );
      return;
    }
    final generation = ++epoch;
    setState(() {
      busy = true;
      error = null;
      resetPreview();
      ack = false;
    });
    try {
      final result = await widget.gateway.call(
        'preview_cashier_installment_refund',
        {'p_invoice': invoice!['id'], 'p_method': 'cash', 'p_amount': amount},
      );
      if (!active || generation != epoch) return;
      if (result['quote_only'] != true ||
          result['financial_event_created'] != false ||
          result['amount'] is! num ||
          result['quote_hash'] is! String) {
        throw StateError('Invalid installment-return preview');
      }
      preview = result;
    } catch (e) {
      if (active && generation == epoch && !renewPinAfterRejection(e)) {
        error = failure(e);
      }
    } finally {
      if (active && generation == epoch) setState(() => busy = false);
    }
  }

  // A proxy/connection failure may arrive after a committed operation. Only
  // explicit database rejections establish rollback; all other sent requests
  // retain their exact idempotency key and payload for reconciliation.
  bool definiteRejection(Object error) =>
      error is CashierCommandNotSent ||
      (error is PostgrestException &&
          RegExp(r'^(22|23|40|42|55|P0)[0-9A-Z]{3}$')
              .hasMatch(error.code ?? ''));

  Future<void> retryPending() async {
    final original = pending;
    if (original == null || busy || widget.externalBusy || !active) return;
    final kind = original['kind'] as String;
    if (kind != 'issue_cash') {
      await mutate(kind);
      return;
    }

    final params = Map<String, dynamic>.from(original['params'] as Map);
    final generation = ++epoch;
    widget.onMutationBusy(true);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final status = await widget.gateway.call(
        'get_cashier_checkout_request_status',
        {
          'p_branch': widget.branch,
          'p_issue_request': params['p_issue_request'],
          'p_payment_request': params['p_payment_request'],
        },
      );
      if (!active || generation != epoch) return;
      if (status['kind'] != 'cashier_checkout_request_status_v1') {
        throw StateError('Invalid checkout reconciliation response');
      }

      final state = status['state'];
      if (state == 'paid' || state == 'partially_paid') {
        final receipt = status['receipt'];
        if (receipt is! Map) {
          throw StateError('Committed checkout receipt is unavailable');
        }
        setState(() => busy = false);
        widget.onMutationBusy(false);
        await mutate(kind, recoveredResult: Map<String, dynamic>.from(receipt));
        return;
      }
      if (state == 'not_committed' || state == 'invoice_issued_unpaid') {
        // Replaying the immutable request is safe: both server operations are
        // keyed by the original issue/payment IDs and are transactionally
        // idempotent. No new financial identifier is generated here.
        setState(() => busy = false);
        widget.onMutationBusy(false);
        await mutate(kind);
        return;
      }
      throw StateError('Checkout status is not safely recoverable');
    } catch (_) {
      if (active && generation == epoch) {
        setState(() {
          busy = false;
          error = t(
            'تعذر التحقق من حالة العملية؛ لم تُرسل محاولة جديدة. بقي الطلب الأصلي محفوظًا.',
            'Could not verify the request status; no new attempt was sent. The original checkout is still saved.',
          );
        });
        widget.onMutationBusy(true);
      }
    }
  }

  Future<void> mutate(
    String kind, {
    Map<String, dynamic>? stop,
    Map<String, dynamic>? terminal,
    Map<String, dynamic>? recoveredResult,
  }) async {
    if (!active || busy || widget.externalBusy) return;
    // Freeze the customer's reviewed cash values before any network await.
    // A checkout-state refresh must never replace the tender shown in the
    // payment dialog with the amount due while a sale is being committed.
    final requestedCollectionAmount = kind == 'issue_cash'
        ? collectionAmountValue
        : null;
    final requestedCashTender = kind == 'issue_cash' ? cashTenderValue : null;
    final generation = ++epoch;
    widget.onMutationBusy(true);
    setState(() {
      busy = true;
      error = null;
    });
    var sent = false;
    try {
      if ((kind == 'issue' || kind == 'issue_cash') &&
          widget.gateway is CashierCheckoutSessionGateway) {
        await (widget.gateway as CashierCheckoutSessionGateway)
            .ensureCashierPinSession(widget.branch);
        if (!active || generation != epoch) return;
      }
      if (pending == null) {
        Map<String, dynamic> params;
        String name;
        if (kind == 'issue' || kind == 'issue_cash') {
          final current = await readState();
          if (!active || generation != epoch) return;
          if (current['state'] == 'issued') {
            data = current;
            widget.onIssued();
            return;
          }
          final rawBinding = current['binding'];
          final binding = rawBinding is Map
              ? Map<String, dynamic>.from(rawBinding)
              : <String, dynamic>{'state': 'unbound', 'binding_version': 0};
          final subject = binding['subject'];
          final boundCustomer =
              binding['state'] == 'bound' &&
              subject is Map &&
              (subject['kind'] == 'app_customer' ||
                  (subject['kind'] == 'offline_profile' &&
                      current['offline_profile_issue_supported'] == true));
          final noSubjectDirectSale =
              binding['state'] == 'unbound' &&
              (binding['binding_version'] as num? ?? 0) == 0 &&
              subject == null &&
              (!widget.hasServices ||
                  (!scheduleService &&
                      current['cashier_walk_in_services_enabled'] == true &&
                      current['can_collect'] == true &&
                      shift != null));
          if (!boundCustomer && !noSubjectDirectSale) {
            throw const FormatException(
              'Advance service bookings require a confirmed customer and vehicle; direct services and products may be sold without either',
            );
          }
          params = {
            'p_request': newOrderRequestId(),
            'p_branch': widget.branch,
            'p_draft': widget.draft,
            'p_expected_draft_version': widget.version,
            'p_expected_binding_version': binding['binding_version'] ?? 0,
          };
          name = 'issue_cashier_invoice';
          if (widget.hasServices) {
            name = 'issue_cashier_mixed_invoice';
            if (!scheduleService &&
                pointsApproval == null &&
                visitsApproval == null) {
              if (current['cashier_walk_in_services_enabled'] != true ||
                  current['can_collect'] != true ||
                  shift == null) {
                throw const FormatException(
                  'Walk-in service sale requires an enabled owner policy and an authorized open shift',
                );
              }
              // Null is an explicit direct-sale request. The database assigns
              // and stores the authoritative Cairo service time.
              params['p_start'] = null;
            } else {
              if (day == null || time == null) {
                throw const FormatException('Choose the centre appointment');
              }
              final resolved = await widget.gateway.call(
                'resolve_cashier_start_time',
                {
                  'p_branch': widget.branch,
                  'p_day':
                      '${day!.year}-${day!.month.toString().padLeft(2, '0')}-${day!.day.toString().padLeft(2, '0')}',
                  'p_time':
                      '${time!.hour.toString().padLeft(2, '0')}:${time!.minute.toString().padLeft(2, '0')}:00',
                },
              );
              if (!active || generation != epoch) return;
              params['p_start'] = resolved['start_at'];
            }
            if (pointsApproval != null && visitsApproval != null) {
              throw const FormatException('Choose one loyalty method only');
            }
            if (pointsApproval != null) {
              params = {
                'p_request': params['p_request'],
                'p_branch': widget.branch,
                'p_start': params['p_start'],
                'p_reservation': pointsApproval!['reservation_id'],
                'p_consent': pointsApproval!['consent_id'],
              };
              name = 'issue_cashier_points_invoice';
            }
            if (visitsApproval != null) {
              params = {
                'p_request': params['p_request'],
                'p_branch': widget.branch,
                'p_start': params['p_start'],
                'p_group': visitsApproval!['group_id'],
                'p_consent': visitsApproval!['consent_id'],
              };
              name = 'issue_cashier_visit_invoice';
            }
          }
          if (kind == 'issue_cash') {
            final amount = requestedCollectionAmount;
            final tender = requestedCashTender;
            if (shift == null ||
                amount == null ||
                tender == null ||
                amount <= 0 ||
                amount > widget.draftTotal ||
                tender < amount ||
                !widget.issueAllowed ||
                (pointsApproval != null && visitsApproval != null)) {
              throw const FormatException(
                'Review the amount, cash received, shift, and approvals',
              );
            }
            final issueMode = visitsApproval != null
                ? 'visits'
                : pointsApproval != null
                ? 'points'
                : widget.hasServices
                ? (scheduleService ? 'service' : 'walk_in_service')
                : 'product';
            final serviceStart = params['p_start'];
            params = {
              'p_issue_request': params['p_request'],
              'p_payment_request': newOrderRequestId(),
              'p_issue_mode': issueMode,
              'p_branch': widget.branch,
              'p_draft': widget.draft,
              'p_expected_draft_version': current['draft_version'],
              'p_expected_binding_version': binding['binding_version'] ?? 0,
              'p_shift': shift,
              'p_collection_amount': amount,
              'p_cash_tendered': tender,
              'p_service_start': serviceStart,
              'p_reservation': pointsApproval?['reservation_id'],
              'p_consent':
                  pointsApproval?['consent_id'] ??
                  visitsApproval?['consent_id'],
              'p_visit_group': visitsApproval?['group_id'],
            };
            name = 'cashier_checkout_draft_with_cash';
          }
        } else if ((kind == 'stop' || kind == 'stop_unpaid')) {
          if (stop == null) {
            throw const FormatException(
              'Explicit service stop confirmation required',
            );
          }
          name = kind == 'stop_unpaid'
              ? 'cancel_unpaid_cashier_service'
              : 'cancel_cashier_service';
          params = {'p_request': newOrderRequestId(), ...stop};
        } else if (kind == 'terminal') {
          if (terminal == null ||
              shift == null ||
              invoice == null ||
              invoice!['payment_status'] != 'unpaid' ||
              data?['terminal_manual_enabled'] != true) {
            throw const FormatException(
              'Verified receipt and an unpaid invoice required',
            );
          }
          name = 'confirm_cashier_terminal_payment';
          params = {
            'p_request': newOrderRequestId(),
            'p_shift': shift,
            'p_invoice': invoice!['id'],
            'p_expected_amount': invoice!['payable'] ?? invoice!['total'],
            'p_credit_version': invoice!['credit_version'],
            ...terminal,
          };
        } else if (kind == 'cash') {
          if (shift == null ||
              invoice == null ||
              invoice!['payment_status'] != 'unpaid') {
            throw const FormatException(
              'Open shift and unpaid invoice required',
            );
          }
          final adjusted = invoice!['credit_version'] is String;
          final tender = cashTenderValue;
          final due = (invoice!['payable'] ?? invoice!['total']) as num?;
          if (tender == null || due == null || tender < due) {
            throw const FormatException('Cash received must cover the balance');
          }
          name = 'confirm_cashier_cash_payment_with_tender';
          params = {
            'p_request': newOrderRequestId(),
            'p_shift': shift,
            'p_invoice': invoice!['id'],
            'p_cash_tendered': tender,
            if (adjusted) 'p_expected_payable': invoice!['payable'],
            if (adjusted) 'p_credit_version': invoice!['credit_version'],
            if (!adjusted) 'p_expected_payable': null,
            if (!adjusted) 'p_credit_version': null,
          };
        } else if (kind == 'installment_refund') {
          final amount = installmentRefundValue;
          if (shift == null ||
              invoice == null ||
              preview == null ||
              amount == null ||
              amount <= 0 ||
              amount > refundableInstallmentCash ||
              reason.text.trim().length < 5 ||
              !ack) {
            throw const FormatException(
              'Review available cash return and reason',
            );
          }
          name = 'confirm_cashier_installment_refund';
          params = {
            'p_request': newOrderRequestId(),
            'p_shift': shift,
            'p_invoice': invoice!['id'],
            'p_method': 'cash',
            'p_amount': amount,
            'p_reason': reason.text.trim(),
            'p_quote_hash': preview!['quote_hash'],
            'p_qa_simulation': false,
          };
        } else if (kind == 'installment_cash' || kind == 'installment_card') {
          final isCash = kind == 'installment_cash';
          final amount = collectionAmountValue;
          if (shift == null ||
              invoice == null ||
              amount == null ||
              amount <= 0 ||
              amount > remainingDue ||
              (isCash &&
                  (cashTenderValue == null || cashTenderValue! < amount)) ||
              (!isCash &&
                  (terminal == null ||
                      data?['terminal_manual_enabled'] != true))) {
            throw const FormatException(
              'Valid installment and confirmation required',
            );
          }
          name = 'record_cashier_installment';
          params = {
            'p_request': newOrderRequestId(),
            'p_shift': shift,
            'p_invoice': invoice!['id'],
            'p_method': isCash ? 'cash' : 'card_terminal',
            'p_amount': amount,
            'p_cash_tendered': isCash ? cashTenderValue : 0,
            'p_terminal': terminal?['p_terminal'],
            'p_reference': terminal?['p_reference'],
            'p_verified': !isCash,
            'p_language': isCash ? null : terminal?['p_language'],
          };
        } else {
          if (!ack ||
              preview == null ||
              shift == null ||
              reason.text.trim().length < 5) {
            throw const FormatException('Review original refund and reason');
          }
          name = kind == 'refund_terminal'
              ? 'confirm_cashier_terminal_refund'
              : 'confirm_cashier_refund';
          if (kind == 'refund_terminal' && terminal == null) {
            throw const FormatException(
              'Verified external refund receipt required',
            );
          }
          params = {
            'p_request': newOrderRequestId(),
            'p_shift': shift,
            'p_invoice': invoice!['id'],
            'p_lines': previewLines,
            'p_reason': reason.text.trim(),
            'p_quote_hash': preview!['quote_hash'],
            if (kind == 'refund_terminal') ...terminal!,
          };
        }
        pending = Map<String, dynamic>.from(
          jsonDecode(jsonEncode({'kind': kind, 'name': name, 'params': params}))
              as Map,
        );
      }
      sent = true;
      final result =
          recoveredResult ??
          await widget.gateway.call(
            pending!['name'] as String,
            Map<String, dynamic>.from(pending!['params'] as Map),
          );
      if (!active || generation != epoch) return;
      final action = pending!['kind'];
      final params = pending!['params'] as Map;
      if (action == 'issue') {
        if (result['issued'] != true || result['invoice_id'] is! String) {
          throw StateError('Invalid issue receipt');
        }
        widget.onIssued();
      } else if ((action == 'stop' || action == 'stop_unpaid')) {
        if (result['request_id'] != params['p_request'] ||
            result['order_id'] != params['p_order'] ||
            result['status'] != 'cancelled' ||
            result['financial_refund_performed'] != false ||
            (action == 'stop_unpaid' &&
                result['unpaid_credit_applied'] != true)) {
          throw StateError('Invalid service stop receipt');
        }
      } else if (action == 'cash') {
        final expectedTender = params['p_cash_tendered'] as num;
        final expectedDue = (invoice?['payable'] ?? invoice?['total']) as num;
        if (result['invoice_id'] != params['p_invoice'] ||
            result['sale_recorded'] != true ||
            result['payment_id'] != params['p_request'] ||
            !moneyMatches(result['cash_tendered'], expectedTender) ||
            !moneyMatches(result['collected_amount'], expectedDue) ||
            !moneyMatches(
              result['change_given'],
              expectedTender - expectedDue,
            )) {
          throw StateError('Invalid cash receipt');
        }
      } else if (action == 'issue_cash') {
        final expectedAmount = params['p_collection_amount'] as num;
        final expectedTender = params['p_cash_tendered'] as num;
        final status = result['payment_status'];
        final settled = status == 'paid';
        final remaining = result['remaining_amount'];
        if (result['kind'] != 'cashier_draft_cash_checkout_v1' ||
            result['issued'] != true ||
            result['invoice_id'] is! String ||
            result['payment_id'] != params['p_payment_request'] ||
            result['payment_gateway_invoked'] != false ||
            result['sale_recorded'] != settled ||
            (status != 'paid' && status != 'partially_paid') ||
            !moneyMatches(result['cash_tendered'], expectedTender) ||
            !moneyMatches(result['collected_amount'], expectedAmount) ||
            !moneyMatches(
              result['change_given'],
              expectedTender - expectedAmount,
            ) ||
            remaining is! num ||
            !remaining.isFinite ||
            remaining < 0) {
          throw StateError('Invalid atomic cashier cash checkout receipt');
        }
        widget.onInvoicePaymentUpdated?.call({
          'id': result['invoice_id'],
          'payment_status': result['payment_status'],
          'remaining_amount': result['remaining_amount'],
        });
      } else if (action == 'installment_refund') {
        if (result['refund_id'] != params['p_request'] ||
            result['event_type'] != 'collection_refund' ||
            result['sales_refund'] != false ||
            !moneyMatches(result['amount'], params['p_amount'] as num)) {
          throw StateError('Invalid installment return receipt');
        }
      } else if (action == 'installment_cash' || action == 'installment_card') {
        final amount = params['p_amount'] as num;
        final isCash = action == 'installment_cash';
        final totalDue = (invoice?['payable'] ?? invoice?['total']) as num?;
        final previous = result['previously_collected'];
        final collected = result['collected_amount'];
        final remaining = result['remaining_amount'];
        final consistentTotal =
            totalDue != null &&
            previous is num &&
            previous.isFinite &&
            previous >= 0 &&
            collected is num &&
            collected.isFinite &&
            remaining is num &&
            remaining.isFinite &&
            remaining >= 0 &&
            moneyMatches(collected, previous + amount) &&
            moneyMatches(collected + remaining, totalDue);
        final settled = remaining is num && remaining == 0;
        if (result['invoice_id'] != params['p_invoice'] ||
            result['payment_id'] != params['p_request'] ||
            result['method'] != (isCash ? 'cash' : 'card_terminal') ||
            !moneyMatches(result['amount'], amount) ||
            !consistentTotal ||
            result['sale_recorded'] != settled ||
            result['payment_status'] != (settled ? 'paid' : 'partially_paid') ||
            !moneyMatches(
              result['change_given'],
              isCash ? (params['p_cash_tendered'] as num) - amount : 0,
            )) {
          throw StateError('Invalid installment receipt');
        }
        widget.onInvoicePaymentUpdated?.call({
          'id': result['invoice_id'],
          'payment_status': result['payment_status'],
          'remaining_amount': result['remaining_amount'],
        });
      } else if (action == 'terminal') {
        if (result['invoice_id'] != params['p_invoice'] ||
            result['sale_recorded'] != true ||
            result['payment_id'] is! String) {
          throw StateError('Invalid terminal receipt');
        }
      } else if (result['refund_id'] != params['p_request'] ||
          result['invoice_id'] != params['p_invoice']) {
        throw StateError('Invalid refund receipt');
      }
      if (action == 'installment_cash' || action == 'installment_card') {
        collectionAmountManuallyEdited = false;
        cashTenderManuallyEdited = false;
      }
      pending = null;
      resetPreview();
      if (action == 'issue_cash' &&
          result['issued'] == true &&
          result['payment_gateway_invoked'] == false &&
          result['payment_id'] is String) {
        widget.onMutationBusy(false);
        final fullyPaid =
            result['payment_status'] == 'paid' &&
            result['sale_recorded'] == true;
        if (fullyPaid) {
          // The sale RPC is the commit boundary. A parent-managed ticket may
          // close this panel immediately; it must not be followed by a read
          // whose failure could be mistaken for a failed payment.
          widget.onCashSaleCompleted?.call({
            ...Map<String, dynamic>.from(result),
            'invoice_token': invoice?['token'] ?? result['invoice_token'],
            // The invoice is created inside the atomic checkout RPC. The
            // pre-checkout view may still be null; keep the canonical number
            // returned by the server instead of overwriting it with null.
            'invoice_number': result['invoice_number'] ?? invoice?['number'],
            'role': data?['role'],
          });
        }
        if (fullyPaid && widget.cashSaleHandledByParent) return;
        // Keep a partial collection on the original invoice so the remaining
        // balance can be paid. Standalone panels reload to show the canonical
        // server receipt after a full sale.
        await load();
        return;
      }
      await load();
      widget.onMutationBusy(false);
    } catch (e) {
      if (active && generation == epoch) {
        if (renewPinAfterRejection(e)) {
          pending = null;
          widget.onMutationBusy(false);
        } else if (definiteRejection(e) || !sent) {
          pending = null;
          error = failure(e);
        } else {
          error = t(
            'لم تتضح نتيجة الطلب. أعد نفس الطلب دون تغيير بياناته.',
            'The result is uncertain. Retry the same request without changing its details.',
          );
        }
      }
    } finally {
      if (active && generation == epoch) {
        setState(() => busy = false);
        widget.onMutationBusy(pending != null);
      }
    }
  }

  Future<void> requestServiceStop(Map<String, dynamic> row) async {
    if (!editable ||
        (row['can_cancel'] != true && row['can_cancel_unpaid'] != true)) {
      return;
    }
    final unpaid = row['can_cancel_unpaid'] == true;
    final confirmed = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => _ServiceStopDialog(
        ar: ar,
        unpaidAmount: unpaid
            ? money(row['unpaid_credit_preview_amount'])
            : null,
        physicalRequired: row['physical_clearance_required'] == true,
      ),
    );
    if (!active || !editable || confirmed == null) return;
    await mutate(
      unpaid ? 'stop_unpaid' : 'stop',
      stop: {
        'p_order': row['order_id'],
        'p_expected_status': row['status'],
        ...confirmed,
      },
    );
  }

  Future<void> pickDay() async {
    if (!editable || data == null) return;
    final first = DateTime.parse(data!['local_today'] as String);
    final initial = day != null && day!.isAfter(first) ? day! : first;
    final result = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: DateTime(first.year + 2, 12, 31),
    );
    if (active && result != null) setState(() => day = result);
  }

  Future<void> pickTime() async {
    if (!editable) return;
    final result = await showTimePicker(
      context: context,
      initialTime: time ?? const TimeOfDay(hour: 9, minute: 0),
    );
    if (active && result != null) setState(() => time = result);
  }

  Future<void> verifyTerminalReceipt({bool forRefund = false}) async {
    if (!editable || data?['terminal_manual_enabled'] != true) return;
    final terminal = TextEditingController(),
        reference = TextEditingController();
    var checked = false;
    final evidence = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(
            forRefund
                ? t('تأكيد إيصال استرداد البطاقة', 'Verify card refund receipt')
                : t(
                    'تأكيد إيصال ماكينة البطاقة',
                    'Verify card terminal receipt',
                  ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${t(forRefund ? 'مبلغ الاسترداد' : 'المبلغ المطلوب تحصيله', forRefund ? 'Refund amount' : 'Amount to collect')}: ${money(forRefund ? (preview?['amount'] ?? 0) : (collectionAmountValue ?? remainingDue))} EGP',
              ),
              Text(
                t(
                  forRefund
                      ? 'نفّذ الاسترداد على الماكينة وتحقق من إيصال نجاحه أولًا. لا تدخل بيانات البطاقة.'
                      : 'نفّذ الدفع على الماكينة وتحقق من نجاحه وإيصالها أولًا. لا تدخل بيانات البطاقة.',
                  forRefund
                      ? 'Complete the refund on the terminal and verify its successful receipt first. Do not enter card details.'
                      : 'Complete payment on the terminal and verify its successful receipt first. Do not enter card details.',
                ),
              ),
              if (!forRefund)
                TextField(
                  key: const ValueKey('terminal-receipt-terminal-id'),
                  controller: terminal,
                  onChanged: (_) => update(() {}),
                  decoration: InputDecoration(
                    labelText: t('معرّف الماكينة', 'Terminal ID'),
                  ),
                ),
              TextField(
                key: const ValueKey('terminal-receipt-reference'),
                controller: reference,
                onChanged: (_) => update(() {}),
                decoration: InputDecoration(
                  labelText: t(
                    'مرجع العملية في الإيصال',
                    'Receipt transaction reference',
                  ),
                ),
              ),
              CheckboxListTile(
                value: checked,
                onChanged: (value) => update(() => checked = value == true),
                title: Text(
                  t(
                    forRefund
                        ? 'تحققت من نجاح الاسترداد وإيصال الماكينة'
                        : 'تحققت من نجاح العملية وإيصال الماكينة',
                    forRefund
                        ? 'I verified successful refund and the terminal receipt'
                        : 'I verified successful payment and the terminal receipt',
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed:
                  checked &&
                      (forRefund ||
                          RegExp(r'^[A-Za-z0-9_-]{2,60}$')
                              .hasMatch(terminal.text.trim())) &&
                      RegExp(r'^[A-Za-z0-9._-]{4,80}$')
                          .hasMatch(reference.text.trim()) &&
                      !RegExp(r'[0-9]{12}').hasMatch(reference.text)
                  ? () => Navigator.pop(dialogContext, <String, dynamic>{
                      if (!forRefund) 'p_terminal': terminal.text.trim(),
                      'p_reference': reference.text.trim(),
                      'p_verified': true,
                      'p_language': ar ? 'ar' : 'en',
                    })
                  : null,
              child: Text(
                forRefund
                    ? t('تسجيل الاسترداد المؤكد', 'Record verified refund')
                    : t('تسجيل الدفع المؤكد', 'Record verified payment'),
              ),
            ),
          ],
        ),
      ),
    );
    // Controllers belong to the dialog route until its exit animation completes.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    terminal.dispose();
    reference.dispose();
    if (evidence != null && active) {
      await mutate(
        forRefund
            ? 'refund_terminal'
            : (collectionAmountValue != remainingDue ||
                      (invoice?['payment_parts'] as List? ?? []).isNotEmpty
                  ? 'installment_card'
                  : 'terminal'),
        terminal: evidence,
      );
    }
  }

  Future<void> openWork(String id) async {
    if (!editable || widget.onOpenWork == null) return;
    await widget.onOpenWork!(id);
    if (active) await load();
  }

  @override
  Widget build(BuildContext context) => showDetailedActions
      ? SingleChildScrollView(child: _buildDetailedCheckout(context))
      : widget.compactPayment
      ? _buildCompactPayment(context)
      : _buildDetailedCheckout(context);

  Widget _buildCompactPayment(BuildContext context) {
    final inv = invoice;
    final width = MediaQuery.sizeOf(context).width;
    // A partial installment is not a completed sale. Keep the tender controls
    // available so the cashier can collect the remaining balance.
    final paid = isFullyPaid;
    final due = inv == null ? widget.draftTotal : remainingDue;
    final tileSize = ((width < 620 ? width - 96 : 400) / 4)
        .clamp(width < 620 ? 62.0 : 60.0, width < 620 ? 66.0 : 66.0)
        .toDouble();
    final canConfirm = paymentMode == 'cash'
        ? canConfirmNewCash || canConfirmInvoiceCash
        : paymentMode == 'pay_later'
        ? canIssueUnpaid
        : paymentMode == 'card'
        ? canUseCard &&
              (invoice == null
                  ? canIssueUnpaid
                  : shift != null &&
                        collectionAmountValue != null &&
                        collectionAmountValue! > 0 &&
                        collectionAmountValue! <= remainingDue)
        : false;
    final blocker = paid ? '' : paymentBlocker();

    Widget methodTiles({required bool twoByTwo}) {
      final methods = <Widget>[
        _paymentMethodTile(
          mode: 'cash',
          title: t('نقدي', 'Cash'),
          subtitle: t('متاح', 'Ready'),
          icon: Icons.payments_outlined,
          enabled: true,
          size: twoByTwo ? 110 : tileSize,
        ),
        _paymentMethodTile(
          mode: 'card',
          title: t('Visa / Card', 'Visa / Card'),
          subtitle: t('بطاقة', 'Card'),
          icon: Icons.credit_card_outlined,
          enabled: canUseCard,
          size: twoByTwo ? 110 : tileSize,
        ),
        _paymentMethodTile(
          mode: 'split',
          title: t('مختلط', 'Split'),
          subtitle: t('دفع مختلط', 'Split payment'),
          icon: Icons.call_split_rounded,
          enabled: canUseSplit,
          size: twoByTwo ? 110 : tileSize,
        ),
        _paymentMethodTile(
          mode: 'pay_later',
          title: t('آجل', 'Pay Later'),
          subtitle: t('دون تحصيل', 'No collection'),
          icon: Icons.schedule_outlined,
          enabled: canIssueUnpaid,
          size: twoByTwo ? 110 : tileSize,
        ),
      ];
      if (twoByTwo) {
        return GridView.count(
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 1,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: methods,
        );
      }
      return Wrap(spacing: 6, runSpacing: 4, children: methods);
    }

    Widget quickAmounts() => Wrap(
      spacing: 5,
      runSpacing: 4,
      alignment: WrapAlignment.center,
      children: [
        for (final amount in _quickCashAmounts(due).take(4))
          ActionChip(
            key: ValueKey('cashier_payment_quick_${_quickCashKey(amount)}'),
            visualDensity: VisualDensity.compact,
            label: Text(
              _quickCashKey(amount).replaceAll('_', '.'),
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
            onPressed: editable
                ? () =>
                      _setCashTender(_quickCashKey(amount).replaceAll('_', '.'))
                : null,
          ),
      ],
    );

    Widget totalCard({bool compact = false}) => Container(
      key: const ValueKey('cashier_payment_total_card'),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 14,
        vertical: compact ? 6 : 10,
      ),
      decoration: BoxDecoration(
        color: const Color(0xffeef3f8),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xffd4af37), width: 1.2),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              t('إجمالي الفاتورة', 'Invoice total'),
              style: const TextStyle(
                color: Color(0xff4e6074),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            '${money(inv?['total'] ?? widget.draftTotal)} EGP',
            key: const ValueKey('cashier_payment_total'),
            textDirection: TextDirection.ltr,
            style: TextStyle(
              fontSize: compact ? 22 : 27,
              fontWeight: FontWeight.w900,
              color: const Color(0xff071a36),
            ),
          ),
        ],
      ),
    );

    Widget tenderField() => TextFormField(
      key: const ValueKey('checkout_new_cash_tender'),
      controller: cashTender,
      enabled: editable && paymentMode == 'cash',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
      decoration: InputDecoration(
        labelText: t('المبلغ المستلم', 'Amount received'),
        suffixText: 'EGP',
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      ),
      onChanged: (_) {
        cashTenderManuallyEdited = true;
        _syncCollectedAmountFromTender();
        setState(() {});
      },
    );

    Widget changeDisplay({bool compact = false}) => Text(
      '${t('الباقي للعميل', 'Change for customer')}: ${money(((cashTenderValue ?? 0) - (collectionAmountValue ?? 0)).clamp(0, double.infinity))} EGP',
      key: const ValueKey('cashier_payment_change'),
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: compact ? 12 : 14,
        color: const Color(0xff174b83),
        fontWeight: FontWeight.w800,
      ),
    );

    Widget blockerDisplay() => blocker.isEmpty
        ? const SizedBox.shrink()
        : Container(
            key: const ValueKey('cashier_payment_block_reason'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xfffff5e6),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: const Color(0xffe5c37a)),
            ),
            child: Text(
              blocker,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: Color(0xff6e4a00)),
            ),
          );

    Widget confirmationButton() => Center(
      child: SizedBox(
        width: paymentMode == 'cash' ? 280 : 320,
        height: width < 620 ? 40 : 46,
        child: FilledButton.icon(
          key: const ValueKey('cashier_payment_confirm'),
          onPressed: !busy && canConfirm ? _confirmSelectedPayment : null,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xffb18a16),
            foregroundColor: const Color(0xff071a36),
            disabledBackgroundColor: const Color(0xffe1e4e8),
            disabledForegroundColor: const Color(0xff626d79),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          icon: busy
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check_circle_outline),
          label: Text(
            paymentMode == 'pay_later'
                ? t(
                    'إصدار الفاتورة دون تحصيل',
                    'Issue invoice without collection',
                  )
                : paymentMode == 'card'
                ? t('متابعة البطاقة', 'Continue with card')
                : t('تأكيد الدفع وإصدار الفاتورة', 'Confirm & issue receipt'),
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
        ),
      ),
    );

    if (paid && inv != null) {
      return Focus(
        autofocus: true,
        onKeyEvent: _handleCheckoutKeyboard,
        child: Card(
          key: const ValueKey('cashier_checkout_panel'),
          child: Padding(
            padding: EdgeInsets.all(width < 620 ? 6 : 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  totalCard(compact: width < 620),
                  SizedBox(height: width < 620 ? 1 : 8),
                  Icon(
                    Icons.check_circle,
                    size: width < 620 ? 26 : 36,
                    color: Color(0xff23834a),
                  ),
                  SizedBox(height: width < 620 ? 1 : 8),
                  Text(
                    inv['payment_status'] == 'paid'
                        ? t(
                            'تم التحصيل وإصدار الإيصال',
                            'Payment received and receipt issued',
                          )
                        : t(
                            'تم تسجيل الدفعة الجزئية',
                            'Partial payment recorded',
                          ),
                    key: const ValueKey('cashier_payment_success_receipt'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: width < 620 ? 15 : 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  SizedBox(height: width < 620 ? 1 : 4),
                  Text(
                    '${inv['number'] ?? ''} · ${money(inv['total'])} EGP',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (inv['payment_status'] == 'partially_paid')
                    Text(
                      '${t('المتبقي', 'Remaining')}: ${money(remainingDue)} EGP',
                    ),
                  SizedBox(height: width < 620 ? 5 : 12),
                  if (widget.onOpenInvoice != null)
                    OutlinedButton.icon(
                      key: const ValueKey('cashier_payment_receipt_reprint'),
                      onPressed: editable && data?['role'] is String
                          ? () => widget.onOpenInvoice!(
                              inv['token'] as String,
                              data!['role'] as String,
                            )
                          : null,
                      icon: const Icon(Icons.receipt_long_outlined, size: 18),
                      label: Text(
                        t(
                          'عرض الإيصال / إعادة الطباعة',
                          'View receipt / reprint',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: width < 620 ? 12 : 14),
                      ),
                      style: OutlinedButton.styleFrom(
                        visualDensity: width < 620
                            ? VisualDensity.compact
                            : VisualDensity.standard,
                        padding: EdgeInsets.symmetric(
                          horizontal: width < 620 ? 10 : 16,
                          vertical: width < 620 ? 4 : 10,
                        ),
                      ),
                    ),
                  SizedBox(
                    height: width < 620 ? 28 : 48,
                    child: IconButton(
                      key: const ValueKey('cashier_payment_details'),
                      tooltip: t('عمليات الفاتورة', 'Invoice actions'),
                      onPressed: () =>
                          setState(() => showDetailedActions = true),
                      padding: width < 620 ? EdgeInsets.zero : null,
                      constraints: width < 620
                          ? const BoxConstraints.tightFor(width: 28, height: 28)
                          : null,
                      icon: const Icon(Icons.more_horiz),
                    ),
                  ),
                  if (busy) const LinearProgressIndicator(),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Focus(
      autofocus: true,
      onKeyEvent: _handleCheckoutKeyboard,
      child: Card(
        key: const ValueKey('cashier_checkout_panel'),
        child: Padding(
          padding: EdgeInsets.all(width < 620 ? 8 : 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 600;
              final availableHeight = constraints.maxHeight;
              final keySize = ((availableHeight - (wide ? 350 : 400)) / 4)
                  .clamp(width < 620 ? 35.0 : 38.0, 56.0)
                  .toDouble();
              final methods = methodTiles(twoByTwo: wide);
              final quick = quickAmounts();
              final cashEntry = Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  tenderField(),
                  const SizedBox(height: 4),
                  quick,
                  const SizedBox(height: 3),
                  _cashKeypad(keySize),
                  changeDisplay(compact: !wide),
                ],
              );
              final helper = paymentMode == 'card'
                  ? t('Visa / Card', 'Visa / Card')
                  : paymentMode == 'split'
                  ? t('دفع مختلط', 'Split payment')
                  : paymentMode == 'pay_later'
                  ? t('دفع آجل', 'Pay Later')
                  : t('نقدي', 'Cash');
              return Column(
                children: [
                  if (busy) const LinearProgressIndicator(minHeight: 2),
                  const SizedBox(height: 6),
                  if (wide)
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              children: [
                                totalCard(compact: true),
                                const SizedBox(height: 10),
                                Expanded(child: methods),
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Text(
                                    '${t('طريقة الدفع', 'Payment method')}: $helper',
                                    key: const ValueKey(
                                      'cashier_payment_method_summary',
                                    ),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (blocker.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: blockerDisplay(),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          const VerticalDivider(width: 1, thickness: 1),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (paymentMode == 'cash')
                                  cashEntry
                                else ...[
                                  if (paymentMode == 'card' && canUseCard)
                                    changeDisplay(),
                                  if (paymentMode == 'pay_later')
                                    Text(
                                      t(
                                        'لن يتم تسجيل أي تحصيل الآن.',
                                        'No payment will be collected now.',
                                      ),
                                    ),
                                  if (paymentMode == 'split') blockerDisplay(),
                                  const Spacer(),
                                ],
                                const SizedBox(height: 5),
                                confirmationButton(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Expanded(
                      child: Column(
                        children: [
                          totalCard(compact: true),
                          const SizedBox(height: 4),
                          methods,
                          const SizedBox(height: 3),
                          if (paymentMode == 'cash') ...[
                            const SizedBox(height: 1),
                            tenderField(),
                            quick,
                            _cashKeypad(keySize),
                            changeDisplay(compact: true),
                          ] else if (paymentMode == 'pay_later')
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                t(
                                  'لن يتم تسجيل أي تحصيل الآن.',
                                  'No payment will be collected now.',
                                ),
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: blockerDisplay(),
                            ),
                          if (blocker.isNotEmpty && paymentMode == 'cash')
                            blockerDisplay(),
                          const Spacer(),
                          confirmationButton(),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildDetailedCheckout(BuildContext context) {
    final inv = invoice;
    final bound = data?['binding'] is Map ? (data!['binding'] as Map) : null;
    final subjectKind = (bound?['subject'] as Map?)?['kind'];
    final customerBound =
        bound?['state'] == 'bound' &&
        (subjectKind == 'app_customer' || subjectKind == 'offline_profile');
    final appCustomer =
        bound?['state'] == 'bound' &&
        (subjectKind == 'app_customer' ||
            (subjectKind == 'offline_profile' &&
                data?['offline_profile_issue_supported'] == true));
    return Focus(
      autofocus: true,
      onKeyEvent: _handleCheckoutKeyboard,
      child: Card(
        key: const ValueKey('cashier_checkout_panel'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  key: const ValueKey('cashier_payment_back_to_compact'),
                  onPressed: () => setState(() => showDetailedActions = false),
                  icon: const Icon(Icons.arrow_back),
                  label: Text(t('العودة إلى نافذة الدفع', 'Back to payment')),
                ),
              ),
              Text(
                t('إتمام البيع والفاتورة', 'Checkout and invoice'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (busy) const LinearProgressIndicator(),
              if (error != null) Text(error!),
              if (inv != null &&
                  (inv['payment_status'] == 'paid' ||
                      inv['payment_status'] == 'partially_paid'))
                Container(
                  key: const ValueKey('cashier_payment_success_receipt'),
                  margin: const EdgeInsets.only(top: 8, bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xffe7f5ec),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xff9bc9aa)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.check_circle, color: Color(0xff207343)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              inv['payment_status'] == 'paid'
                                  ? t(
                                      'تم التحصيل وإصدار الإيصال',
                                      'Payment received and receipt issued',
                                    )
                                  : t(
                                      'تم تسجيل الدفعة وإصدار الفاتورة',
                                      'Payment recorded and invoice issued',
                                    ),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              '${inv['number'] ?? ''} · ${money(inv['total'])} EGP',
                              key: const ValueKey(
                                'cashier_payment_success_summary',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              OutlinedButton(
                onPressed: editable ? load : null,
                child: Text(t('تحديث بيانات البيع', 'Refresh checkout')),
              ),
              if (pending != null)
                FilledButton(
                  key: const ValueKey('checkout_retry'),
                  onPressed: !busy && !widget.externalBusy
                      ? retryPending
                      : null,
                  child: Text(
                    t('إعادة نفس طلب البيع', 'Retry the same checkout request'),
                  ),
                ),
              if (data != null && inv == null) ...[
                if (widget.inventoryShortageWarning)
                  Container(
                    key: const ValueKey('cashier_inventory_shortage_warning'),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      t(
                        'تنبيه: بعض المنتجات تتجاوز المخزون المتاح. يمكن متابعة البيع وفق سياسة الفرع، وسيصل تنبيه للمالك ويُسجل العجز.',
                        'Warning: one or more products exceed available stock. Sale may continue under this branch policy; the owner will be notified and the deficit recorded.',
                      ),
                    ),
                  ),
                if (!widget.issueAllowed)
                  Text(
                    ar
                        ? (widget.issueBlockedMessageAr ??
                              'هذه معاينة فقط؛ إصدار الفاتورة والتحصيل غير متاحين قبل مراجعة السعر والتصنيف والصلاحيات.')
                        : (widget.issueBlockedMessageEn ??
                              'This is a quote only; invoice issuance and collection remain unavailable until price, classification and permissions are reviewed.'),
                    key: const ValueKey('checkout_issue_blocked_reason'),
                  ),
                if (!appCustomer && subjectKind != 'offline_profile')
                  Text(
                    t(
                      'أكد حساب العميل وسيارته أولًا. إصدار الملف بدون تطبيق ينتظر ربط تاريخه.',
                      'Confirm the app customer and car first. Offline-profile issuance awaits its history integration.',
                    ),
                  ),
                if (widget.hasServices) ...[
                  SegmentedButton<bool>(
                    key: const ValueKey('cashier_service_sale_mode'),
                    segments: [
                      ButtonSegment<bool>(
                        value: false,
                        icon: const Icon(Icons.directions_car_outlined),
                        label: Text(t('مباشر الآن', 'Walk-in now')),
                      ),
                      ButtonSegment<bool>(
                        value: true,
                        icon: const Icon(Icons.event_available_outlined),
                        label: Text(t('موعد مسبق', 'Advance booking')),
                      ),
                    ],
                    selected: {scheduleService},
                    onSelectionChanged: editable
                        ? (values) => setState(() {
                            scheduleService = values.single;
                            if (!scheduleService) {
                              pointsApproval = null;
                              visitsApproval = null;
                              pointsSelectionPending = false;
                              visitsSelectionPending = false;
                            }
                          })
                        : null,
                  ),
                  if (!scheduleService)
                    Text(
                      t(
                        'سيحدد الخادم وقت الخدمة والمعاملة بتوقيت الفرع. البيع المباشر يحتاج تفعيل المالك ووردية تحصيل نشطة؛ قيود الساعات والسعة تخص المواعيد المسبقة.',
                        'The server records the service and transaction time in the branch timezone. Walk-in sales require owner enablement and an active collection shift; opening hours and capacity checks apply to advance bookings.',
                      ),
                      key: const ValueKey('cashier_walk_in_server_time_notice'),
                    ),
                  if (scheduleService) ...[
                    Text(
                      t(
                            'موعد الخدمات بتوقيت المركز: ',
                            'Service appointment in centre timezone: ',
                          ) +
                          (data!['time_zone'] == 'Africa/Cairo'
                              ? t('القاهرة', 'Cairo')
                              : '${data!['time_zone']}'),
                    ),
                    OutlinedButton(
                      key: const ValueKey('cashier_appointment_date'),
                      onPressed: editable ? pickDay : null,
                      child: Text(
                        day == null
                            ? t('اختيار التاريخ', 'Choose date')
                            : MaterialLocalizations.of(context)
                                  .formatMediumDate(day!),
                      ),
                    ),
                    OutlinedButton(
                      key: const ValueKey('cashier_appointment_time'),
                      onPressed: editable ? pickTime : null,
                      child: Text(
                        time == null
                            ? t('اختيار الوقت', 'Choose time')
                            : time!.format(context),
                      ),
                    ),
                    Text(
                      t(
                        'لن تُصدر الفاتورة إذا تعارض الموعد أو تجاوز ساعات العمل والسعة.',
                        'The invoice cannot be issued if the appointment conflicts or exceeds hours or capacity.',
                      ),
                    ),
                  ],
                ],
                if (widget.hasServices && customerBound)
                  Padding(
                    key: widget.loyaltyAnchor,
                    padding: EdgeInsets.zero,
                    child: CashierPointsVerbalPanel(
                      key: ValueKey(
                        'points-${widget.draft}-${widget.version}-${widget.bindingRevision}',
                      ),
                      gateway: widget.gateway,
                      branch: widget.branch,
                      draft: widget.draft,
                      disabled:
                          !editable ||
                          visitsApproval != null ||
                          visitsSelectionPending,
                      onSelectionPending: (v) {
                        if (active) setState(() => pointsSelectionPending = v);
                      },
                      onApproval: (v) {
                        if (active) {
                          setState(() {
                            pointsApproval = v;
                            if (v != null) scheduleService = true;
                          });
                        }
                      },
                      onBusy: (v) {
                        if (active) {
                          setState(() => busy = v);
                          widget.onMutationBusy(v);
                        }
                      },
                    ),
                  ),
                if (widget.hasServices && appCustomer)
                  CashierVisitsVerbalPanel(
                    key: ValueKey(
                      'visits-${widget.branch}-${widget.draft}-${widget.version}-${widget.bindingRevision}-${identityHashCode(widget.gateway)}',
                    ),
                    gateway: widget.gateway,
                    branch: widget.branch,
                    draft: widget.draft,
                    disabled:
                        !editable ||
                        pointsApproval != null ||
                        pointsSelectionPending,
                    onSelectionPending: (v) {
                      if (active) setState(() => visitsSelectionPending = v);
                    },
                    onApproval: (v) {
                      if (active) {
                        setState(() {
                          visitsApproval = v;
                          if (v != null) scheduleService = true;
                        });
                      }
                    },
                    onBusy: (v) {
                      if (active) {
                        setState(() => busy = v);
                        widget.onMutationBusy(v);
                      }
                    },
                  ),
                DropdownButtonFormField<String>(
                  key: const ValueKey('checkout_new_payment_method'),
                  initialValue: 'cash',
                  decoration: InputDecoration(
                    labelText: t('طريقة الدفع', 'Payment method'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'cash',
                      child: Text(t('نقدي', 'Cash')),
                    ),
                    DropdownMenuItem(
                      value: 'card',
                      enabled: false,
                      child: Text(t('بطاقة (غير مفعلة)', 'Card (not enabled)')),
                    ),
                  ],
                  onChanged: null,
                ),
                DropdownButtonFormField<String>(
                  key: const ValueKey('checkout_new_shift'),
                  isExpanded: true,
                  initialValue: shift,
                  decoration: InputDecoration(
                    labelText: t('وردية التحصيل', 'Collection shift'),
                  ),
                  items: [
                    for (final row in rows('open_shifts'))
                      DropdownMenuItem(
                        value: row['id'] as String,
                        child: Text(
                          '${row['cashier_name']} · ${shiftTime(row['opened_local'])}',
                        ),
                      ),
                  ],
                  onChanged: editable
                      ? (value) => setState(() => shift = value)
                      : null,
                ),
                if (rows('open_shifts').isEmpty)
                  Text(
                    t(
                      'افتح وردية كاشير قبل التحصيل.',
                      'Open a cashier shift before collection.',
                    ),
                  ),
                TextFormField(
                  key: const ValueKey('checkout_new_collection_amount'),
                  controller: collectionAmount,
                  enabled: editable && shift != null,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: t('المبلغ المطلوب تحصيله الآن', 'Collect now'),
                    suffixText: 'EGP',
                  ),
                  onChanged: (_) {
                    if (!cashTenderManuallyEdited) {
                      cashTender.text = collectionAmount.text;
                    }
                    collectionAmountManuallyEdited = true;
                    setState(() {});
                  },
                ),
                TextFormField(
                  key: const ValueKey('checkout_new_cash_tender'),
                  controller: cashTender,
                  enabled: editable && shift != null,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: t('المبلغ المستلم نقدًا', 'Cash received'),
                    suffixText: 'EGP',
                  ),
                  onChanged: (_) {
                    cashTenderManuallyEdited = true;
                    setState(() {});
                  },
                ),
                if (collectionAmountValue != null) ...[
                  _quickCashPad('checkout_new_cash', collectionAmountValue!),
                  _cashAmountPad('checkout_new_cash'),
                ],
                Text(
                  '${t('الباقي للعميل', 'Change for customer')}: ${money(((cashTenderValue ?? 0) - (collectionAmountValue ?? 0)).clamp(0, double.infinity))} EGP',
                  key: const ValueKey('checkout_new_cash_change_preview'),
                ),
                FilledButton(
                  key: const ValueKey('checkout_issue_cash'),
                  onPressed: canConfirmNewCash
                      ? () => mutate('issue_cash')
                      : null,
                  child: Text(
                    t(
                      'تأكيد النقد وإصدار الفاتورة',
                      'Confirm cash & issue invoice',
                    ),
                  ),
                ),
                Text(
                  t(
                    'إصدار الفاتورة دون تحصيل متاح كخيار مستقل للدفع لاحقًا.',
                    'Issue without collection remains available separately for pay-later sales.',
                  ),
                ),
                FilledButton(
                  key: const ValueKey('checkout_issue'),
                  onPressed:
                      editable &&
                          widget.issueAllowed &&
                          appCustomer &&
                          !pointsSelectionPending &&
                          !visitsSelectionPending
                      ? () => mutate('issue')
                      : null,
                  child: Text(
                    t(
                      'إصدار فاتورة آجلة دون تحصيل (اختياري)',
                      'Issue unpaid invoice (optional)',
                    ),
                  ),
                ),
              ],
              if (inv != null) ...[
                Text('${inv['number']}'),
                Text(
                  '${t('إجمالي الفاتورة', 'Invoice total')}: ${money(inv['total'])} EGP',
                ),
                Text(
                  '${t('حالة الدفع', 'Payment status')}: ${invoiceState(inv['payment_status'], ar)}',
                ),
                if (inv['payment_method'] is String)
                  Text(
                    '${t('وسيلة الدفع', 'Payment method')}: ${invoiceState(inv['payment_method'], ar)}',
                  ),
                Text(
                  '${t('المبلغ المسترد', 'Refunded amount')}: ${money(inv['refunded_amount'])} EGP',
                ),
                if (widget.onOpenInvoice != null)
                  OutlinedButton(
                    onPressed: editable
                        ? () => widget.onOpenInvoice!(
                            inv['token'] as String,
                            data!['role'] as String,
                          )
                        : null,
                    child: Text(
                      t(
                        'عرض الفاتورة وتنزيل PDF',
                        'View invoice and download PDF',
                      ),
                    ),
                  ),
                Text(
                  t(
                    'الدفع الإلكتروني غير متاح حاليًا.',
                    'Electronic payment is currently unavailable.',
                  ),
                ),
                DropdownButtonFormField<String>(
                  key: ValueKey(
                    rows('open_shifts').map((e) => e['id']).join(','),
                  ),
                  isExpanded: true,
                  initialValue: shift,
                  decoration: InputDecoration(
                    labelText: t(
                      'وردية التحصيل والاسترداد',
                      'Collection and refund shift',
                    ),
                  ),
                  items: [
                    for (final row in rows('open_shifts'))
                      DropdownMenuItem(
                        value: row['id'] as String,
                        child: Text(
                          '${row['cashier_name']} · ${shiftTime(row['opened_local'])}',
                        ),
                      ),
                  ],
                  onChanged: editable ? (v) => setState(() => shift = v) : null,
                ),
                if (rows('open_shifts').isEmpty)
                  Text(
                    t(
                      'افتح وردية كاشير قبل التحصيل أو الاسترداد.',
                      'Open a cashier shift before collection or refund.',
                    ),
                  ),
                if (widget.onManageShifts != null)
                  TextButton(
                    onPressed: editable
                        ? () async {
                            await widget.onManageShifts!(
                              data!['role'] as String,
                            );
                            if (active) await load();
                          }
                        : null,
                    child: Text(
                      t('إدارة ورديات الكاشير', 'Manage cashier shifts'),
                    ),
                  ),
                if (inv['credit_version'] is String) ...[
                  Text(
                    '${t('قيمة الفاتورة الأصلية', 'Original invoice total')}: ${money(inv['total'])} EGP',
                  ),
                  Text(
                    '${t('تسويات الخدمات غير المدفوعة', 'Unpaid service credits')}: ${money(inv['unpaid_credit_amount'])} EGP',
                  ),
                  Text(
                    '${t('المستحق بعد التسويات', 'Amount due after credits')}: ${money(inv['payable'])} EGP',
                  ),
                ],
                if (inv['payment_status'] == 'unpaid' ||
                    inv['payment_status'] == 'partially_paid') ...[
                  if (inv['payment_status'] == 'partially_paid')
                    Text(
                      '${t('المحصل حتى الآن', 'Collected so far')}: ${money(inv['collected_amount'])} EGP · ${t('المتبقي', 'Remaining')}: ${money(remainingDue)} EGP',
                      key: const ValueKey('checkout_partial_balance'),
                    ),
                  TextFormField(
                    key: const ValueKey('checkout_collection_amount'),
                    controller: collectionAmount,
                    enabled: editable && shift != null,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: t(
                        'مبلغ الدفعة الحالية',
                        'Amount for this payment',
                      ),
                      suffixText: 'EGP',
                    ),
                    onChanged: (_) {
                      if (!cashTenderManuallyEdited) {
                        cashTender.text = collectionAmount.text;
                      }
                      collectionAmountManuallyEdited = true;
                      setState(() {});
                    },
                  ),
                  TextFormField(
                    key: const ValueKey('checkout_cash_tender'),
                    controller: cashTender,
                    enabled: editable && shift != null,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: t('المبلغ المستلم نقدًا', 'Cash received'),
                      suffixText: 'EGP',
                    ),
                    onChanged: (_) =>
                        setState(() => cashTenderManuallyEdited = true),
                  ),
                  if (collectionAmountValue != null) ...[
                    _quickCashPad('checkout_cash', collectionAmountValue!),
                    _cashAmountPad('checkout_cash'),
                  ],
                ],
                if (inv['payment_status'] == 'unpaid' ||
                    inv['payment_status'] == 'partially_paid')
                  Text(
                    '${t('الباقي للعميل في هذه الدفعة', 'Change for this payment')}: ${money(((cashTenderValue ?? 0) - (collectionAmountValue ?? 0)).clamp(0, double.infinity))} EGP',
                    key: const ValueKey('checkout_cash_change_preview'),
                  ),
                if ((inv['payment_parts'] as List? ?? []).isNotEmpty)
                  for (final part
                      in (inv['payment_parts'] as List).whereType<Map>())
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        part['method'] == 'cash'
                            ? Icons.payments_outlined
                            : Icons.credit_card,
                      ),
                      title: Text(
                        '${part['method'] == 'cash' ? t('نقدي', 'Cash') : t('بطاقة', 'Card')} · ${money(part['amount'])} EGP',
                      ),
                      subtitle:
                          part['method'] == 'cash' &&
                              part['change_given'] is num
                          ? Text(
                              '${t('الباقي', 'Change')}: ${money(part['change_given'])} EGP',
                            )
                          : null,
                    ),
                if (inv['cash_tender'] is Map) ...[
                  Text(
                    '${t('المبلغ المستلم', 'Cash received')}: ${money((inv['cash_tender'] as Map)['tendered_amount'])} EGP',
                  ),
                  Text(
                    '${t('الباقي المسجل', 'Change recorded')}: ${money((inv['cash_tender'] as Map)['change_given'])} EGP',
                  ),
                ],
                if (inv['payment_status'] == 'unpaid' ||
                    inv['payment_status'] == 'partially_paid')
                  FilledButton(
                    key: const ValueKey('checkout_cash'),
                    onPressed: canConfirmInvoiceCash
                        ? () => mutate(
                            collectionAmountValue == remainingDue &&
                                    (inv['payment_parts'] as List? ?? [])
                                        .isEmpty
                                ? 'cash'
                                : 'installment_cash',
                          )
                        : null,
                    child: Text(
                      t('تأكيد استلام النقدي', 'Confirm cash received'),
                    ),
                  ),
                if (inv['payment_status'] == 'unpaid' ||
                    inv['payment_status'] == 'partially_paid') ...[
                  OutlinedButton.icon(
                    key: const ValueKey('checkout_terminal'),
                    onPressed:
                        editable &&
                            shift != null &&
                            collectionAmountValue != null &&
                            collectionAmountValue! > 0 &&
                            collectionAmountValue! <= remainingDue &&
                            data?['terminal_manual_enabled'] == true
                        ? verifyTerminalReceipt
                        : null,
                    icon: const Icon(Icons.credit_card),
                    label: Text(
                      t('دفع فيزا / بطاقة', 'Pay by card / terminal'),
                    ),
                  ),
                  if (data?['terminal_manual_enabled'] != true)
                    Text(
                      t(
                        'تأكيد البطاقة معطل حتى تجهيز الماكينة وحساب التاجر واعتماد التشغيل.',
                        'Card confirmation is disabled until terminal, merchant account and activation are approved.',
                      ),
                    ),
                ],
                for (final row in rows('work'))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${ar ? row['name'] : row['name_en'] ?? row['name']}',
                    ),
                    subtitle: Text(
                      '${row['reference']} · ${invoiceState(row['status'], ar)}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: t(
                            'متابعة تنفيذ الخدمة',
                            'Open service work',
                          ),
                          onPressed:
                              editable &&
                                  row['can_open'] == true &&
                                  widget.onOpenWork != null
                              ? () => openWork(row['order_id'] as String)
                              : null,
                          icon: const Icon(Icons.assignment_outlined),
                        ),
                        if (row['can_cancel'] == true ||
                            row['can_cancel_unpaid'] == true)
                          IconButton(
                            key: ValueKey('checkout_stop_${row['order_id']}'),
                            tooltip: t(
                              'إلغاء الخدمة غير المكتملة',
                              'Cancel unfinished service',
                            ),
                            onPressed: editable
                                ? () => requestServiceStop(row)
                                : null,
                            icon: const Icon(Icons.stop_circle_outlined),
                          ),
                      ],
                    ),
                  ),
                if ((inv['payment_status'] == 'partially_paid' ||
                        inv['payment_status'] == 'unpaid') &&
                    refundableInstallmentCash > 0 &&
                    data!['can_refund'] == true) ...[
                  const Divider(),
                  Text(
                    t(
                      'استرداد دفعة قبل اكتمال الفاتورة',
                      'Return a collected installment',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    t(
                      'يرتفع الرصيد المستحق بنفس المبلغ. يُسجّل الرد كحركة نقدية مستقلة ولا يُحتسب استردادًا للمبيعات.',
                      'The outstanding balance increases by the returned amount. This is a separate cash movement, not a sales refund.',
                    ),
                  ),
                  TextField(
                    key: const ValueKey('installment_refund_amount'),
                    controller: installmentRefundAmount,
                    enabled: editable,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: t(
                        'المبلغ النقدي المتاح للرد',
                        'Cash collected available to return',
                      ),
                      helperText: '${money(refundableInstallmentCash)} EGP',
                    ),
                    onChanged: (_) => setState(() {
                      resetPreview();
                      ack = false;
                    }),
                  ),
                  TextField(
                    controller: reason,
                    enabled: editable,
                    maxLength: 500,
                    decoration: InputDecoration(
                      labelText: t(
                        'سبب رد الدفعة',
                        'Reason for returning installment',
                      ),
                    ),
                    onChanged: (_) => setState(() {
                      resetPreview();
                      ack = false;
                    }),
                  ),
                  OutlinedButton(
                    key: const ValueKey('installment_refund_preview'),
                    onPressed: editable ? previewInstallmentRefund : null,
                    child: Text(t('معاينة رد النقد', 'Preview cash return')),
                  ),
                  if (preview != null &&
                      preview!['event_type'] == null &&
                      preview!['remaining_balance_after'] is num) ...[
                    Text(
                      '${t('الرصيد المستحق بعد الرد', 'Balance due after return')}: ${money(preview!['remaining_balance_after'])} EGP',
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: ack,
                      onChanged: editable
                          ? (v) => setState(() => ack = v ?? false)
                          : null,
                      title: Text(
                        t(
                          'أؤكد مراجعة المبلغ والسبب',
                          'I reviewed the amount and reason',
                        ),
                      ),
                    ),
                    FilledButton(
                      key: const ValueKey('installment_refund_confirm'),
                      onPressed:
                          editable &&
                              ack &&
                              shift != null &&
                              reason.text.trim().length >= 5
                          ? () => mutate('installment_refund')
                          : null,
                      child: Text(
                        t(
                          'تسجيل رد الدفعة النقدية',
                          'Record cash installment return',
                        ),
                      ),
                    ),
                  ],
                  if ((inv['card_collected'] as num? ?? 0) > 0)
                    Text(
                      t(
                        'رد الجزء المدفوع بالبطاقة ينتظر تأكيدًا مباشرًا من مزود الدفع؛ لا يُسجّل هنا كاسترداد مكتمل.',
                        'Returning the card portion requires direct payment-provider confirmation and cannot be completed here.',
                      ),
                    ),
                ],
                if (rows('refundable_lines').isNotEmpty &&
                    data!['can_refund'] == true) ...[
                  Text(
                    t(
                      'استرداد بنود الفاتورة الأصلية',
                      'Refund original invoice lines',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    t(
                      'الخدمات غير المنتهية تحتاج مسار إلغاء أو توقف؛ لن تُلغى أو تُفرغ سعتها هنا.',
                      'Unfinished services need coordinated cancellation or stop; this action does not cancel work or release capacity.',
                    ),
                  ),
                  if (inv['payment_method'] == 'mixed' ||
                      inv['payment_method'] == 'card_terminal')
                    Text(
                      t(
                        'يمكن تسجيل رد النقد المحصل. رد البطاقة لا يكتمل إلا بتأكيد مزود الدفع، وهذا الربط غير متاح بعد.',
                        'Cash returns are available. A card refund can complete only after provider confirmation; that connection is not available yet.',
                      ),
                    ),
                  for (final row in rows('refundable_lines')) ...[
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${ar ? row['name'] : row['name_en'] ?? row['name']}',
                      ),
                      subtitle: Text(
                        '${t('الكمية المتاحة', 'Available quantity')}: ${row['refundable_quantity']}',
                      ),
                      value: selected.contains(row['line_id']),
                      onChanged:
                          editable && (row['refundable_quantity'] as num) > 0
                          ? (v) => setState(() {
                              v == true
                                  ? selected.add(row['line_id'] as String)
                                  : selected.remove(row['line_id']);
                              resetPreview();
                            })
                          : null,
                    ),
                    if (selected.contains(row['line_id'])) ...[
                      TextField(
                        key: ValueKey('refund-qty-${row['line_id']}'),
                        controller: quantities[row['line_id']],
                        enabled: editable,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: t('كمية الاسترداد', 'Refund quantity'),
                        ),
                        onChanged: (_) => setState(resetPreview),
                      ),
                      if (row['item_type'] == 'product')
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            t(
                              'أؤكد استلام المنتج وفحص صلاحيته للبيع قبل إعادته للمخزون',
                              'I confirm the product was received and checked as fit for resale before restocking',
                            ),
                          ),
                          value: restock[row['line_id']] ?? false,
                          onChanged: editable
                              ? (v) => setState(() {
                                  restock[row['line_id'] as String] =
                                      v ?? false;
                                  resetPreview();
                                })
                              : null,
                        ),
                    ],
                  ],
                  TextField(
                    controller: reason,
                    enabled: editable,
                    maxLength: 500,
                    decoration: InputDecoration(
                      labelText: t('سبب الاسترداد', 'Refund reason'),
                    ),
                    onChanged: (_) => setState(() => ack = false),
                  ),
                  OutlinedButton(
                    key: const ValueKey('checkout_refund_preview'),
                    onPressed: editable && selected.isNotEmpty
                        ? previewRefund
                        : null,
                    child: Text(
                      t(
                        'معاينة الاسترداد من الخادم',
                        'Preview original refund',
                      ),
                    ),
                  ),
                  if (preview != null) ...[
                    Text(
                      '${t('المبلغ المعتمد للاسترداد', 'Approved refund amount')}: ${money(preview!['amount'])} EGP',
                    ),
                    if (inv['payment_method'] == 'mixed')
                      DropdownButtonFormField<String>(
                        key: const ValueKey('checkout_refund_tender'),
                        initialValue: refundTender,
                        decoration: InputDecoration(
                          labelText: t('طريقة رد المبلغ', 'Refund method'),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'cash',
                            child: Text(t('رد نقدي', 'Return cash')),
                          ),
                        ],
                        onChanged: editable
                            ? (value) => setState(() {
                                refundTender = value ?? 'cash';
                                ack = false;
                              })
                            : null,
                      ),
                    for (final row in List<Map<String, dynamic>>.from(
                      preview!['lines'] as List,
                    ))
                      Text(
                        '${ar ? row['name'] : row['name_en'] ?? row['name']} · ${row['quantity']} · ${money(row['amount'])} EGP · ${row['restock'] == true ? t('إضافة للمخزون', 'Return to stock') : t('دون زيادة المخزون', 'No stock increase')}',
                      ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        t(
                          'راجعت البنود والمبلغ وقرار رجوع المخزون',
                          'I reviewed the lines, amount and stock-return decision',
                        ),
                      ),
                      value: ack,
                      onChanged: editable
                          ? (v) => setState(() => ack = v ?? false)
                          : null,
                    ),
                    FilledButton(
                      key: const ValueKey('checkout_refund_confirm'),
                      onPressed:
                          editable &&
                              inv['payment_method'] != 'card_terminal' &&
                              ack &&
                              shift != null &&
                              reason.text.trim().length >= 5
                          ? () => mutate('refund')
                          : null,
                      child: Text(
                        preview!['amount'] == 0
                            ? t(
                                'تسجيل الإيصال دون حركة نقدية',
                                'Record receipt without cash movement',
                              )
                            : t(
                                refundTender == 'card_terminal'
                                    ? 'تأكيد رد المبلغ للبطاقة'
                                    : 'تأكيد رد المبلغ النقدي',
                                refundTender == 'card_terminal'
                                    ? 'Confirm card refund'
                                    : 'Confirm cash refund',
                              ),
                      ),
                    ),
                    if (inv['payment_method'] == 'card_terminal')
                      Text(
                        t(
                          'رد البطاقة متوقف حتى يصل تأكيد مباشر من مزود الدفع. لم يُسجل أي رد.',
                          'Card refunds are unavailable until direct payment-provider confirmation is available. No refund will be recorded.',
                        ),
                      ),
                  ],
                ],
                if (rows('refunds').isNotEmpty) ...[
                  DropdownButtonFormField<String>(
                    initialValue: paper,
                    decoration: InputDecoration(
                      labelText: t(
                        'مقاس إيصال الاسترداد',
                        'Refund receipt paper',
                      ),
                    ),
                    items: [
                      for (final value in ['A4', '58', '80'])
                        DropdownMenuItem(
                          value: value,
                          child: Text(value == 'A4' ? 'A4' : '$value mm'),
                        ),
                    ],
                    onChanged: editable
                        ? (v) => setState(() => paper = v!)
                        : null,
                  ),
                  for (final row in rows('refunds'))
                    OutlinedButton(
                      onPressed: editable && widget.onDownloadRefund != null
                          ? () => widget.onDownloadRefund!(
                              row['refund_id'] as String,
                              paper,
                            )
                          : null,
                      child: Text(
                        '${t('تنزيل إيصال', 'Download receipt')} ${row['number']} · ${money(row['amount'])} EGP',
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ServiceStopDialog extends StatefulWidget {
  const _ServiceStopDialog({
    required this.ar,
    required this.physicalRequired,
    this.unpaidAmount,
  });
  final String? unpaidAmount;
  final bool ar, physicalRequired;
  @override
  State<_ServiceStopDialog> createState() => _ServiceStopDialogState();
}

class _ServiceStopDialogState extends State<_ServiceStopDialog> {
  final reason = TextEditingController();
  bool clear = false, reviewed = false;
  String t(String a, String e) => widget.ar ? a : e;
  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(t('إلغاء الخدمة غير المكتملة', 'Cancel unfinished service')),
    content: SizedBox(
      width: 430,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.unpaidAmount != null)
              Text(
                t(
                  'سيتم تخفيض المستحق بمقدار ${widget.unpaidAmount} EGP دون رد نقدي، مع حفظ الفاتورة الأصلية.',
                  'Amount due will decrease by ${widget.unpaidAmount} EGP without a cash refund; the original invoice is preserved.',
                ),
              )
            else
              Text(
                t(
                  'سيتم إيقاف هذه الخدمة وحجزها فقط. رد المبلغ يتطلب معاينة وتأكيدًا منفصلين؛ لا تتغير المنتجات أو الخدمات الأخرى.',
                  'Only this service and its booking will stop. A money refund requires separate preview and confirmation; other services and products remain unchanged.',
                ),
              ),
            TextField(
              key: const ValueKey('service_stop_reason'),
              controller: reason,
              maxLength: 500,
              decoration: InputDecoration(
                labelText: t('سبب الإلغاء', 'Cancellation reason'),
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (widget.physicalRequired)
              CheckboxListTile(
                title: Text(
                  t(
                    'أؤكد خروج السيارة وتحرير المعدات ومكان العمل فعليًا',
                    'I confirm the vehicle, equipment and work bay are physically clear',
                  ),
                ),
                value: clear,
                onChanged: (v) => setState(() => clear = v ?? false),
              ),
            CheckboxListTile(
              title: Text(
                t(
                  'راجعت إيقاف الخدمة وعدم رد المبلغ تلقائيًا',
                  'I reviewed stopping the service without an automatic refund',
                ),
              ),
              value: reviewed,
              onChanged: (v) => setState(() => reviewed = v ?? false),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('رجوع', 'Back')),
      ),
      FilledButton(
        key: const ValueKey('service_stop_confirm'),
        onPressed:
            reason.text.trim().length >= 5 &&
                reviewed &&
                (!widget.physicalRequired || clear)
            ? () => Navigator.pop(context, {
                'p_reason': reason.text.trim(),
                'p_physical_clearance': clear,
              })
            : null,
        child: Text(t('تأكيد إيقاف الخدمة', 'Confirm service stop')),
      ),
    ],
  );
}
