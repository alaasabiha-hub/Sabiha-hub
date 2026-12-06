import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/notification_campaign_media.dart';
import 'package:sabiha_hub/owner_notifications.dart';

class CampaignGateway implements OwnerCampaignGateway {
  @override
  String? get actorId => 'qa-owner';
  final inserted = <Map<String, dynamic>>[];
  final updated = <Map<String, dynamic>>[];
  DateTime localNow = DateTime(2030, 4, 5, 10, 15);
  final clockRequests = <String?>[];
  final previewRequests = <Map<String, dynamic>>[];
  Map<String, dynamic> previewResponse = {
    'consented_customer_count': 7,
    'segment_customer_count': 4,
    'scope': 'aggregate_only',
    'delivery_confirmed': false,
    'channels': 'current_customer_consent',
  };
  Completer<Map<String, dynamic>>? pendingPreview;
  final retryRequests = <Map<String, String>>[];
  final createAttemptIds = <String>[];
  bool loseInsertAcknowledgement = false;
  bool failRetry = false;
  final campaigns = <Map<String, dynamic>>[];
  final runs = <Map<String, dynamic>>[];
  final coupons = <Map<String, dynamic>>[
    {
      'coupon_id': '33333333-3333-4333-8333-333333333333',
      'code': 'SAVEQA',
      'title': 'QA coupon',
      'branch_id': '22222222-2222-4222-8222-222222222222',
      'is_active': true,
    },
  ];
  final offers = <Map<String, dynamic>>[
    {
      'offer_id': '11111111-1111-4111-8111-111111111111',
      'name': 'QA offer',
      'offer_type': 'percentage_discount',
      'branch_id': '22222222-2222-4222-8222-222222222222',
      'is_active': true,
      'is_public': true,
    },
    {
      'offer_id': '11111111-1111-4111-8111-111111111112',
      'name': 'Second branch offer',
      'offer_type': 'percentage_discount',
      'branch_id': '22222222-2222-4222-8222-222222222223',
      'is_active': true,
      'is_public': true,
    },
  ];
  final branches = <Map<String, dynamic>>[
    {
      'branch_id': '22222222-2222-4222-8222-222222222222',
      'name_ar': 'فرع الاختبار',
      'name_en': 'QA branch',
      'is_default': true,
      'time_zone': 'Africa/Cairo',
    },
    {
      'branch_id': '22222222-2222-4222-8222-222222222223',
      'name_ar': 'الفرع الثاني',
      'name_en': 'Second branch',
      'is_default': false,
      'time_zone': 'Africa/Cairo',
    },
  ];
  @override
  Future<List<Map<String, dynamic>>> listCampaigns() async => campaigns;
  @override
  Future<List<Map<String, dynamic>>> listOffers() async => offers;
  @override
  Future<List<Map<String, dynamic>>> listCoupons() async => coupons;
  @override
  Future<List<Map<String, dynamic>>> listBranches() async => branches;
  @override
  Future<Map<String, dynamic>> scheduleClock({
    String? branchId,
    String? scheduledAt,
  }) async {
    clockRequests.add(branchId);
    return {
      'branch_id': branchId,
      'time_zone': 'Africa/Cairo',
      'local_now':
          '${localNow.year.toString().padLeft(4, '0')}-${localNow.month.toString().padLeft(2, '0')}-${localNow.day.toString().padLeft(2, '0')} ${localNow.hour.toString().padLeft(2, '0')}:${localNow.minute.toString().padLeft(2, '0')}:00',
    };
  }

  @override
  Future<Map<String, dynamic>> previewAudience(
    Map<String, dynamic> segment,
  ) async {
    previewRequests.add(Map<String, dynamic>.from(segment));
    if (pendingPreview != null) return pendingPreview!.future;
    return previewResponse;
  }

