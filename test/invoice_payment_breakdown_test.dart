import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/invoice_presentation.dart';

void main() {
  test('cash tender reconciles to cash collected plus change', () {
    final breakdown = validatedInvoicePaymentBreakdown({
      'cash': 114,
      'card': 0,
      'tendered_cash': 150,
      'change': 36,
      'total_collected': 114,
    }, paidAmount: 114);
    expect(breakdown, {
      'cash': 114,
      'card': 0,
      'change': 36,
      'tendered_cash': 150,
      'total_collected': 114,
    });
  });

  test(
    'mixed tender reconciles cash plus card without counting change as sales',
    () {
      expect(
        validatedInvoicePaymentBreakdown({
              'cash': 60,
              'card': 54,
              'tendered_cash': 70,
              'change': 10,
              'total_collected': 114,
            }, paidAmount: 114)!['cash']! +
            validatedInvoicePaymentBreakdown({
              'cash': 60,
              'card': 54,
              'tendered_cash': 70,
              'change': 10,
              'total_collected': 114,
            }, paidAmount: 114)!['card']!,
        114,
      );
    },
  );

  test(
    'partial collection reconciles to paid amount and leaves invoice balance',
    () {
      final breakdown = validatedInvoicePaymentBreakdown({
        'cash': 40,
        'card': 0,
        'tendered_cash': 50,
        'change': 10,
        'total_collected': 40,
        'remaining': 74,
      }, paidAmount: 40);
      expect(breakdown?['cash'], 40);
      expect(breakdown?['total_collected'], 40);
      expect(breakdown?['change'], 10);
    },
  );

  test('returned collections reconcile net paid with gross tender history', () {
    final breakdown = validatedInvoicePaymentBreakdown({
      'cash': 25,
      'card': 50,
      'gross_cash_collected': 40,
      'gross_card_collected': 50,
      'collection_returns_cash': 15,
      'collection_returns_card': 0,
      'sales_refunds_cash': 0,
      'sales_refunds_card': 0,
      'tendered_cash': 40,
      'change': 0,
      'total_collected': 75,
    }, paidAmount: 75);
    expect(breakdown?['cash'], 25);
    expect(breakdown?['card'], 50);
    expect(breakdown?['total_collected'], 75);
    expect(
      () => validatedInvoicePaymentBreakdown({
        'cash': 24,
        'card': 50,
        'gross_cash_collected': 40,
        'gross_card_collected': 50,
        'collection_returns_cash': 15,
        'tendered_cash': 40,
        'total_collected': 74,
      }, paidAmount: 74),
      throwsFormatException,
    );
  });

  test('mismatched cash, change or collected totals are rejected', () {
    expect(
      () => validatedInvoicePaymentBreakdown({
        'cash': 114,
        'card': 0,
        'tendered_cash': 150,
        'change': 35,
      }, paidAmount: 114),
      throwsFormatException,
    );
    expect(
      () => validatedInvoicePaymentBreakdown({
        'cash': 114,
        'card': 0,
        'change': 36,
        'total_collected': 115,
      }, paidAmount: 114),
      throwsFormatException,
    );
  });
}
