import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract interface class OwnerServiceQualityPatternsGateway {
  Future<Map<String, dynamic>> load({
    required String branchId,
    required String from,
    required String to,
  });
}

class SupabaseOwnerServiceQualityPatternsGateway
    implements OwnerServiceQualityPatternsGateway {
  const SupabaseOwnerServiceQualityPatternsGateway(this.client);
  final SupabaseClient client;

  @override
  Future<Map<String, dynamic>> load({
    required String branchId,
    required String from,
    required String to,
  }) async {
    final raw = await client.rpc(
      'get_owner_service_quality_patterns',
      params: {'p_branch': branchId, 'p_from': from, 'p_to': to},
    );
    if (raw is! Map) throw const FormatException('Invalid quality response');
    return Map<String, dynamic>.from(raw);
  }
}

Map<String, dynamic> validateOwnerServiceQualityPatterns(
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
      raw['comparison'] is! Map) {
    throw const FormatException('Quality response scope mismatch');
  }
  final services = <Map<String, dynamic>>[];
  for (final entry in raw['services'] as List) {
    if (entry is! Map) {
      throw const FormatException('Invalid service quality row');
    }
    final row = Map<String, dynamic>.from(entry);
    final checks = row['checks'];
    final passed = row['passed'];
    final failures = row['failures'];
    final rate = row['pass_rate_percent'];
    final steps = row['steps'];
    if (row['service_item_id'] is! String ||
        row['name_ar'] is! String ||
        row['name_en'] is! String ||
        checks is! int ||
        checks < 5 ||
        passed is! int ||
        failures is! int ||
        passed < 0 ||
        failures < 0 ||
        passed + failures != checks ||
        rate is! num ||
        !rate.isFinite ||
        rate < 0 ||
        rate > 100 ||
        steps is! List ||
        steps.length > 30 ||
        _containsPersonalIdentifier(row)) {
      throw const FormatException('Invalid service quality values');
    }
    final cleanSteps = <Map<String, dynamic>>[];
    for (final value in steps) {
      if (value is! Map) {
        throw const FormatException('Invalid step quality row');
      }
      final step = Map<String, dynamic>.from(value);
      final stepChecks = step['checks'];
      final stepPassed = step['passed'];
      final stepFailures = step['failures'];
      final stepRate = step['pass_rate_percent'];
      if (step['item_id'] is! String ||
          stepChecks is! int ||
          stepChecks < 5 ||
          stepPassed is! int ||
          stepFailures is! int ||
          stepPassed < 0 ||
          stepFailures < 0 ||
          stepPassed + stepFailures != stepChecks ||
          stepRate is! num ||
          !stepRate.isFinite ||
          stepRate < 0 ||
          stepRate > 100 ||
          _containsPersonalIdentifier(step)) {
        throw const FormatException('Invalid quality step values');
      }
      cleanSteps.add(step);
    }
    services.add({...row, 'steps': cleanSteps});
  }
  final comparison = Map<String, dynamic>.from(raw['comparison'] as Map);
  final comparisonPeriod = raw['comparison_period'];
  final trendServices = comparison['services'];
  final trendSteps = comparison['steps'];
  if (comparison['suppressed_small_groups'] is! bool ||
      comparisonPeriod is! Map ||
      comparisonPeriod['from'] is! String ||
      comparisonPeriod['to'] is! String ||
      trendServices is! List ||
      trendServices.length > 100 ||
      trendSteps is! List ||
      trendSteps.length > 300) {
    throw const FormatException('Invalid quality comparison');
  }
  final currentStart = DateTime.tryParse(from);
  final previousStart = DateTime.tryParse('${comparisonPeriod['from']}');
  final previousEnd = DateTime.tryParse('${comparisonPeriod['to']}');
  if (currentStart == null ||
      previousStart == null ||
      previousEnd == null ||
      previousEnd.add(const Duration(days: 1)) != currentStart ||
      currentStart.difference(previousStart).inDays !=
          DateTime.parse(to).difference(currentStart).inDays + 1) {
    throw const FormatException('Invalid comparison period');
  }
  final seenServices = <String>{};
  for (final entry in trendServices) {
    if (entry is! Map) throw const FormatException('Invalid service trend');
    final trend = Map<String, dynamic>.from(entry);
    final previousCount = trend['previous_checks'];
    final currentCount = trend['current_checks'];
    final previousRate = trend['previous_pass_rate_percent'];
    final currentRate = trend['current_pass_rate_percent'];
    final delta = trend['change_percentage_points'];
    if (trend['service_item_id'] is! String ||
        !seenServices.add(trend['service_item_id'] as String) ||
        trend['name_ar'] is! String ||
        trend['name_en'] is! String ||
        previousCount is! int ||
        currentCount is! int ||
        previousCount < 5 ||
        currentCount < 5 ||
        previousRate is! num ||
        currentRate is! num ||
        delta is! num ||
        !previousRate.isFinite ||
        !currentRate.isFinite ||
        !delta.isFinite ||
        previousRate < 0 ||
        previousRate > 100 ||
        currentRate < 0 ||
        currentRate > 100 ||
        delta < -100 ||
        delta > 100 ||
        (currentRate - previousRate - delta).abs() > 0.02 ||
        _containsPersonalIdentifier(trend)) {
      throw const FormatException('Invalid service trend values');
    }
  }
  for (final entry in trendSteps) {
    if (entry is! Map) throw const FormatException('Invalid step trend');
    final trend = Map<String, dynamic>.from(entry);
    final previousCount = trend['previous_checks'];
    final currentCount = trend['current_checks'];
    final previousRate = trend['previous_pass_rate_percent'];
    final currentRate = trend['current_pass_rate_percent'];
    final delta = trend['change_percentage_points'];
    if (trend['service_item_id'] is! String ||
        trend['step_id'] is! String ||
        previousCount is! int ||
        currentCount is! int ||
        previousCount < 5 ||
        currentCount < 5 ||
        previousRate is! num ||
        currentRate is! num ||
        delta is! num ||
        !previousRate.isFinite ||
        !currentRate.isFinite ||
        !delta.isFinite ||
        previousRate < 0 ||
        previousRate > 100 ||
        currentRate < 0 ||
        currentRate > 100 ||
        delta < -100 ||
        delta > 100 ||
        (currentRate - previousRate - delta).abs() > 0.02 ||
        _containsPersonalIdentifier(trend)) {
      throw const FormatException('Invalid step trend values');
    }
  }
  return {
    ...raw,
    'services': services,
    'comparison': {
      ...comparison,
      'period': Map<String, dynamic>.from(comparisonPeriod),
      'services': List<Map<String, dynamic>>.from(
        trendServices.map((row) => Map<String, dynamic>.from(row as Map)),
      ),
      'steps': List<Map<String, dynamic>>.from(
        trendSteps.map((row) => Map<String, dynamic>.from(row as Map)),
      ),
    },
  };
}