  @override
  Future<List<Map<String, dynamic>>> listRuns(String campaignId) async => runs;
  @override
  Future<String> uploadImage(NotificationCampaignImage image) async =>
      'https://qa.example/campaign-image.${image.extension}';
  @override
  Future<void> insertCampaign(Map<String, dynamic> row) async {
    final id = row['campaign_id'] as String;
    createAttemptIds.add(id);
    final existing = campaigns.where((value) => value['campaign_id'] == id);
    if (existing.isEmpty) {
      final saved = Map<String, dynamic>.from(row);
      campaigns.add(saved);
      inserted.add(saved);
    } else {
      final prior = existing.single;
      if (prior['title'] != row['title'] ||
          prior['body'] != row['body'] ||
          prior['scheduled_local'] != row['scheduled_local']) {
        throw StateError('A campaign retry cannot change saved content.');
      }
    }
    if (loseInsertAcknowledgement) {
      loseInsertAcknowledgement = false;
      throw TimeoutException('Simulated lost campaign save response');
    }
  }

  @override
  Future<void> updateCampaign(
    String campaignId,
    Map<String, dynamic> row,
  ) async => updated.add({'campaign_id': campaignId, ...row});

  @override
  Future<Map<String, dynamic>> retryFailedCampaign(
    String campaignId,
    String scheduledLocal,
  ) async {
    retryRequests.add({
      'campaign_id': campaignId,
      'scheduled_local': scheduledLocal,
    });
    if (failRetry) throw StateError('Retry not eligible');
    final row = campaigns.firstWhere(
      (value) => value['campaign_id'] == campaignId,
    );
    row['status'] = 'scheduled';
    row['scheduled_local'] = scheduledLocal;
    return {
      'campaign_id': campaignId,
      'status': 'scheduled',
      'scheduled_local': scheduledLocal,
    };
  }
}

