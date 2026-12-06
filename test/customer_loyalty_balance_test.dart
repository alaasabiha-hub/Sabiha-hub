import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/customer_loyalty_balance.dart';

void main() {
  group('customer reward wallet response scope', () {
    bool current({
      String? requested = 'customer-a',
      String? active = 'customer-a',
      int requestedIdentity = 2,
      int activeIdentity = 2,
      int request = 5,
      int activeRequest = 5,
    }) => customerLoyaltyResponseIsCurrent(
      requestedCustomerId: requested,
      activeCustomerId: active,
      requestedIdentityRevision: requestedIdentity,
      activeIdentityRevision: activeIdentity,
      requestRevision: request,
      activeRequestRevision: activeRequest,
    );

    test('accepts only the current account and latest wallet request', () {
      expect(current(), isTrue);
      expect(current(active: 'customer-b'), isFalse);
      expect(current(requestedIdentity: 1), isFalse);
      expect(current(request: 4), isFalse);
      expect(current(requested: null, active: null), isFalse);
    });
  });

  group('customer loyalty balance parsing', () {
    test('an absent legacy row is an empty legacy balance', () {
      expect(customerLoyaltyBalanceFromRows(const []), 0);
    });

    test('accepts only finite whole non-negative point counts', () {
      expect(
        customerLoyaltyBalanceFromRows([
          {'points_balance': 42},
        ]),
        42,
      );
      expect(
        customerLoyaltyBalanceFromRows([
          {'points_balance': 42.0},
        ]),
        42,
      );
    });

    test(
      'malformed, fractional, negative and unsafe values stay unavailable',
      () {
        for (final value in <Object?>[
          null,
          '42',
          double.nan,
          double.infinity,
          -1,
          1.5,
          9007199254740992,
        ]) {
          expect(
            customerLoyaltyBalanceFromRows([
              {'points_balance': value},
            ]),
            isNull,
            reason: 'must not fabricate a display balance for $value',
          );
        }
      },
    );
  });
}
