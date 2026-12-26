import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';

/// Floating Material 3 glassmorphic bottom navigation bar for Delve mobile:
/// 1. Today  2. Decks  3. New Slip
class DelveFloatingNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const DelveFloatingNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0.0;
    final isVisible = !isKeyboardOpen;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final viewPadding = MediaQuery.viewPaddingOf(context);
    final padding = MediaQuery.paddingOf(context);
    final bottomInset = math.max(viewPadding.bottom, padding.bottom);
    final effectiveBottomPadding = bottomInset > 0 ? bottomInset + 10.0 : 20.0;

    final screenWidth = MediaQuery.sizeOf(context).width;
    const maxNavWidth = 420.0;
    final horizontalPadding = screenWidth > (maxNavWidth + 48)
        ? (screenWidth - maxNavWidth) / 2
        : math.max(20.0, math.max(viewPadding.left, viewPadding.right) + 16.0);

    return IgnorePointer(
      ignoring: !isVisible,
      child: AnimatedSlide(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        offset: isVisible ? Offset.zero : const Offset(0, 2.5),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: isVisible ? 1.0 : 0.0,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              0,
              horizontalPadding,
              effectiveBottomPadding,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(32),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: Container(
                  height: 62,
                  decoration: BoxDecoration(
                    color: isDark
                        ? colorScheme.surfaceContainer.withValues(alpha: 0.84)
                        : colorScheme.surfaceContainer.withValues(alpha: 0.90),
                    borderRadius: BorderRadius.circular(32),
                    border: Border.all(
                      color: colorScheme.outlineVariant.withValues(
                        alpha: isDark ? 0.35 : 0.45,
                      ),
                      width: 0.75,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.35 : 0.08,
                        ),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _DelveNavItem(
                        icon: Icons.today_outlined,
                        activeIcon: Icons.today_rounded,
                        label: 'Today',
                        isActive: currentIndex == 0,
                        onTap: () => onTap(0),
                      ),
                      _DelveNavItem(
                        icon: Icons.layers_outlined,
                        activeIcon: Icons.layers_rounded,
                        label: 'Decks',
                        isActive: currentIndex == 1,
                        onTap: () => onTap(1),
                      ),
                      _DelveNavItem(
                        icon: Icons.add_rounded,
                        activeIcon: Icons.add_rounded,
                        label: 'New Slip',
                        isActive: currentIndex == 2,
                        onTap: () => onTap(2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DelveNavItem extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _DelveNavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final iconColor =
        isActive ? colorScheme.onPrimaryContainer : colorScheme.onSurfaceVariant;

    return Tooltip(
      message: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            width: 76,
            height: 48,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: isActive ? 60 : 44,
                height: 36,
                decoration: ShapeDecoration(
                  color: isActive
                      ? colorScheme.primaryContainer
                      : Colors.transparent,
                  shape: const StadiumBorder(),
                ),
                child: Icon(
                  isActive ? activeIcon : icon,
                  size: 22,
                  color: iconColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
