import 'customer_service_reward.dart' show refreshRewardWallet;

import 'dart:convert';
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'branch_booking_clock.dart';

bool customerBookingChangeVisible(Map booking) =>
    booking['status'] == 'pending';

typedef CustomerBookingClockLoader = Future<BranchBookingClock> Function(
  String branchId,
);

DateTime customerRescheduleFirstDate(BranchBookingClock clock) =>
    clock.localToday;

DateTime customerRescheduleInitialDate(BranchBookingClock clock) =>
    clock.suggestedDate;

String newBookingChangeRequest() {
  final r = Random.secure();
  final bytes = List.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final s = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

abstract class CustomerBookingChangeStore {
  Future<Map<String, dynamic>?> read(String actor, String booking);
  Future<void> save(String actor, String booking, Map<String, dynamic> payload);
  Future<void> clear(String actor, String booking, String expectedRequest);
}

class SharedPreferencesBookingChangeStore
    implements CustomerBookingChangeStore {
  String key(String actor, String booking) =>
      'customer_booking_change_v1/$actor/$booking';

  @override
  Future<Map<String, dynamic>?> read(String actor, String booking) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final raw = prefs.getString(key(actor, booking));
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Invalid saved booking change');
    }
    return Map<String, dynamic>.from(decoded);
  }

  @override
  Future<void> save(
    String actor,
    String booking,
    Map<String, dynamic> payload,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final old = await read(actor, booking);
    if (old != null && jsonEncode(old) != jsonEncode(payload)) {
      throw StateError('An earlier booking change needs exact recovery first');
    }
    if (!await prefs.setString(key(actor, booking), jsonEncode(payload))) {
      throw StateError('Booking change recovery could not be saved');
    }
  }

  @override
  Future<void> clear(
    String actor,
    String booking,
    String expectedRequest,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final old = await read(actor, booking);
    if (old == null) return;
    if (old['p_request'] != expectedRequest) {
      throw StateError('Saved booking change identity changed');
    }
    if (!await prefs.remove(key(actor, booking))) {
      throw StateError('Booking change recovery could not be cleared');
    }
  }
}

abstract class CustomerBookingChangeGateway {
  String? get actor;
  Stream<AuthState> get authChanges;
  Future<Map<String, dynamic>> change(Map<String, dynamic> payload);
}

class SupabaseCustomerBookingChangeGateway
    implements CustomerBookingChangeGateway {
  SupabaseCustomerBookingChangeGateway(this.client)
    : _actor = client.auth.currentUser?.id;
  final SupabaseClient client;
  final String? _actor;
  @override
  String? get actor => client.auth.currentUser?.id;
  @override
  Stream<AuthState> get authChanges => client.auth.onAuthStateChange;
  bool get current => _actor != null && actor == _actor;

  @override
  Future<Map<String, dynamic>> change(Map<String, dynamic> payload) async {
    if (!current) throw StateError('Customer session changed');
    final result = await client
        .rpc('change_customer_booking', params: payload)
        .timeout(const Duration(seconds: 30));
    if (!current) throw StateError('Customer session changed');
    return Map<String, dynamic>.from(result as Map);
  }
}

