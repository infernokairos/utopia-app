import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/attendance_service.dart';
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

class _AttendanceFailureReportDialog extends StatelessWidget {
  const _AttendanceFailureReportDialog({
    required this.failure,
    this.onRetry,
    this.onEditCredentials,
  });

  final AttendanceFailure failure;
  final VoidCallback? onRetry;
  final VoidCallback? onEditCredentials;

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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final net = failure.networkDetails;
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
              _ReportSection(
                title: 'WHAT WE CHECKED',
                rows: [
                  if (net != null)
                    _ReportRowData('Your internet', net.humanConnectionStatus),
                  _ReportRowData(
                    'College portal',
                    failure.humanPortalStatus,
                  ),
                  _ReportRowData('Stopped at', failure.stageLabel),
                  _ReportRowData('College', failure.college.toUpperCase()),
                ],
              ),
              const SizedBox(height: 12),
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
                children: [
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: failure.toCopyableReport()),
                      );
                      if (context.mounted) {
                        showUtopiaSnackBar(
                          context,
                          message: 'Details copied',
                          tone: UtopiaSnackBarTone.info,
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    label: Text(
                      'Copy',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (failure.isCredentialIssue && onEditCredentials != null)
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        onEditCredentials!();
                      },
                      icon: const Icon(Icons.edit_rounded, size: 16),
                      label: Text(
                        'Edit login',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                      ),
                    )
                  else if (onRetry != null)
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        onRetry!();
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

class _ReportRowData {
  const _ReportRowData(this.label, this.value);

  final String label;
  final String value;
}

class _ReportSection extends StatelessWidget {
  const _ReportSection({required this.title, required this.rows});

  final String title;
  final List<_ReportRowData> rows;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.inter(
              color: cs.onSurfaceVariant,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 6),
          for (int i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 96,
                  child: Text(
                    rows[i].label,
                    style: GoogleFonts.inter(
                      color: cs.onSurfaceVariant,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    rows[i].value,
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