void main() {
  testWidgets(
    'uncertain campaign create reuses one id and blocks edited retries',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = CampaignGateway()..loseInsertAcknowledgement = true;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: OwnerNotificationsScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), 'Retry-safe title');
      await tester.enterText(find.byType(TextField).at(1), 'Retry-safe body');
      final schedule = find.byKey(const ValueKey('campaign-schedule'));
      await tester.scrollUntilVisible(
        schedule,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(schedule);
      await tester.pumpAndSettle();
      expect(gateway.inserted, hasLength(1));
      expect(gateway.createAttemptIds, hasLength(1));
      expect(find.textContaining('Save was not confirmed'), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(0), 'Edited title');
      await tester.tap(schedule);
      await tester.pumpAndSettle();
      expect(gateway.createAttemptIds, hasLength(1));
      expect(
        find.textContaining('previous save is unconfirmed'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField).at(0), 'Retry-safe title');
      await tester.tap(schedule);
      await tester.pumpAndSettle();
      expect(gateway.createAttemptIds, hasLength(2));
      expect(gateway.createAttemptIds.first, gateway.createAttemptIds.last);
      expect(gateway.inserted, hasLength(1));
      expect(gateway.campaigns, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Campaign audience preview is aggregate and never dispatches', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('campaign-audience-preview')),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('campaign-audience-preview')));
    await tester.pumpAndSettle();
    expect(gateway.previewRequests, [
      {'type': 'all'},
    ]);
    expect(
      find.byKey(const ValueKey('campaign-audience-preview-result')),
      findsOneWidget,
    );
    expect(find.textContaining('4 of 7'), findsOneWidget);
    expect(gateway.inserted, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Campaign preview fails closed on fractional audience counts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway()
      ..previewResponse = {
        'consented_customer_count': 7,
        'segment_customer_count': 3.5,
        'scope': 'aggregate_only',
        'delivery_confirmed': false,
        'channels': 'current_customer_consent',
      };
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('campaign-audience-preview')),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('campaign-audience-preview')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('campaign-audience-preview-result')),
      findsNothing,
    );
    expect(find.textContaining('Audience preview failed'), findsOneWidget);
    expect(gateway.inserted, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Campaign preview drops a response after audience is edited', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway()
      ..pendingPreview = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    final preview = find.byKey(const ValueKey('campaign-audience-preview'));
    await tester.scrollUntilVisible(
      preview,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(preview);
    await tester.pump();

    final segment = find.byKey(const ValueKey('campaign-audience-segment'));
    await tester.ensureVisible(segment);
    await tester.tap(segment);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('New customers').last);
    await tester.pump(const Duration(milliseconds: 500));

    gateway.pendingPreview!.complete(gateway.previewResponse);
    await tester.pumpAndSettle();
    expect(gateway.previewRequests, [
      {'type': 'all'},
    ]);
    expect(
      find.byKey(const ValueKey('campaign-audience-preview-result')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Campaign history shows safe coupon attribution limits', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway()
      ..campaigns.add({
        'campaign_id': 'campaign-qa',
        'title': 'QA campaign',
        'body': 'Local only',
        'target_segment': {'type': 'all'},
        'recurrence': 'once',
        'scheduled_at': '2030-04-05T12:00:00Z',
        'status': 'sent',
      })
      ..runs.add({
        'run_id': 'run-qa',
        'scheduled_for': '2030-04-05T12:00:00Z',
        'status': 'sent',
        'recipient_count': 10,
        'accepted_count': 8,
        'failed_count': 2,
        'in_app_count': 10,
        'delivery_attempt_count': 5,
        'transient_failure_attempts': 1,
        'uncertain_failure_attempts': 1,
        'unregistered_device_failures': 1,
        'other_failure_attempts': 1,
        'opened_count': 3,
        'open_rate_percent': 30.0,
        'coupon_redemption_order_count': 2,
        'coupon_discount_amount': 25.0,
      });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('QA campaign').last);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('campaign-attribution-limitation')),
      findsOneWidget,
    );
    expect(find.textContaining('In-app opens: 3 (30.0%)'), findsOneWidget);
    expect(
      find.textContaining(
        'Failed device attempt outcomes: transient 1 · uncertain 1 · unregistered 1 · other 1',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Post-send coupon orders: 2 (25.0 EGP)'),
      findsOneWidget,
    );
    expect(
      find.textContaining('does not prove campaign causation or payment'),
      findsOneWidget,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('QA campaign').last);
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'نتائج محاولات الأجهزة الفاشلة: مؤقتة 1 · غير مؤكدة 1 · رموز منتهية 1 · أخرى 1',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Campaign links coupon only to the selected branch audience', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).at(0),
      'Branch coupon campaign',
    );
    await tester.enterText(find.byType(TextField).at(1), 'Coupon notice');
    await tester.tap(find.byKey(const ValueKey('campaign-audience-segment')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Customers of one branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('campaign-branch-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('QA branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('campaign-coupon-attribution')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SAVEQA · QA coupon').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('campaign-schedule')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('campaign-schedule')));
    await tester.pumpAndSettle();
    expect(gateway.inserted, hasLength(1));
    expect(
      gateway.inserted.single['coupon_id'],
      '33333333-3333-4333-8333-333333333333',
    );
    expect(gateway.inserted.single['target_segment'], {
      'type': 'branch',
      'branch_id': '22222222-2222-4222-8222-222222222222',
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('Branch campaign offer choices are limited to that branch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('campaign-audience-segment')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Customers of one branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('campaign-branch-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('campaign-linked-offer')));
    await tester.pumpAndSettle();
    expect(
      find.text('Second branch offer · percentage_discount'),
      findsOneWidget,
    );
    expect(find.text('QA offer · percentage_discount'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final language in ['ar', 'en']) {
    for (final width in [390.0, 1440.0]) {
      testWidgets('Owner campaign authoring $language $width', (tester) async {
        tester.view.physicalSize = Size(width, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final gateway = CampaignGateway();
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: OwnerNotificationsScreen(gateway: gateway),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          Directionality.of(
            tester.element(find.byType(OwnerNotificationsScreen)),
          ),
          language == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        );
        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), 'عرض جديد');
        await tester.enterText(fields.at(1), 'تفاصيل العرض');
        await tester.tap(find.byType(DropdownButtonFormField<String?>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('QA offer · percentage_discount').last);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('campaign-schedule')),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byKey(const ValueKey('campaign-schedule')));
        await tester.pumpAndSettle();
        expect(gateway.inserted, hasLength(1));
        expect(gateway.inserted.single['status'], 'scheduled');
        expect(gateway.inserted.single['target_segment'], {'type': 'all'});
        expect(gateway.inserted.single['created_by'], isNotNull);
        expect(gateway.inserted.single['scheduled_at'], isNotNull);
        expect(
          gateway.inserted.single['scheduled_local'],
          '2030-04-05T11:15:00',
        );
        expect(
          gateway.inserted.single.containsKey('time_zone'),
          isFalse,
          reason: 'The trigger resolves branch timezone; client must not hardcode it.',
        );
        expect(
          gateway.inserted.single['offer_id'],
          '11111111-1111-4111-8111-111111111111',
        );
        expect(
          find.textContaining(
            language == 'ar'
                ? 'الإرسال الفوري غير متاح'
                : 'Immediate dispatch is unavailable',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Invalid campaign deep links are rejected before saving', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Offer');
    await tester.enterText(fields.at(1), 'Message');
    await tester.enterText(fields.at(5), '/admin');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('campaign-save-draft')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('campaign-save-draft')));
    await tester.pumpAndSettle();
    expect(gateway.inserted, isEmpty);
    expect(find.textContaining('must open offers or booking'), findsOneWidget);
  });

  testWidgets('An unpublished offer cannot be scheduled', (tester) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway();
    gateway.offers.first['is_public'] = false;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Offer');
    await tester.enterText(fields.at(1), 'Message');
    await tester.tap(find.byType(DropdownButtonFormField<String?>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('QA offer').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('campaign-schedule')));
    await tester.pumpAndSettle();
    expect(gateway.inserted, isEmpty);
    expect(find.textContaining('inactive or unpublished'), findsOneWidget);
  });

  testWidgets('Branch campaign requires and saves an active branch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'إشعار الفرع');
    await tester.enterText(fields.at(1), 'نص تجريبي');
    final dropdowns = find.byType(DropdownButtonFormField<String>);
    await tester.tap(dropdowns.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('عملاء فرع محدد').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('campaign-branch-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('فرع الاختبار').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('campaign-save-draft')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('campaign-save-draft')));
    await tester.pumpAndSettle();
    expect(gateway.inserted.single['target_segment'], {
      'type': 'branch',
      'branch_id': '22222222-2222-4222-8222-222222222222',
    });
    expect(gateway.inserted.single['scheduled_local'], '2030-04-05T11:15:00');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Immediate campaign dispatch is unavailable', (tester) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Immediate QA campaign');
    await tester.enterText(fields.at(1), 'Queued only');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('campaign-send-now')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    final immediateButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey('campaign-send-now')),
    );
    expect(immediateButton.onPressed, isNull);
    expect(find.text('Immediate sending disabled'), findsOneWidget);
    expect(gateway.inserted, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Failed campaign can only be scheduled for a safe future retry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = CampaignGateway()
      ..campaigns.add({
        'campaign_id': 'failed-campaign',
        'title': 'Transient failure',
        'body': 'Local test only',
        'target_segment': {'type': 'all'},
        'recurrence': 'once',
        'scheduled_at': '2030-04-05T08:00:00Z',
        'scheduled_local': '2030-04-05T10:00:00',
        'status': 'failed',
      });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: OwnerNotificationsScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transient failure'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('campaign-retry-failed')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('campaign-retry-failed')));
    await tester.pumpAndSettle();
    expect(gateway.retryRequests, [
      {
        'campaign_id': 'failed-campaign',
        'scheduled_local': '2030-04-05T11:15:00',
      },
    ]);
    expect(gateway.campaigns.single['status'], 'scheduled');
    expect(gateway.inserted, isEmpty);
    expect(gateway.updated, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