bool _containsPersonalIdentifier(Map<String, dynamic> row) => row.keys.any(
  (key) => RegExp(
    r'(employee|staff|worker|actor|customer|phone|user|email)',
    caseSensitive: false,
  ).hasMatch(key),
);

class OwnerServiceQualityPatternsReview extends StatefulWidget {
  const OwnerServiceQualityPatternsReview({
    super.key,
    required this.gateway,
    required this.branchId,
    required this.from,
    required this.to,
    required this.arabic,
    this.enabled = true,
  });

  final OwnerServiceQualityPatternsGateway gateway;
  final String branchId;
  final DateTime from;
  final DateTime to;
  final bool arabic;
  final bool enabled;

  @override
  State<OwnerServiceQualityPatternsReview> createState() =>
      _OwnerServiceQualityPatternsReviewState();
}

class _OwnerServiceQualityPatternsReviewState
    extends State<OwnerServiceQualityPatternsReview> {
  bool loading = false;
  String? error;
  Map<String, dynamic>? report;
  int generation = 0;

  String day(DateTime value) => value.toIso8601String().substring(0, 10);
  String t(String ar, String en) => widget.arabic ? ar : en;

  String serviceLabel(Map<String, dynamic> report, String id) {
    for (final service
        in (report['services'] as List).cast<Map<String, dynamic>>()) {
      if (service['service_item_id'] == id) {
        return widget.arabic
            ? service['name_ar'] as String
            : service['name_en'] as String;
      }
    }
    return id;
  }

  Future<void> load() async {
    final request = ++generation;
    setState(() {
      loading = true;
      error = null;
      report = null;
    });
    final from = day(widget.from);
    final to = day(widget.to);
    try {
      final raw = await widget.gateway.load(
        branchId: widget.branchId,
        from: from,
        to: to,
      );
      final validated = validateOwnerServiceQualityPatterns(
        raw,
        branchId: widget.branchId,
        from: from,
        to: to,
      );
      if (!mounted || request != generation) return;
      setState(() => report = validated);
    } catch (_) {
      if (!mounted || request != generation) return;
      setState(() => error = 'unavailable');
    } finally {
      if (mounted && request == generation) setState(() => loading = false);
    }
  }

  @override
  void didUpdateWidget(covariant OwnerServiceQualityPatternsReview oldWidget) {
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
    key: const ValueKey('owner-service-quality-patterns'),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('تحليل الجودة حسب الخدمة والخطوة', 'Quality by service and step'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            t(
              'يعرض مجاميع الخدمات والخطوات فقط عند توفر 5 فحوص على الأقل. لا يقيّم الموظف ولا يثبت سبب النتيجة.',
              'Shows service and step aggregates only when at least five checks exist. It does not score employees or establish a cause.',
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('owner-service-quality-patterns-load'),
              onPressed: !widget.enabled || loading ? null : load,
              icon: loading
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.fact_check_outlined),
              label: Text(
                loading
                    ? t('جارٍ التحميل…', 'Loading…')
                    : t('عرض الأنماط المجمعة', 'Review aggregated patterns'),
              ),
            ),
          ),
          if (error != null)
            Text(
              t(
                'البيانات غير متاحة للمالك أو لهذا الفرع والفترة.',
                'Evidence is unavailable for this owner, branch or period.',
              ),
              key: const ValueKey('owner-service-quality-patterns-error'),
            ),
          if (report case final value?) ...[
            Text(
              t(
                'المقارنة وصفية بين فترتين متساويتين، وليست توقعًا أو تفسيرًا للسبب.',
                'This is a descriptive comparison of equal periods, not a forecast or causal explanation.',
              ),
              key: const ValueKey('quality-period-comparison-limit'),
            ),
            for (final trend
                in ((value['comparison'] as Map)['services'] as List)
                    .cast<Map<String, dynamic>>())
              ListTile(
                key: ValueKey('quality-trend-${trend['service_item_id']}'),
                leading: const Icon(Icons.compare_arrows_outlined),
                title: Text(
                  widget.arabic
                      ? trend['name_ar'] as String
                      : trend['name_en'] as String,
                ),
                subtitle: Text(
                  '${trend['previous_pass_rate_percent']}% → ${trend['current_pass_rate_percent']}% · ${t('التغير بالنقاط المئوية', 'change in percentage points')}: ${trend['change_percentage_points']}',
                ),
              ),
            for (final trend
                in ((value['comparison'] as Map)['steps'] as List)
                    .cast<Map<String, dynamic>>())
              ListTile(
                key: ValueKey(
                  'quality-step-trend-${trend['service_item_id']}-${trend['step_id']}',
                ),
                leading: const Icon(Icons.checklist_outlined),
                title: Text(
                  '${serviceLabel(value, trend['service_item_id'] as String)} · ${trend['step_id']}',
                ),
                subtitle: Text(
                  '${trend['previous_pass_rate_percent']}% → ${trend['current_pass_rate_percent']}% · ${t('التغير بالنقاط المئوية', 'change in percentage points')}: ${trend['change_percentage_points']}',
                ),
              ),
            if (((value['comparison'] as Map)['suppressed_small_groups']) ==
                true)
              Text(
                t(
                  'حُجبت مقارنة أي فترة لا تضم 5 فحوص على الأقل.',
                  'Comparisons with fewer than five checks in either period were suppressed.',
                ),
                key: const ValueKey('quality-trend-suppressed'),
              ),
            if ((value['services'] as List).isEmpty)
              Text(
                t(
                  value['suppressed_small_groups'] == true
                      ? 'حُجبت المجموعات الصغيرة؛ لا توجد عينة كافية للعرض.'
                      : 'لا توجد فحوص جودة مرتبطة بخدمة في الفترة المختارة.',
                  value['suppressed_small_groups'] == true
                      ? 'Small groups were suppressed; no service has enough samples to display.'
                      : 'No service-linked quality checks were recorded for this period.',
                ),
              ),
            for (final service
                in (value['services'] as List).cast<Map<String, dynamic>>())
              ExpansionTile(
                key: ValueKey('quality-service-${service['service_item_id']}'),
                title: Text(
                  widget.arabic
                      ? service['name_ar'] as String
                      : service['name_en'] as String,
                ),
                subtitle: Text(
                  '${t('الفحوص', 'Checks')}: ${service['checks']} · ${t('نجاح', 'Pass')}: ${service['pass_rate_percent']}% · ${t('فشل', 'Failed')}: ${service['failures']}',
                ),
                children: [
                  for (final step
                      in (service['steps'] as List)
                          .cast<Map<String, dynamic>>())
                    ListTile(
                      title: Text(step['item_id'] as String),
                      subtitle: Text(
                        '${t('الفحوص', 'Checks')}: ${step['checks']} · ${t('فشل', 'Failed')}: ${step['failures']}',
                      ),
                      trailing: Text('${step['pass_rate_percent']}%'),
                    ),
                  if ((service['steps'] as List).isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        t(
                          'لا تتوفر عينة كافية على مستوى الخطوة.',
                          'No step-level sample meets the display threshold.',
                        ),
                      ),
                    ),
                ],
              ),
            if (value['suppressed_small_groups'] == true)
              Text(
                t(
                  'تم إخفاء أي مجموعة أقل من 5 فحوص.',
                  'Any group below five checks was suppressed.',
                ),
              ),
          ],
        ],
      ),
    ),
  );
}
