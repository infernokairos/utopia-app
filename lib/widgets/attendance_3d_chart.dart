import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../models/user_timetable.dart';
import '../theme/attendance_colors.dart';
import '../utils/attendance_subject_utils.dart';

/// Display mode for the 3D attendance skyline visualization.
enum Attendance3DMode {
  /// Pillar height represents subject percentage (0–100%) with a translucent
  /// target threshold plane slicing across the stage.
  percentage,

  /// Pillar height represents total classes held, stacked into attended (bottom)
  /// and missed (top) segments.
  classes,
}

/// Normalized subject entry rendered as a 3D prism inside [Attendance3DChartCard].
class Attendance3DSubject {
  const Attendance3DSubject({
    required this.name,
    required this.displayName,
    required this.shortLabel,
    required this.attended,
    required this.held,
    required this.percentage,
    this.courseCode,
    this.isErrorData = false,
    this.duplicateCount = 1,
  });

  final String name;
  final String displayName;
  final String? courseCode;
  final String shortLabel;
  final int attended;
  final int held;
  final double percentage;
  final bool isErrorData;
  final int duplicateCount;

  int get missed => math.max(0, held - attended);

  static const Map<String, String> _singleWordAbbreviations = {
    'mathematics': 'MATH',
    'maths': 'MATH',
    'physics': 'PHYS',
    'chemistry': 'CHEM',
    'english': 'ENG',
    'biology': 'BIO',
    'economics': 'ECON',
    'statistics': 'STAT',
    'algorithms': 'ALGO',
    'electronics': 'ELEC',
    'electrical': 'ELEC',
    'mechanics': 'MECH',
    'mechanical': 'MECH',
    'thermodynamics': 'THERM',
    'calculus': 'CALC',
    'programming': 'PROG',
    'management': 'MGMT',
    'accounting': 'ACCT',
    'environment': 'ENV',
    'environmental': 'ENV',
    'graphics': 'GRAPH',
    'drawing': 'DRAW',
    'workshop': 'WKSP',
    'architecture': 'ARCH',
    'networks': 'NET',
    'networking': 'NET',
    'computer': 'COMP',
    'communication': 'COMM',
    'microprocessor': 'MP',
    'microprocessors': 'MP',
    'probability': 'PROB',
    'cybersecurity': 'CYBER',
  };

  static const Map<String, String> _romanPartMap = {
    'I': '1',
    'II': '2',
    'III': '3',
    'IV': '4',
    'V': '5',
  };

  static String formatShortLabel(String raw, {String? customNickname}) {
    final nick = customNickname?.trim() ?? '';
    if (nick.isNotEmpty) {
      if (nick.length <= 6 && !nick.contains(' ')) {
        return nick.toUpperCase();
      }
      return _formatCleanedTitle(nick);
    }

    final parsed = parseAttendanceSubjectName(raw);
    final code = parsed.courseCode;
    if (code != null &&
        code.length <= 6 &&
        RegExp(r'^[A-Za-z]{2,4}\d{2,4}$').hasMatch(code)) {
      return code.toUpperCase();
    }

    return _formatCleanedTitle(parsed.displayName);
  }

  static String _formatCleanedTitle(String title) {
    final cleaned = title.trim();
    if (cleaned.isEmpty) return 'SUB';
    if (cleaned.length <= 6 && !cleaned.contains(' ')) {
      return cleaned.toUpperCase();
    }

    // Extract parenthetical code if present, e.g. "Data Structures (DS)" -> "DS".
    final parenMatch = RegExp(r'\(([A-Za-z0-9&\-]{2,6})\)').firstMatch(cleaned);
    if (parenMatch != null) {
      final candidate = parenMatch.group(1)!;
      if (!RegExp(r'^\d').hasMatch(candidate)) {
        return candidate.toUpperCase();
      }
    }

    var working = cleaned;
    var isLab = false;
    final labMatch = RegExp(
      r'\s+(?:lab|laboratory)$',
      caseSensitive: false,
    ).firstMatch(working);
    if (labMatch != null) {
      final stripped = working.substring(0, labMatch.start).trim();
      if (stripped.isNotEmpty) {
        working = stripped;
        isLab = true;
      }
    }

    var partSuffix = '';
    final partMatch = RegExp(
      r'(?:\s+[-–:]?\s*|\s*[-–:]\s*)(I{1,3}|IV|V|[1-6])$',
    ).firstMatch(working);
    if (partMatch != null) {
      final stripped = working.substring(0, partMatch.start).trim();
      if (stripped.isNotEmpty) {
        final token = partMatch.group(1)!;
        partSuffix = _romanPartMap[token] ?? token;
        working = stripped;
      }
    }

    final suffix = '${isLab ? 'L' : ''}$partSuffix';

    const filler = {
      'and',
      'of',
      'for',
      'the',
      'in',
      'on',
      'to',
      'with',
      'using',
      'a',
      'an',
      '&',
    };
    final words = working
        .split(RegExp(r'[\s_/\-]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final significant = words
        .where((w) => !filler.contains(w.toLowerCase()))
        .toList();
    final source = significant.isNotEmpty ? significant : words;

    String base;
    if (source.isEmpty) {
      base = 'SUB';
    } else if (source.length == 1) {
      final token = source.first.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
      if (token.isEmpty) {
        base = 'SUB';
      } else {
        final abbr = _singleWordAbbreviations[token.toLowerCase()];
        if (abbr != null) {
          base = abbr;
        } else if (token.length <= 6 && suffix.isEmpty) {
          base = token.toUpperCase();
        } else {
          final maxLen = math.max(2, 5 - suffix.length);
          base = token
              .substring(0, math.min(maxLen, token.length))
              .toUpperCase();
        }
      }
    } else {
      final maxAcronymLen = math.max(2, 5 - suffix.length);
      final buffer = StringBuffer();
      for (final w in source) {
        final clean = w.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
        if (clean.isEmpty) continue;
        if (buffer.length >= maxAcronymLen) break;
        buffer.write(clean[0].toUpperCase());
      }
      base = buffer.isEmpty ? 'SUB' : buffer.toString();
    }

    if (suffix.isEmpty) return base;
    final maxBase = math.max(1, 6 - suffix.length);
    final trimmedBase = base.length > maxBase ? base.substring(0, maxBase) : base;
    return '$trimmedBase$suffix';
  }

  static List<Attendance3DSubject> fromRawList(
    List<Map<String, dynamic>> rawSubjects, {
    UserTimetable? timetable,
  }) {
    final grouped = groupAttendanceSubjects(rawSubjects);
    final items = <Attendance3DSubject>[];
    final seenLabels = <String, int>{};

    for (final s in grouped) {
      final name = s.name;
      final parsed = parseAttendanceSubjectName(name);
      final nickname = timetable?.nicknameForAttendanceSubject(name) ??
          timetable?.nicknameForAttendanceSubject(parsed.displayName);
      final displayName = (nickname != null && nickname.trim().isNotEmpty)
          ? nickname.trim()
          : parsed.displayName;
      final held = s.totalClasses;
      final attended = s.attendedClasses;
      final pct = s.percentage;

      var short = s.isErrorData
          ? 'ERR'
          : formatShortLabel(name, customNickname: nickname);
      final count = (seenLabels[short] ?? 0) + 1;
      seenLabels[short] = count;
      if (count > 1 && short.length >= 2) {
        final suffix = '$count';
        final maxBase = math.max(1, 6 - suffix.length);
        short = '${short.substring(0, math.min(short.length, maxBase))}$suffix';
      }

      items.add(
        Attendance3DSubject(
          name: name,
          displayName: displayName,
          courseCode: parsed.courseCode,
          shortLabel: short,
          attended: attended,
          held: held,
          percentage: pct.clamp(0.0, 100.0),
          isErrorData: s.isErrorData,
          duplicateCount: s.duplicateCount,
        ),
      );
    }
    return items;
  }
}

/// Interactive 3D isometric skyline chart of subject-wise attendance.
/// Supports 360-degree horizontal drag orbit with inertia, tap-to-inspect
/// pillars, an elevated camera toggle, and morphing between `%` (with target
/// glass ceiling) and `Classes` (stacked attended vs missed volume).
class Attendance3DChartCard extends StatefulWidget {
  const Attendance3DChartCard({
    super.key,
    required this.subjects,
    required this.overallPercentage,
    required this.totalAttended,
    required this.totalClasses,
    required this.targetPercentage,
    required this.isColoredMode,
    this.isClassicUi = false,
    this.timetable,
  });

  final List<Map<String, dynamic>> subjects;
  final double overallPercentage;
  final int totalAttended;
  final int totalClasses;
  final int targetPercentage;
  final bool isColoredMode;
  final bool isClassicUi;
  final UserTimetable? timetable;

  @override
  State<Attendance3DChartCard> createState() => _Attendance3DChartCardState();
}

class _Attendance3DChartCardState extends State<Attendance3DChartCard>
    with TickerProviderStateMixin {
  static const double _defaultYaw = -0.58; // ~ -33 deg isometric 3/4 view
  static const double _isoPitch = 0.43; // ~ 24.6 deg
  static const double _elevatedPitch = 0.78; // ~ 44.7 deg top-angled view

  static Color _emerald(ColorScheme cs) => AttendanceColors.safe(cs);
  static Color _amber(ColorScheme cs) => AttendanceColors.warning(cs);
  static Color _coralRed(ColorScheme cs) => AttendanceColors.critical(cs);

  late final AnimationController _entryController;
  late final AnimationController _modeController;
  late final AnimationController _pitchController;
  late final AnimationController _spinController;

  double _yaw = _defaultYaw;
  double _pitch = _isoPitch;
  double _spinVelocity = 0.0;
  double _lastDragDx = 0.0;
  bool _isElevated = false;
  Attendance3DMode _mode = Attendance3DMode.percentage;
  int? _selectedIndex;
  Size _canvasSize = Size.zero;

  late List<Attendance3DSubject> _items;

  @override
  void initState() {
    super.initState();
    _items = Attendance3DSubject.fromRawList(
      widget.subjects,
      timetable: widget.timetable,
    );

    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 680),
    )..forward();

    _modeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );

