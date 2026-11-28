import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/academic_resource_model.dart';
import '../services/academics_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/academics_widgets.dart';
import '../widgets/app_motion.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/utopia_snackbar.dart';
import 'academic_resource_detail_screen.dart';

enum _ModerationFilter { hiddenOnly, allModerated }

/// Superuser Panel Moderation Queue for Academic Resources.
///
/// Displays auto-hidden (5+ reports) and flagged items as an easily
/// switchable list so Superusers can toggle visibility ON/OFF instantaneously,
/// inspect report reasons, preview contents, or permanently remove spam.
class AcademicsModerationScreen extends StatefulWidget {
  const AcademicsModerationScreen({super.key});

  @override
  State<AcademicsModerationScreen> createState() =>
      _AcademicsModerationScreenState();
}

class _AcademicsModerationScreenState extends State<AcademicsModerationScreen> {
  final _service = AcademicsService.instance;
  _ModerationFilter _filter = _ModerationFilter.hiddenOnly;
  final Set<String> _busyIds = {};

  Future<void> _toggleVisibility(AcademicResource item, bool hide) async {
    if (_busyIds.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _busyIds.add(item.id));
    try {
      await _service.setResourceVisibility(resource: item, hide: hide);
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: hide
              ? '"${item.title}" hidden from students'
              : '"${item.title}" is now visible to students',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to update visibility: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(item.id));
    }
  }

  Future<void> _inspectReports(AcademicResource item) async {
    final cs = Theme.of(context).colorScheme;
    final reports = await _service.fetchReportsForResource(item.id);
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
        ),
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: M3Shapes.fullRadius,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Reports for "${item.title}"',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${reports.length} recorded report(s) • ${item.branch} Sem ${item.semester}',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            if (reports.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  item.hiddenReason ?? 'No individual report entries found.',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: reports.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final r = reports[idx];
                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  r.reason,
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: cs.error,
                                  ),
                                ),
                              ),
                              Text(
                                formatRelativeTimeShort(r.createdAt),
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          if (r.details.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              r.details,
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                color: cs.onSurface,
                              ),
                            ),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            'Reporter: ${r.reporterName}',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(AcademicResource item) async {
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete permanently?'),
        content: Text(
          'Permanently delete "${item.title}"? This cannot be undone.',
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
    if (ok != true) return;
    await _service.deleteResource(item.id);
    if (mounted) {
      showUtopiaSnackBar(
        context,
        message: 'Deleted "${item.title}"',
        tone: UtopiaSnackBarTone.info,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerLowest,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          'Academics Moderation',
          style: GoogleFonts.inter(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            color: cs.onSurface,
          ),
        ),
      ),
      body: SafeArea(
        child: StreamBuilder<List<AcademicResource>>(
          stream: _service.streamModerationQueue(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(
                child: M3ExpressiveShapeLoader(
                  size: 56,
                  label: 'Loading hidden academic items...',
                ),
              );
            }

            final allQueue = snapshot.data ?? [];
            final hiddenItems = allQueue.where((r) => r.isHidden).toList();
            final autoHiddenCount =
                hiddenItems.where((r) => r.autoHidden).length;
            final visibleList = _filter == _ModerationFilter.hiddenOnly
                ? hiddenItems
                : allQueue;

            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  children: [
                    // Summary + Easy Tab Toggle
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainer,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _MetricTile(
                                    label: 'Hidden',
                                    value: '${hiddenItems.length}',
                                    highlight: cs.error,
                                  ),
                                ),
                                Expanded(
                                  child: _MetricTile(
                                    label: 'Auto-Hidden (5+)',
                                    value: '$autoHiddenCount',
                                    highlight: cs.primary,
                                  ),
                                ),
                                Expanded(
                                  child: _MetricTile(
                                    label: 'All Flagged',
                                    value: '${allQueue.length}',
                                    highlight: cs.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainer,
                              borderRadius: M3Shapes.fullRadius,
                            ),
                            child: Row(
                              children: [
                                _ModTab(
                                  label: 'Hidden (${hiddenItems.length})',
                                  selected:
                                      _filter == _ModerationFilter.hiddenOnly,
                                  onTap: () => setState(
                                    () =>
                                        _filter = _ModerationFilter.hiddenOnly,
                                  ),
                                ),
                                _ModTab(
                                  label: 'All Moderated (${allQueue.length})',
                                  selected: _filter ==
                                      _ModerationFilter.allModerated,
                                  onTap: () => setState(
                                    () => _filter =
                                        _ModerationFilter.allModerated,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    Expanded(
                      child: visibleList.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.verified_outlined,
                                      size: 48,
                                      color: cs.primary,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      'No hidden academic resources',
                                      style: GoogleFonts.inter(
                                        fontSize: 16.5,
                                        fontWeight: FontWeight.w700,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Items reaching 5 reports appear here automatically so you can unhide or remove them.',
                                      textAlign: TextAlign.center,
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
                              itemCount: visibleList.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (context, index) {
                                final item = visibleList[index];
                                final busy = _busyIds.contains(item.id);
                                final (bg, fg) =
                                    colorsForAcademicType(cs, item.type);

                                return Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainer,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Container(
                                            width: 42,
                                            height: 42,
                                            decoration: BoxDecoration(
                                              color: bg,
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            child: Icon(
                                              iconForAcademicResource(item),
                                              color: fg,
                                              size: 21,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 4,
                                                  children: [
                                                    _StatusChip(
                                                      label: item.isHidden
                                                          ? (item.autoHidden
                                                              ? 'Auto-Hidden'
                                                              : 'Hidden')
                                                          : 'Visible',
                                                      bg: item.isHidden
                                                          ? cs.errorContainer
                                                          : cs.primaryContainer,
                                                      fg: item.isHidden
                                                          ? cs.onErrorContainer
                                                          : cs
                                                              .onPrimaryContainer,
                                                    ),
                                                    _StatusChip(
                                                      label:
                                                          '${item.totalReportCount} reports',
                                                      bg: cs
                                                          .surfaceContainerHigh,
                                                      fg: cs.onSurfaceVariant,
                                                    ),
                                                    _StatusChip(
                                                      label:
                                                          '${item.branch} • Sem ${item.semester}',
                                                      bg: cs
                                                          .surfaceContainerHigh,
                                                      fg: cs.onSurfaceVariant,
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 8),
                                                Text(
                                                  item.title,
                                                  style: GoogleFonts.inter(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w700,
                                                    color: cs.onSurface,
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  'Uploaded by ${item.uploaderName} • ${formatRelativeTimeShort(item.createdAt)}',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 12,
                                                    color: cs.onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          // Easy Switch: Toggle ON = Visible, OFF = Hidden (or Hidden switch)
                                          Column(
                                            children: [
                                              if (busy)
                                                const SizedBox(
                                                  width: 44,
                                                  height: 36,
                                                  child: Center(
                                                    child:
                                                        M3ExpressiveShapeLoader(
                                                      size: 24,
                                                      showContainer: false,
                                                    ),
                                                  ),
                                                )
                                              else
                                                Switch.adaptive(
                                                  value: !item.isHidden,
                                                  activeTrackColor: cs.primary,
                                                  onChanged: (makeVisible) =>
                                                      _toggleVisibility(
                                                    item,
                                                    !makeVisible,
                                                  ),
                                                ),
                                              Text(
                                                item.isHidden
                                                    ? 'Hidden'
                                                    : 'Visible',
                                                style: GoogleFonts.inter(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: item.isHidden
                                                      ? cs.error
                                                      : cs.primary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 12),
                                      Row(
                                        children: [
                                          TextButton.icon(
                                            onPressed: () =>
                                                _inspectReports(item),
                                            icon: const Icon(
                                              Icons.flag_outlined,
                                              size: 16,
                                            ),
                                            label: const Text('Report Reasons'),
                                            style: TextButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          ),
                                          TextButton.icon(
                                            onPressed: () => Navigator.push(
                                              context,
                                              buildForwardRoute(
                                                AcademicResourceDetailScreen(
                                                  resource: item,
                                                  isOfflineMode: false,
                                                ),
                                              ),
                                            ),
                                            icon: const Icon(
                                              Icons.visibility_outlined,
                                              size: 16,
                                            ),
                                            label: const Text('Preview'),
                                            style: TextButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          ),
                                          const Spacer(),
                                          IconButton(
                                            onPressed: () =>
                                                _confirmDelete(item),
                                            tooltip: 'Delete permanently',
                                            visualDensity:
                                                VisualDensity.compact,
                                            icon: Icon(
                                              Icons.delete_outline_rounded,
                                              color: cs.error,
                                              size: 20,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  final String label;
  final String value;
  final Color highlight;

  const _MetricTile({
    required this.label,
    required this.value,
    required this.highlight,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: GoogleFonts.robotoFlex(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: highlight,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _ModTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ModTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : Colors.transparent,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String label;
  final Color bg;
  final Color fg;

  const _StatusChip({
    required this.label,
    required this.bg,
    required this.fg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: M3Shapes.fullRadius,
      ),
      child: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
