import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/service_quality.dart';

class Gateway implements ServiceQualityGateway {
  final calls = <Map<String, dynamic>>[];
  bool lose = false, passed = false, canOverride = false;
  int version = 0;
  Map<String, dynamic>? savedPolicy, receipt;
  Map<String, dynamic>? overrideReceipt;
  Map<String, dynamic>? quality;
  final serviceId = '123e4567-e89b-42d3-a456-426614174000';
  int serviceVersion = 0;
  Map<String, dynamic>? savedServiceTemplate;
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    calls.add({'name': name, ...params});
    if (name == 'get_service_quality') {
      final response = {
        'order_id': 'qa-order',
        'required': true,
        'can_submit': true,
        'status': 'quality_check',
        'step_tracking_required': true,
        'can_override': canOverride,
        'service_item_id': serviceId,
        'crew': [
          {'id': '123e4567-e89b-42d3-a456-426614174001', 'name': 'QA Worker'},
        ],
        'items': [
          {'id': 'body', 'ar': 'الهيكل نظيف', 'en': 'Body is clean'},
        ],
        'checks': receipt == null
            ? []
            : [
                {
                  'request_id': receipt!['request_id'] ?? 'qa-check',
                  'passed': passed,
                  'note': 'QA inspection',
                  'current_crew': true,
                  'override': overrideReceipt == null
                      ? null
                      : {
                          'actor_name': 'QA manager',
                          'actor_role': 'manager',
                          'reason': overrideReceipt!['p_reason'],
                          'step_ids': overrideReceipt!['p_step_ids'],
                          'created_at': '2026-11-27T09:00:00Z',
                        },
                  'overrideable_step_ids':
                      canOverride && overrideReceipt == null
                      ? ['body']
                      : <String>[],
                  'step_events': [
                    {
                      'item_id': 'body',
                      'worker_id': '123e4567-e89b-42d3-a456-426614174001',
                      'worker_name': 'QA Worker',
                      'recorded_by': '123e4567-e89b-42d3-a456-426614174001',
                      'recorded_at': '2026-11-27T08:00:00Z',
                      'passed': false,
                    },
                  ],
                },
              ],
      };
      quality = response;
      return response;
    }
    if (name == 'submit_service_quality_steps') {
      receipt ??= {
        'request_id': params['p_request'],
        'passed': false,
        'step_count': 1,
      };
      passed = false;
      if (lose) {
        lose = false;
        throw StateError('Reply lost');
      }
      return receipt!;
    }
    if (name == 'override_service_quality_steps') {
      overrideReceipt = Map.of(params);
      return {
        'request_id': params['p_request'],
        'check_request_id': params['p_check'],
        'passed': false,
        'step_ids': params['p_step_ids'],
        'replayed': false,
        'created_at': '2026-11-27T09:00:00Z',
      };
    }
    if (name == 'get_service_quality_policy') {
      return {
        'version': version,
        'enabled': savedPolicy?['p_enabled'] ?? false,
        'items': savedPolicy?['p_items'] ?? [],
        'future_starts_only': true,
      };
    }
    if (name == 'save_service_quality_policy') {
      savedPolicy = Map.of(params);
      version = 1;
      return {'request_id': params['p_request'], 'version': 1};
    }
    if (name == 'get_quality_service_options') {
      return {
        'branch_id': params['p_branch'],
        'services': [
          {
            'service_item_id': serviceId,
            'name': 'غسيل تجريبي',
            'name_en': 'QA wash',
            'version': serviceVersion,
            'enabled': savedServiceTemplate?['p_enabled'] ?? false,
          },
        ],
      };
    }
    if (name == 'get_quality_service_template') {
      return {
        'branch_id': params['p_branch'],
        'service_item_id': params['p_service'],
        'service_name': 'غسيل تجريبي',
        'service_name_en': 'QA wash',
        'version': serviceVersion,
        'enabled': savedServiceTemplate?['p_enabled'] ?? false,
        'items': savedServiceTemplate?['p_items'] ?? [],
        'future_starts_only': true,
      };
    }
    if (name == 'save_quality_service_template') {
      savedServiceTemplate = Map.of(params);
      serviceVersion++;
      return {'request_id': params['p_request'], 'version': serviceVersion};
    }
    throw StateError('Unexpected RPC');
  }
}

