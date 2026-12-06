import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/cashier_pin_entry.dart';
import 'package:sabiha_hub/cashier_pin_keypad.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('cashier PIN screen resolves the employee from six digits only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final enteredPins = <String>[];
    final verified = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CashierPinEntryScreen(
          client: null,
          onVerified: (token, name) => verified.add('$token:$name'),
          verifyPin: (pin) async {
            enteredPins.add(pin);
            return {
              'session_token': 'server-session',
              'worker_name': 'Worker B',
            };
          },
        ),
      ),
    );

    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.text('Employee'), findsNothing);
    expect(find.text('Enter employee PIN · 6 digits'), findsOneWidget);
    final signIn = find.widgetWithText(FilledButton, 'Sign in');
    expect(tester.widget<FilledButton>(signIn).onPressed, isNull);

    for (final digit in ['1', '2', '3', '4', '5', '6']) {
      await tester.tap(find.byKey(ValueKey('cashier_pin_key_$digit')));
      await tester.pump();
    }
    expect(find.text('● ● ● ● ● ● '), findsOneWidget);
    expect(tester.widget<FilledButton>(signIn).onPressed, isNotNull);
    await tester.tap(signIn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(enteredPins, ['123456']);
    expect(verified, ['server-session:Worker B']);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
  });

  testWidgets('unknown PIN keeps the keypad and shows a generic error', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CashierPinEntryScreen(
          client: null,
          onVerified: (_, _) =>
              fail('An unknown PIN must not create a session'),
          verifyPin: (_) async =>
              throw StateError('PIN could not be verified.'),
        ),
      ),
    );

    expect(find.byType(CashierPinKeypad), findsOneWidget);
    for (final digit in ['1', '2', '3', '4', '5', '6']) {
      await tester.tap(find.byKey(ValueKey('cashier_pin_key_$digit')));
      await tester.pump();
    }
    await tester.tap(find.widgetWithText(FilledButton, 'دخول'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(CashierPinKeypad), findsOneWidget);
    expect(
      find.text(
        'تعذر إكمال تسجيل الدخول. اعتماد الجهاز لم يتغير؛ أعد المحاولة أو اطلب من المالك مراجعة هذا الجهاز.',
      ),
      findsOneWidget,
    );
    expect(find.text('PIN could not be verified.'), findsNothing);
    expect(find.textContaining('○ ○ ○ ○ ○ ○ '), findsOneWidget);
  });

  test('PIN error messages distinguish safe server outcomes', () {
    expect(
      cashierPinLoginFailureMessage(arabic: true, statusCode: 401),
      contains('لم يتم قبول الرمز'),
    );
    expect(
      cashierPinLoginFailureMessage(arabic: true, statusCode: 403),
      contains('اعتماد جهاز الكاشير'),
    );
    expect(
      cashierPinLoginFailureMessage(arabic: true, statusCode: 429),
      contains('مؤقتًا'),
    );
    expect(
      cashierPinLoginFailureMessage(arabic: false, statusCode: 0),
      contains('Could not reach the sign-in service'),
    );
    expect(
      cashierPinLoginFailureMessage(arabic: false, statusCode: 503),
      contains('temporarily unavailable'),
    );
    expect(
      cashierPinLoginFailureMessage(arabic: true, deviceSessionError: true),
      contains('لم يُلغَ اعتماد الجهاز'),
    );
    expect(
      cashierPinFailureIsDeviceSession(
        const FunctionException(
          status: 401,
          details: {
            'error_code': 'device_session_expired',
            'error': 'The cashier device session expired. Retry sign-in.',
          },
        ),
      ),
      isTrue,
    );
    expect(
      cashierPinFailureIsDeviceSession(
        const FunctionException(
          status: 401,
          details: {'error': 'PIN could not be verified.'},
        ),
      ),
      isFalse,
    );
  });

  testWidgets('terminal approval rejection is not presented as a wrong PIN', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CashierPinEntryScreen(
          client: null,
          onVerified: (_, _) =>
              fail('Terminal rejection cannot create PIN session'),
          verifyPin: (_) async => throw const FunctionException(
            status: 403,
            details: {'error': 'This paired terminal is not active.'},
          ),
        ),
      ),
    );
    for (final digit in ['1', '2', '3', '4', '5', '6']) {
      await tester.tap(find.byKey(ValueKey('cashier_pin_key_$digit')));
      await tester.pump();
    }
    await tester.tap(find.widgetWithText(FilledButton, 'دخول'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('اعتماد جهاز الكاشير'), findsOneWidget);
    expect(find.textContaining('paired terminal is not active'), findsNothing);
    expect(find.textContaining('لم يتم قبول الرمز'), findsNothing);
  });

  testWidgets('hardware number row and numpad sign in with Enter', (
    tester,
  ) async {
    final enteredPins = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CashierPinEntryScreen(
          client: null,
          onVerified: (_, _) {},
          verifyPin: (pin) async {
            enteredPins.add(pin);
            return {'session_token': 'session', 'worker_name': 'Worker'};
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.numpad4,
      LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    expect(find.text('● ● ● ● ● ● '), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pumpAndSettle();
    expect(enteredPins, ['123456']);
  });

  testWidgets('logo stays fully below the header on a compact kiosk screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: CashierPinEntryScreen(
          client: null,
          onVerified: _unusedPinVerified,
          verifyPin: _unusedPinVerify,
        ),
      ),
    );
    await tester.pump();

    final headerBottom = tester.getRect(find.byType(AppBar)).bottom;
    final logoRect = tester.getRect(
      find.byKey(const ValueKey('cashier-approved-brand-logo-surface')),
    );
    expect(logoRect.top, greaterThanOrEqualTo(headerBottom));
    expect(logoRect.height, 82);
    expect(
      tester.getRect(find.widgetWithText(FilledButton, 'Sign in')).bottom,
      lessThanOrEqualTo(640),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Backspace removes one masked digit and Escape clears PIN', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CashierPinEntryScreen(
          client: null,
          onVerified: _unusedPinVerified,
          verifyPin: _unusedPinVerify,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(find.text('● ● ○ ○ ○ ○ '), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('○ ○ ○ ○ ○ ○ '), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

void _unusedPinVerified(String token, String workerName) {}

Future<Map<String, dynamic>> _unusedPinVerify(String pin) async =>
    throw StateError('Not expected');
