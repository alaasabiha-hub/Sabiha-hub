import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/owner_service_quality_patterns.dart';

const branch = '00000000-0000-4000-8000-000000000001';
const from = '2026-11-01';
const to = '2026-11-27';

Map<String, dynamic> validReport() => {
  'branch_id': branch,
  'scope': 'selected_active_branch',
  'period': {'from': from, 'to': to},
  'minimum_sample': 5,
  'suppressed_small_groups': true,
  'comparison_period': {'from': '2026-10-05', 'to': '2026-10-31'},
  'comparison': {
    'suppressed_small_groups': true,
    'services': [
      {
        'service_item_id': 'service-1',
        'name_ar': 'غسيل خارجي',
        'name_en': 'Exterior wash',
        'previous_checks': 5,
        'current_checks': 5,
        'previous_pass_rate_percent': 60.0,
        'current_pass_rate_percent': 80.0,
        'change_percentage_points': 20.0,
      },
    ],
    'steps': [
      {
        'service_item_id': 'service-1',
        'step_id': 'dry_mirrors',
        'previous_checks': 5,
        'current_checks': 5,
        'previous_pass_rate_percent': 60.0,
        'current_pass_rate_percent': 80.0,
        'change_percentage_points': 20.0,
      },
    ],
  },
  'services': [
    {
      'service_item_id': 'service-1',
      'name_ar': 'غسيل خارجي',
      'name_en': 'Exterior wash',
      'policy_version': 2,
      'checks': 5,
      'passed': 4,
      'failures': 1,
      'pass_rate_percent': 80.0,
      'steps': [
        {
          'item_id': 'dry_mirrors',
          'checks': 5,
          'passed': 3,
          'failures': 2,
          'pass_rate_percent': 60.0,
        },
      ],
    },
  ],
  'limitations': ['aggregate_quality_evidence_only'],
};

class FakeQualityGateway implements OwnerServiceQualityPatternsGateway {
  FakeQualityGateway(this.response);
  Map<String, dynamic> response;
  String? receivedBranch;
  String? receivedFrom;
  String? receivedTo;

  @override
  Future<Map<String, dynamic>> load({
    required String branchId,
    required String from,
    required String to,
  }) async {
    receivedBranch = branchId;
    receivedFrom = from;
    receivedTo = to;
    return response;
  }
}

void main() {
  test('validates selected branch, sample threshold and aggregate values', () {
    final clean = validateOwnerServiceQualityPatterns(
      validReport(),
      branchId: branch,
      from: from,
      to: to,
    );
    expect((clean['services'] as List).single['checks'], 5);
    final wrongBranch = validReport()..['branch_id'] = 'other';
    expect(
      () => validateOwnerServiceQualityPatterns(
        wrongBranch,
        branchId: branch,
        from: from,
        to: to,
      ),
      throwsFormatException,
    );
    final leaksIdentity = validReport();
    (leaksIdentity['services'] as List).single['employee_id'] =
        'should-not-appear';
    expect(
      () => validateOwnerServiceQualityPatterns(
        leaksIdentity,
        branchId: branch,
        from: from,
        to: to,
      ),
      throwsFormatException,
    );
  });

  testWidgets(
    'loads selected branch aggregate and suppresses identity fields',
    (tester) async {
      final gateway = FakeQualityGateway(validReport());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OwnerServiceQualityPatternsReview(
              gateway: gateway,
              branchId: branch,
              from: DateTime(2026, 11, 1),
              to: DateTime(2026, 11, 27),
              arabic: false,
            ),
          ),
        ),
      );
      await tester.tap(
        find.byKey(const ValueKey('owner-service-quality-patterns-load')),
      );
      await tester.pumpAndSettle();
      expect(gateway.receivedBranch, branch);
      expect(gateway.receivedFrom, from);
      expect(gateway.receivedTo, to);
      expect(find.text('Exterior wash'), findsNWidgets(2));
      expect(find.textContaining('60.0% → 80.0%'), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('quality-step-trend-service-1-dry_mirrors')),
        findsOneWidget,
      );
      expect(
        find.textContaining('not a forecast or causal explanation'),
        findsOneWidget,
      );
      expect(find.textContaining('Failed: 1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('quality-service-service-1')));
      await tester.pumpAndSettle();
      expect(find.text('dry_mirrors'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
