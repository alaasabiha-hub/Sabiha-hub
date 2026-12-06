import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sabiha_hub/customer_care.dart';

void main() {
  test('assignment names are loaded through the branch-scoped RPC', () async {
    final requests = <http.Request>[];
    final client = SupabaseClient(
      'http://localhost:54321',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      accessToken: () async => 'test-access-token',
      httpClient: MockClient((request) async {
        requests.add(request);
        expect(request.method, 'POST');
        expect(request.url.path, '/rest/v1/rpc/customer_care_assignment_staff');
        expect(request.body, contains('branch-a'));
        return http.Response(
          '[{"user_id":"staff-a","full_name":"Branch A technician"}]',
          200,
          request: request,
          headers: {'Content-Type': 'application/json'},
        );
      }),
    );
    try {
      final rows = await loadCustomerCareAssignmentStaff(client, 'branch-a');
      expect(requests, hasLength(1));
      expect(rows, [
        {'user_id': 'staff-a', 'full_name': 'Branch A technician'},
      ]);
    } finally {
      await client.dispose();
    }
  });

  test(
    'attachment types and size limits reject executable or empty content',
    () {
      expect(safeImageMime(Uint8List(0)), isNull);
      expect(safeImageMime(Uint8List.fromList('<script>'.codeUnits)), isNull);
      expect(
        safeImageMime(Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10])),
        'image/png',
      );
      expect(safeImageMime(Uint8List.fromList([255, 216, 255])), 'image/jpeg');
      expect(
        safeImageMime(Uint8List.fromList([255, 216, 255]), maxBytes: 2),
        isNull,
      );
    },
  );
  test(
    'complaint lifecycle requires review and leaves terminal state closed',
    () {
      expect(complaintNext('new'), ['under_review']);
      expect(complaintNext('in_progress'), ['resolved']);
      expect(complaintNext('closed'), isEmpty);
    },
  );
  test(
    'warranty review lifecycle records an explicit decision before closure',
    () {
      expect(warrantyNext('submitted'), ['under_review']);
      expect(warrantyNext('under_review'), [
        'awaiting_customer',
        'approved',
        'declined',
      ]);
      expect(warrantyNext('awaiting_customer'), [
        'under_review',
        'approved',
        'declined',
      ]);
      expect(warrantyNext('approved'), ['resolved']);
      expect(warrantyNext('closed'), isEmpty);
      expect(warrantyLabels['declined'], 'غير مشمول');
    },
  );

  test('case actions are hidden outside the server-supported staff scope', () {
    final complaint = <String, dynamic>{
      'case_kind': 'complaint',
      'assigned_to': 'worker-a',
    };
    final warranty = <String, dynamic>{
      'case_kind': 'warranty',
      'assigned_to': 'worker-a',
    };
    expect(
      canManageCustomerCareCase(
        role: 'owner',
        actorId: 'owner',
        caseRow: warranty,
      ),
      isTrue,
    );
    expect(
      canManageCustomerCareCase(
        role: 'manager',
        actorId: 'manager',
        caseRow: complaint,
      ),
      isTrue,
    );
    expect(
      canManageCustomerCareCase(
        role: 'employee',
        actorId: 'worker-a',
        caseRow: complaint,
      ),
      isTrue,
    );
    expect(
      canManageCustomerCareCase(
        role: 'employee',
        actorId: 'worker-b',
        caseRow: complaint,
      ),
      isFalse,
    );
    expect(
      canManageCustomerCareCase(
        role: 'employee',
        actorId: 'worker-a',
        caseRow: warranty,
      ),
      isFalse,
    );
    expect(
      canManageCustomerCareCase(
        role: 'cashier',
        actorId: 'cashier',
        caseRow: complaint,
      ),
      isFalse,
    );
    expect(
      canManageCustomerCareCase(role: null, actorId: null, caseRow: complaint),
      isFalse,
    );
  });
}
