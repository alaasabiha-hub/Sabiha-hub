import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:sabiha_hub/branch_booking_clock.dart';
import 'package:sabiha_hub/customer_booking_changes.dart';

class MemoryBookingChangeStore implements CustomerBookingChangeStore {
  final values = <String, Map<String, dynamic>>{};
  final writes = <Map<String, dynamic>>[];
  final clears = <String>[];
  String key(String actor, String booking) => '$actor/$booking';

  @override
  Future<Map<String, dynamic>?> read(String actor, String booking) async =>
      values[key(actor, booking)] == null
      ? null
      : Map.of(values[key(actor, booking)]!);

  @override
  Future<void> save(
    String actor,
    String booking,
    Map<String, dynamic> payload,
  ) async {
    writes.add(Map.of(payload));
    final k = key(actor, booking);
    final old = values[k];
    if (old != null && old.toString() != payload.toString()) {
      throw StateError('another attempt is pending');
    }
    values[k] = Map.of(payload);
  }

  @override
  Future<void> clear(
    String actor,
    String booking,
    String expectedRequest,
  ) async {
    final k = key(actor, booking);
    if (values[k]?['p_request'] != expectedRequest) {
      throw StateError('request changed');
    }
    clears.add(expectedRequest);
    values.remove(k);
  }
}

class MemoryBookingChangeGateway implements CustomerBookingChangeGateway {
  @override
  String? actor = '11111111-1111-4111-8111-111111111111';
  final calls = <Map<String, dynamic>>[];
  Object? failure;
  @override
  Stream<AuthState> get authChanges => const Stream<AuthState>.empty();

  @override
  Future<Map<String, dynamic>> change(Map<String, dynamic> payload) async {
    calls.add(Map.of(payload));
    if (failure != null) throw failure!;
    return {
      'booking_id': payload['p_booking'],
      'status': payload['p_action'] == 'cancel' ? 'cancelled' : 'pending',
      'booking_date': payload['p_date'],
      'booking_time': payload['p_time'] == null
          ? null
          : '${payload['p_time']}:00',
    };
  }
}

