import 'package:flutter/material.dart';

import 'customer_visuals.dart';
import 'invoice_presentation.dart' show invoiceHasRewardRecord;

String bookingReference(Map booking) {
  final saved = booking['booking_number'];
  return saved is String && saved.startsWith('SH-BKG-')
      ? saved
      : shortBookingReference('${booking['id'] ?? ''}');
}

String shortBookingReference(String id) {
  final compact = id.replaceAll('-', '').toUpperCase();
  return compact.isEmpty
      ? '—'
      : 'SH-${compact.substring(0, compact.length < 8 ? compact.length : 8)}';
}

String bookingAppointmentLabel(BuildContext context, Map booking) {
  final ar = Localizations.localeOf(context).languageCode == 'ar';
  final date = DateTime.tryParse('${booking['booking_date']}');
  final parts = '${booking['booking_time']}'.split(':');
  final hour = parts.isEmpty ? null : int.tryParse(parts[0]);
  final minute = parts.length < 2 ? null : int.tryParse(parts[1]);
  if (date == null ||
      hour == null ||
      minute == null ||
      hour > 23 ||
      hour < 0 ||
      minute > 59 ||
      minute < 0) {
    return ar ? 'الموعد غير مسجل' : 'Appointment not recorded';
  }
  final local = MaterialLocalizations.of(context);
  // These are Cairo civil appointment values, not UTC timestamps to convert.
  return '${local.formatFullDate(date)} · ${local.formatTimeOfDay(TimeOfDay(hour: hour, minute: minute), alwaysUse24HourFormat: false)}';
}

String bookingPaymentLabel(String? status, bool ar) {
  const labels = {
    'paid': ('تم تأكيد الدفع', 'Payment confirmed'),
    'covered_by_reward': ('مغطى بمكافأة الزيارات', 'Covered by visit reward'),
    'unpaid': ('بانتظار تأكيد الدفع', 'Awaiting payment confirmation'),
    'refunded': ('مسترد', 'Refunded'),
    'cancelled': ('ملغى', 'Cancelled'),
    'verification_required': (
      'الدفع الإلكتروني غير موثّق',
      'Electronic payment not verified',
    ),
  };
  final label = labels[status];
  return label == null
      ? (ar ? 'حالة الدفع غير مسجلة' : 'Payment status not recorded')
      : (ar ? label.$1 : label.$2);
}

/// A slot list is usable only for the exact customer, branch, service and
/// branch-local day that requested it. Discard delayed responses after any
/// selection or account change.
bool bookingSlotResponseMatches({
  required String? requestedCustomerId,
  required String? activeCustomerId,
  required String? requestedBranchId,
  required String? activeBranchId,
  required String? requestedServiceId,
  required String? activeServiceId,
  required String requestedDate,
  required String activeDate,
}) =>
    requestedCustomerId != null &&
    requestedCustomerId == activeCustomerId &&
    requestedBranchId != null &&
    requestedBranchId == activeBranchId &&
    requestedServiceId != null &&
    requestedServiceId == activeServiceId &&
    requestedDate == activeDate;

bool isPastBooking(Map booking) =>
    const {'completed', 'cancelled', 'no_show'}.contains(booking['status']);
List<Map<String, dynamic>> filterCustomerBookings(
  List<Map<String, dynamic>> bookings,
  String query,
  String view,
) {
  final search = query.trim().toLowerCase();
  return bookings.where((b) {
    final past = isPastBooking(b);
    if (view == 'current' && past || view == 'past' && !past) return false;
    final vehicle = b['vehicle'] is Map ? b['vehicle'] as Map : const {};
    return '${b['id']} ${bookingReference(b)} ${b['service_name']} ${b['booking_date']} ${vehicle['plate_number'] ?? ''} ${vehicle['brand'] ?? ''} ${vehicle['model'] ?? ''}'
        .toLowerCase()
        .contains(search);
  }).toList();
}

class BookingRewardAmounts extends StatelessWidget {
  final Map<String, dynamic> booking;
  final bool arabic;
  const BookingRewardAmounts({
    super.key,
    required this.booking,
    required this.arabic,
  });
  @override
  Widget build(BuildContext context) {
    if (!invoiceHasRewardRecord(booking)) {
      return const SizedBox.shrink();
    }
    final coverage = booking['reward_coverage'] as Map;
    final gross = booking['quoted_price'] ?? coverage['gross_amount'];
    final discount = booking['invoice_discount'] ?? coverage['reward_discount'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          arabic ? 'المستحق: 0.00 EGP' : 'Amount due: 0.00 EGP',
          style: const TextStyle(
            color: customerGold,
            fontSize: 19,
            fontWeight: FontWeight.w900,
          ),
        ),
        Text(
          '${arabic ? 'السعر قبل المكافأة' : 'Before reward'}: $gross EGP · ${arabic ? 'خصم المكافأة' : 'Reward discount'}: $discount EGP',
          style: const TextStyle(color: customerIce, fontSize: 12),
        ),
      ],
    );
  }
}

