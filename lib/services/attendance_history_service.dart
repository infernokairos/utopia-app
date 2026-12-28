import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/attendance_subject_utils.dart';

class SubjectDelta {
  final String subjectName;
  final double previousPercentage;
  final double currentPercentage;
  final double deltaPercentage;
  final int previousAttended;
  final int currentAttended;
  final int attendedDelta;
  final int previousHeld;
  final int currentHeld;
  final int heldDelta;

  const SubjectDelta({
    required this.subjectName,
    required this.previousPercentage,
    required this.currentPercentage,
    required this.deltaPercentage,
    required this.previousAttended,
    required this.currentAttended,
    required this.attendedDelta,
    required this.previousHeld,
    required this.currentHeld,
    required this.heldDelta,
  });

  bool get hasChanged =>
      deltaPercentage.abs() > 0.01 || attendedDelta != 0 || heldDelta != 0;
}

class TodaySubjectChange {
  final String subjectName;
  final int attendedDelta;
  final int heldDelta;
  final int missedDelta;
  final double deltaPercentage;
  final DateTime? lastIncreasedAt;
  final DateTime? lastChangedAt;

  const TodaySubjectChange({
    required this.subjectName,
    required this.attendedDelta,
    required this.heldDelta,
    required this.missedDelta,
    required this.deltaPercentage,
    this.lastIncreasedAt,
    this.lastChangedAt,
  });

  bool get hasChange =>
      attendedDelta != 0 || heldDelta != 0 || deltaPercentage.abs() >= 0.05;

  /// True when the subject gained attendance today without a net drop in percentage.
  bool get isIncreasedToday =>
      deltaPercentage > 0.005 || (attendedDelta > 0 && deltaPercentage >= -0.005);
}

class TodayOverviewSummary {
  final int attendedDelta;
  final int heldDelta;
  final int missedDelta;
  final double deltaPercentage;
  final Map<String, TodaySubjectChange> subjectChangesByKey;

  const TodayOverviewSummary({
    required this.attendedDelta,
    required this.heldDelta,
    required this.missedDelta,
    required this.deltaPercentage,
    required this.subjectChangesByKey,
  });

  static const empty = TodayOverviewSummary(
    attendedDelta: 0,
    heldDelta: 0,
    missedDelta: 0,
    deltaPercentage: 0.0,
    subjectChangesByKey: {},
  );

  bool get hasChange =>
      attendedDelta != 0 || heldDelta != 0 || deltaPercentage.abs() >= 0.05;
}

class AttendanceComparison {
  final bool hasPrevious;
  final DateTime? previousTimestamp;
  final DateTime currentTimestamp;
  final double previousOverall;
  final double currentOverall;
  final double overallDelta;
  final int previousHeld;
  final int currentHeld;
  final int heldDelta;
  final int previousAttended;
  final int currentAttended;
  final int attendedDelta;
  final List<SubjectDelta> subjectDeltas;

  const AttendanceComparison({
    required this.hasPrevious,
    this.previousTimestamp,
    required this.currentTimestamp,
    required this.previousOverall,
    required this.currentOverall,
    required this.overallDelta,
    required this.previousHeld,
    required this.currentHeld,
    required this.heldDelta,
    required this.previousAttended,
    required this.currentAttended,
    required this.attendedDelta,
    required this.subjectDeltas,
  });

  factory AttendanceComparison.noPrevious({
    required DateTime currentTimestamp,
    required double currentOverall,
    required int currentHeld,
    required int currentAttended,
  }) {
    return AttendanceComparison(
      hasPrevious: false,
      previousTimestamp: null,
      currentTimestamp: currentTimestamp,
      previousOverall: currentOverall,
      currentOverall: currentOverall,
      overallDelta: 0.0,
      previousHeld: currentHeld,
      currentHeld: currentHeld,
      heldDelta: 0,
      previousAttended: currentAttended,
      currentAttended: currentAttended,
      attendedDelta: 0,
      subjectDeltas: const [],
    );
  }
}

class DailyAttendancePoint {
  final String id;
  final DateTime timestamp;
  final String dateKey; // YYYY-MM-DD
  final double overallPercentage;
  final int totalClasses;
  final int totalAttended;
  final double deltaOverall;
  final int deltaAttended;
  final int deltaHeld;
  final List<Map<String, dynamic>> subjects;

