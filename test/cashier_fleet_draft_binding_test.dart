import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/cashier_fleet_draft_binding.dart';
import 'package:flutter/material.dart';

class _FleetGateway {
  final branch = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  final party = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  final activation = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  final vehicle = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  final service = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  int binds = 0;
  bool failAfterCommitOnce = false;
  String? committedRequest;
  Map<String, dynamic>? committedResult;
  Map<String, dynamic> get contractQuote => {
    'kind': 'cashier_fleet_reviewed_quote_v1',
    'quote_only': true,
    'can_issue': true,
    'earned_commission': false,
    'eta_submission_enabled': false,
    'contract_tax_override': false,
    'vehicle_pricing_ready': true,
    'staff_configuration_complete': true,
    'total': 225,
    'fleet_contract_snapshot': {
      'party_id': party,
      'vehicle_id': vehicle,
      'activation_id': activation,
      'branch_id': branch,
      'tax_configuration': 'use_branch_policy_at_invoice_time',
      'invoice_snapshot_required': true,
      'terms_immutable': true,
    },
    'lines': [
      {
        'item_id': service,
        'item_type': 'service',
        'vehicle_class_code': 'sedan',
        'unit_price': 250,
        'quantity': 1,
      },
    ],
  };
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> args,
  ) async {
    if (name == 'list_cashier_fleet_contract_options') {
      return {
        'branch_id': branch,
        'read_only_context': true,
        'vehicle_binding_required': true,
        'invoice_issue_ready': false,
        'credit_posting_ready': false,
        'tax_configuration': 'use_branch_policy_at_invoice_time',
        'items': [
          {
            'party_id': party,
            'company_name': 'Synthetic fleet',
            'activation_id': activation,
            'branch_id': branch,
            'contract_status': 'active',
            'invoice_issue_ready': false,
            'credit_posting_ready': false,
            'vehicles': [
              {'vehicle_id': vehicle, 'plate_number': 'QA-100'},
            ],
            'service_rates': [
              {
                'service_id': service,
                'name_ar': 'خدمة اختبار',
                'name_en': 'Synthetic service',
                'payable_egp': 225,
              },
            ],
          },
        ],
      };
    }
    if (name == 'get_cashier_fleet_draft_binding') {
      return {
        'state': 'unbound',
        'binding_version': 0,
        'invoice_issue_ready': false,
      };
    }
    if (name == 'bind_cashier_fleet_draft') {
      binds++;
      if (committedResult != null) {
        if (args['p_request'] != committedRequest) {
          throw StateError('Retry must reuse exact request ID');
        }
        return Map<String, dynamic>.from(committedResult!);
      }
      committedRequest = args['p_request'] as String;
      committedResult = {
        'bound': true,
        'draft_id': args['p_draft'],
        'draft_version': args['p_expected_draft_version'],
        'binding_version': 1,
        'price_quote_ready': true,
        'invoice_issue_ready': true,
        'credit_posting_ready': false,
        'contract_quote': contractQuote,
        'snapshot': {
          'party_id': party,
          'vehicle_id': vehicle,
          'activation_id': activation,
          'branch_id': branch,
          'tax_configuration': 'use_branch_policy_at_invoice_time',
          'invoice_issue_ready': false,
          'credit_posting_ready': false,
          'service_rates': [
            {
              'service_id': service,
              'contract_price_egp': 225,
              'currency': 'EGP',
            },
          ],
        },
      };
      if (failAfterCommitOnce) {
        failAfterCommitOnce = false;
        throw StateError('Response lost after server commit');
      }
      return Map<String, dynamic>.from(committedResult!);
    }
    throw StateError('Unexpected RPC');
  }
}

