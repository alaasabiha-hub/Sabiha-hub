import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:sabiha_hub/cashier_checkout.dart';
import 'package:sabiha_hub/cashier_invoice_draft.dart';

class CheckoutGateway implements CashierCartGateway {
  bool live = true, issued = false, paid = false, partial = false, lose = false;
  bool mixedPayment = false;
  bool includeCurrentShift = true;
  bool unboundSubject = false;
  bool canCollect = true;
  bool walkInServicesEnabled = true;
  int appointmentTimeResolutions = 0;
  String? collectionBlockReason;
  String currentShiftId = 'shift';
  bool terminalEnabled = true;
  bool splitTenderEnabled = false;
  List<Map<String, dynamic>> openShifts = const [
    {
      'id': 'shift',
      'cashier_name': 'QA cashier',
      'opened_local': '2026-11-15T10:00:00',
    },
  ];
  double draftTotal = 114;
  bool stopWork = false, adjusted = false, unpaidStop = false;
  bool corruptCashReceiptOnce = false;
  bool staleQuoteOnCheckoutRetry = false;
  double cashTendered = 114;
  double cashCollected = 0, cashChange = 0;
  double partialCollected = 0;
  double externalCollected = 0;
  double partialCashTendered = 0;
  int cashLedgerEntries = 0;
  int checkoutStatusReads = 0;
  String? cashRequest;
  Map<String, dynamic>? lastCheckoutReceipt;
  Object? afterReceiptFailure, beforeReceiptFailure;
  Object? checkoutReadFailure;
  Object? issueFailure;
  final changed = StreamController<void>.broadcast();
  final mutations = <Map<String, dynamic>>[];
  Completer<Map<String, dynamic>>? waiting;
  @override
  bool get current => live;
  @override
  Stream<void> get changes => changed.stream;
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (name == 'get_cashier_mixed_points_context') {
      return {'enabled': false, 'buckets': [], 'documents': []};
    }
    if (name == 'get_cashier_mixed_visits_context') {
      return {'enabled': false, 'state': 'unavailable', 'options': []};
    }
    if (name == 'get_cashier_cash_tender') {
      return paid
          ? {
              'exists': true,
              'tendered_amount': cashTendered,
              'collected_amount': adjusted ? 80 : draftTotal,
              'change_given': cashTendered - (adjusted ? 80 : draftTotal),
            }
          : {'exists': false};
    }
    if (name == 'get_cashier_checkout_state') {
      if (checkoutReadFailure != null) throw checkoutReadFailure!;
      return {
        'kind': 'cashier_checkout_state_v1',
        'draft_id': 'draft',
        'draft_version': 1,
        'branch_id': 'branch',
        'state': issued ? 'issued' : 'draft',
        'role': 'owner',
        'local_now': '2026-11-15T12:00:00',
        'local_today': '2026-11-15',
        'binding': unboundSubject
            ? {'state': 'unbound', 'binding_version': 0, 'subject': null}
            : {
                'state': 'bound',
                'binding_version': 2,
                'subject': {'kind': 'app_customer'},
              },
        'open_shifts': openShifts,
        if (includeCurrentShift) 'current_shift_id': currentShiftId,
        'can_collect': canCollect,
        'cashier_walk_in_services_enabled': walkInServicesEnabled,
        if (collectionBlockReason != null)
          'collection_block_reason': collectionBlockReason,
        'can_refund': true,
        'terminal_manual_enabled': terminalEnabled,
        'split_tender_enabled': splitTenderEnabled,
        'invoice': issued
            ? {
                'id': 'invoice',
                'number': 'SH-INV-000001',
                'payment_method': mixedPayment ? 'mixed' : 'cash',
                'token': 'token',
                'total': draftTotal,
                if (adjusted) 'payable': 80,
                if (adjusted) 'unpaid_credit_amount': 34,
                if (adjusted) 'credit_version': 'qa-credit-version',
                'refunded_amount': 0,
                'payment_status': paid
                    ? 'paid'
                    : partial
                    ? 'partially_paid'
                    : 'unpaid',
                if (partial || paid)
                  'collected_amount': partialCollected + externalCollected,
                if (partial || paid)
                  'cash_collected': partialCollected + externalCollected,
                if (partial || paid) 'card_collected': 0,
                if (partial || paid)
                  'remaining_amount':
                      draftTotal - partialCollected - externalCollected,
                if (partial || paid)
                  'payment_parts': [
                    {
                      'method': 'cash',
                      'amount': partialCollected,
                      'cash_tendered': partialCashTendered,
                      'change_given': partialCashTendered - partialCollected,
                    },
                  ],
              }
            : null,
        'work': stopWork
            ? [
                {
                  'order_id': 'work',
                  'name': 'خدمة',
                  'name_en': 'Service',
                  'status': 'in_progress',
                  'reference': 'SH-BKG-000001',
                  'can_open': true,
                  'can_cancel': !unpaidStop,
                  'can_cancel_unpaid': unpaidStop,
                  'unpaid_credit_preview_amount': 34,
                  'physical_clearance_required': true,
                },
              ]
            : [],
        'refund_history': [],
        'refundable_lines': paid
            ? [
                {
                  'line_id': 'line',
                  'name': 'منتج',
                  'name_en': 'Product',
                  'item_type': 'product',
                  'refundable_quantity': 1,
                },
              ]
            : [],
      };
    }
    if (name == 'get_cashier_checkout_request_status') {
      checkoutStatusReads++;
      if (paid && lastCheckoutReceipt != null) {
        return {
          'kind': 'cashier_checkout_request_status_v1',
          'state': 'paid',
          'retry_same_request': false,
          'receipt': Map<String, dynamic>.from(lastCheckoutReceipt!),
        };
      }
      return {
        'kind': 'cashier_checkout_request_status_v1',
        'state': issued ? 'invoice_issued_unpaid' : 'not_committed',
        'retry_same_request': true,
      };
    }
    if (name == 'resolve_cashier_start_time') {
      appointmentTimeResolutions++;
      return {'start_at': '2026-11-15T10:10:00Z'};
    }
    if (name == 'preview_cashier_installment_refund') {
      final amount = (params['p_amount'] as num).toDouble();
      return {
        'amount': amount,
        'quote_only': true,
        'financial_event_created': false,
        'quote_hash': 'installment-return-hash',
        'remaining_balance_after': draftTotal - partialCollected + amount,
      };
    }
    if (name == 'preview_cashier_refund_lines') {
      return {
        'amount': draftTotal,
        'quote_only': true,
        'financial_event_created': false,
        'quote_hash': 'server-hash',
        'lines': [
          {
            'name': 'منتج',
            'name_en': 'Product',
            'quantity': 1,
            'amount': 114,
            'restock': false,
          },
        ],
      };
    }
    mutations.add(
      jsonDecode(jsonEncode({'name': name, 'params': params}))
          as Map<String, dynamic>,
    );
    if (beforeReceiptFailure != null) {
      final failure = beforeReceiptFailure!;
      beforeReceiptFailure = null;
      throw failure;
    }
    if (name == 'cashier_checkout_draft_with_cash' &&
        staleQuoteOnCheckoutRetry &&
        mutations.where((m) => m['name'] == name).length > 1) {
      throw const PostgrestException(
        message:
            'Prices, stock or classification changed; save and confirm again',
        code: '55000',
      );
    }
    if (waiting != null) return waiting!.future;
    Map<String, dynamic> result;
    if (name == 'cashier_checkout_draft_with_cash') {
      issued = true;
      final amount = (params['p_collection_amount'] as num).toDouble();
      final tender = (params['p_cash_tendered'] as num).toDouble();
      partialCollected = amount;
      partialCashTendered = tender;
      partial = amount < draftTotal;
      paid = !partial;
      cashTendered = tender;
      cashCollected = amount;
      cashChange = tender - amount;
      cashLedgerEntries++;
      result = {
        'kind': 'cashier_draft_cash_checkout_v1',
        'issued': true,
        'invoice_id': 'invoice',
        'invoice_number': 'SH-INV-000001',
        'payment_id': params['p_payment_request'],
        'sale_recorded': paid,
        'payment_status': paid ? 'paid' : 'partially_paid',
        'cash_tendered': tender,
        'collected_amount': amount,
        'change_given': tender - amount,
        'remaining_amount': draftTotal - amount,
        'payment_gateway_invoked': false,
      };
    } else if (name.startsWith('issue_cashier_')) {
      if (issueFailure != null) throw issueFailure!;
      issued = true;
      result = {'issued': true, 'invoice_id': 'invoice'};
    } else if (name == 'confirm_cashier_cash_payment_with_tender') {
      final request = params['p_request'] as String;
      final tender = (params['p_cash_tendered'] as num).toDouble();
      if (cashRequest != null &&
          (cashRequest != request || cashTendered != tender)) {
        throw const PostgrestException(
          message: 'Cash already confirmed with different tender evidence',
          code: '40001',
        );
      }
      if (cashRequest == null) {
        cashRequest = request;
        cashTendered = tender;
        cashCollected = adjusted ? 80 : draftTotal;
        cashChange = cashTendered - cashCollected;
        cashLedgerEntries++;
      }
      paid = true;
      result = {
        'invoice_id': 'invoice',
        'payment_id': cashRequest,
        'sale_recorded': true,
        'cash_tendered': cashTendered,
        'collected_amount': cashCollected,
        'change_given': cashChange,
      };
      if (corruptCashReceiptOnce) {
        corruptCashReceiptOnce = false;
        result['change_given'] = cashChange + 1;
      }
    } else if (name == 'record_cashier_installment') {
      final amount = (params['p_amount'] as num).toDouble();
      final tender = (params['p_cash_tendered'] as num).toDouble();
      final previouslyCollected = partialCollected + externalCollected;
      partialCollected += amount;
      partialCashTendered += tender;
      partial = partialCollected + externalCollected < draftTotal;
      paid = !partial;
      cashLedgerEntries++;
      result = {
        'invoice_id': 'invoice',
        'payment_id': params['p_request'],
        'method': params['p_method'],
        'amount': amount,
        'previously_collected': previouslyCollected,
        'collected_amount': previouslyCollected + amount,
        'remaining_amount': draftTotal - partialCollected - externalCollected,
        'payment_status': partial ? 'partially_paid' : 'paid',
        'sale_recorded': paid,
        'change_given': tender - amount,
      };
    } else if ((name == 'cancel_cashier_service' ||
        name == 'cancel_unpaid_cashier_service')) {
      result = {
        'request_id': params['p_request'],
        'order_id': params['p_order'],
        'status': 'cancelled',
        'financial_refund_performed': false,
        'unpaid_credit_applied': unpaidStop,
      };
    } else if (name == 'confirm_cashier_installment_refund') {
      final amount = (params['p_amount'] as num).toDouble();
      partialCollected -= amount;
      result = {
        'invoice_id': 'invoice',
        'refund_id': params['p_request'],
        'event_type': 'collection_refund',
        'sales_refund': false,
        'amount': amount,
      };
    } else if (name == 'confirm_cashier_refund') {
      result = {'invoice_id': 'invoice', 'refund_id': params['p_request']};
    } else {
      throw StateError('Unexpected RPC $name');
    }
    if (name == 'cashier_checkout_draft_with_cash') {
      lastCheckoutReceipt = Map<String, dynamic>.from(result);
    }
    if (afterReceiptFailure != null) {
      final failure = afterReceiptFailure!;
      afterReceiptFailure = null;
      throw failure;
    }
    if (lose) {
      lose = false;
      throw TimeoutException('Lost acknowledgement');
    }
    return result;
  }
}

