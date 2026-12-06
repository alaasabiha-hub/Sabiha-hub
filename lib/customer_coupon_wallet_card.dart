import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'customer_visuals.dart';

/// Customer-facing terms for a server-published coupon.
///
/// This is informational only. Eligibility and the actual discount are always
/// recalculated by the server against the submitted cart.
class CustomerCouponWalletCard extends StatelessWidget {
  const CustomerCouponWalletCard({super.key, required this.coupon});

  final Map<String, dynamic> coupon;

  String _date(dynamic value) {
    final parsed = DateTime.tryParse('$value');
    if (parsed == null) return '';
    final date = parsed.toLocal();
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year.toString().padLeft(4, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final ar = customerArabic(context);
    final startsAt = _date(coupon['starts_at']);
    final endsAt = _date(coupon['ends_at']);
    final description = '${coupon['description'] ?? ''}'.trim();
    final validity = startsAt.isEmpty && endsAt.isEmpty
        ? null
        : ar
        ? 'الصلاحية: ${startsAt.isEmpty ? 'من الآن' : 'من $startsAt'}${endsAt.isEmpty ? '' : ' حتى $endsAt'}'
        : 'Valid ${startsAt.isEmpty ? 'now' : 'from $startsAt'}${endsAt.isEmpty ? '' : ' until $endsAt'}';
    final conditions = <String>[
      '${ar ? 'الحد الأدنى' : 'Minimum'}: ${coupon['minimum_subtotal'] ?? 0} EGP',
      if (coupon['max_discount'] != null)
        '${ar ? 'سقف الخصم' : 'Discount cap'}: ${coupon['max_discount']} EGP',
      if (coupon['first_purchase_only'] == true)
        ar ? 'لأول شراء فقط' : 'First purchase only',
    ];

    return CustomerPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${coupon['title'] ?? ''}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 21,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(description, style: const TextStyle(color: customerIce)),
          ],
          const SizedBox(height: 8),
          Text(
            coupon['discount_type'] == 'percentage'
                ? '${coupon['discount_value']}%'
                : '${coupon['discount_value']} EGP',
            style: const TextStyle(
              color: customerGold,
              fontSize: 28,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(conditions.join(' · '), style: const TextStyle(color: customerIce)),
          if (validity != null) ...[
            const SizedBox(height: 5),
            Text(
              validity,
              key: const ValueKey('customer-coupon-validity'),
              style: const TextStyle(color: customerIce),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            ar
                ? 'تُراجع أهلية الكوبون والخصم النهائي على الخادم عند إرسال الطلب.'
                : 'Coupon eligibility and the final discount are checked by the server when you place the order.',
            style: const TextStyle(color: customerIce, fontSize: 12),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            icon: const Icon(Icons.copy),
            label: Text('${coupon['code'] ?? ''}'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: '${coupon['code']}'));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(ar ? 'تم نسخ الكوبون' : 'Coupon copied')),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}
