import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabiha_hub/owner_resource_maintenance.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets(
    'owner can create a branch-local maintenance block and see it listed',
    (tester) async {
      var blocks = <Map<String, dynamic>>[];
      Map<String, dynamic>? createPayload;
      final client = SupabaseClient(
        'http://localhost:54321',
        'test',
        accessToken: () async => 'test',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith(
            'get_service_resource_maintenance_context',
          )) {
            return http.Response(
              jsonEncode({
                'branch_id': 'branch-a',
                'time_zone': 'Africa/Cairo',
                'local_now': '2030-01-15T23:50:00',
                'blocks': blocks,
              }),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path.endsWith(
            'create_service_resource_maintenance',
          )) {
            createPayload = jsonDecode(request.body) as Map<String, dynamic>;
            blocks = [
              {
                'block_id': 'block-1',
                'resource_key': createPayload!['p_resource'],
                'local_start': createPayload!['p_local_start'],
                'local_end': createPayload!['p_local_end'],
                'reason': createPayload!['p_reason'],
                'cancelled_at': null,
              },
            ];
            return http.Response(
              jsonEncode('block-1'),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          fail('Unexpected request: ${request.url}');
        }),
      );
      await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: SingleChildScrollView(
              child: OwnerResourceMaintenancePanel(
                client: client,
                branchId: 'branch-a',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'فحص المضخة');
      await tester.tap(find.text('حجز فترة صيانة'));
      await tester.pumpAndSettle();
      expect(createPayload?['p_branch'], 'branch-a');
      expect(createPayload?['p_resource'], 'wash');
      expect(
        createPayload?['p_local_start'],
        matches(RegExp(r'^\d{4}-\d{2}-\d{2} 08:00:00$')),
      );
      expect(createPayload?['p_reason'], 'فحص المضخة');
      expect(find.textContaining('فحص المضخة'), findsOneWidget);
      expect(find.text('صيانة موارد الفرع'), findsOneWidget);
      expect(find.text('تاريخ البداية'), findsOneWidget);
      expect(find.text('تاريخ النهاية'), findsOneWidget);
      expect(
        find.text('كل الأوقات حسب توقيت الفرع: Africa/Cairo'),
        findsOneWidget,
      );
      expect(find.text('2030-01-16'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await client.dispose();
    },
  );
}
