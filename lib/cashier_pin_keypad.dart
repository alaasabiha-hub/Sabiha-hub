import 'package:flutter/material.dart';

/// A standard physical keypad whose number order does not mirror in Arabic UI.
class CashierPinKeypad extends StatelessWidget {
  const CashierPinKeypad({
    super.key,
    required this.busy,
    required this.pinLength,
    required this.onDigit,
    required this.onClear,
    required this.onBackspace,
    required this.clearLabel,
    this.keyPrefix = 'cashier_pin_key_',
    this.compact = false,
  });

  final bool busy;
  final int pinLength;
  final ValueChanged<String> onDigit;
  final VoidCallback onClear, onBackspace;
  final String clearLabel;
  final String keyPrefix;
  final bool compact;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 3,
      mainAxisSpacing: 9,
      crossAxisSpacing: 9,
      childAspectRatio: compact ? 2.0 : 1.75,
      children: [
        for (final value in [
          '1',
          '2',
          '3',
          '4',
          '5',
          '6',
          '7',
          '8',
          '9',
          'clear',
          '0',
          'back',
        ])
          OutlinedButton(
            key: ValueKey('$keyPrefix$value'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: Colors.white38),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              minimumSize: const Size(72, 56),
            ),
            onPressed: busy
                ? null
                : value == 'clear'
                ? onClear
                : value == 'back'
                ? (pinLength == 0 ? null : onBackspace)
                : () => onDigit(value),
            child: Text(
              value == 'clear'
                  ? clearLabel
                  : value == 'back'
                  ? '⌫'
                  : value,
              style: const TextStyle(fontSize: 20),
            ),
          ),
      ],
    ),
  );
}
