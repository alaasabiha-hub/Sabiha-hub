import 'dart:async';

import 'package:flutter/material.dart';

/// The approved full lockup stays on a light surface, preserving its original
/// colors and proportions on the cashier's dark navy screens.
class CashierBrandLogo extends StatelessWidget {
  const CashierBrandLogo({
    super.key,
    this.width = 150,
    this.height = 124,
    this.padding = 6,
    this.radius = 10,
  });

  final double width;
  final double height;
  final double padding;
  final double radius;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    key: const ValueKey('cashier-approved-brand-logo-surface'),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(radius),
    ),
    child: SizedBox(
      width: width,
      height: height,
      child: Padding(
        padding: EdgeInsets.all(padding),
        child: Image.asset(
          'assets/sabiha_brand_approved.png',
          key: const ValueKey('cashier-approved-brand-logo'),
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
          alignment: Alignment.center,
          semanticLabel: 'Sabiha Hub',
        ),
      ),
    ),
  );
}

class CashierLanguageToggle extends StatelessWidget {
  const CashierLanguageToggle({
    super.key,
    required this.arabic,
    required this.onLanguageChanged,
  });

  final bool arabic;
  final Future<void> Function(String languageCode)? onLanguageChanged;

  @override
  Widget build(BuildContext context) {
    final change = onLanguageChanged;
    if (change == null) return const SizedBox.shrink();
    return OutlinedButton(
      key: const ValueKey('cashier-language-toggle'),
      onPressed: () => unawaited(change(arabic ? 'en' : 'ar')),
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: Color(0x99ffffff)),
        minimumSize: const Size(72, 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        visualDensity: VisualDensity.compact,
      ),
      child: Text(arabic ? 'English' : 'العربية'),
    );
  }
}