  const DailyAttendancePoint({
    required this.id,
    required this.timestamp,
    required this.dateKey,
    required this.overallPercentage,
    required this.totalClasses,
    required this.totalAttended,
    required this.deltaOverall,
    required this.deltaAttended,
    required this.deltaHeld,
    required this.subjects,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp': timestamp.toIso8601String(),
        'dateKey': dateKey,
        'overallPercentage': overallPercentage,
        'totalClasses': totalClasses,
        'totalAttended': totalAttended,
        'deltaOverall': deltaOverall,
        'deltaAttended': deltaAttended,
        'deltaHeld': deltaHeld,
        'subjects': subjects,
      };

  factory DailyAttendancePoint.fromJson(Map<String, dynamic> json) {
    return DailyAttendancePoint(
      id: json['id'] as String? ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      timestamp:
          DateTime.tryParse(json['timestamp'] as String? ?? '') ?? DateTime.now(),
      dateKey: json['dateKey'] as String? ?? '',
      overallPercentage:
          (json['overallPercentage'] as num?)?.toDouble() ?? 0.0,
      totalClasses: (json['totalClasses'] as num?)?.toInt() ?? 0,
      totalAttended: (json['totalAttended'] as num?)?.toInt() ?? 0,
      deltaOverall: (json['deltaOverall'] as num?)?.toDouble() ?? 0.0,
      deltaAttended: (json['deltaAttended'] as num?)?.toInt() ?? 0,
      deltaHeld: (json['deltaHeld'] as num?)?.toInt() ?? 0,
      subjects: (json['subjects'] as List<dynamic>? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
    );
  }

  String get timeFormatted {
    final hour12 = timestamp.hour % 12 == 0 ? 12 : timestamp.hour % 12;
    final minStr = timestamp.minute.toString().padLeft(2, '0');
    final ampm = timestamp.hour >= 12 ? 'PM' : 'AM';
    return '$hour12:$minStr $ampm';
  }

  /// True when this checkpoint was seeded from a saved snapshot on an earlier day.
  bool get isPriorDayBaseline {
    if (dateKey.isEmpty) return false;
    final pointDate =
        "${timestamp.year}-${timestamp.month.toString().padLeft(2, '0')}-${timestamp.day.toString().padLeft(2, '0')}";
    return pointDate != dateKey;
  }

  String get dayTimeLabel {
    if (!isPriorDayBaseline) return timeFormatted;
    final ref = DateTime.tryParse(dateKey);
    if (ref != null) {
      final pointDay = DateTime(timestamp.year, timestamp.month, timestamp.day);
      final refDay = DateTime(ref.year, ref.month, ref.day);
      if (refDay.difference(pointDay).inDays == 1) {
        return 'Yesterday, $timeFormatted';
      }
    }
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
    return '${months[timestamp.month - 1]} ${timestamp.day}, $timeFormatted';
  }

  String get compactTimeLabel {
    if (!isPriorDayBaseline) return timeFormatted;
    final ref = DateTime.tryParse(dateKey);
    if (ref != null) {
      final pointDay = DateTime(timestamp.year, timestamp.month, timestamp.day);
      final refDay = DateTime(ref.year, ref.month, ref.day);
      if (refDay.difference(pointDay).inDays == 1) {
        return 'Yesterday';
      }
    }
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
    return '${months[timestamp.month - 1]} ${timestamp.day}';
  }
}

class AttendanceHistoryService {
  @visibleForTesting
  static DateTime Function() nowProvider = DateTime.now;

  static final Map<String, Future<void>> _rollQueues = {};

  static Future<T> _enqueue<T>(
    String roll,
    Future<T> Function() action,
  ) {
    final prev = _rollQueues[roll] ?? Future<void>.value();
    final completer = Completer<T>();
    final next = prev.catchError((_) {}).then((_) async {
      try {
        final result = await action();
        if (!completer.isCompleted) completer.complete(result);
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      }
    });
    _rollQueues[roll] = next.whenComplete(() {
      if (identical(_rollQueues[roll], next)) {
        _rollQueues.remove(roll);
      }
    });
    return completer.future;
  }

  static String _currKey(String roll) =>
      'attendance_history_curr_${roll.trim().toUpperCase()}';
  static String _prevKey(String roll) =>
      'attendance_history_prev_${roll.trim().toUpperCase()}';
  static String _dailyPointsKey(String roll) =>
      'daily_attendance_bubbles_${roll.trim().toUpperCase()}';
  static String _dailyDateKey(String roll) =>
      'daily_attendance_date_${roll.trim().toUpperCase()}';
  static String _carryoverKey(String roll) =>
      'daily_attendance_carryover_${roll.trim().toUpperCase()}';
  static String _carryoverConsumedDateKey(String roll) =>
      'daily_attendance_seeded_date_${roll.trim().toUpperCase()}';

  static String _dateKeyFor(DateTime dt) =>
      "${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}";

  static String _todayDateKey() => _dateKeyFor(nowProvider());

  /// Fetches today's saved bubble points.
  /// When rolling over to a new day, archives the prior day's last point as
  /// carryover before clearing the previous day's bubbles.
  static Future<List<DailyAttendancePoint>> getTodayDailyPoints(
      String rollNumber) async {
    final roll = rollNumber.trim().toUpperCase();
    if (roll.isEmpty) return const [];
    return _enqueue(roll, () => _getTodayDailyPointsUnlocked(roll));
  }

  static Future<List<DailyAttendancePoint>> _getTodayDailyPointsUnlocked(
      String roll) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storedDate = prefs.getString(_dailyDateKey(roll));
      final todayStr = _todayDateKey();

      // Archive prior day's final point before wiping stale bubbles.
      if (storedDate != todayStr) {
        final staleRaw = prefs.getString(_dailyPointsKey(roll));
        if (staleRaw != null && staleRaw.isNotEmpty) {
          try {
            final List<dynamic> decoded = jsonDecode(staleRaw);
            final stalePoints = decoded
                .map((item) =>
                    DailyAttendancePoint.fromJson(item as Map<String, dynamic>))
                .where((p) => p.overallPercentage > 0 || p.totalClasses > 0)
                .toList();
            if (stalePoints.isNotEmpty) {
              final lastStale = stalePoints.last;
              if (_dateKeyFor(lastStale.timestamp) != todayStr) {
                await prefs.setString(
                  _carryoverKey(roll),
                  jsonEncode(lastStale.toJson()),
                );
              }
            }
          } catch (_) {}
        }
        await prefs.remove(_dailyPointsKey(roll));
        await prefs.setString(_dailyDateKey(roll), todayStr);
        return const [];
      }

      final rawJson = prefs.getString(_dailyPointsKey(roll));
      if (rawJson == null || rawJson.isEmpty) return const [];

      final List<dynamic> decoded = jsonDecode(rawJson);
      return decoded
          .map((item) => DailyAttendancePoint.fromJson(
              item as Map<String, dynamic>))
          .where((p) => p.dateKey == todayStr)
          .toList();
    } catch (e) {
      debugPrint('AttendanceHistoryService: getTodayDailyPoints error: $e');
      return const [];
    }
  }

