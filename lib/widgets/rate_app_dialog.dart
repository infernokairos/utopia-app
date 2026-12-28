import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/m3_expressive_shape_loader.dart';

/// Interceptor-style Material 3 Expressive dialog prompting students to rate
/// UTOPIA on Google Play Store, with "Already rated", "Later", and
/// "Don't show this again" actions.
class RateAppDialog extends StatefulWidget {
  const RateAppDialog({
    super.key,
    required this.onRatePressed,
    required this.onAlreadyRatedPressed,
    required this.onLaterPressed,
    required this.onDontShowAgainPressed,
  });

  final Future<void> Function() onRatePressed;
  final VoidCallback onAlreadyRatedPressed;
  final VoidCallback onLaterPressed;
  final VoidCallback onDontShowAgainPressed;

  @override
  State<RateAppDialog> createState() => _RateAppDialogState();
}

class _RateAppDialogState extends State<RateAppDialog> {
  bool _submittingRate = false;

  Future<void> _handleRateTap() async {
    if (_submittingRate) return;
    setState(() => _submittingRate = true);
    try {
      await widget.onRatePressed();
    } finally {
      if (mounted) {
        setState(() => _submittingRate = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: M3Shapes.extraLargeRadius,
          ),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top Row: Squircle star badge + Play Store pill
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.star_rounded,
                      color: cs.onPrimaryContainer,
                      size: 22,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.play_arrow_rounded,
                          size: 14,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'play store',
                          style: GoogleFonts.inter(
                            color: cs.onSurfaceVariant,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // Headline with Interceptor accent period
              Text.rich(
                TextSpan(
                  text: 'rate utopia',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 25,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.9,
                  ),
                  children: [
                    TextSpan(
                      text: '.',
                      style: TextStyle(color: cs.primary),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),

              Text(
                'Enjoying UTOPIA? Leave a quick star rating on Google Play — it helps fellow students discover the app.',
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 13.5,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 16),

              // Clean 5-star tonal strip
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < 5; i++) ...[
                      if (i > 0) const SizedBox(width: 3),
                      Icon(
                        Icons.star_rounded,
                        size: 18,
                        color: cs.primary,
                      ),
                    ],
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Google Play Store',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Primary CTA: Rate on Play Store
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _submittingRate ? null : _handleRateTap,
                  icon: _submittingRate
                      ? M3ExpressiveShapeLoader(
                          size: 16,
                          showContainer: false,
                          color: cs.onPrimary,
                        )
                      : const Icon(Icons.star_rounded, size: 18),
                  label: Text(
                    _submittingRate ? 'Opening Play Store...' : 'Rate on Play Store',
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),

              // Secondary Row: Already rated + Later
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.surfaceContainerHighest,
                        foregroundColor: cs.onSurface,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          vertical: 13,
                          horizontal: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed:
                          _submittingRate ? null : widget.onAlreadyRatedPressed,
                      child: Text(
                        'Already rated',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.surfaceContainerHighest,
                        foregroundColor: cs.onSurface,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          vertical: 13,
                          horizontal: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _submittingRate ? null : widget.onLaterPressed,
                      child: Text(
                        'Later',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),

              // Subtle permanent dismissal
              Center(
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: cs.onSurfaceVariant.withValues(alpha: 0.78),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  onPressed:
                      _submittingRate ? null : widget.onDontShowAgainPressed,
                  child: Text(
                    "Don't show this again",
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ),
        )
            .animate()
            .fadeIn(duration: 200.ms, curve: M3Motion.emphasizedDecelerate)
            .scale(
              begin: const Offset(0.96, 0.96),
              end: const Offset(1.0, 1.0),
              duration: 240.ms,
              curve: M3Motion.emphasizedDecelerate,
            ),
      ),
    );
  }
}

/// Interceptor-style thank-you greeting shown after the user returns from
/// rating UTOPIA on Google Play Store.
class RateThanksDialog extends StatelessWidget {
  const RateThanksDialog({
    super.key,
    required this.onDone,
  });

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: M3Shapes.extraLargeRadius,
          ),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.favorite_rounded,
                      color: cs.onPrimaryContainer,
                      size: 20,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    child: Text.rich(
                      TextSpan(
                        text: 'utopia',
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                        children: [
                          TextSpan(
                            text: '.',
                            style: TextStyle(color: cs.primary),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text.rich(
                TextSpan(
                  text: 'thank you',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 25,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.9,
                  ),
                  children: [
                    TextSpan(
                      text: '.',
                      style: TextStyle(color: cs.primary),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              Text(
                'Thanks for rating UTOPIA on Google Play! Your support helps more students find us.',
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 13.5,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: onDone,
                  child: Text(
                    'Back to UTOPIA',
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        )
            .animate()
            .fadeIn(duration: 200.ms, curve: M3Motion.emphasizedDecelerate)
            .scale(
              begin: const Offset(0.96, 0.96),
              end: const Offset(1.0, 1.0),
              duration: 240.ms,
              curve: M3Motion.emphasizedDecelerate,
            ),
      ),
    );
  }
}
