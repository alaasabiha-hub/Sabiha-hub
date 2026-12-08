import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/cashier_kiosk.dart';
import 'package:sabiha_hub/employee_admin.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'idle timeout supports owner-selected disable without losing safe defaults',
    () {
      expect(cashierIdleTimeoutSeconds(null), 300);
      expect(cashierIdleTimeoutSeconds('invalid'), 300);
      expect(cashierIdleTimeoutSeconds(0), 0);
      expect(cashierIdleTimeout(0), isNull);
      expect(cashierIdleTimeoutSeconds(60), 60);
      expect(cashierIdleTimeoutSeconds(30), 60);
      expect(cashierIdleTimeoutSeconds(7200), 3600);
      expect(cashierIdleTimeout(300), const Duration(minutes: 5));
    },
  );

  test('terminal health probes back off after transient Data API failures', () {
    expect(cashierTerminalAccessCheckDelay(0), const Duration(minutes: 1));
    expect(cashierTerminalAccessCheckDelay(1), const Duration(minutes: 2));
    expect(cashierTerminalAccessCheckDelay(2), const Duration(minutes: 4));
    expect(cashierTerminalAccessCheckDelay(3), const Duration(minutes: 8));
    expect(cashierTerminalAccessCheckDelay(4), const Duration(minutes: 15));
    expect(cashierTerminalAccessCheckDelay(20), const Duration(minutes: 15));
  });

  test('cashier PIN renewal runs before the server session expires', () {
    expect(cashierPinSessionRenewalDelay(0), const Duration(hours: 4));
    expect(cashierPinSessionRenewalDelay(1), const Duration(minutes: 2));
    expect(cashierPinSessionRenewalDelay(2), const Duration(minutes: 4));
    expect(cashierPinSessionRenewalDelay(3), const Duration(minutes: 8));
    expect(cashierPinSessionRenewalDelay(4), const Duration(minutes: 15));
  });

  test('only server authorization rejection locks the cashier PIN session', () {
    expect(
      cashierPinRenewalRequiresLock(
        PostgrestException(message: 'revoked', code: '42501'),
      ),
      isTrue,
    );
    expect(
      cashierPinRenewalRequiresLock(
        PostgrestException(message: 'expired', code: '401'),
      ),
      isTrue,
    );
    expect(
      cashierPinRenewalRequiresLock(
        PostgrestException(message: 'temporary server error', code: '503'),
      ),
      isFalse,
    );
    expect(cashierPinRenewalRequiresLock(TimeoutException('network')), isFalse);
  });

  test(
    'consumed pairing code failure tells the owner to issue a fresh code',
    () {
      final arabic = cashierPairingFailureMessage(
        arabic: true,
        errorCode: 'device_setup_failed',
      );
      final english = cashierPairingFailureMessage(
        arabic: false,
        errorCode: 'device_setup_failed',
      );

      expect(arabic, contains('استهلاكه'));
      expect(arabic, contains('إصدار رمز جديد'));
      expect(english, contains('accepted and consumed'));
      expect(english, contains('new code'));
    },
  );

  test('invalid and expired pairing codes get a localized explanation', () {
    expect(
      cashierPairingFailureMessage(
        arabic: true,
        errorCode: 'pairing_code_invalid',
      ),
      contains('غير صالح أو منتهي أو سبق استخدامه'),
    );
    expect(
      cashierPairingFailureMessage(
        arabic: false,
        errorCode: 'pairing_code_invalid',
      ),
      contains('invalid, expired, or already used'),
    );
  });

  test('expired kiosk session is explained without leaking Auth details', () {
    final arabic = cashierPairingFailureMessage(
      arabic: true,
      errorCode: 'session_invalid',
    );
    expect(arabic, contains('انتهت جلسة الكاشير'));
    expect(arabic, contains('أعد تحميل صفحة الجهاز'));
    expect(arabic, isNot(contains('Refresh Token')));
  });

  test('unknown pairing failures use localized copy, not server text', () {
    expect(
      cashierPairingFailureMessage(
        arabic: true,
        errorCode: 'unrecognized_code',
      ),
      'تعذر اعتماد جهاز الكاشير.',
    );
    expect(
      cashierPairingFailureMessage(
        arabic: false,
        errorCode: 'unrecognized_code',
      ),
      'Cashier terminal approval failed.',
    );
  });

  test('a missing server session gets a session-specific Arabic message', () {
    expect(
      cashierPairingFailureMessage(
        arabic: true,
        errorCode: 'pairing_session_establishment_failed',
      ),
      contains('تم قبول رمز الربط، لكن تعذر حفظ جلسة الجهاز'),
    );
  });

  test('owner approval maps an invalid refresh token to reauthentication', () {
    final arabic = cashierTerminalOwnerApprovalFailureMessage(
      arabic: true,
      error: Exception('AuthApiException: Invalid Refresh Token'),
    );
    expect(arabic, contains('انتهت جلسة المالك'));
    expect(arabic, contains('سجّل دخول المالك إلى QA من جديد'));

    final english = cashierTerminalOwnerApprovalFailureMessage(
      arabic: false,
      error: Exception('invalid_grant'),
    );
    expect(english, contains('owner session expired or is invalid'));
  });

  test(
    'temporary connectivity failure is not mislabeled as device revocation',
    () {
      expect(
        cashierTerminalRequiresOwnerRePair(
          PostgrestException(
            message: 'Cashier terminal access denied',
            code: '42501',
          ),
        ),
        isTrue,
      );
      expect(
        cashierTerminalRequiresOwnerRePair(
          TimeoutException('Network unavailable'),
        ),
        isFalse,
      );
      expect(
        cashierTerminalCheckDisposition(
          TimeoutException('Network unavailable'),
        ),
        CashierTerminalCheckDisposition.preserveSession,
      );
      expect(
        cashierTerminalCheckDisposition(
          PostgrestException(
            message: 'Approved terminal required',
            code: '42501',
          ),
        ),
        CashierTerminalCheckDisposition.ownerRePairRequired,
      );
      expect(
        cashierTerminalCheckDisposition(
          const AuthApiException(
            'Invalid Refresh Token',
            statusCode: '400',
            code: 'refresh_token_not_found',
          ),
        ),
        CashierTerminalCheckDisposition.deviceSessionNeedsRefresh,
      );
      expect(
        cashierTerminalCheckDisposition(
          AuthRetryableFetchException(message: 'Temporary network failure'),
        ),
        CashierTerminalCheckDisposition.preserveSession,
      );
      expect(
        cashierTerminalCheckDisposition(
          PostgrestException(message: 'JWT expired', code: 'PGRST301'),
        ),
        CashierTerminalCheckDisposition.deviceSessionNeedsRefresh,
      );
      expect(
        cashierTerminalCheckDisposition(
          PostgrestException(message: 'Unauthorized', code: '401'),
        ),
        CashierTerminalCheckDisposition.deviceSessionNeedsRefresh,
      );
    },
  );

  testWidgets('temporary startup failure offers retry without pairing', (
    tester,
  ) async {
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CashierTerminalRetryScreen(
          notice: 'Temporary connection failure',
          onRetry: () async => retries++,
        ),
      ),
    );

    expect(find.text('Temporary connection failure'), findsOneWidget);
    expect(
      find.byKey(const Key('cashier-terminal-startup-retry')),
      findsOneWidget,
    );
    expect(find.text('Pairing code'), findsNothing);

    await tester.tap(find.byKey(const Key('cashier-terminal-startup-retry')));
    await tester.pumpAndSettle();
    expect(retries, 1);
  });
}
