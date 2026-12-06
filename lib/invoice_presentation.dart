String invoiceNumber(Map document) =>
    '${document['invoice_number'] ?? document['invoice_id'] ?? '—'}';

Map<String, num>? validatedInvoicePaymentBreakdown(
  dynamic raw, {
  dynamic paidAmount,
}) {
  if (raw == null) return null;
  if (raw is! Map) throw const FormatException('Invalid payment breakdown');
  num read(String key, {num fallback = 0}) {
    final value = raw[key];
    if (value == null) return fallback;
    final parsed = num.tryParse('$value');
    if (parsed == null || !parsed.isFinite || parsed < 0) {
      throw const FormatException('Invalid payment breakdown amount');
    }
    return parsed;
  }

  final cash = read('cash');
  final card = read('card');
  final change = read('change');
  final tenderedCash = raw['tendered_cash'] == null
      ? null
      : read('tendered_cash');
  final totalCollected = raw['total_collected'] == null
      ? null
      : read('total_collected');
  final grossCash = raw['gross_cash_collected'] == null
      ? null
      : read('gross_cash_collected');
  final collectionReturnsCash = read('collection_returns_cash');
  final salesRefundsCash = read('sales_refunds_cash');
  final collectionReturnsCard = read('collection_returns_card');
  final salesRefundsCard = read('sales_refunds_card');
  bool sameMoney(num a, num b) => (a - b).abs() < 0.005;

  if (tenderedCash != null &&
      !sameMoney(tenderedCash, (grossCash ?? cash) + change)) {
    throw const FormatException('Cash tender and change do not reconcile');
  }
  if (grossCash != null &&
      (!sameMoney(cash, grossCash - collectionReturnsCash - salesRefundsCash) ||
          !sameMoney(
            card,
            read('gross_card_collected') -
                collectionReturnsCard -
                salesRefundsCard,
          ))) {
    throw const FormatException('Payment returns do not reconcile');
  }
  if (totalCollected != null && !sameMoney(totalCollected, cash + card)) {
    throw const FormatException('Payment methods do not reconcile');
  }
  if (paidAmount != null) {
    final paid = num.tryParse('$paidAmount');
    if (paid == null ||
        !paid.isFinite ||
        paid < 0 ||
        !sameMoney(paid, cash + card)) {
      throw const FormatException('Collected payment does not reconcile');
    }
  }
  final result = <String, num>{'cash': cash, 'card': card, 'change': change};
  if (tenderedCash != null) result['tendered_cash'] = tenderedCash;
  if (totalCollected != null) result['total_collected'] = totalCollected;
  return result;
}

String invoiceState(String? value, bool ar) {
  const states = {
    'settled_by_credit': (
      'لا يوجد مبلغ مستحق بعد التسويات',
      'No amount due after credits',
    ),
    'credit_settlement': (
      'تسوية دون تحصيل',
      'Credit settlement without collection',
    ),
    'unpaid': ('بانتظار الدفع', 'Awaiting payment'),
    'covered_by_reward': ('مغطاة بمكافأة الزيارات', 'Covered by visit reward'),
    'reward_coverage': ('مكافأة زيارات', 'Visit reward'),
    'cancelled_reward': ('مكافأة ملغاة', 'Cancelled reward'),
    'paid': ('مدفوع', 'Paid'),
    'partially_paid': ('مدفوع جزئيًا', 'Partially paid'),
    'mixed': ('نقدي وبطاقة', 'Cash and card'),
    'cash_on_receipt': ('نقدًا عند الاستلام', 'Cash on receipt'),
    'cash': ('نقدي', 'Cash'),
    'cash_simulated': ('نقدي تجريبي', 'Simulated cash'),
    'electronic': ('دفع إلكتروني', 'Electronic payment'),
    'card': ('بطاقة', 'Card'),
    'card_manual_simulated': ('بطاقة يدوية تجريبية', 'Simulated manual card'),
    'split_simulated': ('دفع مختلط تجريبي', 'Simulated split payment'),
    'card_terminal': ('بطاقة على ماكينة الكاشير', 'Card terminal'),
    'bank_transfer': ('تحويل بنكي معتمد', 'Approved bank transfer'),
    'awaiting_terminal_payment': (
      'بانتظار الدفع بالبطاقة عند الكاشير',
      'Awaiting card payment at cashier',
    ),
    'pending': ('بانتظار التأكيد', 'Awaiting confirmation'),
    'confirmed': ('مؤكد', 'Confirmed'),
    'received': ('تم الاستلام', 'Received'),
    'in_progress': ('قيد التنفيذ', 'In progress'),
    'quality_check': ('مراجعة الجودة', 'Quality check'),
    'delivered': ('تم التسليم', 'Delivered'),
    'preparing': ('قيد التجهيز', 'Preparing'),
    'void_reported': ('إلغاء تجريبي موثق', 'Sandbox void reported'),
    'completed': ('مكتمل', 'Completed'),
    'cancelled': ('ملغي', 'Cancelled'),
    'refunded': ('مسترد', 'Refunded'),
    'partially_refunded': ('مسترد جزئيًا', 'Partially refunded'),
    'void': ('ملغاة', 'Void'),
    'active': ('سارية', 'Active'),
    'verification_required': ('دفع غير موثّق', 'Payment not verified'),
    'sandbox_succeeded': (
      'نجاح تجريبي — ليس تحصيلًا حقيقيًا',
      'Sandbox success — not a real collection',
    ),
    'creating': ('جارٍ التجهيز', 'Preparing'),
    'failed': ('فشل الدفع', 'Payment failed'),
    'uncertain': ('بانتظار التحقق', 'Verification pending'),
    'refund_reported': ('استرداد قيد التحقق', 'Refund verification pending'),
  };
  final label = states[value];
  return label == null
      ? (ar ? 'غير مسجل' : 'Not recorded')
      : ar
      ? label.$1
      : label.$2;
}

