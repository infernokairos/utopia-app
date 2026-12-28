import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/attendance_service.dart';
import '../services/email_service.dart';
import 'utopia_snackbar.dart';

Future<void> showAttendanceFailureReportDialog(
  BuildContext context, {
  required AttendanceFailure failure,
  VoidCallback? onRetry,
  VoidCallback? onEditCredentials,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => _AttendanceFailureReportDialog(
      failure: failure,
      onRetry: onRetry,
      onEditCredentials: onEditCredentials,
    ),
  );
}

class _AttendanceFailureReportDialog extends StatefulWidget {
  const _AttendanceFailureReportDialog({
    required this.failure,
    this.onRetry,
    this.onEditCredentials,
  });

  final AttendanceFailure failure;
  final VoidCallback? onRetry;
  final VoidCallback? onEditCredentials;

  @override
  State<_AttendanceFailureReportDialog> createState() =>
      _AttendanceFailureReportDialogState();
}

class _AttendanceFailureReportDialogState
    extends State<_AttendanceFailureReportDialog> {
  bool _sendingMail = false;
  bool _mailSent = false;

  IconData _iconForCategory(AttendanceErrorCategory category) {
    return switch (category) {
      AttendanceErrorCategory.noInternet => Icons.wifi_off_rounded,
      AttendanceErrorCategory.portalTimeout => Icons.schedule_rounded,
      AttendanceErrorCategory.portalUnreachable => Icons.cloud_off_rounded,
      AttendanceErrorCategory.serverError => Icons.dns_rounded,
      AttendanceErrorCategory.invalidCredentials => Icons.lock_outline_rounded,
      AttendanceErrorCategory.authFlowError => Icons.verified_user_outlined,
      AttendanceErrorCategory.dataFormatError => Icons.table_chart_outlined,
      AttendanceErrorCategory.cancelled => Icons.cancel_outlined,
      AttendanceErrorCategory.unknown => Icons.error_outline_rounded,
    };
  }

  Future<void> _sendReportMail() async {
    if (_sendingMail || _mailSent) return;
    setState(() => _sendingMail = true);

    String userName = 'Student';
    String userEmail = 'noreply@utopia.app';
    try {
      final user = FirebaseAuth.instance.currentUser;
      if ((user?.displayName ?? '').trim().isNotEmpty) {
        userName = user!.displayName!.trim();
      }
      if ((user?.email ?? '').trim().isNotEmpty) {
        userEmail = user!.email!.trim();
      }
    } catch (_) {}

    final failure = widget.failure;
    final subject =
        'Attendance Failure: ${failure.title} (${failure.college.toUpperCase()})';
    final reportText = failure.toCopyableReport();

    try {
      final emailService = EmailService();
      final result = await emailService.sendIssueReportDetailed(
        userName: userName,
        userEmail: userEmail,
        title: subject,
        description: reportText,
        imageUrls: 'Attendance Failure Report',
      );

      if (!mounted) return;
      if (result.success) {
        setState(() => _mailSent = true);
        showUtopiaSnackBar(
          context,
          message: 'Report sent to developer mail',
          tone: UtopiaSnackBarTone.success,
        );
        return;
      }

      showUtopiaSnackBar(
        context,
        message: result.errorMessage ?? 'Could not send report mail',
        tone: UtopiaSnackBarTone.error,
      );
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to send mail: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _sendingMail = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final failure = widget.failure;
    final isWarningTone =
        failure.category == AttendanceErrorCategory.portalTimeout ||
        failure.category == AttendanceErrorCategory.authFlowError;
    final accent = isWarningTone ? const Color(0xFFF59E0B) : cs.error;

    return Dialog(
      backgroundColor: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _iconForCategory(failure.category),
                      color: accent,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            failure.categoryLabel,
                            style: GoogleFonts.inter(
                              color: accent,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          failure.title,
                          style: GoogleFonts.outfit(
                            color: cs.onSurface,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      color: cs.onSurfaceVariant,
                      size: 20,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                failure.summary,
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 13.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.lightbulb_outline_rounded,
                      size: 17,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'What you can do',
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            failure.suggestion,
                            style: GoogleFonts.inter(
                              color: cs.onSurfaceVariant,
                              fontSize: 12.5,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: (_sendingMail || _mailSent)
                        ? null
                        : _sendReportMail,
                    icon: _sendingMail
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: cs.primary,
                            ),
                          )
                        : Icon(
                            _mailSent
                                ? Icons.check_circle_outline_rounded
                                : Icons.mail_outline_rounded,
                            size: 15,
                          ),
                    label: Text(
                      _mailSent
                          ? 'Sent'
                          : (_sendingMail ? 'Sending...' : 'Send Report'),
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (failure.isCredentialIssue &&
                      widget.onEditCredentials != null)
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onEditCredentials!();
                      },
                      icon: const Icon(Icons.edit_rounded, size: 16),
                      label: Text(
                        'Edit login',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                      ),
                    )
                  else if (widget.onRetry != null)
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onRetry!();
                      },
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: Text(
                        'Try again',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                      ),
                    )
                  else
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        'Got it',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