void main() {
  const branch = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const party = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  const activation = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  const vehicle = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  const service = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';

  Map<String, dynamic> optionsResponse() => {
    'branch_id': branch,
    'business_day': '2026-11-30',
    'read_only_context': true,
    'vehicle_binding_required': true,
    'invoice_issue_ready': false,
    'credit_posting_ready': false,
    'tax_configuration': 'use_branch_policy_at_invoice_time',
    'items': [
      {
        'party_id': party,
        'company_name': 'Synthetic fleet',
        'activation_id': activation,
        'branch_id': branch,
        'contract_status': 'active',
        'invoice_issue_ready': false,
        'credit_posting_ready': false,
        'vehicles': [
          {'vehicle_id': vehicle, 'plate_number': 'QA-100'},
        ],
        'service_rates': [
          {
            'service_id': service,
            'name_ar': 'خدمة اختبار',
            'name_en': 'Synthetic service',
            'payable_egp': 225,
          },
        ],
      },
    ],
  };

  Map<String, dynamic> bindingResponse() => {
    'bound': true,
    'draft_id': 'ffffffff-ffff-4fff-8fff-ffffffffffff',
    'draft_version': 7,
    'binding_version': 1,
    'price_quote_ready': true,
    'invoice_issue_ready': true,
    'credit_posting_ready': false,
    'contract_quote': {
      'kind': 'cashier_fleet_reviewed_quote_v1',
      'quote_only': true,
      'can_issue': true,
      'earned_commission': false,
      'eta_submission_enabled': false,
      'contract_tax_override': false,
      'vehicle_pricing_ready': true,
      'staff_configuration_complete': true,
      'total': 225,
      'fleet_contract_snapshot': {
        'party_id': party,
        'vehicle_id': vehicle,
        'activation_id': activation,
        'branch_id': branch,
        'tax_configuration': 'use_branch_policy_at_invoice_time',
        'invoice_snapshot_required': true,
        'terms_immutable': true,
      },
      'lines': [
        {
          'item_id': service,
          'item_type': 'service',
          'unit_price': 250,
          'quantity': 1,
        },
      ],
    },
    'snapshot': {
      'party_id': party,
      'vehicle_id': vehicle,
      'activation_id': activation,
      'branch_id': branch,
      'tax_configuration': 'use_branch_policy_at_invoice_time',
      'invoice_issue_ready': false,
      'credit_posting_ready': false,
      'service_rates': [
        {
          'service_id': service,
          'catalogue_price_egp': 250,
          'discount_mode': 'percentage',
          'discount_value': 10,
          'contract_price_egp': 225,
          'currency': 'EGP',
        },
      ],
    },
  };

  test('accepts active, branch-scoped, draft-only options', () {
    final rows = validateCashierFleetOptions(optionsResponse(), branch);
    expect(rows.single['party_id'], party);
    expect((rows.single['service_rates'] as List).single['payable_egp'], 225);
  });

  test('rejects cross-branch or invoice-ready options', () {
    final wrongBranch = optionsResponse()..['branch_id'] = party;
    expect(
      () => validateCashierFleetOptions(wrongBranch, branch),
      throwsStateError,
    );
    final enabled = optionsResponse()..['invoice_issue_ready'] = true;
    expect(
      () => validateCashierFleetOptions(enabled, branch),
      throwsStateError,
    );
  });

  test(
    'accepts a version-bound service-rate snapshot without enabling credit',
    () {
      final result = validateCashierFleetBinding(
        response: bindingResponse(),
        branch: branch,
        draft: 'ffffffff-ffff-4fff-8fff-ffffffffffff',
        draftVersion: 7,
        oldBindingVersion: 0,
        party: party,
        vehicle: vehicle,
        activation: activation,
        serviceIds: {service},
      );
      expect(result['binding_version'], 1);
      expect((result['snapshot'] as Map)['credit_posting_ready'], false);
    },
  );

  test('rejects a missing service rate, stale version, or wrong vehicle', () {
    final noRate = bindingResponse();
    ((noRate['snapshot'] as Map)['service_rates'] as List).clear();
    expect(
      () => validateCashierFleetBinding(
        response: noRate,
        branch: branch,
        draft: 'ffffffff-ffff-4fff-8fff-ffffffffffff',
        draftVersion: 7,
        oldBindingVersion: 0,
        party: party,
        vehicle: vehicle,
        activation: activation,
        serviceIds: {service},
      ),
      throwsStateError,
    );
    final stale = bindingResponse()..['draft_version'] = 6;
    expect(
      () => validateCashierFleetBinding(
        response: stale,
        branch: branch,
        draft: 'ffffffff-ffff-4fff-8fff-ffffffffffff',
        draftVersion: 7,
        oldBindingVersion: 0,
        party: party,
        vehicle: vehicle,
        activation: activation,
        serviceIds: {service},
      ),
      throwsStateError,
    );
  });

  testWidgets('cashier selector applies the reviewed contract quote safely', (
    tester,
  ) async {
    final fake = _FleetGateway();
    fake.failAfterCommitOnce = true;
    Map<String, dynamic>? acceptedQuote;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CashierFleetDraftBinding(
            call: fake.call,
            branch: fake.branch,
            draft: 'ffffffff-ffff-4fff-8fff-ffffffffffff',
            draftVersion: 7,
            serviceIds: {fake.service},
            onContractQuoteReady: (quote) => acceptedQuote = quote,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load contracts'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic fleet').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('QA-100').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bind to cashier ticket'));
    await tester.pumpAndSettle();
    expect(find.textContaining('server did not confirm'), findsOneWidget);
    await tester.tap(find.text('Bind to cashier ticket'));
    await tester.pumpAndSettle();
    expect(fake.binds, 2);
    expect(find.textContaining('frozen'), findsOneWidget);
    expect(acceptedQuote?['kind'], 'cashier_fleet_reviewed_quote_v1');
    expect(acceptedQuote?['total'], 225);
  });
}