/// A locally durable, exact retry envelope. It stores only the current
/// customer-owned booking-change payload; server authorization and the
/// immutable request receipt remain authoritative.
class CustomerBookingChangeAttempt {
  CustomerBookingChangeAttempt({
    required this.gateway,
    required this.store,
    required this.bookingId,
  }) : actor = gateway.actor;
  final CustomerBookingChangeGateway gateway;
  final CustomerBookingChangeStore store;
  final String bookingId;
  final String? actor;
  Map<String, dynamic>? pending;
  static final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );
  bool get current => actor != null && gateway.actor == actor;

  Future<Map<String, dynamic>?> restore() async {
    if (!current) throw StateError('Customer session changed');
    final saved = await store.read(actor!, bookingId);
    if (!current) throw StateError('Customer session changed');
    if (saved != null) {
      _validatePayload(saved);
      if (saved['p_booking'] != bookingId) {
        throw const FormatException('Saved booking identity mismatch');
      }
    }
    pending = saved;
    return saved == null ? null : Map.of(saved);
  }

  void _validatePayload(Map<String, dynamic> value) {
    final request = value['p_request'];
    final booking = value['p_booking'];
    final action = value['p_action'];
    if (request is! String ||
        !_uuid.hasMatch(request) ||
        booking is! String ||
        !_uuid.hasMatch(booking) ||
        !const {'cancel', 'reschedule'}.contains(action) ||
        (action == 'cancel' &&
            (value['p_date'] != null || value['p_time'] != null)) ||
        (action == 'reschedule' &&
            (value['p_date'] is! String ||
                !RegExp(r'^\d{4}-\d{2}-\d{2}$')
                    .hasMatch(value['p_date'] as String) ||
                value['p_time'] is! String ||
                !RegExp(r'^\d{2}:\d{2}$')
                    .hasMatch(value['p_time'] as String))) ||
        value.keys.toSet().difference(const {
          'p_request',
          'p_booking',
          'p_action',
          'p_date',
          'p_time',
        }).isNotEmpty) {
      throw const FormatException('Invalid booking-change request');
    }
  }

  bool _matchesResult(
    Map<String, dynamic> result,
    Map<String, dynamic> payload,
  ) {
    if (result['booking_id'] != payload['p_booking']) return false;
    if (payload['p_action'] == 'cancel') {
      return result['status'] == 'cancelled';
    }
    final date = '${result['booking_date'] ?? ''}';
    final time = '${result['booking_time'] ?? ''}';
    return date == payload['p_date'] &&
        time.substring(0, time.length < 5 ? time.length : 5) ==
            '${payload['p_time']}'.substring(
              0,
              '${payload['p_time']}'.length < 5
                  ? '${payload['p_time']}'.length
                  : 5,
            );
  }

  Future<Map<String, dynamic>> submit(Map<String, dynamic> payload) async {
    if (!current) throw StateError('Customer session changed');
    _validatePayload(payload);
    if (payload['p_booking'] != bookingId) {
      throw StateError('This request belongs to another booking');
    }
    final frozen = pending;
    if (frozen != null && jsonEncode(frozen) != jsonEncode(payload)) {
      throw StateError('Retry the exact saved booking change');
    }
    final exact = Map<String, dynamic>.unmodifiable(frozen ?? payload);
    if (frozen == null) {
      await store.save(actor!, bookingId, exact);
      if (!current) throw StateError('Customer session changed');
      pending = exact;
    }
    try {
      final result = await gateway.change(exact);
      if (!current) throw StateError('Customer session changed');
      if (!_matchesResult(result, exact)) {
        throw StateError('Booking change receipt did not match the request');
      }
      await store.clear(actor!, bookingId, exact['p_request'] as String);
      if (!current) throw StateError('Customer session changed');
      pending = null;
      return result;
    } on PostgrestException {
      // A database error is a definitive rejection: the transaction rolled
      // back. Transport/parse failures intentionally retain the exact retry.
      await store.clear(actor!, bookingId, exact['p_request'] as String);
      pending = null;
      rethrow;
    }
  }
}

/// Embed in own-customer details; server remains authoritative for eligibility.
class CustomerBookingChanges extends StatefulWidget {
  final Map<String, dynamic> booking;
  final bool arabic;
  final VoidCallback onChanged;
  final CustomerBookingClockLoader? clockLoader;
  final CustomerBookingChangeAttempt? attempt;
  const CustomerBookingChanges({
    super.key,
    required this.booking,
    required this.arabic,
    required this.onChanged,
    this.clockLoader,
    this.attempt,
  });
  @override
  State<CustomerBookingChanges> createState() => _CustomerBookingChangesState();
}

class _CustomerBookingChangesState extends State<CustomerBookingChanges> {
  bool busy = false;
  bool recoveryLoading = false, recoveryFailed = false;
  Map<String, dynamic>? pending;
  CustomerBookingChangeAttempt? attempt;
  StreamSubscription<AuthState>? authSubscription;
  String t(String ar, String en) => widget.arabic ? ar : en;

