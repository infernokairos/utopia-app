import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/moderation_service.dart';
import '../theme/m3_expressive_theme.dart';
import 'utopia_snackbar.dart';

const List<String> kUserReportReasons = [
  'Harassment or bullying',
  'Spam or scam',
  'Inappropriate profile or bio',
  'Impersonation or fake account',
  'Hate speech or abuse',
  'Other',
];

/// Opens a calm Material 3 bottom sheet to report a user's public profile.
Future<bool?> showReportUserSheet(
  BuildContext context, {
  required String reportedUid,
  required String reportedName,
  String reportedEmail = '',
  String reportedRollNumber = '',
  String reportedUniversityId = '',
  String? reportedPhotoUrl,
}) async {
  HapticFeedback.selectionClick();

  String selectedReason = kUserReportReasons.first;
  final detailsController = TextEditingController();
  bool submitting = false;
  String? errorMessage;

  final submitted = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                12,
                20,
                MediaQuery.of(sheetCtx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: cs.outlineVariant.withValues(alpha: 0.7),
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Icon(
                          Icons.flag_outlined,
                          color: cs.onSurfaceVariant,
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Report $reportedName',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Reports are sent to Admins and Superusers for review.',
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: kUserReportReasons.map((reason) {
                        final selected = selectedReason == reason;
                        return ChoiceChip(
                          label: Text(reason),
                          selected: selected,
                          onSelected: submitting
                              ? null
                              : (_) => setSheetState(
                                    () => selectedReason = reason,
                                  ),
                          selectedColor: cs.errorContainer,
                          labelStyle: GoogleFonts.inter(
                            color: selected ? cs.onErrorContainer : cs.onSurface,
                            fontSize: 13,
                            fontWeight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                          ),
                          side: BorderSide(
                            color: selected
                                ? cs.error.withValues(alpha: 0.5)
                                : cs.outlineVariant.withValues(alpha: 0.5),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: detailsController,
                      enabled: !submitting,
                      maxLines: 3,
                      maxLength: 240,
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 14,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Additional details (optional)',
                        hintStyle: GoogleFonts.inter(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                          fontSize: 13.5,
                        ),
                        filled: true,
                        fillColor: cs.surfaceContainerHigh,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.all(14),
                      ),
                    ),
                    if (errorMessage != null) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: cs.errorContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          errorMessage!,
                          style: GoogleFonts.inter(
                            color: cs.onErrorContainer,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: submitting
                            ? null
                            : () async {
                                setSheetState(() {
                                  submitting = true;
                                  errorMessage = null;
                                });
                                try {
                                  final created = await ModerationService
                                      .instance
                                      .submitUserReport(
                                    reportedUid: reportedUid,
                                    reportedName: reportedName,
                                    reportedEmail: reportedEmail,
                                    reportedRollNumber: reportedRollNumber,
                                    reportedUniversityId: reportedUniversityId,
                                    reportedPhotoUrl: reportedPhotoUrl,
                                    reason: selectedReason,
                                    details: detailsController.text,
                                  );
                                  if (sheetCtx.mounted) {
                                    Navigator.pop(sheetCtx, created);
                                  }
                                } catch (e) {
                                  if (sheetCtx.mounted) {
                                    setSheetState(() {
                                      submitting = false;
                                      errorMessage = e
                                          .toString()
                                          .replaceFirst('Bad state: ', '');
                                    });
                                  }
                                }
                              },
                        style: FilledButton.styleFrom(
                          backgroundColor: cs.error,
                          foregroundColor: cs.onError,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: submitting
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  color: cs.onError,
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Submit report'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );

  detailsController.dispose();

  if (context.mounted && submitted != null) {
    showUtopiaSnackBar(
      context,
      message: submitted
          ? 'Report submitted. Moderators will review this profile.'
          : 'You already have an open report for $reportedName.',
      tone: submitted ? UtopiaSnackBarTone.success : UtopiaSnackBarTone.info,
    );
  }
  return submitted;
}
