import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';

import 'hr_payroll.dart' show hrRequestId;

abstract interface class CustomerProfileGateway {
  bool get emailVerified;
  Future<Map<String, dynamic>?> phoneChangeStatus() async => null;
  Future<void> requestPhoneChange({
    required String requestId,
    required String phone,
    required String password,
  });
  Future<void> saveProfile({
    required String fullName,
    required String phone,
    required String? dateOfBirth,
  });
  Future<void> saveAuthName(String fullName);
}

enum CustomerProfileSaveResult { saved, phoneConfirmationPending }

class CustomerProfilePhoneException implements Exception {
  const CustomerProfilePhoneException(this.kind);
  final String kind;
}

/// Binds profile operations to the authenticated customer that opened the
/// profile screen.  An auth session changing mid-request must fail closed.
class CustomerProfileSessionGuard {
  const CustomerProfileSessionGuard(this.expectedUserId);

  final String? expectedUserId;

  bool matches(String? currentUserId) =>
      expectedUserId != null && currentUserId == expectedUserId;

  void requireCurrent(String? currentUserId) {
    if (!matches(currentUserId)) {
      throw StateError('Customer account changed during profile operation.');
    }
  }
}

class CustomerProfileManager {
  CustomerProfileManager(this.gateway);
  final CustomerProfileGateway gateway;
  String? _pendingPhone;
  String? _pendingPhoneRequestId;

  Future<CustomerProfileSaveResult> save({
    required String fullName,
    required String previousPhone,
    required String phone,
    required String? dateOfBirth,
    required String? reauthenticationPassword,
  }) async {
    if (phone != previousPhone &&
        !RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(phone)) {
      throw const CustomerProfilePhoneException('invalid');
    }
    if (phone != previousPhone) {
      // A verified email proves control of the account only. It never proves
      // control of the new phone, so this creates a pending owner review.
      if (!gateway.emailVerified) {
        throw const CustomerProfilePhoneException('email_unverified');
      }
      if (reauthenticationPassword == null ||
          reauthenticationPassword.isEmpty) {
        throw const CustomerProfilePhoneException('reauth_required');
      }
      if (_pendingPhone != phone || _pendingPhoneRequestId == null) {
        _pendingPhone = phone;
        _pendingPhoneRequestId = hrRequestId();
      }
      try {
        await gateway.requestPhoneChange(
          requestId: _pendingPhoneRequestId!,
          phone: phone,
          password: reauthenticationPassword,
        );
      } catch (_) {
        throw const CustomerProfilePhoneException('request');
      }
      await gateway.saveProfile(
        fullName: fullName,
        phone: previousPhone,
        dateOfBirth: dateOfBirth,
      );
      await gateway.saveAuthName(fullName);
      _pendingPhone = null;
      _pendingPhoneRequestId = null;
      return CustomerProfileSaveResult.phoneConfirmationPending;
    }
    await gateway.saveProfile(
      fullName: fullName,
      phone: phone,
      dateOfBirth: dateOfBirth,
    );
    await gateway.saveAuthName(fullName);
    _pendingPhone = null;
    _pendingPhoneRequestId = null;
    return CustomerProfileSaveResult.saved;
  }
}

class SupabaseCustomerProfileGateway implements CustomerProfileGateway {
  SupabaseCustomerProfileGateway(this.client, {String? expectedUserId})
    : _session = CustomerProfileSessionGuard(
        expectedUserId ?? client.auth.currentUser?.id,
      );
  final SupabaseClient client;
  final CustomerProfileSessionGuard _session;

  @override
  bool get emailVerified =>
      _session.matches(client.auth.currentUser?.id) &&
      client.auth.currentUser?.emailConfirmedAt != null;

  @override
  Future<Map<String, dynamic>?> phoneChangeStatus() async {
    _session.requireCurrent(client.auth.currentUser?.id);
    final result = await client.rpc('get_my_customer_phone_change_status');
    _session.requireCurrent(client.auth.currentUser?.id);
    return result is Map ? Map<String, dynamic>.from(result) : null;
  }

