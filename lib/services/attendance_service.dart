import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'aec_attendance_service.dart';
import 'attendance_cache_service.dart';
import 'attendance_failure.dart';
import 'aus_attendance_service.dart';

export 'attendance_cache_service.dart' show CachedAttendance;
export 'attendance_failure.dart';

enum AttendanceRangeMode { period, tillNow }

enum AttendanceFetchStage {
  idle,
  connecting,
  loadingPage,
  solvingCaptcha,
  captchaSolved,
  signingIn,
  loginSuccess,
  fetchingMarks,
  fetchingAttendance,
  parsing,
  recovering,
  completed,
  error,
}

@immutable
class AttendanceFetchStatus {
  const AttendanceFetchStatus({
    required this.stage,
    required this.message,
    this.rollNumber,
    this.college,
    this.failure,
    required this.timestamp,
  });

  final AttendanceFetchStage stage;
  final String message;
  final String? rollNumber;
  final String? college;
  final AttendanceFailure? failure;
  final DateTime timestamp;

  bool get isSuccessMilestone =>
      stage == AttendanceFetchStage.captchaSolved ||
      stage == AttendanceFetchStage.loginSuccess ||
      stage == AttendanceFetchStage.completed;

  bool get isTerminal =>
      stage == AttendanceFetchStage.completed ||
      stage == AttendanceFetchStage.error;
}

typedef AttendanceStatusCallback = void Function(AttendanceFetchStatus status);

typedef AttendanceLiveFetcher = Future<Map<String, dynamic>> Function(
  String rollNumber,
  String password, {
  required String college,
  required String fromDate,
  required String toDate,
  required AttendanceRangeMode mode,
  AttendanceStatusCallback? onStatus,
});

typedef MarksOnlyFetcher = Future<Map<String, dynamic>?> Function(
  String rollNumber,
  String password, {
  required String college,
  AttendanceStatusCallback? onStatus,
});

class AttendanceService {
  /// College attendance portal hostname allowed for TLS certificate fallback
  /// if the portal certificate temporarily expires or has a chain error.
  static const String portalHost = 'info.aec.edu.in';

  /// Returns true only when [host] exactly matches [portalHost].
  static bool isAllowedPortalCertificateHost(String host) =>
      host.trim().toLowerCase() == portalHost;

  /// Creates an [HttpClient] configured with [timeout] and a TLS certificate
  /// fallback scoped strictly to [portalHost].
  static HttpClient createPortalHttpClient({
    Duration timeout = const Duration(seconds: 20),
  }) {
    return HttpClient()
      ..connectionTimeout = timeout
      ..badCertificateCallback =
          (X509Certificate cert, String host, int port) {
        final allowed = isAllowedPortalCertificateHost(host);
        if (allowed) {
          debugPrint(
            '[AttendanceService] Allowing portal certificate fallback for '
            '$host:$port (validUntil: ${cert.endValidity})',
          );
        }
        return allowed;
      };
  }

  static final ValueNotifier<AttendanceFetchStatus?> liveStatusNotifier =
      ValueNotifier<AttendanceFetchStatus?>(null);
  static final ValueNotifier<AttendanceFailure?> lastFailureNotifier =
      ValueNotifier<AttendanceFailure?>(null);
  static AttendanceFailure? get lastFailure => lastFailureNotifier.value;

  static final Map<String, Future<Map<String, dynamic>>> _inFlightFetches = {};
  static final Map<String, List<AttendanceStatusCallback>> _statusListeners =
      {};
  static final Map<String, Future<Map<String, dynamic>?>> _inFlightMarks = {};
  static int _sessionEpoch = 0;

  @visibleForTesting
  static AttendanceLiveFetcher? debugLiveFetcherOverride;

  @visibleForTesting
  static MarksOnlyFetcher? debugMarksFetcherOverride;

  static bool get isAnyFetchInProgress =>
      _inFlightFetches.isNotEmpty || _inFlightMarks.isNotEmpty;

  static bool isFetchingFor(String rollNumber, {String? college}) {
    final normalizedRoll = rollNumber.trim().toUpperCase();
    if (normalizedRoll.isEmpty) return false;
    final normalizedCollege = college == null ? null : _normalizeCollege(college);
    for (final key in _inFlightFetches.keys) {
      final parts = key.split('|');
      if (parts.length < 2) continue;
      if (parts[1] == normalizedRoll &&
          (normalizedCollege == null || parts[0] == normalizedCollege)) {
        return true;
      }
    }
    return false;
  }

  static String _normalizeCollege(String college) {
    final lower = college.trim().toLowerCase();
    if (lower == 'aec') return 'aec';
    if (lower == 'acet') return 'acet';
    return 'aus';
  }

  static String _buildFetchKey({
    required String college,
    required String rollNumber,
    required String password,
    required AttendanceRangeMode mode,
    required String fromDate,
    required String toDate,
  }) {
    final c = _normalizeCollege(college);
    final r = rollNumber.trim().toUpperCase();
    return '$c|$r|${password.hashCode}|${mode.name}|${fromDate.trim()}|${toDate.trim()}';
  }