/// Saved, own-customer values only. A short reference is display/search text,
/// never a database identifier or authorization token.
class CustomerBookingServiceReturns extends StatelessWidget {
  const CustomerBookingServiceReturns({
    super.key,
    required this.history,
    required this.arabic,
  });

  final Map<String, dynamic> history;
  final bool arabic;

  @override
  Widget build(BuildContext context) {
    String t(String ar, String en) => arabic ? ar : en;
    final entries =
        (history['service_returns'] as List?)
            ?.whereType<Map>()
            .map((value) => Map<String, dynamic>.from(value))
            .toList() ??
        const <Map<String, dynamic>>[];
    String money(Object? value) =>
        '${value is num ? value.toStringAsFixed(2) : '0.00'} EGP';
    String exactTax(Object? value) {
      final amount = value is num ? value : num.tryParse('$value');
      if (amount == null || !amount.isFinite || amount < 0) return '— EGP';
      return '${amount == num.parse(amount.toStringAsFixed(2)) ? amount.toStringAsFixed(2) : amount.toStringAsFixed(5)} EGP';
    }

    return CustomerPanel(
      key: const ValueKey('customer-booking-service-return-history'),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('إلغاءات واستردادات الخدمات', 'Service cancellations & returns'),
            style: const TextStyle(
              color: customerGold,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (entries.isEmpty)
            Text(
              t(
                'لا توجد تغييرات مالية مسجلة.',
                'No service return is recorded.',
              ),
              style: const TextStyle(color: customerIce),
            ),
          for (final entry in entries) ...[
            const Divider(color: Colors.white24),
            Text(
              '${entry[arabic ? 'service_name' : 'service_name_en'] ?? entry['service_name'] ?? ''} · ${entry['customer_status'] ?? (entry['cancelled'] == true ? t('ملغي', 'Cancelled') : t('مسترد', 'Returned'))}',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              '${t('المبلغ المسترد', 'Amount returned')}: ${money(entry['refund_amount'])} · ${t('الضريبة المسجلة بدقة', 'Recorded tax (exact)')}: ${exactTax(entry['tax_amount_exact'])}',
              style: const TextStyle(color: customerIce),
            ),
            Text(
              '${t('النقاط المستخدمة / المعادة', 'Points spent / restored')}: ${entry['points_spent'] ?? 0} / ${entry['points_restored'] ?? 0}',
              style: const TextStyle(color: customerIce),
            ),
          ],
        ],
      ),
    );
  }
}