  @override
  Future<void> requestPhoneChange({
    required String requestId,
    required String phone,
    required String password,
  }) async {
    _session.requireCurrent(client.auth.currentUser?.id);
    final before = client.auth.currentUser;
    final email = before?.email;
    if (before == null || email == null || before.emailConfirmedAt == null) {
      throw AuthException('A confirmed email account is required');
    }
    final response = await client.auth.signInWithPassword(
      email: email,
      password: password,
    );
    _session.requireCurrent(client.auth.currentUser?.id);
    final refreshed = response.user;
    if (refreshed == null ||
        refreshed.id != before.id ||
        refreshed.email != email ||
        refreshed.emailConfirmedAt == null) {
      throw AuthException('Reauthentication did not confirm this account');
    }
    await client.rpc(
      'request_customer_phone_change',
      params: {'p_request': requestId, 'p_new_phone': phone},
    );
    _session.requireCurrent(client.auth.currentUser?.id);
  }

  @override
  Future<void> saveProfile({
    required String fullName,
    required String phone,
    required String? dateOfBirth,
  }) async {
    _session.requireCurrent(client.auth.currentUser?.id);
    await client.rpc(
      'save_customer_profile',
      params: {
        'p_full_name': fullName,
        'p_phone': phone,
        'p_date_of_birth': dateOfBirth,
      },
    );
    _session.requireCurrent(client.auth.currentUser?.id);
  }

  @override
  Future<void> saveAuthName(String fullName) async {
    _session.requireCurrent(client.auth.currentUser?.id);
    final user = client.auth.currentUser;
    if (user == null) throw AuthException('Customer authentication required');
    await client.auth.updateUser(
      UserAttributes(data: {...?user.userMetadata, 'full_name': fullName}),
    );
    _session.requireCurrent(client.auth.currentUser?.id);
  }
}

class CustomerPhoneChangeStatusCard extends StatelessWidget {
  const CustomerPhoneChangeStatusCard({
    super.key,
    required this.status,
    required this.loading,
    required this.onRefresh,
  });

  final Map<String, dynamic> status;
  final bool loading;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final ar = Localizations.localeOf(context).languageCode == 'ar';
    String t(String a, String e) => ar ? a : e;
    final code = status['status']?.toString() ?? 'pending';
    final tail = status['requested_phone_last4']?.toString();
    final copy = switch (code) {
      'pending' => (
        'طلب تغيير الرقم قيد مراجعة المالك. لا ترسل طلبًا آخر؛ لم يتغير الرقم أو رصيد الولاء.',
        'Your phone-change request is awaiting owner review. Do not submit another request; your phone and loyalty balance have not changed.',
      ),
      'expired' => (
        'انتهت مهلة الطلب وما زال يحتاج إلى إغلاق من المالك قبل إرسال طلب جديد.',
        'The request expired and still needs owner closure before another request can be submitted.',
      ),
      'approved' => (
        'وافق المالك على تغيير الرقم بعد التحقق المستقل من السيطرة عليه.',
        'The owner approved the number change after independently checking control.',
      ),
      'rejected' => (
        'لم تتم الموافقة على تغيير الرقم؛ بقي الرقم السابق وسجل الولاء كما هما.',
        'The phone change was not approved; the previous number and loyalty history remain unchanged.',
      ),
      _ => (
        'حالة طلب تغيير الرقم غير معروفة.',
        'Phone-change request status is unknown.',
      ),
    };

    return Card(
      key: const Key('customer-phone-change-status'),
      child: ListTile(
        leading: Icon(
          code == 'pending' || code == 'expired'
              ? Icons.hourglass_top
              : code == 'approved'
              ? Icons.verified_outlined
              : Icons.info_outline,
        ),
        title: Text(t('حالة طلب تغيير الرقم', 'Phone-change status')),
        subtitle: Text(
          '${t(copy.$1, copy.$2)}${tail != null && RegExp(r'^\d{4}$').hasMatch(tail) ? '\n•••• $tail' : ''}',
        ),
        trailing: IconButton(
          key: const Key('refresh-customer-phone-change-status'),
          tooltip: t('تحديث الحالة', 'Refresh status'),
          onPressed: loading ? null : onRefresh,
          icon: loading
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh),
        ),
      ),
    );
  }
}