/// A server-provided canonical receipt is required; zero alone proves nothing.
bool invoiceHasRewardRecord(Map document) {
  final coverage = document['reward_coverage'];
  final snapshot = document['snapshot'];
  final due =
      document['invoice_total'] ??
      document['amount_due'] ??
      (snapshot is Map ? snapshot['total'] : null) ??
      document['base_amount'];
  return coverage is Map &&
      const {
        'covered_by_reward',
        'cancelled_reward',
      }.contains(coverage['state']) &&
      due is num &&
      due == 0 &&
      coverage['amount_due'] is num &&
      coverage['amount_due'] == 0;
}

bool invoiceHasRewardCoverage(Map document) =>
    document['payment_status'] == 'covered_by_reward' &&
    invoiceHasRewardRecord(document) &&
    (document['reward_coverage'] as Map)['state'] == 'covered_by_reward';

/// Product-only documents do not have a service lifecycle to display.
/// Prefer the immutable line snapshot; appointments are a compatibility
/// signal for older service invoices that predate item_type snapshots.
bool invoiceSnapshotHasServices(Map snapshot) {
  final lines = snapshot['lines'];
  if (lines is List) {
    final rows = lines.whereType<Map>().toList(growable: false);
    if (rows.any((row) => row['item_type'] == 'service')) return true;
    if (rows.any((row) => row['item_type'] == 'product')) return false;
  }
  final appointments = snapshot['service_appointments'];
  return appointments is List && appointments.isNotEmpty;
}

String invoiceDate(Map doc, bool ar) {
  final branchLocal = doc['issued_at_branch_local'];
  final cairoLocal = doc['issued_at_cairo'];
  final local = branchLocal ?? cairoLocal;
  final date = DateTime.tryParse('${local ?? doc['issued_at']}');
  if (date == null) return ar ? 'التاريخ غير مسجل' : 'Date not recorded';
  const arabic = [
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];
  const english = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  final period = ar
      ? (date.hour < 12 ? 'ص' : 'م')
      : (date.hour < 12 ? 'AM' : 'PM');
  final rawBranchZone = '${doc['branch_time_zone'] ?? ''}'.trim();
  final branchZone = rawBranchZone == 'Africa/Cairo'
      ? (ar ? 'القاهرة' : 'Cairo')
      : rawBranchZone;
  final zone = branchLocal != null
      ? (branchZone.isNotEmpty
            ? branchZone
            : (ar ? 'توقيت الفرع' : 'Branch time'))
      : cairoLocal != null
      ? (ar ? 'القاهرة' : 'Cairo')
      : (date.isUtc ? 'UTC' : '');
  return '${date.day} ${(ar ? arabic : english)[date.month - 1]} ${date.year} · $hour:${date.minute.toString().padLeft(2, '0')} $period $zone'
      .trim();
}
