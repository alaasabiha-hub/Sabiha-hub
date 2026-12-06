import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract interface class OwnerServiceOperationsPatternsGateway {
  Future<Map<String, dynamic>> load({
    required String branchId,
    required String from,
    required String to,
  });
}

class SupabaseOwnerServiceOperationsPatternsGateway
    implements OwnerServiceOperationsPatternsGateway {
  const SupabaseOwnerServiceOperationsPatternsGateway(this.client);
  final SupabaseClient client;

  @override
  Future<Map<String, dynamic>> load({
    required String branchId,
    required String from,
    required String to,
  }) async {
    final raw = await client.rpc(
      'get_owner_service_operations_patterns',
      params: {'p_branch': branchId, 'p_from': from, 'p_to': to},
    );
    if (raw is! Map) throw const FormatException('Invalid operations response');
    return Map<String, dynamic>.from(raw);
  }
}

Map<String, dynamic> validateOwnerServiceOperationsPatterns(
  Map<String, dynamic> raw, {
  required String branchId,
  required String from,
  required String to,
}) {
  if (raw['branch_id'] != branchId ||
      raw['scope'] != 'selected_active_branch' ||
      raw['period'] is! Map ||
      raw['period']['from'] != from ||
      raw['period']['to'] != to ||
      raw['minimum_sample'] != 5 ||
      raw['suppressed_small_groups'] is! bool ||
      raw['services'] is! List ||
      (raw['services'] as List).length > 100 ||
      raw['recommendations'] is! List ||
      (raw['recommendations'] as List).length > 200 ||
      !(raw['unattributed_complaints'] == null ||
          raw['unattributed_complaints'] is int &&
              raw['unattributed_complaints'] >= 5) ||
      raw['limitations'] is! List) {
    throw const FormatException('Service operations scope mismatch');
  }
  final previousFrom = DateTime.tryParse(
    '${(raw['comparison_period'] as Map?)?['from']}',
  );
  final previousTo = DateTime.tryParse(
    '${(raw['comparison_period'] as Map?)?['to']}',
  );
  final currentFrom = DateTime.tryParse(from);
  final currentTo = DateTime.tryParse(to);
  if (previousFrom == null ||
      previousTo == null ||
      currentFrom == null ||
      currentTo == null ||
      previousTo.add(const Duration(days: 1)) != currentFrom ||
      currentFrom.difference(previousFrom).inDays !=
          currentTo.difference(currentFrom).inDays + 1) {
    throw const FormatException('Invalid service operations comparison');
  }
  bool personal(Map<String, dynamic> row) => row.keys.any(
    (key) => RegExp(
      r'(employee|staff|worker|actor|customer|phone|user|email|details|note|attachment)',
      caseSensitive: false,
    ).hasMatch(key),
  );
  int count(Object? value, {int min = 0}) => value is int && value >= min
      ? value
      : throw const FormatException('Invalid count');
  num finite(Object? value) => value is num && value.isFinite
      ? value
      : throw const FormatException('Invalid rate');
  Map<String, dynamic>? validateSignal(Object? value, String kind) {
    if (value == null) return null;
    if (value is! Map) throw const FormatException('Invalid service signal');
    final signal = Map<String, dynamic>.from(value);
    if (kind == 'delay') {
      for (final key in ['previous_samples', 'current_samples']) {
        count(signal[key], min: 5);
      }
      for (final key in ['previous_late_starts', 'current_late_starts']) {
        count(signal[key]);
      }
      for (final key in [
        'previous_late_rate_percent',
        'current_late_rate_percent',
        'previous_median_delay_minutes',
        'current_median_delay_minutes',
        'median_delay_change_minutes',
      ]) {
        final n = finite(signal[key]);
        if (n < 0 && key != 'median_delay_change_minutes' ||
            (key.contains('rate_percent') && n > 100)) {
          throw const FormatException('Invalid delay trend');
        }
      }
    } else {
      for (final key in [
        'previous_completed_services',
        'current_completed_services',
      ]) {
        count(signal[key], min: 5);
      }
      for (final key in ['previous_count', 'current_count']) {
        count(signal[key]);
      }
      for (final key in [
        'previous_per_100_completed',
        'current_per_100_completed',
        'change_per_100_completed',
      ]) {
        final n = finite(signal[key]);
        if (n < 0 && key != 'change_per_100_completed') {
          throw const FormatException('Invalid complaint rate');
        }
      }
    }
    if (personal(signal)) {
      throw const FormatException('Personal signal is forbidden');
    }
    return signal;
  }

  final seen = <String>{};
  final services = <Map<String, dynamic>>[];
  for (final item in raw['services'] as List) {
    if (item is! Map) throw const FormatException('Invalid service row');
    final row = Map<String, dynamic>.from(item);
    final id = row['service_item_id'];
    if (id is! String ||
        !seen.add(id) ||
        row['name_ar'] is! String ||
        row['name_en'] is! String ||
        personal(row)) {
      throw const FormatException('Invalid service row');
    }
    final delay = validateSignal(row['delay'], 'delay');
    final complaints = validateSignal(row['complaints'], 'complaints');
    if (delay == null && complaints == null) {
      throw const FormatException('Empty service row');
    }
    services.add({...row, 'delay': delay, 'complaints': complaints});
  }
  final recommendations = <Map<String, dynamic>>[];
  for (final rawRecommendation in raw['recommendations'] as List) {
    if (rawRecommendation is! Map) {
      throw const FormatException('Invalid review recommendation');
    }
    final recommendation = Map<String, dynamic>.from(rawRecommendation);
    if (!seen.contains(recommendation['service_item_id']) ||
        !{
          'review_service_scheduling_and_team_coverage',
          'review_service_handling_and_team_training',
        }.contains(recommendation['code']) ||
        recommendation['name_ar'] is! String ||
        recommendation['name_en'] is! String ||
        recommendation['ar'] is! String ||
        recommendation['en'] is! String ||
        recommendation['evidence'] is! Map ||
        personal(recommendation)) {
      throw const FormatException('Invalid review recommendation');
    }
    recommendations.add(recommendation);
  }
  final limitations = (raw['limitations'] as List).cast<String>();
  const allowedLimitations = {
    'delay_uses_recorded_physical_booking_start_not_scheduled_estimate',
    'walk_in_start_delay_not_comparable_to_appointment_time',
    'complaint_narrative_and_customer_identity_excluded',
    'team_level_process_signal_not_individual_employee_score',
    'complaint_rate_uses_period_completions_not_causal_visit_cohort',
    'small_service_groups_suppressed',
    'descriptive_equal_period_comparison_only',
  };
  if (limitations.any((item) => !allowedLimitations.contains(item))) {
    throw const FormatException('Unknown service operations limitation');
  }
  return {
    ...raw,
    'services': services,
    'recommendations': recommendations,
    'limitations': limitations,
  };
}

