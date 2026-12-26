import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/delve_models.dart';
import '../../providers/delve_controller.dart';
import '../../utils/delve_speech.dart';
import '../utopia_snackbar.dart';

/// Clean, distraction-free two-sided paper slip card adapted to Utopia's M3 color scheme.
class DelvePaperSlipCard extends StatelessWidget {
  final VocabSlip slip;
  final String contextLabel;
  final bool isRevealed;
  final DelveController controller;
  final VoidCallback? onFlip;
  final VoidCallback? onGotIt;
  final VoidCallback? onNotYet;
  final String gotItLabel;
  final String notYetLabel;

  const DelvePaperSlipCard({
    super.key,
    required this.slip,
    required this.contextLabel,
    required this.isRevealed,
    required this.controller,
    this.onFlip,
    this.onGotIt,
    this.onNotYet,
    this.gotItLabel = 'Got it',
    this.notYetLabel = 'Not yet',
  });

  Future<void> _pronounce(BuildContext context) async {
    final ok = await speakWord(slip.word);
    if (!ok && context.mounted) {
      showUtopiaSnackBar(
        context,
        message: 'Pronunciation unavailable for "${slip.word}" right now.',
        tone: UtopiaSnackBarTone.info,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final fontPreset = controller.fontPreset;
    final isWide = MediaQuery.sizeOf(context).width > 720;
    final wordFontSize = isWide ? 54.0 : 40.0;

    return GestureDetector(
      onTap: onFlip,
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: double.infinity,
              padding: EdgeInsets.all(isWide ? 40 : 28),
              decoration: BoxDecoration(
                color: isRevealed
                    ? colorScheme.delveToneContainer(0.24)
                    : colorScheme.delveToneSurface(0.08),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        contextLabel,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Pronounce',
                        onPressed: () => _pronounce(context),
                        icon: Icon(
                          Icons.volume_up_rounded,
                          size: 20,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: isRevealed ? 24 : 52),
                  Text(
                    slip.partOfSpeech,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    slip.word,
                    style: fontPreset.displayWordStyle(
                      fontSize: wordFontSize,
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  AnimatedCrossFade(
                    duration: const Duration(milliseconds: 220),
                    sizeCurve: Curves.easeOutCubic,
                    crossFadeState: isRevealed
                        ? CrossFadeState.showSecond
                        : CrossFadeState.showFirst,
                    firstChild: Padding(
                      padding: const EdgeInsets.only(top: 56),
                      child: Text(
                        'Tap or press Space to reveal',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: colorScheme.onSurfaceVariant
                              .withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                    secondChild: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 20),
                        Text(
                          slip.meaning,
                          style: fontPreset.bodyStyle(
                            fontSize: isWide ? 19 : 17,
                            color: colorScheme.onSurface.withValues(alpha: 0.92),
                            height: 1.55,
                          ),
                        ),
                        if (slip.example.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Text(
                            '“${slip.example}”',
                            style: fontPreset.bodyStyle(
                              fontSize: 14.5,
                              fontStyle: FontStyle.italic,
                              color: colorScheme.onSurfaceVariant,
                              height: 1.5,
                            ),
                          ),
                        ],
                        if (slip.notes != null &&
                            slip.notes!.trim().isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerHighest
                                  .withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              slip.notes!,
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                color: colorScheme.onSurfaceVariant,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                        if (onNotYet != null || onGotIt != null) ...[
                          const SizedBox(height: 32),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: onNotYet,
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 15),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  child: Text(notYetLabel),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: FilledButton(
                                  onPressed: onGotIt,
                                  style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 15),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  child: Text(gotItLabel),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