  static void _emitStatus(
    String key,
    AttendanceFetchStatus status,
  ) {
    liveStatusNotifier.value = status;
    final listeners = List<AttendanceStatusCallback>.from(
      _statusListeners[key] ?? const [],
    );
    for (final listener in listeners) {
      try {
        listener(status);
      } catch (_) {}
    }
  }

  /// Clears cached in-memory portal sessions and resets any stale status.
  static Future<void> clearSessionCache({String? rollNumber}) async {
    _sessionEpoch += 1;
    if (rollNumber == null || rollNumber.trim().isEmpty) {
      _inFlightFetches.clear();
      _inFlightMarks.clear();
      _statusListeners.clear();
    } else {
      final normalizedRoll = rollNumber.trim().toUpperCase();
      _inFlightFetches.removeWhere((k, _) => k.split('|').elementAtOrNull(1) == normalizedRoll);
      _inFlightMarks.removeWhere((k, _) => k.split('|').elementAtOrNull(1) == normalizedRoll);
    }
    await AusAttendanceService.clearSessionCache(rollNumber: rollNumber);
    AecAttendanceService.clearSessionCache(rollNumber: rollNumber);
    if (_inFlightFetches.isEmpty && _inFlightMarks.isEmpty) {
      liveStatusNotifier.value = null;
      lastFailureNotifier.value = null;
    }
  }

  /// Fetches attendance using direct on-device scraping.
  ///
  /// Concurrent calls with the same parameters automatically coalesce onto the
  /// active in-flight fetch rather than opening multiple portal sessions.
  ///
  /// On success → saves to Firestore cache.
  /// On failure → falls back to Firestore cache (unless [forceLive] is true).
  static Future<Map<String, dynamic>> fetchAttendance(
    String rollNumber,
    String password, {
    String college = 'aus',
    String fromDate = '',
    String toDate = '',
    AttendanceRangeMode mode = AttendanceRangeMode.period,
    bool forceLive = false,
    AttendanceStatusCallback? onStatus,
  }) async {
    final normalizedCollege = _normalizeCollege(college);
    final normalizedRoll = rollNumber.trim();
    debugPrint(
      '[AttendanceService] fetchAttendance: college=$normalizedCollege, '
      'roll=$normalizedRoll, fromDate=$fromDate, toDate=$toDate, mode=$mode',
    );

    if (kIsWeb) {
      debugPrint('[AttendanceService] Running on Web. Loading cached attendance...');
      final cached = await AttendanceCacheService.load(normalizedRoll);
      if (cached != null) {
        return {
          ...cached.data,
          'fromCache': true,
          'cachedAt': cached.cachedAt,
          'cacheAgeLabel': cached.ageLabel,
          'serverUsed': 'cloud_cache',
        };
      }
      return {
        'overallPercentage': null,
        'totalClasses': 0,
        'totalAttended': 0,
        'studentName': '',
        'hasReport': false,
        'subjects': [],
        'fromCache': true,
        'cachedAt': null,
        'serverUsed': 'cloud_cache',
      };
    }

    final key = _buildFetchKey(
      college: normalizedCollege,
      rollNumber: normalizedRoll,
      password: password,
      mode: mode,
      fromDate: fromDate,
      toDate: toDate,
    );

    if (onStatus != null) {
      _statusListeners.putIfAbsent(key, () => <AttendanceStatusCallback>[]).add(
        onStatus,
      );
      final current = liveStatusNotifier.value;
      if (current != null &&
          !current.isTerminal &&
          current.rollNumber?.toUpperCase() == normalizedRoll.toUpperCase()) {
        onStatus(current);
      }
    }

    try {
      final existing = _inFlightFetches[key];
      final Future<Map<String, dynamic>> liveFuture;
      if (existing != null) {
        debugPrint(
          '[AttendanceService] Joining active in-flight fetch for $normalizedRoll ($normalizedCollege)',
        );
        liveFuture = existing;
      } else {
        final epochAtStart = _sessionEpoch;
        final created = _runLiveFetch(
          key: key,
          epochAtStart: epochAtStart,
          rollNumber: normalizedRoll,
          password: password,
          college: normalizedCollege,
          fromDate: fromDate,
          toDate: toDate,
          mode: mode,
        );
        _inFlightFetches[key] = created;
        liveFuture = created;
        unawaited(
          created.whenComplete(() {
            if (identical(_inFlightFetches[key], created)) {
              _inFlightFetches.remove(key);
            }
            _statusListeners.remove(key);
          }).then<void>((_) {}, onError: (_) {}),
        );
      }

      final result = await liveFuture;
      return Map<String, dynamic>.from(result);
    } catch (liveError) {
      debugPrint(
        'AttendanceService: live fetch failed ($liveError), trying cache…',
      );

      if (forceLive) {
        rethrow;
      }

      // ── Cache fallback ──
      final cached = await AttendanceCacheService.load(normalizedRoll);
      if (cached != null) {
        return {
          ...cached.data,
          'fromCache': true,
          'cachedAt': cached.cachedAt,
          'cacheAgeLabel': cached.ageLabel,
          'serverUsed': 'cache',
        };
      }

      rethrow;
    } finally {
      if (onStatus != null) {
        _statusListeners[key]?.remove(onStatus);
      }
    }
  }

