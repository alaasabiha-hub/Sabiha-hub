import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/owner_service_operations_patterns.dart';

const _branch = '00000000-0000-4000-8000-000000000001';
const _from = '2026-11-11';
const _to = '2026-11-16';

Map<String, dynamic> _report() => {
  'branch_id': _branch,
  'scope': 'selected_active_branch',
  'period': {'from': _from, 'to': _to},
  'comparison_period': {'from': '2026-11-05', 'to': '2026-11-10'},
  'minimum_sample': 5,
  'suppressed_small_groups': true,
  'unattributed_complaints': null,
  'services': [
    {
      'service_item_id': '00000000-0000-4000-8000-000000000002',
      'name_ar': 'غسيل تجريبي',
      'name_en': 'Synthetic wash',
      'delay': {
        'previous_samples': 5,
        'current_samples': 6,
        'previous_late_starts': 0,
        'current_late_starts': 3,
        'previous_late_rate_percent': 0,
        'current_late_rate_percent': 50,
        'previous_median_delay_minutes': 0,
        'current_median_delay_minutes': 12.5,
        'median_delay_change_minutes': 12.5,
      },
      'complaints': {
        'previous_completed_services': 5,
        'current_completed_services': 6,
        'previous_count': 0,
        'current_count': 1,
        'previous_per_100_completed': 0,
        'current_per_100_completed': 16.7,
        'change_per_100_completed': 16.7,
      },
    },
  ],
  'recommendations': [
    {
      'service_item_id': '00000000-0000-4000-8000-000000000002',
      'code': 'review_service_scheduling_and_team_coverage',
      'name_ar': 'راجع الجدولة وتغطية الفريق',
      'name_en': 'Review scheduling and team coverage',
      'ar': 'راجع توزيع المواعيد وتغطية الفريق.',
      'en': 'Review appointment spacing and team coverage.',
      'evidence': {'late_rate_change_percent_points': 50},
    },
  ],
  'limitations': [
    'delay_uses_recorded_physical_booking_start_not_scheduled_estimate',
    'walk_in_start_delay_not_comparable_to_appointment_time',
    'complaint_narrative_and_customer_identity_excluded',
    'team_level_process_signal_not_individual_employee_score',
    'complaint_rate_uses_period_completions_not_causal_visit_cohort',
    'small_service_groups_suppressed',
    'descriptive_equal_period_comparison_only',
  ],
};

class _Gateway implements OwnerServiceOperationsPatternsGateway {
  _Gateway(this.value);
  final Map<String, dynamic> value;
  int calls = 0;

  @override
  Future<Map<String, dynamic>> load({
    required String branchId,
    required String from,
    required String to,
  }) async {
    calls++;
    expect(branchId, _branch);
    expect(from, _from);
    expect(to, _to);
    return value;
  }
}

void main() {
  group('owner service operations evidence', () {
    test('accepts bounded aggregate data and rejects personal identifiers', () {
      final accepted = validateOwnerServiceOperationsPatterns(
        _report(),
        branchId: _branch,
        from: _from,
        to: _to,
      );
      expect(accepted['services'], hasLength(1));
      expect(accepted['recommendations'], hasLength(1));

      final unsafe = _report();
      (unsafe['services'] as List).first['employee_id'] = 'private';
      expect(
        () => validateOwnerServiceOperationsPatterns(
          unsafe,
          branchId: _branch,
          from: _from,
          to: _to,
        ),
        throwsFormatException,
      );
    });

    testWidgets('renders aggregate recommendation in both languages', (
      tester,
    ) async {
      for (final arabic in [true, false]) {
        final gateway = _Gateway(_report());
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: OwnerServiceOperationsPatternsReview(
                gateway: gateway,
                branchId: _branch,
                from: DateTime(2026, 11, 11),
                to: DateTime(2026, 11, 16),
                arabic: arabic,
              ),
            ),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey('owner-service-operations-load')),
        );
        await tester.pumpAndSettle();
        expect(gateway.calls, 1);
        expect(
          find.text(arabic ? 'غسيل تجريبي' : 'Synthetic wash'),
          findsOneWidget,
        );
        expect(
          find.text(
            arabic
                ? 'راجع الجدولة وتغطية الفريق'
                : 'Review scheduling and team coverage',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            arabic
                ? 'شكاوى لكل 100 خدمة مكتملة'
                : 'Complaints per 100 completed services',
          ),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  });
}
