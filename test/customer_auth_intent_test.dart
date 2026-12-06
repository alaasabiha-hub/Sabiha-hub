import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/customer_session_guard.dart';

void main() {
  group('customer signup and email verification identity binding', () {
    test('accepts the exact account and case-insensitive email', () {
      expect(
        customerAuthIntentMatches(
          expectedUserId: 'customer-a',
          returnedUserId: 'customer-a',
          expectedEmail: ' Customer@Example.test ',
          returnedEmail: 'customer@example.test',
        ),
        isTrue,
      );
    });

    test('rejects a different user even when the email matches', () {
      expect(
        customerAuthIntentMatches(
          expectedUserId: 'customer-a',
          returnedUserId: 'customer-b',
          expectedEmail: 'customer@example.test',
          returnedEmail: 'customer@example.test',
        ),
        isFalse,
      );
    });

    test('rejects a different email even when the user id matches', () {
      expect(
        customerAuthIntentMatches(
          expectedUserId: 'customer-a',
          returnedUserId: 'customer-a',
          expectedEmail: 'customer@example.test',
          returnedEmail: 'other@example.test',
        ),
        isFalse,
      );
    });

    test('fails closed without an account identity or email', () {
      expect(
        customerAuthIntentMatches(
          expectedUserId: null,
          returnedUserId: null,
          expectedEmail: 'customer@example.test',
          returnedEmail: 'customer@example.test',
        ),
        isFalse,
      );
      expect(
        customerAuthIntentMatches(
          expectedUserId: 'customer-a',
          returnedUserId: 'customer-a',
          expectedEmail: null,
          returnedEmail: 'customer@example.test',
        ),
        isFalse,
      );
    });
  });
}
