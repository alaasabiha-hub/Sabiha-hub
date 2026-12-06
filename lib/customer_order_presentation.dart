import 'package:flutter/material.dart';

import 'invoice_presentation.dart';

List<Map<String, dynamic>> attachCustomerInvoiceTokens({
  required Iterable<Map<String, dynamic>> invoices,
  required Iterable<Map<String, dynamic>> secureDocuments,
  required Set<String> ownOrderIds,
}) {
  final tokenByInvoice = <String, String>{};
  for (final document in secureDocuments) {
    final orderId = document['order_id']?.toString();
    final invoiceId = document['invoice_id']?.toString();
    final token = document['document_token']?.toString();
    if (orderId != null &&
        ownOrderIds.contains(orderId) &&
        invoiceId != null &&
        RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(token ?? '')) {
      tokenByInvoice[invoiceId] = token!;
    }
  }
  return invoices
      .map(
        (invoice) => <String, dynamic>{
          ...invoice,
          'document_token': tokenByInvoice[invoice['invoice_id']?.toString()],
        },
      )
      .toList(growable: false);
}

class CustomerOrderProgress {
  const CustomerOrderProgress({
    required this.stages,
    required this.currentIndex,
    this.cancelled = false,
  });

  final List<String> stages;
  final int currentIndex;
  final bool cancelled;

  static CustomerOrderProgress? from({
    required String? orderType,
    required String? status,
  }) {
    if (status == 'cancelled') {
      return const CustomerOrderProgress(
        stages: ['cancelled'],
        currentIndex: 0,
        cancelled: true,
      );
    }
    final List<String>? stages = orderType == 'product'
        ? ['confirmed', 'preparing', 'out_for_delivery', 'delivered']
        : orderType == 'booking'
        ? ['pending', 'confirmed', 'in_progress', 'completed']
        : orderType == 'service'
        ? ['confirmed', 'received', 'in_progress', 'quality_check', 'completed']
        : null;
    if (stages == null) return null;
    final normalizedStatus = status == 'pending'
        ? (orderType == 'booking' ? 'pending' : 'confirmed')
        : status == 'completed' && orderType == 'product'
        ? 'delivered'
        : status;
    final index = stages.indexOf(normalizedStatus ?? '');
    if (index < 0) return null;
    return CustomerOrderProgress(stages: stages, currentIndex: index);
  }
}

class CustomerOrderProgressTimeline extends StatelessWidget {
  const CustomerOrderProgressTimeline({super.key, required this.progress});

  final CustomerOrderProgress progress;

