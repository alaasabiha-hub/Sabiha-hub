import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Stores only the identity needed to resume an unconfirmed signup.
/// Passwords and one-time codes are never persisted.
class PendingEmailVerification {
  const PendingEmailVerification({
    required this.email,
    this.customerName = '',
    this.expectedUserId,
  });

  static const preferenceKey = 'pending_customer_email_verification_v1';

  final String email;
  final String customerName;
  final String? expectedUserId;

  String get normalizedEmail => email.trim().toLowerCase();

  bool get isValid => isValidAddress(normalizedEmail);

  static bool isValidAddress(String email) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());

  Map<String, Object?> toJson() => {
    'email': normalizedEmail,
    'customerName': customerName.trim(),
    'expectedUserId': expectedUserId,
  };

  static PendingEmailVerification? fromJson(Map<String, dynamic> json) {
    final email = json['email']?.toString().trim() ?? '';
    if (!isValidAddress(email)) return null;
    return PendingEmailVerification(
      email: email,
      customerName: json['customerName']?.toString() ?? '',
      expectedUserId: json['expectedUserId']?.toString(),
    );
  }

  static Future<PendingEmailVerification?> load() async {
    final encoded = (await SharedPreferences.getInstance()).getString(
      preferenceKey,
    );
    if (encoded == null || encoded.isEmpty) return null;
    try {
      final decoded = jsonDecode(encoded);
      return decoded is Map<String, dynamic> ? fromJson(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  static Future<bool> save(PendingEmailVerification pending) async {
    if (!pending.isValid) return false;
    return (await SharedPreferences.getInstance()).setString(
      preferenceKey,
      jsonEncode(pending.toJson()),
    );
  }

  static Future<void> clear() async {
    await (await SharedPreferences.getInstance()).remove(preferenceKey);
  }
}
