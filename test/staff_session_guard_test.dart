import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/staff_session_guard.dart';

void main() {
  test('staff route accepts only the session that initiated verification', () {
    expect(
      staffSessionMatches(
        expectedUserId: 'employee-a',
        sessionUserId: 'employee-a',
        currentUserId: 'employee-a',
      ),
      isTrue,
    );
    expect(
      staffSessionMatches(
        expectedUserId: 'employee-a',
        sessionUserId: 'employee-b',
        currentUserId: 'employee-b',
      ),
      isFalse,
    );
    expect(
      staffSessionMatches(
        expectedUserId: 'employee-a',
        sessionUserId: null,
        currentUserId: null,
      ),
      isFalse,
    );
    expect(
      staffSessionMatches(
        expectedUserId: '',
        sessionUserId: '',
        currentUserId: '',
      ),
      isFalse,
    );
  });

  test('access fingerprint changes when role or explicit grants change', () {
    String fingerprint(String role, Map<String, dynamic> permissions) =>
        staffAccessFingerprint(
          userId: 'employee-a',
          role: role,
          active: true,
          permissions: permissions,
        );

    final cashier = fingerprint('employee', {'cashier': true});
    expect(
      fingerprint('employee', {'cashier': true}),
      cashier,
      reason: 'permission key order must not create a false change',
    );
    expect(fingerprint('manager', {'cashier': true}), isNot(cashier));
    expect(fingerprint('employee', {'cashier': false}), isNot(cashier));
    expect(
      staffAccessFingerprint(
        userId: 'employee-b',
        role: 'employee',
        active: true,
        permissions: {'cashier': true},
      ),
      isNot(cashier),
    );
  });

  test('routine same-actor auth replay does not restart the staff page', () {
    expect(
      shouldRevalidateStaffAccessFromAuthEvent(
        event: 'initialSession',
        sameActor: true,
      ),
      isFalse,
    );
    expect(
      shouldRevalidateStaffAccessFromAuthEvent(
        event: 'tokenRefreshed',
        sameActor: true,
      ),
      isFalse,
    );
    expect(
      shouldRevalidateStaffAccessFromAuthEvent(
        event: 'signedOut',
        sameActor: false,
      ),
      isTrue,
    );
    expect(
      shouldRevalidateStaffAccessFromAuthEvent(
        event: 'signedIn',
        sameActor: true,
      ),
      isTrue,
      reason: 'a repeated sign-in rechecks access quietly',
    );
  });

  test('quiet role checks are throttled and back off after API failures', () {
    final now = DateTime.utc(2026, 11, 30, 11);
    expect(shouldRunStaffAccessQuietRefresh(inFlight: true, now: now), isFalse);
    expect(
      shouldRunStaffAccessQuietRefresh(
        inFlight: false,
        now: now,
        retryAfter: now.add(const Duration(seconds: 15)),
      ),
      isFalse,
    );
    expect(
      shouldRunStaffAccessQuietRefresh(
        inFlight: false,
        now: now.add(const Duration(seconds: 15)),
        lastAttemptAt: now,
      ),
      isTrue,
    );
    expect(staffAccessQuietRefreshBackoff(1), const Duration(seconds: 15));
    expect(staffAccessQuietRefreshBackoff(2), const Duration(seconds: 30));
    expect(staffAccessQuietRefreshBackoff(5), const Duration(seconds: 240));
    expect(staffAccessQuietRefreshBackoff(50), const Duration(seconds: 240));
  });

  test('manual role lookup retries are single-flight and time-gated', () {
    final now = DateTime.utc(2026, 11, 30, 11);
    expect(shouldRunStaffAccessManualRetry(inFlight: true, now: now), isFalse);
    expect(
      shouldRunStaffAccessManualRetry(
        inFlight: false,
        now: now,
        retryAfter: now.add(const Duration(seconds: 15)),
      ),
      isFalse,
    );
    expect(
      shouldRunStaffAccessManualRetry(
        inFlight: false,
        now: now.add(const Duration(seconds: 15)),
        retryAfter: now.add(const Duration(seconds: 15)),
      ),
      isTrue,
    );
  });
}
