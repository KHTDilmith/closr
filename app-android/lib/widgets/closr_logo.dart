import 'package:flutter/material.dart';

/// Branded Closr app emblem rendered from the official icon asset.
class ClosrAppLogo extends StatelessWidget {
  final double size;

  const ClosrAppLogo({
    super.key,
    this.size = 24.0,
  });

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/brand/closr-app-icon.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
    );
  }
}
