import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/app_config.dart';
import 'package:sabiha_hub/workflow.dart';

void main() {
  test('standalone cashier never uses the generic web router', () {
    expect(
      AppConfig.useGenericWebRouter(isWeb: true, cashierKioskMode: true),
      isFalse,
    );
    expect(
      AppConfig.useGenericWebRouter(isWeb: true, cashierKioskMode: false),
      isTrue,
    );
    expect(
      AppConfig.useGenericWebRouter(isWeb: false, cashierKioskMode: true),
      isFalse,
    );
  });

  test('cashier terminal auth is stored separately per QA project', () {
    final terminalKey = AppConfig.cashierTerminalSessionStorageKeyFor(
      'https://aspijgoujajgyfgvdcav.supabase.co',
      tabId: 'cashier-tab-0123456789abcdef',
    );
    expect(
      terminalKey,
      'sb-v2-aspijgoujajgyfgvdcav-cashier-kiosk-cashier-tab-0123456789abcdef-auth-token',
    );
    expect(terminalKey, isNot(startsWith('sb-auth-token')));
    expect(
      AppConfig.cashierTerminalSessionStorageKeyFor(
        'https://another-qa.supabase.co',
        tabId: 'cashier-tab-0123456789abcdef',
      ),
      isNot(terminalKey),
    );
    expect(
      AppConfig.cashierTerminalSessionStorageKeyFor(
        'https://aspijgoujajgyfgvdcav.supabase.co',
      ),
      'sb-v2-aspijgoujajgyfgvdcav-cashier-kiosk-auth-token',
    );
  });

  test('local cashier terminal auth uses its own stable namespace', () {
    expect(
      AppConfig.cashierTerminalSessionStorageKeyFor(
        'http://127.0.0.1:54321',
        tabId: 'cashier-tab-0123456789abcdef',
      ),
      'sb-v2-local-cashier-kiosk-cashier-tab-0123456789abcdef-auth-token',
    );
    expect(
      AppConfig.cashierTerminalSessionStorageKeyFor('http://localhost:54321'),
      'sb-v2-local-cashier-kiosk-auth-token',
    );
  });

  test('different roles and tabs use isolated persistent Auth slots', () {
    final qaUrl = 'https://aspijgoujajgyfgvdcav.supabase.co';
    final customerUri = Uri.parse('http://127.0.0.1:8769/#/account');
    final staffUri = Uri.parse('http://127.0.0.1:8769/#/staff-home');
    const customerTabId = 'customer-tab-0123456789abcdef';
    const staffTabId = 'staff-tab-0123456789abcdef';

    expect(AppConfig.authSurfaceForUri(customerUri), 'customer');
    expect(AppConfig.authSurfaceForUri(staffUri), 'staff');
    expect(
      AppConfig.webAuthSessionStorageKeyFor(
        qaUrl,
        pageUri: customerUri,
        tabId: customerTabId,
      ),
      'sb-v2-aspijgoujajgyfgvdcav-customer-$customerTabId-auth-token',
    );
    expect(
      AppConfig.webAuthSessionStorageKeyFor(
        qaUrl,
        pageUri: staffUri,
        tabId: staffTabId,
      ),
      'sb-v2-aspijgoujajgyfgvdcav-staff-$staffTabId-auth-token',
    );
    expect(
      AppConfig.webAuthSessionStorageKeyFor(
        qaUrl,
        pageUri: customerUri,
        tabId: customerTabId,
      ),
      isNot(
        AppConfig.webAuthSessionStorageKeyFor(
          qaUrl,
          pageUri: staffUri,
          tabId: customerTabId,
        ),
      ),
    );
    expect(
      AppConfig.webAuthSessionStorageKeyFor(
        qaUrl,
        pageUri: staffUri,
        tabId: staffTabId,
      ),
      isNot(
        AppConfig.webAuthSessionStorageKeyFor(
          qaUrl,
          pageUri: staffUri,
          tabId: customerTabId,
        ),
      ),
    );
  });

  test(
    'crossing between customer and staff surfaces reloads into its own slot',
    () {
      final customerUri = Uri.parse('http://127.0.0.1:8769/#/account');
      final staffUri = Uri.parse('http://127.0.0.1:8769/#/staff-home');
      expect(
        AppConfig.shouldReloadForAuthSurfaceTransition(
          currentUri: customerUri,
          targetRoute: '/staff-login',
        ),
        isTrue,
      );
      expect(
        AppConfig.shouldReloadForAuthSurfaceTransition(
          currentUri: staffUri,
          targetRoute: '/account',
        ),
        isTrue,
      );
      expect(
        AppConfig.shouldReloadForAuthSurfaceTransition(
          currentUri: customerUri,
          targetRoute: '/shop',
        ),
        isFalse,
      );
    },
  );

  test('local app never accepts a hosted database URL', () {
    expect(
      AppConfig.validate(url: 'https://production.supabase.co', key: 'public'),
      isNotNull,
    );
    expect(
      AppConfig.validate(url: 'http://127.0.0.1:54321', key: 'local-anon'),
      isNull,
    );
    expect(
      AppConfig.validate(url: 'http://10.0.2.2:54321', key: 'local-anon'),
      isNull,
    );
    expect(
      AppConfig.validate(url: 'http://localhost.evil.example', key: 'public'),
      isNotNull,
    );
    expect(
      AppConfig.validate(url: 'http://localhost:54321', key: 'sb_secret_test'),
      isNotNull,
    );
    expect(
      AppConfig.validate(url: 'http://localhost:54321', key: ''),
      isNotNull,
    );
    final secretClaims = base64Url
        .encode(utf8.encode('{"role":"service_role"}'))
        .replaceAll('=', '');
    expect(
      AppConfig.validate(
        url: 'http://localhost:54321',
        key: 'header.$secretClaims.signature',
      ),
      isNotNull,
    );
  });

  test('cashier kiosk allows local, QA, and the exact Production project', () {
    expect(
      AppConfig.cashierKioskEnvironmentAllowedFor(
        url: 'http://127.0.0.1:54321',
        appEnvironment: 'local',
      ),
      isTrue,
    );
    expect(
      AppConfig.cashierKioskEnvironmentAllowedFor(
        url: 'http://10.0.2.2:54321',
        appEnvironment: 'local',
      ),
      isTrue,
    );
    expect(
      AppConfig.cashierKioskEnvironmentAllowedFor(
        url: 'https://aspijgoujajgyfgvdcav.supabase.co',
        appEnvironment: 'staging',
      ),
      isTrue,
    );
    expect(
      AppConfig.cashierKioskEnvironmentAllowedFor(
        url: 'https://production.supabase.co',
        appEnvironment: 'staging',
      ),
      isFalse,
    );
    expect(
      AppConfig.cashierKioskEnvironmentAllowedFor(
        url: 'https://cujfeqsuanwxobtupxaz.supabase.co',
        appEnvironment: 'production',
      ),
      isTrue,
    );
    expect(
      AppConfig.cashierKioskEnvironmentAllowedFor(
        url: 'https://aspijgoujajgyfgvdcav.supabase.co',
        appEnvironment: 'production',
      ),
      isFalse,
    );
    expect(
      AppConfig.cashierKioskEnvironmentAllowedFor(
        url: 'https://other-project.supabase.co',
        appEnvironment: 'production',
      ),
      isFalse,
    );
    expect(
      AppConfig.cashierKioskEnvironmentAllowedFor(
        url: 'http://localhost.evil.example:54321',
        appEnvironment: 'local',
      ),
      isFalse,
    );
  });
  test('staging requires explicit opt-in and a hosted QA URL', () {
    expect(
      AppConfig.validate(
        url: 'https://qa-project.supabase.co',
        key: 'sb_publishable_qa',
        appEnvironment: 'staging',
      ),
      isNotNull,
    );
    expect(
      AppConfig.validate(
        url: 'https://qa-project.supabase.co',
        key: 'sb_publishable_qa',
        appEnvironment: 'staging',
        remoteStagingAllowed: true,
      ),
      isNull,
    );
    expect(
      AppConfig.validate(
        url: 'https://qa-project.supabase.co.evil.example',
        key: 'sb_publishable_qa',
        appEnvironment: 'staging',
        remoteStagingAllowed: true,
      ),
      isNotNull,
    );
    expect(
      AppConfig.validate(
        url: 'http://qa-project.supabase.co',
        key: 'sb_publishable_qa',
        appEnvironment: 'staging',
        remoteStagingAllowed: true,
      ),
      isNotNull,
    );
    expect(
      AppConfig.validate(
        url: 'https://qa-project.supabase.co',
        key: 'sb_secret_do_not_use',
        appEnvironment: 'staging',
        remoteStagingAllowed: true,
      ),
      isNotNull,
    );
    expect(
      AppConfig.validate(
        url: 'https://qa-project.supabase.co',
        key: 'server-key',
        appEnvironment: 'staging',
        remoteStagingAllowed: true,
      ),
      isNotNull,
    );
  });

  test('production accepts only its exact Supabase project and public key', () {
    const productionUrl = 'https://cujfeqsuanwxobtupxaz.supabase.co';
    expect(
      AppConfig.validate(
        url: productionUrl,
        key: 'sb_publishable_production_test',
        appEnvironment: 'production',
      ),
      isNull,
    );
    expect(
      AppConfig.validate(
        url: 'https://aspijgoujajgyfgvdcav.supabase.co',
        key: 'sb_publishable_production_test',
        appEnvironment: 'production',
      ),
      isNotNull,
    );
    expect(
      AppConfig.validate(
        url: productionUrl,
        key: 'sb_secret_do_not_use',
        appEnvironment: 'production',
      ),
      isNotNull,
    );
  });
  test('past appointments are rejected but later appointments accepted', () {
    final now = DateTime(2026, 11, 12, 15, 30);
    expect(isFutureBooking(now, 15, 29, now), isFalse);
    expect(isFutureBooking(now, 15, 30, now), isFalse);
    expect(isFutureBooking(now, 15, 31, now), isTrue);
    expect(isFutureBooking(DateTime(2026, 11, 13), 10, 0, now), isTrue);
  });
  test('document expiry compares calendar dates including DST boundaries', () {
    expect(
      documentDaysRemaining('2026-11-12', DateTime(2026, 11, 12, 23, 59)),
      0,
    );
    expect(documentDaysRemaining('2026-11-11', DateTime(2026, 11, 12)), -1);
    expect(documentDaysRemaining('2026-11-19', DateTime(2026, 11, 12)), 7);
    expect(documentDaysRemaining(null, DateTime(2026, 11, 12)), isNull);
  });
  test('completed and cancelled bookings cannot be reopened', () {
    expect(bookingTransitions['completed'], isEmpty);
    expect(bookingTransitions['cancelled'], isEmpty);
    expect(bookingTransitions['pending'], isNot(contains('completed')));
    expect(bookingStatusOptions('confirmed', canCancel: false), [
      'confirmed',
      'in_progress',
    ]);
    expect(bookingStatusOptions('confirmed', canCancel: true), [
      'confirmed',
      'in_progress',
      'cancelled',
    ]);
  });
  test('email OTP validation accepts supported six- and eight-digit codes', () {
    expect(isValidEmailOtp('123456'), isTrue);
    expect(isValidEmailOtp('12345678'), isTrue);
    expect(isValidEmailOtp('12345'), isFalse);
    expect(isValidEmailOtp('1234567'), isFalse);
    expect(isValidEmailOtp('123456789'), isFalse);
    expect(isValidEmailOtp('12ab56'), isFalse);
  });

  test('password recovery redirect is limited to the Production project', () {
    expect(
      AppConfig.staffPasswordRecoveryRedirectFor(
        url: 'https://cujfeqsuanwxobtupxaz.supabase.co',
      ).toString(),
      AppConfig.productionStaffRecoveryUrl,
    );
    expect(
      AppConfig.staffPasswordRecoveryRedirectFor(
        url: 'https://aspijgoujajgyfgvdcav.supabase.co',
      ),
      isNull,
    );
    expect(
      AppConfig.staffPasswordRecoveryRedirectFor(url: 'http://127.0.0.1:54321'),
      isNull,
    );
  });
}