Future<void> host(
  WidgetTester tester,
  Widget screen,
  String lang, {
  bool settle = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(lang),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: screen,
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> click(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  for (final lang in ['ar', 'en']) {
    for (final width in [390.0, 1440.0]) {
      testWidgets('quality inspect and exact retry $lang $width', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final g = Gateway()..lose = true;
        await host(
          tester,
          ServiceQualityScreen(order: 'qa-order', gateway: g),
          lang,
        );
        final submit = find.text(
          lang == 'ar' ? 'تسجيل نتيجة الفحص' : 'Record inspection result',
        );
        expect(
          tester
              .widget<FilledButton>(
                find.ancestor(of: submit, matching: find.byType(FilledButton)),
              )
              .onPressed,
          isNull,
        );
        await click(tester, find.byType(ChoiceChip).first);
        final note = find.byType(TextField);
        await tester.enterText(note, 'QA inspection');
        await click(tester, submit);
        final retry = find.text(
          lang == 'ar'
              ? 'إعادة نفس طلب الفحص'
              : 'Retry same inspection request',
        );
        expect(retry, findsOneWidget);
        expect(
          tester.widget<ChoiceChip>(find.byType(ChoiceChip).first).onSelected,
          isNull,
        );
        await click(tester, retry);
        final writes = g.calls
            .where((v) => v['name'] == 'submit_service_quality_steps')
            .toList();
        expect(writes.length, 2);
        expect(writes[0], writes[1]);
        expect(writes[0]['p_answers'], {'body': true});
        expect(writes[0]['p_step_workers'], {
          'body': '123e4567-e89b-42d3-a456-426614174001',
        });
        expect(writes[0]['p_step_workers'], writes[1]['p_step_workers']);
        expect(find.text(lang == 'ar' ? 'ناجح' : 'Passed'), findsWidgets);
        expect(find.textContaining('QA Worker'), findsNWidgets(2));
        expect(find.textContaining('2026-11-27'), findsOneWidget);
        expect(
          g.calls.every((v) => !v['name'].toString().contains('payment')),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      });
      testWidgets('owner quality policy bilingual $lang $width', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final g = Gateway();
        await host(
          tester,
          ServiceQualityPolicyScreen(branch: 'qa-branch', gateway: g),
          lang,
        );
        await click(tester, find.byType(SwitchListTile));
        for (final (index, value) in [
          (0, 'الهيكل نظيف'),
          (1, 'Body is clean'),
          (2, 'Owner enables explicit checklist'),
        ]) {
          final field = find.byType(TextField).at(index);
          await tester.ensureVisible(field);
          await tester.enterText(field, value);
        }
        await click(
          tester,
          find.text(lang == 'ar' ? 'حفظ نسخة جديدة' : 'Save new version'),
        );
        expect(g.savedPolicy!['p_expected_version'], 0);
        expect(g.savedPolicy!['p_enabled'], true);
        expect((g.savedPolicy!['p_items'] as List).single, {
          'id': 'item_1',
          'ar': 'الهيكل نظيف',
          'en': 'Body is clean',
        });
        expect(
          g.calls
              .where((v) => v['name'] == 'save_service_quality_policy')
              .length,
          1,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
  for (final language in ['ar', 'en']) {
    testWidgets(
      'owner explicit recovery of rejected policy version $language',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final g = ConflictGateway();
        await host(
          tester,
          ServiceQualityPolicyScreen(branch: 'qa-branch', gateway: g),
          language,
        );
        final field = find.byType(TextField).at(2);
        await tester.ensureVisible(field);
        await tester.enterText(field, 'Another owner saved a newer version');
        await click(
          tester,
          find.text(language == 'ar' ? 'حفظ نسخة جديدة' : 'Save new version'),
        );
        expect(
          g.calls
              .where((v) => v['name'] == 'save_service_quality_policy')
              .length,
          1,
        );
        await click(
          tester,
          find.text(
            language == 'ar'
                ? 'تجاهل الطلب المرفوض وتحميل النسخة الحالية'
                : 'Discard rejected request and load current version',
          ),
        );
        expect(
          find.text(language == 'ar' ? 'الإصدار: 2' : 'Version: 2'),
          findsOneWidget,
        );
        expect(
          g.calls
              .where((v) => v['name'] == 'save_service_quality_policy')
              .length,
          1,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('quality context cannot display another order', (tester) async {
    final g = Gateway();
    await host(
      tester,
      ServiceQualityScreen(order: 'other-order', gateway: g),
      'ar',
    );
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(g.calls.length, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets('late quality scope result is ignored', (tester) async {
    final slow = SlowGateway();
    await host(
      tester,
      ServiceQualityScreen(order: 'old-order', gateway: slow),
      'en',
      settle: false,
    );
    await host(
      tester,
      ServiceQualityScreen(order: 'qa-order', gateway: Gateway()),
      'en',
    );
    slow.result.complete({
      'order_id': 'old-order',
      'required': true,
      'can_submit': true,
      'items': [
        {'id': 'secret', 'ar': 'قديم خاص', 'en': 'Old private'},
      ],
      'checks': [],
    });
    await tester.pumpAndSettle();
    expect(find.text('Old private'), findsNothing);
    expect(find.text('Body is clean'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('owner service checklist saves an immutable future version', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final g = Gateway();
    await host(
      tester,
      ServiceQualityTemplateManagerScreen(branch: 'qa-branch', gateway: g),
      'en',
    );
    await click(tester, find.byKey(const ValueKey('quality-service-select')));
    await click(tester, find.text('QA wash').last);
    // Wait for the service template read triggered by the selection callback.
    await tester.pumpAndSettle();
    expect(find.text('Current version: 0'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'تحقق من الهيكل');
    await tester.enterText(find.byType(TextField).at(1), 'Check the body');
    final safety = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('quality-safety-step-1')),
    );
    safety.onChanged!(false);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).at(0),
      'تغيير وصف خطوة الفحص',
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('quality-safety-step-1')),
          )
          .value,
      true,
      reason: 'a renamed step returns to safety-critical until the owner reviews it',
    );
    await tester.enterText(
      find.byType(TextField).at(2),
      'Add a service-specific check',
    );
    final toggle = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Require checklist for this service'),
    );
    toggle.onChanged!(true);
    await tester.pumpAndSettle();
    await click(tester, find.text('Save service version'));
    expect(g.savedServiceTemplate, isNotNull);
    expect(g.savedServiceTemplate!['p_branch'], 'qa-branch');
    expect(g.savedServiceTemplate!['p_service'], g.serviceId);
    expect(g.savedServiceTemplate!['p_expected_version'], 0);
    expect(g.savedServiceTemplate!['p_enabled'], true);
    expect(g.savedServiceTemplate!['p_items'], [
      {
        'id': 'step_1',
        'ar': 'تغيير وصف خطوة الفحص',
        'en': 'Check the body',
        'safety_critical': true,
      },
    ]);
    expect(g.serviceVersion, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'authorized manager override requires a reason and keeps failure',
    (tester) async {
      final g = Gateway()
        ..canOverride = true
        ..receipt = {
          'request_id': 'qa-check',
          'passed': false,
          'step_count': 1,
        };
      await host(
        tester,
        ServiceQualityScreen(order: 'qa-order', gateway: g),
        'en',
      );
      expect(find.text('Body is clean'), findsOneWidget);
      expect(find.text('Needs correction'), findsNWidgets(2));
      expect(g.quality?['can_override'], true);
      expect(g.quality?['checks'][0]['current_crew'], true);
      expect(g.quality?['checks'][0]['passed'], false);
      expect(g.quality?['checks'][0]['overrideable_step_ids'], ['body']);
      expect(
        find.text('Request management override for non-safety steps'),
        findsOneWidget,
      );
      await click(
        tester,
        find.byKey(const ValueKey('quality-override-qa-check')),
      );
      expect(find.text('Record override'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('quality-override-reason')),
        'Reviewed with customer and branch manager',
      );
      await tester.pumpAndSettle();
      await click(tester, find.text('Record override'));
      final call = g.calls.lastWhere(
        (entry) => entry['name'] == 'override_service_quality_steps',
      );
      expect(call['name'], 'override_service_quality_steps');
      expect(call['p_order'], 'qa-order');
      expect(call['p_check'], 'qa-check');
      expect(call['p_step_ids'], ['body']);
      expect(call['p_reason'], 'Reviewed with customer and branch manager');
      expect(
        find.text('Override recorded — steps remain failed'),
        findsOneWidget,
      );
      expect(find.text('Needs correction'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );
}

class SlowGateway implements ServiceQualityGateway {
  final result = Completer<Map<String, dynamic>>();
  @override
  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> params) =>
      result.future;
}

class ConflictGateway extends Gateway {
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (name == 'save_service_quality_policy') {
      calls.add({'name': name, ...params});
      version = 2;
      throw const PostgrestException(message: 'Stale policy', code: '40001');
    }
    return super.call(name, params);
  }
}
