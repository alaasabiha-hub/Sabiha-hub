import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:sabiha_hub/customer_order_presentation.dart';

void main() {
  test('customer order statuses are localized for Arabic and English', () {
    expect(
      customerOrderStatusLabel('received', arabic: true),
      'تم استلام الطلب',
    );
    expect(
      customerOrderStatusLabel('received', arabic: false),
      'Order received',
    );
    expect(
      customerOrderStatusLabel('out_for_delivery', arabic: true),
      'خرج للتوصيل',
    );
    expect(
      customerOrderStatusLabel('future_status', arabic: false),
      'future status',
    );
  });

  test(
    'invoice tokens attach only to an invoice in the customer own orders',
    () {
      const ownOrder = 'own-order';
      const otherOrder = 'other-order';
      const invoiceId = 'invoice-own';
      const token = '00000000-0000-4000-8000-000000000001';
      final linked = attachCustomerInvoiceTokens(
        invoices: const [
          {'invoice_id': invoiceId, 'order_id': ownOrder},
        ],
        secureDocuments: const [
          {
            'invoice_id': invoiceId,
            'order_id': otherOrder,
            'document_token': token,
          },
          {
            'invoice_id': invoiceId,
            'order_id': ownOrder,
            'document_token': 'not-a-token',
          },
        ],
        ownOrderIds: const {ownOrder},
      );
      expect(linked.single['document_token'], isNull);

      final exact = attachCustomerInvoiceTokens(
        invoices: const [
          {'invoice_id': invoiceId, 'order_id': ownOrder},
        ],
        secureDocuments: const [
          {
            'invoice_id': invoiceId,
            'order_id': ownOrder,
            'document_token': token,
          },
        ],
        ownOrderIds: const {ownOrder},
      );
      expect(exact.single['document_token'], token);
    },
  );

  test('saved product payment choice never masquerades as payment', () {
    final card = CustomerStorePaymentIntent.fromOrder({
      'payment_preference': 'card_terminal',
      // Even malformed or stale caller data cannot turn this preference into
      // a paid status; only the secured invoice payment summary can do that.
      'payment_status': 'paid',
    });
    expect(card.paymentStatus, 'awaiting_terminal_payment');
    expect(card.label(arabic: true), contains('لم تُسجل دفعة'));
    expect(card.label(arabic: false), contains('No payment recorded'));

    final cash = CustomerStorePaymentIntent.fromOrder({
      'payment_preference': 'cash_on_receipt',
    });
    expect(cash.paymentStatus, 'unpaid');
    expect(cash.label(arabic: true), contains('نقدًا عند الاستلام'));

    final legacy = CustomerStorePaymentIntent.fromOrder(const {});
    expect(legacy.preference, isNull);
    expect(legacy.paymentStatus, 'unpaid');
    expect(legacy.label(arabic: false), contains('not recorded'));
  });

  test('customer payment summary accepts reconciled invoice facts only', () {
    final partial = CustomerInvoicePaymentSummary.fromDocument({
      'payment_status': 'partially_paid',
      'paid_amount': 35,
      'amount_outstanding': 65,
      'payment_breakdown': {'cash': 20, 'card': 15, 'total_collected': 35},
    });
    expect(partial?.status, 'partially_paid');
    expect(partial?.paidAmount, 35);
    expect(partial?.amountOutstanding, 65);
    expect(partial?.cashAmount, 20);
    expect(partial?.cardAmount, 15);

    final inconsistentTenders = CustomerInvoicePaymentSummary.fromDocument({
      'payment_status': 'paid',
      'paid_amount': 100,
      'amount_outstanding': 0,
      'payment_breakdown': {'cash': 60, 'card': 10, 'total_collected': 70},
    });
    expect(inconsistentTenders?.status, 'paid');
    expect(inconsistentTenders?.paidAmount, 100);
    expect(inconsistentTenders?.cashAmount, isNull);
    expect(inconsistentTenders?.cardAmount, isNull);

    expect(
      CustomerInvoicePaymentSummary.fromDocument({
        'payment_status': 'future_payment_state',
        'paid_amount': 500,
      }),
      isNull,
    );
    expect(
      CustomerInvoicePaymentSummary.fromDocument({
        'payment_status': 'paid',
        'paid_amount': double.infinity,
        'amount_outstanding': -1,
      })?.paidAmount,
      isNull,
    );
  });

  test(
    'customer order progress follows product and service lifecycle safely',
    () {
      final product = CustomerOrderProgress.from(
        orderType: 'product',
        status: 'out_for_delivery',
      );
      expect(product?.stages, [
        'confirmed',
        'preparing',
        'out_for_delivery',
        'delivered',
      ]);
      expect(product?.currentIndex, 2);
      final service = CustomerOrderProgress.from(
        orderType: 'service',
        status: 'quality_check',
      );
      expect(service?.stages, [
        'confirmed',
        'received',
        'in_progress',
        'quality_check',
        'completed',
      ]);
      expect(service?.currentIndex, 3);
      final booking = CustomerOrderProgress.from(
        orderType: 'booking',
        status: 'in_progress',
      );
      expect(booking?.stages, [
        'pending',
        'confirmed',
        'in_progress',
        'completed',
      ]);
      expect(booking?.currentIndex, 2);
      expect(
        CustomerOrderProgress.from(
          orderType: 'product',
          status: 'cancelled',
        )?.cancelled,
        isTrue,
      );
      expect(
        CustomerOrderProgress.from(orderType: 'product', status: 'unknown'),
        isNull,
      );
      expect(
        CustomerOrderProgress.from(orderType: 'unknown', status: 'pending'),
        isNull,
      );
    },
  );

  testWidgets('customer progress timeline is localized and accessible', (
    tester,
  ) async {
    final progress = CustomerOrderProgress.from(
      orderType: 'product',
      status: 'preparing',
    )!;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: CustomerOrderProgressTimeline(progress: progress)),
      ),
    );
    expect(find.text('قيد التجهيز'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('تقدم الطلب: 2 من 4')), findsOneWidget);
  });

  test('customer product order total applies the coupon exactly once', () {
    final summary = CustomerOrderAmountSummary.from(
      items: const [
        {'subtotal': 120, 'unit_price': 120, 'quantity': 1},
        {'subtotal': 80, 'unit_price': 40, 'quantity': 2},
      ],
      couponDiscount: 25,
    );
    expect(summary?.subtotal, 200);
    expect(summary?.discount, 25);
    expect(summary?.deliveryFee, 0);
    expect(summary?.total, 175);
  });

  test(
    'delivery fee is added once and must reconcile to the saved checkout total',
    () {
      final summary = CustomerOrderAmountSummary.from(
        items: const [
          {'subtotal': 120, 'unit_price': 120, 'quantity': 1},
          {'subtotal': 80, 'unit_price': 40, 'quantity': 2},
        ],
        couponDiscount: 25,
        deliveryFee: 25,
        expectedTotal: 200,
      );
      expect(summary?.subtotal, 200);
      expect(summary?.discount, 25);
      expect(summary?.deliveryFee, 25);
      expect(summary?.total, 200);
      expect(
        CustomerOrderAmountSummary.from(
          items: const [
            {'subtotal': 120, 'unit_price': 120, 'quantity': 1},
            {'subtotal': 80, 'unit_price': 40, 'quantity': 2},
          ],
          couponDiscount: 25,
          deliveryFee: 25,
          expectedTotal: 199.99,
        ),
        isNull,
        reason: 'conflicting saved totals must be reported unavailable',
      );
    },
  );

  test('legacy line items can derive subtotal but inconsistent totals stay unknown', () {
    final derived = CustomerOrderAmountSummary.from(
      items: const [
        {'unit_price': 30, 'quantity': 2},
      ],
      couponDiscount: 0,
    );
    expect(derived?.total, 60);
    expect(
      CustomerOrderAmountSummary.from(
        items: const [
          {'unit_price': 30, 'quantity': 2},
        ],
        couponDiscount: 0,
        deliveryFee: -1,
      ),
      isNull,
    );
    expect(
      CustomerOrderAmountSummary.from(
        items: const [
          {'subtotal': 30, 'unit_price': 30, 'quantity': 1},
        ],
        couponDiscount: 40,
      ),
      isNull,
    );
    expect(
      CustomerOrderAmountSummary.from(items: const [], couponDiscount: 0),
      isNull,
    );
  });

  test(
    'order totals reject overflow, non-finite lines, and fractional units',
    () {
      for (final items in [
        const [
          {'subtotal': double.maxFinite},
        ],
        const [
          {'subtotal': double.infinity},
        ],
        const [
          {'unit_price': 1e308, 'quantity': 2},
        ],
        const [
          {'unit_price': 10, 'quantity': 1.5},
        ],
        const [
          {'subtotal': 'unknown', 'unit_price': 10, 'quantity': 1},
        ],
        const [
          {'subtotal': 10, 'unit_price': 10, 'quantity': 'unknown'},
        ],
      ]) {
        expect(
          CustomerOrderAmountSummary.from(items: items, couponDiscount: 0),
          isNull,
        );
      }
    },
  );
}
