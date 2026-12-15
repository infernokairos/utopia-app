import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fifteen Home Attendance Card variants selectable from Settings:
/// Kept (1-9): Swiss, Ink, Native, Arc, Mist, Ledger, Groove, Serif, Ticks.
/// Minimal (10-14): Ring, Caliper, Wash, Dots, Folio.
/// Motion (15): Ship (gyro-synced fluid wave + sailboat from git).
enum HomeAttendanceVariant {
  editorialSplit,
  tonalInk,
  utopiaNative,
  thinArc,
  verticalMist,
  cleanLedger,
  splitGroove,
  serifGlow,
  tickMeter,
  miniRing,
  caliperRule,
  diagonalWash,
  dotMatrix,
  skipFolio,
  gyroShip;

  String get shortLabel {
    switch (this) {
      case HomeAttendanceVariant.editorialSplit:
        return 'Swiss';
      case HomeAttendanceVariant.tonalInk:
        return 'Ink';
      case HomeAttendanceVariant.utopiaNative:
        return 'Native';
      case HomeAttendanceVariant.thinArc:
        return 'Arc';
      case HomeAttendanceVariant.verticalMist:
        return 'Mist';
      case HomeAttendanceVariant.cleanLedger:
        return 'Ledger';
      case HomeAttendanceVariant.splitGroove:
        return 'Groove';
      case HomeAttendanceVariant.serifGlow:
        return 'Serif';
      case HomeAttendanceVariant.tickMeter:
        return 'Ticks';
      case HomeAttendanceVariant.miniRing:
        return 'Ring';
      case HomeAttendanceVariant.caliperRule:
        return 'Caliper';
      case HomeAttendanceVariant.diagonalWash:
        return 'Wash';
      case HomeAttendanceVariant.dotMatrix:
        return 'Dots';
      case HomeAttendanceVariant.skipFolio:
        return 'Folio';
      case HomeAttendanceVariant.gyroShip:
        return 'Ship';
    }
  }

  String get styleDescription {
    switch (this) {
      case HomeAttendanceVariant.editorialSplit:
        return 'Monochrome split & bottom hairline';
      case HomeAttendanceVariant.tonalInk:
        return 'Horizontal ink level wash';
      case HomeAttendanceVariant.utopiaNative:
        return 'Classic Utopia compact row';
      case HomeAttendanceVariant.thinArc:
        return '180° semi-circular hairline gauge';
      case HomeAttendanceVariant.verticalMist:
        return 'Vertical horizon wash & dashed goal';
      case HomeAttendanceVariant.cleanLedger:
        return 'Vertical accent spine & inline tally';
      case HomeAttendanceVariant.splitGroove:
        return 'Recessed bar track with target pin';
      case HomeAttendanceVariant.serifGlow:
        return 'Italic serif header & corner glow';
      case HomeAttendanceVariant.tickMeter:
        return 'Braun-style 24-tick scale meter';
      case HomeAttendanceVariant.miniRing:
        return 'Compact orbital ring & target pin';
      case HomeAttendanceVariant.caliperRule:
        return 'Precision bottom vernier rule';
      case HomeAttendanceVariant.diagonalWash:
        return 'Soft diagonal corner wash';
      case HomeAttendanceVariant.dotMatrix:
        return '10×2 micro-dot percentage grid';
      case HomeAttendanceVariant.skipFolio:
        return 'Skip budget headline & % chip';
      case HomeAttendanceVariant.gyroShip:
        return 'Live gyro fluid waves & sailboat';
    }
  }

  String get storageKey => name;

  static HomeAttendanceVariant fromStorage(String? value) {
    for (final v in HomeAttendanceVariant.values) {
      if (v.name == value) return v;
    }
    return HomeAttendanceVariant.utopiaNative;
  }
}

/// Lightweight per-subject summary used by [HomeAttendanceCardHost].
class HomeSubjectSummary {
  final String name;
  final int attended;
  final int total;
  final double percentage;

  const HomeSubjectSummary({
    required this.name,
    required this.attended,
    required this.total,
    required this.percentage,
  });
}

/// Live cached snapshot displayed by the Home screen Attendance card.
class HomeAttendanceSnapshot {
  final bool hasSelectedUniversity;
  final bool isConnected;
  final double? overallPercentage;
  final int totalAttended;
  final int totalClasses;
  final double targetRatio; // 0.75 or 0.65
  final DateTime? lastFetched;
  final List<HomeSubjectSummary> subjects;

  // Kept for compatibility with FocusScreen snapshot loading.
  final bool hasPreviousDelta;
  final double overallDelta;
  final int attendedDelta;
  final int heldDelta;
  final String? topMoverSubject;
  final double? topMoverDelta;
  final List<double> trendPoints;

  const HomeAttendanceSnapshot({
    required this.hasSelectedUniversity,
    required this.isConnected,
    this.overallPercentage,
    this.totalAttended = 0,
    this.totalClasses = 0,
    this.targetRatio = 0.75,
    this.lastFetched,
    this.subjects = const [],
    this.hasPreviousDelta = false,
    this.overallDelta = 0.0,
    this.attendedDelta = 0,
    this.heldDelta = 0,
    this.topMoverSubject,
    this.topMoverDelta,
    this.trendPoints = const [],
  });

  bool get hasPercentage =>
      hasSelectedUniversity &&
      isConnected &&
      overallPercentage != null &&
      overallPercentage! > 0;

  int get targetPercent => (targetRatio * 100).round();
  int get totalMissed => (totalClasses - totalAttended).clamp(0, 99999);

  int get missableClasses {
    if (totalClasses <= 0 || totalAttended <= 0) return 0;
    return ((totalAttended / targetRatio) - totalClasses)
        .floor()
        .clamp(0, 9999);
  }

  int get classesNeeded {
    if (totalClasses <= 0) return 0;
    final needed =
        ((targetRatio * totalClasses) - totalAttended) / (1 - targetRatio);
    return needed.ceil().clamp(0, 9999);
  }

  String get compactStatus {
    if (!hasPercentage) return '';
    if (totalClasses <= 0) return 'Target $targetPercent%';
    if (overallPercentage! >= targetPercent) {
      final skips = missableClasses;
      return skips == 0 ? 'On $targetPercent% line' : 'Can skip $skips';
    }
    final need = classesNeeded;
    return need <= 0 ? 'Below $targetPercent%' : 'Attend next $need';
  }

  String get budgetPhrase {
    if (!hasPercentage) return '';
    if (totalClasses <= 0) return 'Target $targetPercent%';
    if (overallPercentage! >= targetPercent) {
      final skips = missableClasses;
      if (skips == 0) return 'At $targetPercent% threshold';
      return 'Can skip $skips ${skips == 1 ? 'class' : 'classes'}';
    }
    final need = classesNeeded;
    return need <= 0
        ? 'Below $targetPercent% target'
        : 'Attend next $need ${need == 1 ? 'class' : 'classes'}';
  }
}

/// Persists and broadcasts the user's selected Home Attendance Card style
/// and whether accent colors follow attendance percentage tiers.
class HomeAttendancePrefs {
  HomeAttendancePrefs._();

  static const variantKey = 'home_attendance_card_variant';
  static const colorByPctKey = 'home_attendance_color_by_pct';
  static const cachedSnapshotKey = 'home_attendance_snapshot_v1';

  static final ValueNotifier<HomeAttendanceVariant> variantNotifier =
      ValueNotifier<HomeAttendanceVariant>(HomeAttendanceVariant.utopiaNative);
  static final ValueNotifier<bool> colorByPercentageNotifier =
      ValueNotifier<bool>(true);
  static HomeAttendanceSnapshot? cachedSnapshot;

  static bool _loaded = false;

