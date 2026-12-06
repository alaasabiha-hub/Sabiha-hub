import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'mixed_points_live.dart';
import 'invoices.dart' show matchesInitialAuthReplay;
import 'workflow.dart' show newOrderRequestId;

/// Read-only point entitlements. This panel never combines legacy balances or
/// treats an earned balance as authorization to redeem it.
class MixedPointsEarningsPanel extends StatefulWidget {
  const MixedPointsEarningsPanel({
    super.key,
    required this.client,
    this.hintTransport,
    this.fallbackInterval = const Duration(minutes: 2),
  });
  final SupabaseClient client;
  final MixedPointsHintTransport? hintTransport;
  final Duration fallbackInterval;
  @override
  State<MixedPointsEarningsPanel> createState() =>
      _MixedPointsEarningsPanelState();
}

class _MixedPointsEarningsPanelState extends State<MixedPointsEarningsPanel>
    with WidgetsBindingObserver {
  Map<String, dynamic>? data;
  bool loading = true, failed = false;
  int epoch = 0;
  late final String? scopeActor;
  MixedPointsHintTransport? hints;
  Timer? fallback;
  bool frozen = false, reading = false, readAgain = false, foreground = true;
  bool offlineConsentAccepted = false, scopeBusy = false;
  late String consentRequest, revokeRequest;
  bool get current =>
      mounted && !frozen && widget.client.auth.currentUser?.id == scopeActor;
  void wake() {
    if (current && foreground) unawaited(load());
  }

  Future<void> connectHints() async {
    try {
      await hints?.connect(onHint: wake, onReconnect: wake);
    } catch (_) {
      /* Authorized reads/resume/fallback remain available. */
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground && current) {
      unawaited(connectHints());
      wake();
    }
  }

  StreamSubscription<AuthState>? subscription;
  String t(String a, String e) =>
      Localizations.localeOf(context).languageCode == 'ar' ? a : e;
  @override
  void initState() {
    super.initState();
    consentRequest = newOrderRequestId();
    revokeRequest = newOrderRequestId();
    scopeActor = widget.client.auth.currentUser?.id;
    WidgetsBinding.instance.addObserver(this);
    foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (widget.hintTransport != null ||
        widget.client.auth.currentSession != null) {
      hints = widget.hintTransport ?? SupabaseMixedPointsHints(widget.client);
      unawaited(connectHints());
      if (widget.fallbackInterval > Duration.zero) {
        fallback = Timer.periodic(widget.fallbackInterval, (_) {
          if (current && foreground) {
            unawaited(connectHints());
            wake();
          }
        });
      }
    }
    final initial = widget.client.auth.currentSession;
    var replay = true;
    subscription = widget.client.auth.onAuthStateChange.listen((event) {
      final initialReplay = replay && matchesInitialAuthReplay(event, initial);
      replay = false;
      if (initialReplay) return;
      if (event.event == AuthChangeEvent.tokenRefreshed &&
          widget.client.auth.currentUser?.id == scopeActor &&
          current) {
        unawaited(hints?.reauthenticate().catchError((Object _) {}));
        wake();
        return;
      }
      if (event.event != AuthChangeEvent.initialSession && mounted) {
        frozen = true;
        fallback?.cancel();
        unawaited(hints?.close());
        epoch++;
        setState(() {
          data = null;
          loading = false;
          failed = true;
        });
      }
    });
    load();
  }

  @override
  void dispose() {
    epoch++;
    subscription?.cancel();
    fallback?.cancel();
    unawaited(hints?.close());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> load() async {
    if (!current) return;
    if (reading) {
      readAgain = true;
      return;
    }
    reading = true;
    try {
      do {
        readAgain = false;
        await readBalance();
      } while (readAgain && current && foreground);
    } finally {
      reading = false;
    }
  }

  Future<void> readBalance() async {
    final generation = ++epoch, actor = widget.client.auth.currentUser?.id;
    try {
      final result = Map<String, dynamic>.from(
        await widget.client.rpc('get_my_mixed_points_earnings'),
      );
      if (!mounted ||
          generation != epoch ||
          widget.client.auth.currentUser?.id != actor) {
        return;
      }
      if (result['unit'] != 'reward_points_v1' ||
          result['legacy_converted'] != false ||
          result['redemption_available'] is! bool ||
          result['buckets'] is! List) {
        throw const FormatException('Invalid point scope');
      }
      final scopeValue = result['offline_profile_scope'];
      if (scopeValue != null) {
        if (scopeValue is! Map ||
            !const {
              'not_linked',
              'consent_required',
              'consented',
              'unavailable',
            }.contains(scopeValue['state']) ||
            scopeValue['points_spend_authorized'] != false) {
          throw const FormatException('Invalid offline points scope');
        }
        if (scopeValue['state'] == 'consent_required' &&
            (scopeValue['version'] != 'offline-mixed-points-read-v1' ||
                scopeValue['notice_ar'] is! String ||
                scopeValue['notice_en'] is! String)) {
          throw const FormatException('Fixed points disclosure required');
        }
        if (scopeValue['state'] == 'consented' &&
            scopeValue['consent_request'] is! String) {
          throw const FormatException('Exact points consent required');
        }
      }
      for (final bucket in result['buckets'] as List) {
        if (bucket is! Map || bucket['redemption_enabled'] is! bool) {
          throw const FormatException('Branch-scoped point status required');
        }
        for (final key in [
          'earned_points',
          'refund_offsets',
          'net_earned_points',
          if (bucket.containsKey('available_points')) ...[
            'available_points',
            'reserved_points',
            'redeemed_points',
          ],
        ]) {
          if (bucket[key] is! String ||
              BigInt.tryParse(bucket[key] as String) == null) {
            throw const FormatException('Exact point amounts required');
          }
        }
      }
      setState(() {
        data = result;
        failed = false;
        loading = false;
      });
    } catch (error) {
      if (!mounted ||
          generation != epoch ||
          widget.client.auth.currentUser?.id != actor) {
        return;
      }
      // An older local schema has no new program; do not fabricate a zero balance.
      if (error is PostgrestException && error.code == 'PGRST202') {
        setState(() {
          data = null;
          failed = false;
          loading = false;
        });
        return;
      }
      setState(() {
        data = null;
        failed = true;
        loading = false;
      });
    }
  }

  Future<void> acceptOfflineScope(Map scope) async {
    if (!current || scopeBusy || scope['state'] != 'consent_required') return;
    final generation = epoch, actor = widget.client.auth.currentUser?.id;
    final language = Localizations.localeOf(context).languageCode == 'ar'
        ? 'ar'
        : 'en';
    setState(() => scopeBusy = true);
    try {
      final result = Map<String, dynamic>.from(
        await widget.client.rpc(
          'accept_my_offline_mixed_points_read_scope',
          params: {
            'p_request': consentRequest,
            'p_consent': {
              'accepted': true,
              'version': scope['version'],
              'language': language,
              'text': scope['notice_$language'],
            },
          },
        ),
      );
      if (!mounted ||
          generation != epoch ||
          widget.client.auth.currentUser?.id != actor) {
        return;
      }
      if (result['state'] != 'read_consent_recorded' ||
          result['points_spend_authorized'] != false) {
        throw const FormatException('Unexpected points consent result');
      }
      consentRequest = newOrderRequestId();
      offlineConsentAccepted = false;
      await load();
    } catch (_) {
      if (mounted &&
          generation == epoch &&
          widget.client.auth.currentUser?.id == actor) {
        setState(() => failed = true);
      }
    } finally {
      if (mounted && widget.client.auth.currentUser?.id == actor) {
        setState(() => scopeBusy = false);
      }
    }
  }

  Future<void> revokeOfflineScope(Map scope) async {
    if (!current || scopeBusy || scope['state'] != 'consented') return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          t('إيقاف عرض نقاط الاستقبال؟', 'Stop showing linked points?'),
        ),
        content: Text(
          t(
            'سيختفي رصيد ملف الاستقبال من حسابك. لن تتغير النقاط المسجلة أو ملكيتها.',
            'Reception-profile points will no longer appear in this account. Recorded points and ownership will not change.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('رجوع', 'Keep access')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('إيقاف العرض', 'Stop display')),
          ),
        ],
      ),
    );
    if (confirmed != true || !current) return;
    final generation = epoch, actor = widget.client.auth.currentUser?.id;
    setState(() => scopeBusy = true);
    try {
      final result = Map<String, dynamic>.from(
        await widget.client.rpc(
          'revoke_my_offline_mixed_points_read_scope',
          params: {
            'p_request': revokeRequest,
            'p_consent_request': scope['consent_request'],
          },
        ),
      );
      if (!mounted ||
          generation != epoch ||
          widget.client.auth.currentUser?.id != actor) {
        return;
      }
      if (result['state'] != 'read_scope_revoked' ||
          result['points_spend_authorized'] != false) {
        throw const FormatException('Unexpected points revocation result');
      }
      revokeRequest = newOrderRequestId();
      consentRequest = newOrderRequestId();
      await load();
    } catch (_) {
      if (mounted &&
          generation == epoch &&
          widget.client.auth.currentUser?.id == actor) {
        setState(() => failed = true);
      }
    } finally {
      if (mounted && widget.client.auth.currentUser?.id == actor) {
        setState(() => scopeBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const LinearProgressIndicator();
    if (failed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t(
              'تعذر التحقق من نقاط الولاء. حدّث الصفحة.',
              'Loyalty points could not be verified. Refresh the page.',
            ),
          ),
          if (current)
            OutlinedButton(
              onPressed: load,
              child: Text(t('تحديث النقاط', 'Refresh points')),
            ),
        ],
      );
    }
    final scope = data?['offline_profile_scope'] is Map
        ? Map<String, dynamic>.from(data!['offline_profile_scope'] as Map)
        : const <String, dynamic>{'state': 'unavailable'};
    final hasEarnings = data?['has_earnings'] == true;
    if (!hasEarnings &&
        scope['state'] != 'consent_required' &&
        scope['state'] != 'consented') {
      return const SizedBox.shrink();
    }
    return Card(
      color: const Color(0xff071a36),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t('نقاط الولاء المسجلة', 'Recorded loyalty points'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              data!['redemption_available'] == true
                  ? t(
                      'النقاط متاحة للاستبدال لدى الكاشير وفق شروط الفرع وبعد موافقتك.',
                      'Points are available for redemption at checkout under branch terms and with your consent.',
                    )
                  : t(
                      'تُحفظ النقاط وفق الشروط المسجلة عند الفاتورة. الاستبدال غير مفعّل لهذا الفرع.',
                      'Points retain the terms recorded with each invoice. Redemption is not enabled for this branch.',
                    ),
              style: const TextStyle(color: Color(0xffc5cbd5)),
            ),
            if (scope['state'] == 'consent_required') ...[
              const SizedBox(height: 12),
              Text(
                '${scope['notice_${Localizations.localeOf(context).languageCode == 'ar' ? 'ar' : 'en'}']}',
                style: const TextStyle(color: Color(0xffc5cbd5)),
              ),
              CheckboxListTile(
                value: offlineConsentAccepted,
                onChanged: scopeBusy
                    ? null
                    : (value) => setState(
                        () => offlineConsentAccepted = value == true,
                      ),
                title: Text(
                  t(
                    'أوافق على عرض هذه النقاط فقط',
                    'I agree to view these points only',
                  ),
                ),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                activeColor: const Color(0xffd4aa53),
              ),
              FilledButton.tonal(
                onPressed: current && offlineConsentAccepted && !scopeBusy
                    ? () => acceptOfflineScope(scope)
                    : null,
                child: Text(
                  t(
                    'تفعيل عرض نقاط الملف المرتبط',
                    'Allow linked-profile points display',
                  ),
                ),
              ),
            ],
            if (scope['state'] == 'consented')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        t(
                          'عرض النقاط مرتبط بموافقتك ويمكن إيقافه هنا.',
                          'Linked points display follows your consent and can be stopped here.',
                        ),
                        style: const TextStyle(color: Color(0xffc5cbd5)),
                      ),
                    ),
                    TextButton(
                      onPressed: current && !scopeBusy
                          ? () => revokeOfflineScope(scope)
                          : null,
                      child: Text(t('سحب الموافقة', 'Withdraw consent')),
                    ),
                  ],
                ),
              ),
            if (!hasEarnings && scope['state'] == 'consented')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  t(
                    'لا توجد نقاط مسجلة في هذا الملف حتى الآن.',
                    'No points are recorded on this profile yet.',
                  ),
                  style: const TextStyle(color: Color(0xffc5cbd5)),
                ),
              ),
            for (final bucket in data!['buckets'] as List)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${bucket['net_earned_points']} ${t('نقطة مسجلة', 'recorded points')}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (bucket['subject_kind'] == 'offline_profile')
                      Text(
                        t(
                          'من ملف استقبال مرتبط تمت مراجعته',
                          'From an owner-reviewed linked reception profile',
                        ),
                        style: const TextStyle(color: Color(0xffd4aa53)),
                      ),
                    Text(
                      '${t('مكتسب', 'Earned')}: ${bucket['earned_points']} · ${t('تسويات الاسترداد', 'Refund offsets')}: ${bucket['refund_offsets']}',
                      style: const TextStyle(color: Color(0xffc5cbd5)),
                    ),
                    if (bucket['available_points'] is String)
                      Text(
                        '${t('غير مستخدم', 'Unused')}: ${bucket['available_points']} · ${t('محجوز', 'Reserved')}: ${bucket['reserved_points']} · ${t('مستبدل بعد الاستردادات', 'Redeemed after returns')}: ${bucket['redeemed_points']}',
                        style: const TextStyle(color: Colors.white),
                      ),
                    Text(
                      bucket['redemption_enabled'] == true
                          ? t(
                              'الاستبدال متاح لدى الكاشير لهذا الفرع بعد موافقتك.',
                              'Redemption is enabled at checkout for this branch with your consent.',
                            )
                          : t(
                              'الاستبدال غير مفعّل لهذا الفرع حاليًا.',
                              'Redemption is currently disabled for this branch.',
                            ),
                      style: const TextStyle(color: Color(0xffc5cbd5)),
                    ),
                    if (bucket['review_required'] == true)
                      Text(
                        t(
                          'بانتظار مراجعة المالك بعد الاسترداد.',
                          'Awaiting owner review after a refund.',
                        ),
                        style: const TextStyle(color: Colors.white),
                      ),
                  ],
                ),
              ),
            OutlinedButton(
              onPressed: current ? load : null,
              child: Text(
                t('تحديث النقاط', 'Refresh points'),
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
