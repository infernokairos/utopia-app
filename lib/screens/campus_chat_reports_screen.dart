import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/uni_chat_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/moderation_dialogs.dart';
import '../widgets/utopia_snackbar.dart';

enum _ChatReportFilter { openOnly, all }

class CampusChatReportsScreen extends StatefulWidget {
  final bool isSuperUser;
  const CampusChatReportsScreen({super.key, this.isSuperUser = true});

  @override
  State<CampusChatReportsScreen> createState() =>
      _CampusChatReportsScreenState();
}

class _CampusChatReportsScreenState extends State<CampusChatReportsScreen> {
  final UniChatService _chatService = UniChatService();
  _ChatReportFilter _filter = _ChatReportFilter.openOnly;
  final Set<String> _busyIds = {};

  Future<void> _toggleHidden(CampusChatReportRecord report, bool hide) async {
    if (_busyIds.contains(report.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _busyIds.add(report.id));
    try {
      await _chatService.setReportedMessageHidden(report: report, hide: hide);
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: hide
              ? 'Message hidden from Campus Chat'
              : 'Message restored to Campus Chat',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to update message: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(report.id));
    }
  }

  Future<void> _deleteMessage(CampusChatReportRecord report) async {
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cs.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        title: const Text('Delete reported message?'),
        content: const Text(
          'This removes the message from Campus Chat permanently.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || _busyIds.contains(report.id)) return;

    setState(() => _busyIds.add(report.id));
    try {
      await _chatService.deleteReportedMessage(report);
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Reported message deleted',
          tone: UtopiaSnackBarTone.info,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to delete message: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(report.id));
    }
  }

  Future<void> _dismissReport(CampusChatReportRecord report) async {
    if (_busyIds.contains(report.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _busyIds.add(report.id));
    try {
      await _chatService.resolveCampusChatReport(
        reportId: report.id,
        status: 'dismissed',
      );
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Report dismissed',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to dismiss report: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(report.id));
    }
  }

  Future<void> _banSender(CampusChatReportRecord report) async {
    if (report.senderId.isEmpty || report.senderId == 'luna_ai') return;
    final banned = await showCampusChatBanDialog(
      context,
      targetUid: report.senderId,
      targetName: report.senderName,
      initialReason: report.reason,
    );
    if (banned && report.isOpen) {
      await _chatService.resolveCampusChatReport(
        reportId: report.id,
        status: 'resolved',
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
                            text: 'chat reports',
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
                  child: StreamBuilder<List<CampusChatReportRecord>>(
                    stream: _chatService.streamCampusChatReports(),
                    builder: (context, snap) {
                      if (snap.connectionState == ConnectionState.waiting &&
                          !snap.hasData) {
                        return Center(
                          child: M3ExpressiveShapeLoader(
                            size: 48,
                            color: cs.primary,
                          ),
                        );
                      }

                      final allReports = snap.data ?? const [];
                      final openCount =
                          allReports.where((r) => r.isOpen).length;
                      final visible = _filter == _ChatReportFilter.openOnly
                          ? allReports.where((r) => r.isOpen).toList()
                          : allReports;

                      return Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                            child: Row(
                              children: [
                                _FilterPill(
                                  label: 'Open ($openCount)',
                                  selected:
                                      _filter == _ChatReportFilter.openOnly,
                                  onTap: () => setState(
                                    () => _filter = _ChatReportFilter.openOnly,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _FilterPill(
                                  label: 'All (${allReports.length})',
                                  selected: _filter == _ChatReportFilter.all,
                                  onTap: () => setState(
                                    () => _filter = _ChatReportFilter.all,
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
                                          Icons.chat_bubble_outline_rounded,
                                          size: 46,
                                          color: cs.primary,
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          'No chat message reports',
                                          style: GoogleFonts.inter(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w700,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          'Reported Campus Chat messages will appear here.',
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
                                        _buildCard(cs, visible[index]),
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

  Widget _buildCard(ColorScheme cs, CampusChatReportRecord report) {
    final busy = _busyIds.contains(report.id);
    final hasMessageText = report.messageText.isNotEmpty;
    final attachmentLabel = report.mediaType.isNotEmpty
        ? (report.fileName.isNotEmpty
            ? '[${report.mediaType}: ${report.fileName}]'
            : '[${report.mediaType} attachment]')
        : '';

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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      report.senderName,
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
                        report.universityId.toUpperCase(),
                        'Reported by ${report.reporterName}',
                        formatModerationTimestamp(report.createdAt),
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: report.isOpen
                      ? cs.primaryContainer
                      : cs.surfaceContainerHigh,
                  borderRadius: M3Shapes.fullRadius,
                ),
                child: Text(
                  report.isOpen
                      ? 'Open'
                      : (report.status == 'dismissed'
                          ? 'Dismissed'
                          : 'Resolved'),
                  style: GoogleFonts.inter(
                    color: report.isOpen
                        ? cs.onPrimaryContainer
                        : cs.onSurfaceVariant,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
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
              if (report.messageHidden)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: cs.tertiaryContainer,
                    borderRadius: M3Shapes.fullRadius,
                  ),
                  child: Text(
                    'Hidden in chat',
                    style: GoogleFonts.inter(
                      color: cs.onTertiaryContainer,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              [
                if (hasMessageText) report.messageText,
                if (attachmentLabel.isNotEmpty) attachmentLabel,
                if (!hasMessageText && attachmentLabel.isEmpty)
                  '(Message content unavailable)',
              ].join('\n'),
              style: GoogleFonts.inter(
                color: cs.onSurface,
                fontSize: 13.5,
                height: 1.4,
              ),
            ),
          ),
          if (report.details.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Note: ${report.details}',
              style: GoogleFonts.inter(
                color: cs.onSurfaceVariant,
                fontSize: 12.5,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                onPressed: busy
                    ? null
                    : () => _toggleHidden(report, !report.messageHidden),
                style: FilledButton.styleFrom(
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                ),
                child: Text(report.messageHidden ? 'Unhide' : 'Hide message'),
              ),
              if (report.senderId.isNotEmpty && report.senderId != 'luna_ai')
                OutlinedButton.icon(
                  onPressed: busy ? null : () => _banSender(report),
                  icon: const Icon(Icons.speaker_notes_off_outlined, size: 16),
                  label: const Text('Mute sender'),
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
                onPressed: busy ? null : () => _deleteMessage(report),
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label: const Text('Delete'),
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
              if (report.isOpen)
                TextButton(
                  onPressed: busy ? null : () => _dismissReport(report),
                  child: const Text('Dismiss'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({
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
