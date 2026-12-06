import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabiha_hub/cashier_pin_keypad.dart';

void main() {
  testWidgets('Arabic PIN keypad keeps natural left-to-right number order', (
    tester,
  ) async {
    final entered = <String>[];
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale('ar'),
        supportedLocales: [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(12),
              child: CashierPinKeypad(
                busy: false,
                pinLength: 0,
                clearLabel: 'مسح',
                onDigit: entered.add,
                onClear: _noop,
                onBackspace: _noop,
              ),
            ),
          ),
        ),
      ),
    );
    final one = tester.getCenter(
      find.byKey(const ValueKey('cashier_pin_key_1')),
    );
    final two = tester.getCenter(
      find.byKey(const ValueKey('cashier_pin_key_2')),
    );
    final three = tester.getCenter(
      find.byKey(const ValueKey('cashier_pin_key_3')),
    );
    expect(one.dx, lessThan(two.dx));
    expect(two.dx, lessThan(three.dx));
    await tester.tap(find.byKey(const ValueKey('cashier_pin_key_1')));
    await tester.pump();
    expect(entered, ['1']);
  });
}

void _noop() {}
