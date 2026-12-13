// lib/screens/attendance_what_if_tab.dart
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';

/// What-If attendance simulator supporting both Minimal and Classic UI styling.
/// Real-time bidirectional projections keeping all features identical.
class AttendanceWhatIfTab extends StatefulWidget {
  const AttendanceWhatIfTab({
    super.key,
    required this.attendanceData,
    required this.targetPercentage,
    required this.isColoredMode,
    this.isClassicUi = false,
    this.onTargetChanged,
    this.onRefresh,
  });

  final Map<String, dynamic>? attendanceData;
  final int targetPercentage;
  final bool isColoredMode;
  final bool isClassicUi;
  final ValueChanged<double>? onTargetChanged;
  final VoidCallback? onRefresh;

  @override
  State<AttendanceWhatIfTab> createState() => _AttendanceWhatIfTabState();
}

class _AttendanceWhatIfTabState extends State<AttendanceWhatIfTab> {
  String _selectedScope = '__overall__';

  int _bunkCount = 0;
  int _attendCount = 0;

  static const int _maxSliderVal = 30;
  static const int _fallbackHeld = 40;
  static const int _fallbackAttended = 32;

  static const Color _emerald = Color(0xFF10B981);
  static const Color _amber = Color(0xFFF59E0B);
  static const Color _coralRed = Color(0xFFEF4444);

