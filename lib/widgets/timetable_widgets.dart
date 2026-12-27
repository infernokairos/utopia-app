import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/user_timetable.dart';
import '../services/google_icon_service.dart';
import '../services/timetable_ai_service.dart';
import 'google_icon_picker.dart';
import 'utopia_snackbar.dart';

const List<String> kTimetableDayKeys = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/// Theme-synchronized visual tokens for Timetable chrome & presentation.
/// Individual subject cards keep their own vivid palette colors.
class TimetableUiColors {
  final bool isDark;
  final Color bg;
  final Color surface;
  final Color surfaceElevated;
  final Color gridLine;
  final Color text;
  final Color textMuted;
  final Color nowColor;
  final Color onNow;
  final Color accent;
  final Color onAccent;

  const TimetableUiColors._({
    required this.isDark,
    required this.bg,
    required this.surface,
    required this.surfaceElevated,
    required this.gridLine,
    required this.text,
    required this.textMuted,
    required this.nowColor,
    required this.onNow,
    required this.accent,
    required this.onAccent,
  });

  factory TimetableUiColors.of(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return TimetableUiColors._(
      isDark: isDark,
      bg: theme.scaffoldBackgroundColor,
      surface: cs.surfaceContainerLow,
      surfaceElevated: cs.surfaceContainer,
      gridLine: cs.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.72),
      text: cs.onSurface,
      textMuted: cs.onSurfaceVariant,
      nowColor: cs.error,
      onNow: cs.onError,
      accent: cs.primary,
      onAccent: cs.onPrimary,
    );
  }
}

