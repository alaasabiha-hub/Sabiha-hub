import 'dart:convert';

const Duration staffAccessQuietRefreshMinimumInterval = Duration(seconds: 15);

/// A transient Data API outage must not turn lifecycle/auth notifications into
/// a burst of repeated role reads. The retry remains bounded and the owner can
/// still initiate an explicit verification from the sign-in screen.
Duration staffAccessQuietRefreshBackoff(int consecutiveFailures) {
  final exponent = (consecutiveFailures.clamp(1, 5) - 1).toInt();
  return Duration(seconds: 15 * (1 << exponent));
}

bool shouldRunStaffAccessQuietRefresh({
  required bool inFlight,
  required DateTime now,
  DateTime? lastAttemptAt,
  DateTime? retryAfter,
}) {
  if (inFlight || (retryAfter != null && now.isBefore(retryAfter))) {
    return false;
  }
  return lastAttemptAt == null ||
      now.difference(lastAttemptAt) >= staffAccessQuietRefreshMinimumInterval;
}

bool shouldRunStaffAccessManualRetry({
  required bool inFlight,
  required DateTime now,
  DateTime? retryAfter,
}) => !inFlight && (retryAfter == null || !now.isBefore(retryAfter));

/// Supabase's initial-session replay and routine token refresh do not change
/// the screen owner. Other events should still revalidate a same-user route.
bool shouldRevalidateStaffAccessFromAuthEvent({
  required String event,
  required bool sameActor,
}) => !sameActor || (event != 'initialSession' && event != 'tokenRefreshed');

/// A staff route may finish loading after Supabase has switched or cleared the
/// active session. Only render the profile lookup result for the same actor
/// that initiated it.
bool staffSessionMatches({
  required String expectedUserId,
  required String? sessionUserId,
  required String? currentUserId,
}) =>
    expectedUserId.isNotEmpty &&
    sessionUserId == expectedUserId &&
    currentUserId == expectedUserId;

/// Stable comparison key for owner-controlled access changes. The dashboard
/// route uses a changed fingerprint to discard nested pages and rebuild from
/// the latest role and explicit capability set.
String staffAccessFingerprint({
  required String userId,
  required String role,
  required bool active,
  required Map<String, dynamic> permissions,
}) {
  final sortedPermissions = Map<String, dynamic>.fromEntries(
    permissions.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
  return jsonEncode({
    'user_id': userId,
    'role': role,
    'active': active,
    'permissions': sortedPermissions,
  });
}