  static List<Map<String, dynamic>> _normalizeSubjects(
      List<dynamic> rawSubjects) {
    return rawSubjects
        .whereType<Map>()
        .map((raw) {
          final s = Map<String, dynamic>.from(raw);
          return <String, dynamic>{
            'subject': (s['subject'] ?? '').toString(),
            'totalClasses': (s['totalClasses'] as num?)?.toInt() ?? 0,
            'attendedClasses': (s['attendedClasses'] as num?)?.toInt() ?? 0,
            'percentage': (s['percentage'] as num?)?.toDouble() ?? 0.0,
          };
        })
        .toList();
  }

  static Map<String, dynamic>? _parseSnapshotCandidate(
    String? rawJson,
    String todayStr,
    DateTime todayStart, {
    bool isCacheWrapper = false,
  }) {
    if (rawJson == null || rawJson.isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;

      final String? tsStr;
      final Map<String, dynamic> payload;
      if (isCacheWrapper) {
        tsStr = decoded['cachedAt'] as String?;
        final rawData = decoded['data'];
        if (rawData is! Map) return null;
        payload = Map<String, dynamic>.from(rawData);
      } else {
        tsStr = decoded['timestamp'] as String?;
        payload = decoded;
      }

      final ts = tsStr != null ? DateTime.tryParse(tsStr) : null;
      if (ts == null) return null;
      if (!ts.isBefore(todayStart) || _dateKeyFor(ts) == todayStr) return null;

      final overall = (payload['overallPercentage'] as num?)?.toDouble() ?? 0.0;
      final totalClasses = (payload['totalClasses'] as num?)?.toInt() ?? 0;
      final totalAttended = (payload['totalAttended'] as num?)?.toInt() ?? 0;
      if (overall <= 0 && totalClasses <= 0) return null;

      return {
        'timestamp': ts,
        'overallPercentage': overall,
        'totalClasses': totalClasses,
        'totalAttended': totalAttended,
        'subjects': _normalizeSubjects(
          payload['subjects'] as List<dynamic>? ?? const [],
        ),
      };
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? _findPriorDaySnapshot(
    SharedPreferences prefs,
    String roll,
    String todayStr,
    DateTime now, {
    Map<String, dynamic>? explicitPriorSnapshot,
  }) {
    final todayStart = DateTime(now.year, now.month, now.day);
    final candidates = <Map<String, dynamic>>[];

    if (explicitPriorSnapshot != null) {
      final tsStr = explicitPriorSnapshot['timestamp'] as String?;
      final ts = tsStr != null ? DateTime.tryParse(tsStr) : null;
      final overall =
          (explicitPriorSnapshot['overallPercentage'] as num?)?.toDouble() ??
              0.0;
      final totalClasses =
          (explicitPriorSnapshot['totalClasses'] as num?)?.toInt() ?? 0;
      if (ts != null &&
          ts.isBefore(todayStart) &&
          _dateKeyFor(ts) != todayStr &&
          (overall > 0 || totalClasses > 0)) {
        candidates.add({
          'timestamp': ts,
          'overallPercentage': overall,
          'totalClasses': totalClasses,
          'totalAttended':
              (explicitPriorSnapshot['totalAttended'] as num?)?.toInt() ?? 0,
          'subjects': _normalizeSubjects(
            explicitPriorSnapshot['subjects'] as List<dynamic>? ?? const [],
          ),
        });
      }
    }

    for (final entry in <(String?, bool)>[
      (prefs.getString(_currKey(roll)), false),
      (prefs.getString(_prevKey(roll)), false),
      (prefs.getString(_carryoverKey(roll)), false),
      (prefs.getString('attendance_cache_local_$roll'), true),
    ]) {
      final parsed = _parseSnapshotCandidate(
        entry.$1,
        todayStr,
        todayStart,
        isCacheWrapper: entry.$2,
      );
      if (parsed != null) candidates.add(parsed);
    }

    if (candidates.isEmpty) return null;
    candidates.sort(
      (a, b) =>
          (b['timestamp'] as DateTime).compareTo(a['timestamp'] as DateTime),
    );
    return candidates.first;
  }

  static bool _isCompatibleSnapshot(
    Map<String, dynamic> prior,
    int curTotalClasses,
    List<Map<String, dynamic>> curSubjects,
  ) {
    final priorClasses = (prior['totalClasses'] as num?)?.toInt() ?? 0;
    if (curTotalClasses >= priorClasses) return true;
    final priorSubjects = (prior['subjects'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (priorSubjects.isEmpty || curSubjects.isEmpty) return true;

    final priorKeys = priorSubjects
        .map((s) => (s['subject'] ?? '').toString().trim().toLowerCase())
        .where((k) => k.isNotEmpty)
        .toSet();
    for (final s in curSubjects) {
      final key = (s['subject'] ?? '').toString().trim().toLowerCase();
      if (key.isNotEmpty && priorKeys.contains(key)) {
        return true;
      }
    }
    return false;
  }

  static bool _hasSnapshotChanged(
    Map<String, dynamic> prior,
    double curOverall,
    int curTotalClasses,
    int curTotalAttended,
    List<Map<String, dynamic>> curSubjects,
  ) {
    final priorOverall = (prior['overallPercentage'] as num?)?.toDouble() ?? 0.0;
    final priorClasses = (prior['totalClasses'] as num?)?.toInt() ?? 0;
    final priorAttended = (prior['totalAttended'] as num?)?.toInt() ?? 0;
    final priorSubjects = (prior['subjects'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return (curOverall - priorOverall).abs() >= 0.001 ||
        curTotalAttended != priorAttended ||
        curTotalClasses != priorClasses ||
        _subjectsChanged(priorSubjects, curSubjects);
  }

  /// Records a new timed bubble point for today when attendance changes (or baseline),
  /// or whenever [force] is true for manual checkpoints.
  static Future<DailyAttendancePoint?> recordDailyPoint(
    String rollNumber,
    Map<String, dynamic> data, {
    bool force = false,
  }) async {
    final roll = rollNumber.trim().toUpperCase();
    if (roll.isEmpty) return null;
    return _enqueue(
      roll,
      () => _recordDailyPointUnlocked(roll, data, force: force),
    );
  }

  static Future<DailyAttendancePoint?> _recordDailyPointUnlocked(
    String roll,
    Map<String, dynamic> data, {
    bool force = false,
    Map<String, dynamic>? explicitPriorSnapshot,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final todayStr = _todayDateKey();
      var existingPoints = await _getTodayDailyPointsUnlocked(roll);

      final now = nowProvider();
      final overall = (data['overallPercentage'] as num?)?.toDouble() ?? 0.0;
      final totalClasses = (data['totalClasses'] as num?)?.toInt() ?? 0;
      final totalAttended = (data['totalAttended'] as num?)?.toInt() ?? 0;

      if (overall <= 0 && totalClasses <= 0) return null;

      final subjectsList = _normalizeSubjects(
        data['subjects'] as List<dynamic>? ?? const [],
      );
      final consumedDate = prefs.getString(_carryoverConsumedDateKey(roll));

      // First sync of the day: seed baseline from prior saved attendance if
      // attendance already changed since the last saved snapshot (e.g. morning
      // classes added before the user opened the app in the afternoon).
      if (existingPoints.isEmpty) {
        if (consumedDate != todayStr) {
          final prior = _findPriorDaySnapshot(
            prefs,
            roll,
            todayStr,
            now,
            explicitPriorSnapshot: explicitPriorSnapshot,
          );
          if (prior != null &&
              _isCompatibleSnapshot(prior, totalClasses, subjectsList) &&
              _hasSnapshotChanged(
                prior,
                overall,
                totalClasses,
                totalAttended,
                subjectsList,
              )) {
            final priorTs = prior['timestamp'] as DateTime;
            final priorOverall =
                (prior['overallPercentage'] as num?)?.toDouble() ?? 0.0;
            final priorClasses = (prior['totalClasses'] as num?)?.toInt() ?? 0;
            final priorAttended =
                (prior['totalAttended'] as num?)?.toInt() ?? 0;
            final priorSubjects =
                (prior['subjects'] as List<dynamic>? ?? const [])
                    .cast<Map<String, dynamic>>();

            final baselinePoint = DailyAttendancePoint(
              id: 'baseline_${priorTs.millisecondsSinceEpoch}',
              timestamp: priorTs,
              dateKey: todayStr,
              overallPercentage: priorOverall,
              totalClasses: priorClasses,
              totalAttended: priorAttended,
              deltaOverall: 0.0,
              deltaAttended: 0,
              deltaHeld: 0,
              subjects: priorSubjects,
            );

            final currentPoint = DailyAttendancePoint(
              id: '${now.millisecondsSinceEpoch}',
              timestamp: now,
              dateKey: todayStr,
              overallPercentage: overall,
              totalClasses: totalClasses,
              totalAttended: totalAttended,
              deltaOverall: overall - priorOverall,
              deltaAttended: totalAttended - priorAttended,
              deltaHeld: totalClasses - priorClasses,
              subjects: subjectsList,
            );

            final seededList = [baselinePoint, currentPoint];
            await prefs.setString(
              _dailyPointsKey(roll),
              jsonEncode(seededList.map((p) => p.toJson()).toList()),
            );
            await prefs.setString(_dailyDateKey(roll), todayStr);
            await prefs.setString(_carryoverConsumedDateKey(roll), todayStr);
            return currentPoint;
          }
        }
        await prefs.setString(_carryoverConsumedDateKey(roll), todayStr);
      } else if (consumedDate != todayStr &&
          existingPoints.length == 1 &&
          existingPoints.first.deltaHeld == 0 &&
          existingPoints.first.deltaAttended == 0 &&
          !existingPoints.first.isPriorDayBaseline) {
        // Recover missing prior-day baseline if today's first point was stored
        // before baseline carryover existed.
        final first = existingPoints.first;
        final prior = _findPriorDaySnapshot(
          prefs,
          roll,
          todayStr,
          now,
          explicitPriorSnapshot: explicitPriorSnapshot,
        );
        if (prior != null &&
            _isCompatibleSnapshot(prior, first.totalClasses, first.subjects) &&
            _hasSnapshotChanged(
              prior,
              first.overallPercentage,
              first.totalClasses,
              first.totalAttended,
              first.subjects,
            )) {
          final priorTs = prior['timestamp'] as DateTime;
          final priorOverall =
              (prior['overallPercentage'] as num?)?.toDouble() ?? 0.0;
          final priorClasses = (prior['totalClasses'] as num?)?.toInt() ?? 0;
          final priorAttended = (prior['totalAttended'] as num?)?.toInt() ?? 0;
          final priorSubjects =
              (prior['subjects'] as List<dynamic>? ?? const [])
                  .cast<Map<String, dynamic>>();

          final baselinePoint = DailyAttendancePoint(
            id: 'baseline_${priorTs.millisecondsSinceEpoch}',
            timestamp: priorTs,
            dateKey: todayStr,
            overallPercentage: priorOverall,
            totalClasses: priorClasses,
            totalAttended: priorAttended,
            deltaOverall: 0.0,
            deltaAttended: 0,
            deltaHeld: 0,
            subjects: priorSubjects,
          );
          final recomputedFirst = DailyAttendancePoint(
            id: first.id,
            timestamp: first.timestamp,
            dateKey: first.dateKey,
            overallPercentage: first.overallPercentage,
            totalClasses: first.totalClasses,
            totalAttended: first.totalAttended,
            deltaOverall: first.overallPercentage - priorOverall,
            deltaAttended: first.totalAttended - priorAttended,
            deltaHeld: first.totalClasses - priorClasses,
            subjects: first.subjects,
          );
          existingPoints = [baselinePoint, recomputedFirst];
          await prefs.setString(
            _dailyPointsKey(roll),
            jsonEncode(existingPoints.map((p) => p.toJson()).toList()),
          );
        }
        await prefs.setString(_carryoverConsumedDateKey(roll), todayStr);
      }

      double deltaOverall = 0.0;
      int deltaAttended = 0;
      int deltaHeld = 0;

      if (existingPoints.isNotEmpty) {
        final lastPoint = existingPoints.last;
        deltaOverall = overall - lastPoint.overallPercentage;
        deltaAttended = totalAttended - lastPoint.totalAttended;
        deltaHeld = totalClasses - lastPoint.totalClasses;

        final unchanged = deltaOverall.abs() < 0.001 &&
            deltaAttended == 0 &&
            deltaHeld == 0 &&
            !_subjectsChanged(lastPoint.subjects, subjectsList);

        // Avoid cluttering the timeline on automatic syncs when nothing changed,
        // and guard manual double-taps within 5 seconds.
        if (unchanged &&
            (!force || now.difference(lastPoint.timestamp).inSeconds < 5)) {
          return lastPoint;
        }
      }

      final newPoint = DailyAttendancePoint(
        id: '${now.millisecondsSinceEpoch}',
        timestamp: now,
        dateKey: todayStr,
        overallPercentage: overall,
        totalClasses: totalClasses,
        totalAttended: totalAttended,
        deltaOverall: deltaOverall,
        deltaAttended: deltaAttended,
        deltaHeld: deltaHeld,
        subjects: subjectsList,
      );

      final updatedList = List<DailyAttendancePoint>.from(existingPoints)
        ..add(newPoint);

      await prefs.setString(
          _dailyPointsKey(roll),
          jsonEncode(updatedList.map((p) => p.toJson()).toList()));
      await prefs.setString(_dailyDateKey(roll), todayStr);

      return newPoint;
    } catch (e) {
      debugPrint('AttendanceHistoryService: recordDailyPoint error: $e');
      return null;
    }
  }

  static bool _subjectsChanged(
    List<Map<String, dynamic>> prev,
    List<Map<String, dynamic>> next,
  ) {
    if (prev.length != next.length) return true;
    final prevMap = <String, String>{};
    for (final s in prev) {
      final key = (s['subject'] ?? '').toString().trim().toLowerCase();
      final held = (s['totalClasses'] as num?)?.toInt() ?? 0;
      final att = (s['attendedClasses'] as num?)?.toInt() ?? 0;
      prevMap[key] = '$att/$held';
    }
    for (final s in next) {
      final key = (s['subject'] ?? '').toString().trim().toLowerCase();
      final held = (s['totalClasses'] as num?)?.toInt() ?? 0;
      final att = (s['attendedClasses'] as num?)?.toInt() ?? 0;
      if (prevMap[key] != '$att/$held') return true;
    }
    return false;
  }

  /// Deletes a single stored checkpoint by [pointId] for today.
  static Future<void> deleteDailyPoint(String rollNumber, String pointId) async {
    final roll = rollNumber.trim().toUpperCase();
    if (roll.isEmpty || pointId.isEmpty) return;
    return _enqueue(roll, () => _deleteDailyPointUnlocked(roll, pointId));
  }

  static Future<void> _deleteDailyPointUnlocked(
      String roll, String pointId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final existingPoints = await _getTodayDailyPointsUnlocked(roll);
      final remaining =
          existingPoints.where((p) => p.id != pointId).toList();

      // Recompute sequential deltas for remaining points
      final recomputed = <DailyAttendancePoint>[];
      for (int i = 0; i < remaining.length; i++) {
        final cur = remaining[i];
        if (i == 0) {
          recomputed.add(
            DailyAttendancePoint(
              id: cur.id,
              timestamp: cur.timestamp,
              dateKey: cur.dateKey,
              overallPercentage: cur.overallPercentage,
              totalClasses: cur.totalClasses,
              totalAttended: cur.totalAttended,
              deltaOverall: 0.0,
              deltaAttended: 0,
              deltaHeld: 0,
              subjects: cur.subjects,
            ),
          );
        } else {
          final prev = recomputed[i - 1];
          recomputed.add(
            DailyAttendancePoint(
              id: cur.id,
              timestamp: cur.timestamp,
              dateKey: cur.dateKey,
              overallPercentage: cur.overallPercentage,
              totalClasses: cur.totalClasses,
              totalAttended: cur.totalAttended,
              deltaOverall: cur.overallPercentage - prev.overallPercentage,
              deltaAttended: cur.totalAttended - prev.totalAttended,
              deltaHeld: cur.totalClasses - prev.totalClasses,
              subjects: cur.subjects,
            ),
          );
        }
      }

      await prefs.setString(
        _dailyPointsKey(roll),
        jsonEncode(recomputed.map((p) => p.toJson()).toList()),
      );
      await prefs.setString(_carryoverConsumedDateKey(roll), _todayDateKey());
    } catch (e) {
      debugPrint('AttendanceHistoryService: deleteDailyPoint error: $e');
    }
  }

  /// Computes subject-level diffs between [point] and [previousPoint].
  static List<SubjectDelta> diffCheckpointSubjects(
    DailyAttendancePoint point,
    DailyAttendancePoint? previousPoint,
  ) {
    if (previousPoint == null) return const [];

    final prevByKey = <String, Map<String, dynamic>>{};
    for (final s in previousPoint.subjects) {
      final key = normalizeAttendanceSubjectKey(
        (s['subject'] ?? '').toString(),
      );
      if (key != '__empty_subject__') prevByKey[key] = s;
    }

    final changes = <SubjectDelta>[];
    for (final group in groupAttendanceSubjects(point.subjects)) {
      if (group.isErrorData) continue;
      final name = group.name;
      final key = group.key;
      final curHeld = group.totalClasses;
      final curAtt = group.attendedClasses;
      final curPct = group.percentage;

      final prev = prevByKey[key];
      if (prev == null) continue;
      final prevHeld = (prev['totalClasses'] as num?)?.toInt() ?? curHeld;
      final prevAtt = (prev['attendedClasses'] as num?)?.toInt() ?? curAtt;
      final prevPct = (prev['percentage'] as num?)?.toDouble() ?? curPct;

      final deltaHeld = curHeld - prevHeld;
      final deltaAtt = curAtt - prevAtt;
      final deltaPct = curPct - prevPct;

      if (deltaHeld != 0 || deltaAtt != 0 || deltaPct.abs() >= 0.05) {
        changes.add(
          SubjectDelta(
            subjectName: name,
            previousPercentage: prevPct,
            currentPercentage: curPct,
            deltaPercentage: deltaPct,
            previousAttended: prevAtt,
            currentAttended: curAtt,
            attendedDelta: deltaAtt,
            previousHeld: prevHeld,
            currentHeld: curHeld,
            heldDelta: deltaHeld,
          ),
        );
      }
    }
    return changes;
  }

  /// Summarizes net today's changes and latest increase timestamps across [points].
  static TodayOverviewSummary summarizeTodayPoints(
    List<DailyAttendancePoint> points,
  ) {
    if (points.length < 2) return TodayOverviewSummary.empty;

    final baseline = points.first;
    final latest = points.last;

    final lastIncreasedByKey = <String, DateTime>{};
    final lastChangedByKey = <String, DateTime>{};

    for (int i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final cur = points[i];
      for (final diff in diffCheckpointSubjects(cur, prev)) {
        final key = diff.subjectName.trim().toLowerCase();
        if (key.isEmpty) continue;
        lastChangedByKey[key] = cur.timestamp;
        if (diff.deltaPercentage > 0.005 ||
            (diff.attendedDelta > 0 && diff.deltaPercentage >= -0.005)) {
          lastIncreasedByKey[key] = cur.timestamp;
        }
      }
    }

    final subjectChangesByKey = <String, TodaySubjectChange>{};
    for (final diff in diffCheckpointSubjects(latest, baseline)) {
      final key = diff.subjectName.trim().toLowerCase();
      if (key.isEmpty) continue;
      final missed = diff.heldDelta > diff.attendedDelta
          ? diff.heldDelta - diff.attendedDelta
          : 0;
      subjectChangesByKey[key] = TodaySubjectChange(
        subjectName: diff.subjectName,
        attendedDelta: diff.attendedDelta,
        heldDelta: diff.heldDelta,
        missedDelta: missed,
        deltaPercentage: diff.deltaPercentage,
        lastIncreasedAt: lastIncreasedByKey[key],
        lastChangedAt: lastChangedByKey[key],
      );
    }

    final netHeld = latest.totalClasses - baseline.totalClasses;
    final netAttended = latest.totalAttended - baseline.totalAttended;
    final netMissed = netHeld > netAttended ? netHeld - netAttended : 0;

    return TodayOverviewSummary(
      attendedDelta: netAttended,
      heldDelta: netHeld,
      missedDelta: netMissed,
      deltaPercentage: latest.overallPercentage - baseline.overallPercentage,
      subjectChangesByKey: subjectChangesByKey,
    );
  }

  /// Clears stored daily bubble points for the roll number.
  static Future<void> clearDailyPoints(String rollNumber) async {
    final roll = rollNumber.trim().toUpperCase();
    if (roll.isEmpty) return;
    return _enqueue(roll, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_dailyPointsKey(roll));
        await prefs.remove(_dailyDateKey(roll));
        await prefs.remove(_carryoverKey(roll));
        await prefs.remove(_carryoverConsumedDateKey(roll));
      } catch (e) {
        debugPrint('AttendanceHistoryService: clearDailyPoints error: $e');
      }
    });
  }

  /// Saves current snapshot and promotes earlier snapshot to previous snapshot if timestamp differs.
  static Future<void> recordSnapshot(
    String rollNumber,
    Map<String, dynamic> data,
  ) async {
    final roll = rollNumber.trim().toUpperCase();
    if (roll.isEmpty) return;
    return _enqueue(roll, () => _recordSnapshotUnlocked(roll, data));
  }

  static Future<void> _recordSnapshotUnlocked(
    String roll,
    Map<String, dynamic> data,
  ) async {
    try {
      if (data['fromCache'] == true || data['attendanceUnavailable'] == true) {
        return;
      }
      final overall = (data['overallPercentage'] as num?)?.toDouble() ?? 0.0;
      final totalClasses = (data['totalClasses'] as num?)?.toInt() ?? 0;
      final totalAttended = (data['totalAttended'] as num?)?.toInt() ?? 0;
      final subjectsList = _normalizeSubjects(
        data['subjects'] as List<dynamic>? ?? const [],
      );
      if (overall <= 0 && totalClasses <= 0 && subjectsList.isEmpty) {
        return;
      }

      final prefs = await SharedPreferences.getInstance();
      final currJson = prefs.getString(_currKey(roll));
      final now = nowProvider();

      final newSnapshot = {
        'timestamp': now.toIso8601String(),
        'overallPercentage': overall,
        'totalClasses': totalClasses,
        'totalAttended': totalAttended,
        'subjects': subjectsList,
      };

      Map<String, dynamic>? oldCurr;
      if (currJson != null) {
        try {
          oldCurr = jsonDecode(currJson) as Map<String, dynamic>;
          final oldTsStr = oldCurr['timestamp'] as String?;
          final oldTs = oldTsStr != null ? DateTime.tryParse(oldTsStr) : null;

          if (oldTs != null && now.difference(oldTs).inMinutes >= 1) {
            await prefs.setString(_prevKey(roll), currJson);
          }
        } catch (e) {
          debugPrint('AttendanceHistoryService: parse old current failed: $e');
        }
      }

      await prefs.setString(_currKey(roll), jsonEncode(newSnapshot));
      await _recordDailyPointUnlocked(
        roll,
        data,
        explicitPriorSnapshot: oldCurr,
      );
    } catch (e) {
      debugPrint('AttendanceHistoryService: recordSnapshot failed: $e');
    }
  }

  /// Calculates comparison between current data and previous recorded snapshot.
  static Future<AttendanceComparison> getComparison(
    String rollNumber,
    Map<String, dynamic> currentData,
  ) async {
    final roll = rollNumber.trim().toUpperCase();
    final now = nowProvider();

    final currentOverall =
        (currentData['overallPercentage'] as num?)?.toDouble() ?? 0.0;
    final currentHeld =
        (currentData['totalClasses'] as num?)?.toInt() ?? 0;
    final currentAttended =
        (currentData['totalAttended'] as num?)?.toInt() ?? 0;
    final currentSubjects = (currentData['subjects'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    if (roll.isEmpty) {
      return AttendanceComparison.noPrevious(
        currentTimestamp: now,
        currentOverall: currentOverall,
        currentHeld: currentHeld,
        currentAttended: currentAttended,
      );
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      var prevJson = prefs.getString(_prevKey(roll));

      // If no prevKey stored yet, fallback to currKey if its timestamp is prior to current fetch
      if (prevJson == null) {
        final currJson = prefs.getString(_currKey(roll));
        if (currJson != null) {
          final Map<String, dynamic> currMap = jsonDecode(currJson);
          final tsStr = currMap['timestamp'] as String?;
          final ts = tsStr != null ? DateTime.tryParse(tsStr) : null;
          if (ts != null && now.difference(ts).inSeconds >= 30) {
            prevJson = currJson;
          }
        }
      }

      if (prevJson == null) {
        return AttendanceComparison.noPrevious(
          currentTimestamp: now,
          currentOverall: currentOverall,
          currentHeld: currentHeld,
          currentAttended: currentAttended,
        );
      }

      final Map<String, dynamic> prevMap = jsonDecode(prevJson);
      final prevTsStr = prevMap['timestamp'] as String?;
      final prevTs = prevTsStr != null ? DateTime.tryParse(prevTsStr) : null;
      final prevOverall =
          (prevMap['overallPercentage'] as num?)?.toDouble() ?? 0.0;
      final prevHeld = (prevMap['totalClasses'] as num?)?.toInt() ?? 0;
      final prevAttended = (prevMap['totalAttended'] as num?)?.toInt() ?? 0;
      final prevSubjectsList =
          (prevMap['subjects'] as List<dynamic>? ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();

      final Map<String, Map<String, dynamic>> prevSubMap = {};
      for (final s in prevSubjectsList) {
        final key = normalizeAttendanceSubjectKey(
          (s['subject'] ?? '').toString(),
        );
        if (key != '__empty_subject__') {
          prevSubMap[key] = s;
        }
      }

      final List<SubjectDelta> subjectDeltas = [];

      for (final group in groupAttendanceSubjects(currentSubjects)) {
        if (group.isErrorData) continue;
        final name = group.name;
        final key = group.key;
        final curPct = group.percentage;
        final curHeldSub = group.totalClasses;
        final curAttSub = group.attendedClasses;

        final prevSub = prevSubMap[key];
        final prevPct = prevSub != null
            ? (prevSub['percentage'] as num?)?.toDouble() ?? 0.0
            : curPct;
        final prevHeldSub = prevSub != null
            ? (prevSub['totalClasses'] as num?)?.toInt() ?? 0
            : curHeldSub;
        final prevAttSub = prevSub != null
            ? (prevSub['attendedClasses'] as num?)?.toInt() ?? 0
            : curAttSub;

        subjectDeltas.add(
          SubjectDelta(
            subjectName: name,
            previousPercentage: prevPct,
            currentPercentage: curPct,
            deltaPercentage: curPct - prevPct,
            previousAttended: prevAttSub,
            currentAttended: curAttSub,
            attendedDelta: curAttSub - prevAttSub,
            previousHeld: prevHeldSub,
            currentHeld: curHeldSub,
            heldDelta: curHeldSub - prevHeldSub,
          ),
        );
      }

      return AttendanceComparison(
        hasPrevious: true,
        previousTimestamp: prevTs,
        currentTimestamp: now,
        previousOverall: prevOverall,
        currentOverall: currentOverall,
        overallDelta: currentOverall - prevOverall,
        previousHeld: prevHeld,
        currentHeld: currentHeld,
        heldDelta: currentHeld - prevHeld,
        previousAttended: prevAttended,
        currentAttended: currentAttended,
        attendedDelta: currentAttended - prevAttended,
        subjectDeltas: subjectDeltas,
      );
    } catch (e) {
      debugPrint('AttendanceHistoryService: getComparison failed: $e');
      return AttendanceComparison.noPrevious(
        currentTimestamp: now,
        currentOverall: currentOverall,
        currentHeld: currentHeld,
        currentAttended: currentAttended,
      );
    }
  }

  /// Clears stored history snapshots for the roll number (on portal disconnect).
  static Future<void> clearHistory(String rollNumber) async {
    final roll = rollNumber.trim().toUpperCase();
    if (roll.isEmpty) return;
    return _enqueue(roll, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_currKey(roll));
        await prefs.remove(_prevKey(roll));
        await prefs.remove(_dailyPointsKey(roll));
        await prefs.remove(_dailyDateKey(roll));
        await prefs.remove(_carryoverKey(roll));
        await prefs.remove(_carryoverConsumedDateKey(roll));
      } catch (e) {
        debugPrint('AttendanceHistoryService: clearHistory failed: $e');
      }
    });
  }

  /// Formats DateTime as dd-MM-yyyy hh:mm a (e.g. 13-08-2026 06:13 PM)
  static String formatTimestamp(DateTime? dt) {
    if (dt == null) return 'N/A';
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    final year = dt.year;

    final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final hourStr = hour12.toString().padLeft(2, '0');
    final minStr = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';

    return '$day-$month-$year $hourStr:$minStr $ampm';
  }
}