  static Future<Map<String, dynamic>> _runLiveFetch({
    required String key,
    required int epochAtStart,
    required String rollNumber,
    required String password,
    required String college,
    required String fromDate,
    required String toDate,
    required AttendanceRangeMode mode,
  }) async {
    var lastStage = AttendanceFetchStage.connecting;
    void emit(
      AttendanceFetchStage stage,
      String message, {
      AttendanceFailure? failure,
    }) {
      if (_sessionEpoch != epochAtStart) return;
      if (stage != AttendanceFetchStage.error &&
          stage != AttendanceFetchStage.completed) {
        lastStage = stage;
      }
      _emitStatus(
        key,
        AttendanceFetchStatus(
          stage: stage,
          message: message,
          rollNumber: rollNumber,
          college: college,
          failure: failure,
          timestamp: DateTime.now(),
        ),
      );
    }

    void forwardStatus(AttendanceFetchStatus status) {
      if (status.stage != AttendanceFetchStage.error &&
          status.stage != AttendanceFetchStage.completed) {
        lastStage = status.stage;
      }
      _emitStatus(key, status);
    }

    emit(AttendanceFetchStage.connecting, 'Opening portal');

    try {
      final Map<String, dynamic> result;
      final override = debugLiveFetcherOverride;
      if (override != null) {
        result = await override(
          rollNumber,
          password,
          college: college,
          fromDate: fromDate,
          toDate: toDate,
          mode: mode,
          onStatus: forwardStatus,
        );
      } else if (college == 'acet' || college == 'aec') {
        result = await AecAttendanceService.fetchAttendance(
          rollNumber,
          password,
          college: college,
          fromDate: fromDate,
          toDate: toDate,
          mode: mode,
          onStatus: forwardStatus,
        );
      } else {
        result = await AusAttendanceService.fetchAttendance(
          rollNumber,
          password,
          fromDate: fromDate,
          toDate: toDate,
          onStatus: forwardStatus,
        );
      }

      debugPrint('[AttendanceService] Success via In-App');
      lastFailureNotifier.value = null;
      emit(AttendanceFetchStage.completed, 'Sync complete');

      if (_sessionEpoch == epochAtStart) {
        // Save to cache (non-blocking)
        AttendanceCacheService.save(
          rollNumber: rollNumber,
          data: result,
          college: college,
        ).catchError((e) {
          debugPrint('AttendanceService: background cache save failed: $e');
          return null;
        });
      }

      return {
        ...result,
        'fromCache': false,
        'cachedAt': null,
        'serverUsed': 'In-App',
      };
    } catch (e) {
      final classified = AttendanceFailureClassifier.classify(
        e,
        college: college,
        stage: lastStage,
      );
      final enriched = await AttendanceFailureClassifier.enrichWithNetwork(
        classified,
        cacheNote: AttendanceCacheService.lastLoadNote,
      );
      lastFailureNotifier.value = enriched;
      emit(AttendanceFetchStage.error, enriched.title, failure: enriched);
      Error.throwWithStackTrace(enriched, StackTrace.current);
    }
  }

  /// Fetch marks only (SGPA, CGPA, semester breakdowns) for either AUS or ACET/AEC.
  static Future<Map<String, dynamic>?> fetchMarksOnly(
    String rollNumber,
    String password, {
    String college = 'aus',
    AttendanceStatusCallback? onStatus,
  }) async {
    final normalizedCollege = _normalizeCollege(college);
    final normalizedRoll = rollNumber.trim();
    final marksKey = '$normalizedCollege|${normalizedRoll.toUpperCase()}|marks';

    final existing = _inFlightMarks[marksKey];
    if (existing != null) {
      return existing;
    }

    final Future<Map<String, dynamic>?> task = () async {
      void forwardStatus(AttendanceFetchStatus status) {
        liveStatusNotifier.value = status;
        onStatus?.call(status);
      }

      final override = debugMarksFetcherOverride;
      if (override != null) {
        return override(
          normalizedRoll,
          password,
          college: normalizedCollege,
          onStatus: forwardStatus,
        );
      }

      if (normalizedCollege == 'acet' || normalizedCollege == 'aec') {
        return AecAttendanceService.fetchMarksOnly(
          normalizedRoll,
          password,
          college: normalizedCollege,
          onStatus: forwardStatus,
        );
      } else {
        final res = await fetchAttendance(
          normalizedRoll,
          password,
          college: normalizedCollege,
          mode: AttendanceRangeMode.tillNow,
          forceLive: true,
          onStatus: onStatus,
        );
        return res['academicInsights'] as Map<String, dynamic>?;
      }
    }();

    _inFlightMarks[marksKey] = task;
    unawaited(
      task.whenComplete(() {
        if (identical(_inFlightMarks[marksKey], task)) {
          _inFlightMarks.remove(marksKey);
        }
      }).then<void>((_) {}, onError: (_) {}),
    );
    return task;
  }
}
