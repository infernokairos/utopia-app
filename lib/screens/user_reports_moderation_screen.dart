import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/moderation_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/moderation_dialogs.dart';
import '../widgets/utopia_snackbar.dart';
import 'user_moderation_screen.dart';
import 'user_profile_screen.dart';

enum _UserReportFilter { openOnly, all }

class UserReportsModerationScreen extends StatefulWidget {
  final bool isSuperUser;
  const UserReportsModerationScreen({super.key, this.isSuperUser = true});

  @override
  State<UserReportsModerationScreen> createState() =>
      _UserReportsModerationScreenState();
}

class _UserReportsModerationScreenState
    extends State<UserReportsModerationScreen> {
  _UserReportFilter _filter = _UserReportFilter.openOnly;
  final Set<String> _busyIds = {};

  Future<void> _updateStatus(UserReportRecord report, String status) async {
    if (_busyIds.contains(report.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _busyIds.add(report.id));
    try {
      await ModerationService.instance.resolveUserReport(
        reportId: report.id,
        status: status,
      );
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: status == 'dismissed'
              ? 'Report dismissed'
              : 'Report marked resolved',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to update report: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(report.id));
    }
  }

  Future<void> _muteChatAndResolve(UserReportRecord report) async {
    final banned = await showCampusChatBanDialog(
      context,
      targetUid: report.reportedUid,
      targetName: report.reportedName,
      initialReason: report.reason,
    );
    if (banned && report.isOpen) {
      await ModerationService.instance.resolveUserReport(
        reportId: report.id,
        status: 'resolved',
        note: 'Restricted from Campus Chat',
      );
    }
  }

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
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            text: 'user reports',
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -1.0,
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
                ),
                Expanded(
                  child: StreamBuilder<List<UserReportRecord>>(
                    stream: ModerationService.instance.streamUserReports(),
                    builder: (context, snap) {
                      if (snap.connectionState == ConnectionState.waiting &&
                          !snap.hasData) {
                        return Center(
                          child: M3ExpressiveShapeLoader(
                            size: 64,
                            color: cs.primary,
                          ),
                        );
                      }

                      final allReports = snap.data ?? const [];
                      final openCount =
                          allReports.where((r) => r.isOpen).length;
                      final visible = _filter == _UserReportFilter.openOnly
                          ? allReports.where((r) => r.isOpen).toList()
                          : allReports;

                      return Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                            child: Row(
                              children: [
                                _ReportFilterPill(
                                  label: 'Open ($openCount)',
                                  selected:
                                      _filter == _UserReportFilter.openOnly,
                                  onTap: () => setState(
                                    () => _filter = _UserReportFilter.openOnly,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _ReportFilterPill(
                                  label: 'All (${allReports.length})',
                                  selected: _filter == _UserReportFilter.all,
                                  onTap: () => setState(
                                    () => _filter = _UserReportFilter.all,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: visible.isEmpty
                                ? Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.outlined_flag_rounded,
                                          size: 46,
                                          color: cs.primary,
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          'No user reports',
                                          style: GoogleFonts.inter(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w700,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          _filter == _UserReportFilter.openOnly
                                              ? 'Profile reports from People will appear here.'
                                              : 'No submitted profile reports yet.',
                                          style: GoogleFonts.inter(
                                            color: cs.onSurfaceVariant,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : ListView.separated(
                                    physics: const BouncingScrollPhysics(),
                                    padding: const EdgeInsets.fromLTRB(
                                      20,
                                      4,
                                      20,
                                      32,
                                    ),
                                    itemCount: visible.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(height: 12),
                                    itemBuilder: (context, index) =>
                                        _buildReportCard(cs, visible[index]),
                                  ),
                          ),
                        ],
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

  Widget _buildReportCard(ColorScheme cs, UserReportRecord report) {
    final busy = _busyIds.contains(report.id);
    final photo = report.reportedPhotoUrl ?? '';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: cs.primaryContainer,
                backgroundImage:
                    photo.isNotEmpty ? CachedNetworkImageProvider(photo) : null,
                child: photo.isEmpty
                    ? Text(
                        report.reportedName.isNotEmpty
                            ? report.reportedName[0].toUpperCase()
                            : '?',
                        style: GoogleFonts.inter(
                          color: cs.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      report.reportedName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      [
                        if (report.reportedRollNumber.isNotEmpty)
                          report.reportedRollNumber,
                        if (report.reportedUniversityId.isNotEmpty)
                          report.reportedUniversityId.toUpperCase(),
                        formatModerationTimestamp(report.createdAt),
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              _statusPill(cs, report.status),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: cs.errorContainer,
                  borderRadius: M3Shapes.fullRadius,
                ),
                child: Text(
                  report.reason,
                  style: GoogleFonts.inter(
                    color: cs.onErrorContainer,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: M3Shapes.fullRadius,
                ),
                child: Text(
                  'By ${report.reporterName}',
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          if (report.details.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              report.details,
              style: GoogleFonts.inter(
                color: cs.onSurface,
                fontSize: 13.5,
                height: 1.45,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  buildForwardRoute(
                    UserProfileScreen(
                      uid: report.reportedUid,
                      displayName: report.reportedName,
                      email: report.reportedEmail,
                      photoUrl: report.reportedPhotoUrl,
                    ),
                  ),
                ),
                icon: const Icon(Icons.person_outline_rounded, size: 16),
                label: const Text('Profile'),
                style: OutlinedButton.styleFrom(
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _muteChatAndResolve(report),
                icon: const Icon(Icons.speaker_notes_off_outlined, size: 16),
                label: const Text('Mute chat'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: cs.error,
                  side: BorderSide(color: cs.error.withValues(alpha: 0.4)),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  buildForwardRoute(
                    UserModerationScreen(
                      isSuperUser: widget.isSuperUser,
                      initialQuery: report.reportedUid,
                    ),
                  ),
                ),
                icon: const Icon(Icons.manage_accounts_outlined, size: 16),
                label: const Text('All controls'),
                style: OutlinedButton.styleFrom(
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
              ),
              if (report.isOpen) ...[
                FilledButton.tonal(
                  onPressed: busy
                      ? null
                      : () => _updateStatus(report, 'resolved'),
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                  ),
                  child: const Text('Resolve'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => _updateStatus(report, 'dismissed'),
                  child: const Text('Dismiss'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusPill(ColorScheme cs, String status) {
    final isOpen = status == 'open';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isOpen ? cs.primaryContainer : cs.surfaceContainerHigh,
        borderRadius: M3Shapes.fullRadius,
      ),
      child: Text(
        isOpen ? 'Open' : (status == 'dismissed' ? 'Dismissed' : 'Resolved'),
        style: GoogleFonts.inter(
          color: isOpen ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ReportFilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ReportFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: M3Shapes.fullRadius,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? cs.primaryContainer : cs.surfaceContainer,
          borderRadius: M3Shapes.fullRadius,
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
