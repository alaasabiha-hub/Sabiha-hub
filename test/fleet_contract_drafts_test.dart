import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sabiha_hub/fleet_contract_drafts.dart';

import 'visit_recovery_request_test.dart' as auth;

const party = '11111111-1111-4111-8111-111111111111';
const branch = '22222222-2222-4222-8222-222222222222';
const branchTwo = '22222222-2222-4222-8222-222222222223';
const service = '33333333-3333-4333-8333-333333333333';
const serviceTwo = '33333333-3333-4333-8333-333333333334';
const contract = '44444444-4444-4444-8444-444444444444';

class Store implements FleetContractStore {
  FleetContractReference? value;
  @override
  Future<FleetContractReference?> read() async => value;
  @override
  Future<void> save(FleetContractReference ref) async {
    if (value != null && value!.encode() != ref.encode()) {
      throw StateError('Pending');
    }
    value = ref;
  }

  @override
  Future<void> clear(FleetContractReference ref) async {
    expect(value?.encode(), ref.encode());
    value = null;
  }
}

class Gateway implements FleetContractGateway {
  @override
  bool current = true;
  bool enabled = false;
  final calls = <Map<String, dynamic>>[];
  Map<String, dynamic>? entity;
  final receipts = <String, Map<String, dynamic>>{};
  final activations = <String, Map<String, dynamic>>{};
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> parameters,
  ) async {
    calls.add({'name': name, 'parameters': jsonDecode(jsonEncode(parameters))});
    if (name == 'get_fleet_contract_draft_context') {
      return {
        'module': 'fleet_contract_drafts_v1',
        'party_id': party,
        'company_name': 'QA company',
        'company_active': true,
        'can_manage_drafts': true,
        'draft_only': true,
        'pricing_active': enabled,
        'billing_enabled': false,
        'eta_submission_enabled': false,
        'contract_activation_available': true,
        'currency': 'EGP',
        'branch': {
          'branch_id': branch,
          'name_ar': 'مركز QA',
          'name_en': 'QA centre',
        },
        'branches': [
          {
            'branch_id': branch,
            'name_ar': 'مركز QA',
            'name_en': 'QA centre',
            'services': [
              {
                'service_id': service,
                'name_ar': 'خدمة QA',
                'name_en': 'QA service',
                'catalogue_price_egp': 137.45,
              },
            ],
          },
          {
            'branch_id': branchTwo,
            'name_ar': 'فرع QA الثاني',
            'name_en': 'QA branch two',
            'services': [
              {
                'service_id': serviceTwo,
                'name_ar': 'خدمة الفرع الثاني',
                'name_en': 'Branch two service',
                'catalogue_price_egp': 225,
              },
            ],
          },
        ],
        'services': [
          {
            'service_id': service,
            'name_ar': 'خدمة QA',
            'name_en': 'QA service',
            'catalogue_price_egp': 137.45,
          },
        ],
      };
    }
    if (name == 'list_fleet_contracts') {
      return {
        'items': [if (entity != null) entity],
        'draft_only': true,
        'pricing_active': false,
        'billing_enabled': false,
        'eta_submission_enabled': false,
      };
    }
    if (name == 'save_fleet_contract_draft') {
      final ref = parameters['p_request'] as String;
      if (receipts.containsKey(ref)) return receipts[ref]!;
      final prior = entity;
      final terms = parameters['p_archive'] == true
          ? prior!['terms']
          : {
              ...parameters['p_terms'] as Map,
              'currency': 'EGP',
              'tax_configuration': 'unconfigured',
              'pricing_active': false,
              'services': [
                for (final rate in parameters['p_terms']['services'] as List)
                  {
                    ...rate as Map,
                    'name_ar': 'خدمة QA',
                    'name_en': 'QA service',
                  },
              ],
            };
      entity = {
        'contract_id': contract,
        'party_id': party,
        'branch_id': branch,
        'version': (prior?['version'] as int? ?? 0) + 1,
        'state': parameters['p_archive'] == true ? 'archived' : 'draft',
        'terms': terms,
        'created_at': '2026-11-15T06:00:00Z',
        'last_request': ref,
      };
      return receipts[ref] = {
        'request_id': ref,
        'state': 'succeeded',
        'entity': entity,
        'draft_only': true,
        'pricing_active': false,
        'billing_enabled': false,
      };
    }
    if (name == 'get_fleet_contract_command') {
      return receipts[parameters['p_request']] ??
          {
            'request_id': parameters['p_request'],
            'state': 'absent',
            'definitive_failure': false,
          };
    }
    if (name == 'get_fleet_contract_activation') {
      final id = parameters['p_contract'] as String;
      return activations[id] ??
          {
            'contract_id': id,
            'status': 'not_activated',
            'activation_available': true,
            'billing_enabled': false,
          };
    }
    if (name == 'activate_fleet_contract') {
      final id = parameters['p_contract'] as String;
      final draft = entity!;
      final requestTerms = parameters['p_terms'] as Map;
      final discountRules = (requestTerms['discounts'] as List).cast<Map>();
      final snapshots = [
        for (final service in (draft['terms']['services'] as List).cast<Map>())
          () {
            final discount = discountRules.singleWhere(
              (rule) => rule['service_id'] == service['service_id'],
            );
            final price = service['price_egp'] as num;
            final value = discount['value'] as num;
            final payable = switch (discount['mode']) {
              'none' => price,
              'percent' => (price * (1 - value / 100) * 100).round() / 100,
              'fixed_per_service' => price - value,
              _ => throw StateError('Unexpected discount mode'),
            };
            return {
              ...service,
              'discount_mode': discount['mode'],
              'discount_value': value,
              'payable_egp': payable,
            };
          }(),
      ];
      final activation = {
        'activation_id': '88888888-8888-4888-8888-888888888888',
        'contract_id': id,
        'party_id': party,
        'branch_id': branch,
        'source_version': parameters['p_expected_version'],
        'status': 'active',
        'effective_from': requestTerms['effective_from'],
        'effective_to': requestTerms['effective_to'],
        'billing_cycle': requestTerms['billing_cycle'],
        'billing_interval_days': requestTerms['billing_interval_days'],
        'payment_method': requestTerms['payment_method'],
        'due_days': requestTerms['due_days'],
        'credit_limit_egp': requestTerms['credit_limit_egp'],
        'service_terms': snapshots,
        'terms_frozen': true,
        'invoices_immutable': true,
        'tax_configuration': 'use_branch_policy_at_invoice_time',
        'billing_enabled': false,
      };
      return activations[id] = activation;
    }
    if (name == 'change_fleet_contract_status') {
      final id = parameters['p_activation'] as String;
      final entry = activations.values.singleWhere(
        (value) => value['activation_id'] == id,
      );
      final status = parameters['p_action'] == 'resume'
          ? 'active'
          : parameters['p_action'];
      return activations[entry['contract_id']] = {...entry, 'status': status};
    }
    if (name == 'close_fleet_contract_command') {
      return receipts.putIfAbsent(
        parameters['p_request'] as String,
        () => {
          'request_id': parameters['p_request'],
          'state': 'closed',
          'definitive_failure': true,
          'draft_only': true,
        },
      );
    }
    if (name == 'get_fleet_contract_draft_history') {
      return {
        'contract_id': contract,
        'draft_only': true,
        'items': [
          {
            'version': entity!['version'],
            'request_id': entity!['last_request'],
            'actor_id': party,
            'reason': 'Isolated owner draft test',
            'created_at': '2026-11-15T06:00:00Z',
            'before': null,
            'after': entity,
          },
        ],
      };
    }
    throw StateError('Unexpected endpoint');
  }
}