  @override
  void initState() {
    super.initState();
    attempt = widget.attempt;
    _watchAttempt();
    if (attempt != null) {
      _restoreAttempt();
    } else {
      // The production app has an initialized Supabase client. Keeping this
      // lazy preserves isolated display-only widget tests and previews.
      try {
        final client = Supabase.instance.client;
        attempt = CustomerBookingChangeAttempt(
          gateway: SupabaseCustomerBookingChangeGateway(client),
          store: SharedPreferencesBookingChangeStore(),
          bookingId: '${widget.booking['id'] ?? ''}',
        );
        _watchAttempt();
        _restoreAttempt();
      } catch (_) {}
    }
  }

  void _watchAttempt() {
    authSubscription?.cancel();
    final currentAttempt = attempt;
    if (currentAttempt == null) return;
    authSubscription = currentAttempt.gateway.authChanges.listen((event) {
      final nextActor = event.session?.user.id;
      if (nextActor == currentAttempt.actor &&
          event.event != AuthChangeEvent.signedOut) {
        return;
      }
      if (!mounted) return;
      setState(() {
        // Never leave a previous customer's recovery action visible after an
        // account switch. Reopen this booking screen after signing in again.
        attempt = null;
        pending = null;
        recoveryLoading = false;
        recoveryFailed = false;
      });
    });
  }