  static Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      variantNotifier.value = HomeAttendanceVariant.fromStorage(
        prefs.getString(variantKey),
      );
      colorByPercentageNotifier.value = prefs.getBool(colorByPctKey) ?? true;
      cachedSnapshot = _readCachedSnapshot(prefs);
      _loaded = true;
    } catch (_) {}
  }

  static HomeAttendanceSnapshot? _readCachedSnapshot(SharedPreferences prefs) {
    final savedTarget = prefs.getDouble('attendance_target');
    final targetRatio =
        (savedTarget == 0.65 || savedTarget == 0.75) ? savedTarget! : 0.75;

    final raw = prefs.getString(cachedSnapshotKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final isConnected = decoded['isConnected'] == true;
          final pct = (decoded['overallPercentage'] as num?)?.toDouble();
          if (isConnected) {
            return HomeAttendanceSnapshot(
              hasSelectedUniversity: decoded['hasSelectedUniversity'] != false,
              isConnected: true,
              overallPercentage: pct,
              totalAttended: (decoded['totalAttended'] as num?)?.toInt() ?? 0,
              totalClasses: (decoded['totalClasses'] as num?)?.toInt() ?? 0,
              targetRatio:
                  (decoded['targetRatio'] as num?)?.toDouble() ?? targetRatio,
              lastFetched: decoded['lastFetched'] is String
                  ? DateTime.tryParse(decoded['lastFetched'] as String)
                  : null,
            );
          }
        }
      } catch (_) {}
    }

    // Fallback for upgrades: hydrate immediately from AttendanceCacheService local key.
    for (final key in prefs.getKeys()) {
      if (!key.startsWith('attendance_cache_local_')) continue;
      final cacheRaw = prefs.getString(key);
      if (cacheRaw == null || cacheRaw.isEmpty) continue;
      try {
        final decoded = jsonDecode(cacheRaw);
        if (decoded is! Map<String, dynamic>) continue;
        final data = decoded['data'];
        if (data is! Map) continue;
        final pct = (data['overallPercentage'] as num?)?.toDouble();
        if (pct == null || pct <= 0) continue;
        return HomeAttendanceSnapshot(
          hasSelectedUniversity: true,
          isConnected: true,
          overallPercentage: pct,
          totalAttended: (data['totalAttended'] as num?)?.toInt() ?? 0,
          totalClasses: (data['totalClasses'] as num?)?.toInt() ?? 0,
          targetRatio: targetRatio,
          lastFetched: decoded['cachedAt'] is String
              ? DateTime.tryParse(decoded['cachedAt'] as String)
              : null,
        );
      } catch (_) {}
    }
    return null;
  }

  static Future<void> saveSnapshot(HomeAttendanceSnapshot snapshot) async {
    cachedSnapshot = snapshot.isConnected ? snapshot : null;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!snapshot.isConnected) {
        await prefs.remove(cachedSnapshotKey);
        return;
      }
      await prefs.setString(
        cachedSnapshotKey,
        jsonEncode({
          'hasSelectedUniversity': snapshot.hasSelectedUniversity,
          'isConnected': snapshot.isConnected,
          'overallPercentage': snapshot.overallPercentage,
          'totalAttended': snapshot.totalAttended,
          'totalClasses': snapshot.totalClasses,
          'targetRatio': snapshot.targetRatio,
          'lastFetched': snapshot.lastFetched?.toIso8601String(),
        }),
      );
    } catch (_) {}
  }

  static Future<void> setVariant(HomeAttendanceVariant variant) async {
    variantNotifier.value = variant;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(variantKey, variant.storageKey);
    } catch (_) {}
  }

  static Future<void> setColorByPercentage(bool enabled) async {
    colorByPercentageNotifier.value = enabled;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(colorByPctKey, enabled);
    } catch (_) {}
  }
}

/// Maps attendance percentage to red / orange / yellow / green tiers, or falls
/// back to the active app theme `cs.primary` when `colorByPercentage` is false.
Color attendanceTierColor(
  ColorScheme cs,
  double? pct, {
  double targetRatio = 0.75,
  bool colorByPercentage = true,
}) {
  if (!colorByPercentage || pct == null || pct <= 0) {
    return cs.primary;
  }
  final isDark = cs.brightness == Brightness.dark;
  final target = (targetRatio * 100).roundToDouble();
  if (pct >= target) {
    return isDark ? const Color(0xFF34D399) : const Color(0xFF059669); // Green
  }
  if (pct >= target - 5) {
    return isDark ? const Color(0xFFFACC15) : const Color(0xFFCA8A04); // Yellow
  }
  if (pct >= target - 10) {
    return isDark ? const Color(0xFFFB923C) : const Color(0xFFEA580C); // Orange
  }
  return isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626); // Red
}

Color _statusTone(
  ColorScheme cs,
  HomeAttendanceSnapshot s, {
  bool colorByPercentage = true,
}) => attendanceTierColor(
  cs,
  s.hasPercentage ? s.overallPercentage : null,
  targetRatio: s.targetRatio,
  colorByPercentage: colorByPercentage,
);

String _formatOriginalDate(DateTime date) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${date.day} ${months[date.month - 1]}';
}

String _formatSync(DateTime date) {
  final now = DateTime.now();
  if (date.year == now.year &&
      date.month == now.month &&
      date.day == now.day) {
    return 'Synced today';
  }
  return 'Synced ${_formatOriginalDate(date)}';
}

/// Hosts the selected Home Attendance Card variant.
class HomeAttendanceCardHost extends StatelessWidget {
  final HomeAttendanceVariant variant;
  final ValueChanged<HomeAttendanceVariant>? onVariantChanged;
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool showSwitcher;
  final bool colorByPercentage;

  const HomeAttendanceCardHost({
    super.key,
    required this.variant,
    this.onVariantChanged,
    required this.snapshot,
    required this.onTap,
    this.showSwitcher = false,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final card = AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: KeyedSubtree(
        key: ValueKey(variant),
        child: switch (variant) {
          HomeAttendanceVariant.editorialSplit => _EditorialSplitCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.tonalInk => _TonalInkCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.utopiaNative => _UtopiaNativeCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.thinArc => _ThinArcCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.verticalMist => _VerticalMistCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.cleanLedger => _CleanLedgerCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.splitGroove => _SplitGrooveCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.serifGlow => _SerifGlowCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.tickMeter => _TickMeterCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.miniRing => _MiniRingCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.caliperRule => _CaliperRuleCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.diagonalWash => _DiagonalWashCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.dotMatrix => _DotMatrixCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.skipFolio => _SkipFolioCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.gyroShip => _GyroShipCard(
            snapshot: snapshot,
            onTap: onTap,
            colorByPercentage: colorByPercentage,
          ),
        },
      ),
    );

    if (!showSwitcher) return card;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: HomeAttendanceVariant.values.asMap().entries.map((e) {
                final idx = e.key + 1;
                final v = e.value;
                final selected = v == variant;
                return Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: InkWell(
                    onTap: () => onVariantChanged?.call(v),
                    borderRadius: BorderRadius.circular(999),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? cs.surfaceContainerHigh
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$idx · ${v.shortLabel}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected
                              ? cs.primary
                              : cs.onSurfaceVariant.withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        card,
      ],
    );
  }
}

// Shared exact native fallback matching the published _PrimaryBannerCard.
class _UtopiaNativeCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _UtopiaNativeCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.65);
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );

    final String subtitle;
    if (!snapshot.hasSelectedUniversity) {
      subtitle = 'Select university';
    } else if (!snapshot.isConnected) {
      subtitle = 'Connect portal';
    } else if (snapshot.lastFetched != null) {
      subtitle = 'Synced ${_formatOriginalDate(snapshot.lastFetched!)}';
    } else {
      subtitle = 'Portal connected';
    }

    final trailingValue = snapshot.hasPercentage
        ? '${snapshot.overallPercentage!.toStringAsFixed(1)}%'
        : null;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Row(
            children: [
              Icon(Icons.donut_large_rounded, size: 24, color: tone),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Attendance',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(fontSize: 12.5, color: muted),
                    ),
                  ],
                ),
              ),
              if (trailingValue != null) ...[
                const SizedBox(width: 12),
                Text(
                  trailingValue,
                  style: GoogleFonts.inter(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: tone,
                  ),
                ),
                const SizedBox(width: 4),
              ],
              Icon(Icons.chevron_right_rounded, size: 20, color: muted),
            ],
          ),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 1 · Swiss [KEPT] — Monochrome Architectural Split + Edge Threshold Hairline
