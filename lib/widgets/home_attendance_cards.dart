import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform, ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/attendance_colors.dart';
import 'animated_attendance_percentage.dart';

/// Twenty Home Attendance Card variants selectable from Settings:
/// Kept (1-9): Swiss, Ink, Native, Arc, Mist, Ledger, Groove, Serif, Ticks.
/// Minimal (10-14): Ring, Caliper, Wash, Dots, Folio.
/// Motion (15-20): Ship, Dunes, Orbit, Aurora, Skies, Pond.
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
  gyroShip,
  gyroDunes,
  gyroOrbit,
  gyroAurora,
  gyroBalloon,
  gyroPond;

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
      case HomeAttendanceVariant.gyroDunes:
        return 'Dunes';
      case HomeAttendanceVariant.gyroOrbit:
        return 'Orbit';
      case HomeAttendanceVariant.gyroAurora:
        return 'Aurora';
      case HomeAttendanceVariant.gyroBalloon:
        return 'Skies';
      case HomeAttendanceVariant.gyroPond:
        return 'Pond';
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
      case HomeAttendanceVariant.gyroDunes:
        return 'Gyro desert dunes & drifting caravan';
      case HomeAttendanceVariant.gyroOrbit:
        return 'Parallax starfield & orbiting comet';
      case HomeAttendanceVariant.gyroAurora:
        return 'Swaying northern lights & fireflies';
      case HomeAttendanceVariant.gyroBalloon:
        return 'Floating clouds & hot air balloon';
      case HomeAttendanceVariant.gyroPond:
        return 'Rippling zen pond & swimming koi';
    }
  }

  String get storageKey => name;

  static HomeAttendanceVariant fromStorage(String? value) {
    for (final v in HomeAttendanceVariant.values) {
      if (v.name == value) return v;
    }
    return HomeAttendanceVariant.gyroShip;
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

  bool get isNotListed =>
      hasSelectedUniversity &&
      isConnected &&
      ((overallPercentage != null && overallPercentage! > 100.0) ||
          (totalClasses > 0 && totalAttended > totalClasses));

  bool get hasPercentage =>
      hasSelectedUniversity &&
      isConnected &&
      !isNotListed &&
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
      ValueNotifier<HomeAttendanceVariant>(HomeAttendanceVariant.gyroShip);
  static final ValueNotifier<bool> colorByPercentageNotifier =
      ValueNotifier<bool>(true);
  static HomeAttendanceSnapshot? cachedSnapshot;

  static bool _loaded = false;

  static Future<void> load({bool force = false}) async {
    unawaited(AttendanceIncreasePrefs.load(force: force));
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

  /// Resets in-memory and persisted home attendance preferences & snapshot.
  static Future<void> reset() async {
    variantNotifier.value = HomeAttendanceVariant.gyroShip;
    colorByPercentageNotifier.value = true;
    cachedSnapshot = null;
    _loaded = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(variantKey);
      await prefs.remove(colorByPctKey);
      await prefs.remove(cachedSnapshotKey);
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
}) => AttendanceColors.tierColor(
  cs,
  pct,
  targetRatio: targetRatio,
  colorByPercentage: colorByPercentage,
);

Color _homeCardSurface(ColorScheme cs) => AttendanceColors.cardSurface(cs);

BoxBorder? _homeCardBorder(ColorScheme cs) => AttendanceColors.isDark(cs)
    ? null
    : Border.all(
        color: AttendanceColors.cardBorderColor(cs, isClassic: false),
        width: 0.8,
      );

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

Widget _animatedHomePct(
  HomeAttendanceSnapshot snapshot, {
  required TextStyle style,
  TextStyle? decimalStyle,
  bool splitDecimal = false,
  bool showPercentSign = true,
  TextScaler? textScaler,
}) {
  final pct = snapshot.overallPercentage!;
  return AnimatedAttendancePercentage(
    value: pct,
    style: style,
    decimalStyle: decimalStyle,
    splitDecimal: splitDecimal,
    showPercentSign: showPercentSign,
    textScaler: textScaler,
  );
}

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
  final VoidCallback? onLongPress;
  final bool showSwitcher;
  final bool colorByPercentage;

  const HomeAttendanceCardHost({
    super.key,
    required this.variant,
    this.onVariantChanged,
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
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
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.tonalInk => _TonalInkCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.utopiaNative => _UtopiaNativeCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.thinArc => _ThinArcCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.verticalMist => _VerticalMistCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.cleanLedger => _CleanLedgerCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.splitGroove => _SplitGrooveCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.serifGlow => _SerifGlowCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.tickMeter => _TickMeterCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.miniRing => _MiniRingCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.caliperRule => _CaliperRuleCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.diagonalWash => _DiagonalWashCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.dotMatrix => _DotMatrixCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.skipFolio => _SkipFolioCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.gyroShip => _GyroShipCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.gyroDunes => _GyroDunesCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.gyroOrbit => _GyroOrbitCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.gyroAurora => _GyroAuroraCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.gyroBalloon => _GyroBalloonCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
            colorByPercentage: colorByPercentage,
          ),
          HomeAttendanceVariant.gyroPond => _GyroPondCard(
            snapshot: snapshot,
            onTap: onTap,
            onLongPress: onLongPress,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _UtopiaNativeCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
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
    } else if (snapshot.isNotListed) {
      subtitle = 'Attendance is not listed currently';
    } else if (snapshot.lastFetched != null) {
      subtitle = 'Synced ${_formatOriginalDate(snapshot.lastFetched!)}';
    } else {
      subtitle = 'Portal connected';
    }

    final showPct = snapshot.hasPercentage;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: _homeCardSurface(cs),
            borderRadius: BorderRadius.circular(20),
            border: _homeCardBorder(cs),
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
              if (showPct) ...[
                const SizedBox(width: 12),
                _animatedHomePct(
                  snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _EditorialSplitCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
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
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(20),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Ink(
                decoration: BoxDecoration(
                  color: _homeCardSurface(cs),
                  borderRadius: BorderRadius.circular(20),
                  border: _homeCardBorder(cs),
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
                                      _animatedHomePct(
                                        snapshot,
                                        splitDecimal: true,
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
                                        decimalStyle: GoogleFonts.robotoFlex(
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
                                    _animatedHomePct(
                                      snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _TonalInkCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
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
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            decoration: BoxDecoration(
              color: _homeCardSurface(cs),
              borderRadius: BorderRadius.circular(20),
              border: _homeCardBorder(cs),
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
                      _animatedHomePct(
                        snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _ThinArcCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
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
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: _homeCardSurface(cs),
            borderRadius: BorderRadius.circular(20),
            border: _homeCardBorder(cs),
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
                        child: _animatedHomePct(
                          snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _VerticalMistCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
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
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            decoration: BoxDecoration(
              color: _homeCardSurface(cs),
              borderRadius: BorderRadius.circular(20),
              border: _homeCardBorder(cs),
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
                            _animatedHomePct(
                              snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _CleanLedgerCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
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
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(20),
            child: Ink(
              decoration: BoxDecoration(
                color: _homeCardSurface(cs),
                borderRadius: BorderRadius.circular(20),
                border: _homeCardBorder(cs),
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
                  _animatedHomePct(
                    snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _SplitGrooveCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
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
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: _homeCardSurface(cs),
            borderRadius: BorderRadius.circular(20),
            border: _homeCardBorder(cs),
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
                  _animatedHomePct(
                    snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _SerifGlowCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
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
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(22),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Ink(
            decoration: BoxDecoration(
              color: _homeCardSurface(cs),
              borderRadius: BorderRadius.circular(22),
              border: _homeCardBorder(cs),
              gradient: RadialGradient(
                center: const Alignment(0.95, -0.8),
                radius: 1.4,
                colors: [
                  Color.alphaBlend(
                    tone.withValues(alpha: AttendanceColors.isDark(cs) ? 0.13 : 0.10),
                    _homeCardSurface(cs),
                  ),
                  _homeCardSurface(cs),
                ],
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Attendance',
                              maxLines: 1,
                              softWrap: false,
                              style: GoogleFonts.newsreader(
                                fontSize: 21,
                                fontWeight: FontWeight.w600,
                                fontStyle: FontStyle.italic,
                                letterSpacing: -0.35,
                                height: 1.15,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${snapshot.compactStatus} · $syncText',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * 0.40,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: _animatedHomePct(
                          snapshot,
                          style: GoogleFonts.robotoFlex(
                            fontSize: 25,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.8,
                            color: tone,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right_rounded, size: 20, color: muted),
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

// ═════════════════════════════════════════════════════════════════════════════
// 9 · Ticks [NEW] — Monochrome 24-Stick Vertical Meter (Braun / Nothing Clean)
// ═════════════════════════════════════════════════════════════════════════════
class _TickMeterCard extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _TickMeterCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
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
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(20),
            child: Ink(
              decoration: BoxDecoration(
                color: _homeCardSurface(cs),
                borderRadius: BorderRadius.circular(20),
                border: _homeCardBorder(cs),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              child: isWide
                  ? Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _animatedHomePct(
                                snapshot,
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
                            _animatedHomePct(
                              snapshot,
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
  final VoidCallback? onLongPress;
  final Gradient? gradient;
  final EdgeInsetsGeometry padding;
  final Widget child;

  const _SurfaceCardShell({
    required this.onTap,
    this.onLongPress,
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
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: gradient == null ? _homeCardSurface(cs) : null,
            gradient: gradient,
            borderRadius: BorderRadius.circular(20),
            border: _homeCardBorder(cs),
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _MiniRingCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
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
      onLongPress: onLongPress,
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
          _animatedHomePct(
            snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _CaliperRuleCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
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
      onLongPress: onLongPress,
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
                    _animatedHomePct(
                      snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _DiagonalWashCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.65);

    return _SurfaceCardShell(
      onTap: onTap,
      onLongPress: onLongPress,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          _homeCardSurface(cs),
          Color.alphaBlend(
            tone.withValues(alpha: AttendanceColors.isDark(cs) ? 0.11 : 0.09),
            _homeCardSurface(cs),
          ),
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
                    _animatedHomePct(
                      snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _DotMatrixCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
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
          onLongPress: onLongPress,
          child: isWide
              ? Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _animatedHomePct(
                            snapshot,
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
                        _animatedHomePct(
                          snapshot,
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
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _SkipFolioCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!snapshot.hasPercentage) {
      return _UtopiaNativeCard(
        snapshot: snapshot,
        onTap: onTap,
        onLongPress: onLongPress,
        colorByPercentage: colorByPercentage,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final tone = _statusTone(
      cs,
      snapshot,
      colorByPercentage: colorByPercentage,
    );
    final muted = cs.onSurfaceVariant.withValues(alpha: 0.65);
    final hasCounts = snapshot.totalClasses > 0;

    return _SurfaceCardShell(
      onTap: onTap,
      onLongPress: onLongPress,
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
            child: _animatedHomePct(
              snapshot,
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
// 15-20 · Shared Gyro Motion Mixin & Card Shell
// ═════════════════════════════════════════════════════════════════════════════
mixin _GyroMotionMixin<T extends StatefulWidget>
    on State<T>, SingleTickerProviderStateMixin<T>, WidgetsBindingObserver {
  late final AnimationController motionController;

  StreamSubscription<AccelerometerEvent>? _accelSubscription;
  StreamSubscription<GyroscopeEvent>? _gyroSubscription;
  ValueListenable<TickerModeData>? _tickerModeNotifier;
  Timer? _sensorRecoveryTimer;

  double currentTilt = 0.0;
  double tiltVelocity = 0.0;
  double targetTilt = 0.0;
  double sloshEnergy = 0.0;
  int _lastTickMicros = 0;
  double elapsedSec = 0.0;
  bool hasSensorInput = false;

  bool _isTickerEnabled = true;
  bool _isAppResumed = true;
  bool _hasAccelInput = false;
  bool _hasGyroInput = false;
  bool _accelMissing = false;
  bool _gyroMissing = false;
  int _sensorGeneration = 0;
  int _lastAccelEventMicros = 0;
  int _lastGyroEventMicros = 0;
  int _lastSensorRestartMicros = 0;
  int _consecutiveEmptyRestarts = 0;

  bool get _supportsMobileSensors =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool get _shouldListenToSensors =>
      mounted && _supportsMobileSensors && _isAppResumed && _isTickerEnabled;

  bool get _hasActiveSubscriptions =>
      _accelSubscription != null || _gyroSubscription != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _isAppResumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;

    motionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..repeat();
    motionController.addListener(_onMotionFrame);

    _updateTickerModeObserver(syncSensors: false);
    _syncSensors(forceRestart: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateTickerModeObserver();
  }

  @override
  void activate() {
    super.activate();
    _updateTickerModeObserver();
  }

  void _updateTickerModeObserver({bool syncSensors = true}) {
    final nextNotifier = TickerMode.getValuesNotifier(context);
    if (nextNotifier != _tickerModeNotifier) {
      _tickerModeNotifier?.removeListener(_onTickerModeChanged);
      _tickerModeNotifier = nextNotifier;
      nextNotifier.addListener(_onTickerModeChanged);
    }
    final enabled = nextNotifier.value.enabled;
    if (_isTickerEnabled != enabled) {
      _isTickerEnabled = enabled;
      if (syncSensors) {
        if (enabled) {
          _consecutiveEmptyRestarts = 0;
          _syncSensors(forceRestart: true);
        } else {
          _stopSensors();
        }
      }
    } else if (syncSensors && enabled && !_hasActiveSubscriptions) {
      _syncSensors();
    }
  }

  void _onTickerModeChanged() {
    final enabled = _tickerModeNotifier?.value.enabled ?? true;
    if (_isTickerEnabled == enabled) return;
    _isTickerEnabled = enabled;
    if (enabled) {
      _consecutiveEmptyRestarts = 0;
      _syncSensors(forceRestart: true);
    } else {
      _stopSensors();
    }
  }

  void _onMotionFrame() {
    final wallNow = DateTime.now().microsecondsSinceEpoch;
    final frameTickMicros =
        motionController.lastElapsedDuration?.inMicroseconds ?? wallNow;
    if (_lastTickMicros != 0) {
      final elapsedSinceLastTick = frameTickMicros - _lastTickMicros;
      if (elapsedSinceLastTick <= 0 || elapsedSinceLastTick > 250000) {
        // Returning from background or a covered route: reset frame delta cleanly.
        _lastTickMicros = frameTickMicros;
        return;
      }
      final dt = (elapsedSinceLastTick / 1000000.0).clamp(0.001, 0.050);
      elapsedSec += dt;

      if (!currentTilt.isFinite ||
          !tiltVelocity.isFinite ||
          !targetTilt.isFinite ||
          !sloshEnergy.isFinite) {
        currentTilt = 0.0;
        tiltVelocity = 0.0;
        targetTilt = 0.0;
        sloshEnergy = 0.0;
      }

      // Gentle ambient swell on Desktop/Web/flat test environments without sensors.
      if (!hasSensorInput && elapsedSec > 0.25) {
        targetTilt = math.sin(elapsedSec * 0.85) * 0.065;
      }

      final displacement = targetTilt - currentTilt;
      final springAcc = displacement * 36.0;
      final dampingAcc = -tiltVelocity * 5.2;
      tiltVelocity += (springAcc + dampingAcc) * dt;
      currentTilt += tiltVelocity * dt;

      final motionIntensity =
          tiltVelocity.abs() * 0.8 + displacement.abs() * 0.6;
      sloshEnergy =
          (sloshEnergy * math.exp(-3.2 * dt) + motionIntensity * 0.18).clamp(
            0.0,
            1.0,
          );

      onMotionTick(dt);

      // Watchdog: if hardware sensors previously delivered events and silently
      // stall while this card is active, re-subscribe cleanly.
      if (_shouldListenToSensors && _lastSensorRestartMicros != 0) {
        final sinceRestart = wallNow - _lastSensorRestartMicros;
        final accelStalled =
            !_accelMissing &&
            _hasAccelInput &&
            _accelSubscription != null &&
            (wallNow - _lastAccelEventMicros) > 3000000;
        final gyroStalled =
            !_gyroMissing &&
            _hasGyroInput &&
            _gyroSubscription != null &&
            (wallNow - _lastGyroEventMicros) > 3000000;
        if (sinceRestart > 4000000 &&
            (accelStalled || gyroStalled) &&
            _consecutiveEmptyRestarts < 5 &&
            !(_sensorRecoveryTimer?.isActive ?? false)) {
          _consecutiveEmptyRestarts++;
          unawaited(_restartSensors());
        }
      }
    }
    _lastTickMicros = frameTickMicros;
  }

  /// Subclasses step secondary animations (sailboat, caravan, comet, balloon, koi).
  void onMotionTick(double dt) {}

  /// Adds tactile tilt/energy impulse when the user taps the card.
  void triggerTapImpulse() {
    tiltVelocity = (tiltVelocity + 0.18).clamp(-2.0, 2.0);
    sloshEnergy = (sloshEnergy + 0.16).clamp(0.0, 1.0);
    onTapImpulse();
  }

  void onTapImpulse() {}

  void _syncSensors({bool forceRestart = false}) {
    if (!_shouldListenToSensors) {
      _stopSensors();
      return;
    }
    if (forceRestart || !_hasActiveSubscriptions) {
      unawaited(_restartSensors());
    }
  }

  Future<void> _restartSensors() async {
    final generation = ++_sensorGeneration;
    _sensorRecoveryTimer?.cancel();
    _sensorRecoveryTimer = null;
    await _cancelSubscriptions();
    if (!mounted || generation != _sensorGeneration || !_shouldListenToSensors) {
      return;
    }
    _lastSensorRestartMicros = DateTime.now().microsecondsSinceEpoch;
    _subscribeSensors(generation);
  }

  void _stopSensors() {
    ++_sensorGeneration;
    _sensorRecoveryTimer?.cancel();
    _sensorRecoveryTimer = null;
    unawaited(_cancelSubscriptions());
  }

  Future<void> _cancelSubscriptions() async {
    final accel = _accelSubscription;
    final gyro = _gyroSubscription;
    _accelSubscription = null;
    _gyroSubscription = null;
    if (accel == null && gyro == null) return;
    await Future.wait<void>([
      if (accel != null) accel.cancel().catchError((_) {}),
      if (gyro != null) gyro.cancel().catchError((_) {}),
    ]);
  }

  void _scheduleSensorRecovery() {
    if (!mounted || !_shouldListenToSensors) return;
    if (_sensorRecoveryTimer?.isActive ?? false) return;
    if (_consecutiveEmptyRestarts >= 5) return;
    _consecutiveEmptyRestarts++;
    final delayMs = 600 * _consecutiveEmptyRestarts;
    _sensorRecoveryTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted || !_shouldListenToSensors) return;
      unawaited(_restartSensors());
    });
  }

  void _subscribeSensors(int generation) {
    if (!mounted || generation != _sensorGeneration || !_shouldListenToSensors) {
      return;
    }

    if (!_accelMissing) {
      try {
        _accelSubscription = accelerometerEventStream().listen(
          (event) {
            if (!mounted || generation != _sensorGeneration) return;
            final ax = event.x;
            final ay = event.y;
            final az = event.z;
            if (!ax.isFinite || !ay.isFinite || !az.isFinite) return;

            hasSensorInput = true;
            _hasAccelInput = true;
            _lastAccelEventMicros = DateTime.now().microsecondsSinceEpoch;
            _consecutiveEmptyRestarts = 0;

            if (ay > 1.2) {
              final rawAngle = -math.atan2(ax, ay) * 0.40;
              targetTilt = rawAngle.clamp(-0.18, 0.18);
            } else if (ay < -2.0) {
              targetTilt = 0.0;
            } else {
              final rollAngle = -math.atan2(ax, az.abs() + 0.1) * 0.40;
              targetTilt = rollAngle.clamp(-0.18, 0.18);
            }
          },
          onError: (Object error) {
            if (!mounted || generation != _sensorGeneration) return;
            if (error is PlatformException && error.code == 'NO_SENSOR') {
              _accelMissing = true;
              unawaited(_accelSubscription?.cancel());
              _accelSubscription = null;
              return;
            }
            _scheduleSensorRecovery();
          },
          onDone: () {
            if (!mounted || generation != _sensorGeneration) return;
            _accelSubscription = null;
            if (!_accelMissing) {
              _scheduleSensorRecovery();
            }
          },
          cancelOnError: false,
        );
      } catch (_) {}
    }

    if (!_gyroMissing) {
      try {
        _gyroSubscription = gyroscopeEventStream().listen(
          (event) {
            if (!mounted || generation != _sensorGeneration) return;
            if (!event.z.isFinite) return;

            hasSensorInput = true;
            _hasGyroInput = true;
            _lastGyroEventMicros = DateTime.now().microsecondsSinceEpoch;
            _consecutiveEmptyRestarts = 0;

            final impulse = event.z * (0.32 * 0.40);
            if (impulse.abs() > 0.015) {
              tiltVelocity = (tiltVelocity + impulse).clamp(-2.0, 2.0);
              sloshEnergy = (sloshEnergy + impulse.abs() * 0.45).clamp(0.0, 1.0);
            }
          },
          onError: (Object error) {
            if (!mounted || generation != _sensorGeneration) return;
            if (error is PlatformException && error.code == 'NO_SENSOR') {
              _gyroMissing = true;
              unawaited(_gyroSubscription?.cancel());
              _gyroSubscription = null;
              return;
            }
            _scheduleSensorRecovery();
          },
          onDone: () {
            if (!mounted || generation != _sensorGeneration) return;
            _gyroSubscription = null;
            if (!_gyroMissing) {
              _scheduleSensorRecovery();
            }
          },
          cancelOnError: false,
        );
      } catch (_) {}
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_isAppResumed == resumed && (!resumed || _hasActiveSubscriptions)) {
      return;
    }
    _isAppResumed = resumed;
    if (resumed) {
      _consecutiveEmptyRestarts = 0;
      _syncSensors(forceRestart: true);
    } else {
      // Cancel rather than calling StreamSubscription.pause(): Flutter emits
      // inactive -> hidden -> paused -> hidden -> inactive -> resumed, which
      // leaks pause reference counts and leaves native sensors stuck.
      _stopSensors();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tickerModeNotifier?.removeListener(_onTickerModeChanged);
    _tickerModeNotifier = null;
    _stopSensors();
    motionController.removeListener(_onMotionFrame);
    motionController.dispose();
    super.dispose();
  }
}

class _MotionAttendanceCardShell extends StatelessWidget {
  final HomeAttendanceSnapshot snapshot;
  final bool colorByPercentage;
  final Animation<double> animation;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final CustomPainter Function(
    double progress,
    Color tone,
    double fillPct,
    bool isDark,
  )
  painterBuilder;

  const _MotionAttendanceCardShell({
    required this.snapshot,
    required this.colorByPercentage,
    required this.animation,
    required this.onTap,
    this.onLongPress,
    required this.painterBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final s = snapshot;
    final isAvailable = s.hasPercentage;
    final tone = _statusTone(
      cs,
      s,
      colorByPercentage: colorByPercentage,
    );
    final pct = isAvailable
        ? (s.overallPercentage! / 100).clamp(0.0, 1.0)
        : 0.22;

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
    } else if (s.isNotListed) {
      subtitle = 'Attendance is not listed currently';
    } else if (s.overallPercentage == null) {
      subtitle = 'Fetching latest data...';
    } else if (s.compactStatus.isNotEmpty) {
      subtitle = s.compactStatus;
    } else {
      subtitle = 'Live Portal Sync';
    }

    return Material(
      color: _homeCardSurface(cs),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: AttendanceColors.isDark(cs)
            ? BorderSide.none
            : BorderSide(
                color: AttendanceColors.cardBorderColor(cs, isClassic: false),
                width: 0.8,
              ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(24),
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, _) {
            final progress = animation.value;
            return Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: painterBuilder(progress, tone, pct, isDark),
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
                                                              progress *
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
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _animatedHomePct(
                                      s,
                                      showPercentSign: false,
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
                                    borderRadius: BorderRadius.circular(999),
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
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 15 · Ship [REVIVED FROM GIT] — Gyro/Tilt Liquid Wave + Dynamic Sailboat
// ═════════════════════════════════════════════════════════════════════════════
class _GyroShipCard extends StatefulWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _GyroShipCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  State<_GyroShipCard> createState() => _GyroShipCardState();
}

class _GyroShipCardState extends State<_GyroShipCard>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, _GyroMotionMixin {
  // Ship lifecycle state (restored from git commit 12645bb)
  double _shipX = 0.5;
  double _shipVelocity = 0.0;
  bool _shipVisible = false;
  double _shipOpacity = 0.0;
  double _shipCooldown = 0.0;
  double _shipBob = 0.0;
  static const double _tiltSpawnThreshold = 0.04;

  @override
  void onMotionTick(double dt) {
    if (_shipCooldown > 0) {
      _shipCooldown = (_shipCooldown - dt).clamp(0.0, 10.0);
    }

    if (!_shipVisible) {
      if (currentTilt.abs() > _tiltSpawnThreshold && _shipCooldown <= 0) {
        _shipVisible = true;
        _shipOpacity = 0.0;
        _shipVelocity = 0.0;
        _shipBob = 0.0;
        _shipX = currentTilt > 0 ? 1.08 : -0.08;
      }
    }

    if (_shipVisible) {
      if (_shipX > 0.0 && _shipX < 1.0) {
        _shipOpacity = (_shipOpacity + dt * 2.5).clamp(0.0, 1.0);
      }

      _shipBob += dt * 2.8;

      final shipGravity = -currentTilt * 3.0;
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

  @override
  Widget build(BuildContext context) {
    return _MotionAttendanceCardShell(
      snapshot: widget.snapshot,
      colorByPercentage: widget.colorByPercentage,
      animation: motionController,
      onTap: () {
        triggerTapImpulse();
        widget.onTap();
      },
      onLongPress: widget.onLongPress,
      painterBuilder: (progress, tone, fillPct, isDark) => _LiquidWavePainter(
        color: tone,
        progress: progress,
        fillPercent: fillPct,
        isDark: isDark,
        tiltAngle: currentTilt,
        sloshEnergy: sloshEnergy,
        shipX: _shipX,
        shipVisible: _shipVisible,
        shipOpacity: _shipOpacity,
        shipVelocity: _shipVelocity,
        shipBob: _shipBob,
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

  static const double _edgePad = 4.0;

  double _waveY(
    double x,
    double w,
    double h,
    double baseHeight,
    double slope,
    double waveAmplitude,
    double phase,
  ) {
    final dx = x - w / 2;
    final waveOffset = math.sin((x / w * 2 * math.pi) + phase) * waveAmplitude;
    return (h - baseHeight - dx * slope + waveOffset).clamp(
      -24.0,
      h + _edgePad,
    );
  }

  void _traceWaveCrest(
    Path path,
    double w,
    double h,
    double baseHeight,
    double slope,
    double waveAmplitude,
    double phase, {
    required bool moveToStart,
  }) {
    const step = 3.0;
    const startX = -_edgePad;
    final endX = w + _edgePad;
    final yStart = _waveY(startX, w, h, baseHeight, slope, waveAmplitude, phase);
    if (moveToStart) {
      path.moveTo(startX, yStart);
    } else {
      path.lineTo(startX, yStart);
    }
    for (double x = startX + step; x < endX; x += step) {
      path.lineTo(x, _waveY(x, w, h, baseHeight, slope, waveAmplitude, phase));
    }
    path.lineTo(endX, _waveY(endX, w, h, baseHeight, slope, waveAmplitude, phase));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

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

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    // Back wave (overshoots horizontal & bottom edges so clip is seamless)
    final backPath = Path()..moveTo(-_edgePad, h + _edgePad);
    _traceWaveCrest(
      backPath,
      w,
      h,
      baseHeight,
      backSlope,
      waveAmplitude * 0.75,
      phase + 1.2,
      moveToStart: false,
    );
    backPath
      ..lineTo(w + _edgePad, h + _edgePad)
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
    final frontPath = Path()..moveTo(-_edgePad, h + _edgePad);
    _traceWaveCrest(
      frontPath,
      w,
      h,
      baseHeight,
      frontSlope,
      waveAmplitude,
      phase,
      moveToStart: false,
    );
    frontPath
      ..lineTo(w + _edgePad, h + _edgePad)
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
    final surfacePath = Path();
    _traceWaveCrest(
      surfacePath,
      w,
      h,
      baseHeight,
      frontSlope,
      waveAmplitude,
      phase,
      moveToStart: true,
    );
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
      final sy = _waveY(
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
      final yL = _waveY(
        sxL,
        w,
        h,
        baseHeight,
        frontSlope,
        waveAmplitude,
        phase,
      );
      final yR = _waveY(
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

    canvas.restore();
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

// ═════════════════════════════════════════════════════════════════════════════
// 16 · Dunes — Gyro Desert Dunes, Blowing Sand & Drifting Caravan
// ═════════════════════════════════════════════════════════════════════════════
class _GyroDunesCard extends StatefulWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _GyroDunesCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  State<_GyroDunesCard> createState() => _GyroDunesCardState();
}

class _GyroDunesCardState extends State<_GyroDunesCard>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, _GyroMotionMixin {
  double _caravanX = 0.12;
  double _caravanDir = 1.0;
  double _caravanStride = 0.0;
  double _sandDrift = 0.0;
  double _dunePhase = 0.0;

  @override
  void onMotionTick(double dt) {
    final windBoost = 1.0 + sloshEnergy * 2.0;
    _sandDrift += dt * 0.26 * windBoost;
    // Monotonic dune shift prevents any loop-wrap shape jump
    _dunePhase += dt * (0.14 + sloshEnergy * 0.25);

    // Caravan marches steadily forward; tilt modulates pace without reversing
    final slopeBoost = (-currentTilt * _caravanDir * 0.14).clamp(-0.022, 0.032);
    final speed = (0.052 + slopeBoost) * _caravanDir;
    _caravanX += speed * dt;
    _caravanStride += dt * (4.2 + speed.abs() * 18.0);

    if (_caravanX > 1.14) {
      _caravanDir = -1.0;
      _caravanX = 1.13;
    } else if (_caravanX < -0.14) {
      _caravanDir = 1.0;
      _caravanX = -0.13;
    }
  }

  @override
  Widget build(BuildContext context) {
    return _MotionAttendanceCardShell(
      snapshot: widget.snapshot,
      colorByPercentage: widget.colorByPercentage,
      animation: motionController,
      onTap: () {
        triggerTapImpulse();
        widget.onTap();
      },
      onLongPress: widget.onLongPress,
      painterBuilder: (progress, tone, fillPct, isDark) => _DunesPainter(
        color: tone,
        progress: progress,
        fillPercent: fillPct,
        isDark: isDark,
        tiltAngle: currentTilt,
        sloshEnergy: sloshEnergy,
        caravanX: _caravanX,
        caravanDir: _caravanDir,
        caravanStride: _caravanStride,
        sandDrift: _sandDrift,
        dunePhase: _dunePhase,
      ),
    );
  }
}

class _DunesPainter extends CustomPainter {
  const _DunesPainter({
    required this.color,
    required this.progress,
    required this.fillPercent,
    required this.isDark,
    required this.tiltAngle,
    required this.sloshEnergy,
    required this.caravanX,
    required this.caravanDir,
    required this.caravanStride,
    required this.sandDrift,
    required this.dunePhase,
  });

  final Color color;
  final double progress;
  final double fillPercent;
  final bool isDark;
  final double tiltAngle;
  final double sloshEnergy;
  final double caravanX;
  final double caravanDir;
  final double caravanStride;
  final double sandDrift;
  final double dunePhase;

  static const double _edgePad = 4.0;

  double _duneY(
    double x,
    double w,
    double h,
    double baseHeight,
    double slope,
    double phaseShift,
    double ampScale,
  ) {
    final normX = x / w;
    final dx = x - w / 2;
    // Asymmetric rolling dune profile with smooth continuous phase
    final primary = math.sin(normX * math.pi * 2.1 + phaseShift) * 7.5 * ampScale;
    final secondary =
        math.cos(normX * math.pi * 4.2 + phaseShift * 1.35) * 2.2 * ampScale;
    return (h - baseHeight - dx * slope + primary + secondary).clamp(
      -24.0,
      h + _edgePad,
    );
  }

  void _paintDuneLayer(
    Canvas canvas,
    double w,
    double h,
    double baseHeight,
    double slope,
    double phaseShift,
    double ampScale,
    List<Color> gradientColors,
  ) {
    const step = 3.0;
    const startX = -_edgePad;
    final endX = w + _edgePad;
    final path = Path()..moveTo(startX, h + _edgePad);
    for (double x = startX; x < endX; x += step) {
      path.lineTo(x, _duneY(x, w, h, baseHeight, slope, phaseShift, ampScale));
    }
    path
      ..lineTo(
        endX,
        _duneY(endX, w, h, baseHeight, slope, phaseShift, ampScale),
      )
      ..lineTo(endX, h + _edgePad)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: gradientColors,
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );
  }

  void _drawCamel(
    Canvas canvas,
    Offset pos,
    double slopeAngle,
    double s,
    double dir,
    double stride,
    double alpha,
  ) {
    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(slopeAngle);
    canvas.scale(dir, 1.0);

    final bodyPaint = Paint()
      ..color = color.withValues(alpha: alpha * (isDark ? 0.58 : 0.48))
      ..style = PaintingStyle.fill;
    final legPaint = Paint()
      ..color = color.withValues(alpha: alpha * (isDark ? 0.55 : 0.45))
      ..style = PaintingStyle.stroke
      ..strokeWidth = (s * 0.14).clamp(0.8, 1.6)
      ..strokeCap = StrokeCap.round;

    final bob = math.sin(stride * 2.0).abs() * s * 0.08;
    // Animated legs
    final legSwing = math.sin(stride) * s * 0.35;
    canvas.drawLine(
      Offset(-s * 0.65, -s * 0.6 - bob),
      Offset(-s * 0.65 - legSwing, 0),
      legPaint,
    );
    canvas.drawLine(
      Offset(-s * 0.40, -s * 0.6 - bob),
      Offset(-s * 0.40 + legSwing, 0),
      legPaint,
    );
    canvas.drawLine(
      Offset(s * 0.45, -s * 0.6 - bob),
      Offset(s * 0.45 - legSwing, 0),
      legPaint,
    );
    canvas.drawLine(
      Offset(s * 0.70, -s * 0.6 - bob),
      Offset(s * 0.70 + legSwing, 0),
      legPaint,
    );

    // Body + hump + curved neck & head
    final silhouette = Path()
      ..moveTo(-s * 0.9, -s * 0.55 - bob)
      ..quadraticBezierTo(
        -s * 0.4,
        -s * 1.45 - bob,
        s * 0.05,
        -s * 1.40 - bob,
      )
      ..quadraticBezierTo(s * 0.45, -s * 1.35 - bob, s * 0.75, -s * 0.85 - bob)
      ..quadraticBezierTo(s * 1.05, -s * 0.95 - bob, s * 1.15, -s * 1.35 - bob)
      ..quadraticBezierTo(s * 1.25, -s * 1.48 - bob, s * 1.45, -s * 1.38 - bob)
      ..lineTo(s * 1.42, -s * 1.20 - bob)
      ..quadraticBezierTo(s * 1.15, -s * 1.15 - bob, s * 0.95, -s * 0.65 - bob)
      ..quadraticBezierTo(s * 0.1, -s * 0.45 - bob, -s * 0.9, -s * 0.55 - bob)
      ..close();
    canvas.drawPath(silhouette, bodyPaint);
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final clampedFill = fillPercent.clamp(0.0, 1.0);
    if (clampedFill <= 0.0) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    // Celestial sun/moon orb with subtle gyro parallax
    final sunCenter = Offset(
      w * 0.76 - tiltAngle * w * 0.35,
      h * 0.28 + tiltAngle * h * 0.15,
    );
    final sunRadius = (h * 0.15).clamp(14.0, 26.0);
    canvas.drawCircle(
      sunCenter,
      sunRadius * 1.65,
      Paint()
        ..color = color.withValues(alpha: isDark ? 0.06 : 0.05)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );
    canvas.drawCircle(
      sunCenter,
      sunRadius * 0.62,
      Paint()..color = color.withValues(alpha: isDark ? 0.14 : 0.11),
    );

    final baseHeight = h * (0.24 + clampedFill * 0.58);
    final frontSlope = math.tan(tiltAngle * 0.92);
    final backSlope = math.tan(tiltAngle * 0.58);

    // Back dune
    _paintDuneLayer(
      canvas,
      w,
      h,
      baseHeight + 10.0,
      backSlope,
      0.8 + dunePhase * 0.65,
      0.85,
      [
        color.withValues(alpha: isDark ? 0.10 : 0.07),
        color.withValues(alpha: isDark ? 0.03 : 0.02),
      ],
    );

    // Front dune
    _paintDuneLayer(
      canvas,
      w,
      h,
      baseHeight,
      frontSlope,
      2.2 + dunePhase,
      1.0,
      [
        color.withValues(alpha: isDark ? 0.18 : 0.13),
        color.withValues(alpha: isDark ? 0.06 : 0.03),
      ],
    );

    // Crisp dune ridge shimmer
    final ridgePath = Path();
    const startX = -_edgePad;
    final endX = w + _edgePad;
    ridgePath.moveTo(
      startX,
      _duneY(startX, w, h, baseHeight, frontSlope, 2.2 + dunePhase, 1.0),
    );
    for (double x = startX + 3.0; x < endX; x += 3.0) {
      ridgePath.lineTo(
        x,
        _duneY(x, w, h, baseHeight, frontSlope, 2.2 + dunePhase, 1.0),
      );
    }
    ridgePath.lineTo(
      endX,
      _duneY(endX, w, h, baseHeight, frontSlope, 2.2 + dunePhase, 1.0),
    );
    canvas.drawPath(
      ridgePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = color.withValues(alpha: isDark ? 0.26 : 0.18),
    );

    // Wind-blown sand particles
    final sandPaint = Paint()
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 14; i++) {
      final seed = (i * 0.371) % 1.0;
      final px = ((seed + sandDrift * (0.7 + (i % 3) * 0.25)) % 1.0) * (w + 20) - 10;
      final py = h * (0.28 + ((i * 0.217) % 0.62)) - px * frontSlope * 0.18;
      final streakLen = 4.0 + (i % 4) * 2.5 + sloshEnergy * 7.0;
      sandPaint.color = color.withValues(
        alpha: (isDark ? 0.18 : 0.14) * (0.5 + 0.5 * math.sin(sandDrift * 4.0 + i)),
      );
      canvas.drawLine(
        Offset(px, py),
        Offset(px + streakLen, py - streakLen * frontSlope * 0.5),
        sandPaint,
      );
    }

    // Two-camel caravan walking along the front dune ridge
    final cx = caravanX * w;
    final edgeFade = (math.min(caravanX + 0.10, 1.10 - caravanX) / 0.18).clamp(
      0.0,
      1.0,
    );
    if (edgeFade > 0.02) {
      final s = (w * 0.022).clamp(4.5, 8.5);
      for (int idx = 0; idx < 2; idx++) {
        final offsetPx = idx == 0 ? 0.0 : -caravanDir * s * 3.1;
        final xPos = (cx + offsetPx).clamp(-_edgePad, w + _edgePad);
        final yPos = _duneY(
          xPos,
          w,
          h,
          baseHeight,
          frontSlope,
          2.2 + dunePhase,
          1.0,
        );
        final yL = _duneY(
          xPos - 3,
          w,
          h,
          baseHeight,
          frontSlope,
          2.2 + dunePhase,
          1.0,
        );
        final yR = _duneY(
          xPos + 3,
          w,
          h,
          baseHeight,
          frontSlope,
          2.2 + dunePhase,
          1.0,
        );
        final slopeAngle = math.atan2(yR - yL, 6.0);
        _drawCamel(
          canvas,
          Offset(xPos, yPos + 0.8),
          slopeAngle,
          idx == 0 ? s : s * 0.84,
          caravanDir,
          caravanStride + idx * 1.4,
          edgeFade,
        );
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DunesPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.fillPercent != fillPercent ||
        oldDelegate.tiltAngle != tiltAngle ||
        oldDelegate.sloshEnergy != sloshEnergy ||
        oldDelegate.caravanX != caravanX ||
        oldDelegate.caravanDir != caravanDir ||
        oldDelegate.caravanStride != caravanStride ||
        oldDelegate.sandDrift != sandDrift ||
        oldDelegate.dunePhase != dunePhase;
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 17 · Orbit — Gyro Parallax Starfield, Planetary Horizon & Orbiting Comet
// ═════════════════════════════════════════════════════════════════════════════
class _GyroOrbitCard extends StatefulWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _GyroOrbitCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  State<_GyroOrbitCard> createState() => _GyroOrbitCardState();
}

class _GyroOrbitCardState extends State<_GyroOrbitCard>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, _GyroMotionMixin {
  double _orbitPhase = 0.0;
  double _cometBoost = 0.0;

  @override
  void onMotionTick(double dt) {
    _cometBoost = (_cometBoost * math.exp(-2.2 * dt)).clamp(0.0, 2.0);
    final angularSpeed = 0.42 + sloshEnergy * 0.85 + _cometBoost * 0.9;
    _orbitPhase = (_orbitPhase + dt * angularSpeed) % (2 * math.pi);
  }

  @override
  void onTapImpulse() {
    _cometBoost = (_cometBoost + 1.2).clamp(0.0, 2.0);
  }

  @override
  Widget build(BuildContext context) {
    return _MotionAttendanceCardShell(
      snapshot: widget.snapshot,
      colorByPercentage: widget.colorByPercentage,
      animation: motionController,
      onTap: () {
        triggerTapImpulse();
        widget.onTap();
      },
      onLongPress: widget.onLongPress,
      painterBuilder: (progress, tone, fillPct, isDark) => _OrbitPainter(
        color: tone,
        progress: progress,
        fillPercent: fillPct,
        isDark: isDark,
        tiltAngle: currentTilt,
        sloshEnergy: sloshEnergy,
        orbitPhase: _orbitPhase,
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  const _OrbitPainter({
    required this.color,
    required this.progress,
    required this.fillPercent,
    required this.isDark,
    required this.tiltAngle,
    required this.sloshEnergy,
    required this.orbitPhase,
  });

  final Color color;
  final double progress;
  final double fillPercent;
  final bool isDark;
  final double tiltAngle;
  final double sloshEnergy;
  final double orbitPhase;

  static const double _edgePad = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final clampedFill = fillPercent.clamp(0.0, 1.0);
    if (clampedFill <= 0.0) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    // 1. Multi-depth parallax starfield
    final starPaint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < 22; i++) {
      final depth = 0.35 + (i % 3) * 0.45;
      final baseX = ((i * 0.381966) % 1.0) * w;
      final baseY = ((i * 0.618033) % 0.85) * h;
      final sx = (baseX - tiltAngle * w * 0.25 * depth).clamp(0.0, w);
      final sy = (baseY + tiltAngle * h * 0.14 * depth).clamp(0.0, h);
      final twinkle = 0.35 + 0.65 * math.sin(progress * 2 * math.pi + i * 1.1).abs();
      final r = (0.7 + (i % 3) * 0.45);
      starPaint.color = color.withValues(
        alpha: twinkle * (isDark ? 0.36 : 0.26),
      );
      canvas.drawCircle(Offset(sx, sy), r, starPaint);
    }

    // 2. Curved planetary horizon rising from bottom proportional to attendance %
    final planetPeakY = h * (1.0 - (0.18 + clampedFill * 0.56));
    final tiltShiftX = -tiltAngle * w * 0.45;
    final planetPath = Path()..moveTo(-_edgePad, h + _edgePad);
    const step = 3.0;
    for (double x = -_edgePad; x < w + _edgePad; x += step) {
      final norm = ((x - w * 0.5 - tiltShiftX) / (w * 0.72));
      final curveY = planetPeakY + norm * norm * (h * 0.32);
      planetPath.lineTo(x, curveY.clamp(-24.0, h + _edgePad));
    }
    final endNorm = ((w + _edgePad - w * 0.5 - tiltShiftX) / (w * 0.72));
    planetPath
      ..lineTo(
        w + _edgePad,
        (planetPeakY + endNorm * endNorm * (h * 0.32)).clamp(-24.0, h + _edgePad),
      )
      ..lineTo(w + _edgePad, h + _edgePad)
      ..close();

    canvas.drawPath(
      planetPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: isDark ? 0.19 : 0.14),
            color.withValues(alpha: isDark ? 0.04 : 0.02),
          ],
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );

    // Atmospheric horizon rim
    final rimPath = Path();
    for (double x = -_edgePad; x <= w + _edgePad; x += step) {
      final norm = ((x - w * 0.5 - tiltShiftX) / (w * 0.72));
      final y = (planetPeakY + norm * norm * (h * 0.32)).clamp(-24.0, h + _edgePad);
      if (x == -_edgePad) {
        rimPath.moveTo(x, y);
      } else {
        rimPath.lineTo(x, y);
      }
    }
    canvas.drawPath(
      rimPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = color.withValues(alpha: isDark ? 0.34 : 0.24),
    );

    // 3. Elliptical orbital track & glowing comet
    final orbitCenter = Offset(w * 0.64 + tiltShiftX * 0.4, h * 0.36);
    final rx = w * 0.34;
    final ry = h * 0.22;
    final orbitTilt = -0.22 + tiltAngle * 1.1;

    canvas.save();
    canvas.translate(orbitCenter.dx, orbitCenter.dy);
    canvas.rotate(orbitTilt);

    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = color.withValues(alpha: isDark ? 0.16 : 0.12),
    );

    // Comet particle tail (10 trailing segments)
    final tailSteps = 10;
    final tailSpan = 0.55 + sloshEnergy * 0.45;
    for (int i = tailSteps; i >= 1; i--) {
      final frac = i / tailSteps;
      final a = orbitPhase - frac * tailSpan;
      final px = math.cos(a) * rx;
      final py = math.sin(a) * ry;
      canvas.drawCircle(
        Offset(px, py),
        (1.0 - frac * 0.75) * 3.0,
        Paint()
          ..color = color.withValues(
            alpha: (1.0 - frac) * (isDark ? 0.38 : 0.28),
          ),
      );
    }

    // Comet core + soft halo
    final cometPos = Offset(
      math.cos(orbitPhase) * rx,
      math.sin(orbitPhase) * ry,
    );
    canvas.drawCircle(
      cometPos,
      7.0,
      Paint()
        ..color = color.withValues(alpha: isDark ? 0.22 : 0.16)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawCircle(
      cometPos,
      3.0,
      Paint()..color = color.withValues(alpha: isDark ? 0.85 : 0.75),
    );

    // Tiny opposite moonlet
    final moonPos = Offset(
      math.cos(orbitPhase + math.pi) * rx * 0.68,
      math.sin(orbitPhase + math.pi) * ry * 0.68,
    );
    canvas.drawCircle(
      moonPos,
      1.8,
      Paint()..color = color.withValues(alpha: isDark ? 0.45 : 0.35),
    );

    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _OrbitPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.fillPercent != fillPercent ||
        oldDelegate.tiltAngle != tiltAngle ||
        oldDelegate.sloshEnergy != sloshEnergy ||
        oldDelegate.orbitPhase != orbitPhase;
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 18 · Aurora — Continuous Shimmering Northern Lights Curtains & Fireflies
// ═════════════════════════════════════════════════════════════════════════════
class _GyroAuroraCard extends StatefulWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _GyroAuroraCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  State<_GyroAuroraCard> createState() => _GyroAuroraCardState();
}

class _GyroAuroraCardState extends State<_GyroAuroraCard>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, _GyroMotionMixin {
  double _auroraTime = 0.0;
  double _fireflyPhase = 0.0;

  @override
  void onMotionTick(double dt) {
    // Monotonic time guarantees an exact seamless infinite loop with zero snap
    _auroraTime += dt * (0.95 + sloshEnergy * 1.1);
    _fireflyPhase = (_fireflyPhase + dt * (0.28 + sloshEnergy * 0.35)) % 1.0;
  }

  @override
  Widget build(BuildContext context) {
    return _MotionAttendanceCardShell(
      snapshot: widget.snapshot,
      colorByPercentage: widget.colorByPercentage,
      animation: motionController,
      onTap: () {
        triggerTapImpulse();
        widget.onTap();
      },
      onLongPress: widget.onLongPress,
      painterBuilder: (progress, tone, fillPct, isDark) => _AuroraPainter(
        color: tone,
        progress: progress,
        fillPercent: fillPct,
        isDark: isDark,
        tiltAngle: currentTilt,
        sloshEnergy: sloshEnergy,
        auroraTime: _auroraTime,
        fireflyPhase: _fireflyPhase,
      ),
    );
  }
}

class _AuroraPainter extends CustomPainter {
  const _AuroraPainter({
    required this.color,
    required this.progress,
    required this.fillPercent,
    required this.isDark,
    required this.tiltAngle,
    required this.sloshEnergy,
    required this.auroraTime,
    required this.fireflyPhase,
  });

  final Color color;
  final double progress;
  final double fillPercent;
  final bool isDark;
  final double tiltAngle;
  final double sloshEnergy;
  final double auroraTime;
  final double fireflyPhase;

  static const double _edgePad = 4.0;

  Color _shiftHue(Color base, double deltaDeg) {
    final hsl = HSLColor.fromColor(base);
    return hsl.withHue((hsl.hue + deltaDeg) % 360.0).toColor();
  }

  void _drawAuroraCurtain(
    Canvas canvas,
    double w,
    double h,
    double baseRatio,
    double ribbonHeight,
    double phaseOffset,
    double freq,
    Color baseTint,
    Color upperTint,
    double alpha,
  ) {
    const step = 3.0;
    const startX = -_edgePad;
    final endX = w + _edgePad;
    final t = auroraTime + phaseOffset;
    final tiltLean = tiltAngle * w * 0.38;
    final swayAmp = 7.5 + sloshEnergy * 8.5;

    double evalBottomY(double x) {
      final normX = (x + tiltLean) / w;
      final wave =
          math.sin(normX * math.pi * freq + t * 0.85) * swayAmp +
          math.cos(normX * math.pi * (freq * 1.65) - t * 0.55) * (swayAmp * 0.42);
      return (h * baseRatio + wave - (x - w * 0.5) * math.tan(tiltAngle * 0.42))
          .clamp(-24.0, h + _edgePad);
    }

    double evalHeight(double x) {
      final normX = x / w;
      final env =
          0.58 +
          0.26 * math.sin(normX * math.pi * 2.2 + t * 0.72) +
          0.16 * math.cos(normX * math.pi * 3.7 - t * 0.48);
      return ribbonHeight * env.clamp(0.25, 1.15);
    }

    final path = Path();
    final bottomPoints = <Offset>[];
    final topPoints = <Offset>[];
    for (double x = startX; x < endX; x += step) {
      final yb = evalBottomY(x);
      final yt = (yb - evalHeight(x)).clamp(-24.0, h + _edgePad);
      bottomPoints.add(Offset(x, yb));
      topPoints.add(Offset(x, yt));
    }
    final ybEnd = evalBottomY(endX);
    bottomPoints.add(Offset(endX, ybEnd));
    topPoints.add(Offset(endX, (ybEnd - evalHeight(endX)).clamp(-24.0, h + _edgePad)));

    path.moveTo(bottomPoints.first.dx, bottomPoints.first.dy);
    for (final p in bottomPoints) {
      path.lineTo(p.dx, p.dy);
    }
    for (int i = topPoints.length - 1; i >= 0; i--) {
      path.lineTo(topPoints[i].dx, topPoints[i].dy);
    }
    path.close();

    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            baseTint.withValues(alpha: alpha),
            upperTint.withValues(alpha: alpha * 0.45),
            upperTint.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.48, 1.0],
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );

    // Bright lower curtain rim glow
    final rimPath = Path()..moveTo(bottomPoints.first.dx, bottomPoints.first.dy);
    for (int i = 1; i < bottomPoints.length; i++) {
      rimPath.lineTo(bottomPoints[i].dx, bottomPoints[i].dy);
    }
    canvas.drawPath(
      rimPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.0)
        ..color = baseTint.withValues(alpha: alpha * 1.15),
    );

    // Vertical aurora ray pillars shimmering horizontally across the curtain
    final rayPaint = Paint()
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    const rayCount = 16;
    for (int i = 0; i < rayCount; i++) {
      final frac = (i + 0.5) / rayCount;
      final rx = (frac * w + math.sin(t * 0.4 + i) * 6.0).clamp(0.0, w);
      final yb = evalBottomY(rx);
      final rh = evalHeight(rx) * (0.55 + 0.45 * math.sin(t * 1.2 + i * 1.7).abs());
      final yt = (yb - rh).clamp(-24.0, h);
      final rayAlpha =
          alpha * (0.35 + 0.65 * math.sin(t * 0.95 + i * 2.1).abs());
      rayPaint.shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [
          baseTint.withValues(alpha: rayAlpha),
          upperTint.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromPoints(Offset(rx, yb), Offset(rx, yt)));
      canvas.drawLine(Offset(rx, yb), Offset(rx, yt), rayPaint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final clampedFill = fillPercent.clamp(0.0, 1.0);
    if (clampedFill <= 0.0) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    final auroraAccent = _shiftHue(color, 42);
    final auroraViolet = _shiftHue(color, -45);

    // 1. Subtle twinkling arctic stars in the upper night sky
    final starPaint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < 14; i++) {
      final sx = ((i * 0.317) % 1.0) * w - tiltAngle * w * 0.14;
      final sy = ((i * 0.523) % 0.58) * h + tiltAngle * h * 0.08;
      final twinkle = 0.25 + 0.75 * math.sin(auroraTime * 1.4 + i * 1.9).abs();
      starPaint.color = color.withValues(
        alpha: twinkle * (isDark ? 0.32 : 0.22),
      );
      canvas.drawCircle(Offset(sx, sy), 0.8 + (i % 2) * 0.45, starPaint);
    }

    // 2. Three layered dual-hue aurora curtains scaled by attendance %
    final curtainHeight = h * (0.28 + clampedFill * 0.44);
    _drawAuroraCurtain(
      canvas,
      w,
      h,
      0.70,
      curtainHeight * 1.05,
      0.0,
      1.5,
      auroraAccent,
      auroraViolet,
      isDark ? 0.14 : 0.10,
    );
    _drawAuroraCurtain(
      canvas,
      w,
      h,
      0.78,
      curtainHeight * 0.90,
      2.2,
      2.0,
      color,
      auroraAccent,
      isDark ? 0.19 : 0.14,
    );
    _drawAuroraCurtain(
      canvas,
      w,
      h,
      0.85,
      curtainHeight * 0.72,
      4.1,
      1.25,
      auroraAccent,
      color,
      isDark ? 0.22 : 0.15,
    );

    // 3. Mountain ridge silhouette anchored seamlessly across [-edgePad, w + edgePad]
    final ridgePath = Path()..moveTo(-_edgePad, h + _edgePad);
    final ridgeBaseY = h * 0.88;
    const step = 3.0;
    double ridgeY(double x) {
      final n = x / w;
      final peak1 = math.exp(-math.pow((n - 0.20) * 5.0, 2)) * (h * 0.11);
      final peak2 = math.exp(-math.pow((n - 0.63) * 4.4, 2)) * (h * 0.14);
      final peak3 = math.exp(-math.pow((n - 0.88) * 5.8, 2)) * (h * 0.08);
      final crag = math.sin(n * math.pi * 12) * 1.6;
      return (ridgeBaseY - peak1 - peak2 - peak3 + crag - (x - w * 0.5) * tiltAngle * 0.14)
          .clamp(-24.0, h + _edgePad);
    }

    for (double x = -_edgePad; x < w + _edgePad; x += step) {
      ridgePath.lineTo(x, ridgeY(x));
    }
    ridgePath
      ..lineTo(w + _edgePad, ridgeY(w + _edgePad))
      ..lineTo(w + _edgePad, h + _edgePad)
      ..close();

    canvas.drawPath(
      ridgePath,
      Paint()..color = color.withValues(alpha: isDark ? 0.15 : 0.11),
    );

    // 4. Drifting fireflies rising softly with smooth fade-in and fade-out
    final fireflyPaint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < 12; i++) {
      final rise = (fireflyPhase + i * 0.173) % 1.0;
      final baseX = ((i * 0.293) % 0.92 + 0.04) * w;
      final sway = math.sin(rise * math.pi * 2 + i) * 10.0 - tiltAngle * w * 0.22;
      final fx = (baseX + sway).clamp(2.0, w - 2.0);
      final fy = h * (0.88 - rise * 0.72);
      final fade = math.sin(rise * math.pi);
      fireflyPaint.color = auroraAccent.withValues(
        alpha: fade * (isDark ? 0.45 : 0.34),
      );
      canvas.drawCircle(Offset(fx, fy), 1.3 + (i % 2) * 0.65, fireflyPaint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AuroraPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.fillPercent != fillPercent ||
        oldDelegate.tiltAngle != tiltAngle ||
        oldDelegate.sloshEnergy != sloshEnergy ||
        oldDelegate.auroraTime != auroraTime ||
        oldDelegate.fireflyPhase != fireflyPhase;
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 19 · Skies — Fluffy Layered Clouds, Gliding Birds & Hot Air Balloon
// ═════════════════════════════════════════════════════════════════════════════
class _GyroBalloonCard extends StatefulWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _GyroBalloonCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  State<_GyroBalloonCard> createState() => _GyroBalloonCardState();
}

class _GyroBalloonCardState extends State<_GyroBalloonCard>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, _GyroMotionMixin {
  double _balloonX = 0.72;
  double _balloonVx = 0.025;
  double _pendulumAngle = 0.0;
  double _pendulumVel = 0.0;
  double _skyTime = 0.0;

  @override
  void onMotionTick(double dt) {
    _skyTime += dt * (1.0 + sloshEnergy * 0.6);

    // Gentle breeze + gyro slope pushes balloon laterally
    final targetVx = 0.028 - currentTilt * 0.45;
    _balloonVx += (targetVx - _balloonVx) * (dt * 2.2);
    _balloonX += _balloonVx * dt;

    if (_balloonX > 1.14) {
      _balloonX = -0.14;
    } else if (_balloonX < -0.14) {
      _balloonX = 1.14;
    }

    // Damped pendulum sway from tilt & horizontal acceleration
    final targetPendulum = (-currentTilt * 1.15 + math.sin(_skyTime * 1.5) * 0.04)
        .clamp(-0.28, 0.28);
    final pAcc = (targetPendulum - _pendulumAngle) * 18.0 - _pendulumVel * 3.8;
    _pendulumVel += pAcc * dt;
    _pendulumAngle += _pendulumVel * dt;
  }

  @override
  Widget build(BuildContext context) {
    return _MotionAttendanceCardShell(
      snapshot: widget.snapshot,
      colorByPercentage: widget.colorByPercentage,
      animation: motionController,
      onTap: () {
        triggerTapImpulse();
        widget.onTap();
      },
      onLongPress: widget.onLongPress,
      painterBuilder: (progress, tone, fillPct, isDark) => _BalloonPainter(
        color: tone,
        progress: progress,
        fillPercent: fillPct,
        isDark: isDark,
        tiltAngle: currentTilt,
        sloshEnergy: sloshEnergy,
        balloonX: _balloonX,
        pendulumAngle: _pendulumAngle,
        skyTime: _skyTime,
      ),
    );
  }
}

class _BalloonPainter extends CustomPainter {
  const _BalloonPainter({
    required this.color,
    required this.progress,
    required this.fillPercent,
    required this.isDark,
    required this.tiltAngle,
    required this.sloshEnergy,
    required this.balloonX,
    required this.pendulumAngle,
    required this.skyTime,
  });

  final Color color;
  final double progress;
  final double fillPercent;
  final bool isDark;
  final double tiltAngle;
  final double sloshEnergy;
  final double balloonX;
  final double pendulumAngle;
  final double skyTime;

  static const double _edgePad = 4.0;

  double _smoothCloudY(
    double x,
    double w,
    double h,
    double baseHeight,
    double slope,
    double phase,
  ) {
    final nx = x / w;
    // Smooth rounded cosine domes (no sharp .abs() cusps)
    final dome1 = (0.5 + 0.5 * math.sin(nx * math.pi * 4.0 + phase)) * 11.0;
    final dome2 = (0.5 + 0.5 * math.cos(nx * math.pi * 7.0 - phase * 0.7)) * 5.0;
    return (h - baseHeight - (x - w * 0.5) * slope - dome1 - dome2).clamp(
      -24.0,
      h + _edgePad,
    );
  }

  void _paintCloudBank(
    Canvas canvas,
    double w,
    double h,
    double baseHeight,
    double slope,
    double phase,
    double topAlpha,
  ) {
    const step = 3.0;
    const startX = -_edgePad;
    final endX = w + _edgePad;
    final path = Path()..moveTo(startX, h + _edgePad);
    for (double x = startX; x < endX; x += step) {
      path.lineTo(x, _smoothCloudY(x, w, h, baseHeight, slope, phase));
    }
    path
      ..lineTo(endX, _smoothCloudY(endX, w, h, baseHeight, slope, phase))
      ..lineTo(endX, h + _edgePad)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: topAlpha),
            color.withValues(alpha: topAlpha * 0.25),
          ],
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );
  }

  void _drawFluffyCloud(Canvas canvas, Offset center, double scale, double alpha) {
    final p = Paint()..color = color.withValues(alpha: alpha);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: center,
          width: scale * 3.4,
          height: scale * 1.0,
        ),
        Radius.circular(scale * 0.5),
      ),
      p,
    );
    canvas.drawCircle(Offset(center.dx - scale * 0.65, center.dy - scale * 0.25), scale * 0.68, p);
    canvas.drawCircle(Offset(center.dx + scale * 0.15, center.dy - scale * 0.45), scale * 0.85, p);
    canvas.drawCircle(Offset(center.dx + scale * 0.90, center.dy - scale * 0.15), scale * 0.58, p);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final clampedFill = fillPercent.clamp(0.0, 1.0);
    if (clampedFill <= 0.0) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    // 1. Soft sun halo with gyro parallax
    final sunPos = Offset(
      w * 0.22 - tiltAngle * w * 0.28,
      h * 0.26 + tiltAngle * h * 0.12,
    );
    canvas.drawCircle(
      sunPos,
      (h * 0.18).clamp(16.0, 28.0),
      Paint()
        ..color = color.withValues(alpha: isDark ? 0.07 : 0.05)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );
    canvas.drawCircle(
      sunPos,
      (h * 0.08).clamp(8.0, 14.0),
      Paint()..color = color.withValues(alpha: isDark ? 0.12 : 0.09),
    );

    final baseHeight = h * (0.14 + clampedFill * 0.42);
    final slope = math.tan(tiltAngle * 0.65);

    // 2. Smooth puffy cloud horizons
    _paintCloudBank(
      canvas,
      w,
      h,
      baseHeight + 10.0,
      slope * 0.72,
      skyTime * 0.22,
      isDark ? 0.09 : 0.07,
    );
    _paintCloudBank(
      canvas,
      w,
      h,
      baseHeight,
      slope,
      -skyTime * 0.18 + 1.7,
      isDark ? 0.17 : 0.12,
    );

    // 3. Drifting fluffy cumulus clouds in the upper sky
    for (int i = 0; i < 2; i++) {
      final drift = (i * 0.55 + skyTime * (0.045 + i * 0.018)) % 1.32;
      final cx = (drift - 0.16) * w;
      final cy = h * (0.24 + i * 0.16) + tiltAngle * (12.0 + i * 5.0);
      _drawFluffyCloud(canvas, Offset(cx, cy), 9.0 + i * 2.5, isDark ? 0.10 : 0.08);
    }

    // 4. Two distant flapping birds
    final birdPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 2; i++) {
      final bx = (((0.28 + i * 0.14 + skyTime * 0.06) % 1.2) - 0.10) * w;
      final by = h * (0.30 + i * 0.07) + math.sin(skyTime * 2.0 + i) * 3.0;
      final wing = math.sin(skyTime * 5.5 + i * 1.4) * 3.0;
      birdPaint.color = color.withValues(alpha: isDark ? 0.30 : 0.22);
      final bird = Path()
        ..moveTo(bx - 5.0, by - wing)
        ..quadraticBezierTo(bx - 2.5, by - 2.5, bx, by)
        ..quadraticBezierTo(bx + 2.5, by - 2.5, bx + 5.0, by - wing);
      canvas.drawPath(bird, birdPaint);
    }

    // 5. Detailed 3D-paneled hot air balloon with pendulum sway & burner flame
    final bx = balloonX * w;
    final bobY = math.sin(skyTime * 1.7) * 4.5;
    final by = (h * (0.56 - clampedFill * 0.22) + bobY).clamp(h * 0.22, h * 0.64);
    final s = (w * 0.029).clamp(6.0, 11.5);
    final edgeAlpha = (math.min(balloonX + 0.12, 1.12 - balloonX) / 0.18).clamp(
      0.0,
      1.0,
    );

    if (edgeAlpha > 0.02) {
      canvas.save();
      canvas.translate(bx, by);
      canvas.rotate(pendulumAngle);

      final envelope = Path()
        ..moveTo(0, -s * 2.25)
        ..cubicTo(s * 1.48, -s * 2.25, s * 1.48, -s * 0.55, s * 0.42, s * 0.35)
        ..lineTo(-s * 0.42, s * 0.35)
        ..cubicTo(-s * 1.48, -s * 0.55, -s * 1.48, -s * 2.25, 0, -s * 2.25)
        ..close();

      canvas.drawPath(
        envelope,
        Paint()
          ..color = color.withValues(alpha: edgeAlpha * (isDark ? 0.30 : 0.22))
          ..style = PaintingStyle.fill,
      );

      // Center shaded gore for 3D depth
      final centerGore = Path()
        ..moveTo(0, -s * 2.25)
        ..cubicTo(s * 0.58, -s * 1.85, s * 0.58, -s * 0.55, s * 0.20, s * 0.35)
        ..lineTo(-s * 0.20, s * 0.35)
        ..cubicTo(-s * 0.58, -s * 0.55, -s * 0.58, -s * 1.85, 0, -s * 2.25)
        ..close();
      canvas.drawPath(
        centerGore,
        Paint()
          ..color = color.withValues(alpha: edgeAlpha * (isDark ? 0.22 : 0.16))
          ..style = PaintingStyle.fill,
      );

      canvas.drawPath(
        envelope,
        Paint()
          ..color = color.withValues(alpha: edgeAlpha * (isDark ? 0.70 : 0.56))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.95,
      );

      // Burner glow pulse
      final burnerPulse =
          0.45 + 0.55 * math.sin(skyTime * 8.0).abs() + sloshEnergy * 0.4;
      canvas.drawCircle(
        Offset(0, s * 0.46),
        s * 0.32,
        Paint()
          ..color = color.withValues(
            alpha: (edgeAlpha * 0.48 * burnerPulse).clamp(0.0, 0.85),
          )
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
      canvas.drawCircle(
        Offset(0, s * 0.46),
        s * 0.14,
        Paint()
          ..color = color.withValues(
            alpha: (edgeAlpha * 0.78 * burnerPulse).clamp(0.0, 0.95),
          ),
      );

      // Suspension ropes + basket
      final ropePaint = Paint()
        ..color = color.withValues(alpha: edgeAlpha * (isDark ? 0.58 : 0.46))
        ..strokeWidth = 0.7;
      canvas.drawLine(Offset(-s * 0.34, s * 0.35), Offset(-s * 0.26, s * 0.80), ropePaint);
      canvas.drawLine(Offset(s * 0.34, s * 0.35), Offset(s * 0.26, s * 0.80), ropePaint);

      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(0, s * 0.98),
            width: s * 0.64,
            height: s * 0.40,
          ),
          Radius.circular(s * 0.08),
        ),
        Paint()..color = color.withValues(alpha: edgeAlpha * (isDark ? 0.64 : 0.52)),
      );

      canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BalloonPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.fillPercent != fillPercent ||
        oldDelegate.tiltAngle != tiltAngle ||
        oldDelegate.sloshEnergy != sloshEnergy ||
        oldDelegate.balloonX != balloonX ||
        oldDelegate.pendulumAngle != pendulumAngle ||
        oldDelegate.skyTime != skyTime;
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 20 · Pond — Rippling Zen Pond, Spawning Pellets & Hunting Koi
// ═════════════════════════════════════════════════════════════════════════════
class _GyroPondCard extends StatefulWidget {
  final HomeAttendanceSnapshot snapshot;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool colorByPercentage;

  const _GyroPondCard({
    required this.snapshot,
    required this.onTap,
    this.onLongPress,
    this.colorByPercentage = true,
  });

  @override
  State<_GyroPondCard> createState() => _GyroPondCardState();
}

class _PondRipple {
  double x;
  double y;
  double age = 0.0;
  _PondRipple(this.x, this.y);
}

class _PondFood {
  double x;
  double y;
  double age = 0.0;
  _PondFood(this.x, this.y);
}

class _GyroPondCardState extends State<_GyroPondCard>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, _GyroMotionMixin {
  double _koiX = 0.30;
  double _koiY = 0.72;
  double _koiHeading = -0.25;
  double _swimWave = 0.0;
  double _gulpBoost = 0.0;
  double _spawnTimer = 0.8;
  int _spawnSeed = 1;

  final List<_PondRipple> _ripples = [];
  final List<_PondFood> _foods = [];

  double get _fillPct => widget.snapshot.hasPercentage
      ? (widget.snapshot.overallPercentage! / 100).clamp(0.0, 1.0)
      : 0.22;

  double get _waterTopNorm => 1.0 - (0.28 + _fillPct * 0.62);

  void _spawnFood({double? atX, double? atY}) {
    if (_foods.length >= 4) return;
    final minY = (_waterTopNorm + 0.11).clamp(0.28, 0.82);
    const maxY = 0.87;
    _spawnSeed = (_spawnSeed * 73 + 41) % 997;
    final fx = (atX ?? (0.16 + ((_spawnSeed % 100) / 100.0) * 0.68)).clamp(0.14, 0.86);
    _spawnSeed = (_spawnSeed * 53 + 19) % 997;
    final fy = (atY ?? (minY + ((_spawnSeed % 100) / 100.0) * (maxY - minY)))
        .clamp(minY, maxY);
    _foods.add(_PondFood(fx, fy));
    if (_ripples.length < 5) {
      _ripples.add(_PondRipple(fx, fy));
    }
  }

  @override
  void initState() {
    super.initState();
    _spawnFood(atX: 0.68, atY: 0.72);
    _spawnFood(atX: 0.45, atY: 0.78);
  }

  @override
  void onMotionTick(double dt) {
    final minY = (_waterTopNorm + 0.10).clamp(0.26, 0.82);
    const maxY = 0.88;

    // Gentle drift of floating food pellets with device tilt
    for (final f in _foods) {
      f.age += dt;
      f.x = (f.x - currentTilt * 0.09 * dt).clamp(0.12, 0.88);
      f.y = f.y.clamp(minY, maxY);
    }

    // Periodically spawn new food items so the koi keeps foraging
    _spawnTimer -= dt;
    if (_spawnTimer <= 0) {
      _spawnTimer = 2.1;
      if (_foods.length < 3) {
        _spawnFood();
      }
    }

    // Update active ripples (and keep centers inside the pond water)
    for (final r in _ripples) {
      r.age += dt * 0.68;
      r.y = r.y.clamp(minY, maxY);
    }
    _ripples.removeWhere((r) => r.age >= 1.0);

    // Koi steering AI: seek nearest food item, or cruise calmly
    _gulpBoost = (_gulpBoost * math.exp(-3.0 * dt)).clamp(0.0, 1.0);
    _PondFood? nearest;
    double bestDistSq = double.infinity;
    for (final f in _foods) {
      final dx = f.x - _koiX;
      final dy = f.y - _koiY;
      final d2 = dx * dx + dy * dy;
      if (d2 < bestDistSq) {
        bestDistSq = d2;
        nearest = f;
      }
    }

    double desiredHeading;
    if (nearest != null) {
      desiredHeading = math.atan2(nearest.y - _koiY, nearest.x - _koiX);
    } else {
      final wanderX = 0.50 + 0.28 * math.cos(elapsedSec * 0.45);
      final wanderY = (minY + maxY) * 0.5 + (maxY - minY) * 0.28 * math.sin(elapsedSec * 0.65);
      desiredHeading = math.atan2(wanderY - _koiY, wanderX - _koiX);
    }

    // Shortest-angle turn toward target
    var diff = desiredHeading - _koiHeading;
    while (diff > math.pi) {
      diff -= 2 * math.pi;
    }
    while (diff < -math.pi) {
      diff += 2 * math.pi;
    }
    final turnRate = nearest != null ? 4.2 : 2.2;
    _koiHeading += diff.clamp(-turnRate * dt, turnRate * dt);

    final baseSpeed = nearest != null ? 0.19 : 0.11;
    final speed = baseSpeed + sloshEnergy * 0.10 + _gulpBoost * 0.12;
    _koiX = (_koiX + math.cos(_koiHeading) * speed * dt).clamp(0.10, 0.90);
    _koiY = (_koiY + math.sin(_koiHeading) * speed * dt * 0.72).clamp(
      minY,
      maxY,
    );
    _swimWave += dt * (6.2 + speed * 26.0);

    // Eat food item when mouth reaches it
    if (nearest != null) {
      final dx = nearest.x - _koiX;
      final dy = nearest.y - _koiY;
      if (dx * dx + dy * dy < 0.0022) {
        _foods.remove(nearest);
        _gulpBoost = 0.85;
        if (_ripples.length < 6) {
          _ripples.add(_PondRipple(nearest.x, nearest.y));
        }
        _spawnTimer = math.min(_spawnTimer, 0.9);
      }
    }
  }

  @override
  void onTapImpulse() {
    _spawnSeed = (_spawnSeed * 37 + 13) % 997;
    final minY = (_waterTopNorm + 0.12).clamp(0.30, 0.82);
    final tx = 0.22 + ((_spawnSeed % 100) / 100.0) * 0.56;
    final ty = minY + (((_spawnSeed ~/ 7) % 100) / 100.0) * (0.85 - minY);
    _spawnFood(atX: tx, atY: ty);
  }

  @override
  Widget build(BuildContext context) {
    return _MotionAttendanceCardShell(
      snapshot: widget.snapshot,
      colorByPercentage: widget.colorByPercentage,
      animation: motionController,
      onTap: () {
        triggerTapImpulse();
        widget.onTap();
      },
      onLongPress: widget.onLongPress,
      painterBuilder: (progress, tone, fillPct, isDark) => _PondPainter(
        color: tone,
        progress: progress,
        fillPercent: fillPct,
        isDark: isDark,
        tiltAngle: currentTilt,
        sloshEnergy: sloshEnergy,
        koiX: _koiX,
        koiY: _koiY,
        koiHeading: _koiHeading,
        swimWave: _swimWave,
        gulpBoost: _gulpBoost,
        ripples: _ripples.map((r) => (r.x, r.y, r.age)).toList(growable: false),
        foods: _foods.map((f) => (f.x, f.y, f.age)).toList(growable: false),
      ),
    );
  }
}

class _PondPainter extends CustomPainter {
  const _PondPainter({
    required this.color,
    required this.progress,
    required this.fillPercent,
    required this.isDark,
    required this.tiltAngle,
    required this.sloshEnergy,
    required this.koiX,
    required this.koiY,
    required this.koiHeading,
    required this.swimWave,
    required this.gulpBoost,
    required this.ripples,
    required this.foods,
  });

  final Color color;
  final double progress;
  final double fillPercent;
  final bool isDark;
  final double tiltAngle;
  final double sloshEnergy;
  final double koiX;
  final double koiY;
  final double koiHeading;
  final double swimWave;
  final double gulpBoost;
  final List<(double x, double y, double age)> ripples;
  final List<(double x, double y, double age)> foods;

  static const double _edgePad = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final clampedFill = fillPercent.clamp(0.0, 1.0);
    if (clampedFill <= 0.0) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    // 1. Serene pond water wash extending seamlessly past all edges
    final waterTopY = h * (1.0 - (0.28 + clampedFill * 0.62));
    final slope = math.tan(tiltAngle * 0.7);
    const step = 3.0;
    final pondPath = Path()..moveTo(-_edgePad, h + _edgePad);
    final surfacePath = Path();
    for (double x = -_edgePad; x < w + _edgePad; x += step) {
      final wy = (waterTopY - (x - w * 0.5) * slope +
              math.sin((x / w) * 2 * math.pi + progress * 2 * math.pi) * 2.5)
          .clamp(-24.0, h + _edgePad);
      pondPath.lineTo(x, wy);
      if (x == -_edgePad) {
        surfacePath.moveTo(x, wy);
      } else {
        surfacePath.lineTo(x, wy);
      }
    }
    final endWy = (waterTopY - (w + _edgePad - w * 0.5) * slope +
            math.sin(((w + _edgePad) / w) * 2 * math.pi + progress * 2 * math.pi) * 2.5)
        .clamp(-24.0, h + _edgePad);
    pondPath
      ..lineTo(w + _edgePad, endWy)
      ..lineTo(w + _edgePad, h + _edgePad)
      ..close();
    surfacePath.lineTo(w + _edgePad, endWy);

    canvas.drawPath(
      pondPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: isDark ? 0.14 : 0.10),
            color.withValues(alpha: isDark ? 0.05 : 0.03),
          ],
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );

    canvas.drawPath(
      surfacePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = color.withValues(alpha: isDark ? 0.24 : 0.16),
    );

    // Clip ripples, food items, lily pads, and koi strictly inside the water body
    canvas.save();
    canvas.clipPath(pondPath);

    // 2. Expanding concentric water ripples (contained strictly inside water)
    final ripplePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;
    for (final (rx, ry, age) in ripples) {
      final center = Offset(rx * w, ry * h);
      final maxR = (w * 0.09).clamp(18.0, 32.0);
      final fade = (1.0 - age).clamp(0.0, 1.0);
      ripplePaint.color = color.withValues(
        alpha: fade * (isDark ? 0.28 : 0.20),
      );
      canvas.drawCircle(center, 3.0 + age * maxR, ripplePaint);
      if (age > 0.22) {
        ripplePaint.color = color.withValues(
          alpha: fade * (isDark ? 0.16 : 0.11),
        );
        canvas.drawCircle(center, 3.0 + (age - 0.22) * maxR, ripplePaint);
      }
    }

    // 3. Floating food pellets / crumbs spawned for the koi to eat
    for (final (fx, fy, age) in foods) {
      final appear = (age * 3.5).clamp(0.0, 1.0);
      final bob = math.sin(progress * 2 * math.pi + fx * 10) * 1.4;
      final pos = Offset(fx * w, fy * h + bob);
      canvas.drawCircle(
        pos,
        5.0 * appear,
        Paint()..color = color.withValues(alpha: appear * (isDark ? 0.18 : 0.14)),
      );
      canvas.drawCircle(
        pos,
        2.3 * appear,
        Paint()..color = color.withValues(alpha: appear * (isDark ? 0.78 : 0.65)),
      );
    }

    // 4. Two floating notched lily pads with gyro parallax
    void drawLilyPad(Offset center, double radius, double notchAngle) {
      final padPath = Path()
        ..moveTo(center.dx, center.dy)
        ..arcTo(
          Rect.fromCircle(center: center, radius: radius),
          notchAngle + 0.35,
          2 * math.pi - 0.7,
          false,
        )
        ..close();
      canvas.drawPath(
        padPath,
        Paint()..color = color.withValues(alpha: isDark ? 0.14 : 0.10),
      );
      canvas.drawPath(
        padPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.75
          ..color = color.withValues(alpha: isDark ? 0.26 : 0.18),
      );
    }

    drawLilyPad(
      Offset(w * 0.15 - tiltAngle * 14.0, (h * 0.78).clamp(waterTopY + 14.0, h - 10.0)),
      (w * 0.036).clamp(8.0, 13.0),
      0.5 + tiltAngle,
    );
    drawLilyPad(
      Offset(w * 0.85 - tiltAngle * 18.0, (h * 0.68).clamp(waterTopY + 14.0, h - 10.0)),
      (w * 0.028).clamp(6.5, 10.5),
      2.4 - tiltAngle,
    );

    // 5. Undulating segmented koi fish steering toward and eating spawned food
    final head = Offset(koiX * w, koiY * h);
    final s = (w * 0.025).clamp(5.5, 10.5) * (1.0 + gulpBoost * 0.12);

    canvas.save();
    canvas.translate(head.dx, head.dy);
    canvas.rotate(koiHeading);

    const segments = 7;
    final koiPaint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < segments; i++) {
      final frac = i / (segments - 1);
      final segX = -i * s * 0.46;
      final segY = math.sin(swimWave - i * 0.75) * s * (0.12 + frac * 0.38);
      final radius = s * (0.46 - frac * 0.30);
      koiPaint.color = color.withValues(
        alpha: (isDark ? 0.64 : 0.52) * (1.0 - frac * 0.30),
      );
      canvas.drawCircle(Offset(segX, segY), radius, koiPaint);

      if (i == 1) {
        final finPaint = Paint()
          ..color = color.withValues(alpha: isDark ? 0.38 : 0.28)
          ..style = PaintingStyle.fill;
        for (final side in const [-1.0, 1.0]) {
          final fin = Path()
            ..moveTo(segX, segY)
            ..quadraticBezierTo(
              segX - s * 0.25,
              segY + side * s * 0.95,
              segX - s * 0.75,
              segY + side * s * 0.55,
            )
            ..close();
          canvas.drawPath(fin, finPaint);
        }
      }
    }

    final tailX = -(segments - 1) * s * 0.46;
    final tailY = math.sin(swimWave - (segments - 1) * 0.75) * s * 0.50;
    final tailFlick = math.sin(swimWave - segments * 0.75) * s * 0.38;
    final tailPath = Path()
      ..moveTo(tailX, tailY)
      ..quadraticBezierTo(
        tailX - s * 0.55,
        tailY + tailFlick - s * 0.55,
        tailX - s * 0.95,
        tailY + tailFlick - s * 0.40,
      )
      ..lineTo(tailX - s * 0.50, tailY + tailFlick * 0.5)
      ..quadraticBezierTo(
        tailX - s * 0.55,
        tailY + tailFlick + s * 0.55,
        tailX - s * 0.95,
        tailY + tailFlick + s * 0.40,
      )
      ..close();
    canvas.drawPath(
      tailPath,
      Paint()..color = color.withValues(alpha: isDark ? 0.44 : 0.34),
    );

    canvas.restore();
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PondPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.fillPercent != fillPercent ||
        oldDelegate.tiltAngle != tiltAngle ||
        oldDelegate.sloshEnergy != sloshEnergy ||
        oldDelegate.koiX != koiX ||
        oldDelegate.koiY != koiY ||
        oldDelegate.koiHeading != koiHeading ||
        oldDelegate.swimWave != swimWave ||
        oldDelegate.gulpBoost != gulpBoost ||
        oldDelegate.ripples.length != ripples.length ||
        oldDelegate.foods.length != foods.length;
  }
}

/// Opens the Settings picker allowing users to preview and pick any of the 20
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
    final media = MediaQuery.of(context);
    final availableH = (media.size.height - media.padding.top).clamp(
      0.0,
      media.size.height,
    );
    final maxH = (media.size.height * 0.86).clamp(0.0, availableH);

    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1.0,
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
                                    '${HomeAttendanceVariant.values.length} styles · updates Home card live',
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
                          padding: EdgeInsets.fromLTRB(
                            20,
                            4,
                            20,
                            28 + MediaQuery.paddingOf(context).bottom,
                          ),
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
                                      HapticFeedback.selectionClick();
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
    ),
    );
  }
}
