import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sabiha_hub/cashier_shifts.dart';

void main() {
  test('shift statuses have readable Arabic and English labels', () {
    const ar = Locale('ar');
    const en = Locale('en');

    expect(cashierShiftStatusLabel('open', ar), 'مفتوحة');
    expect(
      cashierShiftStatusLabel('awaiting_approval', ar),
      'بانتظار اعتماد المالك',
    );
    expect(cashierShiftStatusLabel('closed', ar), 'مغلقة ومعتمدة');
    expect(cashierShiftStatusLabel('open', en), 'Open');
    expect(
      cashierShiftStatusLabel('awaiting_approval', en),
      'Awaiting owner approval',
    );
    expect(cashierShiftStatusLabel('closed', en), 'Closed and approved');
    expect(cashierShiftStatusLabel('unexpected', en), 'Unknown status');
  });

  test('only delivered product refunds use the guarded cash workflow', () {
    expect(
      isProductFulfillmentRefund({
        'order_type': 'product',
        'fulfillment_status': 'delivered',
      }, 'refund'),
      isTrue,
    );
    expect(
      isProductFulfillmentRefund({
        'order_type': 'product',
        'fulfillment_status': 'pending',
      }, 'refund'),
      isFalse,
    );
    expect(
      isProductFulfillmentRefund({
        'order_type': 'service',
        'fulfillment_status': 'delivered',
      }, 'refund'),
      isFalse,
    );
    expect(
      isProductFulfillmentRefund({
        'order_type': 'product',
        'fulfillment_status': 'delivered',
      }, 'sale'),
      isFalse,
    );
  });

  test(
    'shift close preview exposes server reconciliation in Arabic and English',
    () {
      final totals = {
        'opening_cash': 50,
        'cash_payments_net': 100,
        'cash_tendered_total': 120,
        'change_given_total': 20,
        'cash_collected_tender_total': 100,
        'electronic_payments_net': 70,
        'cash_movements_net': -10,
        'expected_cash': 140,
        'cash_tender_missing_records': 1,
      };

      final english = cashierShiftClosePreview(totals, const Locale('en'));
      expect(english, contains('Expected till cash: 140.00 EGP'));
      expect(english, contains('Cash tendered: 120.00 EGP'));
      expect(
        english,
        contains('legacy cash receipt(s) lack tender/change detail'),
      );

      final arabic = cashierShiftClosePreview(totals, const Locale('ar'));
      expect(arabic, contains('المتوقع في الصندوق: 140.00 EGP'));
      expect(arabic, contains('المبلغ المستلم: 120.00 EGP'));
      expect(arabic, contains('إيصال نقدي قديم'));
    },
  );

  test('shift close preview refuses to format malformed totals as zero', () {
    final text = cashierShiftClosePreview({
      'expected_cash': double.infinity,
    }, const Locale('en'));
    expect(text, contains('Expected till cash: Unavailable EGP'));
  });

  test(
    'shift close requires a real counted amount and a reason for any variance',
    () {
      expect(
        cashierShiftCloseInputError(
          actualText: '',
          expectedValue: 120,
          reason: '',
          locale: const Locale('en'),
        ),
        contains('valid amount'),
      );
      expect(
        cashierShiftCloseInputError(
          actualText: '121.00',
          expectedValue: 120,
          reason: 'short',
          locale: const Locale('en'),
        ),
        isNull,
      );
      expect(
        cashierShiftCloseInputError(
          actualText: '120',
          expectedValue: 120,
          reason: '',
          locale: const Locale('en'),
        ),
        isNull,
      );
      expect(
        cashierShiftCloseInputError(
          actualText: '0.30',
          expectedValue: 0.1 + 0.2,
          reason: '',
          locale: const Locale('en'),
        ),
        isNull,
        reason: 'Equal cash amounts must reconcile at the currency cent.',
      );
      expect(
        cashierShiftCloseInputError(
          actualText: '120.001',
          expectedValue: 120,
          reason: '',
          locale: const Locale('en'),
        ),
        contains('two decimals'),
      );
      expect(
        cashierShiftCloseInputError(
          actualText: '119.99',
          expectedValue: double.nan,
          reason: 'counted twice',
          locale: const Locale('ar'),
        ),
        contains('المبلغ المتوقع'),
      );
      expect(
        cashierShiftCloseInputError(
          actualText: '120',
          expectedValue: 1e308,
          reason: '',
          locale: const Locale('en'),
        ),
        contains('Expected cash is unavailable'),
      );
      expect(
        cashierShiftCloseInputError(
          actualText: '1' * 40,
          expectedValue: 120,
          reason: '',
          locale: const Locale('en'),
        ),
        contains('out of range'),
      );
    },
  );
}
