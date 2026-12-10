import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:sabiha_hub/app_config.dart';
import 'package:sabiha_hub/main.dart';
import 'package:sabiha_hub/staff_invite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('staff invitation callback routing', () {
    test('reads the single-use token from the Flutter web route fragment', () {
      final location = Uri.parse(
        'https://sabiha-hub.pages.dev/#/staff-invite?token_hash=abc123',
      );
      expect(StaffInviteLink.isInviteRoute(location), isTrue);
      expect(StaffInviteLink.tokenHashFromLocation(location), 'abc123');
    });

    test('supports Router route names that include invitation query data', () {
      final location = Uri.parse('https://sabiha-hub.pages.dev/');
      expect(
        StaffInviteLink.isInviteRoute(
          location,
          routeName: '/staff-invite?token_hash=def456',
        ),
        isTrue,
      );
      expect(
        StaffInviteLink.tokenHashFromLocation(
          location,
          routeName: '/staff-invite?token_hash=def456',
        ),
        'def456',
      );
    });

    test('recognizes the verified Auth redirect fallback route', () {
      final location = Uri.parse(
        'https://sabiha-hub.pages.dev/?auth=staff-invite#access_token=opaque',
      );
      expect(StaffInviteLink.isInviteRoute(location), isTrue);
      expect(AppConfig.authSurfaceForUri(location), 'staff');
    });

    test('routes the configured recovery callback into code verification', () {
      final location = Uri.parse(
        'https://sabiha-hub.pages.dev/?auth=password-recovery',
      );
      expect(StaffInviteLink.isPasswordRecoveryRoute(location), isTrue);
      expect(AppConfig.authSurfaceForUri(location), 'staff');
    });

    test(
      'does not classify customer routes or malformed token values as invites',
      () {
        final customer = Uri.parse('https://sabiha-hub.pages.dev/#/account');
        expect(StaffInviteLink.isInviteRoute(customer), isFalse);
        expect(StaffInviteLink.tokenHashFromLocation(customer), isNull);

        final longToken = 'x' * 513;
        final malformed = Uri.parse(
          'https://sabiha-hub.pages.dev/#/staff-invite?token_hash=$longToken',
        );
        expect(StaffInviteLink.isInviteRoute(malformed), isTrue);
        expect(StaffInviteLink.tokenHashFromLocation(malformed), isNull);
      },
    );
  });

  testWidgets('recovery callback opens the code and password reset steps', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: ForgotPasswordScreen(initialStep: 1)),
    );

    expect(find.byKey(const ValueKey('recovery-code-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('recovery-code')), findsOneWidget);
    expect(find.text('Step 2 of 3'), findsOneWidget);
  });

  testWidgets('invitation link opens the password setup form', (tester) async {
    final client = SupabaseClient(
      'https://example-project.supabase.co',
      'public-test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: StaffInviteAcceptanceScreen(
          client: client,
          tokenHash: 'single-use-token-hash',
        ),
      ),
    );

    expect(find.byKey(const ValueKey('staff-invite-password')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('staff-invite-password-confirm')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('staff-invite-submit')), findsOneWidget);
    expect(find.text('Set up staff account'), findsOneWidget);
  });
}
