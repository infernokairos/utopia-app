import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../screens/profile_screen.dart' show kBTechBranches;
import '../services/attendance_ranking_service.dart';
import '../theme/attendance_colors.dart';

/// Minimal, high-craft class ranking card placed below 3D Attendance.
/// Visualizes the student's rank among classmates in the same university
/// (AUS/ACET), batch, and branch with a class bar distribution and insight.
class AttendanceRankingCard extends StatelessWidget {
  const AttendanceRankingCard({
    super.key,
    required this.result,
    this.isLoading = false,
    this.hasError = false,
    this.needsBranchSelection = false,
    this.isClassicUi = false,
    this.onRetry,
    this.onBranchSelected,
  });

  final ClassRankingResult? result;
  final bool isLoading;
  final bool hasError;
  final bool needsBranchSelection;
  final bool isClassicUi;
  final VoidCallback? onRetry;
  final ValueChanged<String>? onBranchSelected;

  TextStyle _font({
    required Color color,
    required double fontSize,
    FontWeight fontWeight = FontWeight.w500,
    double? letterSpacing,
    double? height,
  }) {
    if (isClassicUi) {
      return GoogleFonts.outfit(
        color: color,
        fontSize: fontSize,
        fontWeight: fontWeight,
        letterSpacing: letterSpacing,
        height: height,
      );
    }
    return GoogleFonts.inter(
      color: color,
      fontSize: fontSize,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
      height: height,
    );
  }