  @override
  Widget build(BuildContext context) {
    final arabic = Localizations.localeOf(context).languageCode == 'ar';
    final color = progress.cancelled
        ? Colors.redAccent
        : const Color(0xFFD6AE51);
    final steps = progress.cancelled ? const ['cancelled'] : progress.stages;
    return Semantics(
      label: progress.cancelled
          ? (arabic ? 'الطلب ملغي' : 'Order cancelled')
          : (arabic
                ? 'تقدم الطلب: ${progress.currentIndex + 1} من ${steps.length}'
                : 'Order progress: ${progress.currentIndex + 1} of ${steps.length}'),
      child: Wrap(
        spacing: 8,
        runSpacing: 10,
        children: [
          for (var i = 0; i < steps.length; i++)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  progress.cancelled
                      ? Icons.cancel_outlined
                      : i < progress.currentIndex
                      ? Icons.check_circle
                      : i == progress.currentIndex
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 17,
                  color: progress.cancelled
                      ? color
                      : i <= progress.currentIndex
                      ? color
                      : Colors.white54,
                ),
                const SizedBox(width: 4),
                Text(
                  _stageLabel(steps[i], arabic),
                  style: TextStyle(
                    fontSize: 12,
                    color: progress.cancelled
                        ? color
                        : i <= progress.currentIndex
                        ? Colors.white
                        : Colors.white60,
                    fontWeight: i == progress.currentIndex || progress.cancelled
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  String _stageLabel(String stage, bool arabic) => switch (stage) {
    'confirmed' => arabic ? 'مؤكد' : 'Confirmed',
    'pending' => arabic ? 'بانتظار التأكيد' : 'Pending confirmation',
    'received' => arabic ? 'تم الاستلام' : 'Received',
    'preparing' => arabic ? 'قيد التجهيز' : 'Preparing',
    'in_progress' => arabic ? 'قيد التنفيذ' : 'In progress',
    'quality_check' => arabic ? 'فحص الجودة' : 'Quality check',
    'out_for_delivery' => arabic ? 'في الطريق' : 'On the way',
    ('completed' || 'delivered') => arabic ? 'تم التسليم' : 'Delivered',
    'cancelled' => arabic ? 'ملغي' : 'Cancelled',
    _ => arabic ? 'غير متاح' : 'Unavailable',
  };
}

String customerOrderStatusLabel(String? status, {required bool arabic}) {
  final label = switch (status) {
    'received' => ('تم استلام الطلب', 'Order received'),
    'in_progress' => ('قيد التجهيز', 'In progress'),
    'quality_check' => ('فحص الجودة', 'Quality check'),
    'completed' => ('مكتمل', 'Completed'),
    'cancelled' => ('ملغي', 'Cancelled'),
    'pending' => ('بانتظار التأكيد', 'Pending confirmation'),
    'confirmed' => ('مؤكد', 'Confirmed'),
    'preparing' => ('قيد التحضير', 'Preparing'),
    'out_for_delivery' => ('خرج للتوصيل', 'Out for delivery'),
    'delivered' => ('تم التسليم', 'Delivered'),
    'new' => ('جديد', 'New'),
    _ => null,
  };
  return label == null
      ? (status?.replaceAll('_', ' ') ?? (arabic ? 'غير متاح' : 'Unavailable'))
      : (arabic ? label.$1 : label.$2);
}

class CustomerOrderAmountSummary {
  const CustomerOrderAmountSummary({
    required this.subtotal,
    required this.discount,
    required this.deliveryFee,
    required this.total,
  });

  final double subtotal;
  final double discount;
  final double deliveryFee;
  final double total;

  static CustomerOrderAmountSummary? from({
    required Iterable<Map<String, dynamic>> items,
    required dynamic couponDiscount,
    dynamic deliveryFee = 0,
    dynamic expectedTotal,
  }) {
    final lines = items.toList(growable: false);
    if (lines.isEmpty) return null;
    var subtotal = 0.0;
    for (final item in lines) {
      final amount = _amount(item['subtotal']);
      final unitPrice = _amount(item['unit_price']);
      final quantity = _amount(item['quantity']);
      if ((item['subtotal'] != null && amount == null) ||
          (item['quantity'] != null && quantity == null) ||
          (quantity != null &&
              (!quantity.isFinite ||
                  quantity < 1 ||
                  quantity > 100000 ||
                  quantity != quantity.roundToDouble()))) {
        return null;
      }
      final line =
          amount ??
          (unitPrice != null && quantity != null && quantity >= 1
              ? unitPrice * quantity
              : null);
      if (line == null || !_validMoney(line)) return null;
      subtotal += line;
      if (!_validMoney(subtotal)) return null;
    }
    final discount = _amount(couponDiscount);
    final fee = _amount(deliveryFee);
    if (discount == null ||
        !_validMoney(discount) ||
        discount > subtotal ||
        fee == null ||
        !_validMoney(fee)) {
      return null;
    }
    final total = subtotal - discount + fee;
    final expected = expectedTotal == null ? null : _amount(expectedTotal);
    if (!_validMoney(total)) return null;
    if (expectedTotal != null &&
        (expected == null ||
            !_validMoney(expected) ||
            _cents(expected) != _cents(total))) {
      return null;
    }
    return CustomerOrderAmountSummary(
      subtotal: subtotal,
      discount: discount,
      deliveryFee: fee,
      total: total,
    );
  }

  // Keep read-only receipt math within exact integer-cent precision. Database
  // NUMERIC values normally sit far below this bound; malformed legacy rows
  // must render as unavailable instead of propagating Infinity/NaN.
  static bool _validMoney(double amount) =>
      amount.isFinite && amount >= 0 && amount * 100 <= 9007199254740991.0;

  static int _cents(double amount) => (amount * 100).round();

  static double? _amount(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse('$value');
  }
}

/// A checkout preference is not a payment event. This view model deliberately
/// exposes only the two supported customer-store preferences and describes
/// both as unpaid until the cashier's invoice proves collection.
class CustomerStorePaymentIntent {
  const CustomerStorePaymentIntent({
    required this.preference,
    required this.paymentStatus,
  });

  final String? preference;
  final String paymentStatus;

  static CustomerStorePaymentIntent fromOrder(Map order) {
    final rawPreference = order['payment_preference'];
    final preference =
        const {'cash_on_receipt', 'card_terminal'}.contains(rawPreference)
        ? rawPreference as String
        : null;
    // Ignore any caller-supplied "paid" or unknown value. This object only
    // represents checkout intent; actual payment comes from the invoice RPC.
    return CustomerStorePaymentIntent(
      preference: preference,
      paymentStatus: preference == 'card_terminal'
          ? 'awaiting_terminal_payment'
          : 'unpaid',
    );
  }

  String label({required bool arabic}) {
    if (preference == 'card_terminal') {
      return arabic
          ? 'لم تُسجل دفعة بعد · يلزم الدفع والتحقق عند الكاشير'
          : 'No payment recorded · cashier payment and verification required';
    }
    if (preference == 'cash_on_receipt') {
      return arabic
          ? 'الدفع نقدًا عند الاستلام · لم تُسجل دفعة بعد'
          : 'Cash on receipt · no payment recorded yet';
    }
    return arabic
        ? 'طريقة الدفع غير مسجلة · راجع الإيصال الآمن'
        : 'Payment choice not recorded · check the secure receipt';
  }
}

/// Reconciled, non-sensitive payment facts from the authenticated invoice
/// document. Invalid method breakdowns are omitted instead of guessed.
class CustomerInvoicePaymentSummary {
  const CustomerInvoicePaymentSummary({
    required this.status,
    this.paidAmount,
    this.amountOutstanding,
    this.cashAmount,
    this.cardAmount,
  });

  final String status;
  final double? paidAmount;
  final double? amountOutstanding;
  final double? cashAmount;
  final double? cardAmount;

  static CustomerInvoicePaymentSummary? fromDocument(Map? document) {
    if (document == null) return null;
    final status = document['payment_status'];
    if (status is! String ||
        !const {
          'unpaid',
          'partially_paid',
          'paid',
          'partially_refunded',
          'refunded',
          'cancelled',
          'void',
          'settled_by_credit',
          'covered_by_reward',
          'verification_required',
        }.contains(status)) {
      return null;
    }
    double? readMoney(dynamic value) {
      if (value == null) return null;
      final parsed = value is num
          ? value.toDouble()
          : double.tryParse('$value');
      if (parsed == null ||
          !parsed.isFinite ||
          parsed < 0 ||
          parsed * 100 > 9007199254740991.0) {
        return null;
      }
      return parsed;
    }

    final rawPaid = document['paid_amount'];
    final rawOutstanding = document['amount_outstanding'];
    final paid = readMoney(rawPaid);
    final outstanding = readMoney(rawOutstanding);
    Map<String, num>? breakdown;
    try {
      breakdown = validatedInvoicePaymentBreakdown(
        document['payment_breakdown'],
        paidAmount: rawPaid,
      );
    } on FormatException {
      // Status remains useful; inconsistent tender details are withheld.
    }
    return CustomerInvoicePaymentSummary(
      status: status,
      paidAmount: rawPaid == null ? null : paid,
      amountOutstanding: rawOutstanding == null ? null : outstanding,
      cashAmount: breakdown?['cash']?.toDouble(),
      cardAmount: breakdown?['card']?.toDouble(),
    );
  }
}