void main() {
  test('only pending bookings expose customer changes', () {
    expect(customerBookingChangeVisible({'status': 'pending'}), isTrue);
    for (final status in [
      'confirmed',
      'in_progress',
      'completed',
      'cancelled',
      'no_show',
    ]) {
      expect(customerBookingChangeVisible({'status': status}), isFalse);
    }
  });
  test('request IDs are valid UUID v4 and distinct', () {
    final a = newBookingChangeRequest();
    final b = newBookingChangeRequest();
    expect(
      a,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
    expect(a, isNot(b));
  });
  test(
    'uncertain booking change survives restart and exact retry only',
    () async {
      final store = MemoryBookingChangeStore();
      final gateway = MemoryBookingChangeGateway()
        ..failure = StateError('response lost');
      final payload = {
        'p_request': '22222222-2222-4222-8222-222222222222',
        'p_booking': '33333333-3333-4333-8333-333333333333',
        'p_action': 'reschedule',
        'p_date': '2030-01-15',
        'p_time': '10:30',
      };
      final first = CustomerBookingChangeAttempt(
        gateway: gateway,
        store: store,
        bookingId: payload['p_booking'] as String,
      );
      await expectLater(first.submit(payload), throwsStateError);
      expect(store.values['${gateway.actor}/${payload['p_booking']}'], payload);
      expect(gateway.calls, [payload]);

      gateway.failure = null;
      final restarted = CustomerBookingChangeAttempt(
        gateway: gateway,
        store: store,
        bookingId: payload['p_booking'] as String,
      );
      expect(await restarted.restore(), payload);
      await expectLater(
        restarted.submit({...payload, 'p_time': '11:00'}),
        throwsStateError,
      );
      expect(gateway.calls, hasLength(1));
      expect(await restarted.submit(payload), {
        'booking_id': payload['p_booking'],
        'status': 'pending',
        'booking_date': '2030-01-15',
        'booking_time': '10:30:00',
      });
      expect(gateway.calls, [payload, payload]);
      expect(store.values, isEmpty);
      expect(store.clears, [payload['p_request']]);
    },
  );

  test(
    'booking change refuses to send after the customer account changes',
    () async {
      final gateway = MemoryBookingChangeGateway();
      final store = MemoryBookingChangeStore();
      final attempt = CustomerBookingChangeAttempt(
        gateway: gateway,
        store: store,
        bookingId: '33333333-3333-4333-8333-333333333333',
      );
      gateway.actor = '44444444-4444-4444-8444-444444444444';
      await expectLater(
        attempt.submit({
          'p_request': '22222222-2222-4222-8222-222222222222',
          'p_booking': '33333333-3333-4333-8333-333333333333',
          'p_action': 'cancel',
          'p_date': null,
          'p_time': null,
        }),
        throwsStateError,
      );
      expect(gateway.calls, isEmpty);
      expect(store.values, isEmpty);
    },
  );
  test('recovery envelope is isolated per customer booking', () async {
    final gateway = MemoryBookingChangeGateway()
      ..failure = StateError('uncertain');
    final store = MemoryBookingChangeStore();
    final firstPayload = {
      'p_request': '22222222-2222-4222-8222-222222222222',
      'p_booking': '33333333-3333-4333-8333-333333333333',
      'p_action': 'cancel',
      'p_date': null,
      'p_time': null,
    };
    final secondPayload = {
      'p_request': '44444444-4444-4444-8444-444444444444',
      'p_booking': '55555555-5555-4555-8555-555555555555',
      'p_action': 'cancel',
      'p_date': null,
      'p_time': null,
    };
    final first = CustomerBookingChangeAttempt(
      gateway: gateway,
      store: store,
      bookingId: firstPayload['p_booking'] as String,
    );
    final second = CustomerBookingChangeAttempt(
      gateway: gateway,
      store: store,
      bookingId: secondPayload['p_booking'] as String,
    );
    await expectLater(first.submit(firstPayload), throwsStateError);
    await expectLater(second.submit(secondPayload), throwsStateError);
    expect(store.values, hasLength(2));
    expect(await first.restore(), firstPayload);
    expect(await second.restore(), secondPayload);
  });
  test('reschedule date bounds use the branch civil day, not handset time', () {
    final clock = BranchBookingClock(
      branchId: 'branch-cairo',
      timeZone: 'Africa/Cairo',
      localNow: DateTime(2030, 1, 15, 23, 50),
    );
    expect(customerRescheduleFirstDate(clock), DateTime(2030, 1, 15));
    expect(customerRescheduleInitialDate(clock), DateTime(2030, 1, 16));
  });
  testWidgets('pending controls explain server policy', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerBookingChanges(
            booking: const {'status': 'pending', 'id': 'test'},
            arabic: false,
            onChanged: () {},
          ),
        ),
      ),
    );
    expect(find.text('Reschedule'), findsOneWidget);
    expect(find.text('Cancel booking'), findsOneWidget);
    expect(find.textContaining('unassigned, unpaid'), findsOneWidget);
  });
  testWidgets('confirmed bookings do not show self service', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerBookingChanges(
            booking: const {'status': 'confirmed'},
            arabic: false,
            onChanged: () {},
          ),
        ),
      ),
    );
    expect(find.text('Cancel booking'), findsNothing);
  });
  testWidgets('reschedule date picker uses authenticated branch clock', (
    tester,
  ) async {
    String? requestedBranch;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerBookingChanges(
            booking: const {
              'status': 'pending',
              'id': 'test',
              'branch_id': 'branch-cairo',
              'catalog_item_id': 'service-1',
            },
            arabic: false,
            onChanged: () {},
            clockLoader: (branchId) async {
              requestedBranch = branchId;
              return BranchBookingClock(
                branchId: branchId,
                timeZone: 'Africa/Cairo',
                localNow: DateTime(2030, 1, 15, 23, 50),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Reschedule'));
    await tester.pumpAndSettle();
    expect(requestedBranch, 'branch-cairo');
    expect(
      find.text('Choose a date in branch time (Africa/Cairo)'),
      findsOneWidget,
    );
    expect(find.text('January 2030'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });
}