Future<void> mount(
  WidgetTester tester,
  CheckoutGateway g,
  String lang,
  double width, {
  bool services = false,
  bool issueAllowed = true,
  bool compactPayment = false,
  bool inventoryShortageWarning = false,
  double? compactHeight,
  String? issueBlockedMessage,
  ValueChanged<bool>? busy,
  VoidCallback? issued,
  ValueChanged<Map<String, dynamic>>? cashSaleCompleted,
  VoidCallback? pinSessionRejected,
}) async {
  final arabicFont = FontLoader('NotoNaskhArabic')
    ..addFont(rootBundle.load('assets/NotoNaskhArabic-Regular.ttf'));
  await arabicFont.load();
  final latinFont = FontLoader('SabihaRoboto')
    ..addFont(rootBundle.load('assets/Roboto-Regular.ttf'));
  await latinFont.load();
  final iconFont = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await iconFont.load();
  tester.view.physicalSize = Size(width, compactHeight ?? 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(g.changed.close);
  final panel = CashierCheckoutPanel(
    gateway: g,
    branch: 'branch',
    draft: 'draft',
    version: 1,
    draftTotal: g.draftTotal,
    hasServices: services,
    issueAllowed: issueAllowed,
    issueBlockedMessageAr: issueBlockedMessage,
    issueBlockedMessageEn: issueBlockedMessage,
    compactPayment: compactPayment,
    inventoryShortageWarning: inventoryShortageWarning,
    onMutationBusy: busy ?? (_) {},
    onIssued: issued ?? () {},
    onCashSaleCompleted: cashSaleCompleted,
    onPinSessionRejected: pinSessionRejected,
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(lang),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        fontFamily: 'NotoNaskhArabic',
        fontFamilyFallback: const ['SabihaRoboto'],
      ),
      home: Scaffold(
        body: compactPayment
            ? Center(
                child: SizedBox(
                  width: width > 720 ? 700 : width - 24,
                  height: compactHeight ?? 680,
                  child: Dialog(
                    insetPadding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
                          child: Row(
                            children: [
                              const Icon(Icons.point_of_sale_outlined),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  lang == 'ar'
                                      ? 'الدفع وإصدار الإيصال'
                                      : 'Payment and receipt',
                                ),
                              ),
                              IconButton(
                                onPressed: () {},
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                            child: panel,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            : SingleChildScrollView(child: panel),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('expired cashier PIN routes back to PIN entry', (tester) async {
    final g = CheckoutGateway()
      ..checkoutReadFailure = const PostgrestException(
        message: 'Cashier PIN required',
        code: '42501',
      );
    var requestedRenewal = false;
    await mount(
      tester,
      g,
      'en',
      640,
      pinSessionRejected: () => requestedRenewal = true,
    );
    await tester.pumpAndSettle();
    expect(requestedRenewal, isTrue);
    expect(find.textContaining('Unable to confirm'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('product-only cash ticket needs no customer or vehicle', (
    tester,
  ) async {
    final gateway = CheckoutGateway()
      ..draftTotal = 35
      ..cashTendered = 35
      ..unboundSubject = true;
    await mount(tester, gateway, 'en', 390, compactPayment: true);

    expect(find.textContaining('Link the customer and vehicle'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('cashier_payment_confirm')),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const ValueKey('cashier_payment_confirm')));
    await tester.pumpAndSettle();
    expect(gateway.mutations, hasLength(1));
    expect(
      gateway.mutations.single['name'],
      'cashier_checkout_draft_with_cash',
    );
    final params = gateway.mutations.single['params'] as Map;
    expect(params['p_issue_mode'], 'product');
    expect(params['p_expected_binding_version'], 0);
    expect(gateway.cashLedgerEntries, 1);
    expect(gateway.paid, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('35 EGP sale preserves 100 EGP cash tender and 65 change', (
    tester,
  ) async {
    final gateway = CheckoutGateway()
      ..draftTotal = 35
      ..cashTendered = 35
      ..unboundSubject = true;
    await mount(tester, gateway, 'en', 390, compactPayment: true);
    await tester.enterText(
      find.byKey(const ValueKey('checkout_new_cash_tender')),
      '100',
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Change for customer: 65.00 EGP'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('cashier_payment_confirm')));
    await tester.pumpAndSettle();

    final params = gateway.mutations.single['params'] as Map;
    expect(params['p_collection_amount'], 35);
    expect(params['p_cash_tendered'], 100);
    expect(gateway.cashCollected, 35);
    expect(gateway.cashChange, 65);
    expect(gateway.cashLedgerEntries, 1);
    expect(tester.takeException(), isNull);
  });

  for (final language in ['ar', 'en']) {
    testWidgets('compact payment design golden $language', (tester) async {
      final gateway = CheckoutGateway()
        ..draftTotal = 180
        ..terminalEnabled = false
        ..splitTenderEnabled = false;
      await mount(
        tester,
        gateway,
        language,
        1024,
        compactPayment: true,
        compactHeight: 620,
      );
      await expectLater(
        find.byType(Dialog),
        matchesGoldenFile('goldens/cashier_payment_modal_$language.png'),
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final language in ['ar', 'en']) {
    testWidgets('compact Revel-like cash lane remains ready $language', (
      tester,
    ) async {
      final gateway = CheckoutGateway()
        ..draftTotal = 180
        ..cashTendered = 180
        ..terminalEnabled = false
        ..splitTenderEnabled = false
        ..openShifts = const [
          {
            'id': 'shift',
            'cashier_name': 'QA cashier',
            'opened_local': '2026-11-15T10:00:00',
          },
          {
            'id': 'manager-visible-other-shift',
            'cashier_name': 'Other employee',
            'opened_local': '2026-11-15T10:10:00',
          },
        ];
      await mount(
        tester,
        gateway,
        language,
        390,
        compactPayment: true,
        compactHeight: 560,
      );
      await expectLater(
        find.byType(Dialog),
        matchesGoldenFile('goldens/cashier_payment_modal_mobile_$language.png'),
      );

      const paymentIcons = {
        'cash': Icons.payments_outlined,
        'card': Icons.credit_card_outlined,
        'split': Icons.call_split_rounded,
        'pay_later': Icons.schedule_outlined,
      };
      for (final method in ['cash', 'card', 'split', 'pay_later']) {
        final tile = find.byKey(ValueKey('cashier_payment_method_$method'));
        expect(tile, findsOneWidget);
        final icon = find.descendant(of: tile, matching: find.byType(Icon));
        expect(icon, findsOneWidget);
        expect(tester.widget<Icon>(icon).icon, paymentIcons[method]);
      }
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('cashier_payment_method_card')),
            )
            .onTap,
        isNull,
      );
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('cashier_payment_method_split')),
            )
            .onTap,
        isNull,
      );
      expect(
        find.byKey(const ValueKey('cashier_payment_key_1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cashier_payment_key_backspace')),
        findsOneWidget,
      );
      final keySize = tester.getSize(
        find.byKey(const ValueKey('cashier_payment_key_1')),
      );
      expect(keySize.width, keySize.height);
      final key1X = tester
          .getCenter(find.byKey(const ValueKey('cashier_payment_key_1')))
          .dx;
      final key2X = tester
          .getCenter(find.byKey(const ValueKey('cashier_payment_key_2')))
          .dx;
      final key3X = tester
          .getCenter(find.byKey(const ValueKey('cashier_payment_key_3')))
          .dx;
      expect(key1X, lessThan(key2X));
      expect(key2X, lessThan(key3X));
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('cashier_payment_confirm')),
            )
            .onPressed,
        isNotNull,
        reason: 'An eligible current PIN shift and tender enable cash collect.',
      );
      await tester.enterText(
        find.byKey(const ValueKey('checkout_new_cash_tender')),
        '200',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('20.00 EGP'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pumpAndSettle();

      expect(gateway.mutations, hasLength(1));
      expect(
        gateway.mutations.single['name'],
        'cashier_checkout_draft_with_cash',
      );
      final params = gateway.mutations.single['params'] as Map;
      expect(params['p_collection_amount'], 180);
      expect(params['p_cash_tendered'], 200);
      expect(params['p_shift'], 'shift');
      expect(
        find.byKey(const ValueKey('cashier_payment_success_receipt')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        gateway.mutations,
        hasLength(1),
        reason: 'A second key cannot duplicate collection.',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('cash collection blocker explains a missing current shift', (
    tester,
  ) async {
    final gateway = CheckoutGateway()
      ..openShifts = const []
      ..includeCurrentShift = false
      ..canCollect = false
      ..collectionBlockReason = 'open_shift_required';
    await mount(tester, gateway, 'en', 390, compactPayment: true);

    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('cashier_payment_confirm')),
          )
          .onPressed,
      isNull,
    );
    expect(find.textContaining('no open shift at this branch'), findsOneWidget);
    expect(gateway.mutations, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('partial cash remains on payment lane for final balance', (
    tester,
  ) async {
    final gateway = CheckoutGateway()..draftTotal = 180;
    await mount(tester, gateway, 'en', 1024, compactPayment: true);
    await tester.enterText(
      find.byKey(const ValueKey('checkout_new_cash_tender')),
      '60',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cashier_payment_confirm')));
    await tester.pumpAndSettle();

    expect(
      gateway.mutations.single['name'],
      'cashier_checkout_draft_with_cash',
    );
    expect(
      find.byKey(const ValueKey('cashier_payment_success_receipt')),
      findsNothing,
    );
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey('checkout_new_cash_tender')),
          )
          .controller
          ?.text,
      '120.0',
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('cashier_payment_confirm')),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const ValueKey('cashier_payment_confirm')));
    await tester.pumpAndSettle();
    expect(gateway.mutations, hasLength(2));
    expect(gateway.mutations.last['name'], 'record_cashier_installment');
    expect((gateway.mutations.last['params'] as Map)['p_amount'], 120);
    expect(
      find.byKey(const ValueKey('cashier_payment_success_receipt')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('quote-only invoice button is disabled with exact blocker', (
    tester,
  ) async {
    final g = CheckoutGateway();
    await mount(
      tester,
      g,
      'en',
      1024,
      issueAllowed: false,
      issueBlockedMessage: 'Owner-reviewed tax classification is required; ETA connectivity is separate.',
    );
    expect(
      find.text(
        'Owner-reviewed tax classification is required; ETA connectivity is separate.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('checkout_issue')))
          .onPressed,
      isNull,
    );
    expect(g.mutations, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('warn stock policy informs cashier without disabling sale', (
    tester,
  ) async {
    final g = CheckoutGateway();
    await mount(tester, g, 'en', 1024, inventoryShortageWarning: true);
    expect(
      find.byKey(const ValueKey('cashier_inventory_shortage_warning')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('checkout_issue_cash')),
          )
          .onPressed,
      isNotNull,
    );
    expect(g.mutations, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cash confirmation issues and collects one invoice together', (
    tester,
  ) async {
    final gateway = CheckoutGateway();
    var invoiceIssued = false;
    final postedReceipts = <Map<String, dynamic>>[];
    await mount(
      tester,
      gateway,
      'en',
      390,
      issued: () => invoiceIssued = true,
      cashSaleCompleted: postedReceipts.add,
    );

    expect(find.byKey(const ValueKey('checkout_issue_cash')), findsOneWidget);
    expect(find.byKey(const ValueKey('checkout_issue')), findsOneWidget);
    expect(gateway.mutations, isEmpty);
    await tester.tap(find.byKey(const ValueKey('checkout_new_cash_quick_150')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('checkout_new_cash_key_1')),
      findsOneWidget,
    );
    expect(
      find.textContaining('Change for customer: 36.00 EGP'),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pumpAndSettle();

    expect(gateway.mutations, hasLength(1));
    expect(
      gateway.mutations.single['name'],
      'cashier_checkout_draft_with_cash',
    );
    final params = gateway.mutations.single['params'] as Map;
    expect(params['p_collection_amount'], 114);
    expect(params['p_cash_tendered'], 150);
    expect(gateway.cashLedgerEntries, 1);
    expect(gateway.paid, isTrue);
    expect(invoiceIssued, isTrue);
    expect(postedReceipts, hasLength(1));
    expect(
      postedReceipts.single['payment_id'],
      (gateway.mutations.single['params'] as Map)['p_payment_request'],
    );
    expect(postedReceipts.single['invoice_number'], 'SH-INV-000001');
    expect(
      find.byKey(const ValueKey('cashier_payment_success_receipt')),
      findsOneWidget,
    );
    expect(find.textContaining('Invoice total: 114.00 EGP'), findsOneWidget);
    expect(find.textContaining('Cash received: 150.00 EGP'), findsOneWidget);
    expect(find.textContaining('Change recorded: 36.00 EGP'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'uncertain atomic checkout reconciles committed receipt without replay',
    (tester) async {
      final gateway = CheckoutGateway()
        ..draftTotal = 35
        ..unboundSubject = true
        ..lose = true;
      final completed = <Map<String, dynamic>>[];
      await mount(tester, gateway, 'en', 390, cashSaleCompleted: completed.add);
      await tester.enterText(
        find.byKey(const ValueKey('checkout_new_cash_tender')),
        '100',
      );
      await tester.pumpAndSettle();
      await press(tester, 'checkout_issue_cash');

      expect(gateway.paid, isTrue);
      expect(gateway.cashLedgerEntries, 1);
      expect(gateway.mutations, hasLength(1));
      expect(find.byKey(const ValueKey('checkout_retry')), findsOneWidget);

      await press(tester, 'checkout_retry');

      expect(gateway.checkoutStatusReads, 1);
      expect(gateway.mutations, hasLength(1));
      expect(gateway.cashLedgerEntries, 1);
      expect(completed, hasLength(1));
      expect(completed.single['invoice_number'], 'SH-INV-000001');
      expect(completed.single['collected_amount'], 35);
      expect(completed.single['change_given'], 65);
      expect(find.byKey(const ValueKey('checkout_retry')), findsNothing);
      expect(
        find.byKey(const ValueKey('cashier_payment_success_receipt')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'compact payment can reconcile an uncertain checkout and show stale quote rejection',
    (tester) async {
      final gateway = CheckoutGateway()
        ..draftTotal = 35
        ..unboundSubject = true
        ..cashTendered = 100
        ..beforeReceiptFailure = TimeoutException('gateway timed out')
        ..staleQuoteOnCheckoutRetry = true;
      await mount(tester, gateway, 'en', 390, compactPayment: true);

      await tester.tap(find.byKey(const ValueKey('cashier_payment_confirm')));
      await tester.pumpAndSettle();
      expect(gateway.mutations, hasLength(1));
      expect(gateway.cashLedgerEntries, 0);
      expect(
        find.byKey(const ValueKey('cashier_payment_reconcile')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('cashier_payment_reconcile')),
            )
            .onPressed,
        isNotNull,
      );

      await tester.tap(find.byKey(const ValueKey('cashier_payment_reconcile')));
      await tester.pumpAndSettle();

      expect(gateway.checkoutStatusReads, 1);
      expect(gateway.mutations, hasLength(2));
      expect(gateway.mutations.first, gateway.mutations.last);
      expect(gateway.paid, isFalse);
      expect(gateway.cashLedgerEntries, 0);
      expect(
        find.byKey(const ValueKey('cashier_payment_reconcile')),
        findsNothing,
      );
      expect(
        find.textContaining(
          'No payment was recorded: price, stock, or classification changed',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'uncommitted atomic checkout replays only the original idempotency keys',
    (tester) async {
      final gateway = CheckoutGateway()
        ..draftTotal = 35
        ..unboundSubject = true
        ..beforeReceiptFailure = TimeoutException('response timed out');
      await mount(tester, gateway, 'en', 390);
      await tester.enterText(
        find.byKey(const ValueKey('checkout_new_cash_tender')),
        '100',
      );
      await tester.pumpAndSettle();
      await press(tester, 'checkout_issue_cash');
      expect(gateway.paid, isFalse);
      expect(gateway.cashLedgerEntries, 0);
      expect(find.byKey(const ValueKey('checkout_retry')), findsOneWidget);

      await press(tester, 'checkout_retry');

      expect(gateway.checkoutStatusReads, 1);
      expect(gateway.mutations, hasLength(2));
      expect(gateway.mutations.first, gateway.mutations.last);
      expect(gateway.paid, isTrue);
      expect(gateway.cashLedgerEntries, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'direct service sale uses server time without appointment lookup',
    (tester) async {
      final gateway = CheckoutGateway()
        ..draftTotal = 180
        ..unboundSubject = true;
      await mount(tester, gateway, 'en', 1024, services: true);
      expect(
        find.byKey(const ValueKey('cashier_service_sale_mode')),
        findsOneWidget,
      );
      expect(
        find.text(
          'The server records the service and transaction time in the branch timezone. Walk-in sales require owner enablement and an active collection shift; opening hours and capacity checks apply to advance bookings.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('checkout_issue_cash')));
      await tester.pumpAndSettle();

      expect(gateway.appointmentTimeResolutions, 0);
      final mutation = gateway.mutations.single;
      expect(mutation['name'], 'cashier_checkout_draft_with_cash');
      final params = mutation['params'] as Map;
      expect(params['p_issue_mode'], 'walk_in_service');
      expect(params['p_service_start'], isNull);
      expect(params['p_shift'], 'shift');
      expect(
        params['p_expected_binding_version'],
        0,
        reason: 'cashier walk-in service does not need a customer or vehicle',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('advance service booking resolves centre time before issue', (
    tester,
  ) async {
    final gateway = CheckoutGateway()..draftTotal = 180;
    await mount(tester, gateway, 'en', 1024, services: true);
    await tester.tap(find.byKey(const ValueKey('cashier_service_sale_mode')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('cashier_appointment_date')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('cashier_appointment_time')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('checkout_issue_cash')));
    await tester.pumpAndSettle();

    expect(gateway.appointmentTimeResolutions, 1);
    final params = gateway.mutations.single['params'] as Map;
    expect(params['p_issue_mode'], 'service');
    expect(params['p_service_start'], '2026-11-15T10:10:00Z');
    expect(tester.takeException(), isNull);
  });

  testWidgets('onscreen cash keypad edits received amount without collecting', (
    tester,
  ) async {
    final gateway = CheckoutGateway();
    await mount(tester, gateway, 'en', 390);
    await tester.tap(find.byKey(const ValueKey('checkout_new_cash_key_clear')));
    await tester.tap(find.byKey(const ValueKey('checkout_new_cash_key_1')));
    await tester.tap(find.byKey(const ValueKey('checkout_new_cash_key_8')));
    await tester.tap(find.byKey(const ValueKey('checkout_new_cash_key_0')));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey('checkout_new_cash_tender')),
          )
          .controller!
          .text,
      '180',
    );
    expect(gateway.mutations, isEmpty);
    expect(gateway.cashLedgerEntries, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a local command rejection clears pending without retry state', (
    tester,
  ) async {
    const message = 'Cashier action unavailable; no request was sent.';
    final gateway = CheckoutGateway()
      ..beforeReceiptFailure = const CashierCommandNotSent(message);
    await mount(tester, gateway, 'en', 390);
    await tester.enterText(
      find.byKey(const ValueKey('checkout_new_cash_tender')),
      '114',
    );
    await tester.pumpAndSettle();
    await press(tester, 'checkout_issue_cash');

    expect(find.text(message), findsOneWidget);
    expect(find.byKey(const ValueKey('checkout_retry')), findsNothing);
    expect(gateway.cashLedgerEntries, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('server tax classification rejection names remediation', (
    tester,
  ) async {
    final g = CheckoutGateway()
      ..beforeReceiptFailure = const PostgrestException(
        message: 'Active owner-reviewed item tax classification required',
        code: '55000',
      );
    await mount(tester, g, 'en', 1024);
    await press(tester, 'checkout_issue');
    // The gateway rejection is shown in the panel, not converted into a retry
    // unless the request outcome is uncertain.
    expect(g.mutations.single['name'], 'issue_cashier_invoice');
    expect(
      find.textContaining(
        'Invoice cannot be issued: the owner must review a tax classification for each item. This is separate from ETA connectivity.',
      ),
      findsOneWidget,
    );
    expect(g.issued, isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final lang in ['ar', 'en']) {
    testWidgets(
      'Unpaid cancellation shows credit and requires physical confirmation $lang',
      (tester) async {
        final g = CheckoutGateway()
          ..issued = true
          ..stopWork = true
          ..unpaidStop = true;
        await mount(tester, g, lang, lang == 'ar' ? 390 : 1440);
        await press(tester, 'checkout_stop_work');
        expect(find.textContaining('34.00'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('service_stop_reason')),
          'QA explicit unpaid cancellation',
        );
        final checks = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(CheckboxListTile),
        );
        for (final check in [checks.first, checks.last]) {
          await tester.ensureVisible(check);
          await tester.tap(check);
          await tester.pumpAndSettle();
        }
        await press(tester, 'service_stop_confirm');
        expect(g.mutations.single['name'], 'cancel_unpaid_cashier_service');
        expect(
          (g.mutations.single['params'] as Map)['p_physical_clearance'],
          true,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('Adjusted cash pins reviewed amount and credit version $lang', (
      tester,
    ) async {
      final g = CheckoutGateway()
        ..issued = true
        ..adjusted = true
        ..lose = true;
      await mount(tester, g, lang, lang == 'ar' ? 390 : 1440);
      await tester.enterText(
        find.byKey(const ValueKey('checkout_cash_tender')),
        '100',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('20.00'), findsOneWidget);
      await press(tester, 'checkout_cash');
      expect(
        g.mutations.single['name'],
        'confirm_cashier_cash_payment_with_tender',
      );
      final params = g.mutations.single['params'] as Map;
      expect(params['p_cash_tendered'], 100);
      expect(params['p_expected_payable'], 80);
      expect(params['p_credit_version'], 'qa-credit-version');
      await press(tester, 'checkout_retry');
      expect(g.mutations.first, g.mutations.last);
      expect(
        find.textContaining(lang == 'ar' ? 'الباقي المسجل' : 'Change recorded'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Cash payment records tender, net collected amount and change', (
    tester,
  ) async {
    final g = CheckoutGateway()..issued = true;
    await mount(tester, g, 'en', 390);
    await tester.enterText(
      find.byKey(const ValueKey('checkout_cash_tender')),
      '١٥٠٫٠٠',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('36.00'), findsOneWidget);
    await press(tester, 'checkout_cash');
    final sent = g.mutations.single['params'] as Map;
    expect(sent['p_cash_tendered'], 150);
    expect(g.paid, isTrue);
    expect(find.textContaining('Cash received: 150.00'), findsOneWidget);
    expect(find.textContaining('Change recorded: 36.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('partial cash collections settle one invoice in two steps', (
    tester,
  ) async {
    final g = CheckoutGateway()..issued = true;
    await mount(tester, g, 'en', 390);
    await tester.enterText(
      find.byKey(const ValueKey('checkout_collection_amount')),
      '40',
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('checkout_cash_tender')),
      '50',
    );
    await tester.pumpAndSettle();
    await press(tester, 'checkout_cash');
    expect(g.mutations.single['name'], 'record_cashier_installment');
    expect(g.cashLedgerEntries, 1);
    expect(g.partial, isTrue);
    expect(find.textContaining('Collected so far: 40.00'), findsOneWidget);
    expect(find.textContaining('Remaining: 74.00'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('checkout_collection_amount')),
      '74',
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('checkout_cash_tender')),
      '74',
    );
    await tester.pumpAndSettle();
    await press(tester, 'checkout_cash');
    expect(g.mutations, hasLength(2));
    expect(
      g.mutations.every((m) => m['name'] == 'record_cashier_installment'),
      isTrue,
    );
    expect(g.cashLedgerEntries, 2);
    expect(g.paid, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'valid installment receipt reconciles when another collection preceded it',
    (tester) async {
      final g = CheckoutGateway()
        ..issued = true
        ..externalCollected = 10;
      await mount(tester, g, 'en', 390);
      await tester.enterText(
        find.byKey(const ValueKey('checkout_collection_amount')),
        '40',
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('checkout_cash_tender')),
        '50',
      );
      await tester.pumpAndSettle();

      await press(tester, 'checkout_cash');

      expect(g.cashLedgerEntries, 1);
      expect(find.byKey(const ValueKey('checkout_retry')), findsNothing);
      expect(find.textContaining('Collected so far: 50.00'), findsOneWidget);
      expect(find.textContaining('Remaining: 64.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Cash below the amount due cannot be confirmed', (tester) async {
    final g = CheckoutGateway()..issued = true;
    await mount(tester, g, 'en', 390);
    await tester.enterText(
      find.byKey(const ValueKey('checkout_cash_tender')),
      '100',
    );
    await tester.pumpAndSettle();
    await press(tester, 'checkout_cash');
    expect(g.mutations, isEmpty);
    expect(g.paid, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Proxy Postgrest failure retains exact financial request for retry',
    (tester) async {
      final g = CheckoutGateway()
        ..issued = true
        ..afterReceiptFailure = const PostgrestException(
          message: 'Proxy lost response after commit',
          code: '502',
        );
      await mount(tester, g, 'en', 1440);
      await press(tester, 'checkout_cash');
      expect(g.paid, true);
      expect(find.byKey(const ValueKey('checkout_retry')), findsOneWidget);
      await press(tester, 'checkout_retry');
      expect(g.mutations.length, 2);
      expect(g.mutations.first, g.mutations.last);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Cash retry preserves invoice due and creates one net payment with change excluded',
    (tester) async {
      final g = CheckoutGateway()
        ..issued = true
        ..afterReceiptFailure = const PostgrestException(
          message: 'Proxy lost response after commit',
          code: '502',
        );
      await mount(tester, g, 'en', 390);
      await tester.enterText(
        find.byKey(const ValueKey('checkout_cash_tender')),
        '150',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('36.00'), findsOneWidget);

      await press(tester, 'checkout_cash');
      final first = g.mutations.single;
      final firstParams = first['params'] as Map;
      expect(firstParams['p_cash_tendered'], 150);
      expect(find.byKey(const ValueKey('checkout_retry')), findsOneWidget);

      await press(tester, 'checkout_retry');
      expect(g.mutations, hasLength(2));
      expect(g.mutations.first, g.mutations.last);
      expect(g.cashLedgerEntries, 1);
      expect(g.cashCollected, 114); // Invoice due; tender is not sales.
      expect(g.cashChange, 36); // Customer change is excluded from revenue.
      expect(g.cashCollected + g.cashChange, g.cashTendered);
      expect(find.textContaining('114.00'), findsWidgets);
      expect(find.textContaining('36.00'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Cash receipt mismatch cannot finalize until exact retry verifies',
    (tester) async {
      final g = CheckoutGateway()
        ..issued = true
        ..corruptCashReceiptOnce = true;
      await mount(tester, g, 'en', 390);
      await tester.enterText(
        find.byKey(const ValueKey('checkout_cash_tender')),
        '150',
      );
      await tester.pumpAndSettle();
      await press(tester, 'checkout_cash');

      expect(g.paid, isTrue);
      expect(g.cashLedgerEntries, 1);
      expect(find.byKey(const ValueKey('checkout_retry')), findsOneWidget);
      expect(find.textContaining('114.00'), findsWidgets);
      await press(tester, 'checkout_retry');
      expect(g.mutations, hasLength(2));
      expect(g.mutations.first, g.mutations.last);
      expect(g.cashLedgerEntries, 1);
      expect(find.textContaining('Cash received: 150.00'), findsOneWidget);
      expect(find.textContaining('Change recorded: 36.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Explicit database rejection releases pending request without marking paid',
    (tester) async {
      final g = CheckoutGateway()
        ..issued = true
        ..beforeReceiptFailure = const PostgrestException(
          message: 'Permission denied',
          code: '42501',
        );
      await mount(tester, g, 'ar', 390);
      await press(tester, 'checkout_cash');
      expect(g.paid, false);
      expect(find.byKey(const ValueKey('checkout_retry')), findsNothing);
      expect(g.mutations.length, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final lang in ['ar', 'en']) {
    testWidgets('Checkout shift uses localized date and time $lang', (
      tester,
    ) async {
      final g = CheckoutGateway()
        ..issued = true
        ..paid = true;
      await mount(tester, g, lang, lang == 'ar' ? 390 : 1440);
      expect(find.textContaining('QA cashier'), findsOneWidget);
      expect(find.textContaining('2026-11-15T10:00:00'), findsNothing);
      final labels = MaterialLocalizations.of(
        tester.element(find.byType(CashierCheckoutPanel)),
      );
      final date = DateTime(2026, 11, 15, 10);
      expect(
        find.text(
          'QA cashier · ${labels.formatMediumDate(date)} · ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(g.mutations, isEmpty);
    });
  }

  for (final language in ['ar', 'en']) {
    testWidgets(
      'Service stop requires physical clearance and keeps retry identity $language',
      (tester) async {
        final g = CheckoutGateway()
          ..issued = true
          ..paid = true
          ..stopWork = true
          ..lose = true;
        await mount(tester, g, language, language == 'ar' ? 390 : 1440);
        await press(tester, 'checkout_stop_work');
        final confirm = find.byKey(const ValueKey('service_stop_confirm'));
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        await tester.enterText(
          find.byKey(const ValueKey('service_stop_reason')),
          'QA customer requested stop',
        );
        final checks = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(CheckboxListTile),
        );
        await tester.ensureVisible(checks.last);
        await tester.tap(checks.last);
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        await tester.ensureVisible(checks.first);
        await tester.tap(checks.first);
        await tester.pumpAndSettle();
        await press(tester, 'service_stop_confirm');
        expect(g.mutations.single['name'], 'cancel_cashier_service');
        await press(tester, 'checkout_retry');
        expect(
          g.mutations.length,
          2,
          reason: g.mutations.map((entry) => entry['name']).toList().toString(),
        );
        expect(g.mutations.first, g.mutations.last);
        final params = g.mutations.first['params'] as Map;
        expect(params['p_physical_clearance'], true);
        expect(params['p_expected_status'], 'in_progress');
        expect(
          g.mutations.any((r) => r['name'] == 'confirm_cashier_refund'),
          false,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final lang in ['ar', 'en']) {
    testWidgets(
      '$lang mobile mixed issue lost ACK retries exact nonce then separate cash',
      (tester) async {
        final g = CheckoutGateway()..lose = true;
        final states = <bool>[];
        await mount(tester, g, lang, 390, services: true, busy: states.add);
        await tester.tap(
          find.text(lang == 'ar' ? 'موعد مسبق' : 'Advance booking'),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await press(tester, 'checkout_issue');
        expect(find.byKey(const ValueKey('checkout_retry')), findsOneWidget);
        expect(states.last, isTrue);
        await press(tester, 'checkout_retry');
        expect(
          g.mutations.length,
          2,
          reason: g.mutations.map((entry) => entry['name']).toList().toString(),
        );
        expect(g.mutations[0], g.mutations[1]);
        expect(g.mutations.first['name'], 'issue_cashier_mixed_invoice');
        expect(
          (g.mutations.first['params'] as Map)['p_start'],
          '2026-11-15T10:10:00Z',
        );
        expect(g.paid, isFalse);
        await press(tester, 'checkout_cash');
        expect(g.paid, isTrue);
        expect(
          g.mutations.last['name'],
          'confirm_cashier_cash_payment_with_tender',
        );
        expect(states.last, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'desktop refund requires authoritative preview and explicit consent',
    (tester) async {
      final g = CheckoutGateway()
        ..issued = true
        ..paid = true;
      await mount(tester, g, 'en', 1440);
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Refund reason'),
        'QA customer returned goods',
      );
      await press(tester, 'checkout_refund_preview');
      final confirm = find.byKey(const ValueKey('checkout_refund_confirm'));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.ensureVisible(
        find.text('I reviewed the lines, amount and stock-return decision'),
      );
      await tester.tap(
        find.text('I reviewed the lines, amount and stock-return decision'),
      );
      await tester.pumpAndSettle();
      await press(tester, 'checkout_refund_confirm');
      expect(g.mutations.single['name'], 'confirm_cashier_refund');
      final params = g.mutations.single['params'] as Map;
      expect(params['p_quote_hash'], 'server-hash');
      expect((params['p_lines'] as List).single['restock'], false);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'partial cash installment return updates balance and stays separate from sales',
    (tester) async {
      final g = CheckoutGateway()
        ..issued = true
        ..partial = true
        ..partialCollected = 40
        ..partialCashTendered = 40;
      await mount(tester, g, 'en', 1440);
      await tester.enterText(
        find.byKey(const ValueKey('installment_refund_amount')),
        '15',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Reason for returning installment'),
        'QA partial collection return',
      );
      await press(tester, 'installment_refund_preview');
      expect(find.text('Balance due after return: 89.00 EGP'), findsOneWidget);
      await tester.ensureVisible(find.text('I reviewed the amount and reason'));
      await tester.tap(find.text('I reviewed the amount and reason'));
      await tester.pumpAndSettle();
      await press(tester, 'installment_refund_confirm');
      expect(g.mutations.single['name'], 'confirm_cashier_installment_refund');
      final params = g.mutations.single['params'] as Map;
      expect(params['p_method'], 'cash');
      expect(params['p_amount'], 15);
      expect(params['p_qa_simulation'], false);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'mixed refund keeps card incomplete until provider confirmation',
    (tester) async {
      final g = CheckoutGateway()
        ..issued = true
        ..paid = true
        ..mixedPayment = true;
      await mount(tester, g, 'en', 1440);
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Refund reason'),
        'QA mixed tender refund',
      );
      await press(tester, 'checkout_refund_preview');
      final tender = find.byKey(const ValueKey('checkout_refund_tender'));
      expect(tender, findsOneWidget);
      await tester.tap(tender);
      await tester.pumpAndSettle();
      expect(find.text('Return cash'), findsAtLeastNWidgets(1));
      expect(find.text('Refund to card'), findsNothing);
      expect(find.textContaining('provider confirmation'), findsOneWidget);
      expect(g.mutations, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  for (final language in ['ar', 'en']) {
    testWidgets('returned product condition consent $language', (tester) async {
      final g = CheckoutGateway()
        ..issued = true
        ..paid = true;
      await mount(tester, g, language, language == 'ar' ? 390 : 1440);
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();
      final label = language == 'ar'
          ? 'أؤكد استلام المنتج وفحص صلاحيته للبيع قبل إعادته للمخزون'
          : 'I confirm the product was received and checked as fit for resale before restocking';
      final consent = find.widgetWithText(CheckboxListTile, label);
      await tester.ensureVisible(consent);
      expect(tester.widget<CheckboxListTile>(consent).value, false);
      await tester.tap(consent);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(consent).value, true);
      await tester.tap(consent);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(consent).value, false);
      expect(g.mutations, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('late issuance result after account switch is discarded', (
    tester,
  ) async {
    final g = CheckoutGateway()..waiting = Completer<Map<String, dynamic>>();
    var shown = 0;
    await mount(tester, g, 'ar', 390, issued: () => shown++);
    await tester.tap(find.byKey(const ValueKey('checkout_issue')));
    await tester.pump();
    g.live = false;
    g.waiting!.complete({'issued': true, 'invoice_id': 'invoice'});
    await tester.pump();
    expect(shown, 0);
    expect(find.text('SH-INV-000001'), findsNothing);
  });
}
