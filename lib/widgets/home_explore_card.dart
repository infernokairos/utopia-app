import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/appearance_prefs.dart';

/// Designer-made Explore hub card supporting all four [HomeExploreCardStyle]s
/// across mobile squared and desktop wide grids.
class HomeExploreCard extends StatelessWidget {
  const HomeExploreCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.indexCode,
    required this.style,
    required this.onTap,
    this.showBadge = false,
    this.badgeText,
    this.badgeColor,
    this.isDesktop = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final String indexCode;
  final HomeExploreCardStyle style;
  final VoidCallback onTap;
  final bool showBadge;
  final String? badgeText;
  final Color? badgeColor;
  final bool isDesktop;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        hoverColor: cs.onSurface.withValues(alpha: 0.04),
        child: switch (style) {
          HomeExploreCardStyle.iconic =>
            isDesktop ? _buildDesktopIconic(cs) : _buildMobileIconic(cs),
          HomeExploreCardStyle.editorial => _buildEditorial(cs),
          HomeExploreCardStyle.tonal => _buildTonal(cs),
          HomeExploreCardStyle.blueprint => _buildBlueprint(cs),
        },
      ),
    );
  }

  Widget _buildPillBadge(ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: cs.primary,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        badgeText!,
        style: GoogleFonts.inter(
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: cs.onPrimary,
        ),
      ),
    );
  }

  Widget _buildDotBadge(ColorScheme cs, {double size = 7}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: badgeColor ?? cs.primary,
        shape: BoxShape.circle,
      ),
    );
  }

  Widget _badgeOrArrow(ColorScheme cs, {bool showArrow = true}) {
    if (badgeText != null && badgeText!.isNotEmpty) {
      return _buildPillBadge(cs);
    }
    if (showBadge) {
      return _buildDotBadge(cs, size: 8);
    }
    if (!showArrow) return const SizedBox.shrink();
    return Icon(
      Icons.arrow_outward_rounded,
      size: 17,
      color: cs.onSurfaceVariant.withValues(alpha: 0.5),
    );
  }

  Widget _buildMobileIconic(ColorScheme cs) {
    return Ink(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: AppearancePrefs.uiStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    color: cs.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (badgeText != null && badgeText!.isNotEmpty)
                _buildPillBadge(cs)
              else if (showBadge)
                _buildDotBadge(cs, size: 7),
            ],
          ),
          Expanded(
            child: Center(
              child: Icon(
                icon,
                size: 76,
                color: cs.onSurfaceVariant.withValues(alpha: 0.35),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopIconic(ColorScheme cs) {
    return Ink(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 20, color: cs.primary),
              ),
              const Spacer(),
              _badgeOrArrow(cs),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppearancePrefs.uiStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.3,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppearancePrefs.uiStyle(
                  fontSize: 12.5,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEditorial(ColorScheme cs) {
    return Ink(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      padding: EdgeInsets.all(isDesktop ? 20 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: cs.primary,
              ),
              const Spacer(),
              _badgeOrArrow(cs),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppearancePrefs.displayStyle(
                  fontSize: isDesktop ? 19 : 17.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.35,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: isDesktop ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: AppearancePrefs.uiStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTonal(ColorScheme cs) {
    return Ink(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      padding: EdgeInsets.all(isDesktop ? 20 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: isDesktop ? 42 : 40,
                height: isDesktop ? 42 : 40,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  icon,
                  size: 20,
                  color: cs.onPrimaryContainer,
                ),
              ),
              const Spacer(),
              _badgeOrArrow(cs, showArrow: isDesktop),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppearancePrefs.uiStyle(
                  fontSize: isDesktop ? 16 : 15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.25,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppearancePrefs.uiStyle(
                  fontSize: 12,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBlueprint(ColorScheme cs) {
    return Ink(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.45),
          width: 0.9,
        ),
      ),
      padding: EdgeInsets.all(isDesktop ? 18 : 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Text(
                indexCode,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: cs.primary,
                ),
              ),
              const Spacer(),
              if (badgeText != null && badgeText!.isNotEmpty)
                _buildPillBadge(cs)
              else if (showBadge)
                _buildDotBadge(cs, size: 7)
              else
                Icon(
                  icon,
                  size: 17,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.78),
                ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppearancePrefs.uiStyle(
                  fontSize: isDesktop ? 15.5 : 14.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppearancePrefs.uiStyle(
                  fontSize: 11.5,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.85),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