Future<void> host(
  WidgetTester tester,
  Gateway gateway,
  Store store,
  String language,
) async {
  final client = await auth.client(tester);
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(language),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: FleetContractDraftsScreen(
        client: client,
        partyId: party,
        gateway: gateway,
        store: store,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> click(WidgetTester tester, String text) async {
  final node = find.text(text);
  await tester.ensureVisible(node);
  await tester.pumpAndSettle();
  await tester.tap(node);
  await tester.pumpAndSettle();
}

Future<void> fill(WidgetTester tester, String label, String value) async {
  final node = find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );
  await tester.ensureVisible(node);
  await tester.enterText(node, value);
  await tester.pump();
}

Future<void> selectContractBranch(WidgetTester tester, String label) async {
  final branch = find.byKey(const ValueKey('fleet-contract-branch-dropdown'));
  await tester.ensureVisible(branch);
  await tester.tap(branch);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> selectDropdownOption(
  WidgetTester tester,
  String key,
  String option,
) async {
  final dropdown = find.byKey(ValueKey(key));
  await tester.ensureVisible(dropdown);
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

void main() {
  for (final language in ['ar', 'en']) {
    for (final width in [390.0, 1440.0]) {
      testWidgets(
        'company draft create preview history archive $language $width',
        (tester) async {
          tester.view.physicalSize = Size(width, 1100);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final gateway = Gateway(), store = Store();
          final ar = language == 'ar';
          String t(String a, String e) => ar ? a : e;
          await host(tester, gateway, store, language);
          expect(
            Directionality.of(
              tester.element(find.byType(FleetContractDraftsScreen)),
            ),
            ar ? TextDirection.rtl : TextDirection.ltr,
          );
          await click(tester, t('إضافة مسودة عقد', 'Add contract draft'));
          await selectContractBranch(tester, t('مركز QA', 'QA centre'));
          await selectDropdownOption(
            tester,
            'fleet-contract-cycle-dropdown',
            t('أسبوعي', 'Weekly'),
          );
          await selectDropdownOption(
            tester,
            'fleet-contract-method-dropdown',
            t('نقدي', 'Cash'),
          );
          await fill(
            tester,
            t('اسم العقد بالعربية', 'Contract name in Arabic'),
            'عقد QA',
          );
          await fill(
            tester,
            t('اسم العقد بالإنجليزية', 'Contract name in English'),
            'QA contract',
          );
          final dropdown = find.byType(DropdownButtonFormField<String>).last;
          await tester.ensureVisible(dropdown);
          await tester.tap(dropdown);
          await tester.pumpAndSettle();
          await tester.tap(find.text(t('خدمة QA', 'QA service')).last);
          await tester.pumpAndSettle();
          await fill(
            tester,
            t('سعر الخدمة المتفق عليه EGP', 'Agreed service price (EGP)'),
            ar ? '١١٠٫٢٥' : '110.25',
          );
          await fill(
            tester,
            t(
              'سبب الإجراء (١٠ أحرف على الأقل)',
              'Action reason (at least 10 characters)',
            ),
            'Isolated owner draft test',
          );
          await click(tester, t('معاينة المسودة', 'Preview draft'));
          expect(
            gateway.calls.where(
              (c) => c['name'] == 'save_fleet_contract_draft',
            ),
            isEmpty,
          );
          await click(tester, t('حفظ المسودة فقط', 'Save draft only'));
          final saved =
              gateway.calls.singleWhere(
                    (c) => c['name'] == 'save_fleet_contract_draft',
                  )['parameters']
                  as Map;
          expect(saved['p_terms']['services'][0]['price_egp'], 110.25);
          expect(store.value!.request, saved['p_request']);
          expect(saved['p_terms'].containsKey('tax_rate'), isFalse);
          await click(
            tester,
            t('راجعت النتيجة النهائية', 'I reviewed the definitive outcome'),
          );
          expect(store.value, isNull);
          await click(tester, t('سجل التعديلات', 'Revision history'));
          expect(
            gateway.calls.last['name'],
            'get_fleet_contract_draft_history',
          );
          await click(tester, t('العودة للمسودات', 'Back to drafts'));
          await click(tester, t('أرشفة المسودة', 'Archive draft'));
          await fill(
            tester,
            t(
              'سبب الإجراء (١٠ أحرف على الأقل)',
              'Action reason (at least 10 characters)',
            ),
            'Archive only isolated draft',
          );
          await click(tester, t('معاينة المسودة', 'Preview draft'));
          await click(tester, t('حفظ المسودة فقط', 'Save draft only'));
          expect(gateway.entity!['state'], 'archived');
          expect(gateway.entity!['version'], 2);
          await click(
            tester,
            t('راجعت النتيجة النهائية', 'I reviewed the definitive outcome'),
          );
          expect(
            gateway.calls
                .where((c) => c['name'] == 'save_fleet_contract_draft')
                .length,
            2,
          );
          expect(
            gateway.calls.every(
              (c) => !c['name'].toString().contains('invoice'),
            ),
            isTrue,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets('unknown persisted command must be fenced before a fresh draft', (
    tester,
  ) async {
    final gateway = Gateway(),
        store = Store()
          ..value = FleetContractReference(
            '55555555-5555-4555-8555-555555555555',
            List.filled(64, 'a').join(),
          );
    await host(tester, gateway, store, 'en');
    expect(find.text('Add contract draft'), findsNothing);
    expect(store.value, isNotNull);
    await click(tester, 'Safely close unresolved request');
    expect(store.value, isNotNull);
    await click(tester, 'I reviewed the definitive outcome');
    expect(store.value, isNull);
    expect(find.text('Add contract draft'), findsOneWidget);
    expect(
      gateway.calls.where((c) => c['name'] == 'save_fleet_contract_draft'),
      isEmpty,
    );
  });
  testWidgets('new contract requires explicit billing and payment choices', (
    tester,
  ) async {
    final gateway = Gateway(), store = Store();
    await host(tester, gateway, store, 'en');
    await click(tester, 'Add contract draft');
    await click(tester, 'Preview draft');
    expect(find.text('Choose a billing cycle'), findsOneWidget);
    expect(find.text('Choose a payment method'), findsOneWidget);
    expect(
      gateway.calls.where(
        (call) => call['name'] == 'save_fleet_contract_draft',
      ),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'draft branch selection scopes the service catalogue and payload',
    (tester) async {
      final gateway = Gateway(), store = Store();
      await host(tester, gateway, store, 'en');
      await click(tester, 'Add contract draft');
      await selectContractBranch(tester, 'QA branch two');
      await selectDropdownOption(
        tester,
        'fleet-contract-cycle-dropdown',
        'Weekly',
      );
      await selectDropdownOption(
        tester,
        'fleet-contract-method-dropdown',
        'Cash',
      );
      await fill(tester, 'Contract name in Arabic', 'عقد الفرع الثاني');
      await fill(tester, 'Contract name in English', 'Branch two contract');
      final services = find.byType(DropdownButtonFormField<String>).last;
      await tester.ensureVisible(services);
      await tester.tap(services);
      await tester.pumpAndSettle();
      expect(find.text('Branch two service'), findsWidgets);
      expect(find.text('QA service'), findsNothing);
      await tester.tap(find.text('Branch two service').last);
      await tester.pumpAndSettle();
      await fill(tester, 'Agreed service price (EGP)', '225');
      await fill(
        tester,
        'Action reason (at least 10 characters)',
        'Branch two isolated agreement',
      );
      await click(tester, 'Preview draft');
      await click(tester, 'Save draft only');
      final parameters =
          gateway.calls.singleWhere(
                (call) => call['name'] == 'save_fleet_contract_draft',
              )['parameters']
              as Map;
      expect(parameters['p_branch'], branchTwo);
      expect(parameters['p_terms']['services'][0]['service_id'], serviceTwo);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('unexpected active pricing fails closed', (tester) async {
    final gateway = Gateway()..enabled = true;
    await host(tester, gateway, Store(), 'ar');
    expect(find.text('إضافة مسودة عقد'), findsNothing);
    expect(gateway.calls.length, 1);
  });
  testWidgets(
    'owner activates explicit immutable company terms without enabling billing or tax',
    (tester) async {
      final gateway = Gateway(), store = Store();
      await host(tester, gateway, store, 'en');
      await click(tester, 'Add contract draft');
      await selectContractBranch(tester, 'QA centre');
      await selectDropdownOption(
        tester,
        'fleet-contract-cycle-dropdown',
        'Per visit',
      );
      await selectDropdownOption(
        tester,
        'fleet-contract-method-dropdown',
        'Cash',
      );
      await fill(tester, 'Contract name in Arabic', 'عقد أسطول QA');
      await fill(tester, 'Contract name in English', 'QA fleet contract');
      final serviceDropdown = find.byType(DropdownButtonFormField<String>).last;
      await tester.ensureVisible(serviceDropdown);
      await tester.tap(serviceDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('QA service').last);
      await tester.pumpAndSettle();
      await fill(tester, 'Agreed service price (EGP)', '250');
      await fill(
        tester,
        'Action reason (at least 10 characters)',
        'Prepare active terms test',
      );
      await click(tester, 'Preview draft');
      await click(tester, 'Save draft only');
      await click(tester, 'I reviewed the definitive outcome');
      await click(tester, 'Approve commercial terms');
      final today = DateTime.now();
      final day =
          '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
      await fill(tester, 'Effective date YYYY-MM-DD', day);
      var dropdowns = find.byType(DropdownButtonFormField<String>);
      await tester.ensureVisible(dropdowns.at(0));
      await tester.tap(dropdowns.at(0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom day interval').last);
      await tester.pumpAndSettle();
      await fill(tester, 'Custom interval in days 1–365', '17');
      dropdowns = find.byType(DropdownButtonFormField<String>);
      await tester.ensureVisible(dropdowns.at(1));
      await tester.tap(dropdowns.at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Credit — no receivable created').last);
      await tester.pumpAndSettle();
      await fill(tester, 'Due days 1–365', '30');
      await fill(tester, 'Credit limit in EGP', '50000');
      dropdowns = find.byType(DropdownButtonFormField<String>);
      await tester.ensureVisible(dropdowns.last);
      await tester.tap(dropdowns.last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Percentage').last);
      await tester.pumpAndSettle();
      await fill(tester, 'Discount percent up to 100%', '10');
      await fill(
        tester,
        'Reason for approval (at least 10 characters)',
        'Approved synthetic fleet conditions',
      );
      await click(tester, 'Review terms');
      expect(find.textContaining('50000'), findsWidgets);
      await click(tester, 'Confirm terms');
      final call = gateway.calls.singleWhere(
        (c) => c['name'] == 'activate_fleet_contract',
      );
      final parameters = call['parameters'] as Map;
      expect(parameters['p_terms']['billing_cycle'], 'custom_days');
      expect(parameters['p_terms']['billing_interval_days'], 17);
      expect(parameters['p_terms']['payment_method'], 'credit');
      expect(parameters['p_terms']['due_days'], 30);
      expect(parameters['p_terms']['credit_limit_egp'], 50000);
      expect(parameters['p_terms']['discounts'][0]['mode'], 'percent');
      expect(parameters['p_terms'].containsKey('vat_rate'), isFalse);
      expect(gateway.activations[contract]!['billing_enabled'], isFalse);
      expect(
        find.text('Commercial terms: Active · Credit limit: EGP 50000.00'),
        findsOneWidget,
      );
      expect(find.textContaining('QA centre'), findsWidgets);
      expect(find.textContaining('Agreed payable: EGP 225.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'reference storage retains only UUID and hash and rejects overwrite',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final client = await auth.client(tester);
      await tester.runAsync(() async {
        final store = SharedFleetContractStore(client, party),
            ref = FleetContractReference(
              '66666666-6666-4666-8666-666666666666',
              List.filled(64, 'b').join(),
            );
        await store.save(ref);
        expect((await store.read())!.encode(), ref.encode());
        final prefs = await SharedPreferences.getInstance();
        final keys = prefs.getKeys().where(
          (k) => k.startsWith('fleet_contract_reference/'),
        );
        expect(keys.length, 1);
        expect(jsonDecode(prefs.getString(keys.single)!), [
          ref.request,
          ref.fingerprint,
        ]);
        final other = FleetContractReference(
          '77777777-7777-4777-8777-777777777777',
          List.filled(64, 'c').join(),
        );
        await expectLater(store.save(other), throwsStateError);
        await expectLater(store.clear(other), throwsStateError);
        await store.clear(ref);
        expect(await store.read(), isNull);
      });
    },
  );
}
