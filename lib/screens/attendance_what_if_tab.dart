// lib/screens/attendance_what_if_tab.dart
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../theme/attendance_colors.dart';
import '../utils/attendance_subject_utils.dart';

/// Interceptor-styled Material 3 What-If attendance simulator.
/// Designed for minimal copy, fast real-time interaction, and direct custom numbers.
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
  static const String _overallScope = '__overall__';
  static const String _customScope = '__custom__';
  static const int _baseSliderMax = 30;
  static const int _maxInputVal = 9999;
  static const int _fallbackHeld = 40;
  static const int _fallbackAttended = 32;

  static Color _emerald(ColorScheme cs) => AttendanceColors.safe(cs);
  static Color _amber(ColorScheme cs) => AttendanceColors.warning(cs);
  static Color _coralRed(ColorScheme cs) => AttendanceColors.critical(cs);

  String _selectedScope = _overallScope;
  int _bunkCount = 0;
  int _attendCount = 0;
  int? _customTargetPct;
  late int _customAttended;
  late int _customHeld;

  late final TextEditingController _bunkController;
  late final TextEditingController _attendController;
  late final TextEditingController _customAttendedController;
  late final TextEditingController _customHeldController;

  late final FocusNode _bunkFocus;
  late final FocusNode _attendFocus;
  late final FocusNode _customAttendedFocus;
  late final FocusNode _customHeldFocus;

  @override
  void initState() {
    super.initState();
    _customAttended =
        (widget.attendanceData?['totalAttended'] as num?)?.toInt() ??
            _fallbackAttended;
    _customHeld =
        (widget.attendanceData?['totalClasses'] as num?)?.toInt() ??
            _fallbackHeld;
    if (_customHeld <= 0) {
      _customHeld = _fallbackHeld;
      _customAttended = _fallbackAttended;
    }

    _bunkController = TextEditingController(text: '0');
    _attendController = TextEditingController(text: '0');
    _customAttendedController = TextEditingController(text: '$_customAttended');
    _customHeldController = TextEditingController(text: '$_customHeld');

    _bunkFocus = FocusNode();
    _attendFocus = FocusNode();
    _customAttendedFocus = FocusNode();
    _customHeldFocus = FocusNode();

    _bindNumericFocus(_bunkFocus, _bunkController, () => '$_bunkCount');
    _bindNumericFocus(_attendFocus, _attendController, () => '$_attendCount');
    _bindNumericFocus(
      _customAttendedFocus,
      _customAttendedController,
      () => '$_customAttended',
    );
    _bindNumericFocus(
      _customHeldFocus,
      _customHeldController,
      () => '$_customHeld',
    );
  }

  void _bindNumericFocus(
    FocusNode node,
    TextEditingController controller,
    String Function() fallbackText,
  ) {
    node.addListener(() {
      if (node.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !node.hasFocus) return;
          controller.selection = TextSelection(
            baseOffset: 0,
            extentOffset: controller.text.length,
          );
        });
      } else {
        final normalized = fallbackText();
        if (controller.text != normalized) {
          controller.text = normalized;
        }
        if (mounted) setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(covariant AttendanceWhatIfTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attendanceData != widget.attendanceData) {
      final subjects = _getSubjectList();
      if (_selectedScope != _overallScope &&
          _selectedScope != _customScope &&
          !subjects.any((s) => s['subject'] == _selectedScope)) {
        setState(() => _selectedScope = _overallScope);
      }
    }
  }

  @override
  void dispose() {
    _bunkController.dispose();
    _attendController.dispose();
    _customAttendedController.dispose();
    _customHeldController.dispose();
    _bunkFocus.dispose();
    _attendFocus.dispose();
    _customAttendedFocus.dispose();
    _customHeldFocus.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _getSubjectList() {
    final data = widget.attendanceData;
    if (data == null) return const [];
    final raw = (data['subjects'] as List<dynamic>? ?? const []);
    return groupAttendanceSubjects(raw).map((g) => g.toMap()).toList();
  }

  void _haptic() => HapticFeedback.selectionClick();

  void _setControllerText(TextEditingController controller, int value) {
    final next = '$value';
    if (controller.text != next) {
      controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
  }

  void _setBunkCount(int value, {bool syncController = true}) {
    final clamped = value.clamp(0, _maxInputVal);
    if (syncController) _setControllerText(_bunkController, clamped);
    if (_bunkCount != clamped) {
      setState(() => _bunkCount = clamped);
    }
  }

  void _setAttendCount(int value, {bool syncController = true}) {
    final clamped = value.clamp(0, _maxInputVal);
    if (syncController) _setControllerText(_attendController, clamped);
    if (_attendCount != clamped) {
      setState(() => _attendCount = clamped);
    }
  }

  void _resetAll() {
    _haptic();
    FocusScope.of(context).unfocus();
    setState(() {
      _bunkCount = 0;
      _attendCount = 0;
      _customTargetPct = null;
    });
    _setControllerText(_bunkController, 0);
    _setControllerText(_attendController, 0);
  }

  void _enterCustomScope({int? seedAttended, int? seedHeld}) {
    _haptic();
    setState(() {
      _selectedScope = _customScope;
      if (seedAttended != null) _customAttended = math.max(0, seedAttended);
      if (seedHeld != null) _customHeld = math.max(0, seedHeld);
    });
    _setControllerText(_customAttendedController, _customAttended);
    _setControllerText(_customHeldController, _customHeld);
  }

  bool get _isClassic => widget.isClassicUi;

  Color _statusColor(ColorScheme cs, double pct, double targetPct) {
    if (widget.isColoredMode) {
      if (pct < math.min(65.0, targetPct - 10)) return _coralRed(cs);
      if (pct < targetPct) return _amber(cs);
      return _emerald(cs);
    }
    return pct >= targetPct ? (_isClassic ? U.primary : cs.primary) : _coralRed(cs);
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final subjects = _getSubjectList();
    final double targetPct = (_customTargetPct ?? widget.targetPercentage)
        .toDouble()
        .clamp(1.0, 99.0);

    final int realOverallHeld =
        (widget.attendanceData?['totalClasses'] as num?)?.toInt() ?? 0;
    final int realOverallAttended =
        (widget.attendanceData?['totalAttended'] as num?)?.toInt() ?? 0;

    int currentHeld = 0;
    int currentAttended = 0;
    String scopeTitle = 'Overall';

    if (_selectedScope == _customScope) {
      currentHeld = _customHeld;
      currentAttended = _customAttended;
      scopeTitle = 'Custom';
    } else if (widget.attendanceData != null &&
        widget.attendanceData!.isNotEmpty) {
      if (_selectedScope == _overallScope) {
        currentHeld = realOverallHeld;
        currentAttended = realOverallAttended;
        scopeTitle = 'Overall';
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
      scopeTitle = 'Sample';
    }

    final bool invalidBaseline =
        currentHeld <= 0 || currentAttended > currentHeld;
    final int mathHeld = math.max(0, currentHeld);
    final int mathAttended = currentAttended.clamp(0, mathHeld);

    final double currentPct =
        mathHeld > 0 ? (mathAttended / mathHeld) * 100.0 : 0.0;

    final int projectedHeld = mathHeld + _bunkCount + _attendCount;
    final int projectedAttended = mathAttended + _attendCount;
    final double projectedPct =
        projectedHeld > 0 ? (projectedAttended / projectedHeld) * 100.0 : 0.0;

    final double deltaPct = projectedPct - currentPct;
    final bool isModified = _bunkCount > 0 || _attendCount > 0;
    final Color projectedColor = _statusColor(cs, projectedPct, targetPct);
    final bool isSafe = !invalidBaseline && projectedPct >= targetPct;

    final int baselineSafeBunks =
        invalidBaseline ? 0 : _calcSafeBunks(mathAttended, mathHeld, targetPct);
    final int baselineRecoveryNeeded = invalidBaseline
        ? 0
        : _calcClassesToRecover(mathAttended, mathHeld, targetPct);

    final int projectedSafeBunks = invalidBaseline
        ? 0
        : _calcSafeBunks(projectedAttended, projectedHeld, targetPct);
    final int projectedRecoveryNeeded = invalidBaseline
        ? 0
        : _calcClassesToRecover(projectedAttended, projectedHeld, targetPct);

    final int heldAfterBunkOnly = mathHeld + _bunkCount;
    final int recoveryForBunkOnly = invalidBaseline
        ? 0
        : _calcClassesToRecover(mathAttended, heldAfterBunkOnly, targetPct);
    final int safeLeftAfterBunkOnly = invalidBaseline
        ? 0
        : _calcSafeBunks(mathAttended, heldAfterBunkOnly, targetPct);

    final int heldAfterAttendOnly = mathHeld + _attendCount;
    final int attendedAfterAttendOnly = mathAttended + _attendCount;
    final int safeAfterAttendOnly = invalidBaseline
        ? 0
        : _calcSafeBunks(
            attendedAfterAttendOnly,
            heldAfterAttendOnly,
            targetPct,
          );
    final int recoveryAfterAttendOnly = invalidBaseline
        ? 0
        : _calcClassesToRecover(
            attendedAfterAttendOnly,
            heldAfterAttendOnly,
            targetPct,
          );
    final int extraSafeBunksEarned =
        math.max(0, safeAfterAttendOnly - baselineSafeBunks);

    final String bunkHint = invalidBaseline
        ? 'Check custom numbers'
        : (recoveryForBunkOnly > 0
            ? 'Recover +$recoveryForBunkOnly to hit ${targetPct.toInt()}%'
            : '$safeLeftAfterBunkOnly safe ${safeLeftAfterBunkOnly == 1 ? "bunk" : "bunks"} left');

    final String attendHint = invalidBaseline
        ? 'Check custom numbers'
        : (baselineRecoveryNeeded > 0
            ? (recoveryAfterAttendOnly > 0
                ? 'Need $recoveryAfterAttendOnly more for ${targetPct.toInt()}%'
                : 'Hits ${targetPct.toInt()}% ($safeAfterAttendOnly safe)')
            : (_attendCount > 0
                ? '+$extraSafeBunksEarned safe ($safeAfterAttendOnly total)'
                : 'Builds safe cushion'));

    final isDark = AttendanceColors.isDark(cs);
    final cardBg = AttendanceColors.cardSurface(
      cs,
      darkSurface: _isClassic ? U.card : cs.surfaceContainer,
    );
    final cardBorder = (_isClassic || !isDark)
        ? Border.all(
            color: AttendanceColors.cardBorderColor(
              cs,
              isClassic: _isClassic,
              customBorder: U.border,
            ),
            width: 0.8,
          )
        : null;
    final textPrimary = _isClassic ? U.text : cs.onSurface;
    final textSub = _isClassic ? U.sub : cs.onSurfaceVariant;
    final accent = _isClassic ? U.primary : cs.primary;
    final dividerColor = _isClassic
        ? U.outlineVariant.withValues(alpha: 0.25)
        : cs.outlineVariant.withValues(alpha: 0.35);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusScope.of(context).unfocus(),
      child: RefreshIndicator(
        color: accent,
        backgroundColor: cardBg,
        onRefresh: () async => widget.onRefresh?.call(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(20, 10, 20, _isClassic ? 112 : 32),
          children: [
            // ── 1. Compact Scope & Target Row ──
            _buildTopBar(
              cs: cs,
              subjects: subjects,
              scopeTitle: scopeTitle,
              currentPct: currentPct,
              targetPct: targetPct,
              isModified: isModified || _customTargetPct != null,
              realHeld: currentHeld,
              realAttended: currentAttended,
              cardBg: cardBg,
              cardBorder: cardBorder,
              textPrimary: textPrimary,
              textSub: textSub,
              accent: accent,
            ),
            const SizedBox(height: 14),

            // ── 2. Clean Projection Card ──
            _buildHeroCard(
              cs: cs,
              cardBg: cardBg,
              cardBorder: cardBorder,
              dividerColor: dividerColor,
              textPrimary: textPrimary,
              textSub: textSub,
              accent: accent,
              projectedPct: projectedPct,
              deltaPct: deltaPct,
              projectedHeld: projectedHeld,
              projectedAttended: projectedAttended,
              currentHeld: currentHeld,
              currentAttended: currentAttended,
              realOverallHeld: realOverallHeld,
              realOverallAttended: realOverallAttended,
              projectedColor: projectedColor,
              isSafe: isSafe,
              invalidBaseline: invalidBaseline,
              targetPct: targetPct,
              isModified: isModified,
              projectedSafeBunks: projectedSafeBunks,
              projectedRecoveryNeeded: projectedRecoveryNeeded,
            ),
            const SizedBox(height: 14),

            // ── 3. Unified Bunk / Attend Controls with Direct Number Input ──
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(20),
                border: cardBorder,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildControlSection(
                    cs: cs,
                    label: 'Bunk',
                    hint: bunkHint,
                    hintColor: invalidBaseline
                        ? _amber(cs)
                        : (recoveryForBunkOnly > 0 ? _coralRed(cs) : _emerald(cs)),
                    accentColor: _coralRed(cs),
                    count: _bunkCount,
                    controller: _bunkController,
                    focusNode: _bunkFocus,
                    textPrimary: textPrimary,
                    textSub: textSub,
                    onChanged: (v) => _setBunkCount(v, syncController: true),
                    onTyped: (v) => _setBunkCount(v, syncController: false),
                    onClear: () {
                      _haptic();
                      _setBunkCount(0);
                    },
                    quickActions: [
                      for (final step in const [1, 2, 5])
                        _QuickChipSpec(
                          label: '+$step',
                          onTap: () {
                            _haptic();
                            _setBunkCount(_bunkCount + step);
                          },
                        ),
                      if (baselineSafeBunks > 0)
                        _QuickChipSpec(
                          label: 'Safe ($baselineSafeBunks)',
                          accentColor: _emerald(cs),
                          isSelected: _bunkCount == baselineSafeBunks,
                          onTap: () {
                            _haptic();
                            _setBunkCount(baselineSafeBunks);
                          },
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Divider(
                      height: 1,
                      thickness: 0.6,
                      color: dividerColor,
                    ),
                  ),
                  _buildControlSection(
                    cs: cs,
                    label: 'Attend',
                    hint: attendHint,
                    hintColor: invalidBaseline
                        ? _amber(cs)
                        : (recoveryAfterAttendOnly > 0 ? _amber(cs) : _emerald(cs)),
                    accentColor: _emerald(cs),
                    count: _attendCount,
                    controller: _attendController,
                    focusNode: _attendFocus,
                    textPrimary: textPrimary,
                    textSub: textSub,
                    onChanged: (v) => _setAttendCount(v, syncController: true),
                    onTyped: (v) => _setAttendCount(v, syncController: false),
                    onClear: () {
                      _haptic();
                      _setAttendCount(0);
                    },
                    quickActions: [
                      for (final step in const [1, 3, 5, 10])
                        _QuickChipSpec(
                          label: '+$step',
                          onTap: () {
                            _haptic();
                            _setAttendCount(_attendCount + step);
                          },
                        ),
                      if (baselineRecoveryNeeded > 0)
                        _QuickChipSpec(
                          label: 'Hit ${targetPct.toInt()}% ($baselineRecoveryNeeded)',
                          accentColor: accent,
                          isSelected: _attendCount == baselineRecoveryNeeded,
                          onTap: () {
                            _haptic();
                            _setAttendCount(baselineRecoveryNeeded);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),

            // ── 4. Quick Presets Strip ──
            if (!invalidBaseline && mathHeld > 0) ...[
              const SizedBox(height: 14),
              _buildQuickScenarios(
                cs: cs,
                cardBg: cardBg,
                cardBorder: cardBorder,
                textPrimary: textPrimary,
                textSub: textSub,
                currentHeld: mathHeld,
                currentAttended: mathAttended,
                targetPct: targetPct,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar({
    required ColorScheme cs,
    required List<Map<String, dynamic>> subjects,
    required String scopeTitle,
    required double currentPct,
    required double targetPct,
    required bool isModified,
    required int realHeld,
    required int realAttended,
    required Color cardBg,
    required BoxBorder? cardBorder,
    required Color textPrimary,
    required Color textSub,
    required Color accent,
  }) {
    final bool isOverall = _selectedScope == _overallScope;
    final bool isCustom = _selectedScope == _customScope;
    final Color scopeColor = isCustom
        ? accent
        : _statusColor(cs, currentPct, targetPct);
    final int targetInt = targetPct.toInt();
    final bool isCustomTarget = _customTargetPct != null &&
        _customTargetPct != 75 &&
        _customTargetPct != 65;

    return Row(
      children: [
        Expanded(
          child: Material(
            color: cardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: _isClassic
                  ? BorderSide(
                      color: U.border.withValues(alpha: 0.6),
                      width: 0.8,
                    )
                  : BorderSide.none,
            ),
            child: InkWell(
              onTap: () {
                _haptic();
                _showScopePickerSheet(
                  context: context,
                  subjects: subjects,
                  targetPct: targetPct,
                  fallbackAttended: realAttended,
                  fallbackHeld: realHeld,
                );
              },
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(
                      isCustom
                          ? Icons.tune_rounded
                          : (isOverall
                              ? Icons.pie_chart_outline_rounded
                              : Icons.menu_book_outlined),
                      size: 17,
                      color: isOverall ? accent : scopeColor,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        scopeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _uiFont(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${currentPct.toStringAsFixed(0)}%',
                      style: _uiFont(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: scopeColor,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: textSub,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),

        // Target Selector: 75% | 65% | Custom %
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: cardBorder,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildTargetPill(
                cs: cs,
                label: '75%',
                isSelected: !isCustomTarget && targetInt == 75,
                onTap: () {
                  _haptic();
                  setState(() => _customTargetPct = null);
                  widget.onTargetChanged?.call(0.75);
                },
              ),
              _buildTargetPill(
                cs: cs,
                label: '65%',
                isSelected: !isCustomTarget && targetInt == 65,
                onTap: () {
                  _haptic();
                  setState(() => _customTargetPct = null);
                  widget.onTargetChanged?.call(0.65);
                },
              ),
              _buildTargetPill(
                cs: cs,
                label: isCustomTarget ? '$targetInt%' : null,
                icon: isCustomTarget ? null : Icons.edit_outlined,
                isSelected: isCustomTarget,
                onTap: () => _showCustomTargetDialog(targetInt),
              ),
            ],
          ),
        ),

        if (isModified) ...[
          const SizedBox(width: 8),
          Material(
            color: cardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: _isClassic
                  ? BorderSide(
                      color: U.border.withValues(alpha: 0.6),
                      width: 0.8,
                    )
                  : BorderSide.none,
            ),
            child: InkWell(
              onTap: _resetAll,
              borderRadius: BorderRadius.circular(14),
              child: Tooltip(
                message: 'Reset',
                child: SizedBox(
                  width: 38,
                  height: 38,
                  child: Icon(
                    Icons.restart_alt_rounded,
                    size: 18,
                    color: accent,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTargetPill({
    required ColorScheme cs,
    String? label,
    IconData? icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final bg = isSelected
        ? (_isClassic ? U.primary : cs.primaryContainer)
        : Colors.transparent;
    final fg = _isClassic
        ? (isSelected ? U.bg : U.sub)
        : (isSelected ? cs.onPrimaryContainer : cs.onSurfaceVariant);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: EdgeInsets.symmetric(
          horizontal: label != null ? 9 : 7,
          vertical: 7,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(11),
        ),
        child: icon != null
            ? Icon(icon, size: 14, color: fg)
            : Text(
                label ?? '',
                style: _uiFont(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
      ),
    );
  }

  Widget _buildHeroCard({
    required ColorScheme cs,
    required Color cardBg,
    required BoxBorder? cardBorder,
    required Color dividerColor,
    required Color textPrimary,
    required Color textSub,
    required Color accent,
    required double projectedPct,
    required double deltaPct,
    required int projectedHeld,
    required int projectedAttended,
    required int currentHeld,
    required int currentAttended,
    required int realOverallHeld,
    required int realOverallAttended,
    required Color projectedColor,
    required bool isSafe,
    required bool invalidBaseline,
    required double targetPct,
    required bool isModified,
    required int projectedSafeBunks,
    required int projectedRecoveryNeeded,
  }) {
    final String statusBadge;
    final String summary;

    if (currentHeld <= 0) {
      statusBadge = 'Empty';
      summary = 'Enter total and attended classes above 0';
    } else if (currentAttended > currentHeld) {
      statusBadge = 'Check';
      summary = 'Attended cannot exceed total classes';
    } else {
      statusBadge = isSafe ? 'Safe' : 'Below ${targetPct.toInt()}%';
      if (!isSafe) {
        summary =
            'Attend $projectedRecoveryNeeded more to hit ${targetPct.toInt()}%';
      } else if (projectedSafeBunks > 0) {
        summary =
            'Can skip $projectedSafeBunks more ${projectedSafeBunks == 1 ? "class" : "classes"}';
      } else {
        summary = 'At ${targetPct.toInt()}% limit';
      }
    }

    final isCustom = _selectedScope == _customScope;
    final badgeColor = invalidBaseline ? _amber(cs) : projectedColor;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        border: cardBorder,
        boxShadow: AttendanceColors.cardShadow(cs),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                isCustom
                    ? (isModified ? 'Custom projected' : 'Custom baseline')
                    : (isModified ? 'Projected' : 'Current'),
                style: _uiFont(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: textSub,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 3.5,
                ),
                decoration: BoxDecoration(
                  color: AttendanceColors.badgeFill(
                    cs,
                    badgeColor,
                    darkAlpha: 0.12,
                    lightAlpha: 0.10,
                  ),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusBadge,
                  style: _uiFont(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                invalidBaseline
                    ? '--%'
                    : '${projectedPct.toStringAsFixed(1)}%',
                style: _uiFont(
                  fontSize: 40,
                  fontWeight: FontWeight.w700,
                  color: badgeColor,
                  letterSpacing: -1.4,
                  height: 1.0,
                ),
              ),
              if (isModified && !invalidBaseline) ...[
                const SizedBox(width: 8),
                Text(
                  '${deltaPct >= 0 ? '+' : ''}${deltaPct.toStringAsFixed(1)}%',
                  style: _uiFont(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: deltaPct >= 0 ? _emerald(cs) : _coralRed(cs),
                  ),
                ),
              ],
              const Spacer(),
              // Tappable ratio pill — lets user enter custom numbers quickly
              Material(
                color: isCustom
                    ? accent.withValues(alpha: 0.14)
                    : cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  onTap: () {
                    if (isCustom) {
                      _haptic();
                      setState(() => _selectedScope = _overallScope);
                    } else {
                      _enterCustomScope(
                        seedAttended: currentAttended,
                        seedHeld: currentHeld,
                      );
                    }
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$projectedAttended / $projectedHeld',
                          style: _uiFont(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: isCustom ? accent : textPrimary,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Icon(
                          isCustom ? Icons.close_rounded : Icons.edit_outlined,
                          size: 13,
                          color: isCustom ? accent : textSub,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          _buildMilestoneProgressBar(
            cs: cs,
            projectedPct: invalidBaseline ? 0 : projectedPct,
            targetPct: targetPct,
            projectedColor: badgeColor,
          ),
          const SizedBox(height: 10),

          Text(
            summary,
            style: _uiFont(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: invalidBaseline ? _amber(cs) : textSub,
            ),
          ),

          // Inline Custom Baseline Editors
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: !isCustom
                ? const SizedBox.shrink()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 14),
                      Divider(
                        height: 1,
                        thickness: 0.6,
                        color: dividerColor,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: _buildInlineBaselineField(
                              cs: cs,
                              label: 'Attended',
                              controller: _customAttendedController,
                              focusNode: _customAttendedFocus,
                              accent: accent,
                              textPrimary: textPrimary,
                              textSub: textSub,
                              onTyped: (v) {
                                final val = v.clamp(0, _maxInputVal);
                                if (_customAttended != val) {
                                  setState(() => _customAttended = val);
                                }
                              },
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 16, 8, 0),
                            child: Text(
                              '/',
                              style: _uiFont(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: textSub,
                              ),
                            ),
                          ),
                          Expanded(
                            child: _buildInlineBaselineField(
                              cs: cs,
                              label: 'Total',
                              controller: _customHeldController,
                              focusNode: _customHeldFocus,
                              accent: accent,
                              textPrimary: textPrimary,
                              textSub: textSub,
                              onTyped: (v) {
                                final val = v.clamp(0, _maxInputVal);
                                if (_customHeld != val) {
                                  setState(() => _customHeld = val);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      if (realOverallHeld > 0 &&
                          (_customAttended != realOverallAttended ||
                              _customHeld != realOverallHeld)) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: GestureDetector(
                            onTap: () => _enterCustomScope(
                              seedAttended: realOverallAttended,
                              seedHeld: realOverallHeld,
                            ),
                            child: Text(
                              'Use real ($realOverallAttended/$realOverallHeld)',
                              style: _uiFont(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: accent,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildInlineBaselineField({
    required ColorScheme cs,
    required String label,
    required TextEditingController controller,
    required FocusNode focusNode,
    required Color accent,
    required Color textPrimary,
    required Color textSub,
    required ValueChanged<int> onTyped,
  }) {
    final isFocused = focusNode.hasFocus;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: _uiFont(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: textSub,
          ),
        ),
        const SizedBox(height: 5),
        Container(
          height: 38,
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(11),
            border: isFocused
                ? Border.all(color: accent, width: 1.4)
                : null,
          ),
          alignment: Alignment.center,
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            textAlign: TextAlign.center,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(4),
            ],
            onChanged: (raw) => onTyped(int.tryParse(raw.trim()) ?? 0),
            style: _uiFont(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: textPrimary,
            ),
            decoration: const InputDecoration(
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            ),
          ),
        ),
      ],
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
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 6,
                child: Stack(
                  children: [
                    Container(
                      color: AttendanceColors.progressTrack(
                        cs,
                        projectedColor,
                        isClassic: _isClassic,
                      ),
                    ),
                    FractionallySizedBox(
                      widthFactor: (projectedPct / 100.0).clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: projectedColor,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: (targetPosition - 1).clamp(0.0, math.max(0.0, totalWidth - 2)),
              top: -3,
              child: Container(
                width: 2,
                height: 12,
                decoration: BoxDecoration(
                  color: cs.onSurface,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildControlSection({
    required ColorScheme cs,
    required String label,
    required String hint,
    required Color hintColor,
    required Color accentColor,
    required int count,
    required TextEditingController controller,
    required FocusNode focusNode,
    required Color textPrimary,
    required Color textSub,
    required ValueChanged<int> onChanged,
    required ValueChanged<int> onTyped,
    required VoidCallback onClear,
    required List<_QuickChipSpec> quickActions,
  }) {
    final double sliderMax = math.max(_baseSliderMax, count).toDouble();
    final int divisions = math.max(1, sliderMax.toInt());
    final bool isFocused = focusNode.hasFocus;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header + Inline Stepper & Custom Numeric Input
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: _uiFont(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: textPrimary,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _uiFont(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: hintColor,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            _buildStepperBtn(
              cs: cs,
              icon: Icons.remove_rounded,
              enabled: count > 0,
              onTap: () {
                _haptic();
                onChanged(math.max(0, count - 1));
              },
            ),
            const SizedBox(width: 6),
            Container(
              width: 56,
              height: 34,
              decoration: BoxDecoration(
                color: count > 0
                    ? accentColor.withValues(alpha: 0.14)
                    : cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(10),
                border: isFocused
                    ? Border.all(color: accentColor, width: 1.5)
                    : null,
              ),
              alignment: Alignment.center,
              child: TextField(
                key: ValueKey('what_if_input_$label'),
                controller: controller,
                focusNode: focusNode,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                textAlign: TextAlign.center,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(4),
                ],
                onChanged: (raw) => onTyped(int.tryParse(raw.trim()) ?? 0),
                style: _uiFont(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: count > 0 ? accentColor : textPrimary,
                ),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _buildStepperBtn(
              cs: cs,
              icon: Icons.add_rounded,
              enabled: count < _maxInputVal,
              onTap: () {
                _haptic();
                onChanged(math.min(_maxInputVal, count + 1));
              },
            ),
          ],
        ),

        // Smooth Full-Width Slider
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 4,
            activeTrackColor: accentColor,
            inactiveTrackColor: cs.surfaceContainerHighest,
            thumbColor: accentColor,
            overlayColor: accentColor.withValues(alpha: 0.14),
            thumbShape: const RoundSliderThumbShape(
              enabledThumbRadius: 7,
              elevation: 0,
            ),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          ),
          child: Slider(
            value: count.toDouble().clamp(0.0, sliderMax),
            min: 0,
            max: sliderMax,
            divisions: divisions,
            onChanged: (v) {
              final rounded = v.round();
              if (rounded != count) {
                _haptic();
                onChanged(rounded);
              }
            },
          ),
        ),

        // Quick Pills + Clear
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  children: [
                    for (var i = 0; i < quickActions.length; i++) ...[
                      _buildQuickPill(
                        cs: cs,
                        label: quickActions[i].label,
                        accentColor:
                            quickActions[i].accentColor ?? accentColor,
                        isSelected: quickActions[i].isSelected,
                        onTap: quickActions[i].onTap,
                      ),
                      if (i < quickActions.length - 1) const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 8),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onClear,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  child: Text(
                    'Clear',
                    style: _uiFont(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: textSub,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildQuickScenarios({
    required ColorScheme cs,
    required Color cardBg,
    required BoxBorder? cardBorder,
    required Color textPrimary,
    required Color textSub,
    required int currentHeld,
    required int currentAttended,
    required double targetPct,
  }) {
    const testCases = [1, 2, 3, 5];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 8),
          child: Row(
            children: [
              Text(
                'Quick simulate',
                style: _uiFont(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: textSub,
                ),
              ),
              const Spacer(),
              Text(
                'Target ${targetPct.toInt()}%',
                style: _uiFont(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: textSub,
                ),
              ),
            ],
          ),
        ),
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
                  color: isSelected
                      ? (_isClassic
                          ? U.primary.withValues(alpha: 0.16)
                          : cs.primaryContainer)
                      : cardBg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: _isClassic
                        ? BorderSide(
                            color: isSelected
                                ? U.primary
                                : U.border.withValues(alpha: 0.5),
                            width: 0.8,
                          )
                        : BorderSide.none,
                  ),
                  child: InkWell(
                    onTap: () {
                      _haptic();
                      _setBunkCount(bunks);
                      _setAttendCount(0);
                    },
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Bunk $bunks',
                            style: _uiFont(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: isSelected
                                  ? (_isClassic
                                      ? U.primary
                                      : cs.onPrimaryContainer)
                                  : _coralRed(cs),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            recoveryNeeded > 0
                                ? 'Attend +$recoveryNeeded'
                                : '$safeLeft safe left',
                            style: _uiFont(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: isSelected && !_isClassic
                                  ? cs.onPrimaryContainer.withValues(
                                      alpha: 0.85,
                                    )
                                  : (recoveryNeeded > 0 ? _amber(cs) : _emerald(cs)),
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
    );
  }

  Widget _buildStepperBtn({
    required ColorScheme cs,
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Material(
      color: enabled
          ? cs.surfaceContainerHigh
          : cs.surfaceContainerHigh.withValues(alpha: 0.4),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(
            icon,
            size: 16,
            color: enabled
                ? (_isClassic ? U.text : cs.onSurface)
                : (_isClassic ? U.sub : cs.onSurfaceVariant)
                    .withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickPill({
    required ColorScheme cs,
    required String label,
    required VoidCallback onTap,
    required Color accentColor,
    bool isSelected = false,
  }) {
    return Material(
      color: isSelected
          ? accentColor.withValues(alpha: 0.16)
          : cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            label,
            style: _uiFont(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: isSelected
                  ? accentColor
                  : (_isClassic ? U.text : cs.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showCustomTargetDialog(int currentTargetInt) async {
    _haptic();
    final applied = await showDialog<int>(
      context: context,
      builder: (_) => _CustomTargetDialog(
        initialTarget: currentTargetInt,
        isClassic: _isClassic,
      ),
    );
    if (applied != null && mounted) {
      setState(() => _customTargetPct = applied);
    }
  }

  void _showScopePickerSheet({
    required BuildContext context,
    required List<Map<String, dynamic>> subjects,
    required double targetPct,
    required int fallbackAttended,
    required int fallbackHeld,
  }) {
    final cs = Theme.of(context).colorScheme;
    final overallHeld =
        (widget.attendanceData?['totalClasses'] as num?)?.toInt() ??
            fallbackHeld;
    final overallAttended =
        (widget.attendanceData?['totalAttended'] as num?)?.toInt() ??
            fallbackAttended;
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
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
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
                            'Select scope',
                            style: _uiFont(
                              fontSize: 17,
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
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: TextField(
                            onChanged: (val) =>
                                setSheetState(() => searchQuery = val),
                            style: _uiFont(
                              fontSize: 14,
                              color: _isClassic ? U.text : cs.onSurface,
                            ),
                            decoration: InputDecoration(
                              icon: Icon(
                                Icons.search_rounded,
                                size: 18,
                                color: _isClassic ? U.sub : cs.onSurfaceVariant,
                              ),
                              hintText: 'Search subjects',
                              hintStyle: _uiFont(
                                fontSize: 14,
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
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 11,
                              ),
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
                            title: 'Overall',
                            subtitle: '$overallAttended / $overallHeld classes',
                            percentage: overallPct,
                            targetPct: targetPct,
                            icon: Icons.pie_chart_outline_rounded,
                            isSelected: _selectedScope == _overallScope,
                            onTap: () {
                              _haptic();
                              setState(() {
                                _selectedScope = _overallScope;
                                _bunkCount = 0;
                                _attendCount = 0;
                              });
                              _setControllerText(_bunkController, 0);
                              _setControllerText(_attendController, 0);
                              Navigator.pop(ctx);
                            },
                          ),
                          const SizedBox(height: 6),
                          _buildPickerOption(
                            cs: cs,
                            title: 'Custom numbers',
                            subtitle: 'Enter your own attended & total',
                            percentage: _customHeld > 0
                                ? ((_customAttended.clamp(0, _customHeld)) /
                                        _customHeld) *
                                    100.0
                                : 0.0,
                            targetPct: targetPct,
                            icon: Icons.tune_rounded,
                            isSelected: _selectedScope == _customScope,
                            onTap: () {
                              Navigator.pop(ctx);
                              _enterCustomScope(
                                seedAttended: _customScope == _selectedScope
                                    ? _customAttended
                                    : overallAttended,
                                seedHeld: _customScope == _selectedScope
                                    ? _customHeld
                                    : (overallHeld > 0
                                        ? overallHeld
                                        : _fallbackHeld),
                              );
                            },
                          ),
                          if (filteredSubjects.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(6, 14, 6, 8),
                              child: Text(
                                'Subjects',
                                style: _uiFont(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color:
                                      _isClassic ? U.sub : cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            ...filteredSubjects.map((sub) {
                              final name =
                                  (sub['subject'] ?? 'Subject').toString();
                              final isErrorData = sub['isErrorData'] == true;
                              final duplicateCount =
                                  (sub['duplicateCount'] as num?)?.toInt() ?? 1;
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
                                  subtitle: isErrorData
                                      ? 'Error data • $duplicateCount duplicate entries'
                                      : '$attended / $held classes',
                                  percentage: pct,
                                  targetPct: targetPct,
                                  icon: isErrorData
                                      ? Icons.error_outline_rounded
                                      : Icons.menu_book_outlined,
                                  isErrorData: isErrorData,
                                  duplicateCount: duplicateCount,
                                  isSelected: _selectedScope == name,
                                  onTap: () {
                                    _haptic();
                                    setState(() {
                                      _selectedScope = name;
                                      _bunkCount = 0;
                                      _attendCount = 0;
                                    });
                                    _setControllerText(_bunkController, 0);
                                    _setControllerText(_attendController, 0);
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
    required double targetPct,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
    bool isErrorData = false,
    int duplicateCount = 1,
  }) {
    final Color col = isErrorData
        ? _coralRed(cs)
        : _statusColor(cs, percentage, targetPct);

    return Material(
      color: isSelected
          ? cs.primaryContainer.withValues(alpha: 0.5)
          : cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 18, color: col),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _uiFont(
                        fontSize: 14,
                        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                        color: _isClassic ? U.text : cs.onSurface,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: _uiFont(
                        fontSize: 12,
                        color: isErrorData
                            ? _coralRed(cs)
                            : (_isClassic ? U.sub : cs.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                isErrorData
                    ? 'Error ×$duplicateCount'
                    : '${percentage.toStringAsFixed(0)}%',
                style: _uiFont(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: col,
                ),
              ),
              if (isSelected) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.check_rounded,
                  size: 18,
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

class _CustomTargetDialog extends StatefulWidget {
  const _CustomTargetDialog({
    required this.initialTarget,
    required this.isClassic,
  });

  final int initialTarget;
  final bool isClassic;

  @override
  State<_CustomTargetDialog> createState() => _CustomTargetDialogState();
}

class _CustomTargetDialogState extends State<_CustomTargetDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.initialTarget}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  TextStyle _font({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
  }) =>
      widget.isClassic
          ? GoogleFonts.outfit(
              fontSize: fontSize,
              fontWeight: fontWeight,
              color: color,
            )
          : GoogleFonts.inter(
              fontSize: fontSize,
              fontWeight: fontWeight,
              color: color,
            );

  void _submit() {
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null || parsed < 1 || parsed > 99) return;
    Navigator.pop(context, parsed);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = widget.isClassic ? U.text : cs.onSurface;
    return AlertDialog(
      backgroundColor: widget.isClassic ? U.card : cs.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        'Custom target %',
        style: _font(fontSize: 17, fontWeight: FontWeight.w700, color: fg),
      ),
      content: SizedBox(
        width: 260,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              onSubmitted: (_) => _submit(),
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(2),
              ],
              style: _font(fontSize: 22, fontWeight: FontWeight.w700, color: fg),
              decoration: InputDecoration(
                suffixText: '%',
                filled: true,
                fillColor: cs.surfaceContainerHigh,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final preset in const [60, 70, 80, 85, 90])
                  ActionChip(
                    label: Text('$preset%'),
                    onPressed: () => Navigator.pop(context, preset),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

class _QuickChipSpec {
  const _QuickChipSpec({
    required this.label,
    required this.onTap,
    this.accentColor,
    this.isSelected = false,
  });

  final String label;
  final VoidCallback onTap;
  final Color? accentColor;
  final bool isSelected;
}
