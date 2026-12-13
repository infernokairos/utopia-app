import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../models/honest_review_model.dart';
import '../services/honest_review_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/utopia_snackbar.dart';

class ReviewModerationQueueScreen extends StatefulWidget {
  const ReviewModerationQueueScreen({super.key});

  @override
  State<ReviewModerationQueueScreen> createState() =>
      _ReviewModerationQueueScreenState();
}

class _ReviewModerationQueueScreenState
    extends State<ReviewModerationQueueScreen> {
  final HonestReviewService _reviewService = HonestReviewService();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 20, 12),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.arrow_back_rounded),
                        color: cs.onSurface,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        tooltip: 'Back',
                      ),
                      const SizedBox(width: 12),
                      Text.rich(
                        TextSpan(
                          text: 'reviews',
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -1.1,
                          ),
                          children: [
                            TextSpan(
                              text: '.',
                              style: TextStyle(color: cs.primary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: StreamBuilder<List<HonestReview>>(
                    stream: _reviewService.streamModerationQueue(),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return Center(
                          child: M3ExpressiveShapeLoader(
                            size: 48,
                            color: cs.primary,
                          ),
                        );
                      }

                      final queueItems = snapshot.data ?? [];

                      if (queueItems.isEmpty) {
                        return Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.published_with_changes_rounded,
                                size: 48,
                                color: cs.primary,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Queue is clear',
                                style: GoogleFonts.inter(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: cs.onSurface,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'No pending or reported reviews requiring triage.',
                                style: GoogleFonts.inter(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        );
                      }

                      return ListView.separated(
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
                        itemCount: queueItems.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, index) =>
                            _buildQueueCard(cs, queueItems[index]),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQueueCard(ColorScheme cs, HonestReview review) {
    final List<String> flagReasons = [];
    if (review.flaggedForNamedIndividual) {
      flagReasons.add('Named individual');
    }
    if (review.flaggedForCoordination) {
      flagReasons.add('Coordination spike');
    }
    if (review.reportCount > 0) {
      flagReasons.add('${review.reportCount} report(s)');
    }
    if (review.status == ReviewStatus.hidden) {
      flagReasons.add('Auto-hidden');
    }

    final isPending = review.status == ReviewStatus.pending;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: M3Shapes.fullRadius,
                ),
                child: Text(
                  review.collegeId.toUpperCase(),
                  style: GoogleFonts.inter(
                    color: cs.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                    fontSize: 11.5,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: isPending ? cs.tertiaryContainer : cs.errorContainer,
                  borderRadius: M3Shapes.fullRadius,
                ),
                child: Text(
                  review.status.name.toUpperCase(),
                  style: GoogleFonts.inter(
                    color: isPending
                        ? cs.onTertiaryContainer
                        : cs.onErrorContainer,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '${review.overallRating} ★',
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                  color: cs.primary,
                ),
              ),
            ],
          ),
          if (flagReasons.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: flagReasons.map((reason) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: cs.errorContainer.withValues(alpha: 0.75),
                    borderRadius: M3Shapes.fullRadius,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: cs.onErrorContainer,
                        size: 13,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        reason,
                        style: GoogleFonts.inter(
                          color: cs.onErrorContainer,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                'Author: ${review.authorAccountId.substring(0, review.authorAccountId.length > 8 ? 8 : review.authorAccountId.length)}...',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'Age: ${review.authorAccountAgeHours}h',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: review.isNewAccount ? cs.error : cs.onSurfaceVariant,
                  fontWeight:
                      review.isNewAccount ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
              const Spacer(),
              Text(
                DateFormat('MMM d, HH:mm').format(review.createdAt),
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              review.comment,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                color: cs.onSurface,
                height: 1.45,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await _reviewService.approveReview(review.id);
                    if (mounted) {
                      showUtopiaSnackBar(
                        context,
                        message: 'Review approved & published',
                        tone: UtopiaSnackBarTone.success,
                      );
                    }
                  },
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                  label: Text(
                    'Approve',
                    style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: cs.primary,
                    side: BorderSide(color: cs.primary.withValues(alpha: 0.5)),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () async {
                    await _reviewService.removeReview(
                      review.id,
                      review.authorAccountId,
                    );
                    if (mounted) {
                      showUtopiaSnackBar(
                        context,
                        message: 'Review removed & author violation recorded',
                        tone: UtopiaSnackBarTone.info,
                      );
                    }
                  },
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: Text(
                    'Remove',
                    style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.error,
                    foregroundColor: cs.onError,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
