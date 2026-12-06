import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

/// A server-rejected cashier PIN is distinct from Supabase Auth. The auth JWT
/// may remain valid after the short-lived device PIN session has expired.
bool cashierPinSessionRejected(Object error) =>
    error is PostgrestException &&
    error.code == '42501' &&
    (error.message.contains('Cashier PIN required') ||
        error.message.contains('Cashier PIN session expired or invalid'));

/// Auth events that may arrive while a cashier route is active.
enum CashierAuthTransition {
  initialSession,
  signedIn,
  tokenRefreshed,
  userUpdated,
  signedOut,
  passwordRecovery,
  other,
}

/// Keeps a cashier screen bound to one Supabase Auth session across JWT refresh.
/// A matching `session_id` is stable across normal access-token rotation. The
/// access token itself is only a fallback for older/non-JWT sessions.
class CashierSessionBinding {
  CashierSessionBinding({required this.userId, required String? accessToken})
    : _sessionId = sessionIdFromAccessToken(accessToken),
      _acceptedAccessToken = accessToken;

  final String? userId;
  final String? _sessionId;
  String? _acceptedAccessToken;
  bool _invalidated = false;

  bool get invalidated => _invalidated;

  bool isCurrent({required String? userId, required String? accessToken}) {
    if (_invalidated || this.userId == null || userId != this.userId) {
      return false;
    }
    final currentSessionId = sessionIdFromAccessToken(accessToken);
    if (_sessionId != null) return currentSessionId == _sessionId;
    return accessToken != null && accessToken == _acceptedAccessToken;
  }

  /// Returns true only when this event invalidates the captured session.
  bool accept({
    required CashierAuthTransition transition,
    required String? userId,
    required String? accessToken,
  }) {
    if (_invalidated) return false;
    if (this.userId == null || userId == null || userId != this.userId) {
      _invalidated = true;
      return true;
    }
    if (transition == CashierAuthTransition.signedOut ||
        transition == CashierAuthTransition.passwordRecovery) {
      _invalidated = true;
      return true;
    }

    final nextSessionId = sessionIdFromAccessToken(accessToken);
    if (_sessionId != null && nextSessionId != null) {
      if (_sessionId == nextSessionId) return false;
      _invalidated = true;
      return true;
    }
    if (accessToken != null && accessToken == _acceptedAccessToken) {
      return false;
    }

    // Auth restores an initial session by replaying its current value. On
    // older/non-JWT tokens there is no session_id, so the replay can be
    // recognized by user and event type. A refresh is the only event allowed
    // to rotate an opaque token while retaining the same user binding.
    if (_sessionId == null &&
        nextSessionId == null &&
        (transition == CashierAuthTransition.tokenRefreshed ||
            transition == CashierAuthTransition.initialSession) &&
        accessToken != null) {
      _acceptedAccessToken = accessToken;
      return false;
    }

    _invalidated = true;
    return true;
  }
}

String? sessionIdFromAccessToken(String? accessToken) {
  if (accessToken == null) return null;
  final parts = accessToken.split('.');
  if (parts.length != 3) return null;
  try {
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    );
    if (payload is! Map) return null;
    final value = payload['session_id'];
    return value is String && value.isNotEmpty ? value : null;
  } catch (_) {
    return null;
  }
}