  Future<void> _restoreAttempt() async {
    if (attempt == null) return;
    recoveryLoading = true;
    try {
      final restored = await attempt?.restore();
      if (mounted) {
        setState(() {
          pending = restored;
          recoveryFailed = false;
          recoveryLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          pending = null;
          recoveryFailed = true;
          recoveryLoading = false;
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant CustomerBookingChanges oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attempt != widget.attempt && widget.attempt != null) {
      attempt = widget.attempt;
      pending = null;
      recoveryFailed = false;
      _watchAttempt();
      _restoreAttempt();
    }
  }

  @override
  void dispose() {
    authSubscription?.cancel();
    super.dispose();
  }

  Future<void> submit(Map<String, dynamic> payload) async {
    final currentAttempt = attempt;
    if (currentAttempt == null ||
        recoveryFailed ||
        recoveryLoading ||
        !currentAttempt.current) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            recoveryFailed
                ? t(
                    'تعذر استرجاع طلب تعديل سابق. لن يبدأ طلب جديد حتى تُستعاد حالته.',
                    'A prior booking change could not be recovered. A new request is blocked until its state is known.',
                  )
                : t('يلزم تسجيل دخول العميل.', 'Customer sign-in is required.'),
          ),
        ),
      );
      return;
    }
    setState(() => busy = true);
    pending = payload;
    try {
      await currentAttempt.submit(payload);
      refreshRewardWallet();
      pending = null;
      if (!mounted) return;
      widget.onChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('تم تحديث الحجز', 'Booking updated'))),
      );
    } catch (e) {
      // Preserve identity and exact payload after uncertain transport failures.
      pending = currentAttempt.pending;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is PostgrestException
                  ? e.message
                  : t(
                      'لم يتم تأكيد النتيجة. أعد المحاولة بنفس الطلب.',
                      'Result unconfirmed. Retry the same request.',
                    ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> cancel() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t('إلغاء الحجز؟', 'Cancel booking?')),
        content: Text(
          t(
            'متاح فقط للحجز القادم المعلق غير المسند وغير المدفوع. المدفوع والمؤكد يتطلب الإدارة.',
            'Only future pending, unassigned and unpaid bookings qualify. Paid or confirmed bookings require management.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(t('رجوع', 'Back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(t('تأكيد الإلغاء', 'Confirm cancellation')),
          ),
        ],
      ),
    );
    if (yes == true) {
      await submit({
        'p_request': newBookingChangeRequest(),
        'p_booking': widget.booking['id'],
        'p_action': 'cancel',
        'p_date': null,
        'p_time': null,
      });
    }
  }

  Future<void> reschedule() async {
    final branchId = widget.booking['branch_id']?.toString() ?? '';
    if (branchId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(t('الفرع غير مسجل', 'Booking branch is missing')),
        ),
      );
      return;
    }
    BranchBookingClock clock;
    try {
      final loader =
          widget.clockLoader ??
          (String id) async => BranchBookingClock.parse(
            await Supabase.instance.client.rpc(
              'get_booking_branch_clock',
              params: {'p_branch': id},
            ) as Map,
          );
      clock = await loader(branchId);
      if (clock.branchId != branchId) {
        throw const FormatException('Branch clock mismatch');
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'تعذر التحقق من توقيت الفرع. لم يُغيّر الموعد.',
                'Could not verify branch time. The appointment was not changed.',
              ),
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    final today = customerRescheduleFirstDate(clock);
    final date = await showDatePicker(
      context: context,
      initialDate: customerRescheduleInitialDate(clock),
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      helpText: t(
        'اختر التاريخ بتوقيت الفرع (${clock.timeZone})',
        'Choose a date in branch time (${clock.timeZone})',
      ),
    );
    if (date == null || !mounted) return;
    setState(() => busy = true);
    try {
      final day =
          '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      final rows = await Supabase.instance.client.rpc(
        'available_booking_slots',
        params: {
          'p_branch': widget.booking['branch_id'],
          'p_service': widget.booking['catalog_item_id'],
          'p_date': day,
        },
      );
      final slots = (rows as List)
          .map((r) => r['slot_time'].toString())
          .toList();
      if (!mounted) return;
      final slot = await showDialog<String>(
        context: context,
        builder: (c) => SimpleDialog(
          title: Text(t('المواعيد المتاحة', 'Available appointments')),
          children: slots.isEmpty
              ? [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      t('لا توجد مواعيد متاحة', 'No available appointments'),
                    ),
                  ),
                ]
              : slots
                    .map(
                      (s) => SimpleDialogOption(
                        onPressed: () => Navigator.pop(c, s),
                        child: Text(s.substring(0, 5)),
                      ),
                    )
                    .toList(),
        ),
      );
      if (slot != null) {
        await submit({
          'p_request': newBookingChangeRequest(),
          'p_booking': widget.booking['id'],
          'p_action': 'reschedule',
          'p_date': day,
          'p_time': slot,
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t('تعذر تحميل المواعيد', 'Unable to load appointments'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!customerBookingChangeVisible(widget.booking)) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t(
            'التعديل الذاتي للحجز القادم المعلق وغير المسند وغير المدفوع فقط. الحالات الأخرى عبر الإدارة.',
            'Self service is limited to future pending, unassigned, unpaid bookings. Contact management for other states.',
          ),
        ),
        const SizedBox(height: 8),
        if (pending != null && attempt?.current != true)
          Text(
            t(
              'تغير حساب العميل. سجّل الدخول إلى الحساب الأصلي لاسترجاع الطلب.',
              'Customer account changed. Sign back into the original account to recover this request.',
            ),
          )
        else if (pending != null)
          FilledButton(
            key: const ValueKey('customer_booking_change_retry'),
            onPressed: busy || recoveryLoading || recoveryFailed
                ? null
                : () => submit(pending!),
            child: Text(t('إعادة نفس الطلب', 'Retry same request')),
          )
        else if (recoveryLoading || recoveryFailed)
          Text(
            recoveryLoading
                ? t(
                    'جارٍ استرجاع حالة تعديل الحجز…',
                    'Restoring booking change status…',
                  )
                : t(
                    'تعذر التحقق من طلب سابق. أعد فتح الصفحة أو تواصل مع الدعم قبل إنشاء طلب آخر.',
                    'A prior request could not be verified. Reopen this page or contact support before starting another.',
                  ),
          )
        else
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: busy ? null : reschedule,
                child: Text(t('تغيير الموعد', 'Reschedule')),
              ),
              TextButton(
                onPressed: busy ? null : cancel,
                child: Text(t('إلغاء الحجز', 'Cancel booking')),
              ),
            ],
          ),
        if (busy) const LinearProgressIndicator(),
      ],
    );
  }
}
