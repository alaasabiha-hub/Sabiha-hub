import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'api_retry_backoff.dart';
import 'workflow.dart' show newOrderRequestId;

bool isAdminNotificationChangedHint(Map<String, dynamic> envelope) {
  final inner = envelope['payload'];
  final body = inner is Map ? inner : envelope;
  return body['kind'] == 'admin_notification_changed';
}

abstract class AdminNotificationGateway {
  String? get actorId;
  bool get hasCurrentSession;
  Future<dynamic> rpc(String name, Map<String, dynamic> parameters);
}

class SupabaseAdminNotificationGateway implements AdminNotificationGateway {
  SupabaseAdminNotificationGateway(this.client)
    : actorId = client.auth.currentUser?.id;
  final SupabaseClient client;
  @override
  final String? actorId;
  @override
  bool get hasCurrentSession =>
      actorId != null && client.auth.currentUser?.id == actorId;

  @override
  Future<dynamic> rpc(String name, Map<String, dynamic> parameters) {
    if (!hasCurrentSession) {
      throw const PostgrestException(message: 'Session changed', code: '42501');
    }
    // A hung network request must not leave the notification center in its
    // busy state forever. The UI handles TimeoutException like other retries.
    return client
        .rpc(name, params: parameters)
        .timeout(const Duration(seconds: 20));
  }
}

const adminNotificationCategories = <String, (String, String, IconData)>{
  'bookings': ('الحجوزات', 'Bookings', Icons.calendar_month_outlined),
  'cashier': ('الكاشير والتحصيل', 'Cashier & collection', Icons.point_of_sale),
  'inventory': ('المخزون', 'Inventory', Icons.inventory_2_outlined),
  'expenses': ('المصروفات', 'Expenses', Icons.payments_outlined),
  'documents': (
    'المستندات والتراخيص',
    'Documents & licenses',
    Icons.description_outlined,
  ),
  'complaints': ('الشكاوى', 'Complaints', Icons.support_agent),
  'reviews': ('التقييمات', 'Reviews', Icons.rate_review_outlined),
  'recruitment': ('التوظيف', 'Recruitment', Icons.badge_outlined),
  'payroll': (
    'الرواتب والعمولات',
    'Payroll & commissions',
    Icons.account_balance_wallet_outlined,
  ),
};

class AdminNotificationCenterScreen extends StatefulWidget {
  const AdminNotificationCenterScreen({
    super.key,
    required this.client,
    required this.role,
    this.gateway,
  });

  final SupabaseClient client;
  final String role;
  final AdminNotificationGateway? gateway;

  @override
  State<AdminNotificationCenterScreen> createState() =>
      _AdminNotificationCenterScreenState();
}

