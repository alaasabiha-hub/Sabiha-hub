import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/customer_booking_ui.dart';

void main() {
  test(
    'booking slot response is scoped to its exact account and selections',
    () {
      bool current({
        String? requestedCustomer = 'customer-a',
        String? activeCustomer = 'customer-a',
        String? requestedBranch = 'branch-a',
        String? activeBranch = 'branch-a',
        String? requestedService = 'service-a',
        String? activeService = 'service-a',
        String requestedDate = '2026-11-26',
        String activeDate = '2026-11-26',
      }) => bookingSlotResponseMatches(
        requestedCustomerId: requestedCustomer,
        activeCustomerId: activeCustomer,
        requestedBranchId: requestedBranch,
        activeBranchId: activeBranch,
        requestedServiceId: requestedService,
        activeServiceId: activeService,
        requestedDate: requestedDate,
        activeDate: activeDate,
      );

      expect(current(), isTrue);
      expect(current(activeCustomer: 'customer-b'), isFalse);
      expect(current(activeBranch: 'branch-b'), isFalse);
      expect(current(activeService: 'service-b'), isFalse);
      expect(current(activeDate: '2026-11-27'), isFalse);
      expect(current(requestedBranch: null, activeBranch: null), isFalse);
    },
  );

  final bookings = [
    {
      'id': 'LOCAL-TEST-A',
      'service_name': 'Vehicle wash',
      'status': 'confirmed',
      'booking_date': '2026-11-13',
      'booking_time': '10:00',
      'quoted_price': 150,
    },
    {'id': 'LOCAL-TEST-B', 'service_name': 'Polishing', 'status': 'completed'},
    {'id': 'LOCAL-TEST-C', 'service_name': 'Wash', 'status': 'cancelled'},
  ];
  test('current/past and search keep real status and never invent prices', () {
    expect(
      filterCustomerBookings(bookings, '', 'current').map((b) => b['id']),
      ['LOCAL-TEST-A'],
    );
    expect(filterCustomerBookings(bookings, '', 'past').length, 2);
    expect(
      filterCustomerBookings(bookings, 'polish', 'past').single['id'],
      'LOCAL-TEST-B',
    );
    expect(filterCustomerBookings(bookings, ' LOCAL-TEST-A ', 'all').length, 1);
    expect(filterCustomerBookings(bookings, 'absent', 'all'), isEmpty);
  });

  testWidgets('customer service return history shows amounts and points only', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CustomerBookingServiceReturns(
            arabic: false,
            history: {
              'service_returns': [
                {
                  'return_number': 'SH-SRV-RET-000123',
                  'service_name': 'Wash',
                  'customer_status': 'refunded',
                  'refund_amount': 75,
                  'tax_amount_exact': 0.12345,
                  'points_spent': 12,
                  'points_restored': 12,
                  // These keys should never be returned to a customer, even
                  // if a stale/malformed response reaches the presentation.
                  'reason': 'internal review',
                  'commission_reversed': 20,
                  'inventory_note': 'internal stock note',
                  'actor_name': 'Private staff name',
                  'manager_approval_required': true,
                  'required_permissions': ['refunds', 'cancel'],
                  'physical_clearance_confirmed': true,
                },
              ],
            },
          ),
        ),
      ),
    );

    expect(find.textContaining('Wash · refunded'), findsOneWidget);
    expect(find.textContaining('75.00 EGP'), findsOneWidget);
    expect(find.textContaining('0.12345 EGP'), findsOneWidget);
    expect(find.textContaining('12 / 12'), findsOneWidget);
    expect(find.textContaining('internal review'), findsNothing);
    expect(find.textContaining('20.00 EGP'), findsNothing);
    expect(find.textContaining('internal stock note'), findsNothing);
    expect(find.textContaining('Private staff name'), findsNothing);
  });
  for (final size in [
    const Size(320, 568),
    const Size(390, 844),
    const Size(430, 932),
  ]) {
    for (final arabic in [true, false]) {
      testWidgets(
        'booking card fits $size arabic=$arabic and inspection navigates',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          var inspected = false;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Directionality(
                  textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
                  child: ListView(
                    children: [
                      CustomerBookingCard(
                        booking: {
                          ...bookings.first,
                          'service_name': 'العناية المتكاملة للسيارة · Interior and exterior vehicle care',
                        },
                        arabic: arabic,
                        onInspection: () => inspected = true,
                        support: TextButton(
                          onPressed: () {},
                          child: Text(arabic ? 'الدعم' : 'Support'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('150.00 EGP'), findsOneWidget);
          await tester.tap(find.byIcon(Icons.car_crash_outlined));
          expect(inspected, isTrue);
        },
      );
    }
  }
  testWidgets('missing stored quote is explicit, never zero EGP', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerBookingCard(
            booking: bookings[1],
            arabic: false,
            onInspection: () {},
            support: const SizedBox(),
          ),
        ),
      ),
    );
    expect(find.text('Price not recorded'), findsOneWidget);
    expect(find.text('0.00 EGP'), findsNothing);
  });

  testWidgets(
    'customer sees exact tax update acceptance only when the server offers it',
    (tester) async {
      var accepted = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomerBookingCard(
              booking: {
                ...bookings.first,
                'tax_terms': {'customer_acceptance_available': true},
              },
              arabic: false,
              onInspection: () {},
              onAcceptTaxQuote: () => accepted = true,
              support: const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Review and accept updated price and tax'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('accept_booking_tax_LOCAL-TEST-A')),
      );
      expect(accepted, isTrue);
    },
  );

  testWidgets('booking points action requires a current server-ready quote', (
    tester,
  ) async {
    var redeemed = false;
    final booking = {
      ...bookings.first,
      'payment_status': 'unpaid',
      'tax_terms': {
        'collection_allowed': true,
        'collected': false,
        'discount': 0,
      },
      'points_options': {
        'enabled': true,
        'state': 'ready',
        'buckets': [
          {'earning_policy_id': 'earning-policy', 'available_points': '8'},
        ],
      },
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerBookingCard(
            booking: booking,
            arabic: false,
            onInspection: () {},
            onRedeemPoints: () => redeemed = true,
            support: const SizedBox(),
          ),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('redeem_booking_points_LOCAL-TEST-A')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('redeem_booking_points_LOCAL-TEST-A')),
    );
    expect(redeemed, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerBookingCard(
            booking: {
              ...booking,
              'tax_terms': {'collection_allowed': false, 'discount': 0},
            },
            arabic: false,
            onInspection: () {},
            onRedeemPoints: () {},
            support: const SizedBox(),
          ),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('redeem_booking_points_LOCAL-TEST-A')),
      findsNothing,
    );
  });

  testWidgets('customer can accept a quoted extra service on same booking', (
    tester,
  ) async {
    Map<String, dynamic>? accepted;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              CustomerBookingCard(
                booking: {
                  ...bookings.first,
                  'payment_status': 'unpaid',
                  'service_addons': [
                    {
                      'request_id': 'addon-request',
                      'service_name': 'Interior detail',
                      'service_name_en': 'Interior detail',
                      'booking_date': '2026-11-28',
                      'booking_time': '13:30:00',
                      'total': 220.5,
                      'quote_hash': 'a' * 64,
                      'booking_created': false,
                    },
                  ],
                },
                arabic: false,
                onInspection: () {},
                onAcceptServiceAddon: (addon) => accepted = addon,
                support: const SizedBox(),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Interior detail'), findsOneWidget);
    expect(find.textContaining('220.5 EGP'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('accept_service_addon_addon-request')),
    );
    expect(accepted?['request_id'], 'addon-request');
  });
}