  BoxDecoration _cardDecoration(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return BoxDecoration(
      color: AttendanceColors.cardSurface(
        cs,
        darkSurface: isClassicUi ? U.surfaceContainerHigh : cs.surfaceContainer,
      ),
      borderRadius: BorderRadius.circular(22),
      border: isClassicUi || !isDark
          ? Border.all(
              color: AttendanceColors.cardBorderColor(
                cs,
                isClassic: isClassicUi,
                customBorder: U.outlineVariant,
              ),
              width: isClassicUi ? 0.7 : 0.8,
            )
          : null,
      boxShadow: AttendanceColors.cardShadow(cs),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isClassicUi ? U.text : cs.onSurface;
    final textSub = isClassicUi ? U.sub : cs.onSurfaceVariant;
    final accent = isClassicUi ? U.primary : cs.primary;

    if (needsBranchSelection) {
      return Container(
        decoration: _cardDecoration(context),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.leaderboard_outlined, size: 18, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Set your branch to see class rank',
                style: _font(
                  color: textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: () => _openBranchPicker(context),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                'Set branch',
                style: _font(
                  color: accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (isLoading && result == null) {
      return Container(
        decoration: _cardDecoration(context),
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: accent,
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'Loading class rank…',
              style: _font(
                color: textSub,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    if (hasError && result == null) {
      return Container(
        decoration: _cardDecoration(context),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: Row(
          children: [
            Icon(Icons.cloud_off_rounded, size: 18, color: textSub),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Could not load class rank',
                style: _font(
                  color: textSub,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (onRetry != null)
              GestureDetector(
                onTap: onRetry,
                child: Text(
                  'Retry',
                  style: _font(
                    color: accent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    final data = result;
    if (data == null) return const SizedBox.shrink();

    final safeColor = AttendanceColors.safe(cs);
    final warnColor = AttendanceColors.warning(cs);
    final isAhead = data.deltaFromAverage >= 0;
    final highlightColor = data.isSolo
        ? accent
        : (isAhead ? safeColor : warnColor);
    final divColor = (isClassicUi ? U.outlineVariant : cs.outlineVariant)
        .withValues(alpha: 0.24);
    final wellBg = (isDark ? Colors.white : Colors.black)
        .withValues(alpha: isDark ? 0.04 : 0.03);
    final wellBorder = (isDark ? Colors.white : Colors.black)
        .withValues(alpha: isDark ? 0.06 : 0.05);

    final String pillText;
    final Color pillColor;
    if (data.isSolo) {
      pillText = '1 synced';
      pillColor = textSub;
    } else if (data.myRank == 1) {
      pillText = '#1 in class';
      pillColor = safeColor;
    } else {
      pillText = 'Top ${data.topPercentile}%';
      pillColor = isAhead ? safeColor : accent;
    }

    final deltaStr = data.deltaFromAverage >= 0
        ? '+${data.deltaFromAverage.toStringAsFixed(1)}%'
        : '${data.deltaFromAverage.toStringAsFixed(1)}%';

    final secondPct =
        data.entries.length > 1 ? data.entries[1].percentage : data.myPercentage;
    final gapLabel = data.myRank == 1 ? 'Lead' : 'Gap to #1';
    final gapValue = data.myRank == 1
        ? '+${(data.myPercentage - secondPct).clamp(0.0, 100.0).toStringAsFixed(1)}%'
        : '-${(data.topPercentage - data.myPercentage).clamp(0.0, 100.0).toStringAsFixed(1)}%';

    final canInspectList = !data.isSolo;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: canInspectList
            ? () {
                HapticFeedback.selectionClick();
                _showClassListSheet(context, data);
              }
            : null,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          decoration: _cardDecoration(context),
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header Row: Cohort + Rank Pill ──
              Row(
                children: [
                  Expanded(
                    child: Text(
                      data.cohort.displayTag,
                      style: _font(
                        color: textSub,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AttendanceColors.badgeFill(
                        cs,
                        pillColor,
                        darkAlpha: 0.14,
                        lightAlpha: 0.11,
                      ),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      pillText,
                      style: _font(
                        color: pillColor,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 14),

              // ── Hero Rank + Standing ──
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '#${data.myRank}',
                        style: _font(
                          color: textPrimary,
                          fontSize: 36,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.3,
                          height: 1.0,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'of ${data.totalStudents}',
                        style: _font(
                          color: textSub,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${data.myPercentage.toStringAsFixed(1)}%',
                        style: _font(
                          color: textPrimary,
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                      if (!data.isSolo) ...[
                        const SizedBox(height: 1),
                        Text(
                          '$deltaStr vs avg',
                          style: _font(
                            color: highlightColor,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 6),
              Text(
                data.insight,
                style: _font(
                  color: textSub,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),

              if (!data.isSolo) ...[
                const SizedBox(height: 14),

                // ── Class Skyline Distribution Well ──
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                  decoration: BoxDecoration(
                    color: wellBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: wellBorder, width: 0.7),
                  ),
                  child: Column(
                    children: [
                      _ClassDistributionBars(
                        entries: data.entries,
                        classAverage: data.classAverage,
                        highlightColor: highlightColor,
                        mutedBarColor: textSub.withValues(alpha: 0.22),
                        avgLineColor: textSub.withValues(alpha: 0.45),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '#1 · ${data.topPercentage.toStringAsFixed(1)}%',
                            style: _font(
                              color: textSub,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Avg · ${data.classAverage.toStringAsFixed(1)}%',
                            style: _font(
                              color: textSub,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '#${data.totalStudents} · ${data.lowestPercentage.toStringAsFixed(1)}%',
                            style: _font(
                              color: textSub,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // ── Compact 3-Metric Strip (matches Overall hero card) ──
                Container(
                  padding:
                      const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
                  decoration: BoxDecoration(
                    color: wellBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _StatCol(
                          label: 'Class avg',
                          value: '${data.classAverage.toStringAsFixed(1)}%',
                          font: _font,
                          valueColor: textPrimary,
                          labelColor: textSub,
                        ),
                      ),
                      Container(width: 1, height: 22, color: divColor),
                      Expanded(
                        child: _StatCol(
                          label: 'Top',
                          value: '${data.topPercentage.toStringAsFixed(1)}%',
                          font: _font,
                          valueColor: textPrimary,
                          labelColor: textSub,
                        ),
                      ),
                      Container(width: 1, height: 22, color: divColor),
                      Expanded(
                        child: _StatCol(
                          label: gapLabel,
                          value: gapValue,
                          font: _font,
                          valueColor: data.myRank == 1
                              ? safeColor
                              : textPrimary,
                          labelColor: textSub,
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 10),

                // ── Subtle Footer Cue ──
                Row(
                  children: [
                    Text(
                      '${data.totalStudents} classmates',
                      style: _font(
                        color: textSub,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Class list ›',
                      style: _font(
                        color: accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _openBranchPicker(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textPrimary = isClassicUi ? U.text : cs.onSurface;
    final textSub = isClassicUi ? U.sub : cs.onSurfaceVariant;
    final bg = isClassicUi ? U.surfaceContainerHigh : cs.surfaceContainer;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.65,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: textSub.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Select your branch',
                      style: _font(
                        color: textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    itemCount: kBTechBranches.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (_, index) {
                      final branch = kBTechBranches[index];
                      return ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        title: Text(
                          branch,
                          style: _font(
                            color: textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          onBranchSelected?.call(branch);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showClassListSheet(BuildContext context, ClassRankingResult data) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isClassicUi ? U.text : cs.onSurface;
    final textSub = isClassicUi ? U.sub : cs.onSurfaceVariant;
    final accent = isClassicUi ? U.primary : cs.primary;
    final safeColor = AttendanceColors.safe(cs);
    final warnColor = AttendanceColors.warning(cs);
    final bg = isClassicUi ? U.surfaceContainerHigh : cs.surfaceContainer;
    final rowBg = (isDark ? Colors.white : Colors.black)
        .withValues(alpha: isDark ? 0.035 : 0.025);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.74,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: textSub.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Class Ranking',
                              style: _font(
                                color: textPrimary,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${data.cohort.displayTag} · ${data.totalStudents} classmates',
                              style: _font(
                                color: textSub,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'You: #${data.myRank}',
                          style: _font(
                            color: accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  color: (isClassicUi ? U.outlineVariant : cs.outlineVariant)
                      .withValues(alpha: 0.24),
                ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 22),
                    itemCount: data.entries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final entry = data.entries[index];
                      final isMe = entry.isMe;
                      final Color rankTone;
                      if (entry.rank == 1) {
                        rankTone = safeColor;
                      } else if (entry.rank == 2) {
                        rankTone = accent;
                      } else if (entry.rank == 3) {
                        rankTone = warnColor;
                      } else {
                        rankTone = textSub;
                      }
                      final barRatio =
                          (entry.percentage / 100.0).clamp(0.05, 1.0);

                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: isMe
                              ? accent.withValues(alpha: 0.10)
                              : rowBg,
                          borderRadius: BorderRadius.circular(14),
                          border: isMe
                              ? Border.all(
                                  color: accent.withValues(alpha: 0.35),
                                  width: 0.9,
                                )
                              : null,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: rankTone.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Center(
                                child: Text(
                                  '#${entry.rank}',
                                  style: _font(
                                    color: rankTone,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          entry.displayName,
                                          style: _font(
                                            color: textPrimary,
                                            fontSize: 13.5,
                                            fontWeight: isMe
                                                ? FontWeight.w700
                                                : FontWeight.w600,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (isMe) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color:
                                                accent.withValues(alpha: 0.16),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            'You',
                                            style: _font(
                                              color: accent,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: LinearProgressIndicator(
                                      value: barRatio,
                                      minHeight: 4,
                                      backgroundColor:
                                          textSub.withValues(alpha: 0.12),
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        isMe ? accent : rankTone.withValues(alpha: 0.65),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              '${entry.percentage.toStringAsFixed(1)}%',
                              style: _font(
                                color: isMe ? textPrimary : textSub,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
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
      },
    );
  }
}

class _ClassDistributionBars extends StatelessWidget {
  const _ClassDistributionBars({
    required this.entries,
    required this.classAverage,
    required this.highlightColor,
    required this.mutedBarColor,
    required this.avgLineColor,
  });

  final List<ClassRankEntry> entries;
  final double classAverage;
  final Color highlightColor;
  final Color mutedBarColor;
  final Color avgLineColor;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();

    // Show up to 24 evenly sampled bars if a class is very large, keeping `isMe`.
    final visible = _sampleEntries(entries, maxBars: 24);
    final minPct = visible.map((e) => e.percentage).reduce(math.min);
    final floorPct = math.max(0.0, minPct - 12.0);
    final span = math.max(10.0, 100.0 - floorPct);
    final avgNorm = ((classAverage - floorPct) / span).clamp(0.08, 0.96);

    const chartHeight = 52.0;

    return SizedBox(
      height: chartHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final avgBottom = 4.0 + avgNorm * (chartHeight - 12.0);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              // Subtle dashed class average reference line
              Positioned(
                left: 0,
                right: 0,
                bottom: avgBottom,
                child: CustomPaint(
                  size: Size(constraints.maxWidth, 1),
                  painter: _DashedLinePainter(color: avgLineColor),
                ),
              ),
              Positioned.fill(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < visible.length; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      Expanded(
                        child: _BarPillar(
                          normHeight: ((visible[i].percentage - floorPct) / span)
                              .clamp(0.14, 1.0),
                          maxHeight: chartHeight - 8.0,
                          color: visible[i].isMe
                              ? highlightColor
                              : mutedBarColor,
                          isMe: visible[i].isMe,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<ClassRankEntry> _sampleEntries(
    List<ClassRankEntry> source, {
    required int maxBars,
  }) {
    if (source.length <= maxBars) return source;
    final result = <ClassRankEntry>[];
    final step = (source.length - 1) / (maxBars - 1);
    final pickedIndices = <int>{};
    for (var i = 0; i < maxBars; i++) {
      pickedIndices.add((i * step).round().clamp(0, source.length - 1));
    }
    final myIdx = source.indexWhere((e) => e.isMe);
    if (myIdx >= 0) pickedIndices.add(myIdx);
    final sortedIdx = pickedIndices.toList()..sort();
    for (final idx in sortedIdx) {
      result.add(source[idx]);
    }
    return result;
  }
}

class _BarPillar extends StatelessWidget {
  const _BarPillar({
    required this.normHeight,
    required this.maxHeight,
    required this.color,
    required this.isMe,
  });

  final double normHeight;
  final double maxHeight;
  final Color color;
  final bool isMe;

  @override
  Widget build(BuildContext context) {
    final barHeight = math.max(6.0, normHeight * maxHeight);
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (isMe)
          Container(
            width: 5,
            height: 5,
            margin: const EdgeInsets.only(bottom: 3),
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
        Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 22),
            child: Container(
              height: barHeight,
              width: double.infinity,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(5),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DashedLinePainter extends CustomPainter {
  const _DashedLinePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.0;
    const dash = 4.0;
    const gap = 4.0;
    double x = 0;
    while (x < size.width) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(math.min(x + dash, size.width), 0),
        paint,
      );
      x += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _StatCol extends StatelessWidget {
  const _StatCol({
    required this.label,
    required this.value,
    required this.font,
    required this.valueColor,
    required this.labelColor,
  });

  final String label;
  final String value;
  final TextStyle Function({
    required Color color,
    required double fontSize,
    FontWeight fontWeight,
    double? letterSpacing,
    double? height,
  }) font;
  final Color valueColor;
  final Color labelColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: font(
            color: valueColor,
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: font(
            color: labelColor,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