// ═════════════════════════════════════════════════════════════════════════════
class _EditorialSplitCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _EditorialSplitCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.65);
    final hasCounts = snapshot.totalClasses > 0;
    final isSafe = pct >= snapshot.targetPercent;
    final parts = pct.toStringAsFixed(1).split('.');

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 660;
        final statsRow = Row(
          mainAxisSize: isWide ? MainAxisSize.min : MainAxisSize.max,
          mainAxisAlignment:
              isWide ? MainAxisAlignment.end : MainAxisAlignment.spaceBetween,
          children: [
            _SwissStat(
              label: isSafe ? 'Can skip' : 'Need',
              value: !hasCounts
                  ? '${snapshot.targetPercent}%'
                  : isSafe
                  ? '${snapshot.missableClasses}'
                  : '${snapshot.classesNeeded}',
              valueColor: tone,
            ),
            SizedBox(width: isWide ? 28 : 12),
            _SwissStat(
              label: 'Attended',
              value: hasCounts ? '${snapshot.totalAttended}' : '—',
            ),
            SizedBox(width: isWide ? 28 : 12),
            _SwissStat(
              label: 'Missed',
              value: hasCounts ? '${snapshot.totalMissed}' : '—',
            ),
          ],
        );

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Ink(
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: isWide ? 24 : 20,
                        vertical: isWide ? 20 : 18,
                      ),
                      child: isWide
                          ? Row(
                              children: [
                                Expanded(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.baseline,
                                    textBaseline: TextBaseline.alphabetic,
                                    children: [
                                      Text(
                                        parts[0],
                                        style: GoogleFonts.robotoFlex(
                                          fontSize: 38,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -1.4,
                                          height: 1.0,
                                          color: cs.onSurface,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        '.${parts[1]}%',
                                        style: GoogleFonts.robotoFlex(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w600,
                                          color: tone,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Text(
                                        'Attendance',
                                        style: GoogleFonts.inter(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w500,
                                          color: muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                statsRow,
                                const SizedBox(width: 16),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 20,
                                  color: muted,
                                ),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Attendance',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: muted,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${pct.toStringAsFixed(1)}%',
                                      style: GoogleFonts.robotoFlex(
                                        fontSize: 28,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -1.0,
                                        color: cs.onSurface,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 20,
                                      color: muted,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                statsRow,
                              ],
                            ),
                    ),
                    SizedBox(
                      height: 2.5,
                      child: CustomPaint(
                        painter: _EdgeHairlinePainter(
                          ratio: (pct / 100).clamp(0.0, 1.0),
                          targetRatio: snapshot.targetRatio,
                          accent: tone,
                          trackColor: cs.onSurface.withValues(alpha: 0.06),
                          tickColor: cs.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SwissStat extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _SwissStat({
    required this.label,
    required this.value,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            color: cs.onSurfaceVariant.withValues(alpha: 0.65),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: GoogleFonts.robotoFlex(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: valueColor ?? cs.onSurface,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _EdgeHairlinePainter extends CustomPainter {
  final double ratio;
  final double targetRatio;
  final Color accent;
  final Color trackColor;
  final Color tickColor;

  const _EdgeHairlinePainter({
    required this.ratio,
    required this.targetRatio,
    required this.accent,
    required this.trackColor,
    required this.tickColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()..color = trackColor,
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width * ratio, size.height),
      Paint()..color = accent,
    );
    final tx = size.width * targetRatio.clamp(0.1, 0.95);
    canvas.drawRect(
      Rect.fromLTWH(tx - 1, 0, 2, size.height),
      Paint()..color = tickColor,
    );
  }

  @override
  bool shouldRepaint(covariant _EdgeHairlinePainter old) =>
      old.ratio != ratio || old.accent != accent;
}

// ═════════════════════════════════════════════════════════════════════════════
// 2 · Ink [KEPT] — Whisper-Clean Tonal Level Wash + Target Hairline
// ═════════════════════════════════════════════════════════════════════════════
class _TonalInkCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _TonalInkCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.68);
    final syncText = snapshot.lastFetched != null
        ? _formatSync(snapshot.lastFetched!)
        : 'Portal connected';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _TonalLevelPainter(
                      ratio: (pct / 100).clamp(0.05, 0.96),
                      targetRatio: snapshot.targetRatio,
                      fillColor: tone.withValues(alpha: 0.12),
                      targetColor: cs.onSurface.withValues(alpha: 0.16),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 20,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Attendance',
                              style: GoogleFonts.inter(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                color: cs.onSurface,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${snapshot.compactStatus} · $syncText',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '${pct.toStringAsFixed(1)}%',
                        style: GoogleFonts.robotoFlex(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.8,
                          color: cs.onSurface,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.chevron_right_rounded, size: 20, color: muted),
                    ],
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

class _TonalLevelPainter extends CustomPainter {
  final double ratio;
  final double targetRatio;
  final Color fillColor;
  final Color targetColor;

  const _TonalLevelPainter({
    required this.ratio,
    required this.targetRatio,
    required this.fillColor,
    required this.targetColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fillW = size.width * ratio;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, fillW, size.height),
      Paint()..color = fillColor,
    );
    final tx = size.width * targetRatio.clamp(0.1, 0.95);
    canvas.drawLine(
      Offset(tx, 0),
      Offset(tx, size.height),
      Paint()
        ..color = targetColor
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _TonalLevelPainter old) =>
      old.ratio != ratio || old.fillColor != fillColor;
}

// ═════════════════════════════════════════════════════════════════════════════
// 4 · Arc [NEW] — Delicate 2.5px 180° Hairline Semi-Gauge beside Typography
// ═════════════════════════════════════════════════════════════════════════════
class _ThinArcCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _ThinArcCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.68);
    final hasCounts = snapshot.totalClasses > 0;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Attendance',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      hasCounts
                          ? snapshot.compactStatus
                          : 'Target ${snapshot.targetPercent}%',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(fontSize: 12.5, color: muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              SizedBox(
                width: 92,
                height: 48,
                child: CustomPaint(
                  painter: _ThinHalfArcPainter(
                    ratio: (pct / 100).clamp(0.0, 1.0),
                    targetRatio: snapshot.targetRatio,
                    accent: tone,
                    trackColor: cs.onSurface.withValues(alpha: 0.08),
                    tickColor: cs.onSurface.withValues(alpha: 0.55),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 2),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.bottomCenter,
                        child: Text(
                          '${pct.toStringAsFixed(1)}%',
                          textScaler: TextScaler.noScaling,
                          style: GoogleFonts.robotoFlex(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                            height: 1.0,
                            color: cs.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, size: 20, color: muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThinHalfArcPainter extends CustomPainter {
  final double ratio;
  final double targetRatio;
  final Color accent;
  final Color trackColor;
  final Color tickColor;

  const _ThinHalfArcPainter({
    required this.ratio,
    required this.targetRatio,
    required this.accent,
    required this.trackColor,
    required this.tickColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.6;
    final center = Offset(size.width / 2, size.height - 4);
    final radius = (size.height - stroke - 4).clamp(12.0, size.width / 2 - stroke);
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawArc(
      rect,
      3.14159265,
      3.14159265,
      false,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = stroke,
    );

    canvas.drawArc(
      rect,
      3.14159265,
      3.14159265 * ratio,
      false,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = stroke,
    );

    // Delicate target notch
    final targetAngle = math.pi + math.pi * targetRatio.clamp(0.1, 0.95);
    final p1 = Offset(
      center.dx + (radius - 4) * math.cos(targetAngle),
      center.dy + (radius - 4) * math.sin(targetAngle),
    );
    final p2 = Offset(
      center.dx + (radius + 4) * math.cos(targetAngle),
      center.dy + (radius + 4) * math.sin(targetAngle),
    );
    canvas.drawLine(
      p1,
      p2,
      Paint()
        ..color = tickColor
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _ThinHalfArcPainter old) =>
      old.ratio != ratio || old.accent != accent;
}

// ═════════════════════════════════════════════════════════════════════════════
// 5 · Mist [NEW] — Vertical Bottom-Up Tonal Horizon Wash + Shimmer Line
// ═════════════════════════════════════════════════════════════════════════════
class _VerticalMistCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _VerticalMistCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.68);
    final hasCounts = snapshot.totalClasses > 0;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _VerticalMistPainter(
                      ratio: (pct / 100).clamp(0.15, 0.90),
                      targetRatio: snapshot.targetRatio,
                      accent: tone,
                      targetColor: cs.onSurface.withValues(alpha: 0.14),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 22,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Attendance',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: muted,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${pct.toStringAsFixed(1)}%',
                              style: GoogleFonts.robotoFlex(
                                fontSize: 34,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -1.1,
                                height: 1.0,
                                color: cs.onSurface,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            snapshot.compactStatus,
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: tone,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            hasCounts
                                ? '${snapshot.totalAttended} / ${snapshot.totalClasses} classes'
                                : 'Target ${snapshot.targetPercent}%',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.chevron_right_rounded, size: 20, color: muted),
                    ],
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

class _VerticalMistPainter extends CustomPainter {
  final double ratio;
  final double targetRatio;
  final Color accent;
  final Color targetColor;

  const _VerticalMistPainter({
    required this.ratio,
    required this.targetRatio,
    required this.accent,
    required this.targetColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final topY = size.height * (1.0 - ratio * 0.72);
    canvas.drawRect(
      Rect.fromLTWH(0, topY, size.width, size.height - topY),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            accent.withValues(alpha: 0.14),
            accent.withValues(alpha: 0.04),
          ],
        ).createShader(Rect.fromLTWH(0, topY, size.width, size.height - topY)),
    );
    canvas.drawLine(
      Offset(0, topY),
      Offset(size.width, topY),
      Paint()
        ..color = accent.withValues(alpha: 0.30)
        ..strokeWidth = 1.0,
    );

    final targetY = size.height * (1.0 - targetRatio * 0.72);
    for (double x = 0; x < size.width; x += 10) {
      canvas.drawLine(
        Offset(x, targetY),
        Offset(x + 4, targetY),
        Paint()
          ..color = targetColor
          ..strokeWidth = 0.9,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VerticalMistPainter old) =>
      old.ratio != ratio || old.accent != accent;
}

// ═════════════════════════════════════════════════════════════════════════════
// 6 · Ledger [NEW] — Quiet Accent Spine + Inline Tabular Key-Value Line
// ═════════════════════════════════════════════════════════════════════════════
class _CleanLedgerCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _CleanLedgerCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.68);
    final hasCounts = snapshot.totalClasses > 0;
    final isSafe = pct >= snapshot.targetPercent;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 660;
        final inlineMetrics = hasCounts
            ? '${snapshot.totalAttended}/${snapshot.totalClasses} · ${isSafe ? '${snapshot.missableClasses} skips' : '+${snapshot.classesNeeded} needed'}'
            : 'Target ${snapshot.targetPercent}%';

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: Ink(
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 36,
                    decoration: BoxDecoration(
                      color: tone,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: isWide
                        ? Row(
                            children: [
                              Text(
                                'Attendance',
                                style: GoogleFonts.inter(
                                  fontSize: 17.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.35,
                                  color: cs.onSurface,
                                ),
                              ),
                              const SizedBox(width: 18),
                              Expanded(
                                child: Text(
                                  inlineMetrics,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: muted,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Attendance',
                                style: GoogleFonts.inter(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.35,
                                  color: cs.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                inlineMetrics,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${pct.toStringAsFixed(1)}%',
                    style: GoogleFonts.robotoFlex(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: tone,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, size: 20, color: muted),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 7 · Groove [NEW] — Sculpted 6px Recessed Track with Target Pin
// ═════════════════════════════════════════════════════════════════════════════
class _SplitGrooveCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _SplitGrooveCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.68);
    final syncText = snapshot.lastFetched != null
        ? _formatSync(snapshot.lastFetched!)
        : 'Portal connected';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Attendance',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.35,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  Text(
                    '${pct.toStringAsFixed(1)}%',
                    style: GoogleFonts.robotoFlex(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: tone,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, size: 20, color: muted),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 12,
                width: double.infinity,
                child: CustomPaint(
                  painter: _GrooveTrackPainter(
                    ratio: (pct / 100).clamp(0.0, 1.0),
                    targetRatio: snapshot.targetRatio,
                    accent: tone,
                    trackColor: cs.onSurface.withValues(alpha: 0.08),
                    pinColor: cs.onSurface.withValues(alpha: 0.72),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      snapshot.budgetPhrase,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    syncText,
                    style: GoogleFonts.inter(fontSize: 12, color: muted),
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

class _GrooveTrackPainter extends CustomPainter {
  final double ratio;
  final double targetRatio;
  final Color accent;
  final Color trackColor;
  final Color pinColor;

  const _GrooveTrackPainter({
    required this.ratio,
    required this.targetRatio,
    required this.accent,
    required this.trackColor,
    required this.pinColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const barH = 6.0;
    final top = (size.height - barH) / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, top, size.width, barH),
        const Radius.circular(99),
      ),
      Paint()..color = trackColor,
    );
    final fillW = size.width * ratio;
    if (fillW > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, top, fillW, barH),
          const Radius.circular(99),
        ),
        Paint()..color = accent,
      );
    }
    final px = size.width * targetRatio.clamp(0.1, 0.95);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(px - 1, 0, 2, size.height),
        const Radius.circular(99),
      ),
      Paint()..color = pinColor,
    );
  }

  @override
  bool shouldRepaint(covariant _GrooveTrackPainter old) =>
      old.ratio != ratio || old.accent != accent;
}

// ═════════════════════════════════════════════════════════════════════════════
// 8 · Serif [NEW] — Quiet Corner Ambient Glow + Newsreader Italic Pairing
// ═════════════════════════════════════════════════════════════════════════════
class _SerifGlowCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _SerifGlowCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.68);
    final syncText = snapshot.lastFetched != null
        ? _formatSync(snapshot.lastFetched!)
        : 'Portal connected';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Ink(
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(22),
              gradient: RadialGradient(
                center: const Alignment(0.95, -0.8),
                radius: 1.4,
                colors: [
                  tone.withValues(alpha: 0.13),
                  cs.surfaceContainer,
                ],
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Attendance',
                        style: GoogleFonts.newsreader(
                          fontSize: 25,
                          fontWeight: FontWeight.w600,
                          fontStyle: FontStyle.italic,
                          letterSpacing: -0.4,
                          height: 1.05,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${snapshot.compactStatus} · $syncText',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(fontSize: 12.5, color: muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${pct.toStringAsFixed(1)}%',
                  style: GoogleFonts.robotoFlex(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.0,
                    color: tone,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 20, color: muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 9 · Ticks [NEW] — Monochrome 24-Stick Vertical Meter (Braun / Nothing Clean)
// ═════════════════════════════════════════════════════════════════════════════
class _TickMeterCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _TickMeterCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.68);
    const totalTicks = 24;
    final litTicks = ((pct / 100) * totalTicks).round().clamp(1, totalTicks);
    final targetTick = (snapshot.targetRatio * totalTicks).round().clamp(
      1,
      totalTicks - 1,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 660;
        final ticksWidget = SizedBox(
          width: isWide ? 180 : double.infinity,
          height: 20,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List.generate(totalTicks, (i) {
              final active = i < litTicks;
              final isTarget = i == targetTick;
              return Container(
                width: isTarget ? 2.5 : 2.0,
                height: isTarget ? 20 : (active ? 13 : 9),
                decoration: BoxDecoration(
                  color: isTarget
                      ? cs.onSurface.withValues(alpha: 0.72)
                      : active
                      ? tone
                      : cs.onSurface.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(99),
                ),
              );
            }),
          ),
        );

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: Ink(
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              child: isWide
                  ? Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${pct.toStringAsFixed(1)}%',
                                style: GoogleFonts.robotoFlex(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.8,
                                  height: 1.0,
                                  color: cs.onSurface,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                snapshot.budgetPhrase,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ticksWidget,
                        const SizedBox(width: 14),
                        Icon(Icons.chevron_right_rounded, size: 20, color: muted),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                snapshot.budgetPhrase,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: muted,
                                ),
                              ),
                            ),
                            Text(
                              '${pct.toStringAsFixed(1)}%',
                              style: GoogleFonts.robotoFlex(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                color: tone,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                              color: muted,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ticksWidget,
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// Shared stroke-free surface shell for minimal card variants.
class _SurfaceCardShell extends StatelessWidget {
  final VoidCallback onTap;
  final Gradient? gradient;
  final EdgeInsetsGeometry padding;
  final Widget child;

  const _SurfaceCardShell({
    required this.onTap,
    this.gradient,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: gradient == null ? cs.surfaceContainer : null,
            gradient: gradient,
            borderRadius: BorderRadius.circular(20),
          ),
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 10 · Ring [NEW] — Hairline Orbital Ring + Target Pin
// ═════════════════════════════════════════════════════════════════════════════
class _MiniRingCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _MiniRingCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.65);

    return _SurfaceCardShell(
      onTap: onTap,
      child: Row(
        children: [
          SizedBox(
            width: 36,
            height: 36,
            child: CustomPaint(
              painter: _MiniRingPainter(
                ratio: (pct / 100).clamp(0.0, 1.0),
                targetRatio: snapshot.targetRatio,
                accent: tone,
                trackColor: cs.onSurface.withValues(alpha: 0.09),
                pinColor: cs.onSurface.withValues(alpha: 0.65),
              ),
            ),
          ),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Attendance',
                  style: GoogleFonts.inter(
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.35,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  snapshot.compactStatus,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontSize: 12.5, color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '${pct.toStringAsFixed(1)}%',
            style: GoogleFonts.robotoFlex(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: tone,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded, size: 20, color: muted),
        ],
      ),
    );
  }
}

class _MiniRingPainter extends CustomPainter {
  final double ratio;
  final double targetRatio;
  final Color accent;
  final Color trackColor;
  final Color pinColor;

  const _MiniRingPainter({
    required this.ratio,
    required this.targetRatio,
    required this.accent,
    required this.trackColor,
    required this.pinColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.8;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - stroke) / 2 - 1;
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );

    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * ratio,
      false,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = stroke,
    );

    final targetAngle = -math.pi / 2 + math.pi * 2 * targetRatio.clamp(0.1, 0.95);
    final dotCenter = Offset(
      center.dx + radius * math.cos(targetAngle),
      center.dy + radius * math.sin(targetAngle),
    );
    canvas.drawCircle(dotCenter, 2.2, Paint()..color = pinColor);
  }

  @override
  bool shouldRepaint(covariant _MiniRingPainter old) =>
      old.ratio != ratio || old.accent != accent;
}

// ═════════════════════════════════════════════════════════════════════════════
// 11 · Caliper [NEW] — Precision Bottom Vernier Rule + Indicator Dot
// ═════════════════════════════════════════════════════════════════════════════
class _CaliperRuleCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _CaliperRuleCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.65);

    return _SurfaceCardShell(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Attendance',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: muted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${pct.toStringAsFixed(1)}%',
                      style: GoogleFonts.robotoFlex(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.9,
                        height: 1.0,
                        color: cs.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  snapshot.compactStatus,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: tone,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 20, color: muted),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 10,
            child: CustomPaint(
              painter: _CaliperRulePainter(
                ratio: (pct / 100).clamp(0.02, 0.98),
                targetRatio: snapshot.targetRatio,
                accent: tone,
                ruleColor: cs.onSurface.withValues(alpha: 0.12),
                tickColor: cs.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CaliperRulePainter extends CustomPainter {
  final double ratio;
  final double targetRatio;
  final Color accent;
  final Color ruleColor;
  final Color tickColor;

  const _CaliperRulePainter({
    required this.ratio,
    required this.targetRatio,
    required this.accent,
    required this.ruleColor,
    required this.tickColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    canvas.drawLine(
      Offset(0, cy),
      Offset(size.width, cy),
      Paint()
        ..color = ruleColor
        ..strokeWidth = 1.4,
    );

    final curX = size.width * ratio;
    canvas.drawLine(
      Offset(0, cy),
      Offset(curX, cy),
      Paint()
        ..color = accent.withValues(alpha: 0.75)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );

    final tx = size.width * targetRatio.clamp(0.1, 0.95);
    canvas.drawLine(
      Offset(tx, 1),
      Offset(tx, size.height - 1),
      Paint()
        ..color = tickColor
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawCircle(Offset(curX, cy), 3.2, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(covariant _CaliperRulePainter old) =>
      old.ratio != ratio || old.accent != accent;
}

// ═════════════════════════════════════════════════════════════════════════════
// 12 · Wash [NEW] — Quiet Diagonal Tonal Wash + Baseline Pairing
// ═════════════════════════════════════════════════════════════════════════════
class _DiagonalWashCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _DiagonalWashCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.65);

    return _SurfaceCardShell(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          cs.surfaceContainer,
          Color.alphaBlend(tone.withValues(alpha: 0.11), cs.surfaceContainer),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Attendance',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: muted,
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '${pct.toStringAsFixed(1)}%',
                      style: GoogleFonts.robotoFlex(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1.0,
                        height: 1.0,
                        color: cs.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        snapshot.compactStatus,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: tone,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.chevron_right_rounded, size: 20, color: muted),
        ],
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 13 · Dots [NEW] — Quiet 10×2 Micro-Dot Percentage Matrix
// ═════════════════════════════════════════════════════════════════════════════
class _DotMatrixCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _DotMatrixCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.65);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 660;
        final dots = SizedBox(
          width: isWide ? 132 : 96,
          height: isWide ? 20 : 18,
          child: CustomPaint(
            painter: _DotMatrixPainter(
              ratio: (pct / 100).clamp(0.0, 1.0),
              targetRatio: snapshot.targetRatio,
              accent: tone,
              dimColor: cs.onSurface.withValues(alpha: 0.12),
              targetColor: cs.onSurface.withValues(alpha: 0.72),
            ),
          ),
        );

        return _SurfaceCardShell(
          onTap: onTap,
          child: isWide
              ? Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${pct.toStringAsFixed(1)}%',
                            style: GoogleFonts.robotoFlex(
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.8,
                              height: 1.0,
                              color: cs.onSurface,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Attendance · ${snapshot.compactStatus}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(fontSize: 12.5, color: muted),
                          ),
                        ],
                      ),
                    ),
                    dots,
                    const SizedBox(width: 16),
                    Icon(Icons.chevron_right_rounded, size: 20, color: muted),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Attendance',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.35,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        Text(
                          '${pct.toStringAsFixed(1)}%',
                          style: GoogleFonts.robotoFlex(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: tone,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(Icons.chevron_right_rounded, size: 20, color: muted),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            snapshot.compactStatus,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(fontSize: 12.5, color: muted),
                          ),
                        ),
                        const SizedBox(width: 12),
                        dots,
                      ],
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _DotMatrixPainter extends CustomPainter {
  final double ratio;
  final double targetRatio;
  final Color accent;
  final Color dimColor;
  final Color targetColor;

  const _DotMatrixPainter({
    required this.ratio,
    required this.targetRatio,
    required this.accent,
    required this.dimColor,
    required this.targetColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const cols = 10;
    const rows = 2;
    const total = cols * rows;
    final lit = (ratio * total).round().clamp(1, total);
    final targetIdx = (targetRatio * total).round().clamp(1, total - 1);

    final dx = size.width / (cols - 1);
    final dy = size.height * 0.55;
    final yOffset = (size.height - dy) / 2;

    for (var i = 0; i < total; i++) {
      final col = i ~/ rows;
      final row = i % rows;
      final cx = col * dx;
      final cy = yOffset + row * dy;
      final active = i < lit;
      final isTarget = i == targetIdx;

      canvas.drawCircle(
        Offset(cx, cy),
        isTarget ? 2.8 : 2.3,
        Paint()..color = active ? accent : dimColor,
      );
      if (isTarget) {
        canvas.drawCircle(
          Offset(cx, cy),
          4.2,
          Paint()
            ..color = targetColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotMatrixPainter old) =>
      old.ratio != ratio || old.accent != accent;
}

// ═════════════════════════════════════════════════════════════════════════════
// 14 · Folio [NEW] — Action-First Skip Budget Headline + Tonal Percentage Chip
// ═════════════════════════════════════════════════════════════════════════════
class _SkipFolioCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _SkipFolioCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final pct = snapshot.overallPercentage!;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.65);
    final hasCounts = snapshot.totalClasses > 0;

    return _SurfaceCardShell(
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasCounts
                      ? 'Attendance · ${snapshot.totalAttended}/${snapshot.totalClasses}'
                      : 'Attendance',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontSize: 12, color: muted),
                ),
                const SizedBox(height: 3),
                Text(
                  snapshot.budgetPhrase,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 18.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.45,
                    color: cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: tone.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Text(
              '${pct.toStringAsFixed(1)}%',
              style: GoogleFonts.robotoFlex(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                color: tone,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 6),
          Icon(Icons.chevron_right_rounded, size: 20, color: muted),
        ],
      ),
    );
  }
}


// ═════════════════════════════════════════════════════════════════════════════
// 15 · Ship [REVIVED FROM GIT] — Gyro/Tilt Liquid Wave + Dynamic Sailboat
// ═════════════════════════════════════════════════════════════════════════════
class _GyroShipCard extends StatefulWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final bool colorByPercentage;

  const _GyroShipCard({
    required this.snapshot,
    required this.onTap,
    this.colorByPercentage = true,
  });

  @override
  State<_GyroShipCard> createState() => _GyroShipCardState();
}

class _GyroShipCardState extends State<_GyroShipCard>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _waveController;

  StreamSubscription<AccelerometerEvent>? _accelSubscription;
  StreamSubscription<GyroscopeEvent>? _gyroSubscription;

  double _currentTilt = 0.0;
  double _tiltVelocity = 0.0;
  double _targetTilt = 0.0;
  double _sloshEnergy = 0.0;
  int _lastTickMicros = 0;
  double _elapsedSec = 0.0;
  bool _hasSensorInput = false;

  // Ship lifecycle state (restored from git commit 12645bb)
  double _shipX = 0.5;
  double _shipVelocity = 0.0;
  bool _shipVisible = false;
  double _shipOpacity = 0.0;
  double _shipCooldown = 0.0;
  double _shipBob = 0.0;
  static const double _tiltSpawnThreshold = 0.04;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..repeat();
    _waveController.addListener(_onFrame);
    _startSensors();
  }

  void _onFrame() {
    final now = DateTime.now().microsecondsSinceEpoch;
    if (_lastTickMicros != 0) {
      final dt = ((now - _lastTickMicros) / 1000000.0).clamp(0.001, 0.050);
      _stepPhysics(dt);
    }
    _lastTickMicros = now;
  }

  void _stepPhysics(double dt) {
    _elapsedSec += dt;

    // Gentle ocean swell on Desktop/Web/flat test environments without sensors.
    if (!_hasSensorInput && _elapsedSec > 0.25) {
      _targetTilt = math.sin(_elapsedSec * 0.85) * 0.065;
    }

    final displacement = _targetTilt - _currentTilt;
    final springAcc = displacement * 36.0;
    final dampingAcc = -_tiltVelocity * 5.2;
    _tiltVelocity += (springAcc + dampingAcc) * dt;
    _currentTilt += _tiltVelocity * dt;

    final motionIntensity =
        _tiltVelocity.abs() * 0.8 + displacement.abs() * 0.6;
    _sloshEnergy =
        (_sloshEnergy * math.exp(-3.2 * dt) + motionIntensity * 0.18).clamp(
          0.0,
          1.0,
        );

    if (_shipCooldown > 0) {
      _shipCooldown = (_shipCooldown - dt).clamp(0.0, 10.0);
    }

    if (!_shipVisible) {
      if (_currentTilt.abs() > _tiltSpawnThreshold && _shipCooldown <= 0) {
        _shipVisible = true;
        _shipOpacity = 0.0;
        _shipVelocity = 0.0;
        _shipBob = 0.0;
        _shipX = _currentTilt > 0 ? 1.08 : -0.08;
      }
    }

    if (_shipVisible) {
      if (_shipX > 0.0 && _shipX < 1.0) {
        _shipOpacity = (_shipOpacity + dt * 2.5).clamp(0.0, 1.0);
      }

      _shipBob += dt * 2.8;

      final shipGravity = -_currentTilt * 3.0;
      final shipDamping = -_shipVelocity * 1.4;
      _shipVelocity += (shipGravity + shipDamping) * dt;
      _shipX += _shipVelocity * dt;

      if (_shipX < -0.15 || _shipX > 1.15) {
        _shipVisible = false;
        _shipCooldown = 0.8;
        _shipX = 0.5;
        _shipVelocity = 0.0;
      } else if (_shipX <= 0.0 || _shipX >= 1.0) {
        _shipOpacity = (_shipOpacity - dt * 2.5).clamp(0.0, 1.0);
      }

      _shipX = _shipX.clamp(-0.18, 1.18);
    }
  }

  void _startSensors() {
    _accelSubscription?.cancel();
    _gyroSubscription?.cancel();

    final supportsMobileSensors =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (!supportsMobileSensors) return;

    try {
      _accelSubscription = accelerometerEventStream().listen(
        (event) {
          _hasSensorInput = true;
          final ax = event.x;
          final ay = event.y;
          final az = event.z;

          if (ay > 1.2) {
            final rawAngle = -math.atan2(ax, ay) * 0.40;
            _targetTilt = rawAngle.clamp(-0.18, 0.18);
          } else if (ay < -2.0) {
            _targetTilt = 0.0;
          } else {
            final rollAngle = -math.atan2(ax, az.abs() + 0.1) * 0.40;
            _targetTilt = rollAngle.clamp(-0.18, 0.18);
          }
        },
        onError: (_) {},
        cancelOnError: false,
      );
    } catch (_) {}

    try {
      _gyroSubscription = gyroscopeEventStream().listen(
        (event) {
          _hasSensorInput = true;
          final impulse = event.z * (0.32 * 0.40);
          if (impulse.abs() > 0.015) {
            _tiltVelocity = (_tiltVelocity + impulse).clamp(-2.0, 2.0);
            _sloshEnergy = (_sloshEnergy + impulse.abs() * 0.45).clamp(
              0.0,
              1.0,
            );
          }
        },
        onError: (_) {},
        cancelOnError: false,
      );
    } catch (_) {}
  }

  void _pauseSensors() {
    _accelSubscription?.pause();
    _gyroSubscription?.pause();
  }

  void _resumeSensors() {
    _accelSubscription?.resume();
    _gyroSubscription?.resume();
  }

  void _stopSensors() {
    _accelSubscription?.cancel();
    _accelSubscription = null;
    _gyroSubscription?.cancel();
    _gyroSubscription = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _pauseSensors();
    } else if (state == AppLifecycleState.resumed) {
      _resumeSensors();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopSensors();
    _waveController.removeListener(_onFrame);
    _waveController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final s = widget.snapshot;
    final isAvailable = s.hasPercentage;
    final tone = _statusTone(
      cs,
      s,
      colorByPercentage: widget.colorByPercentage,
    );
    final pct = isAvailable
        ? (s.overallPercentage! / 100).clamp(0.0, 1.0)
        : 0.22;
    final pctString = isAvailable
        ? s.overallPercentage!.toStringAsFixed(1)
        : '—';

    final String pillLabel;
    if (!s.hasSelectedUniversity) {
      pillLabel = 'SETUP';
    } else if (!s.isConnected) {
      pillLabel = 'PORTAL SYNC';
    } else if (s.lastFetched != null) {
      pillLabel = _formatOriginalDate(s.lastFetched!).toUpperCase();
    } else {
      pillLabel = 'PORTAL SYNC';
    }

    final String subtitle;
    if (!s.hasSelectedUniversity) {
      subtitle = 'Select university';
    } else if (!s.isConnected) {
      subtitle = 'Tap to link college portal';
    } else if (s.overallPercentage == null) {
      subtitle = 'Fetching latest data...';
    } else if (s.compactStatus.isNotEmpty) {
      subtitle = s.compactStatus;
    } else {
      subtitle = 'Live Portal Sync';
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          _tiltVelocity = (_tiltVelocity + 0.18).clamp(-2.0, 2.0);
          _sloshEnergy = (_sloshEnergy + 0.16).clamp(0.0, 1.0);
          widget.onTap();
        },
        borderRadius: BorderRadius.circular(24),
        child: Ink(
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(24),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AnimatedBuilder(
              animation: _waveController,
              builder: (context, _) {
                final waveProgress = _waveController.value;
                return Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _LiquidWavePainter(
                          color: tone,
                          progress: waveProgress,
                          fillPercent: pct,
                          isDark: isDark,
                          tiltAngle: _currentTilt,
                          sloshEnergy: _sloshEnergy,
                          shipX: _shipX,
                          shipVisible: _shipVisible,
                          shipOpacity: _shipOpacity,
                          shipVelocity: _shipVelocity,
                          shipBob: _shipBob,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerLowest.withValues(
                                    alpha: 0.85,
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      width: 8,
                                      height: 8,
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          Container(
                                            width: 8,
                                            height: 8,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: tone.withValues(
                                                alpha:
                                                    (0.3 +
                                                            0.5 *
                                                                math.sin(
                                                                  waveProgress *
                                                                      2 *
                                                                      math.pi,
                                                                ))
                                                        .clamp(0.1, 0.8),
                                              ),
                                            ),
                                          ),
                                          Container(
                                            width: 4.5,
                                            height: 4.5,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: tone,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    Text(
                                      pillLabel,
                                      style: GoogleFonts.robotoFlex(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.0,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerLowest.withValues(
                                    alpha: 0.88,
                                  ),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.arrow_forward_rounded,
                                  color: cs.onSurface,
                                  size: 16,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      s.isConnected
                                          ? 'Attendance'
                                          : 'Connect Portal',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.newsreader(
                                        fontSize: 26,
                                        fontWeight: FontWeight.w700,
                                        fontStyle: FontStyle.italic,
                                        letterSpacing: -0.5,
                                        height: 1.05,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.robotoFlex(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              if (isAvailable)
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          pctString,
                                          style: GoogleFonts.robotoFlex(
                                            fontSize: 40,
                                            fontWeight: FontWeight.w900,
                                            height: 0.92,
                                            letterSpacing: -1.6,
                                            color: cs.onSurface,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 3,
                                            left: 2,
                                          ),
                                          child: Text(
                                            '%',
                                            style: GoogleFonts.robotoFlex(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                              color: tone,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              else
                                Icon(
                                  Icons.sync_lock_rounded,
                                  color: cs.onSurfaceVariant,
                                  size: 26,
                                ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Container(
                            height: 9,
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerLowest.withValues(
                                alpha: 0.7,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final fillW = isAvailable
                                      ? constraints.maxWidth * pct
                                      : 0.0;
                                  return Align(
                                    alignment: Alignment.centerLeft,
                                    child: Container(
                                      width: fillW,
                                      height: double.infinity,
                                      decoration: BoxDecoration(
                                        color: tone,
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _LiquidWavePainter extends CustomPainter {
  const _LiquidWavePainter({
    required this.color,
    required this.progress,
    required this.fillPercent,
    required this.isDark,
    required this.tiltAngle,
    required this.sloshEnergy,
    required this.shipX,
    required this.shipVisible,
    required this.shipOpacity,
    required this.shipVelocity,
    required this.shipBob,
  });

  final Color color;
  final double progress;
  final double fillPercent;
  final bool isDark;
  final double tiltAngle;
  final double sloshEnergy;
  final double shipX;
  final bool shipVisible;
  final double shipOpacity;
  final double shipVelocity;
  final double shipBob;

  double _frontWaveY(
    double x,
    double w,
    double h,
    double baseHeight,
    double frontSlope,
    double waveAmplitude,
    double phase,
  ) {
    final dx = x - w / 2;
    final waveOffset = math.sin((x / w * 2 * math.pi) + phase) * waveAmplitude;
    return (h - baseHeight - dx * frontSlope + waveOffset).clamp(-20.0, h);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final clampedFill = fillPercent.clamp(0.0, 1.0);
    if (clampedFill <= 0.0) return;

    final baseHeight = h * clampedFill;
    final baseAmplitude = clampedFill >= 0.98
        ? 2.5
        : (clampedFill <= 0.04 ? 2.0 : 4.5);
    final waveAmplitude = baseAmplitude + (sloshEnergy * 5.5);
    final phase = progress * 2 * math.pi;

    final frontSlope = math.tan(tiltAngle);
    final backSlope = math.tan(tiltAngle * 0.82);

    // Back wave
    final backPath = Path()..moveTo(0, h);
    final yBack0 =
        (h -
                baseHeight -
                (-w / 2) * backSlope +
                math.sin(phase + 1.2) * waveAmplitude * 0.75)
            .clamp(-20.0, h);
    backPath.lineTo(0, yBack0);
    for (double x = 0; x <= w; x += 3) {
      final dx = x - w / 2;
      final waveOffset =
          math.sin((x / w * 2 * math.pi) + phase + 1.2) * waveAmplitude * 0.75;
      final y = (h - baseHeight - dx * backSlope + waveOffset).clamp(-20.0, h);
      backPath.lineTo(x, y);
    }
    backPath
      ..lineTo(w, h)
      ..close();

    canvas.drawPath(
      backPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: isDark ? 0.10 : 0.08),
            color.withValues(alpha: isDark ? 0.03 : 0.02),
          ],
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );

    // Front wave
    final frontPath = Path()..moveTo(0, h);
    final yFront0 =
        (h -
                baseHeight -
                (-w / 2) * frontSlope +
                math.sin(phase) * waveAmplitude)
            .clamp(-20.0, h);
    frontPath.lineTo(0, yFront0);
    for (double x = 0; x <= w; x += 3) {
      final dx = x - w / 2;
      final waveOffset =
          math.sin((x / w * 2 * math.pi) + phase) * waveAmplitude;
      final y = (h - baseHeight - dx * frontSlope + waveOffset).clamp(
        -20.0,
        h,
      );
      frontPath.lineTo(x, y);
    }
    frontPath
      ..lineTo(w, h)
      ..close();

    canvas.drawPath(
      frontPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: isDark ? 0.17 : 0.13),
            color.withValues(alpha: isDark ? 0.05 : 0.03),
          ],
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );

    // Surface shimmer
    final surfacePath = Path()..moveTo(0, yFront0);
    for (double x = 3; x <= w; x += 3) {
      final dx = x - w / 2;
      final waveOffset =
          math.sin((x / w * 2 * math.pi) + phase) * waveAmplitude;
      final y = (h - baseHeight - dx * frontSlope + waveOffset).clamp(
        -20.0,
        h,
      );
      surfacePath.lineTo(x, y);
    }
    canvas.drawPath(
      surfacePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            color.withValues(alpha: isDark ? 0.12 : 0.08),
            color.withValues(alpha: isDark ? 0.30 : 0.22),
            color.withValues(alpha: isDark ? 0.12 : 0.08),
          ],
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );

    // Sailboat (restored directly from commit 12645bb)
    if (shipVisible && shipOpacity > 0.01 && clampedFill > 0.08) {
      final sx = shipX * w;
      final clampedSxForWave = sx.clamp(0.0, w);
      final sy = _frontWaveY(
        clampedSxForWave,
        w,
        h,
        baseHeight,
        frontSlope,
        waveAmplitude,
        phase,
      );

      final sxL = (clampedSxForWave - 3.0).clamp(0.0, w);
      final sxR = (clampedSxForWave + 3.0).clamp(0.0, w);
      final yL = _frontWaveY(
        sxL,
        w,
        h,
        baseHeight,
        frontSlope,
        waveAmplitude,
        phase,
      );
      final yR = _frontWaveY(
        sxR,
        w,
        h,
        baseHeight,
        frontSlope,
        waveAmplitude,
        phase,
      );
      final waveSlopeAngle = math.atan2(yR - yL, sxR - sxL);
      final bobAngle = math.sin(shipBob) * 0.04;
      final slopeAngle = waveSlopeAngle + bobAngle;

      final s = (w * 0.032).clamp(5.0, 14.0);
      final alpha = shipOpacity;

      final speedFactor = shipVelocity.abs().clamp(0.0, 1.5);
      final windDir = shipVelocity > 0 ? -1.0 : 1.0;
      final billowAmount = windDir * (0.6 + speedFactor * 0.8);
      final sailFlutter = math.sin(shipBob * 3.2) * 0.12;

      canvas.save();
      canvas.translate(sx, sy);
      canvas.rotate(slopeAngle);

      final wakeDir = shipVelocity > 0 ? -1.0 : 1.0;
      final wakeIntensity = speedFactor.clamp(0.1, 1.0);
      for (int i = 1; i <= 4; i++) {
        final wakeDist = s * 0.9 * i * wakeDir;
        final wakeSpread = s * 0.22 * i;
        final wakeAlpha = (alpha * wakeIntensity * (0.35 - i * 0.07)).clamp(
          0.0,
          1.0,
        );
        final wakePaint = Paint()
          ..color = color.withValues(alpha: wakeAlpha * (isDark ? 0.45 : 0.35))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6;
        canvas.drawLine(
          Offset(wakeDist, 0),
          Offset(wakeDist + s * 0.35 * wakeDir, -wakeSpread),
          wakePaint,
        );
        canvas.drawLine(
          Offset(wakeDist, 0),
          Offset(wakeDist + s * 0.35 * wakeDir, wakeSpread),
          wakePaint,
        );
      }

      final hullPath = Path()
        ..moveTo(-s * 1.6, -s * 0.1)
        ..cubicTo(-s * 1.2, s * 1.1, s * 0.8, s * 1.1, s * 2.0, -s * 0.3)
        ..lineTo(s * 1.8, -s * 0.15)
        ..lineTo(-s * 1.6, -s * 0.1)
        ..close();

      canvas.drawPath(
        hullPath,
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.6 : 0.5))
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        hullPath,
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.8 : 0.65))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9
          ..strokeCap = StrokeCap.round,
      );

      final stripePath = Path()
        ..moveTo(-s * 1.3, s * 0.15)
        ..quadraticBezierTo(0, s * 0.55, s * 1.6, -s * 0.05);
      canvas.drawPath(
        stripePath,
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.3 : 0.2))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.5,
      );

      final cabinRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(-s * 0.4, -s * 0.35),
          width: s * 0.9,
          height: s * 0.45,
        ),
        Radius.circular(s * 0.1),
      );
      canvas.drawRRect(
        cabinRect,
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.4 : 0.3))
          ..style = PaintingStyle.fill,
      );
      canvas.drawRRect(
        cabinRect,
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.55 : 0.4))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.5,
      );

      canvas.drawLine(
        Offset(s * 0.3, -s * 0.15),
        Offset(s * 0.3, -s * 3.2),
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.65 : 0.55))
          ..strokeWidth = 1.2
          ..strokeCap = StrokeCap.round,
      );

      final mainBillow = billowAmount + sailFlutter;
      final mainSailPath = Path()
        ..moveTo(s * 0.3, -s * 3.0)
        ..quadraticBezierTo(
          s * (0.3 + 1.5 * mainBillow),
          -s * 1.8,
          s * 0.3,
          -s * 0.4,
        )
        ..close();
      canvas.drawPath(
        mainSailPath,
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.3 : 0.22))
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        mainSailPath,
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.5 : 0.38))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7,
      );

      final jibBillow = billowAmount * 0.7 + sailFlutter * 0.8;
      final jibPath = Path()
        ..moveTo(s * 0.3, -s * 2.6)
        ..quadraticBezierTo(
          s * (0.3 + 1.0 * jibBillow),
          -s * 1.5,
          s * 1.6,
          -s * 0.2,
        )
        ..lineTo(s * 0.3, -s * 0.3)
        ..close();
      canvas.drawPath(
        jibPath,
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.2 : 0.15))
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        jibPath,
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.4 : 0.3))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.5,
      );

      final flagFlutter = math.sin(progress * 4 * math.pi) * s * 0.15;
      final flagDir = windDir;
      final flagPath = Path()
        ..moveTo(s * 0.3, -s * 3.2)
        ..quadraticBezierTo(
          s * (0.3 + 0.5 * flagDir),
          -s * 3.1 + flagFlutter,
          s * (0.3 + 0.8 * flagDir),
          -s * 3.0,
        )
        ..lineTo(s * 0.3, -s * 2.85)
        ..close();
      canvas.drawPath(
        flagPath,
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.55 : 0.45))
          ..style = PaintingStyle.fill,
      );

      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _LiquidWavePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.fillPercent != fillPercent ||
        oldDelegate.tiltAngle != tiltAngle ||
        oldDelegate.sloshEnergy != sloshEnergy ||
        oldDelegate.shipX != shipX ||
        oldDelegate.shipVisible != shipVisible ||
        oldDelegate.shipOpacity != shipOpacity ||
        oldDelegate.shipVelocity != shipVelocity ||
        oldDelegate.shipBob != shipBob;
  }
}

/// Opens the Settings picker allowing users to preview and pick any of the 15
/// attendance card styles and toggle attendance percentage vs app theme colors.
Future<HomeAttendanceVariant?> showAttendanceCardStyleSheet(
  BuildContext context, {
  HomeAttendanceSnapshot? previewSnapshot,
}) {
  final effectiveSnapshot =
      previewSnapshot ??
      HomeAttendanceSnapshot(
        hasSelectedUniversity: true,
        isConnected: true,
        overallPercentage: 84.2,
        totalAttended: 155,
        totalClasses: 184,
        targetRatio: 0.75,
        lastFetched: DateTime.now(),
      );

  return showModalBottomSheet<HomeAttendanceVariant>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AttendanceCardStyleSheet(snapshot: effectiveSnapshot),
  );
}

class _AttendanceCardStyleSheet extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;

  const _AttendanceCardStyleSheet({required this.snapshot});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final maxH = MediaQuery.sizeOf(context).height * 0.86;

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 640, maxHeight: maxH),
        child: Material(
          color: cs.surfaceContainerLowest,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          clipBehavior: Clip.antiAlias,
          child: ValueListenableBuilder<HomeAttendanceVariant>(
            valueListenable: HomeAttendancePrefs.variantNotifier,
            builder: (context, selectedVariant, _) {
              return ValueListenableBuilder<bool>(
                valueListenable: HomeAttendancePrefs.colorByPercentageNotifier,
                builder: (context, colorByPct, _) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 10),
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: cs.outlineVariant.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 14, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Attendance card style',
                                    style: GoogleFonts.inter(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.4,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '15 styles · updates Home card live',
                                    style: GoogleFonts.inter(
                                      fontSize: 12.5,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.close_rounded),
                              color: cs.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                          itemCount: HomeAttendanceVariant.values.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 16),
                          itemBuilder: (context, index) {
                            final v = HomeAttendanceVariant.values[index];
                            final isSelected = v == selectedVariant;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 4,
                                    right: 4,
                                    bottom: 6,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${index + 1} · ${v.shortLabel} — ${v.styleDescription}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.inter(
                                            fontSize: 12.5,
                                            fontWeight: isSelected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: isSelected
                                                ? cs.primary
                                                : cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                      if (isSelected)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: cs.primaryContainer,
                                            borderRadius: BorderRadius.circular(
                                              99,
                                            ),
                                          ),
                                          child: Text(
                                            'Selected',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: cs.onPrimaryContainer,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(25),
                                    border: Border.all(
                                      color: isSelected
                                          ? cs.primary
                                          : Colors.transparent,
                                      width: 2,
                                    ),
                                  ),
                                  child: HomeAttendanceCardHost(
                                    variant: v,
                                    snapshot: snapshot,
                                    showSwitcher: false,
                                    colorByPercentage: colorByPct,
                                    onTap: () async {
                                      await HomeAttendancePrefs.setVariant(v);
                                      if (context.mounted) {
                                        Navigator.pop(context, v);
                                      }
                                    },
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
