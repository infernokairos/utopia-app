import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/delve_models.dart';
import 'delve_logo.dart';

/// Shows a concise Delve "How to play" guide dialog, used on first open
/// and from Delve Settings.
Future<void> showDelveHowToPlayDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => const _DelveHowToPlayDialog(),
  );
}

class _DelveHowToPlayDialog extends StatelessWidget {
  const _DelveHowToPlayDialog();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final screenHeight = MediaQuery.sizeOf(context).height;

    return Dialog(
      backgroundColor: cs.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 380,
          maxHeight: screenHeight * 0.82,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const DelveLogo(size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'How to play',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    style: IconButton.styleFrom(
                      backgroundColor: cs.surfaceContainerHigh,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _GuideRow(
                icon: Icons.add_circle_outline_rounded,
                accent: cs.primary,
                title: 'Add words',
                subtitle: 'Save new slips. $kDefaultPacketCapacity slips make a deck.',
              ),
              const SizedBox(height: 12),
              _GuideRow(
                icon: Icons.event_repeat_rounded,
                accent: cs.secondary,
                title: 'Review on cue',
                subtitle: 'Flip & rate decks on Day 2, 3, 5, and 9.',
              ),
              const SizedBox(height: 12),
              _GuideRow(
                icon: Icons.inventory_2_outlined,
                accent: cs.tertiary,
                title: 'Keep them sharp',
                subtitle: 'Mastered words archive. Check 2 daily.',
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text('Got it'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GuideRow extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;

  const _GuideRow({
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: accent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                subtitle,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  height: 1.35,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