class OwnerServiceOperationsPatternsReview extends StatefulWidget {
  const OwnerServiceOperationsPatternsReview({
    super.key,
    required this.gateway,
    required this.branchId,
    required this.from,
    required this.to,
    required this.arabic,
    this.enabled = true,
  });
  final OwnerServiceOperationsPatternsGateway gateway;
  final String branchId;
  final DateTime from;
  final DateTime to;
  final bool arabic;
  final bool enabled;

  @override
  State<OwnerServiceOperationsPatternsReview> createState() =>
      _OwnerServiceOperationsPatternsReviewState();
}

class _OwnerServiceOperationsPatternsReviewState
    extends State<OwnerServiceOperationsPatternsReview> {
  bool loading = false;
  String? error;
  Map<String, dynamic>? report;
  int generation = 0;
  String day(DateTime value) => value.toIso8601String().substring(0, 10);
  String t(String ar, String en) => widget.arabic ? ar : en;

  Future<void> load() async {
    final request = ++generation;
    setState(() {
      loading = true;
      error = null;
      report = null;
    });
    final from = day(widget.from), to = day(widget.to);
    try {
      final raw = await widget.gateway.load(
        branchId: widget.branchId,
        from: from,
        to: to,
      );
      final value = validateOwnerServiceOperationsPatterns(
        raw,
        branchId: widget.branchId,
        from: from,
        to: to,
      );
      if (!mounted || request != generation) return;
      setState(() => report = value);
    } catch (_) {
      if (mounted && request == generation) {
        setState(() => error = 'unavailable');
      }
    } finally {
      if (mounted && request == generation) setState(() => loading = false);
    }
  }

  @override
  void didUpdateWidget(
    covariant OwnerServiceOperationsPatternsReview oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branchId != widget.branchId ||
        oldWidget.from != widget.from ||
        oldWidget.to != widget.to) {
      generation++;
      report = null;
      error = null;
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    key: const ValueKey('owner-service-operations-patterns'),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t(
              'تكرار التأخير والشكاوى حسب الخدمة',
              'Recurring delays and complaints by service',
            ),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            t(
              'المقارنة تعتمد على وقت بدء فعلي مسجل للحجوزات، ولا تقرأ نص الشكوى أو هوية العميل أو الموظف. التوصيات لمراجعة الفريق والجدولة وليست تقييمًا فرديًا أو إثباتًا للسبب.',
              'Comparison uses recorded physical booking starts and never reads complaint text, customer or employee identity. Recommendations guide team and schedule review; they are not individual scores or proof of cause.',
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('owner-service-operations-load'),
              onPressed: !widget.enabled || loading ? null : load,
              icon: loading
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.insights_outlined),
              label: Text(
                loading
                    ? t('جارٍ التحميل…', 'Loading…')
                    : t('تحليل الفترات المتساوية', 'Compare equal periods'),
              ),
            ),
          ),
          if (error != null)
            Text(
              t(
                'البيانات غير متاحة لهذا المالك أو الفرع أو النطاق.',
                'Evidence is unavailable for this owner, branch or period.',
              ),
              key: const ValueKey('owner-service-operations-error'),
            ),
          if (report case final value?) ...[
            Text(
              '${t('الفترة السابقة', 'Previous period')}: ${value['comparison_period']['from']} – ${value['comparison_period']['to']}  ·  ${t('الفترة الحالية', 'Selected period')}: ${value['period']['from']} – ${value['period']['to']}',
            ),
            for (final row
                in (value['services'] as List).cast<Map<String, dynamic>>())
              ExpansionTile(
                key: ValueKey('service-operations-${row['service_item_id']}'),
                title: Text(
                  widget.arabic
                      ? row['name_ar'] as String
                      : row['name_en'] as String,
                ),
                subtitle: Text(
                  [
                    if (row['delay'] case final Map delay)
                      '${t('التأخر الوسيط', 'Median delay')}: ${delay['previous_median_delay_minutes']} → ${delay['current_median_delay_minutes']} ${t('دقيقة', 'min')}',
                    if (row['complaints'] case final Map complaints)
                      '${t('شكاوى لكل 100 خدمة مكتملة', 'Complaints per 100 completed services')}: ${complaints['previous_per_100_completed']} → ${complaints['current_per_100_completed']}',
                  ].join(' · '),
                ),
                children: [
                  if (row['delay'] case final Map delay)
                    ListTile(
                      title: Text(
                        t(
                          'بدء الخدمة بعد الموعد',
                          'Service started after appointment',
                        ),
                      ),
                      subtitle: Text(
                        '${t('المرات المتأخرة', 'Late starts')}: ${delay['previous_late_starts']}/${delay['previous_samples']} → ${delay['current_late_starts']}/${delay['current_samples']} · ${t('النسبة', 'rate')}: ${delay['previous_late_rate_percent']}% → ${delay['current_late_rate_percent']}%',
                      ),
                    ),
                  if (row['complaints'] case final Map complaints)
                    ListTile(
                      title: Text(t('الشكاوى المسجلة', 'Recorded complaints')),
                      subtitle: Text(
                        '${complaints['previous_count']} → ${complaints['current_count']} · ${t('الخدمات المكتملة بالعينة', 'completed services in sample')}: ${complaints['previous_completed_services']} → ${complaints['current_completed_services']}',
                      ),
                    ),
                ],
              ),
            if ((value['services'] as List).isEmpty)
              Text(
                t(
                  'لا تتوفر عينات كافية أو أوقات بدء فعلية في الفترتين لعرض المقارنة.',
                  'No comparable samples or recorded physical starts meet the minimum in both periods.',
                ),
              ),
            if ((value['recommendations'] as List).isNotEmpty) ...[
              Text(
                t(
                  'اقتراحات تشغيلية للمراجعة',
                  'Operational suggestions for review',
                ),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              for (final item
                  in (value['recommendations'] as List)
                      .cast<Map<String, dynamic>>())
                ListTile(
                  leading: const Icon(Icons.lightbulb_outline),
                  title: Text(
                    widget.arabic
                        ? item['name_ar'] as String
                        : item['name_en'] as String,
                  ),
                  subtitle: Text(
                    widget.arabic ? item['ar'] as String : item['en'] as String,
                  ),
                ),
            ],
            if (value['suppressed_small_groups'] == true)
              Text(
                t(
                  'تم إخفاء مجموعات لا تضم خمس مشاهدات على الأقل في كل فترة ذات صلة.',
                  'Groups without at least five relevant observations in each period were suppressed.',
                ),
              ),
            Text(
              t(
                'لا تُقيّم هذه الإشارة موظفًا بعينه. استخدمها لمراجعة التوزيع والتدريب، مع الرجوع إلى مسار الحالة المصرح به قبل أي قرار وظيفي.',
                'This signal does not score an individual. Use it to review coverage and team training, and inspect authorized case records before any employment decision.',
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