    _pitchController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    )..addListener(() {
        final t = Curves.easeInOutCubic.transform(_pitchController.value);
        setState(() {
          _pitch = ui.lerpDouble(_isoPitch, _elevatedPitch, t) ?? _isoPitch;
        });
      });

    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..addListener(() {
        final decay = 1.0 - Curves.easeOutCubic.transform(_spinController.value);
        if (decay <= 0.001 || _spinVelocity.abs() < 0.0002) {
          _spinController.stop();
          return;
        }
        setState(() {
          _yaw += _spinVelocity * decay * 0.016;
        });
      });
  }

  @override
  void didUpdateWidget(covariant Attendance3DChartCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.subjects, widget.subjects) ||
        !identical(oldWidget.timetable, widget.timetable)) {
      _items = Attendance3DSubject.fromRawList(
        widget.subjects,
        timetable: widget.timetable,
      );
      if (_selectedIndex != null && _selectedIndex! >= _items.length) {
        _selectedIndex = null;
      }
    }
  }

  @override
  void dispose() {
    _entryController.dispose();
    _modeController.dispose();
    _pitchController.dispose();
    _spinController.dispose();
    super.dispose();
  }

  bool get _hasRotatedAway =>
      (_yaw - _defaultYaw).abs() > 0.04 || _isElevated;

  void _resetCamera() {
    HapticFeedback.selectionClick();
    _spinController.stop();
    _spinVelocity = 0.0;
    if (_isElevated) {
      _isElevated = false;
      _pitchController.reverse();
    }
    setState(() {
      _yaw = _defaultYaw;
    });
  }

  void _toggleElevation() {
    HapticFeedback.selectionClick();
    setState(() {
      _isElevated = !_isElevated;
    });
    if (_isElevated) {
      _pitchController.forward();
    } else {
      _pitchController.reverse();
    }
  }

  void _setMode(Attendance3DMode mode) {
    if (_mode == mode) return;
    HapticFeedback.selectionClick();
    setState(() {
      _mode = mode;
    });
    if (mode == Attendance3DMode.classes) {
      _modeController.forward();
    } else {
      _modeController.reverse();
    }
  }

  Color _subjectColor(ColorScheme cs, double pct, Color primary) {
    if (!widget.isColoredMode) {
      return pct >= widget.targetPercentage
          ? primary
          : primary.withValues(alpha: 0.72);
    }
    if (pct < 65.0) return _coralRed(cs);
    if (pct < widget.targetPercentage.toDouble()) {
      return _amber(cs);
    }
    return _emerald(cs);
  }

  TextStyle _font({
    required Color color,
    required double fontSize,
    FontWeight fontWeight = FontWeight.w500,
    double? letterSpacing,
    double? height,
  }) {
    if (widget.isClassicUi) {
      return GoogleFonts.robotoFlex(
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

  int _missableClasses(int attended, int held) {
    if (held <= 0 || attended <= 0) return 0;
    final targetRatio = widget.targetPercentage / 100.0;
    return ((attended / targetRatio) - held).floor().clamp(0, 9999);
  }

  int _classesNeeded(int attended, int held) {
    if (held <= 0) return 0;
    final targetRatio = widget.targetPercentage / 100.0;
    final needed = ((targetRatio * held) - attended) / (1.0 - targetRatio);
    return needed.ceil().clamp(0, 9999);
  }

  void _handleTap(TapUpDetails details) {
    if (_canvasSize == Size.zero || _items.isEmpty) return;

    final scene = _SceneLayout.compute(
      items: _items,
      size: _canvasSize,
      yaw: _yaw,
      pitch: _pitch,
      targetRatio: widget.targetPercentage / 100.0,
      entryProgress: Curves.easeOutCubic.transform(_entryController.value),
      modeT: Curves.easeInOutCubic.transform(_modeController.value),
    );

    final hitIndex = scene.hitTest(details.localPosition);
    HapticFeedback.selectionClick();
    setState(() {
      if (hitIndex == null) {
        _selectedIndex = null;
      } else if (_selectedIndex == hitIndex) {
        _selectedIndex = null;
      } else {
        _selectedIndex = hitIndex;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = widget.isClassicUi ? U.text : cs.onSurface;
    final textSub = widget.isClassicUi ? U.sub : cs.onSurfaceVariant;
    final accent = widget.isClassicUi ? U.primary : cs.primary;
    final divColor = (widget.isClassicUi ? U.outlineVariant : cs.outlineVariant)
        .withValues(alpha: 0.25);

    final validItems = _items.where((s) => !s.isErrorData).toList();
    final errorCount = _items.length - validItems.length;
    final activeValidItems = validItems
        .where((s) => !(s.held <= 0 && s.attended <= 0 && s.percentage <= 0))
        .toList();
    final safeCount = activeValidItems
        .where((s) => s.percentage >= widget.targetPercentage)
        .length;
    final belowCount = activeValidItems.length - safeCount;
    final String statusSubtitle;
    if (errorCount > 0) {
      statusSubtitle = belowCount == 0
          ? '${validItems.length} valid • $errorCount error data'
          : '$safeCount safe • $belowCount below ${widget.targetPercentage}% • $errorCount error';
    } else if (activeValidItems.isEmpty) {
      statusSubtitle = 'No classes held yet';
    } else {
      statusSubtitle = belowCount == 0
          ? (activeValidItems.length == _items.length
              ? 'All ${_items.length} above ${widget.targetPercentage}%'
              : 'All ${activeValidItems.length} active above ${widget.targetPercentage}%')
          : '$safeCount safe • $belowCount below ${widget.targetPercentage}%';
    }

    final cardDecoration = BoxDecoration(
      color: AttendanceColors.cardSurface(
        cs,
        darkSurface: widget.isClassicUi ? U.surfaceContainerHigh : cs.surfaceContainer,
      ),
      borderRadius: BorderRadius.circular(22),
      border: widget.isClassicUi || !isDark
          ? Border.all(
              color: AttendanceColors.cardBorderColor(
                cs,
                isClassic: widget.isClassicUi,
                customBorder: U.outlineVariant,
              ),
              width: widget.isClassicUi ? 0.7 : 0.8,
            )
          : null,
      boxShadow: AttendanceColors.cardShadow(cs),
    );

    final stageBg = (isDark ? Colors.black : Colors.white)
        .withValues(alpha: isDark ? 0.22 : 0.45);
    final stageBorder = (isDark ? Colors.white : Colors.black)
        .withValues(alpha: isDark ? 0.06 : 0.05);

    return Container(
      decoration: cardDecoration,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ──
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Subject Skyline',
                      style: _font(
                        color: textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusSubtitle,
                      style: _font(
                        color: belowCount > 0 ? textSub : _emerald(cs),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _ModeTogglePill(
                mode: _mode,
                isDark: isDark,
                accent: accent,
                textPrimary: textPrimary,
                textSub: textSub,
                fontBuilder: _font,
                onChanged: _setMode,
              ),
            ],
          ),
          const SizedBox(height: 12),

          // ── 3D Interactive Stage ──
          Container(
            height: 248,
            width: double.infinity,
            decoration: BoxDecoration(
              color: stageBg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: stageBorder, width: 0.7),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                // Subtle studio spotlight gradient
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(-0.1, -0.35),
                        radius: 1.05,
                        colors: [
                          accent.withValues(alpha: isDark ? 0.09 : 0.06),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),

                // Interactive 3D Canvas
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      _canvasSize = Size(
                        constraints.maxWidth,
                        constraints.maxHeight,
                      );
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: _handleTap,
                        onHorizontalDragStart: (_) {
                          _spinController.stop();
                          _spinVelocity = 0.0;
                          _lastDragDx = 0.0;
                        },
                        onHorizontalDragUpdate: (details) {
                          final dx = details.delta.dx;
                          _lastDragDx = dx;
                          setState(() {
                            _yaw += dx * 0.011;
                          });
                        },
                        onHorizontalDragEnd: (details) {
                          final vx = details.primaryVelocity ?? 0.0;
                          final vel = vx.abs() > 30
                              ? (vx * 0.00055).clamp(-0.35, 0.35)
                              : (_lastDragDx * 0.011).clamp(-0.15, 0.15);
                          if (vel.abs() > 0.003) {
                            _spinVelocity = vel;
                            _spinController.forward(from: 0.0);
                          }
                        },
                        child: AnimatedBuilder(
                          animation: Listenable.merge([
                            _entryController,
                            _modeController,
                          ]),
                          builder: (context, _) {
                            return CustomPaint(
                              key: const ValueKey('attendance_3d_canvas'),
                              size: _canvasSize,
                              painter: _Attendance3DPainter(
                                items: _items,
                                yaw: _yaw,
                                pitch: _pitch,
                                targetPercentage: widget.targetPercentage,
                                entryProgress: Curves.easeOutCubic
                                    .transform(_entryController.value),
                                modeT: Curves.easeInOutCubic
                                    .transform(_modeController.value),
                                selectedIndex: _selectedIndex,
                                isDark: isDark,
                                accent: accent,
                                textPrimary: textPrimary,
                                textSub: textSub,
                                isColoredMode: widget.isColoredMode,
                                isClassicUi: widget.isClassicUi,
                                safeColor: _emerald(cs),
                                criticalColor: _coralRed(cs),
                                subjectColorBuilder: (pct) =>
                                    _subjectColor(cs, pct, accent),
                              ),
                            );
                          },
                        ),
                      );
                    },
                  ),
                ),

                // Top-left minimal legend (when in Classes mode) or Target chip
                Positioned(
                  left: 10,
                  top: 10,
                  child: IgnorePointer(
                    child: _mode == Attendance3DMode.percentage
                        ? _StageBadge(
                            isDark: isDark,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 8,
                                  height: 2.5,
                                  decoration: BoxDecoration(
                                    color: accent,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '${widget.targetPercentage}% plane',
                                  style: _font(
                                    color: textSub,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : _StageBadge(
                            isDark: isDark,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _LegendDot(
                                  color: widget.isColoredMode
                                      ? _emerald(cs)
                                      : accent,
                                  label: 'Attended',
                                  textSub: textSub,
                                  font: _font,
                                ),
                                const SizedBox(width: 8),
                                _LegendDot(
                                  color: _coralRed(cs),
                                  label: 'Missed',
                                  textSub: textSub,
                                  font: _font,
                                ),
                              ],
                            ),
                          ),
                  ),
                ),

                // Top-right minimal camera controls
                Positioned(
                  right: 8,
                  top: 8,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_hasRotatedAway) ...[
                        _StageIconButton(
                          tooltip: 'Reset angle',
                          icon: Icons.restart_alt_rounded,
                          isDark: isDark,
                          color: textSub,
                          onTap: _resetCamera,
                        ),
                        const SizedBox(width: 4),
                      ],
                      _StageIconButton(
                        tooltip: _isElevated ? 'Isometric view' : 'Top angle',
                        icon: _isElevated
                            ? Icons.view_in_ar_rounded
                            : Icons.layers_outlined,
                        isDark: isDark,
                        color: _isElevated ? accent : textSub,
                        onTap: _toggleElevation,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),
          Divider(height: 1, thickness: 0.5, color: divColor),
          const SizedBox(height: 10),

          // ── Bottom Inspector / Summary Bar ──
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutCubic,
            child: _selectedIndex != null && _selectedIndex! < _items.length
                ? _buildSelectedInspector(
                    _items[_selectedIndex!],
                    accent: accent,
                    textPrimary: textPrimary,
                    textSub: textSub,
                  )
                : _buildDefaultSummaryBar(
                    accent: accent,
                    textPrimary: textPrimary,
                    textSub: textSub,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedInspector(
    Attendance3DSubject item, {
    required Color accent,
    required Color textPrimary,
    required Color textSub,
  }) {
    final cs = Theme.of(context).colorScheme;
    final col = item.isErrorData
        ? _coralRed(cs)
        : _subjectColor(cs, item.percentage, accent);
    final isSafe = item.percentage >= widget.targetPercentage;
    final String advice;
    final Color adviceColor;
    if (item.isErrorData) {
      advice = 'Error data';
      adviceColor = _coralRed(cs);
    } else if (item.held <= 0) {
      advice = 'No classes held';
      adviceColor = textSub;
    } else if (isSafe) {
      final skips = _missableClasses(item.attended, item.held);
      advice = skips == 0
          ? 'At ${widget.targetPercentage}% line'
          : 'Can skip $skips';
      adviceColor = skips == 0 ? col : _emerald(cs);
    } else {
      final need = _classesNeeded(item.attended, item.held);
      advice = need <= 0
          ? 'Below ${widget.targetPercentage}%'
          : 'Attend $need for ${widget.targetPercentage}%';
      adviceColor = col;
    }

    return Row(
      key: ValueKey<String>('sel_${item.name}'),
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: col,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.displayName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _font(
                  color: textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                item.isErrorData
                    ? '${item.courseCode != null ? '${item.courseCode} • ' : ''}${item.duplicateCount} duplicate entries grouped'
                    : '${item.courseCode != null ? '${item.courseCode} • ' : ''}${item.attended}/${item.held} attended • ${item.missed} missed',
                style: _font(
                  color: item.isErrorData ? _coralRed(cs) : textSub,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              item.isErrorData
                  ? '×${item.duplicateCount}'
                  : '${item.percentage.toStringAsFixed(1)}%',
              style: _font(
                color: col,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              advice,
              style: _font(
                color: adviceColor,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(width: 4),
        InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _selectedIndex = null);
          },
          borderRadius: BorderRadius.circular(999),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Icon(Icons.close_rounded, size: 16, color: textSub),
          ),
        ),
      ],
    );
  }

  Widget _buildDefaultSummaryBar({
    required Color accent,
    required Color textPrimary,
    required Color textSub,
  }) {
    Attendance3DSubject? highest;
    Attendance3DSubject? lowest;
    for (final item in _items) {
      if (item.held <= 0) continue;
      if (highest == null || item.percentage > highest.percentage) {
        highest = item;
      }
      if (lowest == null || item.percentage < lowest.percentage) {
        lowest = item;
      }
    }

    return Row(
      key: const ValueKey<String>('default_bar'),
      children: [
        Icon(Icons.touch_app_outlined, size: 15, color: textSub),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Drag to spin • Tap a pillar',
            style: _font(
              color: textSub,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (highest != null && lowest != null && _items.length > 1) ...[
          const SizedBox(width: 8),
          Text(
            '${lowest.shortLabel} ${lowest.percentage.toStringAsFixed(0)}% · ${highest.shortLabel} ${highest.percentage.toStringAsFixed(0)}%',
            style: _font(
              color: textPrimary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
  }
}

class _ModeTogglePill extends StatelessWidget {
  const _ModeTogglePill({
    required this.mode,
    required this.isDark,
    required this.accent,
    required this.textPrimary,
    required this.textSub,
    required this.fontBuilder,
    required this.onChanged,
  });

  final Attendance3DMode mode;
  final bool isDark;
  final Color accent;
  final Color textPrimary;
  final Color textSub;
  final TextStyle Function({
    required Color color,
    required double fontSize,
    FontWeight fontWeight,
    double? letterSpacing,
    double? height,
  }) fontBuilder;
  final ValueChanged<Attendance3DMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final bg = (isDark ? Colors.white : Colors.black)
        .withValues(alpha: isDark ? 0.06 : 0.05);

    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildChip(
            label: '%',
            selected: mode == Attendance3DMode.percentage,
            onTap: () => onChanged(Attendance3DMode.percentage),
          ),
          _buildChip(
            label: 'Classes',
            selected: mode == Attendance3DMode.classes,
            onTap: () => onChanged(Attendance3DMode.classes),
          ),
        ],
      ),
    );
  }

  Widget _buildChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: isDark ? 0.22 : 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: fontBuilder(
            color: selected ? accent : textSub,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _StageBadge extends StatelessWidget {
  const _StageBadge({required this.isDark, required this.child});

  final bool isDark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: (isDark ? Colors.black : Colors.white)
            .withValues(alpha: isDark ? 0.36 : 0.72),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: (isDark ? Colors.white : Colors.black)
              .withValues(alpha: isDark ? 0.08 : 0.06),
          width: 0.6,
        ),
      ),
      child: child,
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({
    required this.color,
    required this.label,
    required this.textSub,
    required this.font,
  });

  final Color color;
  final String label;
  final Color textSub;
  final TextStyle Function({
    required Color color,
    required double fontSize,
    FontWeight fontWeight,
    double? letterSpacing,
    double? height,
  }) font;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: font(
            color: textSub,
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _StageIconButton extends StatelessWidget {
  const _StageIconButton({
    required this.tooltip,
    required this.icon,
    required this.isDark,
    required this.color,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final bool isDark;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: (isDark ? Colors.black : Colors.white)
            .withValues(alpha: isDark ? 0.36 : 0.72),
        shape: CircleBorder(
          side: BorderSide(
            color: (isDark ? Colors.white : Colors.black)
                .withValues(alpha: isDark ? 0.08 : 0.06),
            width: 0.6,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 28,
            height: 28,
            child: Icon(icon, size: 15, color: color),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 3D Geometry & Projection Engine
// ─────────────────────────────────────────────────────────────────────────────

class _Vec3 {
  const _Vec3(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  _Vec3 operator +(_Vec3 o) => _Vec3(x + o.x, y + o.y, z + o.z);
  _Vec3 operator -(_Vec3 o) => _Vec3(x - o.x, y - o.y, z - o.z);

  double dot(_Vec3 o) => x * o.x + y * o.y + z * o.z;

  _Vec3 normalized() {
    final len = math.sqrt(x * x + y * y + z * z);
    if (len < 1e-9) return const _Vec3(0, 1, 0);
    return _Vec3(x / len, y / len, z / len);
  }
}

class _ProjectedPoint {
  const _ProjectedPoint(this.offset, this.cam);

  final Offset offset;
  final _Vec3 cam;
}

class _PillarNode {
  const _PillarNode({
    required this.index,
    required this.item,
    required this.cx,
    required this.cz,
    required this.radius,
    required this.pctHeight,
    required this.attHeight,
    required this.heldHeight,
    required this.camDepth,
  });

  final int index;
  final Attendance3DSubject item;
  final double cx;
  final double cz;
  final double radius;
  final double pctHeight;
  final double attHeight;
  final double heldHeight;
  final double camDepth;
}

class _SceneLayout {
  _SceneLayout({
    required this.nodes,
    required this.cols,
    required this.rows,
    required this.stageHalfW,
    required this.stageHalfD,
    required this.maxH,
    required this.targetY,
    required this.modeT,
    required this.camera,
  });

  final List<_PillarNode> nodes;
  final int cols;
  final int rows;
  final double stageHalfW;
  final double stageHalfD;
  final double maxH;
  final double targetY;
  final double modeT;
  final _Camera3D camera;

  static _SceneLayout compute({
    required List<Attendance3DSubject> items,
    required Size size,
    required double yaw,
    required double pitch,
    required double targetRatio,
    required double entryProgress,
    required double modeT,
  }) {
    final n = items.length;
    final int rows;
    if (n <= 4) {
      rows = 1;
    } else if (n <= 8) {
      rows = 2;
    } else if (n <= 12) {
      rows = 3;
    } else {
      rows = 4;
    }
    final cols = (n / rows).ceil();

    final radius = (0.31 / math.sqrt(math.max(cols, 2) / 2.2)).clamp(0.14, 0.28);
    final spacingX = radius * 3.15;
    final spacingZ = radius * 3.25;

    final stageHalfW =
        ((cols - 1) * spacingX) * 0.5 + radius * 1.95;
    final stageHalfD =
        ((rows - 1) * spacingZ) * 0.5 + radius * 1.95;

    const double maxH = 1.75;
    final double targetY = maxH * targetRatio;

    int maxHeld = 1;
    for (final item in items) {
      if (item.held > maxHeld) maxHeld = item.held;
    }

    final horizExtent = math.sqrt(
      stageHalfW * stageHalfW + stageHalfD * stageHalfD,
    );
    final cosP = math.cos(pitch);
    final sinP = math.sin(pitch);

    final scaleX = (size.width * 0.42) / math.max(horizExtent, 0.85);
    final scaleY = (size.height * 0.58) /
        (maxH * cosP + horizExtent * sinP + 0.35);
    final worldScale = math.min(scaleX, scaleY);

    final camera = _Camera3D(
      yaw: yaw,
      pitch: pitch,
      scale: worldScale,
      centerX: size.width * 0.5,
      centerY: size.height * 0.68,
    );

    final nodes = <_PillarNode>[];
    for (int i = 0; i < n; i++) {
      final row = i ~/ cols;
      final col = i % cols;
      final itemsInRow = (row == rows - 1) ? (n - row * cols) : cols;
      final rowOffsetX = ((itemsInRow - 1) * spacingX) * 0.5;
      final totalOffsetZ = ((rows - 1) * spacingZ) * 0.5;

      final cx = col * spacingX - rowOffsetX;
      final cz = row * spacingZ - totalOffsetZ;

      final item = items[i];
      final pctH = (item.percentage / 100.0) * maxH * entryProgress;
      final heldH = (item.held / maxHeld) * maxH * entryProgress;
      final attH = (item.attended / maxHeld) * maxH * entryProgress;

      final centerCam = camera.toCamera(_Vec3(cx, 0, cz));
      nodes.add(
        _PillarNode(
          index: i,
          item: item,
          cx: cx,
          cz: cz,
          radius: radius,
          pctHeight: math.max(0.02, pctH),
          attHeight: math.max(0.0, attH),
          heldHeight: math.max(0.02, heldH),
          camDepth: centerCam.z,
        ),
      );
    }

    // Back-to-front depth order (smallest camDepth drawn first).
    nodes.sort((a, b) => a.camDepth.compareTo(b.camDepth));

    return _SceneLayout(
      nodes: nodes,
      cols: cols,
      rows: rows,
      stageHalfW: stageHalfW,
      stageHalfD: stageHalfD,
      maxH: maxH,
      targetY: targetY,
      modeT: modeT,
      camera: camera,
    );
  }

  /// Hit-tests pillars front-to-back so overlapping front pillars win.
  int? hitTest(Offset point) {
    for (int i = nodes.length - 1; i >= 0; i--) {
      final node = nodes[i];
      final topY = ui.lerpDouble(node.pctHeight, node.heldHeight, modeT) ??
          node.pctHeight;
      final path = _pillarBoundsPath(node, 0.0, topY);
      if (path.contains(point)) {
        return node.index;
      }
    }
    return null;
  }

  Path _pillarBoundsPath(_PillarNode node, double y0, double y1) {
    final r = node.radius * 1.15;
    final corners = [
      _Vec3(node.cx - r, y0, node.cz - r),
      _Vec3(node.cx + r, y0, node.cz - r),
      _Vec3(node.cx + r, y0, node.cz + r),
      _Vec3(node.cx - r, y0, node.cz + r),
      _Vec3(node.cx - r, y1, node.cz - r),
      _Vec3(node.cx + r, y1, node.cz - r),
      _Vec3(node.cx + r, y1, node.cz + r),
      _Vec3(node.cx - r, y1, node.cz + r),
    ].map((v) => camera.project(v).offset).toList();

    double minX = double.infinity;
    double maxX = double.negativeInfinity;
    double minY = double.infinity;
    double maxY = double.negativeInfinity;
    for (final p in corners) {
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    return Path()..addRect(Rect.fromLTRB(minX - 4, minY - 6, maxX + 4, maxY + 4));
  }
}

class _Camera3D {
  _Camera3D({
    required this.yaw,
    required this.pitch,
    required this.scale,
    required this.centerX,
    required this.centerY,
  })  : _cosY = math.cos(yaw),
        _sinY = math.sin(yaw),
        _cosP = math.cos(pitch),
        _sinP = math.sin(pitch);

  final double yaw;
  final double pitch;
  final double scale;
  final double centerX;
  final double centerY;

  final double _cosY;
  final double _sinY;
  final double _cosP;
  final double _sinP;

  static const double cameraDist = 8.0;

  _Vec3 toCamera(_Vec3 p) {
    final x1 = p.x * _cosY + p.z * _sinY;
    final z1 = -p.x * _sinY + p.z * _cosY;
    final y2 = p.y * _cosP - z1 * _sinP;
    final z2 = p.y * _sinP + z1 * _cosP;
    return _Vec3(x1, y2, z2);
  }

  _Vec3 rotateNormal(_Vec3 n) => toCamera(n);

  _ProjectedPoint project(_Vec3 p) {
    final cam = toCamera(p);
    final denom = math.max(1.5, cameraDist - cam.z);
    final persp = cameraDist / denom;
    return _ProjectedPoint(
      Offset(
        centerX + cam.x * scale * persp,
        centerY - cam.y * scale * persp,
      ),
      cam,
    );
  }
}

class _Attendance3DPainter extends CustomPainter {
  _Attendance3DPainter({
    required this.items,
    required this.yaw,
    required this.pitch,
    required this.targetPercentage,
    required this.entryProgress,
    required this.modeT,
    required this.selectedIndex,
    required this.isDark,
    required this.accent,
    required this.textPrimary,
    required this.textSub,
    required this.isColoredMode,
    required this.isClassicUi,
    required this.safeColor,
    required this.criticalColor,
    required this.subjectColorBuilder,
  });

  final List<Attendance3DSubject> items;
  final double yaw;
  final double pitch;
  final int targetPercentage;
  final double entryProgress;
  final double modeT;
  final int? selectedIndex;
  final bool isDark;
  final Color accent;
  final Color textPrimary;
  final Color textSub;
  final bool isColoredMode;
  final bool isClassicUi;
  final Color safeColor;
  final Color criticalColor;
  final Color Function(double pct) subjectColorBuilder;

  static final _Vec3 _lightDir =
      const _Vec3(-0.55, 0.85, 0.65).normalized();

  @override
  void paint(Canvas canvas, Size size) {
    if (items.isEmpty || size.isEmpty) return;

    final scene = _SceneLayout.compute(
      items: items,
      size: size,
      yaw: yaw,
      pitch: pitch,
      targetRatio: targetPercentage / 100.0,
      entryProgress: entryProgress,
      modeT: modeT,
    );

    // 1. Floor stage & perspective grid
    _drawFloorStage(canvas, scene);

    // 2. Soft floor contact shadows under each pillar
    for (final node in scene.nodes) {
      _drawPillarShadow(canvas, scene, node);
    }

    // 3. Draw 3D pillars & target glass plane with exact vertical slicing
    if (modeT < 0.01) {
      // Pure Percentage Skyline: slice around translucent Target Glass Plane
      for (final node in scene.nodes) {
        final lowerTop = math.min(node.pctHeight, scene.targetY);
        if (lowerTop > 0.005) {
          _drawPrism(
            canvas,
            scene.camera,
            cx: node.cx,
            cz: node.cz,
            r: node.radius,
            y0: 0.0,
            y1: lowerTop,
            baseColor: subjectColorBuilder(node.item.percentage),
            isSelected: selectedIndex == node.index,
            drawTopFace: node.pctHeight <= scene.targetY + 0.001,
          );
        }
      }

      _drawTargetGlassPlane(canvas, scene, opacity: 1.0);

      for (final node in scene.nodes) {
        if (node.pctHeight > scene.targetY + 0.001) {
          _drawPrism(
            canvas,
            scene.camera,
            cx: node.cx,
            cz: node.cz,
            r: node.radius,
            y0: scene.targetY,
            y1: node.pctHeight,
            baseColor: subjectColorBuilder(node.item.percentage),
            isSelected: selectedIndex == node.index,
            drawTopFace: true,
          );
        }
      }
    } else if (modeT > 0.99) {
      // Pure Classes Volume Mode: stacked Attended + Missed prisms
      _drawClassesReferenceFrame(canvas, scene);
      for (final node in scene.nodes) {
        _drawStackedClassesPillar(canvas, scene, node);
      }
    } else {
      // Smooth morph transition between % and Classes
      if (1.0 - modeT > 0.05) {
        _drawTargetGlassPlane(canvas, scene, opacity: 1.0 - modeT);
      }
      for (final node in scene.nodes) {
        final totalH =
            ui.lerpDouble(node.pctHeight, node.heldHeight, modeT) ??
                node.pctHeight;
        final attColor = isColoredMode ? safeColor : accent;
        final pctColor = subjectColorBuilder(node.item.percentage);
        final blendedBase = Color.lerp(pctColor, attColor, modeT) ?? pctColor;

        final splitH =
            ui.lerpDouble(totalH, node.attHeight, modeT) ?? totalH;
        if (splitH > 0.005) {
          _drawPrism(
            canvas,
            scene.camera,
            cx: node.cx,
            cz: node.cz,
            r: node.radius,
            y0: 0.0,
            y1: splitH,
            baseColor: blendedBase,
            isSelected: selectedIndex == node.index,
            drawTopFace: totalH - splitH <= 0.005,
          );
        }
        if (totalH - splitH > 0.005) {
          _drawPrism(
            canvas,
            scene.camera,
            cx: node.cx,
            cz: node.cz,
            r: node.radius,
            y0: splitH,
            y1: totalH,
            baseColor: criticalColor,
            isSelected: selectedIndex == node.index,
            drawTopFace: true,
          );
        }
      }
    }

    // 4. Ghost headroom wireframe for selected pillar
    if (selectedIndex != null) {
      for (final node in scene.nodes) {
        if (node.index == selectedIndex) {
          final currentTop =
              ui.lerpDouble(node.pctHeight, node.heldHeight, modeT) ??
                  node.pctHeight;
          if (currentTop < scene.maxH - 0.02) {
            _drawWireframeBox(
              canvas,
              scene.camera,
              cx: node.cx,
              cz: node.cz,
              r: node.radius,
              y0: currentTop,
              y1: scene.maxH,
              color: accent.withValues(alpha: 0.42),
            );
          }
          break;
        }
      }
    }

    // 5. Crisp floating labels with front-to-back overlap culling
    _drawLabels(canvas, scene);
  }

  void _drawStackedClassesPillar(
    Canvas canvas,
    _SceneLayout scene,
    _PillarNode node,
  ) {
    final attColor = isColoredMode ? const Color(0xFF10B981) : accent;
    final isSel = selectedIndex == node.index;
    final hasMissed = node.heldHeight - node.attHeight > 0.01;

    if (node.attHeight > 0.005) {
      _drawPrism(
        canvas,
        scene.camera,
        cx: node.cx,
        cz: node.cz,
        r: node.radius,
        y0: 0.0,
        y1: node.attHeight,
        baseColor: attColor,
        isSelected: isSel,
        drawTopFace: !hasMissed,
      );
    }
    if (hasMissed) {
      _drawPrism(
        canvas,
        scene.camera,
        cx: node.cx,
        cz: node.cz,
        r: node.radius,
        y0: node.attHeight,
        y1: node.heldHeight,
        baseColor: const Color(0xFFEF4444),
        isSelected: isSel,
        drawTopFace: true,
      );
    }
  }

  void _drawFloorStage(Canvas canvas, _SceneLayout scene) {
    final hw = scene.stageHalfW;
    final hd = scene.stageHalfD;
    final cam = scene.camera;

    final p0 = cam.project(_Vec3(-hw, 0, -hd)).offset;
    final p1 = cam.project(_Vec3(hw, 0, -hd)).offset;
    final p2 = cam.project(_Vec3(hw, 0, hd)).offset;
    final p3 = cam.project(_Vec3(-hw, 0, hd)).offset;

    final floorPath = Path()
      ..moveTo(p0.dx, p0.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p3.dx, p3.dy)
      ..close();

    final fillPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black)
          .withValues(alpha: isDark ? 0.028 : 0.025)
      ..style = PaintingStyle.fill;
    canvas.drawPath(floorPath, fillPaint);

    final borderPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black)
          .withValues(alpha: isDark ? 0.09 : 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    canvas.drawPath(floorPath, borderPaint);

    // Subtle interior grid lines
    final gridPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black)
          .withValues(alpha: isDark ? 0.045 : 0.045)
      ..strokeWidth = 0.6;

    final divisionsX = math.max(2, scene.cols);
    for (int i = 1; i < divisionsX; i++) {
      final t = i / divisionsX;
      final x = -hw + (2 * hw) * t;
      canvas.drawLine(
        cam.project(_Vec3(x, 0, -hd)).offset,
        cam.project(_Vec3(x, 0, hd)).offset,
        gridPaint,
      );
    }

    final divisionsZ = math.max(2, scene.rows + 1);
    for (int i = 1; i < divisionsZ; i++) {
      final t = i / divisionsZ;
      final z = -hd + (2 * hd) * t;
      canvas.drawLine(
        cam.project(_Vec3(-hw, 0, z)).offset,
        cam.project(_Vec3(hw, 0, z)).offset,
        gridPaint,
      );
    }
  }

  void _drawClassesReferenceFrame(Canvas canvas, _SceneLayout scene) {
    final hw = scene.stageHalfW;
    final hd = scene.stageHalfD;
    final cam = scene.camera;
    final midY = scene.maxH * 0.5;

    final p0 = cam.project(_Vec3(-hw, midY, -hd)).offset;
    final p1 = cam.project(_Vec3(hw, midY, -hd)).offset;
    final p2 = cam.project(_Vec3(hw, midY, hd)).offset;
    final p3 = cam.project(_Vec3(-hw, midY, hd)).offset;

    final linePaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black)
          .withValues(alpha: isDark ? 0.07 : 0.06)
      ..strokeWidth = 0.7;

    canvas.drawLine(p0, p1, linePaint);
    canvas.drawLine(p1, p2, linePaint);
    canvas.drawLine(p2, p3, linePaint);
    canvas.drawLine(p3, p0, linePaint);
  }

  void _drawTargetGlassPlane(
    Canvas canvas,
    _SceneLayout scene, {
    required double opacity,
  }) {
    final hw = scene.stageHalfW;
    final hd = scene.stageHalfD;
    final y = scene.targetY;
    final cam = scene.camera;

    final p0 = cam.project(_Vec3(-hw, y, -hd)).offset;
    final p1 = cam.project(_Vec3(hw, y, -hd)).offset;
    final p2 = cam.project(_Vec3(hw, y, hd)).offset;
    final p3 = cam.project(_Vec3(-hw, y, hd)).offset;

    final planePath = Path()
      ..moveTo(p0.dx, p0.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p3.dx, p3.dy)
      ..close();

    final fillPaint = Paint()
      ..color = accent.withValues(alpha: (isDark ? 0.11 : 0.09) * opacity)
      ..style = PaintingStyle.fill;
    canvas.drawPath(planePath, fillPaint);

    final edgePaint = Paint()
      ..color = accent.withValues(alpha: 0.45 * opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawPath(planePath, edgePaint);
  }

  void _drawPillarShadow(
    Canvas canvas,
    _SceneLayout scene,
    _PillarNode node,
  ) {
    final isSel = selectedIndex == node.index;
    final sr = node.radius * (isSel ? 1.38 : 1.15);
    final cam = scene.camera;

    final s0 = cam.project(_Vec3(node.cx - sr, 0.002, node.cz - sr)).offset;
    final s1 = cam.project(_Vec3(node.cx + sr, 0.002, node.cz - sr)).offset;
    final s2 = cam.project(_Vec3(node.cx + sr, 0.002, node.cz + sr)).offset;
    final s3 = cam.project(_Vec3(node.cx - sr, 0.002, node.cz + sr)).offset;

    final path = Path()
      ..moveTo(s0.dx, s0.dy)
      ..lineTo(s1.dx, s1.dy)
      ..lineTo(s2.dx, s2.dy)
      ..lineTo(s3.dx, s3.dy)
      ..close();

    final paint = Paint()
      ..color = isSel
          ? accent.withValues(alpha: isDark ? 0.30 : 0.22)
          : Colors.black.withValues(alpha: isDark ? 0.32 : 0.10)
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, paint);
  }

  void _drawPrism(
    Canvas canvas,
    _Camera3D cam, {
    required double cx,
    required double cz,
    required double r,
    required double y0,
    required double y1,
    required Color baseColor,
    required bool isSelected,
    required bool drawTopFace,
  }) {
    final b0 = cam.project(_Vec3(cx - r, y0, cz - r));
    final b1 = cam.project(_Vec3(cx + r, y0, cz - r));
    final b2 = cam.project(_Vec3(cx + r, y0, cz + r));
    final b3 = cam.project(_Vec3(cx - r, y0, cz + r));

    final t0 = cam.project(_Vec3(cx - r, y1, cz - r));
    final t1 = cam.project(_Vec3(cx + r, y1, cz - r));
    final t2 = cam.project(_Vec3(cx + r, y1, cz + r));
    final t3 = cam.project(_Vec3(cx - r, y1, cz + r));

    final faces = <_PrismFace>[
      // Front (+Z)
      _PrismFace(
        pts: [b3, b2, t2, t3],
        normal: const _Vec3(0, 0, 1),
        center: _Vec3(cx, (y0 + y1) * 0.5, cz + r),
        isTop: false,
      ),
      // Back (-Z)
      _PrismFace(
        pts: [b1, b0, t0, t1],
        normal: const _Vec3(0, 0, -1),
        center: _Vec3(cx, (y0 + y1) * 0.5, cz - r),
        isTop: false,
      ),
      // Right (+X)
      _PrismFace(
        pts: [b2, b1, t1, t2],
        normal: const _Vec3(1, 0, 0),
        center: _Vec3(cx + r, (y0 + y1) * 0.5, cz),
        isTop: false,
      ),
      // Left (-X)
      _PrismFace(
        pts: [b0, b3, t3, t0],
        normal: const _Vec3(-1, 0, 0),
        center: _Vec3(cx - r, (y0 + y1) * 0.5, cz),
        isTop: false,
      ),
      if (drawTopFace)
        _PrismFace(
          pts: [t3, t2, t1, t0],
          normal: const _Vec3(0, 1, 0),
          center: _Vec3(cx, y1, cz),
          isTop: true,
        ),
    ];

    final visibleFaces = <_VisiblePrismFace>[];
    for (final face in faces) {
      final nCam = cam.rotateNormal(face.normal).normalized();
      final cCam = cam.toCamera(face.center);
      final viewVec = _Vec3(-cCam.x, -cCam.y, _Camera3D.cameraDist - cCam.z);
      if (nCam.dot(viewVec) <= 0) continue;

      final lum = nCam.dot(_lightDir).clamp(-1.0, 1.0);
      final faceColor = _shadeColor(
        baseColor,
        lum: lum,
        isTop: face.isTop,
        isSelected: isSelected,
      );

      final path = Path()
        ..moveTo(face.pts[0].offset.dx, face.pts[0].offset.dy)
        ..lineTo(face.pts[1].offset.dx, face.pts[1].offset.dy)
        ..lineTo(face.pts[2].offset.dx, face.pts[2].offset.dy)
        ..lineTo(face.pts[3].offset.dx, face.pts[3].offset.dy)
        ..close();

      visibleFaces.add(
        _VisiblePrismFace(
          path: path,
          color: faceColor,
          isTop: face.isTop,
          pts: face.pts,
          depth: cCam.z,
        ),
      );
    }

    visibleFaces.sort((a, b) => a.depth.compareTo(b.depth));

    for (final vf in visibleFaces) {
      final paint = Paint()
        ..color = vf.color
        ..style = PaintingStyle.fill;
      canvas.drawPath(vf.path, paint);

      // Hairline bevel stroke so adjacent faces separate cleanly
      final edgePaint = Paint()
        ..color = isSelected
            ? Colors.white.withValues(alpha: isDark ? 0.55 : 0.72)
            : (vf.isTop
                ? Colors.white.withValues(alpha: isDark ? 0.24 : 0.38)
                : Colors.black.withValues(alpha: isDark ? 0.22 : 0.08))
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSelected ? 1.15 : 0.65
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(vf.path, edgePaint);
    }
  }

  Color _shadeColor(
    Color base, {
    required double lum,
    required bool isTop,
    required bool isSelected,
  }) {
    final hsl = HSLColor.fromColor(base);
    double lightnessDelta;
    if (isTop) {
      lightnessDelta = 0.09 + lum * 0.04;
    } else {
      lightnessDelta = -0.08 + lum * 0.11;
    }
    if (isSelected) {
      lightnessDelta += 0.05;
    }
    final nextL = (hsl.lightness + lightnessDelta).clamp(0.18, 0.86);
    final nextS = isSelected
        ? (hsl.saturation + 0.06).clamp(0.0, 1.0)
        : hsl.saturation;
    return hsl.withLightness(nextL).withSaturation(nextS).toColor();
  }

  void _drawWireframeBox(
    Canvas canvas,
    _Camera3D cam, {
    required double cx,
    required double cz,
    required double r,
    required double y0,
    required double y1,
    required Color color,
  }) {
    final b0 = cam.project(_Vec3(cx - r, y0, cz - r)).offset;
    final b1 = cam.project(_Vec3(cx + r, y0, cz - r)).offset;
    final b2 = cam.project(_Vec3(cx + r, y0, cz + r)).offset;
    final b3 = cam.project(_Vec3(cx - r, y0, cz + r)).offset;

    final t0 = cam.project(_Vec3(cx - r, y1, cz - r)).offset;
    final t1 = cam.project(_Vec3(cx + r, y1, cz - r)).offset;
    final t2 = cam.project(_Vec3(cx + r, y1, cz + r)).offset;
    final t3 = cam.project(_Vec3(cx - r, y1, cz + r)).offset;

    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.9
      ..style = PaintingStyle.stroke;

    for (final pair in [
      (t0, t1),
      (t1, t2),
      (t2, t3),
      (t3, t0),
      (b0, t0),
      (b1, t1),
      (b2, t2),
      (b3, t3),
    ]) {
      canvas.drawLine(pair.$1, pair.$2, paint);
    }
  }

  void _drawLabels(Canvas canvas, _SceneLayout scene) {
    // Prioritize selected pillar first, then front-to-back so front labels win.
    final ordered = List<_PillarNode>.from(scene.nodes.reversed);
    if (selectedIndex != null) {
      ordered.sort((a, b) {
        if (a.index == selectedIndex) return -1;
        if (b.index == selectedIndex) return 1;
        return b.camDepth.compareTo(a.camDepth);
      });
    }

    final placedTopRects = <Rect>[];
    final placedBaseRects = <Rect>[];

    for (final node in ordered) {
      final isSel = selectedIndex == node.index;
      final topY =
          ui.lerpDouble(node.pctHeight, node.heldHeight, modeT) ??
              node.pctHeight;

      // Top value label
      final topAnchor = scene.camera.project(
        _Vec3(node.cx, topY, node.cz),
      ).offset;

      final String valueText;
      if (modeT < 0.5) {
        valueText = isSel
            ? '${node.item.percentage.toStringAsFixed(1)}%'
            : '${node.item.percentage.round()}%';
      } else {
        valueText = '${node.item.attended}/${node.item.held}';
      }

      final valColor = isSel
          ? subjectColorBuilder(node.item.percentage)
          : textPrimary.withValues(alpha: 0.88);
      final valTp = TextPainter(
        text: TextSpan(
          text: valueText,
          style: (isClassicUi ? GoogleFonts.robotoFlex : GoogleFonts.inter)(
            color: valColor,
            fontSize: isSel ? 11.5 : 9.8,
            fontWeight: isSel ? FontWeight.w800 : FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final topPos = Offset(
        topAnchor.dx - valTp.width * 0.5,
        topAnchor.dy - valTp.height - (isSel ? 7 : 5),
      );
      final topRect = Rect.fromLTWH(
        topPos.dx - 3,
        topPos.dy - 2,
        valTp.width + 6,
        valTp.height + 4,
      );

      final overlapsTop = placedTopRects.any((r) => r.overlaps(topRect));
      if (isSel || (!overlapsTop && scene.cols <= 7)) {
        placedTopRects.add(topRect);
        if (isSel) {
          final pillBg = Paint()
            ..color = (isDark ? const Color(0xFF141618) : Colors.white)
                .withValues(alpha: 0.92);
          final pillBorder = Paint()
            ..color = valColor.withValues(alpha: 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.8;
          final rrect = RRect.fromRectAndRadius(
            topRect.inflate(2),
            const Radius.circular(999),
          );
          canvas.drawRRect(rrect, pillBg);
          canvas.drawRRect(rrect, pillBorder);
        }
        valTp.paint(canvas, topPos);
      }

      // Base subject code label
      final baseAnchor = scene.camera.project(
        _Vec3(node.cx, 0.0, node.cz),
      ).offset;
      final baseTp = TextPainter(
        text: TextSpan(
          text: node.item.shortLabel,
          style: (isClassicUi ? GoogleFonts.robotoFlex : GoogleFonts.inter)(
            color: isSel ? accent : textSub.withValues(alpha: 0.92),
            fontSize: isSel ? 10.5 : 9.2,
            fontWeight: isSel ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final basePos = Offset(
        baseAnchor.dx - baseTp.width * 0.5,
        baseAnchor.dy + 6,
      );
      final baseRect = Rect.fromLTWH(
        basePos.dx - 2,
        basePos.dy - 1,
        baseTp.width + 4,
        baseTp.height + 2,
      );
      if (isSel || !placedBaseRects.any((r) => r.overlaps(baseRect))) {
        placedBaseRects.add(baseRect);
        final tagBg = Paint()
          ..color = (isDark ? const Color(0xFF0E1012) : Colors.white)
              .withValues(alpha: isSel ? 0.88 : 0.68);
        canvas.drawRRect(
          RRect.fromRectAndRadius(baseRect, const Radius.circular(5)),
          tagBg,
        );
        baseTp.paint(canvas, basePos);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Attendance3DPainter oldDelegate) {
    return oldDelegate.items != items ||
        oldDelegate.yaw != yaw ||
        oldDelegate.pitch != pitch ||
        oldDelegate.targetPercentage != targetPercentage ||
        oldDelegate.entryProgress != entryProgress ||
        oldDelegate.modeT != modeT ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.isDark != isDark ||
        oldDelegate.accent != accent ||
        oldDelegate.isColoredMode != isColoredMode ||
        oldDelegate.isClassicUi != isClassicUi;
  }
}

class _PrismFace {
  const _PrismFace({
    required this.pts,
    required this.normal,
    required this.center,
    required this.isTop,
  });

  final List<_ProjectedPoint> pts;
  final _Vec3 normal;
  final _Vec3 center;
  final bool isTop;
}

class _VisiblePrismFace {
  const _VisiblePrismFace({
    required this.path,
    required this.color,
    required this.isTop,
    required this.pts,
    required this.depth,
  });

  final Path path;
  final Color color;
  final bool isTop;
  final List<_ProjectedPoint> pts;
  final double depth;
}