  @override
  void didUpdateWidget(covariant AttendanceWhatIfTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attendanceData != widget.attendanceData) {
      final subjects = _getSubjectList();
      if (_selectedScope != '__overall__' &&
          !subjects.any((s) => s['subject'] == _selectedScope)) {
        setState(() => _selectedScope = '__overall__');
      }
    }
  }

  List<Map<String, dynamic>> _getSubjectList() {
    final data = widget.attendanceData;
    if (data == null) return const [];
    return (data['subjects'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
  }

  void _haptic() => HapticFeedback.selectionClick();

  void _reset() {
    _haptic();
    setState(() {
      _bunkCount = 0;
      _attendCount = 0;
    });
  }

  Color _statusColor(double pct) {
    if (widget.isColoredMode) {
      if (pct < 65) return _coralRed;
      if (pct < widget.targetPercentage) return _amber;
      return _emerald;
    }
    return pct >= widget.targetPercentage ? U.primary : _coralRed;
  }

  int _calcClassesToRecover(int attended, int held, double targetPct) {
    if (held <= 0 || targetPct >= 100) return 0;
    final currentPct = (attended / held) * 100.0;
    if (currentPct >= targetPct) return 0;
    final needed =
        ((targetPct * held - attended * 100.0) / (100.0 - targetPct)).ceil();
    return math.max(0, needed);
  }

  int _calcSafeBunks(int attended, int held, double targetPct) {
    if (held <= 0 || targetPct <= 0) return 0;
    final currentPct = (attended / held) * 100.0;
    if (currentPct < targetPct) return 0;
    final safe = ((attended * 100.0 - targetPct * held) / targetPct).floor();
    return math.max(0, safe);
  }

  bool get _isClassic => widget.isClassicUi;
  bool get _isDark => appThemeNotifier.value.isDark;

  TextStyle _uiFont({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
  }) {
    if (_isClassic) {
      return GoogleFonts.outfit(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        letterSpacing: letterSpacing,
        height: height,
      );
    }
    return GoogleFonts.inter(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
    );
  }

  BoxDecoration _cardDecoration(
    ColorScheme cs, {
    double radius = 20,
    Color? borderColor,
    double borderWidth = 0.8,
    List<BoxShadow>? boxShadow,
  }) {
    if (!_isClassic) {
      return BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(radius),
      );
    }
    return BoxDecoration(
      color: U.card,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: borderColor ?? U.border.withValues(alpha: 0.7),
        width: borderWidth,
      ),
      boxShadow: boxShadow,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final subjects = _getSubjectList();
    final double targetPct = widget.targetPercentage.toDouble();

    int currentHeld = 0;
    int currentAttended = 0;
    String scopeTitle = _isClassic ? 'Overall Attendance' : 'Overall';

    if (widget.attendanceData != null && widget.attendanceData!.isNotEmpty) {
      if (_selectedScope == '__overall__') {
        currentHeld =
            (widget.attendanceData!['totalClasses'] as num?)?.toInt() ?? 0;
        currentAttended =
            (widget.attendanceData!['totalAttended'] as num?)?.toInt() ?? 0;
        scopeTitle = _isClassic ? 'Overall Attendance' : 'Overall';
      } else {
        final match = subjects.firstWhere(
          (s) => s['subject'] == _selectedScope,
          orElse: () => const <String, dynamic>{},
        );
        currentHeld = (match['totalClasses'] as num?)?.toInt() ?? 0;
        currentAttended = (match['attendedClasses'] as num?)?.toInt() ?? 0;
        scopeTitle = (match['subject'] ?? 'Subject').toString();
      }
    } else {
      currentHeld = _fallbackHeld;
      currentAttended = _fallbackAttended;
      scopeTitle = _isClassic ? 'Manual Simulator' : 'Simulator';
    }

    final double currentPct =
        currentHeld > 0 ? ((currentAttended / currentHeld) * 100.0) : 0.0;

    final int projectedHeld = currentHeld + _bunkCount + _attendCount;
    final int projectedAttended = currentAttended + _attendCount;
    final double projectedPct = projectedHeld > 0
        ? ((projectedAttended / projectedHeld) * 100.0)
        : 0.0;

    final double deltaPct = projectedPct - currentPct;
    final bool isModified = _bunkCount > 0 || _attendCount > 0;
    final Color projectedColor = _statusColor(projectedPct);
    final bool isSafe = projectedPct >= targetPct;

    final int baselineSafeBunks =
        _calcSafeBunks(currentAttended, currentHeld, targetPct);
    final int baselineRecoveryNeeded =
        _calcClassesToRecover(currentAttended, currentHeld, targetPct);

    final int projectedSafeBunks =
        _calcSafeBunks(projectedAttended, projectedHeld, targetPct);
    final int projectedRecoveryNeeded =
        _calcClassesToRecover(projectedAttended, projectedHeld, targetPct);

    final int heldAfterBunkOnly = currentHeld + _bunkCount;
    final int recoveryNeededForBunkOnly =
        _calcClassesToRecover(currentAttended, heldAfterBunkOnly, targetPct);
    final int safeBunksLeftAfterBunkOnly =
        _calcSafeBunks(currentAttended, heldAfterBunkOnly, targetPct);

    final int heldAfterAttendOnly = currentHeld + _attendCount;
    final int attendedAfterAttendOnly = currentAttended + _attendCount;
    final int safeBunksAfterAttendOnly = _calcSafeBunks(
      attendedAfterAttendOnly,
      heldAfterAttendOnly,
      targetPct,
    );
    final int recoveryNeededAfterAttendOnly = _calcClassesToRecover(
      attendedAfterAttendOnly,
      heldAfterAttendOnly,
      targetPct,
    );
    final int extraSafeBunksEarned =
        math.max(0, safeBunksAfterAttendOnly - baselineSafeBunks);

    return RefreshIndicator(
      color: _isClassic ? U.primary : cs.primary,
      backgroundColor: _isClassic ? U.card : cs.surfaceContainer,
      onRefresh: () async => widget.onRefresh?.call(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: _isClassic
            ? const EdgeInsets.fromLTRB(16, 10, 16, 120)
            : const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          // 1. Scope & Target Controls
          _buildTopBar(
            cs: cs,
            subjects: subjects,
            currentPct: currentPct,
            scopeTitle: scopeTitle,
            targetPct: targetPct,
            isModified: isModified,
          ),
          const SizedBox(height: 14),

          // 2. Projected Hero Card
          _buildHeroCard(
            cs: cs,
            projectedPct: projectedPct,
            deltaPct: deltaPct,
            projectedHeld: projectedHeld,
            projectedAttended: projectedAttended,
            projectedColor: projectedColor,
            isSafe: isSafe,
            targetPct: targetPct,
            isModified: isModified,
            projectedSafeBunks: projectedSafeBunks,
            projectedRecoveryNeeded: projectedRecoveryNeeded,
          ),
          const SizedBox(height: 14),

          // 3. Bunk Slider Card
          _buildBunkSliderCard(
            cs: cs,
            baselineSafeBunks: baselineSafeBunks,
            bunkCount: _bunkCount,
            recoveryNeeded: recoveryNeededForBunkOnly,
            safeBunksRemaining: safeBunksLeftAfterBunkOnly,
            targetPct: targetPct,
          ),
          const SizedBox(height: 14),

          // 4. Attend Slider Card
          _buildAttendSliderCard(
            cs: cs,
            attendCount: _attendCount,
            baselineRecoveryNeeded: baselineRecoveryNeeded,
            recoveryNeededNow: recoveryNeededAfterAttendOnly,
            safeBunksUnlocked: safeBunksAfterAttendOnly,
            extraBunksEarned: extraSafeBunksEarned,
            targetPct: targetPct,
          ),
          const SizedBox(height: 14),

          // 5. Quick Scenarios
          _buildQuickScenarios(
            cs: cs,
            currentHeld: currentHeld,
            currentAttended: currentAttended,
            targetPct: targetPct,
          ),
        ]
            .animate(interval: 35.ms)
            .fadeIn(duration: 240.ms, curve: Curves.easeOut),
      ),
    );
  }

  Widget _buildTopBar({
    required ColorScheme cs,
    required List<Map<String, dynamic>> subjects,
    required double currentPct,
    required String scopeTitle,
    required double targetPct,
    required bool isModified,
  }) {
    final bool isOverall = _selectedScope == '__overall__';
    final Color scopeCol = _statusColor(currentPct);

    return Row(
      children: [
        Expanded(
          child: Material(
            color: _isClassic ? U.card : cs.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: _isClassic
                  ? BorderSide(
                      color: U.border.withValues(alpha: 0.7),
                      width: 0.9,
                    )
                  : BorderSide.none,
            ),
            child: InkWell(
              onTap: () {
                _haptic();
                _showSubjectPickerSheet(context: context, subjects: subjects);
              },
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: _isClassic
                    ? const EdgeInsets.symmetric(horizontal: 12, vertical: 9)
                    : const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                child: Row(
                  children: [
                    if (_isClassic) ...[
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: (isOverall ? U.primary : scopeCol)
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Icon(
                          isOverall
                              ? Icons.pie_chart_rounded
                              : Icons.menu_book_rounded,
                          size: 15,
                          color: isOverall ? U.primary : scopeCol,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              isOverall ? 'OVERALL' : 'SUBJECT',
                              style: GoogleFonts.outfit(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.0,
                                color: U.sub,
                              ),
                            ),
                            Text(
                              scopeTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.outfit(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: U.text,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: scopeCol.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${currentPct.toStringAsFixed(0)}%',
                          style: GoogleFonts.robotoFlex(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: scopeCol,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: U.sub,
                      ),
                    ] else ...[
                      Icon(
                        isOverall
                            ? Icons.pie_chart_outline_rounded
                            : Icons.menu_book_outlined,
                        size: 18,
                        color: isOverall ? cs.primary : scopeCol,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          scopeTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${currentPct.toStringAsFixed(0)}%',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: scopeCol,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),

        // Target Toggle (75% / 65%)
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: _isClassic ? U.card : cs.surfaceContainer,
            borderRadius: BorderRadius.circular(_isClassic ? 16 : 14),
            border: _isClassic
                ? Border.all(
                    color: U.border.withValues(alpha: 0.7),
                    width: 0.9,
                  )
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildTargetOption(
                cs: cs,
                label: '75%',
                isSelected: targetPct == 75.0,
                onTap: () {
                  if (targetPct != 75.0 && widget.onTargetChanged != null) {
                    _haptic();
                    widget.onTargetChanged!(0.75);
                  }
                },
              ),
              _buildTargetOption(
                cs: cs,
                label: '65%',
                isSelected: targetPct == 65.0,
                onTap: () {
                  if (targetPct != 65.0 && widget.onTargetChanged != null) {
                    _haptic();
                    widget.onTargetChanged!(0.65);
                  }
                },
              ),
            ],
          ),
        ),

        if (isModified) ...[
          SizedBox(width: _isClassic ? 6 : 8),
          Material(
            color: _isClassic ? U.card : cs.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: _isClassic
                  ? BorderSide(
                      color: U.primary.withValues(alpha: 0.4),
                      width: 0.9,
                    )
                  : BorderSide.none,
            ),
            child: InkWell(
              onTap: _reset,
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: _isClassic ? 36 : 40,
                height: _isClassic ? 36 : 40,
                child: Icon(
                  Icons.restart_alt_rounded,
                  size: _isClassic ? 18 : 19,
                  color: _isClassic ? U.primary : cs.primary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTargetOption({
    required ColorScheme cs,
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: _isClassic
            ? const EdgeInsets.symmetric(horizontal: 9, vertical: 6)
            : const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected
              ? (_isClassic ? U.primary : cs.primaryContainer)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(_isClassic ? 12 : 11),
        ),
        child: Text(
          label,
          style: _uiFont(
            fontSize: _isClassic ? 11.5 : 12,
            fontWeight: isSelected
                ? (_isClassic ? FontWeight.w800 : FontWeight.w700)
                : (_isClassic ? FontWeight.w600 : FontWeight.w500),
            color: _isClassic
                ? (isSelected ? U.bg : U.sub)
                : (isSelected ? cs.onPrimaryContainer : cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroCard({
    required ColorScheme cs,
    required double projectedPct,
    required double deltaPct,
    required int projectedHeld,
    required int projectedAttended,
    required Color projectedColor,
    required bool isSafe,
    required double targetPct,
    required bool isModified,
    required int projectedSafeBunks,
    required int projectedRecoveryNeeded,
  }) {
    final summary = _isClassic
        ? (!isSafe
            ? 'Deficit: Attend $projectedRecoveryNeeded consecutive classes to hit ${targetPct.toInt()}%.'
            : (projectedSafeBunks > 0
                ? 'You can safely bunk $projectedSafeBunks more ${projectedSafeBunks == 1 ? "class" : "classes"} before dropping below ${targetPct.toInt()}%.'
                : 'Right at boundary (${targetPct.toInt()}%). Missing any class will cause a shortfall.'))
        : (!isSafe
            ? 'Attend $projectedRecoveryNeeded consecutive ${projectedRecoveryNeeded == 1 ? "class" : "classes"} to hit ${targetPct.toInt()}%.'
            : (projectedSafeBunks > 0
                ? 'Can safely miss $projectedSafeBunks more ${projectedSafeBunks == 1 ? "class" : "classes"}.'
                : 'Right at ${targetPct.toInt()}% — missing the next class drops below target.'));

    return Container(
      padding: EdgeInsets.all(_isClassic ? 18 : 20),
      decoration: _cardDecoration(
        cs,
        radius: _isClassic ? 22 : 20,
        borderColor: projectedColor.withValues(alpha: isModified ? 0.45 : 0.25),
        borderWidth: 1.1,
        boxShadow: [
          BoxShadow(
            color: projectedColor.withValues(alpha: _isDark ? 0.12 : 0.04),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_isClassic) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: projectedColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  isModified ? 'PROJECTED ATTENDANCE' : 'CURRENT STATUS',
                  style: GoogleFonts.outfit(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: U.sub,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: projectedColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    isSafe
                        ? 'Safe (≥${targetPct.toInt()}%)'
                        : 'Shortfall (<${targetPct.toInt()}%)',
                    style: GoogleFonts.outfit(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: projectedColor,
                    ),
                  ),
                ),
              ] else ...[
                Text(
                  isModified ? 'Projected' : 'Current',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                Text(
                  isSafe
                      ? 'Safe (≥${targetPct.toInt()}%)'
                      : 'Below ${targetPct.toInt()}%',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: projectedColor,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),

          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${projectedPct.toStringAsFixed(1)}%',
                style: _uiFont(
                  fontSize: 42,
                  fontWeight: _isClassic ? FontWeight.w800 : FontWeight.w700,
                  color: projectedColor,
                  letterSpacing: _isClassic ? -1.0 : -1.4,
                  height: 1.0,
                ),
              ),
              if (isModified) ...[
                SizedBox(width: _isClassic ? 8 : 10),
                if (_isClassic)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: (deltaPct >= 0 ? _emerald : _coralRed)
                          .withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          deltaPct >= 0
                              ? Icons.trending_up_rounded
                              : Icons.trending_down_rounded,
                          size: 13,
                          color: deltaPct >= 0 ? _emerald : _coralRed,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          '${deltaPct >= 0 ? '+' : ''}${deltaPct.toStringAsFixed(1)}%',
                          style: GoogleFonts.robotoFlex(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: deltaPct >= 0 ? _emerald : _coralRed,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Text(
                    '${deltaPct >= 0 ? '+' : ''}${deltaPct.toStringAsFixed(1)}%',
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: deltaPct >= 0 ? _emerald : _coralRed,
                    ),
                  ),
              ],
              const Spacer(),
              Text(
                _isClassic
                    ? '$projectedAttended / $projectedHeld classes'
                    : '$projectedAttended / $projectedHeld',
                style: _uiFont(
                  fontSize: _isClassic ? 12.5 : 13,
                  fontWeight: _isClassic ? FontWeight.w600 : FontWeight.w500,
                  color: _isClassic ? U.sub : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          SizedBox(height: _isClassic ? 12 : 14),

          _buildMilestoneProgressBar(
            cs: cs,
            projectedPct: projectedPct,
            targetPct: targetPct,
            projectedColor: projectedColor,
          ),
          SizedBox(height: _isClassic ? 12 : 14),

          if (_isClassic)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: projectedColor.withValues(alpha: _isDark ? 0.12 : 0.07),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: projectedColor.withValues(alpha: 0.28),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    isSafe
                        ? Icons.check_circle_rounded
                        : Icons.info_outline_rounded,
                    size: 17,
                    color: projectedColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      summary,
                      style: GoogleFonts.outfit(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: U.text,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Text(
              summary,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: cs.onSurfaceVariant,
                height: 1.35,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMilestoneProgressBar({
    required ColorScheme cs,
    required double projectedPct,
    required double targetPct,
    required Color projectedColor,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        final targetPosition = (targetPct / 100.0).clamp(0.0, 1.0) * totalWidth;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(_isClassic ? 5 : 999),
              child: SizedBox(
                height: _isClassic ? 7 : 6,
                child: Stack(
                  children: [
                    Container(
                      color: _isClassic
                          ? U.border.withValues(alpha: 0.35)
                          : cs.surfaceContainerHighest,
                    ),
                    FractionallySizedBox(
                      widthFactor: (projectedPct / 100.0).clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: projectedColor,
                          borderRadius:
                              BorderRadius.circular(_isClassic ? 5 : 999),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: (targetPosition - (_isClassic ? 1.5 : 1))
                  .clamp(0.0, totalWidth - (_isClassic ? 3 : 2)),
              top: -3,
              child: Container(
                width: _isClassic ? 3 : 2,
                height: _isClassic ? 13 : 12,
                decoration: BoxDecoration(
                  color: _isClassic ? U.text : cs.onSurface,
                  borderRadius: BorderRadius.circular(_isClassic ? 1.5 : 1),
                  boxShadow: _isClassic
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 3,
                          ),
                        ]
                      : null,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBunkSliderCard({
    required ColorScheme cs,
    required int baselineSafeBunks,
    required int bunkCount,
    required int recoveryNeeded,
    required int safeBunksRemaining,
    required double targetPct,
  }) {
    final bool causingDeficit = recoveryNeeded > 0;

    return Container(
      padding: EdgeInsets.all(_isClassic ? 16 : 18),
      decoration: _cardDecoration(
        cs,
        radius: 20,
        borderColor: bunkCount > 0
            ? _coralRed.withValues(alpha: 0.45)
            : U.border.withValues(alpha: 0.7),
        borderWidth: bunkCount > 0 ? 1.1 : 0.8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_isClassic) ...[
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: _coralRed.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.event_busy_rounded,
                    size: 15,
                    color: _coralRed,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'BUNK / SKIP CLASSES',
                        style: GoogleFonts.outfit(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: U.sub,
                        ),
                      ),
                      Text(
                        'Simulate missing classes',
                        style: GoogleFonts.outfit(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: U.text,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: bunkCount > 0
                        ? _coralRed.withValues(alpha: 0.15)
                        : U.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: bunkCount > 0
                          ? _coralRed.withValues(alpha: 0.4)
                          : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    '$bunkCount ${bunkCount == 1 ? "bunk" : "bunks"}',
                    style: GoogleFonts.outfit(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: bunkCount > 0 ? _coralRed : U.sub,
                    ),
                  ),
                ),
              ] else ...[
                Text(
                  'Bunk classes',
                  style: GoogleFonts.inter(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                const Spacer(),
                Text(
                  '$bunkCount ${bunkCount == 1 ? "class" : "classes"}',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: bunkCount > 0 ? _coralRed : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          SizedBox(height: _isClassic ? 10 : 8),

          Row(
            children: [
              _buildStepperBtn(
                cs: cs,
                icon: Icons.remove_rounded,
                enabled: bunkCount > 0,
                onTap: () {
                  _haptic();
                  setState(() => _bunkCount = math.max(0, _bunkCount - 1));
                },
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderThemeData(
                    trackHeight: _isClassic ? 5 : 4,
                    activeTrackColor: _coralRed,
                    inactiveTrackColor: _isClassic
                        ? U.border.withValues(alpha: 0.35)
                        : cs.surfaceContainerHighest,
                    thumbColor: _coralRed,
                    overlayColor: _coralRed.withValues(alpha: 0.14),
                    thumbShape: RoundSliderThumbShape(
                      enabledThumbRadius: _isClassic ? 8 : 7,
                      elevation: _isClassic ? 2 : 0,
                    ),
                    overlayShape: RoundSliderOverlayShape(
                      overlayRadius: _isClassic ? 15 : 14,
                    ),
                  ),
                  child: Slider(
                    value: bunkCount.toDouble(),
                    min: 0,
                    max: _maxSliderVal.toDouble(),
                    divisions: _maxSliderVal,
                    onChanged: (v) {
                      final val = v.round();
                      if (val != _bunkCount) {
                        _haptic();
                        setState(() => _bunkCount = val);
                      }
                    },
                  ),
                ),
              ),
              _buildStepperBtn(
                cs: cs,
                icon: Icons.add_rounded,
                enabled: bunkCount < _maxSliderVal,
                onTap: () {
                  _haptic();
                  setState(
                    () => _bunkCount = math.min(_maxSliderVal, _bunkCount + 1),
                  );
                },
              ),
            ],
          ),
          if (!_isClassic) const SizedBox(height: 6),

          Row(
            children: [
              _buildQuickPill(
                cs: cs,
                label: '+1',
                accentColor: _coralRed,
                onTap: () {
                  _haptic();
                  setState(
                    () => _bunkCount = math.min(_maxSliderVal, _bunkCount + 1),
                  );
                },
              ),
              const SizedBox(width: 6),
              _buildQuickPill(
                cs: cs,
                label: '+2',
                accentColor: _coralRed,
                onTap: () {
                  _haptic();
                  setState(
                    () => _bunkCount = math.min(_maxSliderVal, _bunkCount + 2),
                  );
                },
              ),
              const SizedBox(width: 6),
              _buildQuickPill(
                cs: cs,
                label: '+3',
                accentColor: _coralRed,
                onTap: () {
                  _haptic();
                  setState(
                    () => _bunkCount = math.min(_maxSliderVal, _bunkCount + 3),
                  );
                },
              ),
              if (baselineSafeBunks > 0) ...[
                const SizedBox(width: 6),
                _buildQuickPill(
                  cs: cs,
                  label: _isClassic
                      ? 'Max Safe ($baselineSafeBunks)'
                      : 'Max safe ($baselineSafeBunks)',
                  accentColor: _emerald,
                  isSelected: bunkCount == baselineSafeBunks,
                  onTap: () {
                    _haptic();
                    setState(() => _bunkCount = baselineSafeBunks);
                  },
                ),
              ],
              const Spacer(),
              if (bunkCount > 0)
                GestureDetector(
                  onTap: () {
                    _haptic();
                    setState(() => _bunkCount = 0);
                  },
                  child: Padding(
                    padding: _isClassic
                        ? const EdgeInsets.symmetric(horizontal: 4, vertical: 4)
                        : EdgeInsets.zero,
                    child: Text(
                      'Clear',
                      style: _uiFont(
                        fontSize: _isClassic ? 11 : 12,
                        fontWeight:
                            _isClassic ? FontWeight.w700 : FontWeight.w600,
                        color: _isClassic ? U.sub : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),

          if (_isClassic)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8.5,
              ),
              decoration: BoxDecoration(
                color: (causingDeficit ? _coralRed : _emerald)
                    .withValues(alpha: _isDark ? 0.12 : 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: (causingDeficit ? _coralRed : _emerald)
                      .withValues(alpha: 0.35),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    causingDeficit
                        ? Icons.school_rounded
                        : Icons.shield_rounded,
                    size: 16,
                    color: causingDeficit ? _coralRed : _emerald,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: GoogleFonts.outfit(
                          fontSize: 12,
                          color: U.text,
                          height: 1.25,
                        ),
                        children: causingDeficit
                            ? [
                                const TextSpan(
                                  text: 'To make up for this bunk: attend ',
                                ),
                                TextSpan(
                                  text: '+$recoveryNeeded classes in a row',
                                  style: GoogleFonts.outfit(
                                    fontWeight: FontWeight.w800,
                                    color: _coralRed,
                                  ),
                                ),
                                TextSpan(
                                  text: ' to reach ${targetPct.toInt()}%.',
                                ),
                              ]
                            : [
                                TextSpan(
                                  text: bunkCount > 0
                                      ? 'Still safe! '
                                      : 'Current standing: ',
                                ),
                                TextSpan(
                                  text: '$safeBunksRemaining bunks remaining',
                                  style: GoogleFonts.outfit(
                                    fontWeight: FontWeight.w800,
                                    color: _emerald,
                                  ),
                                ),
                                TextSpan(
                                  text:
                                      ' before falling below ${targetPct.toInt()}%.',
                                ),
                              ],
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Text.rich(
              TextSpan(
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: cs.onSurfaceVariant,
                  height: 1.35,
                ),
                children: causingDeficit
                    ? [
                        const TextSpan(text: 'Recovery needed: attend '),
                        TextSpan(
                          text: '+$recoveryNeeded in a row',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700,
                            color: _coralRed,
                          ),
                        ),
                        TextSpan(text: ' to reach ${targetPct.toInt()}%.'),
                      ]
                    : [
                        TextSpan(
                          text: '$safeBunksRemaining safe bunks left',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700,
                            color: _emerald,
                          ),
                        ),
                        TextSpan(
                          text:
                              ' before dropping below ${targetPct.toInt()}%.',
                        ),
                      ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAttendSliderCard({
    required ColorScheme cs,
    required int attendCount,
    required int baselineRecoveryNeeded,
    required int recoveryNeededNow,
    required int safeBunksUnlocked,
    required int extraBunksEarned,
    required double targetPct,
  }) {
    final bool recoveringDeficit = baselineRecoveryNeeded > 0;

    return Container(
      padding: EdgeInsets.all(_isClassic ? 16 : 18),
      decoration: _cardDecoration(
        cs,
        radius: 20,
        borderColor: attendCount > 0
            ? _emerald.withValues(alpha: 0.45)
            : U.border.withValues(alpha: 0.7),
        borderWidth: attendCount > 0 ? 1.1 : 0.8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_isClassic) ...[
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: _emerald.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.school_rounded,
                    size: 15,
                    color: _emerald,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ATTEND CLASSES',
                        style: GoogleFonts.outfit(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: U.sub,
                        ),
                      ),
                      Text(
                        'Simulate attending next classes',
                        style: GoogleFonts.outfit(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: U.text,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: attendCount > 0
                        ? _emerald.withValues(alpha: 0.15)
                        : U.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: attendCount > 0
                          ? _emerald.withValues(alpha: 0.4)
                          : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    '+$attendCount ${attendCount == 1 ? "class" : "classes"}',
                    style: GoogleFonts.outfit(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: attendCount > 0 ? _emerald : U.sub,
                    ),
                  ),
                ),
              ] else ...[
                Text(
                  'Attend classes',
                  style: GoogleFonts.inter(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                const Spacer(),
                Text(
                  '+$attendCount ${attendCount == 1 ? "class" : "classes"}',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: attendCount > 0 ? _emerald : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          SizedBox(height: _isClassic ? 10 : 8),

          Row(
            children: [
              _buildStepperBtn(
                cs: cs,
                icon: Icons.remove_rounded,
                enabled: attendCount > 0,
                onTap: () {
                  _haptic();
                  setState(() => _attendCount = math.max(0, _attendCount - 1));
                },
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderThemeData(
                    trackHeight: _isClassic ? 5 : 4,
                    activeTrackColor: _emerald,
                    inactiveTrackColor: _isClassic
                        ? U.border.withValues(alpha: 0.35)
                        : cs.surfaceContainerHighest,
                    thumbColor: _emerald,
                    overlayColor: _emerald.withValues(alpha: 0.14),
                    thumbShape: RoundSliderThumbShape(
                      enabledThumbRadius: _isClassic ? 8 : 7,
                      elevation: _isClassic ? 2 : 0,
                    ),
                    overlayShape: RoundSliderOverlayShape(
                      overlayRadius: _isClassic ? 15 : 14,
                    ),
                  ),
                  child: Slider(
                    value: attendCount.toDouble(),
                    min: 0,
                    max: _maxSliderVal.toDouble(),
                    divisions: _maxSliderVal,
                    onChanged: (v) {
                      final val = v.round();
                      if (val != _attendCount) {
                        _haptic();
                        setState(() => _attendCount = val);
                      }
                    },
                  ),
                ),
              ),
              _buildStepperBtn(
                cs: cs,
                icon: Icons.add_rounded,
                enabled: attendCount < _maxSliderVal,
                onTap: () {
                  _haptic();
                  setState(
                    () => _attendCount =
                        math.min(_maxSliderVal, _attendCount + 1),
                  );
                },
              ),
            ],
          ),
          if (!_isClassic) const SizedBox(height: 6),

          Row(
            children: [
              for (final step in const [1, 3, 5, 10]) ...[
                _buildQuickPill(
                  cs: cs,
                  label: '+$step',
                  accentColor: _emerald,
                  onTap: () {
                    _haptic();
                    setState(
                      () => _attendCount =
                          math.min(_maxSliderVal, _attendCount + step),
                    );
                  },
                ),
                const SizedBox(width: 6),
              ],
              const Spacer(),
              if (attendCount > 0)
                GestureDetector(
                  onTap: () {
                    _haptic();
                    setState(() => _attendCount = 0);
                  },
                  child: Padding(
                    padding: _isClassic
                        ? const EdgeInsets.symmetric(horizontal: 4, vertical: 4)
                        : EdgeInsets.zero,
                    child: Text(
                      'Clear',
                      style: _uiFont(
                        fontSize: _isClassic ? 11 : 12,
                        fontWeight:
                            _isClassic ? FontWeight.w700 : FontWeight.w600,
                        color: _isClassic ? U.sub : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),

          if (_isClassic)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8.5,
              ),
              decoration: BoxDecoration(
                color: _emerald.withValues(alpha: _isDark ? 0.12 : 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _emerald.withValues(alpha: 0.35),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    recoveringDeficit && recoveryNeededNow > 0
                        ? Icons.trending_up_rounded
                        : Icons.lock_open_rounded,
                    size: 16,
                    color: _emerald,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: GoogleFonts.outfit(
                          fontSize: 12,
                          color: U.text,
                          height: 1.25,
                        ),
                        children: _buildAttendInsightSpans(
                          attendCount: attendCount,
                          recoveringDeficit: recoveringDeficit,
                          recoveryNeededNow: recoveryNeededNow,
                          safeBunksUnlocked: safeBunksUnlocked,
                          extraBunksEarned: extraBunksEarned,
                          targetPct: targetPct,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Text.rich(
              TextSpan(
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: cs.onSurfaceVariant,
                  height: 1.35,
                ),
                children: _buildAttendInsightSpans(
                  attendCount: attendCount,
                  recoveringDeficit: recoveringDeficit,
                  recoveryNeededNow: recoveryNeededNow,
                  safeBunksUnlocked: safeBunksUnlocked,
                  extraBunksEarned: extraBunksEarned,
                  targetPct: targetPct,
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<TextSpan> _buildAttendInsightSpans({
    required int attendCount,
    required bool recoveringDeficit,
    required int recoveryNeededNow,
    required int safeBunksUnlocked,
    required int extraBunksEarned,
    required double targetPct,
  }) {
    final boldWeight = _isClassic ? FontWeight.w800 : FontWeight.w700;
    if (recoveringDeficit) {
      if (recoveryNeededNow > 0) {
        return [
          TextSpan(text: _isClassic ? 'Reduces debt: ' : 'Still need '),
          TextSpan(
            text: _isClassic
                ? 'only $recoveryNeededNow more classes needed'
                : '$recoveryNeededNow more',
            style: _uiFont(fontWeight: boldWeight, color: _amber),
          ),
          TextSpan(text: ' to reach ${targetPct.toInt()}%.'),
        ];
      }
      return [
        TextSpan(
          text: _isClassic ? 'Target reached! ' : 'Target reached — unlocks ',
        ),
        TextSpan(
          text: _isClassic
              ? 'Unlocks $safeBunksUnlocked safe bunks'
              : '$safeBunksUnlocked safe bunks',
          style: _uiFont(fontWeight: boldWeight, color: _emerald),
        ),
        TextSpan(
          text: _isClassic ? ' after attending $attendCount classes!' : '.',
        ),
      ];
    }

    if (attendCount > 0) {
      return [
        TextSpan(text: _isClassic ? 'Earns you ' : 'Earns '),
        TextSpan(
          text: _isClassic
              ? '+$extraBunksEarned extra safe bunks'
              : '+$extraBunksEarned extra bunks',
          style: _uiFont(fontWeight: boldWeight, color: _emerald),
        ),
        TextSpan(
          text: _isClassic
              ? ' (Total safety cushion: $safeBunksUnlocked bunks).'
              : ' ($safeBunksUnlocked total cushion).',
        ),
      ];
    }

    if (_isClassic) {
      return [
        const TextSpan(text: 'Attending upcoming classes will '),
        TextSpan(
          text: 'earn you additional safe bunks',
          style: GoogleFonts.outfit(
            fontWeight: FontWeight.w800,
            color: _emerald,
          ),
        ),
        const TextSpan(text: ' above your current cushion.'),
      ];
    }

    return [
      const TextSpan(text: 'Attending upcoming classes builds extra safe bunks.'),
    ];
  }

  Widget _buildQuickScenarios({
    required ColorScheme cs,
    required int currentHeld,
    required int currentAttended,
    required double targetPct,
  }) {
    if (currentHeld <= 0) return const SizedBox.shrink();
    const testCases = [1, 2, 3, 5];

    return Container(
      padding: EdgeInsets.all(_isClassic ? 16 : 18),
      decoration: _cardDecoration(cs, radius: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_isClassic) ...[
                Icon(Icons.swap_horiz_rounded, size: 16, color: U.primary),
                const SizedBox(width: 6),
                Text(
                  'QUICK BUNK ⇄ RECOVERY MATRIX',
                  style: GoogleFonts.outfit(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: U.sub,
                  ),
                ),
              ] else
                Text(
                  'Quick scenarios',
                  style: GoogleFonts.inter(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
              const Spacer(),
              Text(
                'Target ${targetPct.toInt()}%',
                style: _uiFont(
                  fontSize: _isClassic ? 10.5 : 12,
                  fontWeight: _isClassic ? FontWeight.w600 : FontWeight.w400,
                  color: _isClassic ? U.sub : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (_isClassic) ...[
            const SizedBox(height: 10),
            Text(
              'Tap any scenario below to instantly preview what it takes to bounce back:',
              style: GoogleFonts.outfit(fontSize: 11.5, color: U.sub),
            ),
            const SizedBox(height: 10),
          ] else
            const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: testCases.map((bunks) {
                final heldWithBunks = currentHeld + bunks;
                final recoveryNeeded = _calcClassesToRecover(
                  currentAttended,
                  heldWithBunks,
                  targetPct,
                );
                final safeLeft = _calcSafeBunks(
                  currentAttended,
                  heldWithBunks,
                  targetPct,
                );
                final isSelected = _bunkCount == bunks && _attendCount == 0;

                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Material(
                    color: _isClassic
                        ? (isSelected
                            ? U.primary.withValues(alpha: 0.15)
                            : U.surfaceContainerHigh.withValues(alpha: 0.5))
                        : (isSelected
                            ? cs.primaryContainer
                            : cs.surfaceContainerHigh),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: _isClassic
                          ? BorderSide(
                              color: isSelected
                                  ? U.primary
                                  : U.outlineVariant.withValues(alpha: 0.3),
                              width: isSelected ? 1.2 : 0.8,
                            )
                          : BorderSide.none,
                    ),
                    child: InkWell(
                      onTap: () {
                        _haptic();
                        setState(() {
                          _bunkCount = bunks;
                          _attendCount = 0;
                        });
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: _isClassic ? 12 : 14,
                          vertical: 10,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _isClassic
                                      ? 'Bunk $bunks ${bunks == 1 ? "class" : "classes"}'
                                      : 'Bunk $bunks',
                                  style: _uiFont(
                                    fontSize: _isClassic ? 12 : 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: _isClassic
                                        ? _coralRed
                                        : (isSelected
                                            ? cs.onPrimaryContainer
                                            : _coralRed),
                                  ),
                                ),
                                if (_isClassic) ...[
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 11,
                                    color: _coralRed,
                                  ),
                                ],
                              ],
                            ),
                            SizedBox(height: _isClassic ? 3 : 2),
                            Text(
                              _isClassic
                                  ? (recoveryNeeded > 0
                                      ? 'Attend $recoveryNeeded in a row'
                                      : '$safeLeft safe bunks left')
                                  : (recoveryNeeded > 0
                                      ? 'Attend $recoveryNeeded'
                                      : '$safeLeft safe left'),
                              style: _uiFont(
                                fontSize: 11.5,
                                fontWeight: _isClassic
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: (!_isClassic && isSelected)
                                    ? cs.onPrimaryContainer
                                        .withValues(alpha: 0.85)
                                    : (recoveryNeeded > 0 ? _amber : _emerald),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepperBtn({
    required ColorScheme cs,
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Material(
      color: _isClassic
          ? (enabled
              ? U.surfaceContainerHigh
              : U.surfaceContainerHigh.withValues(alpha: 0.3))
          : (enabled
              ? cs.surfaceContainerHigh
              : cs.surfaceContainerHigh.withValues(alpha: 0.4)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: _isClassic
            ? BorderSide(
                color: enabled
                    ? U.outlineVariant.withValues(alpha: 0.35)
                    : Colors.transparent,
              )
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 32,
          height: 32,
          child: Icon(
            icon,
            size: 16,
            color: _isClassic
                ? (enabled ? U.text : U.sub.withValues(alpha: 0.3))
                : (enabled
                    ? cs.onSurface
                    : cs.onSurfaceVariant.withValues(alpha: 0.3)),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickPill({
    required ColorScheme cs,
    required String label,
    required VoidCallback onTap,
    Color? accentColor,
    bool isSelected = false,
  }) {
    final pillAccent = accentColor ?? (_isClassic ? U.primary : cs.primary);
    return Material(
      color: _isClassic
          ? (isSelected
              ? pillAccent.withValues(alpha: 0.22)
              : U.surfaceContainerHigh.withValues(alpha: 0.6))
          : (isSelected
              ? pillAccent.withValues(alpha: 0.16)
              : cs.surfaceContainerHigh),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_isClassic ? 8 : 10),
        side: _isClassic
            ? BorderSide(
                color: isSelected
                    ? pillAccent.withValues(alpha: 0.65)
                    : U.outlineVariant.withValues(alpha: 0.3),
                width: isSelected ? 1.1 : 0.8,
              )
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(_isClassic ? 8 : 10),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: _isClassic ? 9 : 10,
            vertical: _isClassic ? 4.5 : 6,
          ),
          child: Text(
            label,
            style: _uiFont(
              fontSize: _isClassic ? 11 : 11.5,
              fontWeight: _isClassic
                  ? (isSelected ? FontWeight.w800 : FontWeight.w600)
                  : FontWeight.w600,
              color: isSelected
                  ? pillAccent
                  : (_isClassic ? U.text : cs.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }

  void _showSubjectPickerSheet({
    required BuildContext context,
    required List<Map<String, dynamic>> subjects,
  }) {
    final cs = Theme.of(context).colorScheme;
    final overallHeld =
        (widget.attendanceData?['totalClasses'] as num?)?.toInt() ??
            _fallbackHeld;
    final overallAttended =
        (widget.attendanceData?['totalAttended'] as num?)?.toInt() ??
            _fallbackAttended;
    final overallPct =
        overallHeld > 0 ? (overallAttended / overallHeld) * 100.0 : 0.0;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        String searchQuery = '';
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final filteredSubjects = subjects.where((s) {
              if (searchQuery.trim().isEmpty) return true;
              final name = (s['subject'] ?? '').toString().toLowerCase();
              return name.contains(searchQuery.toLowerCase());
            }).toList();

            return Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.75,
              ),
              decoration: BoxDecoration(
                color: _isClassic ? U.card : cs.surfaceContainer,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(_isClassic ? 26 : 28),
                ),
                border: _isClassic
                    ? Border.all(
                        color: U.border.withValues(alpha: 0.8),
                        width: 1.0,
                      )
                    : null,
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        margin: const EdgeInsets.only(top: 12, bottom: 10),
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: (_isClassic ? U.sub : cs.onSurfaceVariant)
                              .withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 12, 12),
                      child: Row(
                        children: [
                          Text(
                            _isClassic
                                ? 'Select Attendance Scope'
                                : 'Select scope',
                            style: _uiFont(
                              fontSize: _isClassic ? 16 : 18,
                              fontWeight: FontWeight.w700,
                              color: _isClassic ? U.text : cs.onSurface,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 20),
                            color: _isClassic ? U.sub : cs.onSurfaceVariant,
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                    ),
                    if (subjects.length > 4)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Container(
                          height: 44,
                          padding: EdgeInsets.symmetric(
                            horizontal: _isClassic ? 12 : 14,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(
                              _isClassic ? 12 : 22,
                            ),
                            border: _isClassic
                                ? Border.all(
                                    color: U.outlineVariant
                                        .withValues(alpha: 0.3),
                                  )
                                : null,
                          ),
                          child: TextField(
                            onChanged: (val) =>
                                setSheetState(() => searchQuery = val),
                            style: _uiFont(
                              fontSize: _isClassic ? 13 : 14,
                              color: _isClassic ? U.text : cs.onSurface,
                            ),
                            decoration: InputDecoration(
                              icon: Icon(
                                Icons.search_rounded,
                                size: 18,
                                color: _isClassic ? U.sub : cs.onSurfaceVariant,
                              ),
                              hintText: _isClassic
                                  ? 'Search subjects...'
                                  : 'Search subjects',
                              hintStyle: _uiFont(
                                fontSize: _isClassic ? 13 : 14,
                                color: (_isClassic
                                        ? U.sub
                                        : cs.onSurfaceVariant)
                                    .withValues(alpha: 0.7),
                              ),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 11),
                            ),
                          ),
                        ),
                      ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                        children: [
                          _buildPickerOption(
                            cs: cs,
                            title: 'Overall Attendance',
                            subtitle: _isClassic
                                ? '$overallAttended / $overallHeld total classes'
                                : '$overallAttended / $overallHeld classes',
                            percentage: overallPct,
                            icon: _isClassic
                                ? Icons.pie_chart_rounded
                                : Icons.pie_chart_outline_rounded,
                            isSelected: _selectedScope == '__overall__',
                            onTap: () {
                              _haptic();
                              setState(() {
                                _selectedScope = '__overall__';
                                _bunkCount = 0;
                                _attendCount = 0;
                              });
                              Navigator.pop(ctx);
                            },
                          ),
                          if (filteredSubjects.isNotEmpty) ...[
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(6, 14, 6, 8),
                              child: Text(
                                _isClassic ? 'SUBJECTS' : 'Subjects',
                                style: _uiFont(
                                  fontSize: _isClassic ? 9.5 : 12.5,
                                  fontWeight: _isClassic
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  letterSpacing: _isClassic ? 1.0 : null,
                                  color: _isClassic
                                      ? U.sub
                                      : cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            ...filteredSubjects.map((sub) {
                              final name =
                                  (sub['subject'] ?? 'Subject').toString();
                              final attended =
                                  (sub['attendedClasses'] as num?)?.toInt() ??
                                      0;
                              final held =
                                  (sub['totalClasses'] as num?)?.toInt() ?? 0;
                              final pct =
                                  (sub['percentage'] as num?)?.toDouble() ??
                                      (held > 0
                                          ? (attended / held) * 100.0
                                          : 0.0);

                              return Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: _buildPickerOption(
                                  cs: cs,
                                  title: name,
                                  subtitle: _isClassic
                                      ? '$attended / $held attended'
                                      : '$attended / $held classes',
                                  percentage: pct,
                                  icon: _isClassic
                                      ? Icons.menu_book_rounded
                                      : Icons.menu_book_outlined,
                                  isSelected: _selectedScope == name,
                                  onTap: () {
                                    _haptic();
                                    setState(() {
                                      _selectedScope = name;
                                      _bunkCount = 0;
                                      _attendCount = 0;
                                    });
                                    Navigator.pop(ctx);
                                  },
                                ),
                              );
                            }),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPickerOption({
    required ColorScheme cs,
    required String title,
    required String subtitle,
    required double percentage,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final Color col = _statusColor(percentage);

    return Material(
      color: _isClassic
          ? (isSelected
              ? U.primary.withValues(alpha: 0.12)
              : U.surfaceContainerHigh.withValues(alpha: 0.4))
          : (isSelected
              ? cs.primaryContainer.withValues(alpha: 0.5)
              : cs.surfaceContainerHigh),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: _isClassic
            ? BorderSide(
                color: isSelected
                    ? U.primary.withValues(alpha: 0.5)
                    : U.outlineVariant.withValues(alpha: 0.25),
                width: isSelected ? 1.2 : 0.8,
              )
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: _isClassic ? 12 : 14,
            vertical: _isClassic ? 10 : 12,
          ),
          child: Row(
            children: [
              if (_isClassic) ...[
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: col.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, size: 16, color: col),
                ),
                const SizedBox(width: 10),
              ] else ...[
                Icon(icon, size: 18, color: col),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _uiFont(
                        fontSize: _isClassic ? 13 : 14,
                        fontWeight: _isClassic
                            ? (isSelected ? FontWeight.w700 : FontWeight.w600)
                            : (isSelected ? FontWeight.w600 : FontWeight.w500),
                        color: _isClassic
                            ? (isSelected ? U.primary : U.text)
                            : cs.onSurface,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: _uiFont(
                        fontSize: _isClassic ? 11 : 12,
                        color: _isClassic ? U.sub : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (_isClassic)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: col.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    '${percentage.toStringAsFixed(0)}%',
                    style: GoogleFonts.robotoFlex(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: col,
                    ),
                  ),
                )
              else
                Text(
                  '${percentage.toStringAsFixed(0)}%',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: col,
                  ),
                ),
              if (isSelected) ...[
                SizedBox(width: _isClassic ? 6 : 8),
                Icon(
                  Icons.check_rounded,
                  size: _isClassic ? 16 : 18,
                  color: _isClassic ? U.primary : cs.primary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