class _AdminNotificationCenterScreenState
    extends State<AdminNotificationCenterScreen> {
  late final AdminNotificationGateway _gateway =
      widget.gateway ?? SupabaseAdminNotificationGateway(widget.client);
  final Map<String, String> _readRequests = {};
  final ApiRetryBackoff _retryBackoff = ApiRetryBackoff();
  Timer? _refreshTimer;
  Timer? _hintRefreshTimer;
  Timer? _manualRetryTimer;
  StreamSubscription<AuthState>? _authSubscription;
  RealtimeChannel? _hintChannel;
  String? _hintActor;
  int _hintBindingEpoch = 0;
  bool _hintRefreshPending = false;
  bool _quietLoadInFlight = false;
  bool _manualRetryInFlight = false;
  DateTime? _manualRetryAfter;
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _settings = [];
  String? _category, _error;
  bool _unreadOnly = false, _busy = false;
  int _unread = 0, _epoch = 0;
  bool get _owner => widget.role == 'owner';
  bool get _sessionCurrent =>
      _gateway.hasCurrentSession && _gateway.actorId != null;

  @override
  void initState() {
    super.initState();
    if (_gateway is SupabaseAdminNotificationGateway) {
      _bindLiveHints();
      _authSubscription = widget.client.auth.onAuthStateChange.listen((_) {
        if (!mounted) return;
        _epoch++;
        if (!_sessionCurrent) {
          _removeLiveHints();
          setState(() {
            _items = [];
            _settings = [];
            _unread = 0;
            _error = 'session';
            _busy = false;
          });
          _readRequests.clear();
        } else {
          _bindLiveHints();
          unawaited(_load());
        }
      });
    }
    unawaited(_load());
    _refreshTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (mounted &&
          !_busy &&
          (ModalRoute.isCurrentOf(context) ?? true) &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_load(quiet: true));
      }
    });
  }

  void _bindLiveHints() {
    final gateway = _gateway;
    if (gateway is! SupabaseAdminNotificationGateway) return;
    final client = gateway.client;
    final actor = gateway.actorId;
    final session = client.auth.currentSession;
    if (actor == null ||
        client.auth.currentUser?.id != actor ||
        session == null) {
      return;
    }
    if (_hintChannel != null && _hintActor == actor) {
      unawaited(
        client.realtime.setAuth(session.accessToken).catchError((Object _) {}),
      );
      return;
    }
    final epoch = ++_hintBindingEpoch;
    final previous = _hintChannel;
    _hintChannel = null;
    _hintActor = actor;
    if (previous != null) unawaited(client.removeChannel(previous));
    unawaited(() async {
      try {
        await client.realtime.setAuth(session.accessToken);
        if (!mounted ||
            epoch != _hintBindingEpoch ||
            !_sessionCurrent ||
            client.auth.currentUser?.id != actor) {
          return;
        }
        final channel = client.channel(
          'admin-notifications:$actor',
          opts: const RealtimeChannelConfig(private: true),
        );
        _hintChannel = channel;
        channel
            .onBroadcast(
              event: 'admin_notification_changed',
              callback: (payload) {
                if (_sessionCurrent &&
                    identical(_hintChannel, channel) &&
                    isAdminNotificationChangedHint(payload)) {
                  _scheduleHintRefresh();
                }
              },
            )
            .subscribe((status, error) {
              if (mounted &&
                  _sessionCurrent &&
                  identical(_hintChannel, channel) &&
                  status == RealtimeSubscribeStatus.subscribed) {
                _scheduleHintRefresh();
              }
            });
      } catch (_) {
        // The bounded two-minute refresh remains the fallback transport.
      }
    }());
  }

  void _removeLiveHints() {
    _hintBindingEpoch++;
    _hintRefreshTimer?.cancel();
    _hintRefreshTimer = null;
    _hintRefreshPending = false;
    _hintActor = null;
    final channel = _hintChannel;
    _hintChannel = null;
    if (channel != null) unawaited(widget.client.removeChannel(channel));
  }

  void _scheduleHintRefresh() {
    if (!_sessionCurrent) return;
    if (_busy) {
      _hintRefreshPending = true;
      return;
    }
    if (_hintRefreshTimer?.isActive == true) return;
    _hintRefreshTimer?.cancel();
    final cooldown = _retryBackoff.remaining(DateTime.now());
    final delay = cooldown > const Duration(milliseconds: 250)
        ? cooldown
        : const Duration(milliseconds: 250);
    _hintRefreshTimer = Timer(delay, () {
      _hintRefreshTimer = null;
      if (mounted && _sessionCurrent) unawaited(_load(quiet: true));
    });
  }

  Future<void> _load({bool quiet = false, bool manualRetry = false}) async {
    if (!_sessionCurrent || _busy || (quiet && _quietLoadInFlight)) return;
    if (!manualRetry && !_retryBackoff.canAttempt(DateTime.now())) {
      _scheduleHintRefresh();
      return;
    }
    if (quiet) _quietLoadInFlight = true;
    final generation = ++_epoch;
    setState(() {
      if (!quiet) _busy = true;
      _error = null;
    });
    try {
      final list = Map<String, dynamic>.from(
        await _gateway.rpc('list_admin_notifications', {
          'p_category': _category,
          'p_unread_only': _unreadOnly,
          'p_limit': 100,
        }) as Map,
      );
      if (!_sessionCurrent || generation != _epoch) return;
      final rows = (list['items'] as List)
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList();
      List<Map<String, dynamic>> settings = _settings;
      if (_owner) {
        final response = Map<String, dynamic>.from(
          await _gateway.rpc('get_admin_notification_settings', const {})
              as Map,
        );
        settings = (response['settings'] as List)
            .map((v) => Map<String, dynamic>.from(v as Map))
            .toList();
      }
      if (!mounted || !_sessionCurrent || generation != _epoch) return;
      _retryBackoff.reset();
      setState(() {
        _items = rows;
        _settings = settings;
        _unread = (list['unread_count'] as num?)?.toInt() ?? 0;
        if (!quiet) _busy = false;
      });
    } catch (_) {
      _retryBackoff.recordFailure(DateTime.now());
      if (!mounted || generation != _epoch) return;
      setState(() {
        if (!quiet) {
          _items = [];
          _settings = [];
          _unread = 0;
          _busy = false;
        }
        _error = 'load';
      });
    } finally {
      if (quiet) _quietLoadInFlight = false;
      if (_hintRefreshPending && mounted && _sessionCurrent) {
        _hintRefreshPending = false;
        _scheduleHintRefresh();
      }
    }
  }

  Future<void> _retryManually() async {
    final now = DateTime.now();
    if (_manualRetryInFlight ||
        _busy ||
        (_manualRetryAfter != null && now.isBefore(_manualRetryAfter!))) {
      return;
    }
    _manualRetryInFlight = true;
    _manualRetryAfter = now.add(const Duration(seconds: 15));
    _manualRetryTimer?.cancel();
    _manualRetryTimer = Timer(const Duration(seconds: 15), () {
      if (mounted) setState(() {});
    });
    if (mounted) setState(() {});
    try {
      await _load(manualRetry: true);
    } finally {
      _manualRetryInFlight = false;
      final automaticRetry = _retryBackoff.retryAfter;
      if (automaticRetry != null &&
          (_manualRetryAfter == null ||
              automaticRetry.isAfter(_manualRetryAfter!))) {
        _manualRetryAfter = automaticRetry;
      }
      if (mounted) setState(() {});
    }
  }

  Future<void> _markRead(Map<String, dynamic> row) async {
    if (_busy || !_sessionCurrent || row['read'] == true) return;
    final generation = ++_epoch;
    final event = row['event_id'] as String;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = Map<String, dynamic>.from(
        await _gateway.rpc('mark_admin_notification_read', {
          'p_request': _readRequests.putIfAbsent(event, newOrderRequestId),
          'p_event': event,
        }) as Map,
      );
      if (!mounted || !_sessionCurrent || generation != _epoch) return;
      if (response['event_id'] != event || response['read'] != true) {
        throw StateError('Read receipt not confirmed');
      }
      setState(() {
        row['read'] = true;
        row['read_at'] = response['read_at'];
        if (_unread > 0) _unread--;
        _busy = false;
      });
      if (_unreadOnly) unawaited(_load());
    } catch (_) {
      if (!mounted || generation != _epoch) return;
      setState(() {
        _busy = false;
        _error = 'save';
      });
    }
  }

  Future<void> _saveSetting(Map<String, dynamic> setting) async {
    if (!_owner || _busy || !_sessionCurrent) return;
    final generation = ++_epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final roles = (setting['recipient_roles'] as List).cast<String>();
      final result = Map<String, dynamic>.from(
        await _gateway.rpc('save_admin_notification_setting', {
          'p_category': setting['category'],
          'p_enabled': setting['enabled'],
          'p_roles': roles,
          'p_expected_version': setting['version'],
        }) as Map,
      );
      if (!mounted || !_sessionCurrent || generation != _epoch) return;
      final index = _settings.indexWhere(
        (v) => v['category'] == setting['category'],
      );
      if (index < 0 || result['version'] is! num) {
        throw StateError('Bad version');
      }
      setState(() {
        _settings[index] = {..._settings[index], 'version': result['version']};
        _busy = false;
      });
      await _load();
    } catch (_) {
      if (!mounted || generation != _epoch) return;
      setState(() {
        _busy = false;
        _error = 'save';
      });
      await _load();
    }
  }

  String _locale(String ar, String en) =>
      Localizations.localeOf(context).languageCode == 'ar' ? ar : en;

  @override
  void dispose() {
    _epoch++;
    _refreshTimer?.cancel();
    _manualRetryTimer?.cancel();
    _removeLiveHints();
    _hintRefreshTimer?.cancel();
    unawaited(_authSubscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ar = Localizations.localeOf(context).languageCode == 'ar';
    return Scaffold(
      appBar: AppBar(
        title: Text(_locale('مركز إشعارات الإدارة', 'Admin notifications')),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Center(
              child: Text('${_locale('غير مقروءة', 'Unread')}: $_unread'),
            ),
          ),
          IconButton(
            tooltip: _locale('تحديث', 'Refresh'),
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _busy && _items.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null)
                    Card(
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _locale(
                                'تعذر تحديث الإشعارات. اسحب للتحديث أو أعد المحاولة.',
                                'Notifications could not be refreshed. Pull to retry.',
                              ),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed:
                                  _busy ||
                                      _manualRetryInFlight ||
                                      (_manualRetryAfter != null &&
                                          DateTime.now().isBefore(
                                            _manualRetryAfter!,
                                          ))
                                  ? null
                                  : _retryManually,
                              icon: const Icon(Icons.refresh),
                              label: Text(_locale('إعادة المحاولة', 'Retry')),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 260,
                        child: DropdownButtonFormField<String?>(
                          initialValue: _category,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: _locale(
                              'نوع الإشعار',
                              'Notification type',
                            ),
                          ),
                          items: [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text(_locale('كل الأنواع', 'All types')),
                            ),
                            for (final entry
                                in adminNotificationCategories.entries)
                              DropdownMenuItem<String?>(
                                value: entry.key,
                                child: Text(
                                  ar ? entry.value.$1 : entry.value.$2,
                                ),
                              ),
                          ],
                          onChanged: _busy
                              ? null
                              : (value) {
                                  setState(() => _category = value);
                                  unawaited(_load());
                                },
                        ),
                      ),
                      FilterChip(
                        label: Text(_locale('غير المقروء فقط', 'Unread only')),
                        selected: _unreadOnly,
                        onSelected: _busy
                            ? null
                            : (v) {
                                setState(() => _unreadOnly = v);
                                unawaited(_load());
                              },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_owner) _buildOwnerSettings(ar),
                  if (_owner) const SizedBox(height: 12),
                  if (_items.isEmpty && _error == null)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Center(
                        child: Text(
                          _locale(
                            'لا توجد إشعارات مطابقة.',
                            'No matching notifications.',
                          ),
                        ),
                      ),
                    ),
                  for (final item in _items) _notificationCard(item, ar),
                  const SizedBox(height: 24),
                  Center(
                    child: Text(
                      _locale(
                        'مركز داخلي فقط؛ لا يرسل إشعارات هاتف أو رسائل خارجية.',
                        'Internal inbox only; no push or external messages are sent.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _notificationCard(Map<String, dynamic> row, bool ar) {
    final category = adminNotificationCategories[row['category']];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          category?.$3 ?? Icons.notifications_outlined,
          color: row['read'] == true
              ? Colors.blueGrey
              : const Color(0xff174B83),
        ),
        title: Text((ar ? row['title_ar'] : row['title_en'])?.toString() ?? ''),
        subtitle: Text(
          '${(ar ? row['body_ar'] : row['body_en']) ?? ''}\n${row['created_at'] ?? ''}',
        ),
        isThreeLine: true,
        trailing: row['read'] == true
            ? const Icon(Icons.done_all, color: Colors.blueGrey)
            : TextButton(
                onPressed: _busy ? null : () => _markRead(row),
                child: Text(_locale('مقروء', 'Mark read')),
              ),
      ),
    );
  }

  Widget _buildOwnerSettings(bool ar) {
    const roles = <String, (String, String)>{
      'owner': ('المالك', 'Owner'),
      'manager': ('المدير', 'Manager'),
      'employee': ('الموظف', 'Employee'),
      'cashier': ('الكاشير', 'Cashier'),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _locale(
                'إعدادات ظهور الإشعارات',
                'Notification visibility settings',
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final setting in _settings) ...[
              const Divider(height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_categoryLabel(setting['category'] as String, ar)),
                subtitle: Text(
                  _locale(
                    'التغيير يحفظ سجل مراجعة ويطبق على الرؤية الحالية.',
                    'Changes are audited and apply to current visibility.',
                  ),
                ),
                value: setting['enabled'] == true,
                onChanged: _busy
                    ? null
                    : (value) {
                        final roles = (setting['recipient_roles'] as List)
                            .cast<String>();
                        _saveSetting({
                          ...setting,
                          'enabled': value,
                          'recipient_roles': roles,
                        });
                      },
              ),
              Wrap(
                spacing: 4,
                children: [
                  for (final role in roles.entries)
                    FilterChip(
                      label: Text(ar ? role.value.$1 : role.value.$2),
                      selected: (setting['recipient_roles'] as List).contains(
                        role.key,
                      ),
                      onSelected: _busy || role.key == 'owner'
                          ? null
                          : (selected) {
                              final selectedRoles =
                                  (setting['recipient_roles'] as List)
                                      .cast<String>()
                                      .toSet();
                              if (selected) {
                                selectedRoles.add(role.key);
                              } else {
                                selectedRoles.remove(role.key);
                              }
                              _saveSetting({
                                ...setting,
                                'recipient_roles': selectedRoles.toList()
                                  ..sort(),
                              });
                            },
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _categoryLabel(String category, bool ar) {
    final value = adminNotificationCategories[category];
    return value == null ? category : (ar ? value.$1 : value.$2);
  }
}
