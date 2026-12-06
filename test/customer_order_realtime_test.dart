import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/customer_order_realtime.dart';

void main() {
  test('same customer session does not rebind or reload order history', () {
    expect(
      customerOrderRealtimeIdentityChanged('customer-a', 'customer-a'),
      isFalse,
    );
    expect(
      shouldReloadCustomerOrdersAfterAuthChange('customer-a', 'customer-a'),
      isFalse,
    );
  });

  test('new customer session rebinds and reloads only the new account', () {
    expect(
      customerOrderRealtimeIdentityChanged('customer-a', 'customer-b'),
      isTrue,
    );
    expect(
      shouldReloadCustomerOrdersAfterAuthChange('customer-a', 'customer-b'),
      isTrue,
    );
  });

  test('sign-out rebinds to no identity and clears without a data read', () {
    expect(customerOrderRealtimeIdentityChanged('customer-a', null), isTrue);
    expect(
      shouldReloadCustomerOrdersAfterAuthChange('customer-a', null),
      isFalse,
    );
  });

  test('first restored customer session triggers a fresh read', () {
    expect(
      shouldReloadCustomerOrdersAfterAuthChange(null, 'customer-a'),
      isTrue,
    );
  });

  test('current cashier loyalty hint refreshes offers and reward wallet', () {
    var offers = 0;
    var wallet = 0;
    final current = customerLoyaltyHintBelongsToActiveIdentity(
      mounted: true,
      hintCustomerId: 'customer-a',
      activeCustomerId: 'customer-a',
    );

    refreshCustomerLoyaltyViews(
      isCurrent: current,
      refreshOffers: () => offers++,
      refreshRewardWallet: () => wallet++,
    );

    expect(offers, 1);
    expect(wallet, 1);
  });

  test(
    'stale, signed-out, or disposed customer hint refreshes neither view',
    () {
      for (final scenario in [
        (mounted: true, hint: 'customer-a', active: 'customer-b'),
        (mounted: true, hint: 'customer-a', active: null),
        (mounted: false, hint: 'customer-a', active: 'customer-a'),
      ]) {
        var offers = 0;
        var wallet = 0;
        refreshCustomerLoyaltyViews(
          isCurrent: customerLoyaltyHintBelongsToActiveIdentity(
            mounted: scenario.mounted,
            hintCustomerId: scenario.hint,
            activeCustomerId: scenario.active,
          ),
          refreshOffers: () => offers++,
          refreshRewardWallet: () => wallet++,
        );
        expect(offers, 0);
        expect(wallet, 0);
      }
    },
  );
}
