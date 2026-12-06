import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/customer_profile_gateway.dart';

class _ProfileGateway implements CustomerProfileGateway {
  @override
  bool emailVerified = true;
  bool reauth = true;
  int lostPhoneRequestResponses = 0;
  final events = <String>[];
  final savedPhones = <String>[];
  final phoneRequests = <String, String>{};

  @override
  Future<Map<String, dynamic>?> phoneChangeStatus() async => null;

  @override
  Future<void> requestPhoneChange({
    required String requestId,
    required String phone,
    required String password,
  }) async {
    events.add('reauth:$password');
    if (!reauth) throw StateError('Reauthentication failed');
    final previous = phoneRequests[requestId];
    if (previous != null && previous != phone) {
      throw StateError('Request identity reused with different phone.');
    }
    phoneRequests[requestId] = phone;
    events.add('request:$requestId:$phone');
    if (lostPhoneRequestResponses > 0) {
      lostPhoneRequestResponses--;
      throw StateError('Simulated lost request acknowledgement');
    }
  }

  @override
  Future<void> saveProfile({
    required String fullName,
    required String phone,
    required String? dateOfBirth,
  }) async {
    events.add('save:$phone');
    savedPhones.add(phone);
  }

  @override
  Future<void> saveAuthName(String fullName) async {
    events.add('auth-name:$fullName');
  }
}

void main() {
  test('profile session guard rejects stale and missing customer sessions', () {
    const guard = CustomerProfileSessionGuard('customer-a');
    expect(guard.matches('customer-a'), isTrue);
    expect(guard.matches('customer-b'), isFalse);
    expect(guard.matches(null), isFalse);
    expect(() => guard.requireCurrent('customer-b'), throwsStateError);
    expect(() => guard.requireCurrent(null), throwsStateError);
  });

  test(
    'changed phone is only submitted for owner review after reauthentication',
    () async {
      final gateway = _ProfileGateway();
      final result = await CustomerProfileManager(gateway).save(
        fullName: 'QA customer',
        previousPhone: '+201000000000',
        phone: '+201000000111',
        dateOfBirth: null,
        reauthenticationPassword: 'current-password',
      );

      expect(result, CustomerProfileSaveResult.phoneConfirmationPending);
      expect(gateway.savedPhones, ['+201000000000']);
      expect(gateway.events, contains('reauth:current-password'));
      expect(
        gateway.events.where((event) => event.endsWith(':+201000000111')),
        hasLength(1),
      );
    },
  );

  test(
    'retry after a lost phone-request acknowledgement reuses one request id',
    () async {
      final gateway = _ProfileGateway()..lostPhoneRequestResponses = 1;
      final manager = CustomerProfileManager(gateway);
      await expectLater(
        manager.save(
          fullName: 'QA customer',
          previousPhone: '+201000000000',
          phone: '+201000000111',
          dateOfBirth: null,
          reauthenticationPassword: 'current-password',
        ),
        throwsA(isA<CustomerProfilePhoneException>()),
      );
      await manager.save(
        fullName: 'QA customer',
        previousPhone: '+201000000000',
        phone: '+201000000111',
        dateOfBirth: null,
        reauthenticationPassword: 'current-password',
      );

      expect(gateway.phoneRequests, hasLength(1));
      final requestEvents = gateway.events
          .where((event) => event.startsWith('request:'))
          .toList();
      expect(requestEvents, hasLength(2));
      expect(requestEvents.first, requestEvents.last);
      expect(gateway.savedPhones, ['+201000000000']);
    },
  );

  test(
    'failed password reauthentication never requests or stores new phone',
    () async {
      final gateway = _ProfileGateway()..reauth = false;
      await expectLater(
        CustomerProfileManager(gateway).save(
          fullName: 'QA customer',
          previousPhone: '+201000000000',
          phone: '+201000000111',
          dateOfBirth: null,
          reauthenticationPassword: 'wrong-password',
        ),
        throwsA(isA<CustomerProfilePhoneException>()),
      );
      expect(gateway.savedPhones, isEmpty);
      expect(gateway.events, isNot(contains('request:+201000000111')));
    },
  );

  test(
    'email confirmation is required before an owner-review request',
    () async {
      final gateway = _ProfileGateway()..emailVerified = false;
      await expectLater(
        CustomerProfileManager(gateway).save(
          fullName: 'QA customer',
          previousPhone: '+201000000000',
          phone: '+201000000111',
          dateOfBirth: '1990-01-01',
          reauthenticationPassword: 'current-password',
        ),
        throwsA(isA<CustomerProfilePhoneException>()),
      );
      expect(gateway.savedPhones, isEmpty);
      expect(gateway.events, isEmpty);
    },
  );

  test('rejects a changed phone outside international E.164 format', () async {
    final gateway = _ProfileGateway();
    await expectLater(
      CustomerProfileManager(gateway).save(
        fullName: 'QA customer',
        previousPhone: '01000000000',
        phone: '01000000111',
        dateOfBirth: null,
        reauthenticationPassword: 'current-password',
      ),
      throwsA(isA<CustomerProfilePhoneException>()),
    );
    expect(gateway.events, isEmpty);
  });
}
