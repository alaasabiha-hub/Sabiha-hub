import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/cashier_session_binding.dart';

String token(String sessionId) {
  final payload = base64Url.encode(
    utf8.encode(jsonEncode({'session_id': sessionId})),
  );
  return 'header.$payload.signature';
}

void main() {
  test('access-token refresh for the same Auth session stays authorized', () {
    final oldToken = token('qa-session-one');
    final refreshedToken = token('qa-session-one');
    final binding = CashierSessionBinding(
      userId: 'qa-owner',
      accessToken: oldToken,
    );

    expect(
      binding.accept(
        transition: CashierAuthTransition.tokenRefreshed,
        userId: 'qa-owner',
        accessToken: refreshedToken,
      ),
      isFalse,
    );
    expect(
      binding.isCurrent(userId: 'qa-owner', accessToken: refreshedToken),
      isTrue,
    );
    expect(binding.invalidated, isFalse);
  });

  test(
    'sign-out invalidates the cashier even after the same user signs back in',
    () {
      final firstToken = token('qa-session-one');
      final binding = CashierSessionBinding(
        userId: 'qa-owner',
        accessToken: firstToken,
      );

      expect(
        binding.accept(
          transition: CashierAuthTransition.signedOut,
          userId: null,
          accessToken: null,
        ),
        isTrue,
      );
      expect(
        binding.accept(
          transition: CashierAuthTransition.signedIn,
          userId: 'qa-owner',
          accessToken: token('qa-session-two'),
        ),
        isFalse,
      );
      expect(
        binding.isCurrent(
          userId: 'qa-owner',
          accessToken: token('qa-session-two'),
        ),
        isFalse,
      );
    },
  );

  test('a different session or account invalidates a cashier route', () {
    for (final replacement in [
      ('qa-owner', token('qa-session-two')),
      ('qa-cashier', token('qa-session-one')),
    ]) {
      final binding = CashierSessionBinding(
        userId: 'qa-owner',
        accessToken: token('qa-session-one'),
      );
      expect(
        binding.accept(
          transition: CashierAuthTransition.signedIn,
          userId: replacement.$1,
          accessToken: replacement.$2,
        ),
        isTrue,
      );
      expect(binding.invalidated, isTrue);
    }
  });

  test(
    'legacy token without session_id accepts only same-user token refresh',
    () {
      final binding = CashierSessionBinding(
        userId: 'qa-owner',
        accessToken: 'opaque-old',
      );
      expect(
        binding.accept(
          transition: CashierAuthTransition.tokenRefreshed,
          userId: 'qa-owner',
          accessToken: 'opaque-refreshed',
        ),
        isFalse,
      );
      expect(
        binding.isCurrent(userId: 'qa-owner', accessToken: 'opaque-refreshed'),
        isTrue,
      );
      expect(
        binding.accept(
          transition: CashierAuthTransition.signedIn,
          userId: 'qa-owner',
          accessToken: 'opaque-new-login',
        ),
        isTrue,
      );
    },
  );
}