class CustomerBookingCard extends StatelessWidget {
  final Map<String, dynamic> booking;
  final bool arabic;
  final VoidCallback onInspection;
  final VoidCallback? onDetails;
  final VoidCallback? onAcceptTaxQuote;
  final VoidCallback? onRedeemPoints;
  final ValueChanged<Map<String, dynamic>>? onAcceptServiceAddon;
  final Widget support;
  const CustomerBookingCard({
    super.key,
    required this.booking,
    required this.arabic,
    required this.onInspection,
    required this.support,
    this.onDetails,
    this.onAcceptTaxQuote,
    this.onRedeemPoints,
    this.onAcceptServiceAddon,
  });
  String t(String a, String e) => arabic ? a : e;
  @override
  Widget build(BuildContext context) {
    const labels = {
      'pending': ('في الانتظار', 'Awaiting confirmation'),
      'confirmed': ('مؤكد', 'Confirmed'),
      'in_progress': ('قيد التنفيذ', 'In progress'),
      'completed': ('مكتمل', 'Completed'),
      'cancelled': ('ملغي', 'Cancelled'),
      'no_show': ('لم يحضر', 'No show'),
    };
    final status = '${booking['status']}';
    final label = labels[status];
    final price = num.tryParse('${booking['quoted_price']}');
    final title = '${booking['service_name'] ?? ''}';
    final car = booking['vehicle'] is Map
        ? booking['vehicle'] as Map
        : const {};
    final carLabel = [
      car['brand'],
      car['model'],
      car['year'],
      car['plate_number'],
    ].where((v) => v != null && '$v'.trim().isNotEmpty).join(' · ');
    final color = status == 'completed' || status == 'confirmed'
        ? const Color(0xff087f4c)
        : status == 'cancelled'
        ? const Color(0xffa43b45)
        : const Color(0xff135d9f);
    final addons = booking['service_addons'] is List
        ? (booking['service_addons'] as List)
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList()
        : <Map<String, dynamic>>[];
    final terms = booking['tax_terms'] is Map
        ? Map<String, dynamic>.from(booking['tax_terms'] as Map)
        : const <String, dynamic>{};
    final points = booking['points_options'] is Map
        ? Map<String, dynamic>.from(booking['points_options'] as Map)
        : const <String, dynamic>{};
    final pointBuckets = points['buckets'] is List
        ? (points['buckets'] as List).whereType<Map>().toList()
        : const <Map>[];
    final canRedeemPoints =
        onRedeemPoints != null &&
        booking['payment_status'] == 'unpaid' &&
        terms['collection_allowed'] == true &&
        terms['collected'] != true &&
        (terms['discount'] as num? ?? 0) == 0 &&
        points['enabled'] == true &&
        points['state'] == 'ready' &&
        pointBuckets.isNotEmpty;
    return CustomerPanel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.asset(
                  customerServicePhoto(title),
                  width: 86,
                  height: 100,
                  fit: BoxFit.cover,
                  semanticLabel: t(
                    'صورة توضيحية لخدمة العناية بالسيارة',
                    'Illustrative car care photograph',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        label == null ? status : t(label.$1, label.$2),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        height: 1.25,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Tooltip(
                      message: '${booking['id'] ?? ''}',
                      child: Text(
                        bookingReference(booking),
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          color: customerIce,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            carLabel.isEmpty
                ? t('بيانات السيارة غير مسجلة', 'Vehicle details not recorded')
                : carLabel,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            bookingAppointmentLabel(context, booking),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              height: 1.4,
            ),
          ),
          Text(
            t('بتوقيت القاهرة', 'Cairo time'),
            style: const TextStyle(color: customerIce, fontSize: 11),
          ),
          const SizedBox(height: 12),
          if (invoiceHasRewardRecord(booking))
            BookingRewardAmounts(booking: booking, arabic: arabic)
          else
            Text(
              price == null
                  ? t('السعر غير مسجل', 'Price not recorded')
                  : '${price.toStringAsFixed(2)} EGP',
              textDirection: TextDirection.ltr,
              style: const TextStyle(
                color: customerGold,
                fontSize: 19,
                fontWeight: FontWeight.w900,
              ),
            ),
          const SizedBox(height: 7),
          Text(
            bookingPaymentLabel(booking['payment_status'] as String?, arabic),
            style: const TextStyle(
              color: customerIce,
              fontSize: 13,
              height: 1.4,
            ),
          ),
          if (booking['tax_terms'] is Map &&
              (booking['tax_terms'] as Map)['customer_acceptance_available'] ==
                  true &&
              onAcceptTaxQuote != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: ValueKey('accept_booking_tax_${booking['id']}'),
              onPressed: onAcceptTaxQuote,
              icon: const Icon(Icons.receipt_long_outlined),
              label: Text(
                arabic
                    ? 'مراجعة وقبول تحديث السعر والضريبة'
                    : 'Review and accept updated price and tax',
              ),
            ),
          ],
          if (addons.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              t(
                'الخدمات الإضافية على الفاتورة الأصلية',
                'Additional services on the original invoice',
              ),
              style: const TextStyle(
                color: customerGold,
                fontWeight: FontWeight.w800,
              ),
            ),
            for (final addon in addons) ...[
              const SizedBox(height: 6),
              CustomerPanel(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${addon[arabic ? 'service_name' : 'service_name_en'] ?? addon['service_name'] ?? ''}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${bookingAppointmentLabel(context, {'booking_date': addon['booking_date'], 'booking_time': addon['booking_time']})} · ${addon['total'] ?? addon['service_price'] ?? '—'} EGP',
                      style: const TextStyle(color: customerIce, fontSize: 12),
                    ),
                    if (addon['booking_created'] == true)
                      Text(
                        t(
                          'حالة الخدمة: ${addon['status'] ?? 'مؤكد'}',
                          'Service status: ${addon['status'] ?? 'confirmed'}',
                        ),
                        style: const TextStyle(
                          color: customerIce,
                          fontSize: 12,
                        ),
                      ),
                    if (addon['booking_created'] != true &&
                        addon['quote_hash'] is String &&
                        onAcceptServiceAddon != null &&
                        booking['payment_status'] == 'unpaid')
                      OutlinedButton.icon(
                        key: ValueKey(
                          'accept_service_addon_${addon['request_id']}',
                        ),
                        onPressed: () => onAcceptServiceAddon!(addon),
                        icon: const Icon(Icons.add_task_outlined),
                        label: Text(
                          t('مراجعة وقبول الخدمة', 'Review and accept service'),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
          if (canRedeemPoints) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: ValueKey('redeem_booking_points_${booking['id']}'),
              onPressed: onRedeemPoints,
              icon: const Icon(Icons.loyalty_outlined),
              label: Text(t('استخدام نقاط الولاء', 'Use loyalty points')),
            ),
          ],
          const SizedBox(height: 12),
          Align(
            alignment: arabic ? Alignment.centerRight : Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: onDetails ?? onInspection,
              icon: const Icon(Icons.car_crash_outlined, size: 17),
              label: Text(t('التفاصيل والفاتورة', 'Details & invoice')),
              style: OutlinedButton.styleFrom(
                foregroundColor: customerGold,
                side: const BorderSide(color: customerGold),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