/// Formats a compact acronym fallback for dense week grid cells when no nickname exists.
String compactTimetableLabel(String rawName, TimetableSubjectMeta? meta) {
  final nick = meta?.nickname.trim() ?? '';
  if (nick.isNotEmpty) return nick;
  final trimmed = rawName.trim();
  if (trimmed.length <= 7) return trimmed;
  final words = trimmed
      .split(RegExp(r'[\s\-_]+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.length >= 2) {
    const skip = {'of', 'and', 'in', 'the', 'for', 'to', 'using', 'with', '&'};
    final initials = words
        .where((w) => !skip.contains(w.toLowerCase()))
        .take(4)
        .map((w) => w[0].toUpperCase())
        .join();
    if (initials.length >= 2) return initials;
  }
  return trimmed.substring(0, 6);
}

/// Resolved time block for a single class or merged consecutive periods of the same subject.
class TimetableBlock {
  final String subject;
  final int startMinutes;
  final int endMinutes;
  final int firstPeriod;
  final int lastPeriod;

  const TimetableBlock({
    required this.subject,
    required this.startMinutes,
    required this.endMinutes,
    required this.firstPeriod,
    required this.lastPeriod,
  });

  int get durationMinutes => math.max(15, endMinutes - startMinutes);

  String get periodTag =>
      firstPeriod == lastPeriod ? 'P$firstPeriod' : 'P$firstPeriod–$lastPeriod';

  String get timeRangeLabel =>
      '${formatMinutesAsClock(startMinutes)} – ${formatMinutesAsClock(endMinutes)}';
}

/// Builds merged, chronologically sorted, time-positioned blocks for [dayKey] from [timetable].
List<TimetableBlock> buildDayTimelineBlocks(
  UserTimetable timetable,
  String dayKey, {
  bool mergeConsecutive = true,
}) {
  final dayData = timetable.week.firstWhere(
    (d) => d.day.toLowerCase().startsWith(dayKey.toLowerCase()),
    orElse: () => const TimetableDay(day: '', slots: []),
  );

  final resolvedPeriods = resolveSchedulePeriods(timetable.periods);
  final rawBlocks = <TimetableBlock>[];
  var fallbackCursor =
      resolvedPeriods.isNotEmpty ? resolvedPeriods.last.$2 : (9 * 60 + 30);

  for (int i = 0; i < dayData.slots.length; i++) {
    final subject = dayData.slots[i].trim();
    final period = i < timetable.periods.length ? timetable.periods[i] : null;
    final int startMin;
    final int endMin;
    if (i < resolvedPeriods.length) {
      startMin = resolvedPeriods[i].$1;
      endMin = resolvedPeriods[i].$2;
    } else {
      startMin = fallbackCursor;
      endMin = startMin + 50;
      fallbackCursor = endMin;
    }

    if (subject.isEmpty || subject.toLowerCase() == 'free') {
      continue;
    }

    final pNum = period?.period ?? (i + 1);
    rawBlocks.add(
      TimetableBlock(
        subject: subject,
        startMinutes: startMin,
        endMinutes: endMin,
        firstPeriod: pNum,
        lastPeriod: pNum,
      ),
    );
  }

  rawBlocks.sort((a, b) {
    final cmp = a.startMinutes.compareTo(b.startMinutes);
    return cmp != 0 ? cmp : a.firstPeriod.compareTo(b.firstPeriod);
  });

  if (!mergeConsecutive) return rawBlocks;

  final merged = <TimetableBlock>[];
  for (final block in rawBlocks) {
    final gap =
        merged.isEmpty ? 999 : (block.startMinutes - merged.last.endMinutes);
    if (merged.isNotEmpty &&
        areTimetableSubjectsEquivalent(
          merged.last.subject,
          block.subject,
          metaA: timetable.metaForSubject(merged.last.subject),
          metaB: timetable.metaForSubject(block.subject),
        ) &&
        gap >= -5 &&
        gap <= 20) {
      final prev = merged.removeLast();
      merged.add(
        TimetableBlock(
          subject: prev.subject,
          startMinutes: prev.startMinutes,
          endMinutes: math.max(prev.endMinutes, block.endMinutes),
          firstPeriod: prev.firstPeriod,
          lastPeriod: block.lastPeriod,
        ),
      );
    } else {
      merged.add(block);
    }
  }
  return merged;
}

/// Computes unified [minMinutes, maxMinutes] bounds across [timetable].
(int, int) computeScheduleHourBounds(UserTimetable timetable) {
  final resolved = resolveSchedulePeriods(timetable.periods);
  int? minStart;
  int? maxEnd;

  for (final (s, e) in resolved) {
    minStart = minStart == null ? s : math.min(minStart, s);
    maxEnd = maxEnd == null ? e : math.max(maxEnd, e);
  }

  final rawStart = minStart ?? (9 * 60);
  final rawEnd = maxEnd ?? (17 * 60);
  final startHourFloor = (rawStart ~/ 60) * 60;
  final endHourCeil = ((rawEnd + 59) ~/ 60) * 60;
  final safeEnd = math.max(startHourFloor + 120, endHourCeil);
  return (startHourFloor, math.min(23 * 60 + 59, safeEnd));
}

/// Small, vibrant subject pill used in public cards and summaries.
class TimetableSubjectPill extends StatelessWidget {
  final String label;
  final Color color;
  final bool compact;

  const TimetableSubjectPill({
    super.key,
    required this.label,
    required this.color,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 9 : 11,
        vertical: compact ? 4 : 5,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.22 : 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.36 : 0.28),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: compact ? 6 : 7,
            height: compact ? 6 : 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          SizedBox(width: compact ? 5 : 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: compact ? 11.5 : 12.5,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? Color.lerp(color, Colors.white, 0.45)!
                    : Color.lerp(color, Colors.black, 0.35)!,
                letterSpacing: -0.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Proportional Day Time-Block Timeline with vibrant cards & live NOW indicator line.
class TimetableDayTimeline extends StatefulWidget {
  final UserTimetable timetable;
  final String dayKey;
  final bool isToday;
  final void Function(TimetableBlock block)? onBlockTap;
  final DateTime? nowOverride;

  const TimetableDayTimeline({
    super.key,
    required this.timetable,
    required this.dayKey,
    required this.isToday,
    this.onBlockTap,
    this.nowOverride,
  });

  @override
  State<TimetableDayTimeline> createState() => _TimetableDayTimelineState();
}

class _TimetableDayTimelineState extends State<TimetableDayTimeline> {
  Timer? _ticker;
  late DateTime _now;

  @override
  void initState() {
    super.initState();
    _now = widget.nowOverride ?? DateTime.now();
    if (widget.nowOverride == null) {
      _ticker = Timer.periodic(const Duration(seconds: 15), (_) {
        if (mounted) setState(() => _now = DateTime.now());
      });
    }
  }

  @override
  void didUpdateWidget(TimetableDayTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    _now = widget.nowOverride ?? DateTime.now();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = TimetableUiColors.of(context);
    final blocks = buildDayTimelineBlocks(
      widget.timetable,
      widget.dayKey,
      mergeConsecutive: widget.timetable.mergeSamePeriods,
    );
    final nowMinutes = _now.hour * 60 + _now.minute;

    if (blocks.isEmpty) {
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 24),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: ui.surface,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wb_sunny_rounded, size: 34, color: ui.accent),
              const SizedBox(height: 10),
              Text(
                'No classes on ${widget.dayKey}',
                style: GoogleFonts.inter(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: ui.text,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final (rawStart, rawEnd) = computeScheduleHourBounds(widget.timetable);
    final firstBlockMin = blocks.first.startMinutes;
    final lastBlockMin = blocks.last.endMinutes;
    final startMin = math.min(rawStart, (firstBlockMin ~/ 60) * 60);
    final endMin = math.max(rawEnd, ((lastBlockMin + 59) ~/ 60) * 60);

    // 1.70 px per minute (~102 px per hour) gives room for precise boundary labels & 50m cards
    const double pxPerMin = 1.70;
    const double railWidth = 56.0;
    const double topPad = 14.0;
    const double bottomPad = 24.0;
    final double totalHeight =
        topPad + (endMin - startMin) * pxPerMin + bottomPad;

    // Active / Upcoming summary pill for Today (1 compact line)
    TimetableBlock? activeBlock;
    TimetableBlock? nextBlock;
    if (widget.isToday) {
      for (final b in blocks) {
        if (nowMinutes >= b.startMinutes && nowMinutes < b.endMinutes) {
          activeBlock = b;
          break;
        }
        if (b.startMinutes > nowMinutes && nextBlock == null) {
          nextBlock = b;
        }
      }
    }

    // Clamp NOW line inside visible canvas if Today, so it's always visible even after hours
    final bool nowInBounds =
        widget.isToday && nowMinutes >= startMin && nowMinutes <= endMin;
    final double? nowY = widget.isToday
        ? topPad +
            (nowMinutes.clamp(startMin, endMin) - startMin) * pxPerMin
        : null;

    final startHour = startMin ~/ 60;
    final endHour = (endMin + 59) ~/ 60;

    // Exact period start/end boundary minutes (e.g. 9:30a, 10:20a, 11:10a)
    final boundarySet = <int>{};
    for (final b in blocks) {
      boundarySet.add(b.startMinutes);
      boundarySet.add(b.endMinutes);
    }
    final sortedBoundaries = boundarySet.toList()..sort();
    final visibleBoundaries = <int>[];
    for (final m in sortedBoundaries) {
      if (visibleBoundaries.isEmpty ||
          (m - visibleBoundaries.last) * pxPerMin >= 15.0) {
        visibleBoundaries.add(m);
      }
    }

    bool overlapsNow(double y) => nowY != null && (y - nowY).abs() < 16.0;
    bool overlapsBoundary(int minutes) {
      final y = topPad + (minutes - startMin) * pxPerMin;
      return visibleBoundaries.any(
        (b) => ((topPad + (b - startMin) * pxPerMin) - y).abs() < 20.0,
      );
    }

    return Column(
      children: [
        if (widget.isToday && (activeBlock != null || nextBlock != null))
          _buildLiveStatusStrip(
            ui: ui,
            active: activeBlock,
            next: nextBlock,
            nowMinutes: nowMinutes,
          ),
        Expanded(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(14, 4, 16, 24),
            child: SizedBox(
              height: totalHeight,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Soft whole-hour markers & grid lines (hidden when colliding with exact boundary or NOW)
                  for (int h = startHour; h <= endHour; h++)
                    if (h * 60 >= startMin && h * 60 <= endMin)
                      Positioned(
                        top: topPad + (h * 60 - startMin) * pxPerMin - 8,
                        left: 0,
                        right: 0,
                        child: Row(
                          children: [
                            SizedBox(
                              width: railWidth,
                              child: (!overlapsBoundary(h * 60) &&
                                      !overlapsNow(
                                        topPad + (h * 60 - startMin) * pxPerMin,
                                      ))
                                  ? Text(
                                      formatMinutesAsClock(
                                        h * 60,
                                        compact: true,
                                      ),
                                      textAlign: TextAlign.right,
                                      style: GoogleFonts.inter(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w500,
                                        color: ui.textMuted.withValues(
                                          alpha: 0.68,
                                        ),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Container(
                                height: 1,
                                color: ui.gridLine.withValues(alpha: 0.55),
                              ),
                            ),
                          ],
                        ),
                      ),

                  // Exact class boundary time markers (e.g. 9:30a, 10:20a, 11:10a)
                  for (final m in visibleBoundaries)
                    if (!overlapsNow(topPad + (m - startMin) * pxPerMin))
                      Positioned(
                        top: topPad + (m - startMin) * pxPerMin - 8,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: Row(
                            children: [
                              SizedBox(
                                width: railWidth,
                                child: Text(
                                  formatMinutesPreciseCompact(m),
                                  textAlign: TextAlign.right,
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: ui.text.withValues(alpha: 0.78),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                width: 4,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: ui.accent.withValues(alpha: 0.65),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              Expanded(
                                child: Container(
                                  height: 1,
                                  color: ui.gridLine.withValues(alpha: 0.45),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                  // Subtle break / free gap indicators between non-adjacent classes
                  for (int i = 0; i + 1 < blocks.length; i++)
                    if (blocks[i + 1].startMinutes - blocks[i].endMinutes >= 20)
                      Positioned(
                        top: topPad +
                            (blocks[i].endMinutes - startMin) * pxPerMin +
                            (((blocks[i + 1].startMinutes -
                                            blocks[i].endMinutes) *
                                        pxPerMin) /
                                    2) -
                            10,
                        left: railWidth + 10,
                        right: 0,
                        child: IgnorePointer(
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: ui.surface,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: ui.gridLine.withValues(alpha: 0.6),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                '${formatMinutesPreciseCompact(blocks[i].endMinutes)} – ${formatMinutesPreciseCompact(blocks[i + 1].startMinutes)} · ${formatDurationCompact(blocks[i + 1].startMinutes - blocks[i].endMinutes)} free',
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: ui.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),

                  // Vibrant Class Time-Blocks
                  for (final block in blocks)
                    _buildTimeBlockCard(
                      context: context,
                      ui: ui,
                      block: block,
                      top: topPad + (block.startMinutes - startMin) * pxPerMin,
                      height: math.max(
                        54.0,
                        block.durationMinutes * pxPerMin - 3,
                      ),
                      left: railWidth + 10,
                      isActiveNow: widget.isToday &&
                          nowMinutes >= block.startMinutes &&
                          nowMinutes < block.endMinutes,
                      isPast: widget.isToday && nowMinutes >= block.endMinutes,
                    ),

                  // Glowing NOW Line (always shown on Today)
                  if (nowY != null)
                    Positioned(
                      top: nowY - 10,
                      left: 0,
                      right: 0,
                      child: IgnorePointer(
                        child: Row(
                          children: [
                            Container(
                              width: railWidth,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: ui.nowColor,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                formatMinutesPreciseCompact(nowMinutes),
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: ui.onNow,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: ui.nowColor,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: ui.nowColor.withValues(alpha: 0.55),
                                    blurRadius: 8,
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: Container(
                                height: 2,
                                decoration: BoxDecoration(
                                  color: ui.nowColor,
                                  boxShadow: [
                                    BoxShadow(
                                      color: ui.nowColor.withValues(alpha: 0.45),
                                      blurRadius: 6,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (!nowInBounds) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: ui.nowColor.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  nowMinutes < startMin ? 'UPCOMING' : 'NOW',
                                  style: GoogleFonts.inter(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: ui.nowColor,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLiveStatusStrip({
    required TimetableUiColors ui,
    TimetableBlock? active,
    TimetableBlock? next,
    required int nowMinutes,
  }) {
    final target = active ?? next!;
    final color = widget.timetable.colorForSubject(target.subject);
    final label = widget.timetable.displaySubjectName(target.subject);
    final statusText = active != null
        ? 'NOW · $label · ${formatDurationCompact(active.endMinutes - nowMinutes)} left'
        : 'NEXT · $label in ${formatDurationCompact(next!.startMinutes - nowMinutes)}';

    final double progress = active != null
        ? ((nowMinutes - active.startMinutes) / active.durationMinutes)
            .clamp(0.0, 1.0)
        : 0.0;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: ui.isDark ? 0.2 : 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: color.withValues(alpha: 0.4),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: active != null ? ui.nowColor : color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              statusText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: ui.text,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: ui.text.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '${formatMinutesPreciseCompact(target.startMinutes)}–${formatMinutesPreciseCompact(target.endMinutes)}',
              style: GoogleFonts.inter(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: ui.textMuted,
              ),
            ),
          ),
          if (active != null) ...[
            const SizedBox(width: 10),
            SizedBox(
              width: 48,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  backgroundColor: ui.text.withValues(alpha: 0.14),
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTimeBlockCard({
    required BuildContext context,
    required TimetableUiColors ui,
    required TimetableBlock block,
    required double top,
    required double height,
    required double left,
    required bool isActiveNow,
    required bool isPast,
  }) {
    final color = widget.timetable.colorForSubject(block.subject);
    final display = widget.timetable.displaySubjectName(block.subject);
    final subjectIcon = widget.timetable.iconForSubject(block.subject);
    final googleIconId = widget.timetable.googleIconIdForSubject(block.subject);
    final hasAnyIcon = subjectIcon != null || googleIconId != null;
    final hasNick = display.toLowerCase() != block.subject.toLowerCase();
    final darker = Color.lerp(color, Colors.black, ui.isDark ? 0.22 : 0.12)!;
    final compact = height < 62;

    return Positioned(
      top: top,
      left: left,
      right: 0,
      height: height,
      child: Opacity(
        opacity: isPast ? 0.62 : 1.0,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: widget.onBlockTap != null
                ? () => widget.onBlockTap!(block)
                : () => _showBlockDetailSheet(context, block, color),
            borderRadius: BorderRadius.circular(16),
            child: Ink(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [color, darker],
                ),
                borderRadius: BorderRadius.circular(16),
                border: isActiveNow
                    ? Border.all(color: Colors.white, width: 2)
                    : Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                        width: 0.8,
                      ),
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: ui.isDark ? 0.28 : 0.25),
                    blurRadius: isActiveNow ? 14 : 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              padding: EdgeInsets.symmetric(
                horizontal: 14,
                vertical: compact ? 4 : 10,
              ),
              child: Row(
                children: [
                  if (hasAnyIcon) ...[
                    Container(
                      width: compact ? 28 : 34,
                      height: compact ? 28 : 34,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                        child: TimetableSubjectIconWidget(
                          googleIconId: googleIconId,
                          fallbackIcon: subjectIcon ?? Icons.menu_book_rounded,
                          size: compact ? 16 : 19,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                display,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: compact ? 13.5 : 16,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            if (isActiveNow) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.25),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'NOW',
                                  style: GoogleFonts.inter(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (!compact) ...[
                          const SizedBox(height: 2),
                          Text(
                            hasNick
                                ? '${block.subject} · ${block.timeRangeLabel}'
                                : block.timeRangeLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: Colors.white.withValues(alpha: 0.86),
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: 1),
                          Text(
                            '${formatMinutesPreciseCompact(block.startMinutes)} – ${formatMinutesPreciseCompact(block.endMinutes)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white.withValues(alpha: 0.84),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      formatDurationCompact(block.durationMinutes),
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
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

  void _showBlockDetailSheet(
    BuildContext context,
    TimetableBlock block,
    Color color,
  ) {
    final meta = widget.timetable.metaForSubject(block.subject);
    _showTimetableSlotDetailModal(
      context: context,
      dayKey: widget.dayKey,
      periodLabel: block.periodTag,
      periodCount: block.lastPeriod - block.firstPeriod + 1,
      timeRange: block.timeRangeLabel,
      durationLabel: formatDurationCompact(block.durationMinutes),
      rawSubject: block.subject,
      nickname: meta?.nickname ?? '',
      googleIconId: meta?.resolvedGoogleIconId,
      fallbackIcon: resolveTimetableSubjectIcon(meta?.iconKey),
      attendanceTitle: meta?.attendanceTitle,
      color: color,
    );
  }
}

/// Proportional 6-day (Mon–Sat) Week Time-Grid Calendar with vibrant blocks & NOW line.
class TimetableWeekGrid extends StatefulWidget {
  final UserTimetable timetable;
  final void Function(String dayKey, int periodIndex)? onSlotTap;
  final DateTime? nowOverride;

  const TimetableWeekGrid({
    super.key,
    required this.timetable,
    this.onSlotTap,
    this.nowOverride,
  });

  @override
  State<TimetableWeekGrid> createState() => _TimetableWeekGridState();
}

class _TimetableWeekGridState extends State<TimetableWeekGrid> {
  Timer? _ticker;
  late DateTime _now;

  @override
  void initState() {
    super.initState();
    _now = widget.nowOverride ?? DateTime.now();
    if (widget.nowOverride == null) {
      _ticker = Timer.periodic(const Duration(seconds: 15), (_) {
        if (mounted) setState(() => _now = DateTime.now());
      });
    }
  }

  @override
  void didUpdateWidget(TimetableWeekGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.nowOverride != null) _now = widget.nowOverride!;
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = TimetableUiColors.of(context);
    if (widget.timetable.periods.isEmpty) {
      return const SizedBox.shrink();
    }

    final (startMin, endMin) = computeScheduleHourBounds(widget.timetable);
    final startHour = startMin ~/ 60;
    final endHour = (endMin + 59) ~/ 60;
    const double pxPerMin = 1.15;
    const double gutterWidth = 42.0;
    const double topPad = 10.0;
    const double bottomPad = 14.0;
    final double canvasHeight =
        topPad + (endMin - startMin) * pxPerMin + bottomPad;

    final todayIndex = _now.weekday - 1; // 0=Mon..5=Sat
    final nowMinutes = _now.hour * 60 + _now.minute;
    final double? nowY = (todayIndex >= 0 && todayIndex < 6)
        ? topPad + (nowMinutes.clamp(startMin, endMin) - startMin) * pxPerMin
        : null;

    return Container(
      decoration: BoxDecoration(
        color: ui.surface,
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final minGridWidth = math.max(constraints.maxWidth, 430.0);
          final colWidth = (minGridWidth - gutterWidth - 8) / 6;

          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: SizedBox(
              width: minGridWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Day Header Row
                  Row(
                    children: [
                      const SizedBox(width: gutterWidth + 6),
                      for (int d = 0; d < kTimetableDayKeys.length; d++)
                        SizedBox(
                          width: colWidth,
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: d == todayIndex
                                    ? ui.nowColor
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                kTimetableDayKeys[d],
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: d == todayIndex
                                      ? ui.onNow
                                      : ui.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // Proportional Time Canvas
                  SizedBox(
                    height: canvasHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // Today column highlight
                        if (todayIndex >= 0 && todayIndex < 6)
                          Positioned(
                            top: 0,
                            bottom: 0,
                            left: gutterWidth + 6 + todayIndex * colWidth,
                            width: colWidth,
                            child: Container(
                              decoration: BoxDecoration(
                                color: ui.nowColor.withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),

                        // Hour horizontal gridlines + gutter labels
                        for (int h = startHour; h <= endHour; h++)
                          if (h * 60 >= startMin && h * 60 <= endMin)
                            Positioned(
                              top: topPad + (h * 60 - startMin) * pxPerMin - 7,
                              left: 0,
                              right: 0,
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: gutterWidth,
                                    child: Text(
                                      formatMinutesAsClock(
                                        h * 60,
                                        compact: true,
                                      ),
                                      textAlign: TextAlign.right,
                                      style: GoogleFonts.inter(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: ui.textMuted,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Container(
                                      height: 1,
                                      color: ui.gridLine,
                                    ),
                                  ),
                                ],
                              ),
                            ),

                        // Day Columns with Time-Blocks
                        for (int d = 0; d < kTimetableDayKeys.length; d++)
                          for (final block in buildDayTimelineBlocks(
                            widget.timetable,
                            kTimetableDayKeys[d],
                            mergeConsecutive: widget.timetable.mergeSamePeriods,
                          ))
                            _buildWeekCell(
                              context: context,
                              ui: ui,
                              dayKey: kTimetableDayKeys[d],
                              block: block,
                              left: gutterWidth + 6 + d * colWidth + 2.5,
                              width: colWidth - 5,
                              top: topPad +
                                  (block.startMinutes - startMin) * pxPerMin,
                              height: math.max(
                                30.0,
                                block.durationMinutes * pxPerMin - 2,
                              ),
                            ),

                        // Live NOW line across Today's column (and subtle line across week)
                        if (nowY != null)
                          Positioned(
                            top: nowY - 4,
                            left: gutterWidth + 4,
                            right: 0,
                            child: IgnorePointer(
                              child: Row(
                                children: [
                                  Container(
                                    width: 8,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color: ui.nowColor,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  Expanded(
                                    child: Container(
                                      height: 2,
                                      color: ui.nowColor.withValues(alpha: 0.85),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildWeekCell({
    required BuildContext context,
    required TimetableUiColors ui,
    required String dayKey,
    required TimetableBlock block,
    required double left,
    required double width,
    required double top,
    required double height,
  }) {
    final color = widget.timetable.colorForSubject(block.subject);
    final meta = widget.timetable.metaForSubject(block.subject);
    final label = compactTimetableLabel(block.subject, meta);
    final darker = Color.lerp(color, Colors.black, ui.isDark ? 0.22 : 0.12)!;

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: widget.onSlotTap != null
              ? () => widget.onSlotTap!(dayKey, block.firstPeriod - 1)
              : () => _showTimetableSlotDetailModal(
                    context: context,
                    dayKey: dayKey,
                    periodLabel: block.periodTag,
                    periodCount: block.lastPeriod - block.firstPeriod + 1,
                    timeRange: block.timeRangeLabel,
                    durationLabel: formatDurationCompact(block.durationMinutes),
                    rawSubject: block.subject,
                    nickname: meta?.nickname ?? '',
                    googleIconId: meta?.resolvedGoogleIconId,
                    fallbackIcon: resolveTimetableSubjectIcon(meta?.iconKey),
                    attendanceTitle: meta?.attendanceTitle,
                    color: color,
                  ),
          borderRadius: BorderRadius.circular(10),
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [color, darker],
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.16),
                width: 0.6,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: -0.2,
                  ),
                ),
                if (height >= 48)
                  Text(
                    formatDurationCompact(block.durationMinutes),
                    maxLines: 1,
                    style: GoogleFonts.inter(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.8),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _fullDayName(String dayKey) {
  switch (dayKey.trim().toLowerCase()) {
    case 'mon':
      return 'Monday';
    case 'tue':
      return 'Tuesday';
    case 'wed':
      return 'Wednesday';
    case 'thu':
      return 'Thursday';
    case 'fri':
      return 'Friday';
    case 'sat':
      return 'Saturday';
    default:
      return dayKey;
  }
}

void _showTimetableSlotDetailModal({
  required BuildContext context,
  required String dayKey,
  required String periodLabel,
  int periodCount = 1,
  required String timeRange,
  String durationLabel = '',
  required String rawSubject,
  required String nickname,
  String? googleIconId,
  IconData? fallbackIcon,
  String? attendanceTitle,
  required Color color,
}) {
  final ui = TimetableUiColors.of(context);
  final cleanNick = nickname.trim();
  final hasNick =
      cleanNick.isNotEmpty &&
      cleanNick.toLowerCase() != rawSubject.trim().toLowerCase();
  final cleanAttendance = (attendanceTitle ?? '').trim();
  final hasLinkedAtt =
      cleanAttendance.isNotEmpty &&
      cleanAttendance.toLowerCase() != rawSubject.trim().toLowerCase();

  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Container(
      padding: EdgeInsets.fromLTRB(
        22,
        20,
        22,
        MediaQuery.of(ctx).padding.bottom + 22,
      ),
      decoration: BoxDecoration(
        color: ui.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: TimetableSubjectIconWidget(
                    googleIconId: googleIconId,
                    fallbackIcon: fallbackIcon ?? Icons.menu_book_rounded,
                    size: 20,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _fullDayName(dayKey),
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: ui.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      periodCount > 1
                          ? '$periodLabel · $periodCount merged periods'
                          : periodLabel,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: ui.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasNick)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: ui.isDark ? 0.24 : 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    cleanNick,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: ui.isDark
                          ? Color.lerp(color, Colors.white, 0.45)!
                          : Color.lerp(color, Colors.black, 0.35)!,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            rawSubject,
            style: GoogleFonts.inter(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: ui.text,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: ui.surface,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.schedule_rounded, size: 17, color: color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        durationLabel.isNotEmpty
                            ? '$timeRange  ·  $durationLabel'
                            : timeRange,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: ui.text,
                        ),
                      ),
                    ),
                  ],
                ),
                if (hasLinkedAtt) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.link_rounded,
                        size: 17,
                        color: ui.textMuted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Attendance: $cleanAttendance',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: ui.textMuted,
                          ),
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
  );
}

class SubjectStyleResult {
  final String canonicalName;
  final TimetableSubjectMeta meta;
  final bool deleted;

  const SubjectStyleResult({
    required this.canonicalName,
    required this.meta,
    this.deleted = false,
  });
}

/// Bottom sheet to create or customize a subject's short nickname, color, and attendance link.
Future<SubjectStyleResult?> showSubjectStyleSheet({
  required BuildContext context,
  String? initialName,
  TimetableSubjectMeta? initialMeta,
  List<String> attendanceSubjects = const [],
  bool allowRename = true,
  bool allowDelete = false,
}) {
  return showModalBottomSheet<SubjectStyleResult>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => _SubjectStyleSheet(
      initialName: initialName,
      initialMeta: initialMeta,
      attendanceSubjects: attendanceSubjects,
      allowRename: allowRename,
      allowDelete: allowDelete,
    ),
  );
}

class _SubjectStyleSheet extends StatefulWidget {
  final String? initialName;
  final TimetableSubjectMeta? initialMeta;
  final List<String> attendanceSubjects;
  final bool allowRename;
  final bool allowDelete;

  const _SubjectStyleSheet({
    this.initialName,
    this.initialMeta,
    required this.attendanceSubjects,
    required this.allowRename,
    required this.allowDelete,
  });

  @override
  State<_SubjectStyleSheet> createState() => _SubjectStyleSheetState();
}

class _SubjectStyleSheetState extends State<_SubjectStyleSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _nickController;
  late int _selectedColorValue;
  String? _selectedIconKey;
  String? _selectedGoogleIconId;
  String? _linkedAttendanceTitle;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName ?? '');
    _nickController =
        TextEditingController(text: widget.initialMeta?.nickname ?? '');
    _selectedColorValue = widget.initialMeta?.colorValue ??
        resolveTimetableSubjectColor(widget.initialName ?? 'Subject').toARGB32();
    _selectedIconKey = widget.initialMeta?.iconKey;
    _selectedGoogleIconId = widget.initialMeta?.resolvedGoogleIconId;
    _linkedAttendanceTitle = widget.initialMeta?.attendanceTitle;
  }

  Future<void> _pickAnyGoogleIcon() async {
    final name = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : 'Subject';
    final picked = await showGoogleIconPicker(
      context,
      itemKey: GoogleIconService.courseKey(name),
      itemLabel: name,
      initialIconId: _selectedGoogleIconId,
      persistSelection: false,
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (picked.trim().isEmpty) {
        _selectedGoogleIconId = null;
        _selectedIconKey = null;
      } else {
        _selectedGoogleIconId = normalizeGoogleIconId(picked);
        _selectedIconKey = null;
      }
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nickController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = TimetableUiColors.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom +
        MediaQuery.of(context).padding.bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(22, 20, 22, bottomInset + 20),
      decoration: BoxDecoration(
        color: ui.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: Color(_selectedColorValue),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.initialName == null ? 'New Subject' : 'Nickname & Color',
                    style: GoogleFonts.inter(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: ui.text,
                    ),
                  ),
                ),
                if (widget.allowDelete)
                  IconButton(
                    onPressed: () => Navigator.pop(
                      context,
                      const SubjectStyleResult(
                        canonicalName: '',
                        meta: TimetableSubjectMeta(),
                        deleted: true,
                      ),
                    ),
                    icon: Icon(Icons.delete_outline_rounded, color: ui.nowColor),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameController,
              enabled: widget.allowRename,
              textCapitalization: TextCapitalization.words,
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: ui.text,
              ),
              decoration: InputDecoration(
                labelText: 'Subject Name',
                hintText: 'e.g. Discrete Mathematics',
                filled: true,
                fillColor: ui.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _nickController,
              maxLength: 14,
              textCapitalization: TextCapitalization.characters,
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: ui.text,
              ),
              decoration: InputDecoration(
                counterText: '',
                labelText: 'Short Nickname',
                hintText: 'e.g. DM, OS',
                suffixIcon: TextButton(
                  onPressed: () {
                    final n = _nameController.text.trim();
                    if (n.isNotEmpty) {
                      setState(() {
                        _nickController.text = compactTimetableLabel(n, null);
                      });
                    }
                  },
                  child: Text(
                    'Auto',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      color: ui.accent,
                    ),
                  ),
                ),
                filled: true,
                fillColor: ui.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            if (widget.attendanceSubjects.isNotEmpty) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: widget.attendanceSubjects.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, idx) {
                    final attName = widget.attendanceSubjects[idx];
                    final isLinked = _linkedAttendanceTitle?.toLowerCase() ==
                            attName.toLowerCase() ||
                        _nameController.text.trim().toLowerCase() ==
                            attName.toLowerCase();
                    return ChoiceChip(
                      selected: isLinked,
                      label: Text(
                        attName,
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _linkedAttendanceTitle = attName;
                            if (_nameController.text.trim().isEmpty) {
                              _nameController.text = attName;
                            }
                          } else {
                            _linkedAttendanceTitle = null;
                          }
                        });
                      },
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Google Icon (syncs with Attendance)',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ui.textMuted,
                    ),
                  ),
                ),
                InkWell(
                  onTap: _pickAnyGoogleIcon,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: ui.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_selectedGoogleIconId != null) ...[
                          TimetableSubjectIconWidget(
                            googleIconId: _selectedGoogleIconId,
                            fallbackIcon: Icons.apps_rounded,
                            size: 14,
                            color: ui.accent,
                          ),
                          const SizedBox(width: 5),
                        ] else ...[
                          Icon(Icons.search_rounded, size: 14, color: ui.accent),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          _selectedGoogleIconId != null
                              ? 'Change Google Icon'
                              : 'Browse Any Google Icon',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: ui.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: kTimetableSubjectIcons.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, idx) {
                  final entry = kTimetableSubjectIcons.entries.elementAt(idx);
                  final isSelected =
                      _selectedGoogleIconId == null && _selectedIconKey == entry.key;
                  final accent = Color(_selectedColorValue);
                  return GestureDetector(
                    onTap: () {
                      setState(() {
                        _selectedGoogleIconId = null;
                        _selectedIconKey = isSelected ? null : entry.key;
                      });
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? accent
                            : ui.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: isSelected
                            ? Border.all(color: Colors.white, width: 1.5)
                            : Border.all(color: ui.gridLine, width: 1),
                      ),
                      child: Icon(
                        entry.value,
                        size: 20,
                        color: isSelected ? Colors.white : ui.textMuted,
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final hex in kTimetableSubjectPalette)
                  GestureDetector(
                    onTap: () => setState(() => _selectedColorValue = hex),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Color(hex),
                        shape: BoxShape.circle,
                        border: _selectedColorValue == hex
                            ? Border.all(color: Colors.white, width: 2.5)
                            : null,
                        boxShadow: _selectedColorValue == hex
                            ? [
                                BoxShadow(
                                  color: Color(hex).withValues(alpha: 0.55),
                                  blurRadius: 10,
                                ),
                              ]
                            : null,
                      ),
                      child: _selectedColorValue == hex
                          ? const Icon(
                              Icons.check_rounded,
                              size: 18,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Color(_selectedColorValue),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () {
                  final name = _nameController.text.trim();
                  if (name.isEmpty) return;
                  Navigator.pop(
                    context,
                    SubjectStyleResult(
                      canonicalName: name,
                      meta: TimetableSubjectMeta(
                        nickname: _nickController.text.trim(),
                        colorValue: _selectedColorValue,
                        iconKey: _selectedIconKey,
                        googleIconId: _selectedGoogleIconId,
                        attendanceTitle: _linkedAttendanceTitle,
                      ),
                    ),
                  );
                },
                child: Text(
                  'Apply',
                  style: GoogleFonts.inter(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Renders an online Google Material Symbol if [googleIconId] is present, else [fallbackIcon].
class TimetableSubjectIconWidget extends StatelessWidget {
  final String? googleIconId;
  final IconData fallbackIcon;
  final double size;
  final Color color;

  const TimetableSubjectIconWidget({
    super.key,
    required this.googleIconId,
    required this.fallbackIcon,
    required this.size,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final normalized = normalizeGoogleIconId(googleIconId);
    if (normalized == null) {
      return Icon(fallbackIcon, size: size, color: color);
    }
    return OnlineGoogleIcon(
      iconId: normalized,
      fallbackIcon: fallbackIcon,
      size: size,
      color: color,
    );
  }
}

/// Opens a sheet to copy the AI Timetable Prompt (with enrolled courses + batch rules)
/// and paste AI's JSON output to edit in the Builder before saving.
Future<UserTimetable?> showAiTimetableImportSheet(
  BuildContext context, {
  List<String> attendanceSubjects = const [],
}) {
  return showModalBottomSheet<UserTimetable>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => _AiTimetableImportSheet(
      attendanceSubjects: attendanceSubjects,
    ),
  );
}

class _AiTimetableImportSheet extends StatefulWidget {
  final List<String> attendanceSubjects;

  const _AiTimetableImportSheet({required this.attendanceSubjects});

  @override
  State<_AiTimetableImportSheet> createState() =>
      _AiTimetableImportSheetState();
}

class _AiTimetableImportSheetState extends State<_AiTimetableImportSheet> {
  final TextEditingController _pasteController = TextEditingController();
  bool _copied = false;
  String? _errorText;

  late final String _promptText = TimetableAiService.buildPrompt(
    attendanceSubjects: widget.attendanceSubjects,
  );

  @override
  void dispose() {
    _pasteController.dispose();
    super.dispose();
  }

  Future<void> _copyPrompt() async {
    await Clipboard.setData(ClipboardData(text: _promptText));
    if (!mounted) return;
    setState(() => _copied = true);
    showUtopiaSnackBar(
      context,
      message: 'Prompt copied. Send it with a screenshot of your timetable.',
      tone: UtopiaSnackBarTone.success,
    );
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text ?? '';
    if (!mounted) return;
    setState(() {
      _pasteController.text = text;
      _errorText = null;
    });
  }

  void _parseAndReview() {
    try {
      final parsed = TimetableAiService.parseAiOutput(
        _pasteController.text,
        attendanceSubjects: widget.attendanceSubjects,
      );
      for (final meta in parsed.subjectMeta.values) {
        final iconId = meta.resolvedGoogleIconId;
        if (iconId != null) {
          unawaited(GoogleIconService.instance.getOrFetchSvg(iconId));
        }
      }
      Navigator.pop(context, parsed);
    } on FormatException catch (e) {
      setState(() => _errorText = e.message);
    } catch (e) {
      setState(() => _errorText = 'Invalid output: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = TimetableUiColors.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom +
        MediaQuery.of(context).padding.bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset + 18),
      decoration: BoxDecoration(
        color: ui.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome_rounded, color: ui.accent, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Import with AI',
                    style: GoogleFonts.inter(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: ui.text,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close_rounded, color: ui.textMuted),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: ui.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: ui.gridLine.withValues(alpha: 0.6)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.image_outlined,
                      size: 17,
                      color: ui.accent,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      'Copy the prompt and send it along with a screenshot of your timetable to any AI, then paste the output below.',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                        color: ui.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _copied
                          ? const Color(0xFF10B981).withValues(alpha: 0.16)
                          : ui.surface,
                      foregroundColor:
                          _copied ? const Color(0xFF10B981) : ui.text,
                      minimumSize: const Size.fromHeight(44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: _copyPrompt,
                    icon: Icon(
                      _copied ? Icons.check_rounded : Icons.copy_rounded,
                      size: 16,
                    ),
                    label: Text(
                      _copied ? 'Prompt Copied' : 'Copy Prompt',
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: ui.surface,
                    foregroundColor: ui.accent,
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _pasteFromClipboard,
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: Text(
                    'Paste',
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pasteController,
              maxLines: 4,
              minLines: 3,
              onChanged: (_) {
                if (_errorText != null) setState(() => _errorText = null);
              },
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: ui.text,
              ),
              decoration: InputDecoration(
                hintText: 'Paste AI output here...',
                hintStyle: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: ui.textMuted.withValues(alpha: 0.6),
                ),
                filled: true,
                fillColor: ui.surface,
                contentPadding: const EdgeInsets.all(14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: ui.nowColor,
                ),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: ui.accent,
                foregroundColor: ui.onAccent,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _parseAndReview,
              child: Text(
                'Import & Edit',
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
