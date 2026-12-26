import 'package:flutter/material.dart';

/// delve. brand mark adapting cleanly to Utopia's dark and light themes.
class DelveLogo extends StatelessWidget {
  final double size;

  const DelveLogo({super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.24),
      child: Image.asset(
        isDark ? 'assets/logos/black.png' : 'assets/logos/white.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}
