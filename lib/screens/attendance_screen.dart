import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../services/attendance_cache_service.dart';
import '../services/attendance_history_service.dart';
import '../services/attendance_ranking_service.dart';
import '../services/attendance_service.dart';
import '../services/secure_storage_service.dart';
import '../widgets/utopia_snackbar.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../models/user_timetable.dart';
import '../services/google_icon_service.dart';
import '../services/user_timetable_service.dart';
import '../theme/attendance_colors.dart';
import '../theme/m3_expressive_theme.dart';
import '../utils/attendance_subject_utils.dart';
import '../utils/wave_haptics.dart';
import '../widgets/app_motion.dart';
import '../widgets/animated_attendance_percentage.dart';
import '../widgets/attendance_3d_chart.dart';
import '../widgets/attendance_failure_dialog.dart';
import '../widgets/attendance_ranking_card.dart';
import '../widgets/connect_attendance_view.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/do_you_know_box.dart';
import '../widgets/timetable_widgets.dart';
import 'total_attendance_screen.dart';
import 'attendance_what_if_tab.dart';
import 'timetable_screen.dart';

enum _AttendanceViewState { initial, loading, loaded, error }

IconData _resolveAttendanceSubjectIcon(
  String subject,
  UserTimetable? timetable,
) {
  final custom = timetable?.iconForAttendanceSubject(subject);
  if (custom != null) return custom;

  final key = subject.toLowerCase();
  if (key.contains('devc') || key.contains('ppsuc')) {
    return Icons.code_rounded;
  }
  if (key.contains('beee') || key.contains('e.')) {
    return Icons.electrical_services_rounded;
  }
  if (key.contains('iot')) return Icons.memory_rounded;
  if (key.contains('dtai')) return Icons.auto_awesome_rounded;
  if (key.contains('env')) return Icons.eco_rounded;
  if (key.contains('emp')) return Icons.psychology_alt_rounded;
  return Icons.book_rounded;
}

enum AttendanceUiStyle { classic, minimal }

enum AttendanceFilterSort {
  defaultOrder,
  lowestFirst,
  highestFirst,
  criticalOnly,
  alphabetical,
  mostClasses,
}

typedef _AttendanceRangeMode = AttendanceRangeMode;

class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen>
    with TickerProviderStateMixin {
  final TextEditingController _rollController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  String _selectedCollege = 'aus';

  late final AnimationController _glowController;
  _AttendanceViewState _state = _AttendanceViewState.loading;
  String? _errorMessage;
  Map<String, dynamic>? _attendanceData;
  Map<String, String>? _savedCredentials;
  UserTimetable? _userTimetable;
  bool _isFromCache = false;
  String? _cacheAgeLabel;
  int _currentTabIndex = 0;
  DateTime _selectedCalendarDate = DateTime.now();
  AttendanceFilterSort _selectedSortFilter = AttendanceFilterSort.defaultOrder;

  // ── Live sync & portal status ──
  bool _isSyncingLive = false;
  bool _isFetchingInitial = false;
  bool _isSyncingMarks = false;
  int _fetchUiRequestId = 0;
  bool _portalDown = false;
  AttendanceFailure? _lastFailure;
  DateTime? _lastSyncTime;
  final Set<int> _expandedSemesters = {};
  final Map<String, Future<Map<String, dynamic>>> _calendarFutures = {};
  Future<List<DailyAttendancePoint>>? _todayPointsFuture;
  String? _todayPointsRoll;
  Future<AttendanceComparison>? _comparisonFuture;
  String? _comparisonKey;
  bool _showAllTrendSubjects = false;

  // ── Animated increase tracking ──
  double? _livePrevOverall;
  final Map<String, double> _livePrevSubjectPcts = {};
  int _liveIncreaseEpoch = 0;

  void _captureIncreaseBaseline(
    Map<String, dynamic>? oldData,
    Map<String, dynamic> newData,
  ) {
    if (oldData == null) return;
    final oldOverall = (oldData['overallPercentage'] as num?)?.toDouble();
    final newOverall = (newData['overallPercentage'] as num?)?.toDouble();

    bool anyIncrease = false;
    double? nextPrevOverall;
    if (oldOverall != null &&
        oldOverall > 0 &&
        newOverall != null &&
        newOverall > oldOverall + 0.005) {
      nextPrevOverall = oldOverall;
      anyIncrease = true;
    }

    final oldSubjects = (oldData['subjects'] as List<dynamic>? ?? const []);
    final newSubjects = (newData['subjects'] as List<dynamic>? ?? const []);
    final oldByKey = <String, double>{};
    for (final s in oldSubjects) {
      if (s is! Map) continue;
      final key = (s['subject'] ?? '').toString().trim().toLowerCase();
      final pct = (s['percentage'] as num?)?.toDouble();
      final held = (s['totalClasses'] as num?)?.toInt() ?? 0;
      if (key.isNotEmpty && pct != null && (pct > 0 || held > 0)) {
        oldByKey[key] = pct;
      }
    }

    final nextSubjectPrevs = <String, double>{};
    for (final s in newSubjects) {
      if (s is! Map) continue;
      final key = (s['subject'] ?? '').toString().trim().toLowerCase();
      final newPct = (s['percentage'] as num?)?.toDouble();
      final oldPct = oldByKey[key];
      if (key.isNotEmpty &&
          newPct != null &&
          oldPct != null &&
          newPct > oldPct + 0.005) {
        nextSubjectPrevs[key] = oldPct;
        anyIncrease = true;
      }
    }

    if (anyIncrease) {
      _livePrevOverall = nextPrevOverall;
      _livePrevSubjectPcts
        ..clear()
        ..addAll(nextSubjectPrevs);
      _liveIncreaseEpoch++;
    } else {
      _livePrevOverall = null;
      _livePrevSubjectPcts.clear();
    }
  }

  void _ensureTodayPointsLoaded(String roll, {bool force = false}) {
    final normalized = roll.trim().toUpperCase();
    if (normalized.isEmpty) return;
    if (force || _todayPointsFuture == null || _todayPointsRoll != normalized) {
      _todayPointsRoll = normalized;
      _todayPointsFuture = AttendanceHistoryService.getTodayDailyPoints(
        normalized,
      );
    }
  }

  void _ensureComparisonLoaded(
    String roll,
    Map<String, dynamic> data, {
    bool force = false,
  }) {
    final normalized = roll.trim().toUpperCase();
    if (normalized.isEmpty) return;
    final subjectsLen = (data['subjects'] as List?)?.length ?? 0;
    final key =
        '$normalized|${data['overallPercentage']}|${data['totalAttended']}|${data['totalClasses']}|$subjectsLen';
    if (force || _comparisonFuture == null || _comparisonKey != key) {
      _comparisonKey = key;
      _comparisonFuture = AttendanceHistoryService.getComparison(
        normalized,
        data,
      );
    }
  }

  void _refreshTodayPoints(String roll) {
    if (!mounted) return;
    setState(() {
      _ensureTodayPointsLoaded(roll, force: true);
      _comparisonFuture = null;
      _comparisonKey = null;
    });
  }

  // ── Attendance target threshold (65% or 75%, default 75%) ──
  double _attendanceTarget = 0.75;
  int get _targetPercentage => (_attendanceTarget * 100).round();

  // ── Coloured Attendance mode (<65% Red, 65-75% Yellow, >75% Normal) ──
  bool _isColoredMode = true;

  // ── Show Today floating button (hidden by default; toggled via 3-dot menu) ──
  static const String _showTodayBtnPrefKey = 'attendance_show_today_button';
  bool _showTodayButton = false;

  // ── Class Ranking (enabled by default; toggled in Attendance Settings) ──
  bool _isRankingEnabled = true;
  bool _rankingPrefLoaded = false;
  String? _profileBranch;
  bool _profileBranchLoaded = false;
  Future<ClassRankingResult>? _rankingFuture;
  String? _rankingRequestKey;

  // ── Attendance UI style (Classic vs Minimal) ──
  static const String _uiStylePrefKey = 'attendance_ui_style';
  AttendanceUiStyle _uiStyle = AttendanceUiStyle.classic;
  bool _needsUiStylePrompt = false;
  bool _hasTriggeredUiStylePrompt = false;
  bool get _isClassicUi => _uiStyle == AttendanceUiStyle.classic;

  Future<void> _loadUiStylePreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_uiStylePrefKey);
      if (!mounted) return;
      if (saved == 'classic' || saved == 'minimal') {
        setState(() {
          _uiStyle = saved == 'classic'
              ? AttendanceUiStyle.classic
              : AttendanceUiStyle.minimal;
          _needsUiStylePrompt = false;
        });
      } else {
        setState(() {
          _uiStyle = AttendanceUiStyle.classic;
          _needsUiStylePrompt = false;
        });
      }
    } catch (_) {}
  }

  Future<void> _setUiStyle(
    AttendanceUiStyle style, {
    bool showFeedback = false,
  }) async {
    if (mounted) {
      setState(() {
        _uiStyle = style;
        _needsUiStylePrompt = false;
      });
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _uiStylePrefKey,
        style == AttendanceUiStyle.classic ? 'classic' : 'minimal',
      );
    } catch (_) {}
    if (showFeedback && mounted) {
      showUtopiaSnackBar(
        context,
        message: style == AttendanceUiStyle.classic
            ? 'Classic attendance UI enabled'
            : 'Minimal attendance UI enabled',
        tone: UtopiaSnackBarTone.success,
      );
    }
  }

  void _maybePromptUiStyleChoice() {
    if (!_needsUiStylePrompt ||
        _hasTriggeredUiStylePrompt ||
        _state == _AttendanceViewState.loading) {
      return;
    }
    _hasTriggeredUiStylePrompt = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showUiStylePickerSheet(isFirstTimePrompt: true);
    });
  }

  Future<void> _showUiStylePickerSheet({bool isFirstTimePrompt = false}) async {
    bool didExplicitlyApply = false;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return _AttendanceUiStyleSheet(
          selectedStyle: _uiStyle,
          isFirstTimePrompt: isFirstTimePrompt,
          onSelect: (style) {
            didExplicitlyApply = true;
            HapticFeedback.selectionClick();
            final changed = style != _uiStyle;
            unawaited(
              _setUiStyle(
                style,
                showFeedback: !isFirstTimePrompt && changed,
              ),
            );
            Navigator.pop(ctx);
          },
        );
      },
    );

    if (isFirstTimePrompt && !didExplicitlyApply) {
      await _setUiStyle(_uiStyle);
    }
  }

  Future<void> _loadTargetPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getDouble('attendance_target');
      if (saved != null && (saved == 0.65 || saved == 0.75)) {
        if (mounted) {
          setState(() {
            _attendanceTarget = saved;
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _loadColoredPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedColored = prefs.getBool('attendance_colored_mode');
      if (mounted) {
        setState(() {
          _isColoredMode = savedColored ?? true;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadShowTodayPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(_showTodayBtnPrefKey);
      if (mounted) {
        setState(() {
          _showTodayButton = saved ?? false;
        });
      }
    } catch (_) {}
  }

  Future<void> _toggleShowTodayButton(bool value) async {
    setState(() {
      _showTodayButton = value;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_showTodayBtnPrefKey, value);
    } catch (_) {}
  }

  Future<void> _loadRankingPreference() async {
    final enabled = await AttendanceRankingService.isRankingEnabled();
    final branch = await AttendanceRankingService.fetchProfileBranch();
    if (!mounted) return;
    setState(() {
      _isRankingEnabled = enabled;
      _rankingPrefLoaded = true;
      _profileBranch = branch;
      _profileBranchLoaded = true;
      _rankingFuture = null;
      _rankingRequestKey = null;
      if (enabled && _attendanceData != null) {
        _ensureRankingLoaded(force: true);
      }
    });
  }

  Future<void> _toggleRankingEnabled(bool value) async {
    setState(() {
      _isRankingEnabled = value;
      _rankingPrefLoaded = true;
      _rankingFuture = null;
      _rankingRequestKey = null;
    });
    await AttendanceRankingService.setRankingEnabled(value);
    if (!mounted) return;
    if (value && _attendanceData != null) {
      setState(() {
        _ensureRankingLoaded(force: true);
      });
    }
    showUtopiaSnackBar(
      context,
      message: value ? 'Class ranking enabled' : 'Class ranking turned off',
      tone: UtopiaSnackBarTone.info,
    );
  }

  AttendanceCohort? _resolveCurrentCohort() {
    final data = _attendanceData;
    final creds = _savedCredentials;
    if (data == null && creds == null) return null;
    final college = creds?['college'] ?? _selectedCollege;
    final roll = creds?['rollNumber'] ?? _rollController.text.trim();
    final portalBranch = (data?['branch'] as String?)?.trim();
    return AttendanceRankingService.resolveCohort(
      college: college,
      rollNumber: roll,
      profileBranch: _profileBranch,
      portalBranch: portalBranch,
    );
  }

  void _ensureRankingLoaded({bool force = false}) {
    if (!_rankingPrefLoaded || !_isRankingEnabled) return;
    final data = _attendanceData;
    if (data == null || AttendanceRankingService.isInvalidOver100(data)) return;
    if (data['attendanceUnavailable'] == true) return;
    final cohort = _resolveCurrentCohort();
    if (cohort == null) return;

    final roll =
        (_savedCredentials?['rollNumber'] ?? _rollController.text).trim();
    final cleanRoll = AttendanceRankingService.normalizeRollNumber(roll);
    if (!AttendanceRankingService.isValidRollNumber(cleanRoll)) return;

    final overall = (data['overallPercentage'] as num?)?.toDouble() ?? 0.0;
    final totalAttended = (data['totalAttended'] as num?)?.toInt() ?? 0;
    final totalClasses = (data['totalClasses'] as num?)?.toInt() ?? 0;
    if (totalClasses <= 0) return;

    final isFromCache = _isFromCache || data['fromCache'] == true;
    final key =
        '${cohort.cohortKey}|$cleanRoll|${overall.toStringAsFixed(1)}|$totalAttended|$totalClasses|$isFromCache';
    if (!force && _rankingFuture != null && _rankingRequestKey == key) {
      return;
    }

    _rankingRequestKey = key;
    final studentName = (data['studentName'] as String?)?.trim();
    _rankingFuture = () async {
      await AttendanceRankingService.syncCurrentUserAttendance(
        cohort: cohort,
        rollNumber: cleanRoll,
        percentage: overall,
        attended: totalAttended,
        held: totalClasses,
        isFromCache: isFromCache,
      );
      return AttendanceRankingService.fetchClassRanking(
        cohort: cohort,
        myPercentage: overall,
        myAttended: totalAttended,
        myHeld: totalClasses,
        myRollNumber: cleanRoll,
        myDisplayName: studentName,
      );
    }();
  }

  Future<void> _setTarget(double newTarget) async {
    setState(() {
      _attendanceTarget = newTarget;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('attendance_target', newTarget);
    } catch (_) {}
    if (mounted) {
      showUtopiaSnackBar(
        context,
        message: 'Attendance target set to $_targetPercentage%',
        tone: UtopiaSnackBarTone.success,
      );
    }
  }

  Future<void> _toggleColoredMode(bool value) async {
    setState(() {
      _isColoredMode = value;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('attendance_colored_mode', value);
    } catch (_) {}
    if (mounted) {
      showUtopiaSnackBar(
        context,
        message: _isColoredMode ? 'Coloured attendance enabled' : 'Coloured attendance disabled',
        tone: UtopiaSnackBarTone.info,
      );
    }
  }

  // ── Today's attendance for inline card ──
  Future<Map<String, dynamic>>? _todayAttendanceFuture;
  String? _todayAttendanceDateKey;

  void _ensureTodayAttendanceLoaded({bool force = false}) {
    if (_savedCredentials == null) return;
    final now = DateTime.now();
    final portalDate = _formatPortalDateForPortal(now);
    if (!force &&
        _todayAttendanceFuture != null &&
        _todayAttendanceDateKey == portalDate) {
      return;
    }
    final creds = _savedCredentials!;
    _todayAttendanceDateKey = portalDate;
    _todayAttendanceFuture = AttendanceService.fetchAttendance(
      creds['rollNumber'] ?? '',
      creds['password'] ?? '',
      college: creds['college'] ?? _selectedCollege,
      fromDate: portalDate,
      toDate: portalDate,
      mode: AttendanceRangeMode.period,
    );
  }

  @override
  void initState() {
    super.initState();
    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);
    unawaited(_loadUiStylePreference());
    unawaited(_loadTargetPreference());
    unawaited(_loadColoredPreference());
    unawaited(AttendanceIncreasePrefs.load());
    unawaited(_loadShowTodayPreference());
    unawaited(_loadRankingPreference());
    unawaited(_loadSavedCredentials());
    unawaited(GoogleIconService.instance.ensureInitialized());
    UserTimetableService.timetableRevision.addListener(_onTimetableUpdated);
  }

  void _onTimetableUpdated() {
    unawaited(_reloadTimetableOnly());
  }

  Future<void> _reloadTimetableOnly() async {
    final timetable = await UserTimetableService.getTimetable();
    if (mounted) {
      setState(() {
        _userTimetable = timetable;
      });
    }
  }

  @override
  void dispose() {
    UserTimetableService.timetableRevision.removeListener(_onTimetableUpdated);
    _glowController.dispose();
    _rollController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedCredentials() async {
    try {
      final credentials = await SecureStorageService.getCredentials();
      if (!mounted) {
        return;
      }
      if (credentials == null) {
        setState(() => _state = _AttendanceViewState.initial);
        return;
      }

      _savedCredentials = credentials;
      _rollController.text = credentials['rollNumber'] ?? '';
      _passwordController.text = credentials['password'] ?? '';
      // Read local timetable (0ms) so Attendance never blocks on Firestore before opening.
      final timetable = await UserTimetableService.getCachedTimetable();
      unawaited(_reloadTimetableOnly());
      final storedCollege = credentials['college'] ?? 'aus';
      final activeCollege = storedCollege == 'aec' ? 'acet' : storedCollege;
      final roll = _rollController.text.trim();

      // Check if we have cached attendance first (instant local retrieval)
      final cached = await AttendanceCacheService.load(roll);
      if (!mounted) {
        return;
      }

      if (cached != null) {
        // Cache exists! Immediately render loaded attendance dashboard without blocking loader
        setState(() {
          _selectedCollege = activeCollege;
          _userTimetable = timetable;
          _attendanceData = cached.data;
          _isFromCache = true;
          _lastSyncTime = cached.cachedAt;
          _cacheAgeLabel = cached.ageLabel;
          _state = _AttendanceViewState.loaded;
        });
        _ensureRankingLoaded();

        // Directly fetch fresh data from college portal in background
        unawaited(_fetchAttendanceLive(
          rollNumber: roll,
          password: _passwordController.text,
          college: activeCollege,
        ));
      } else {
        // No cache yet (first time ever connecting)
        setState(() {
          _selectedCollege = activeCollege;
          _userTimetable = timetable;
        });
        await _fetchAttendance(
          rollNumber: roll,
          password: _passwordController.text,
          college: activeCollege,
          saveCredentials: false,
          keepFormOnFailure: false,
        );
      }
    } catch (e) {
      final baseFailure = AttendanceFailure(
        category: AttendanceErrorCategory.unknown,
        title: 'Saved login not readable',
        summary: 'Could not read your saved college login from this device.',
        suggestion:
            'Tap Edit login and sign in with your roll number and password again.',
        failedStage: AttendanceFetchStage.idle,
        college: _selectedCollege,
        portalHost: AttendanceService.portalHost,
        timestamp: DateTime.now(),
        stepDetail: 'Load saved credentials',
        rawError: e.toString(),
      );
      final enriched = await AttendanceFailureClassifier.enrichWithNetwork(
        baseFailure,
        cacheNote: AttendanceCacheService.lastLoadNote,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _lastFailure = enriched;
        _errorMessage = enriched.summary;
        _state = _AttendanceViewState.error;
      });
    }
  }

  AttendanceFailure _toAttendanceFailure(
    Object error, {
    String? college,
  }) {
    if (error is AttendanceFailure) {
      return error;
    }
    return AttendanceFailureClassifier.classify(
      error,
      college: college ?? _selectedCollege,
      stage: AttendanceFetchStage.error,
    );
  }

  void _openFailureReport([AttendanceFailure? override]) {
    final failure = override ?? _lastFailure;
    if (failure == null || !mounted) return;
    unawaited(
      showAttendanceFailureReportDialog(
        context,
        failure: failure,
        onRetry: _savedCredentials == null ? null : _refresh,
        onEditCredentials: () {
          if (!mounted) return;
          setState(() => _state = _AttendanceViewState.initial);
        },
      ),
    );
  }

  String _syncFailedBadgeLabel(AttendanceFailure? failure) {
    if (failure == null) return 'Sync failed • Report';
    return switch (failure.category) {
      AttendanceErrorCategory.noInternet => 'Offline • Report',
      AttendanceErrorCategory.invalidCredentials => 'Auth failed • Report',
      AttendanceErrorCategory.portalTimeout => 'Timed out • Report',
      AttendanceErrorCategory.serverError => 'Server error • Report',
      _ => 'Sync failed • Report',
    };
  }

  /// Directly fetches fresh attendance from college portal in background.
  /// Updates screen immediately on success. If failed, preserves cached data and flags portal as down.
  Future<void> _fetchAttendanceLive({
    required String rollNumber,
    required String password,
    required String college,
    _AttendanceRangeMode mode = _AttendanceRangeMode.tillNow,
    bool showPopupOnFailure = false,
  }) async {
    final trimmedRoll = rollNumber.trim();
    if (trimmedRoll.isEmpty || password.isEmpty) {
      return;
    }
    if (_isSyncingLive || _isFetchingInitial) {
      return;
    }

    final reqId = ++_fetchUiRequestId;

    if (mounted) {
      setState(() {
        _isSyncingLive = true;
        _portalDown = false;
        _lastFailure = null;
      });
    }

    try {
      final isAcet = college == 'acet' || college == 'aec';
      final serviceMode = isAcet
          ? (mode == _AttendanceRangeMode.tillNow
                ? AttendanceRangeMode.tillNow
                : AttendanceRangeMode.period)
          : AttendanceRangeMode.period;

      final result = await AttendanceService.fetchAttendance(
        trimmedRoll,
        password,
        college: college,
        mode: serviceMode,
        forceLive: true,
      );

      if (!mounted || reqId != _fetchUiRequestId) {
        return;
      }

      _savedCredentials = {
        'rollNumber': trimmedRoll,
        'password': password,
        'college': college,
      };

      final isOver100 = AttendanceRankingService.isInvalidOver100(result);
      if (isOver100) {
        unawaited(AttendanceRankingService.clearUserRankingData());
      } else if (result['fromCache'] != true &&
          result['attendanceUnavailable'] != true) {
        unawaited(
          AttendanceHistoryService.recordSnapshot(trimmedRoll, result).then((_) {
            _refreshTodayPoints(trimmedRoll);
          }),
        );
      }

      // SUCCESS: Immediately update values on the screen!
      setState(() {
        _captureIncreaseBaseline(_attendanceData, result);
        _attendanceData = result;
        _isFromCache = false;
        _lastSyncTime = DateTime.now();
        _cacheAgeLabel = 'just now';
        _isSyncingLive = false;
        _portalDown = false;
        _lastFailure = null;
        _state = _AttendanceViewState.loaded;
      });
      if (result['fromCache'] != true &&
          result['attendanceUnavailable'] != true) {
        unawaited(WaveHaptics.smoothSuccess());
      }
      _ensureRankingLoaded(force: true);
    } catch (e) {
      debugPrint('[AttendanceScreen] live fetch failed: $e');
      if (!mounted || reqId != _fetchUiRequestId) {
        return;
      }

      final failure = _toAttendanceFailure(e, college: college);
      final message = failure.summary;
      if (_attendanceData != null) {
        // Keep previous cached attendance on screen and mark portal as down!
        // Also check if academic insights were saved in cache during the attempt!
        final cached = await AttendanceCacheService.load(trimmedRoll);
        if (!mounted || reqId != _fetchUiRequestId) return;
        setState(() {
          _isSyncingLive = false;
          _portalDown = true;
          _lastFailure = failure;
          if (cached?.data['academicInsights'] != null && _attendanceData != null) {
            _attendanceData = <String, dynamic>{
              ..._attendanceData!,
              'academicInsights': cached!.data['academicInsights'],
            };
          }
        });
        if (showPopupOnFailure && mounted) {
          _openFailureReport(failure);
        }
      } else {
        // No previous data exists: try loading cache
        final cached = await AttendanceCacheService.load(trimmedRoll);
        if (!mounted || reqId != _fetchUiRequestId) return;
        if (cached != null) {
          setState(() {
            _attendanceData = cached.data;
            _isFromCache = true;
            _lastSyncTime = cached.cachedAt;
            _cacheAgeLabel = cached.ageLabel;
            _isSyncingLive = false;
            _portalDown = true;
            _lastFailure = failure;
            _state = _AttendanceViewState.loaded;
          });
          if (showPopupOnFailure && mounted) {
            _openFailureReport(failure);
          }
        } else {
          setState(() {
            _errorMessage = message;
            _lastFailure = failure;
            _state = _AttendanceViewState.error;
            _isSyncingLive = false;
            _portalDown = true;
          });
          if (showPopupOnFailure && mounted) {
            _openFailureReport(failure);
          }
        }
      }
    }
  }

  Future<void> _fetchAttendance({
    required String rollNumber,
    required String password,
    required String college,
    required bool saveCredentials,
    required bool keepFormOnFailure,
    _AttendanceRangeMode mode = _AttendanceRangeMode.tillNow,
    bool showPopupOnFailure = false,
  }) async {
    final trimmedRoll = rollNumber.trim();
    if (trimmedRoll.isEmpty || password.isEmpty) {
      showUtopiaSnackBar(
        context,
        message: 'Enter your roll number and portal password',
        tone: UtopiaSnackBarTone.error,
      );
      return;
    }

    if (_isFetchingInitial || _isSyncingLive) {
      return;
    }

    final reqId = ++_fetchUiRequestId;
    _isFetchingInitial = true;

    setState(() {
      _errorMessage = null;
      _lastFailure = null;
      _state = _AttendanceViewState.loading;
    });

    try {
      if (saveCredentials) {
        final prevRoll = (_savedCredentials?['rollNumber'] ?? '').trim().toUpperCase();
        final prevCollege = (_savedCredentials?['college'] ?? '').trim().toLowerCase();
        if (prevRoll != trimmedRoll.toUpperCase() ||
            prevCollege != college.toLowerCase()) {
          await AttendanceService.clearSessionCache();
          if (!mounted || reqId != _fetchUiRequestId) {
            return;
          }
        }
      }

      final isAcet = college == 'acet' || college == 'aec';
      final serviceMode = isAcet
          ? (mode == _AttendanceRangeMode.tillNow
                ? AttendanceRangeMode.tillNow
                : AttendanceRangeMode.period)
          : AttendanceRangeMode.period;

      final result = await AttendanceService.fetchAttendance(
        trimmedRoll,
        password,
        college: college,
        mode: serviceMode,
        forceLive: true,
      );

      if (!mounted || reqId != _fetchUiRequestId) {
        return;
      }

      if (saveCredentials) {
        await SecureStorageService.saveCredentials(
          trimmedRoll,
          password,
          college,
        );
      }

      _savedCredentials = {
        'rollNumber': trimmedRoll,
        'password': password,
        'college': college,
      };
      final isOver100 = AttendanceRankingService.isInvalidOver100(result);
      if (isOver100) {
        unawaited(AttendanceRankingService.clearUserRankingData());
      } else if (result['fromCache'] != true &&
          result['attendanceUnavailable'] != true) {
        unawaited(
          AttendanceHistoryService.recordSnapshot(trimmedRoll, result).then((_) {
            _refreshTodayPoints(trimmedRoll);
          }),
        );
      }
      if (!mounted || reqId != _fetchUiRequestId) {
        return;
      }
      // If newly fetched attendance has empty subjects, preserve existing records!
      final newSubjects = (result['subjects'] as List?) ?? [];
      final existingData = _attendanceData;
      final existingSubjects = (existingData?['subjects'] as List?) ?? [];

      Map<String, dynamic> finalData = result;
      bool isPreservedFromCache = result['fromCache'] as bool? ?? false;

      if (newSubjects.isEmpty && existingSubjects.isNotEmpty) {
        finalData = Map<String, dynamic>.from(existingData!);
        finalData['academicInsights'] = result['academicInsights'] ?? existingData['academicInsights'];
        finalData['attendanceUnavailable'] = true;
        isPreservedFromCache = true;
      } else if (newSubjects.isEmpty) {
        final cached = await AttendanceCacheService.load(trimmedRoll);
        if (cached != null && (cached.data['subjects'] as List? ?? []).isNotEmpty) {
          finalData = Map<String, dynamic>.from(cached.data);
          finalData['academicInsights'] = result['academicInsights'] ?? cached.data['academicInsights'];
          finalData['attendanceUnavailable'] = true;
          isPreservedFromCache = true;
        }
      }

      if (!mounted || reqId != _fetchUiRequestId) {
        return;
      }

      _isFetchingInitial = false;
      setState(() {
        _captureIncreaseBaseline(_attendanceData, finalData);
        _attendanceData = finalData;
        _isFromCache = isPreservedFromCache;
        _cacheAgeLabel = finalData['cacheAgeLabel'] as String? ?? 'just now';
        _lastSyncTime = DateTime.now();
        _isSyncingLive = false;
        _portalDown = false;
        _state = _AttendanceViewState.loaded;
      });
      if (!isPreservedFromCache &&
          finalData['attendanceUnavailable'] != true) {
        unawaited(WaveHaptics.smoothSuccess());
      }
      _ensureRankingLoaded(force: true);
    } catch (e) {
      if (!mounted || reqId != _fetchUiRequestId) {
        return;
      }
      _isFetchingInitial = false;
      final failure = _toAttendanceFailure(e, college: college);
      final message = failure.summary;

      // Check if cache exists for this student!
      final cached = await AttendanceCacheService.load(trimmedRoll);
      if (!mounted || reqId != _fetchUiRequestId) {
        return;
      }
      if (cached != null) {
        setState(() {
          _attendanceData = cached.data;
          _isFromCache = true;
          _lastSyncTime = cached.cachedAt;
          _cacheAgeLabel = cached.ageLabel;
          _isSyncingLive = false;
          _portalDown = true;
          _lastFailure = failure;
          _state = _AttendanceViewState.loaded;
        });
        if (mounted) {
          if (showPopupOnFailure || keepFormOnFailure) {
            _openFailureReport(failure);
          } else {
            showUtopiaSnackBar(
              context,
              message: '${failure.title}. Showing saved attendance.',
              tone: UtopiaSnackBarTone.info,
              actionLabel: 'Details',
              onActionPressed: () => _openFailureReport(failure),
            );
          }
        }
        return;
      }

      if (keepFormOnFailure) {
        if (!mounted) return;
        setState(() {
          _lastFailure = failure;
          _state = _AttendanceViewState.initial;
        });
        _openFailureReport(failure);
        return;
      }

      setState(() {
        _errorMessage = message;
        _lastFailure = failure;
        _state = _AttendanceViewState.error;
      });
      if (showPopupOnFailure && mounted) {
        _openFailureReport(failure);
      }
    }
  }

  Future<void> _cancelCurrentConnect() async {
    _fetchUiRequestId += 1;
    _isFetchingInitial = false;
    _isSyncingLive = false;
    final activeRoll =
        (_savedCredentials?['rollNumber'] ?? _rollController.text).trim();
    unawaited(
      AttendanceService.clearSessionCache(
        rollNumber: activeRoll.isEmpty ? null : activeRoll,
      ),
    );
    if (!mounted) return;
    setState(() {
      _errorMessage = null;
      _lastFailure = null;
      _state = _attendanceData != null
          ? _AttendanceViewState.loaded
          : _AttendanceViewState.initial;
    });
  }

  Future<void> _refresh() async {
    final credentials = _savedCredentials;
    if (credentials == null) {
      return;
    }
    if (_isSyncingLive || _isFetchingInitial) {
      return;
    }
    final timetable = await UserTimetableService.getTimetable();
    if (mounted) {
      setState(() {
        _userTimetable = timetable;
        _todayAttendanceFuture = null;
        _todayAttendanceDateKey = null;
        _calendarFutures.clear();
      });
    }

    // If attendance data is already displayed, refresh in background without full-screen loading!
    if (_attendanceData != null) {
      await _fetchAttendanceLive(
        rollNumber: credentials['rollNumber'] ?? '',
        password: credentials['password'] ?? '',
        college: credentials['college'] ?? 'aus',
        mode: _AttendanceRangeMode.tillNow,
        showPopupOnFailure: true,
      );
    } else {
      await _fetchAttendance(
        rollNumber: credentials['rollNumber'] ?? '',
        password: credentials['password'] ?? '',
        college: credentials['college'] ?? 'aus',
        saveCredentials: false,
        keepFormOnFailure: false,
        mode: _AttendanceRangeMode.tillNow,
        showPopupOnFailure: true,
      );
    }
  }

  Future<void> _loadCachedAttendance() async {
    final roll = _savedCredentials?['rollNumber'] ?? _rollController.text.trim();
    if (roll.isEmpty) return;

    final cached = await AttendanceCacheService.load(roll);
    if (cached != null && mounted) {
      setState(() {
        _attendanceData = cached.data;
        _isFromCache = true;
        _lastSyncTime = cached.cachedAt;
        _cacheAgeLabel = cached.ageLabel;
        _state = _AttendanceViewState.loaded;
      });
    } else if (mounted) {
      showUtopiaSnackBar(
        context,
        message: 'No saved offline attendance found for $roll',
        tone: UtopiaSnackBarTone.info,
      );
    }
  }

  String _formatSyncTimeLabel() {
    final time = _lastSyncTime;
    if (time == null) {
      if (_cacheAgeLabel != null && _cacheAgeLabel!.isNotEmpty) {
        return _cacheAgeLabel!;
      }
      return 'earlier';
    }

    final now = DateTime.now();
    final diff = now.difference(time);

    final hour = time.hour > 12 ? time.hour - 12 : (time.hour == 0 ? 12 : time.hour);
    final minute = time.minute.toString().padLeft(2, '0');
    final period = time.hour >= 12 ? 'PM' : 'AM';
    final timeStr = '$hour:$minute $period';

    if (diff.inMinutes < 1) {
      return 'just now';
    }

    if (diff.inMinutes < 30) {
      return '${diff.inMinutes} min ago';
    }

    final isSameDay = time.year == now.year && time.month == now.month && time.day == now.day;
    if (isSameDay) {
      return timeStr;
    }

    final yesterday = now.subtract(const Duration(days: 1));
    final isYesterday = time.year == yesterday.year && time.month == yesterday.month && time.day == yesterday.day;
    if (isYesterday) {
      return 'Yesterday, $timeStr';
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
    return '${months[time.month - 1]} ${time.day}';
  }

  String _liveSyncText(
    AttendanceFetchStatus? status, {
    required String fallback,
  }) {
    if (status == null || status.stage == AttendanceFetchStage.idle) {
      return fallback;
    }
    final activeRoll =
        (_savedCredentials?['rollNumber'] ?? _rollController.text)
            .trim()
            .toUpperCase();
    final statusRoll = (status.rollNumber ?? '').trim().toUpperCase();
    if (activeRoll.isNotEmpty &&
        statusRoll.isNotEmpty &&
        statusRoll != activeRoll) {
      return fallback;
    }
    return status.message;
  }

  Widget _buildTopSyncBar() {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<AttendanceFetchStatus?>(
      valueListenable: AttendanceService.liveStatusNotifier,
      builder: (context, liveStatus, _) {
        final String label;
        final Color color;

        if (_isSyncingLive) {
          label = _liveSyncText(liveStatus, fallback: 'Syncing');
          color = (liveStatus?.isSuccessMilestone ?? false)
              ? AttendanceColors.safe(cs)
              : cs.primary;
        } else if (_portalDown) {
          label = _syncFailedBadgeLabel(_lastFailure);
          color = cs.error;
        } else if (!_isFromCache &&
            _lastSyncTime != null &&
            DateTime.now().difference(_lastSyncTime!).inMinutes < 2) {
          label = 'Synced just now';
          color = cs.onSurfaceVariant;
        } else {
          label = 'Sync';
          color = cs.onSurfaceVariant;
        }

        final indicator = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _isSyncingLive
              ? null
              : (_portalDown && _lastFailure != null
                  ? () => _openFailureReport()
                  : _refresh),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (_isSyncingLive) ...[
                  M3ExpressiveShapeLoader(
                    size: 16,
                    showContainer: false,
                    color: color,
                  ),
                  const SizedBox(width: 8),
                ] else if (_portalDown) ...[
                  Icon(
                    Icons.info_outline_rounded,
                    size: 14,
                    color: color,
                  ),
                  const SizedBox(width: 5),
                ],
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: Text(
                    label,
                    key: ValueKey<String>(label),
                    style: GoogleFonts.inter(
                      color: color,
                      fontSize: 12.5,
                      fontWeight: (_isSyncingLive || _portalDown)
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
          child: Align(
            alignment: Alignment.centerRight,
            child: indicator,
          ),
        );
      },
    );
  }

  Future<void> _disconnect() async {
    final shouldDisconnect = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: U.card,
        title: Text(
          'Disconnect portal',
          style: GoogleFonts.outfit(color: U.text, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Remove your attendance credentials from this device?',
          style: GoogleFonts.outfit(color: U.sub, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Cancel', style: GoogleFonts.outfit(color: U.sub)),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: U.red.withValues(alpha: 0.16),
              foregroundColor: U.red,
            ),
            child: Text(
              'Disconnect',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (shouldDisconnect != true) {
      return;
    }

    _fetchUiRequestId += 1;
    _isSyncingLive = false;
    _isFetchingInitial = false;
    _isSyncingMarks = false;
    final roll = _savedCredentials?['rollNumber'] ?? '';
    await AttendanceService.clearSessionCache(rollNumber: roll);
    await SecureStorageService.clearCredentials();
    if (roll.isNotEmpty) {
      unawaited(AttendanceCacheService.clear(roll));
      unawaited(AttendanceHistoryService.clearHistory(roll));
    }
    unawaited(AttendanceRankingService.clearUserRankingData());
    if (!mounted) {
      return;
    }
    setState(() {
      _savedCredentials = null;
      _attendanceData = null;
      _errorMessage = null;
      _lastFailure = null;
      _portalDown = false;
      _isFromCache = false;
      _cacheAgeLabel = null;
      _rollController.clear();
      _passwordController.clear();
      _selectedCollege = 'aus';
      _state = _AttendanceViewState.initial;
      _todayAttendanceFuture = null;
      _todayAttendanceDateKey = null;
      _todayPointsFuture = null;
      _todayPointsRoll = null;
      _comparisonFuture = null;
      _comparisonKey = null;
      _rankingFuture = null;
      _rankingRequestKey = null;
      _showAllTrendSubjects = false;
      _calendarFutures.clear();
    });
  }

  Widget _buildThreeDotsMenu() {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: 'More options',
      icon: Icon(
        Icons.more_vert_rounded,
        color: _isClassicUi ? U.text : cs.onSurface,
      ),
      onPressed: () {
        HapticFeedback.selectionClick();
        _showMoreOptionsSheet();
      },
    );
  }

  Future<void> _showMoreOptionsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final hasData = _attendanceData != null;
        final hasSavedCreds = _savedCredentials != null;
        final supportsMarks = _selectedCollege == 'aus' ||
            _selectedCollege == 'acet' ||
            _selectedCollege == 'aec';

        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            return Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
              ),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (hasData) ...[
                        _SheetOptionRow(
                          icon: Icons.sync_rounded,
                          title: _isSyncingLive ? 'Sync in progress' : 'Sync All Data',
                          onTap: () {
                            Navigator.pop(ctx);
                            if (!_isSyncingLive && !_isFetchingInitial) {
                              _refresh();
                            }
                          },
                        ),
                        if (supportsMarks)
                          _SheetOptionRow(
                            icon: Icons.school_outlined,
                            title: 'Sync Marks Only',
                            onTap: () {
                              Navigator.pop(ctx);
                              _refreshMarksOnly();
                            },
                          ),
                        _SheetOptionRow(
                          icon: Icons.today_rounded,
                          title: "Today's Attendance",
                          onTap: () {
                            Navigator.pop(ctx);
                            _showTodaySheet();
                          },
                        ),
                        _SheetOptionRow(
                          icon: Icons.summarize_outlined,
                          title: 'Total Attendance',
                          onTap: () {
                            Navigator.pop(ctx);
                            if (_attendanceData != null &&
                                _savedCredentials != null) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => TotalAttendanceScreen(
                                    attendanceData: _attendanceData!,
                                    credentials: _savedCredentials!,
                                  ),
                                ),
                              );
                            } else {
                              showUtopiaSnackBar(
                                context,
                                message:
                                    'Connect to portal to view total summary',
                                tone: UtopiaSnackBarTone.info,
                              );
                            }
                          },
                        ),
                        Divider(
                          height: 16,
                          indent: 12,
                          endIndent: 12,
                          color: cs.outlineVariant.withValues(alpha: 0.25),
                        ),
                      ],
                      _SheetOptionRow(
                        icon: Icons.today_outlined,
                        title: 'Show Today Button',
                        trailing: Switch.adaptive(
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          value: _showTodayButton,
                          onChanged: (val) {
                            HapticFeedback.selectionClick();
                            setSheetState(() {});
                            unawaited(_toggleShowTodayButton(val));
                          },
                        ),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          final next = !_showTodayButton;
                          setSheetState(() {});
                          unawaited(_toggleShowTodayButton(next));
                        },
                      ),
                      _SheetOptionRow(
                        icon: Icons.track_changes_outlined,
                        title: 'Attendance Target',
                        trailingText: '$_targetPercentage%',
                        onTap: () {
                          Navigator.pop(ctx);
                          _showTargetSelectionDialog();
                        },
                      ),
                      _SheetOptionRow(
                        icon: Icons.palette_outlined,
                        title: 'Coloured Mode',
                        trailing: Switch.adaptive(
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          value: _isColoredMode,
                          onChanged: (val) {
                            HapticFeedback.selectionClick();
                            setSheetState(() {});
                            unawaited(_toggleColoredMode(val));
                          },
                        ),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          final next = !_isColoredMode;
                          setSheetState(() {});
                          unawaited(_toggleColoredMode(next));
                        },
                      ),
                      _SheetOptionRow(
                        icon: Icons.leaderboard_outlined,
                        title: 'Class Ranking',
                        trailing: Switch.adaptive(
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          value: _isRankingEnabled,
                          onChanged: (val) {
                            HapticFeedback.selectionClick();
                            setSheetState(() {});
                            unawaited(_toggleRankingEnabled(val));
                          },
                        ),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          final next = !_isRankingEnabled;
                          setSheetState(() {});
                          unawaited(_toggleRankingEnabled(next));
                        },
                      ),
                      _SheetOptionRow(
                        icon: Icons.dashboard_customize_outlined,
                        title: 'Attendance UI',
                        trailingText: _isClassicUi ? 'Classic' : 'Minimal',
                        onTap: () {
                          Navigator.pop(ctx);
                          _showUiStylePickerSheet();
                        },
                      ),
                      ValueListenableBuilder<AttendanceIncreaseTransition>(
                        valueListenable:
                            AttendanceIncreasePrefs.transitionNotifier,
                        builder: (_, selectedAnim, _) {
                          return _SheetOptionRow(
                            icon: Icons.animation_rounded,
                            title: 'Number Animation',
                            trailingText: selectedAnim.shortLabel,
                            onTap: () {
                              Navigator.pop(ctx);
                              final overall = (_attendanceData?['overallPercentage']
                                      as num?)
                                  ?.toDouble();
                              showAttendanceAnimationStyleSheet(
                                context,
                                sampleCurrentPercentage:
                                    (overall != null && overall > 0)
                                        ? overall
                                        : null,
                              );
                            },
                          );
                        },
                      ),
                      if (hasSavedCreds)
                        _SheetOptionRow(
                          icon: Icons.badge_outlined,
                          title: 'Connected Account',
                          trailingText: _savedCredentials?['rollNumber'] ?? '',
                          onTap: () {
                            Navigator.pop(ctx);
                            _showAccountInfoDialog();
                          },
                        ),
                      Divider(
                        height: 16,
                        indent: 12,
                        endIndent: 12,
                        color: cs.outlineVariant.withValues(alpha: 0.25),
                      ),
                      _SheetOptionRow(
                        icon: Icons.logout_rounded,
                        title: 'Log out',
                        isDestructive: true,
                        onTap: () {
                          Navigator.pop(ctx);
                          _disconnect();
                        },
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showTargetSelectionDialog() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final isDark = appThemeNotifier.value.isDark;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              decoration: BoxDecoration(
                color: isDark ? U.surfaceContainerHigh : U.surfaceContainer,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border.all(
                  color: U.outlineVariant.withValues(alpha: 0.25),
                  width: 0.8,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: U.outlineVariant.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: U.primary.withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.track_changes_rounded, color: U.primary, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Attendance Target',
                              style: GoogleFonts.outfit(
                                color: U.text,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              'Select your minimum safe percentage threshold',
                              style: GoogleFonts.outfit(
                                color: U.sub,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  _buildTargetOption(
                    percentage: 75,
                    title: '75% (Default Target)',
                    subtitle: 'Standard university requirement. Safe from condonation.',
                    isSelected: _targetPercentage == 75,
                    onTap: () {
                      _setTarget(0.75);
                      Navigator.pop(ctx);
                    },
                  ),
                  const SizedBox(height: 10),
                  _buildTargetOption(
                    percentage: 65,
                    title: '65% (Condonation Target)',
                    subtitle: 'Minimum margin allowed with medical certificate / condonation.',
                    isSelected: _targetPercentage == 65,
                    onTap: () {
                      _setTarget(0.65);
                      Navigator.pop(ctx);
                    },
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? U.surfaceContainerLowest.withValues(alpha: 0.5)
                          : U.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: U.outlineVariant.withValues(alpha: 0.25),
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: U.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(Icons.palette_rounded, color: U.primary, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Coloured Attendance',
                                style: GoogleFonts.outfit(
                                  color: U.text,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                '<65% Red | 65-75% Yellow | >75% Normal',
                                style: GoogleFonts.outfit(
                                  color: U.sub,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch.adaptive(
                          value: _isColoredMode,
                          onChanged: (val) {
                            setModalState(() {
                              _isColoredMode = val;
                            });
                            _toggleColoredMode(val);
                          },
                          activeColor: U.primary,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTargetOption({
    required int percentage,
    required String title,
    required String subtitle,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final isDark = appThemeNotifier.value.isDark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isSelected
              ? U.primary.withValues(alpha: 0.10)
              : (isDark ? U.surfaceContainerLowest.withValues(alpha: 0.5) : U.surfaceContainerLowest),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? U.primary : U.outlineVariant.withValues(alpha: 0.25),
            width: isSelected ? 1.4 : 0.8,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: isSelected ? U.primary : U.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: Text(
                  '$percentage%',
                  style: GoogleFonts.outfit(
                    color: isSelected ? U.bg : U.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.outfit(
                      color: U.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: GoogleFonts.outfit(
                      color: U.sub,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              isSelected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              color: isSelected ? U.primary : U.sub,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }

  void _showAccountInfoDialog() {
    final roll = _savedCredentials?['rollNumber'] ?? _rollController.text.trim();
    final college = (_selectedCollege == 'aec' ? 'ACET' : _selectedCollege).toUpperCase();
    final lastTime = _formatSyncTimeLabel();
    final overall = (_attendanceData?['overallPercentage'] as num?)?.toDouble();
    final cgpa = (_attendanceData?['academicInsights']?['cgpa'] as num?)?.toDouble();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: U.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: U.primary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.badge_rounded, color: U.primary, size: 22),
            ),
            const SizedBox(width: 12),
            Text(
              'Connected Account',
              style: GoogleFonts.outfit(
                color: U.text,
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildInfoRow('Roll Number', roll),
            const SizedBox(height: 10),
            _buildInfoRow('College', college),
            const SizedBox(height: 10),
            _buildInfoRow('Last Synced', lastTime),
            if (overall != null) ...[
              const SizedBox(height: 10),
              _buildInfoRow('Attendance', '${overall.toStringAsFixed(1)}%'),
            ],
            if (cgpa != null) ...[
              const SizedBox(height: 10),
              _buildInfoRow('CGPA', cgpa.toStringAsFixed(2)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close', style: GoogleFonts.outfit(color: U.primary, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: GoogleFonts.robotoFlex(
            color: U.sub,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        Text(
          value,
          style: GoogleFonts.outfit(
            color: U.text,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Future<void> _refreshMarksOnly() async {
    if (_isSyncingMarks || _isSyncingLive || _isFetchingInitial) return;
    final credentials = _savedCredentials;
    if (credentials == null) return;
    final roll = credentials['rollNumber'] ?? '';
    final pwd = credentials['password'] ?? '';
    final college = credentials['college'] ?? _selectedCollege;

    if (roll.isEmpty || pwd.isEmpty) return;

    _isSyncingMarks = true;
    showUtopiaSnackBar(
      context,
      message: 'Syncing academic marks from ${college.toUpperCase()} portal...',
      tone: UtopiaSnackBarTone.info,
    );

    try {
      final marks = await AttendanceService.fetchMarksOnly(roll, pwd, college: college);
      if (marks != null && mounted) {
        setState(() {
          if (_attendanceData != null) {
            _attendanceData!['academicInsights'] = marks;
          }
        });
        showUtopiaSnackBar(
          context,
          message: 'Academic marks updated successfully',
          tone: UtopiaSnackBarTone.success,
        );
      } else if (!_isSyncingLive && !_isFetchingInitial) {
        unawaited(_fetchAttendanceLive(
          rollNumber: roll,
          password: pwd,
          college: college,
        ));
      }
    } catch (_) {
      if (!_isSyncingLive && !_isFetchingInitial) {
        unawaited(_fetchAttendanceLive(
          rollNumber: roll,
          password: pwd,
          college: college,
        ));
      }
    } finally {
      _isSyncingMarks = false;
    }
  }

  TextStyle _insightFont({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
  }) {
    if (_isClassicUi) {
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

  BoxDecoration _insightCardDecoration(
    BuildContext context, {
    Color? borderColor,
    double radius = 20,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isDark = appThemeNotifier.value.isDark;
    return BoxDecoration(
      color: AttendanceColors.cardSurface(
        cs,
        darkSurface: _isClassicUi ? U.surfaceContainerHigh : cs.surfaceContainer,
      ),
      borderRadius: BorderRadius.circular(radius),
      border: _isClassicUi || !isDark
          ? Border.all(
              color: borderColor ??
                  AttendanceColors.cardBorderColor(
                    cs,
                    isClassic: _isClassicUi,
                    customBorder: U.outlineVariant,
                  ),
              width: _isClassicUi ? 0.7 : 0.8,
            )
          : null,
      boxShadow: AttendanceColors.cardShadow(cs),
    );
  }

  Color _insightDividerColor(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return (_isClassicUi ? U.outlineVariant : cs.outlineVariant)
        .withValues(alpha: 0.25);
  }

  // ── Academic Insights Section (AUS & ACET Portal) ──
  Widget _buildAcademicInsightsSection(Map<String, dynamic> data) {
    final academic = data['academicInsights'] as Map<String, dynamic>?;
    final cs = Theme.of(context).colorScheme;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 10),
          child: Text(
            _isClassicUi ? 'ACADEMICS' : 'Academics',
            style: _insightFont(
              color: _isClassicUi ? U.dim : textSub,
              fontSize: _isClassicUi ? 10.5 : 12.5,
              fontWeight: FontWeight.w700,
              letterSpacing: _isClassicUi ? 1.1 : 0.2,
            ),
          ),
        ),
        if (academic == null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: _insightCardDecoration(context),
            child: Row(
              children: [
                Icon(Icons.school_outlined, color: textSub, size: 18),
                const SizedBox(width: 10),
                Text(
                  _isSyncingLive ? 'Fetching marks...' : 'Marks unavailable',
                  style: _insightFont(
                    color: textSub,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          )
        else ...[
          _buildCgpaOverviewCard(academic),
          if ((academic['semesters'] as List<dynamic>? ?? []).isNotEmpty) ...[
            const SizedBox(height: 12),
            _buildSemestersBreakdown(academic),
          ],
        ],
      ],
    ).animate().fadeIn(duration: 220.ms);
  }

  Widget _buildCgpaOverviewCard(Map<String, dynamic> academic) {
    final cs = Theme.of(context).colorScheme;
    final isDark = appThemeNotifier.value.isDark;
    final textPrimary = _isClassicUi ? U.text : cs.onSurface;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;
    final accent = _isClassicUi ? U.primary : cs.primary;

    final cgpa = (academic['cgpa'] as num?)?.toDouble() ?? 0.0;
    final passed = (academic['passed'] as num?)?.toInt() ?? 0;
    final failed = (academic['failed'] as num?)?.toInt() ?? 0;
    final credits = (academic['credits'] ?? '').toString().trim();
    final pct = (academic['percentage'] ?? '').toString().trim();

    final semesters = (academic['semesters'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final sgpas = semesters
        .map((s) => (s['sgpa'] as num?)?.toDouble() ?? 0.0)
        .toList();
    final double delta = sgpas.length >= 2 ? sgpas.last - sgpas.first : 0.0;

    final metaParts = <String>[
      if (credits.isNotEmpty && credits != '0' && credits != '0.0')
        '$credits cr',
      if (pct.isNotEmpty && pct != '0' && pct != '0.0') '$pct%',
    ];

    return Container(
      decoration: _insightCardDecoration(context),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'CGPA',
                    style: _insightFont(
                      color: textSub,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        cgpa.toStringAsFixed(2),
                        style: _insightFont(
                          color: textPrimary,
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.8,
                          height: 1.0,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '/ 10',
                        style: _insightFont(
                          color: textSub,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const Spacer(),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$passed passed',
                        style: _insightFont(
                          color: textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        ' • ',
                        style: _insightFont(color: textSub, fontSize: 12),
                      ),
                      Text(
                        failed == 0
                            ? '0 backlogs'
                            : '$failed backlog${failed == 1 ? '' : 's'}',
                        style: _insightFont(
                          color: failed == 0 ? U.green : U.red,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  if (metaParts.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      metaParts.join(' • '),
                      style: _insightFont(
                        color: textSub,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (sgpas.length >= 2) ...[
            const SizedBox(height: 14),
            Divider(height: 1, thickness: 0.6, color: _insightDividerColor(context)),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  'SGPA trend',
                  style: _insightFont(
                    color: textSub,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: (delta >= 0 ? U.green : U.red).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(2)}',
                    style: _insightFont(
                      color: delta >= 0 ? U.green : U.red,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 118,
              width: double.infinity,
              child: CustomPaint(
                painter: _AcademicGrowthChartPainter(
                  sgpas: sgpas,
                  cgpa: cgpa,
                  primaryColor: accent,
                  textColor: textPrimary,
                  subTextColor: textSub,
                  gridColor: _insightDividerColor(context),
                  isDark: isDark,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSemestersBreakdown(Map<String, dynamic> academic) {
    final semesters = (academic['semesters'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    if (semesters.isEmpty) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final textPrimary = _isClassicUi ? U.text : cs.onSurface;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;
    final accent = _isClassicUi ? U.primary : cs.primary;
    final divColor = _insightDividerColor(context);

    return Container(
      decoration: _insightCardDecoration(context),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (int idx = 0; idx < semesters.length; idx++) ...[
            Builder(
              builder: (context) {
                final sem = semesters[idx];
                final title = sem['title'] as String? ?? 'Semester ${idx + 1}';
                final sgpa = (sem['sgpa'] as num?)?.toDouble() ?? 0.0;
                final credits = (sem['credits'] as String? ?? '').trim();
                final courses = (sem['courses'] as List<dynamic>? ?? [])
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList();
                final isExpanded = _expandedSemesters.contains(idx);

                String displayTitle = title;
                if (title.contains('Semester')) {
                  displayTitle = title.replaceAll('-', ' – ');
                }

                return Column(
                  children: [
                    InkWell(
                      onTap: courses.isEmpty
                          ? null
                          : () {
                              setState(() {
                                if (isExpanded) {
                                  _expandedSemesters.remove(idx);
                                } else {
                                  _expandedSemesters.add(idx);
                                }
                              });
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 13,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Center(
                                child: Text(
                                  'S${idx + 1}',
                                  style: _insightFont(
                                    color: accent,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    displayTitle,
                                    style: _insightFont(
                                      color: textPrimary,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    '${courses.length} subjects${credits.isNotEmpty ? ' • $credits cr' : ''}',
                                    style: _insightFont(
                                      color: textSub,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              sgpa.toStringAsFixed(2),
                              style: _insightFont(
                                color: accent,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(width: 3),
                            Text(
                              'SGPA',
                              style: _insightFont(
                                color: textSub,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (courses.isNotEmpty) ...[
                              const SizedBox(width: 4),
                              AnimatedRotation(
                                turns: isExpanded ? 0.5 : 0.0,
                                duration: const Duration(milliseconds: 180),
                                child: Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  color: textSub,
                                  size: 20,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (isExpanded && courses.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Divider(height: 1, thickness: 0.5, color: divColor),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                        child: Column(
                          children: [
                            for (int cIdx = 0; cIdx < courses.length; cIdx++) ...[
                              _buildCourseRow(courses[cIdx]),
                              if (cIdx < courses.length - 1)
                                Divider(height: 1, thickness: 0.4, color: divColor),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
            if (idx < semesters.length - 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Divider(height: 1, thickness: 0.5, color: divColor),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildCourseRow(Map<String, dynamic> c) {
    final cs = Theme.of(context).colorScheme;
    final textPrimary = _isClassicUi ? U.text : cs.onSurface;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;
    final accent = _isClassicUi ? U.primary : cs.primary;

    final name = c['courseName'] as String? ?? '';
    final grade = (c['grade'] as String? ?? '').trim();
    final points = (c['points'] as String? ?? '').trim();
    final credits = (c['credits'] as String? ?? '').trim();
    final isFail =
        grade == 'F' || (c['result'] ?? '').toString().toUpperCase() == 'FAIL';
    final isTop = grade == 'O' || grade == 'S' || grade == 'A';

    final gradeColor = isFail ? U.red : (isTop ? accent : textPrimary);
    final gradeBg = isFail
        ? U.red.withValues(alpha: 0.12)
        : (isTop
            ? accent.withValues(alpha: 0.10)
            : textSub.withValues(alpha: 0.08));

    final subParts = <String>[
      if (credits.isNotEmpty && credits != '0' && credits != '0.0')
        '$credits cr',
      if (isFail) 'Backlog',
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: gradeBg,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Center(
              child: Text(
                grade.isNotEmpty ? grade : '—',
                style: _insightFont(
                  color: gradeColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: _insightFont(
                    color: textPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subParts.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    subParts.join(' • '),
                    style: _insightFont(
                      color: isFail ? U.red : textSub,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            isFail ? '0 pts' : '${points.isNotEmpty ? points : '—'} pts',
            style: _insightFont(
              color: isFail ? U.red : textSub,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  String _friendlyErrorMessage(Object error) {
    final message = error.toString().replaceFirst('Exception: ', '').trim();
    if (message.isEmpty) {
      return 'Something went wrong while fetching attendance';
    }
    return message;
  }

  Color _percentageColor(double value) {
    final cs = Theme.of(context).colorScheme;
    return AttendanceColors.statusForPercentage(
      cs,
      value,
      coloredMode: _isColoredMode,
      fallback: U.primary,
    );
  }

  IconData _subjectIcon(String subject) =>
      _resolveAttendanceSubjectIcon(subject, _userTimetable);

  String _headlineFor(double overall) {
    if (overall <= 0) {
      return 'Unavailable';
    }
    if (overall >= 85) {
      return 'Locked in';
    }
    if (overall >= _targetPercentage) {
      return 'On track';
    }
    if (overall >= (_targetPercentage - 10)) {
      return 'Recoverable';
    }
    return 'Needs attention';
  }

  int _missableClasses(int attended, int held) {
    if (held <= 0 || attended <= 0) {
      return 0;
    }
    return ((attended / _attendanceTarget) - held).floor().clamp(0, 9999);
  }

  int _classesNeededToRecover(int attended, int held) {
    if (held <= 0) {
      return 0;
    }
    final needed =
        ((_attendanceTarget * held) - attended) / (1 - _attendanceTarget);
    return needed.ceil().clamp(0, 9999);
  }

  String _heroStatusText(
    int belowTargetCount, {
    int totalSubjects = 1,
    double overall = 100,
    int errorGroupCount = 0,
  }) {
    if (totalSubjects == 0 || overall <= 0) {
      return 'Attendance records unavailable';
    }
    if (errorGroupCount > 0) {
      if (belowTargetCount > 0) {
        return '$belowTargetCount subject${belowTargetCount == 1 ? '' : 's'} need attention • $errorGroupCount error data';
      }
      if (totalSubjects == errorGroupCount) {
        return '$errorGroupCount duplicate group marked as error data';
      }
      return 'All valid subjects are on track • $errorGroupCount error data';
    }
    if (belowTargetCount > 0) {
      return '$belowTargetCount subject${belowTargetCount == 1 ? '' : 's'} need attention';
    }
    return 'All subjects are on track';
  }

  String _formatPortalDate(DateTime date) {
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    return '$day/$month/${date.year}';
  }

  Future<void> _showTodaySheet() async {
    debugPrint('[DEBUG][Attendance] _showTodaySheet called');
    final credentials = _savedCredentials;
    debugPrint(
      '[DEBUG][Attendance] credentials: ${credentials != null ? "found" : "null"}',
    );
    if (credentials == null) {
      return;
    }
    final now = DateTime.now();
    final todayLabel = _formatPortalDate(now);
    final portalDate = _formatPortalDateForPortal(now);
    debugPrint(
      '[DEBUG][Attendance] Today: label=$todayLabel, portalDate=$portalDate',
    );

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => _AttendanceDateSheet(
        title: 'Today',
        dateLabel: todayLabel,
        date: now,
        credentials: credentials,
        onRefresh: _refresh,
        portalDateLabel: portalDate,
        mode: _AttendanceRangeMode.period,
      ),
    );
    debugPrint('[DEBUG][Attendance] _showTodaySheet completed');
  }



  String _formatPortalDateForPortal(DateTime dt) {
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    return '$day-$month-${dt.year}';
  }

  String _formatDisplayDate(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final dateOnly = DateTime(date.year, date.month, date.day);

    if (dateOnly == today) {
      return 'Today';
    } else if (dateOnly == yesterday) {
      return 'Yesterday';
    } else {
      final months = [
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
      return '${months[date.month - 1]} ${date.day}, ${date.year}';
    }
  }

  @override
  Widget build(BuildContext context) {
    _maybePromptUiStyleChoice();
    final cs = Theme.of(context).colorScheme;
    final showLoadedActions = _state == _AttendanceViewState.loaded;
    final canPop = Navigator.canPop(context);
    final isDesktop = isDesktopLayout(context);
    final isInitial = _state == _AttendanceViewState.initial;
    return Scaffold(
      backgroundColor: (_isClassicUi && !isInitial)
          ? U.bg
          : cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: (_isClassicUi && !isInitial)
            ? U.bg
            : cs.surfaceContainerLowest,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: canPop ? 0 : (isDesktop ? 28 : 20),
        leading: canPop
            ? IconButton(
                icon: _isClassicUi
                    ? Icon(Icons.arrow_back_ios_new_rounded, color: U.text, size: 20)
                    : Icon(Icons.arrow_back_rounded, color: cs.onSurface),
                onPressed: () => Navigator.pop(context),
              )
            : null,
        title: isInitial
            ? null
            : (_isClassicUi
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Attendance',
                        style: GoogleFonts.outfit(
                          color: U.text,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        _portalDown
                            ? '${_lastFailure?.title ?? 'Sync failed'} • Showing cached'
                            : (_currentTabIndex == 2
                                ? 'Insights'
                                : (_currentTabIndex == 1
                                    ? 'What-If Simulator'
                                    : 'Overview')),
                        style: GoogleFonts.outfit(
                          color: _portalDown ? U.red : U.sub,
                          fontSize: 12,
                          fontWeight:
                              _portalDown ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                    ],
                  )
                : Text(
                    'Attendance',
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                    ),
                  )),
        actions: [
          if (_isClassicUi && showLoadedActions)
            IconButton(
              onPressed: _isSyncingLive ? null : _refresh,
              tooltip: _isSyncingLive ? 'Syncing' : 'Sync Portal Data',
              icon: Icon(
                Icons.sync_rounded,
                color: _isSyncingLive ? U.sub.withValues(alpha: 0.4) : U.text,
                size: 22,
              ),
            ),
          _buildThreeDotsMenu(),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        top: false,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 280),
          switchInCurve: M3Motion.emphasizedDecelerate,
          switchOutCurve: M3Motion.emphasizedAccelerate,
          child: switch (_state) {
            _AttendanceViewState.initial => _buildInitialState(),
            _AttendanceViewState.loading => _buildLoadingState(),
            _AttendanceViewState.loaded => _buildLoadedState(),
            _AttendanceViewState.error => _buildErrorState(),
          },
        ),
      ),
    );
  }

  Widget _buildInitialState() {
    return ConnectAttendanceView(
      key: const ValueKey('attendance_initial'),
      rollController: _rollController,
      passwordController: _passwordController,
      selectedCollege: _selectedCollege,
      isLoading: _state == _AttendanceViewState.loading,
      isClassicUi: _isClassicUi,
      onCollegeChanged: (college) {
        setState(() => _selectedCollege = college);
      },
      onSubmit: () => _fetchAttendance(
        rollNumber: _rollController.text,
        password: _passwordController.text,
        college: _selectedCollege,
        saveCredentials: true,
        keepFormOnFailure: false,
        showPopupOnFailure: true,
      ),
    );
  }

  Widget _buildLoadingState() {
    final cs = Theme.of(context).colorScheme;
    final campusLabel = _selectedCollege == 'aus' ? 'AUS' : 'ACET';
    return Center(
      key: const ValueKey('attendance_loading'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            M3ExpressiveShapeLoader(
              size: 72,
              color: cs.primary,
            ),
            const SizedBox(height: 20),
            Text(
              'Connecting to $campusLabel portal',
              style: GoogleFonts.inter(
                color: cs.onSurface,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 10),
            ValueListenableBuilder<AttendanceFetchStatus?>(
              valueListenable: AttendanceService.liveStatusNotifier,
              builder: (context, status, _) {
                final liveText = _liveSyncText(
                  status,
                  fallback: 'Syncing attendance and academic records',
                );
                final isSuccess = status?.isSuccessMilestone ?? false;
                final isRecovering =
                    status?.stage == AttendanceFetchStage.recovering;
                final isCaptcha =
                    status?.stage == AttendanceFetchStage.solvingCaptcha;

                final Color badgeColor;
                final IconData badgeIcon;
                if (isSuccess) {
                  badgeColor = AttendanceColors.safe(cs);
                  badgeIcon = Icons.check_circle_rounded;
                } else if (isRecovering) {
                  badgeColor = AttendanceColors.warning(cs);
                  badgeIcon = Icons.autorenew_rounded;
                } else if (isCaptcha) {
                  badgeColor = cs.primary;
                  badgeIcon = Icons.verified_user_outlined;
                } else {
                  badgeColor = cs.primary;
                  badgeIcon = Icons.sync_rounded;
                }

                return AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.15),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  ),
                  child: Container(
                    key: ValueKey<String>('${status?.stage.name}_$liveText'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: badgeColor.withValues(alpha: 0.25),
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(badgeIcon, size: 15, color: badgeColor),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            liveText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              color: isSuccess
                                  ? badgeColor
                                  : cs.onSurfaceVariant,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 22),
            FilledButton.tonalIcon(
              onPressed: _cancelCurrentConnect,
              icon: Icon(Icons.close_rounded, size: 17, color: cs.error),
              label: Text(
                'Cancel',
                style: GoogleFonts.inter(
                  color: cs.error,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: cs.errorContainer.withValues(alpha: 0.45),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAttendanceNotListedView() {
    final cs = Theme.of(context).colorScheme;
    final textPrimary = _isClassicUi ? U.text : cs.onSurface;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;
    final accent = _isClassicUi ? U.primary : cs.primary;

    return Center(
      key: const ValueKey('attendance_not_listed'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
          decoration: _insightCardDecoration(context, radius: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.event_busy_outlined,
                  color: accent,
                  size: 24,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Attendance is not listed currently',
                textAlign: TextAlign.center,
                style: _insightFont(
                  color: textPrimary,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'The portal returned invalid totals over 100%, which usually happens after a semester ends or during a portal update.',
                textAlign: TextAlign.center,
                style: _insightFont(
                  color: textSub,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: _isSyncingLive ? null : _refresh,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(
                  _isSyncingLive ? 'Checking…' : 'Refresh',
                  style: _insightFont(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoadedState() {
    final cs = Theme.of(context).colorScheme;
    final isDesktop = isDesktopLayout(context);
    final isNotListed = AttendanceRankingService.isInvalidOver100(_attendanceData);

    if (isNotListed) {
      return Scaffold(
        backgroundColor:
            _isClassicUi ? Colors.transparent : cs.surfaceContainerLowest,
        body: Column(
          children: [
            if (isDesktop)
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 4, 28, 8),
                    child: Row(
                      children: [
                        const Spacer(),
                        _buildTopSyncBar(),
                      ],
                    ),
                  ),
                ),
              )
            else
              _buildTopSyncBar(),
            Expanded(child: _buildAttendanceNotListedView()),
          ],
        ),
      );
    }

    final tabContent = AnimatedSwitcher(
      duration: Duration(milliseconds: _isClassicUi ? 240 : 220),
      child: () {
        switch (_currentTabIndex) {
          case 1:
            return AttendanceWhatIfTab(
              key: const ValueKey('attendance_what_if_tab'),
              attendanceData: _attendanceData,
              targetPercentage: _targetPercentage,
              isColoredMode: _isColoredMode,
              isClassicUi: _isClassicUi,
              onTargetChanged: (newTarget) => _setTarget(newTarget),
              onRefresh: _refresh,
            );
          case 2:
            return _buildInsightsTab();
          case 0:
          default:
            return _buildOverviewTab();
        }
      }(),
    );

    if (isDesktop) {
      return Scaffold(
        backgroundColor:
            _isClassicUi ? Colors.transparent : cs.surfaceContainerLowest,
        body: Column(
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1080),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 4, 28, 8),
                  child: Row(
                    children: [
                      _buildDesktopTabStrip(cs),
                      const Spacer(),
                      _buildTopSyncBar(),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: tabContent,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor:
          _isClassicUi ? Colors.transparent : cs.surfaceContainerLowest,
      extendBody: _isClassicUi,
      body: Column(
        children: [
          _buildTopSyncBar(),
          Expanded(child: tabContent),
        ],
      ),
      bottomNavigationBar: _buildBottomNavBar(),
    );
  }

  Widget _buildDesktopTabStrip(ColorScheme cs) {
    const tabs = ['Overview', 'What-If', 'Insights'];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: M3Shapes.fullRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < tabs.length; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                if (_currentTabIndex != i) {
                  setState(() => _currentTabIndex = i);
                }
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: _currentTabIndex == i ? cs.primary : Colors.transparent,
                  borderRadius: M3Shapes.fullRadius,
                ),
                child: Text(
                  tabs[i],
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: _currentTabIndex == i
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: _currentTabIndex == i
                        ? cs.onPrimary
                        : cs.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomNavBar() {
    if (_isClassicUi) {
      final isDark = appThemeNotifier.value.isDark;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(32),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: Container(
                height: 64,
                decoration: BoxDecoration(
                  color: isDark
                      ? U.surface.withValues(alpha: 0.55)
                      : U.surface.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(32),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.12)
                        : Colors.white.withValues(alpha: 0.6),
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black
                          .withValues(alpha: isDark ? 0.35 : 0.08),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                      spreadRadius: -2,
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildNavItem(
                      0,
                      Icons.donut_large_rounded,
                      Icons.donut_large_rounded,
                      'Overview',
                    ),
                    _buildNavItem(
                      1,
                      Icons.tune_rounded,
                      Icons.tune_rounded,
                      'What-If',
                    ),
                    _buildNavItem(
                      2,
                      Icons.bar_chart_rounded,
                      Icons.bar_chart_rounded,
                      'Insights',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(
          top: BorderSide(
            color: cs.outlineVariant.withValues(alpha: 0.45),
            width: 0.8,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 68,
          child: Row(
            children: [
              _buildNavItem(
                0,
                Icons.donut_large_outlined,
                Icons.donut_large_rounded,
                'Overview',
              ),
              _buildNavItem(
                1,
                Icons.tune_outlined,
                Icons.tune_rounded,
                'What-If',
              ),
              _buildNavItem(
                2,
                Icons.bar_chart_outlined,
                Icons.bar_chart_rounded,
                'Insights',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(
    int index,
    IconData icon,
    IconData activeIcon,
    String label,
  ) {
    final isSelected = _currentTabIndex == index;
    if (_isClassicUi) {
      final color = isSelected ? U.primary : U.sub;
      return Expanded(
        child: GestureDetector(
          onTap: () {
            HapticFeedback.lightImpact();
            if (_currentTabIndex != index) {
              setState(() => _currentTabIndex = index);
            }
          },
          behavior: HitTestBehavior.opaque,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(activeIcon, color: color, size: 24),
              const SizedBox(height: 4),
              Text(
                label,
                style: GoogleFonts.outfit(
                  color: color,
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              const SizedBox(height: 4),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: isSelected ? 12 : 0,
                height: 3,
                decoration: BoxDecoration(
                  color: U.primary,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.lightImpact();
          if (_currentTabIndex != index) {
            setState(() => _currentTabIndex = index);
          }
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              width: isSelected ? 58 : 36,
              height: 32,
              decoration: BoxDecoration(
                color: isSelected ? cs.primaryContainer : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Center(
                child: Icon(
                  isSelected ? activeIcon : icon,
                  size: 22,
                  color: isSelected
                      ? cs.onPrimaryContainer
                      : cs.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                color: isSelected ? cs.onSurface : cs.onSurfaceVariant,
                fontSize: 11.5,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<GroupedAttendanceSubject> _getProcessedSubjects(
    List<GroupedAttendanceSubject> groupedSubjects, {
    TodayOverviewSummary? todaySummary,
  }) {
    final list = List<GroupedAttendanceSubject>.from(groupedSubjects);

    switch (_selectedSortFilter) {
      case AttendanceFilterSort.defaultOrder:
        if (_selectedCollege == 'aus' &&
            todaySummary != null &&
            todaySummary.subjectChangesByKey.isNotEmpty) {
          final indexed = list.asMap().entries.toList();
          indexed.sort((a, b) {
            if (a.value.isErrorData != b.value.isErrorData) {
              return a.value.isErrorData ? 1 : -1;
            }
            if (a.value.isErrorData && b.value.isErrorData) {
              return a.key.compareTo(b.key);
            }
            final aKey = a.value.name.trim().toLowerCase();
            final bKey = b.value.name.trim().toLowerCase();
            final aChange = todaySummary.subjectChangesByKey[aKey];
            final bChange = todaySummary.subjectChangesByKey[bKey];
            final aInc = aChange != null && aChange.isIncreasedToday;
            final bInc = bChange != null && bChange.isIncreasedToday;
            if (aInc != bInc) return aInc ? -1 : 1;
            if (aInc && bInc) {
              final aTime = aChange.lastIncreasedAt;
              final bTime = bChange.lastIncreasedAt;
              if (aTime != null && bTime != null) {
                final cmp = bTime.compareTo(aTime);
                if (cmp != 0) return cmp;
              } else if (aTime != null) {
                return -1;
              } else if (bTime != null) {
                return 1;
              }
            }
            return a.key.compareTo(b.key);
          });
          return indexed.map((e) => e.value).toList();
        }
        return list;
      case AttendanceFilterSort.lowestFirst:
        list.sort((a, b) {
          if (a.isErrorData != b.isErrorData) {
            return a.isErrorData ? 1 : -1;
          }
          return a.percentage.compareTo(b.percentage);
        });
        return list;
      case AttendanceFilterSort.highestFirst:
        list.sort((a, b) {
          if (a.isErrorData != b.isErrorData) {
            return a.isErrorData ? 1 : -1;
          }
          return b.percentage.compareTo(a.percentage);
        });
        return list;
      case AttendanceFilterSort.criticalOnly:
        return list
            .where(
              (s) =>
                  !s.isErrorData &&
                  !s.hasNoClassesHeld &&
                  s.percentage < _targetPercentage.toDouble(),
            )
            .toList();
      case AttendanceFilterSort.alphabetical:
        list.sort((a, b) {
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
        return list;
      case AttendanceFilterSort.mostClasses:
        list.sort((a, b) {
          if (a.isErrorData != b.isErrorData) {
            return a.isErrorData ? 1 : -1;
          }
          return b.totalClasses.compareTo(a.totalClasses);
        });
        return list;
    }
  }

  String _getSortFilterLabel(AttendanceFilterSort sort) {
    switch (sort) {
      case AttendanceFilterSort.defaultOrder:
        return 'Default Portal Order';
      case AttendanceFilterSort.lowestFirst:
        return 'Lowest Attendance First';
      case AttendanceFilterSort.highestFirst:
        return 'Highest Attendance First';
      case AttendanceFilterSort.criticalOnly:
        return 'Needs Attention Only (< $_targetPercentage%)';
      case AttendanceFilterSort.alphabetical:
        return 'Alphabetical (A → Z)';
      case AttendanceFilterSort.mostClasses:
        return 'Most Classes Held';
    }
  }

  String _getSortFilterShortLabel(AttendanceFilterSort sort) {
    switch (sort) {
      case AttendanceFilterSort.defaultOrder:
        return 'Default';
      case AttendanceFilterSort.lowestFirst:
        return 'Lowest %';
      case AttendanceFilterSort.highestFirst:
        return 'Highest %';
      case AttendanceFilterSort.criticalOnly:
        return '< $_targetPercentage% Only';
      case AttendanceFilterSort.alphabetical:
        return 'A → Z';
      case AttendanceFilterSort.mostClasses:
        return 'Most Held';
    }
  }

  IconData _getSortFilterIcon(AttendanceFilterSort sort) {
    switch (sort) {
      case AttendanceFilterSort.defaultOrder:
        return Icons.swap_vert_rounded;
      case AttendanceFilterSort.lowestFirst:
        return Icons.warning_amber_rounded;
      case AttendanceFilterSort.highestFirst:
        return Icons.check_circle_outline_rounded;
      case AttendanceFilterSort.criticalOnly:
        return Icons.filter_alt_rounded;
      case AttendanceFilterSort.alphabetical:
        return Icons.sort_by_alpha_rounded;
      case AttendanceFilterSort.mostClasses:
        return Icons.bar_chart_rounded;
    }
  }

  Widget _buildFilterDropdown() {
    final cs = Theme.of(context).colorScheme;
    final isFiltered = _selectedSortFilter != AttendanceFilterSort.defaultOrder;
    final bgColor = _isClassicUi
        ? (isFiltered
            ? U.primary.withValues(alpha: 0.14)
            : AttendanceColors.cardSurface(
                cs,
                darkSurface: U.surfaceContainerHigh,
              ))
        : (isFiltered
            ? cs.primaryContainer
            : AttendanceColors.cardSurface(cs));
    final fgColor = _isClassicUi
        ? (isFiltered ? U.primary : U.text)
        : (isFiltered ? cs.onPrimaryContainer : cs.onSurface);

    return Material(
      color: bgColor,
      shape: StadiumBorder(
        side: _isClassicUi
            ? BorderSide(
                color: isFiltered
                    ? U.primary.withValues(alpha: 0.45)
                    : U.outlineVariant.withValues(alpha: 0.35),
                width: 0.8,
              )
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          _showSortFilterSheet();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _getSortFilterIcon(_selectedSortFilter),
                size: 16,
                color: isFiltered ? fgColor : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                _getSortFilterShortLabel(_selectedSortFilter),
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: fgColor,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 17,
                color: isFiltered ? fgColor : cs.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showSortFilterSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      'Sort subjects',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final sort in AttendanceFilterSort.values) ...[
                    _SheetSortOptionRow(
                      icon: _getSortFilterIcon(sort),
                      label: _getSortFilterLabel(sort),
                      isSelected: sort == _selectedSortFilter,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _selectedSortFilter = sort;
                        });
                        Navigator.pop(ctx);
                      },
                    ),
                    if (sort != AttendanceFilterSort.values.last)
                      const SizedBox(height: 4),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildOverviewTab() {
    final isAus = _selectedCollege == 'aus';
    final roll = _savedCredentials?['rollNumber'] ?? '';
    if (isAus && roll.isNotEmpty) {
      _ensureTodayPointsLoaded(roll);
    }

    if (!isAus || roll.isEmpty || _todayPointsFuture == null) {
      return _buildOverviewContent(todaySummary: null);
    }

    return FutureBuilder<List<DailyAttendancePoint>>(
      future: _todayPointsFuture,
      builder: (context, snapshot) {
        final points = snapshot.data ?? const <DailyAttendancePoint>[];
        final todaySummary = AttendanceHistoryService.summarizeTodayPoints(points);
        return _buildOverviewContent(
          todaySummary: todaySummary.hasChange ||
                  todaySummary.subjectChangesByKey.isNotEmpty
              ? todaySummary
              : null,
        );
      },
    );
  }

  Widget _buildOverviewContent({TodayOverviewSummary? todaySummary}) {
    final data = _attendanceData ?? const <String, dynamic>{};
    final subjects = (data['subjects'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final groupedSubjects = groupAttendanceSubjects(subjects);
    final processedSubjects = _getProcessedSubjects(
      groupedSubjects,
      todaySummary: todaySummary,
    );
    final errorGroupCount = groupedSubjects.where((g) => g.isErrorData).length;
    final duplicateEntryCount = groupedSubjects
        .where((g) => g.isErrorData)
        .fold<int>(0, (sum, g) => sum + g.duplicateCount);
    final studentName = (data['studentName'] as String? ?? '').trim();
    final overall = (data['overallPercentage'] as num?)?.toDouble() ?? 0;
    final overallColor = _percentageColor(overall);
    final belowTarget = groupedSubjects
        .where(
          (g) =>
              !g.isErrorData &&
              !g.hasNoClassesHeld &&
              g.percentage < _targetPercentage,
        )
        .length;

    double? heroPrevOverall;
    Object? heroIncreaseKey;
    if (_livePrevOverall != null && overall > _livePrevOverall! + 0.005) {
      heroPrevOverall = _livePrevOverall;
      heroIncreaseKey = 'live_$_liveIncreaseEpoch';
    }

    return Stack(
      children: [
        RefreshIndicator(
          color: U.primary,
          backgroundColor: U.card,
          onRefresh: _refresh,
          child: CustomScrollView(
            key: const ValueKey('attendance_loaded'),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _GradientHero(
                        icon: Icons.timeline_rounded,
                        eyebrow: (overall <= 0 || subjects.isEmpty)
                            ? 'Unavailable'
                            : _headlineFor(overall),
                        title: (overall <= 0 && subjects.isEmpty)
                            ? '—'
                            : '${overall.toStringAsFixed(1)}%',
                        numericValue: (overall <= 0 && subjects.isEmpty)
                            ? null
                            : overall,
                        previousNumericValue: heroPrevOverall,
                        increaseKey: heroIncreaseKey,
                        playOncePerSession: true,
                        subtitle: _heroStatusText(
                          belowTarget,
                          totalSubjects: groupedSubjects.length,
                          overall: overall,
                          errorGroupCount: errorGroupCount,
                        ),
                        detail: studentName.isEmpty ? null : studentName,
                        accent: (overall <= 0 || subjects.isEmpty)
                            ? U.primary
                            : overallColor,
                        subtitleColor: (overall <= 0 || subjects.isEmpty)
                            ? U.sub
                            : ((belowTarget > 0 || errorGroupCount > 0)
                                  ? AttendanceColors.critical(
                                      Theme.of(context).colorScheme,
                                    )
                                  : null),
                        isClassicUi: _isClassicUi,
                        todaySummary: todaySummary,
                      ),
                      DoYouKnowBox(
                        sectionId: 'attendance',
                        isClassicStyle: _isClassicUi,
                        margin: const EdgeInsets.only(top: 16),
                        tips: [
                          DoYouKnowTip(
                            title: 'Preview skips before deciding',
                            description:
                                'Test how missing classes changes your % in What-If.',
                            actionLabel: 'Try',
                            onAction: () =>
                                setState(() => _currentTabIndex = 1),
                          ),
                          DoYouKnowTip(
                            title: 'Switch Minimal & Classic UI',
                            description:
                                'Pick your preferred look anytime from the ⋮ menu.',
                            actionLabel: 'Switch',
                            onAction: () => _showUiStylePickerSheet(),
                          ),
                          DoYouKnowTip(
                            title: 'Set 65% or 75% target',
                            description:
                                'Adjust your target or Coloured Mode in ⋮ menu.',
                            actionLabel: 'Options',
                            onAction: () => _showMoreOptionsSheet(),
                          ),
                          DoYouKnowTip(
                            title: 'See daily trends & calendar',
                            description:
                                'Check Insights for trends, or tap any subject.',
                            actionLabel: 'Insights',
                            onAction: () =>
                                setState(() => _currentTabIndex = 2),
                          ),
                        ],
                      ),
                      if (subjects.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Subjects',
                                  style: _isClassicUi
                                      ? GoogleFonts.robotoFlex(
                                          color: U.text,
                                          fontSize: 20,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.3,
                                        )
                                      : GoogleFonts.inter(
                                          color: U.text,
                                          fontSize: 20,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -0.5,
                                        ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _isClassicUi
                                      ? (_selectedSortFilter ==
                                              AttendanceFilterSort.criticalOnly
                                          ? '${processedSubjects.length} of ${groupedSubjects.length} subjects in danger'
                                          : (errorGroupCount > 0
                                                ? '${processedSubjects.length} subjects • $errorGroupCount error data ($duplicateEntryCount grouped)'
                                                : '${processedSubjects.length} subjects enrolled'))
                                      : (_selectedSortFilter ==
                                              AttendanceFilterSort.criticalOnly
                                          ? '${processedSubjects.length} of ${groupedSubjects.length} below target'
                                          : (errorGroupCount > 0
                                                ? '${processedSubjects.length} subjects • $errorGroupCount error data ($duplicateEntryCount grouped)'
                                                : '${processedSubjects.length} subjects')),
                                  style: _isClassicUi
                                      ? GoogleFonts.robotoFlex(
                                          color: U.sub,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        )
                                      : GoogleFonts.inter(
                                          color: U.sub,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w400,
                                        ),
                                ),
                              ],
                            ),
                            _buildFilterDropdown(),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (subjects.isEmpty)
                const SliverToBoxAdapter(child: SizedBox(height: 8))
              else if (processedSubjects.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: AttendanceColors.cardSurface(
                          Theme.of(context).colorScheme,
                          darkSurface: U.surfaceContainer,
                        ),
                        borderRadius: M3Shapes.cardRadius,
                        border: Border.all(
                          color: AttendanceColors.cardBorderColor(
                            Theme.of(context).colorScheme,
                            customBorder: U.outlineVariant,
                          ),
                          width: 0.8,
                        ),
                        boxShadow: AttendanceColors.cardShadow(
                          Theme.of(context).colorScheme,
                        ),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: AttendanceColors.badgeFill(
                                Theme.of(context).colorScheme,
                                AttendanceColors.safe(
                                  Theme.of(context).colorScheme,
                                ),
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.verified_rounded,
                              color: AttendanceColors.safe(
                                Theme.of(context).colorScheme,
                              ),
                              size: 26,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'No subjects below $_targetPercentage%!',
                            style: GoogleFonts.robotoFlex(
                              color: U.text,
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'All your enrolled subjects are currently meeting or exceeding the attendance threshold.',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.robotoFlex(
                              color: U.sub,
                              fontSize: 12.5,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    0,
                    20,
                    _isClassicUi
                        ? (_showTodayButton ? 160 : 108)
                        : (_showTodayButton ? 84 : 28),
                  ),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final subject = processedSubjects[index];
                        final key = subject.name.trim().toLowerCase();
                        return Padding(
                          padding: EdgeInsets.only(
                            bottom: index == processedSubjects.length - 1
                                ? 0
                                : 12,
                          ),
                          child: _buildSubjectCard(
                            subject,
                            todayChange: subject.isErrorData
                                ? null
                                : todaySummary?.subjectChangesByKey[key],
                          ),
                        );
                      },
                      childCount: processedSubjects.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_showTodayButton)
          Positioned(
            right: _isClassicUi ? 24 : 20,
            bottom: _isClassicUi
                ? MediaQuery.paddingOf(context).bottom + 94
                : 16,
            child: _TodayPulseButton(
              animation: _glowController,
              onTap: _showTodaySheet,
              isClassicUi: _isClassicUi,
            ),
          ),
      ],
    );
  }

  Widget _buildCalendarTab() {
    final credentials = _savedCredentials;
    if (credentials == null) {
      return Center(
        child: Text(
          'No credentials active',
          style: GoogleFonts.outfit(color: U.sub),
        ),
      );
    }

    final portalDate = _formatPortalDateForPortal(_selectedCalendarDate);
    final isAcet = credentials['college'] == 'acet' || credentials['college'] == 'aec';
    final serviceMode = isAcet
        ? AttendanceRangeMode.period
        : AttendanceRangeMode.period;

    final Future<Map<String, dynamic>> calendarFuture = _calendarFutures
        .putIfAbsent(
          portalDate,
          () => AttendanceService.fetchAttendance(
            credentials['rollNumber'] ?? '',
            credentials['password'] ?? '',
            college: credentials['college'] ?? 'aus',
            fromDate: portalDate,
            toDate: portalDate,
            mode: serviceMode,
          ),
        );

    return Column(
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AttendanceColors.cardSurface(
              Theme.of(context).colorScheme,
              darkSurface: U.card,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: AttendanceColors.cardBorderColor(
                Theme.of(context).colorScheme,
                customBorder: U.border,
              ),
            ),
            boxShadow: AttendanceColors.cardShadow(
              Theme.of(context).colorScheme,
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.calendar_month_rounded, color: U.green, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _formatDisplayDate(_selectedCalendarDate),
                      style: GoogleFonts.outfit(
                        color: U.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Daily class-by-class records',
                      style: GoogleFonts.outfit(color: U.sub, fontSize: 12),
                    ),
                  ],
                ),
              ),
              FilledButton.tonal(
                onPressed: () async {
                  final now = DateTime.now();
                   final picked = await showDatePicker(
                    context: context,
                    initialDate: _selectedCalendarDate,
                    firstDate: DateTime(2020),
                    lastDate: now,
                    builder: (context, child) {
                      final theme = Theme.of(context);
                      return Theme(
                        data: theme.copyWith(
                          colorScheme: theme.colorScheme.copyWith(
                            primary: U.green,
                          ),
                          datePickerTheme: theme.datePickerTheme.copyWith(
                            todayForegroundColor: WidgetStateProperty.all(U.green),
                            todayBorder: BorderSide(color: U.green, width: 1.5),
                            dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
                              if (states.contains(WidgetState.selected)) {
                                return U.green;
                              }
                              return null;
                            }),
                          ),
                        ),
                        child: child!,
                      );
                    },
                  );
                  if (picked != null) {
                    setState(() => _selectedCalendarDate = picked);
                  }
                },
                style: FilledButton.styleFrom(
                  backgroundColor: U.green.withValues(alpha: 0.1),
                  foregroundColor: U.green,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                ),
                child: Text(
                  'Change Date',
                  style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder<Map<String, dynamic>>(
            future: calendarFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: M3ExpressiveShapeLoader(size: 64));
              }

              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off_rounded, color: U.red, size: 40),
                        const SizedBox(height: 16),
                        Text(
                          'Could not load records',
                          style: GoogleFonts.outfit(color: U.text, fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _friendlyErrorMessage(snapshot.error ?? ''),
                          style: GoogleFonts.outfit(color: U.sub, fontSize: 13),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                );
              }

              final dateData = snapshot.data ?? const <String, dynamic>{};
              final periods = (dateData['periods'] as List<dynamic>? ?? const [])
                  .cast<Map<String, dynamic>>();

              if (periods.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: U.green.withValues(alpha: 0.08),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.event_busy_rounded, color: U.green, size: 36),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'No Classes Scheduled',
                        style: GoogleFonts.outfit(
                          color: U.text,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'No class records exist for this day',
                        style: GoogleFonts.outfit(color: U.sub, fontSize: 13),
                      ),
                    ],
                  ),
                );
              }

              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
                itemCount: periods.length,
                itemBuilder: (context, index) {
                  final period = periods[index];
                  final name = period['subject'] ?? 'Unknown Subject';
                  final status = period['status'] ?? 'Absent';
                  final duration = period['duration'] ?? '';
                  final isPresent = status.toString().trim().toLowerCase() == 'present';

                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AttendanceColors.cardSurface(
                        Theme.of(context).colorScheme,
                        darkSurface: U.card,
                      ),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: AttendanceColors.cardBorderColor(
                          Theme.of(context).colorScheme,
                          customBorder: U.border,
                        ),
                      ),
                      boxShadow: AttendanceColors.cardShadow(
                        Theme.of(context).colorScheme,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: U.bg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: U.border),
                          ),
                          child: Text(
                            'Period ${index + 1}',
                            style: GoogleFonts.outfit(
                              color: U.text,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: GoogleFonts.outfit(
                                  color: U.text,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (duration.toString().isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  duration,
                                  style: GoogleFonts.outfit(color: U.sub, fontSize: 11),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: isPresent ? U.green.withValues(alpha: 0.12) : U.red.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: isPresent ? U.green.withValues(alpha: 0.3) : U.red.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            status,
                            style: GoogleFonts.outfit(
                              color: isPresent ? U.green : U.red,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  String _weekdayKey(DateTime date) {
    switch (date.weekday) {
      case 1:
        return 'Mon';
      case 2:
        return 'Tue';
      case 3:
        return 'Wed';
      case 4:
        return 'Thu';
      case 5:
        return 'Fri';
      case 6:
        return 'Sat';
      case 7:
      default:
        return 'Sun';
    }
  }

  bool _isSubjectMatch(String portalSubject, String timetableSlot) {
    final timetable = _userTimetable;
    if (timetable != null) {
      return timetable.matchesAttendanceSubject(portalSubject, timetableSlot);
    }
    return UserTimetable.basicSubjectMatch(portalSubject, timetableSlot);
  }

  Widget _buildTomorrowPredictor() {
    final credentials = _savedCredentials;
    if (credentials == null) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final textPrimary = _isClassicUi ? U.text : cs.onSurface;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;
    final accent = _isClassicUi ? U.primary : cs.primary;
    final divColor = _insightDividerColor(context);

    Future<void> openTimetable() async {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const TimetableScreen()),
      );
      await _reloadTimetableOnly();
    }

    if (_userTimetable == null) {
      return Container(
        decoration: _insightCardDecoration(context),
        child: InkWell(
          onTap: openTimetable,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.calendar_today_rounded, color: textSub, size: 17),
                const SizedBox(width: 10),
                Text(
                  'Tomorrow',
                  style: _insightFont(
                    color: textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  ' • No timetable',
                  style: _insightFont(
                    color: textSub,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Spacer(),
                Text(
                  'Set up ›',
                  style: _insightFont(
                    color: accent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final tomorrowDayKey = _weekdayKey(tomorrow);

    final timetableDay = _userTimetable!.week.firstWhere(
      (d) => d.day.toLowerCase().startsWith(tomorrowDayKey.toLowerCase()),
      orElse: () => const TimetableDay(day: '', slots: []),
    );

    final tomorrowSlots = timetableDay.slots
        .where((slot) =>
            slot.trim().isNotEmpty && slot.trim().toLowerCase() != 'free')
        .toList();

    final data = _attendanceData ?? const <String, dynamic>{};
    final groupedSubjects = groupAttendanceSubjects(
      data['subjects'] as List<dynamic>? ?? const [],
    );

    final List<Map<String, dynamic>> subjectPredictions = [];
    int totalTomorrowCount = 0;
    int totalCanMissCount = 0;
    bool hasDanger = false;

    for (final subject in groupedSubjects) {
      if (subject.isErrorData) continue;
      final name = subject.name;
      final totalClasses = subject.totalClasses;
      final attendedClasses = subject.attendedClasses;
      final percentage = subject.percentage;

      final tomorrowCount =
          tomorrowSlots.where((slot) => _isSubjectMatch(name, slot)).length;
      if (tomorrowCount == 0) continue;

      totalTomorrowCount += tomorrowCount;

      final newTotal = totalClasses + tomorrowCount;
      final newAttendedIfAttendAll = attendedClasses + tomorrowCount;
      final percentageIfAttendAll =
          newTotal == 0 ? 0.0 : (newAttendedIfAttendAll / newTotal) * 100;
      final percentageIfMissAll =
          newTotal == 0 ? 0.0 : (attendedClasses / newTotal) * 100;

      int maxMissableTomorrow = 0;
      for (int m = tomorrowCount; m >= 0; m--) {
        final newAttended = attendedClasses + tomorrowCount - m;
        final pct = newTotal == 0 ? 0.0 : (newAttended / newTotal) * 100;
        if (pct >= _targetPercentage.toDouble()) {
          maxMissableTomorrow = m;
          break;
        }
      }

      final isDangerTomorrow =
          percentageIfAttendAll < _targetPercentage.toDouble();
      if (isDangerTomorrow) hasDanger = true;

      totalCanMissCount += maxMissableTomorrow;

      subjectPredictions.add({
        'name': name,
        'totalClasses': totalClasses,
        'attendedClasses': attendedClasses,
        'tomorrowCount': tomorrowCount,
        'maxMissableTomorrow': maxMissableTomorrow,
        'isDangerTomorrow': isDangerTomorrow,
        'percentageIfAttendAll': percentageIfAttendAll,
        'percentageIfMissAll': percentageIfMissAll,
        'currentPercentage': percentage,
      });
    }

    int overallTotalClasses = (data['totalClasses'] as num?)?.toInt() ?? 0;
    int overallAttendedClasses = (data['totalAttended'] as num?)?.toInt() ?? 0;
    if (overallTotalClasses <= 0) {
      overallTotalClasses = 0;
      overallAttendedClasses = 0;
      for (final subject in groupedSubjects) {
        if (subject.isErrorData) continue;
        overallTotalClasses += subject.totalClasses;
        overallAttendedClasses += subject.attendedClasses;
      }
    }
    final double currentOverallPct = overallTotalClasses > 0
        ? (overallAttendedClasses / overallTotalClasses) * 100.0
        : 0.0;
    final int newOverallTotal = overallTotalClasses + totalTomorrowCount;
    final int newOverallAttendedIfPresent =
        overallAttendedClasses + totalTomorrowCount;
    final double overallIfPresentPct = newOverallTotal > 0
        ? (newOverallAttendedIfPresent / newOverallTotal) * 100.0
        : 0.0;
    final double overallDeltaIfPresent =
        overallIfPresentPct - currentOverallPct;

    if (tomorrowSlots.isEmpty || subjectPredictions.isEmpty) {
      return Container(
        decoration: _insightCardDecoration(context),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(Icons.wb_sunny_outlined, color: U.green, size: 18),
            const SizedBox(width: 10),
            Text(
              'Tomorrow',
              style: _insightFont(
                color: textPrimary,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            Text(
              'No classes',
              style: _insightFont(
                color: U.green,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    final String verdictLabel;
    final Color verdictColor;
    if (hasDanger) {
      verdictLabel = 'Critical';
      verdictColor = U.red;
    } else if (totalCanMissCount == totalTomorrowCount) {
      verdictLabel = 'Skip all';
      verdictColor = U.green;
    } else if (totalCanMissCount > 0) {
      verdictLabel = 'Skip $totalCanMissCount/$totalTomorrowCount';
      verdictColor = U.peach;
    } else {
      verdictLabel = 'Attend all';
      verdictColor = accent;
    }

    return Container(
      decoration: _insightCardDecoration(context),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Tomorrow',
                style: _insightFont(
                  color: textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                ' • $totalTomorrowCount ${totalTomorrowCount == 1 ? 'class' : 'classes'}',
                style: _insightFont(
                  color: textSub,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: verdictColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  verdictLabel,
                  style: _insightFont(
                    color: verdictColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                onPressed: openTimetable,
                icon: Icon(Icons.calendar_view_week_rounded,
                    size: 18, color: textSub),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                tooltip: 'Timetable',
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (overallTotalClasses > 0) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: (overallDeltaIfPresent >= 0 ? U.green : U.red)
                    .withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Overall',
                          style: _insightFont(
                            color: textPrimary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'Now ${currentOverallPct.toStringAsFixed(1)}% • $overallAttendedClasses/$overallTotalClasses',
                          style: _insightFont(
                            color: textSub,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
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
                        '${overallDeltaIfPresent >= 0 ? '+' : ''}${overallDeltaIfPresent.toStringAsFixed(1)}% if present',
                        style: _insightFont(
                          color: overallDeltaIfPresent >= 0 ? U.green : U.red,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '→ ${overallIfPresentPct.toStringAsFixed(1)}% ($newOverallAttendedIfPresent/$newOverallTotal)',
                        style: _insightFont(
                          color: textSub,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ] else
            Divider(height: 1, thickness: 0.5, color: divColor),
          for (int i = 0; i < subjectPredictions.length; i++) ...[
            Builder(
              builder: (context) {
                final pred = subjectPredictions[i];
                final name = pred['name'] as String;
                final totalCls = pred['totalClasses'] as int;
                final attendedCls = pred['attendedClasses'] as int;
                final tCount = pred['tomorrowCount'] as int;
                final maxMissable = pred['maxMissableTomorrow'] as int;
                final isDanger = pred['isDangerTomorrow'] as bool;
                final pctAll = pred['percentageIfAttendAll'] as double;
                final pctMiss = pred['percentageIfMissAll'] as double;
                final currentPct = pred['currentPercentage'] as double;

                final Color rowColor;
                final String actionText;
                final double previewPct;

                if (isDanger) {
                  rowColor = U.red;
                  actionText = 'Below $_targetPercentage%';
                  previewPct = pctAll;
                } else if (maxMissable == tCount) {
                  rowColor = U.green;
                  actionText = tCount == 1 ? 'Can skip' : 'Skip all $tCount';
                  previewPct = pctMiss;
                } else if (maxMissable > 0) {
                  rowColor = U.peach;
                  actionText = 'Skip $maxMissable/$tCount';
                  previewPct = pctMiss;
                } else {
                  rowColor = accent;
                  actionText = tCount == 1 ? 'Attend' : 'Attend $tCount';
                  previewPct = pctAll;
                }

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              style: _insightFont(
                                color: textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              totalCls > 0
                                  ? 'Now ${currentPct.toStringAsFixed(1)}% • $attendedCls/$totalCls'
                                  : 'Now ${currentPct.toStringAsFixed(1)}%',
                              style: _insightFont(
                                color: textSub,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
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
                            actionText,
                            style: _insightFont(
                              color: rowColor,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '→ ${previewPct.toStringAsFixed(1)}%',
                            style: _insightFont(
                              color: textSub,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
            if (i < subjectPredictions.length - 1)
              Divider(height: 1, thickness: 0.4, color: divColor),
          ],
        ],
      ),
    );
  }

  Widget _buildTodayAttendanceInlineCard() {
    _ensureTodayAttendanceLoaded();
    final cs = Theme.of(context).colorScheme;
    final textPrimary = _isClassicUi ? U.text : cs.onSurface;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;
    final accent = _isClassicUi ? U.primary : cs.primary;

    return Container(
      decoration: _insightCardDecoration(context),
      padding: const EdgeInsets.all(16),
      child: FutureBuilder<Map<String, dynamic>>(
        future: _todayAttendanceFuture,
        builder: (context, snapshot) {
          final isLoading = snapshot.connectionState == ConnectionState.waiting;
          final todayData = snapshot.data ?? const <String, dynamic>{};
          final totalClasses = (todayData['totalClasses'] as num?)?.toInt() ?? 0;
          final totalAttended =
              (todayData['totalAttended'] as num?)?.toInt() ?? 0;
          final overall =
              (todayData['overallPercentage'] as num?)?.toDouble() ?? 0;
          final subjects = (todayData['subjects'] as List<dynamic>? ?? const [])
              .cast<Map<String, dynamic>>();
          final activeSubjects = groupAttendanceSubjects(
            subjects.where((s) {
              final held = (s['totalClasses'] as num?)?.toInt() ??
                  (s['held'] as num?)?.toInt() ??
                  0;
              return held > 0;
            }).toList(),
          );
          final hasData =
              !isLoading && !snapshot.hasError && totalClasses > 0 && activeSubjects.isNotEmpty;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Today',
                    style: _insightFont(
                      color: textPrimary,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  if (hasData) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AttendanceColors.badgeFill(
                          cs,
                          _percentageColor(overall),
                          darkAlpha: 0.12,
                          lightAlpha: 0.10,
                        ),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$totalAttended/$totalClasses • ${overall.toStringAsFixed(0)}%',
                        style: _insightFont(
                          color: _percentageColor(overall),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  IconButton(
                    icon: Icon(Icons.refresh_rounded, size: 18, color: textSub),
                    visualDensity: VisualDensity.compact,
                    constraints:
                        const BoxConstraints(minWidth: 32, minHeight: 32),
                    padding: EdgeInsets.zero,
                    tooltip: 'Refresh today',
                    onPressed: () {
                      setState(() {
                        _ensureTodayAttendanceLoaded(force: true);
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (isLoading)
                Row(
                  children: [
                    const M3ExpressiveShapeLoader(
                      size: 16,
                      showContainer: false,
                    ),
                    const SizedBox(width: 10),
                    ValueListenableBuilder<AttendanceFetchStatus?>(
                      valueListenable: AttendanceService.liveStatusNotifier,
                      builder: (context, status, _) {
                        final text = (status != null && !status.isTerminal)
                            ? status.message
                            : 'Checking today...';
                        return Text(
                          text,
                          style: _insightFont(
                            color: textSub,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        );
                      },
                    ),
                  ],
                )
              else if (snapshot.hasError)
                Row(
                  children: [
                    Text(
                      'Unavailable',
                      style: _insightFont(
                        color: U.red,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const Spacer(),
                    InkWell(
                      onTap: () {
                        setState(() {
                          _ensureTodayAttendanceLoaded(force: true);
                        });
                      },
                      child: Text(
                        'Retry',
                        style: _insightFont(
                          color: accent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                )
              else if (!hasData)
                Text(
                  'No classes marked today',
                  style: _insightFont(
                    color: textSub,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                )
              else ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: activeSubjects.map((sub) {
                    final name = sub.name;
                    final held = sub.totalClasses;
                    final att = sub.attendedClasses;
                    final isPresent = att > 0;
                    final chipColor = sub.isErrorData
                        ? U.red
                        : (isPresent ? U.green : U.red);
                    return InkWell(
                      onTap: _showTodaySheet,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: chipColor.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              name,
                              style: _insightFont(
                                color: textPrimary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              sub.isErrorData
                                  ? 'Error ×${sub.duplicateCount}'
                                  : '$att/$held',
                              style: _insightFont(
                                color: chipColor,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: InkWell(
                    onTap: _showTodaySheet,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Text(
                        'Details ›',
                        style: _insightFont(
                          color: accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildInsightsTab() {
    final data = _attendanceData ?? const <String, dynamic>{};
    final overall = (data['overallPercentage'] as num?)?.toDouble() ?? 0;
    final totalClasses = (data['totalClasses'] as num?)?.toInt() ?? 0;
    final totalAttended = (data['totalAttended'] as num?)?.toInt() ?? 0;
    final subjects = (data['subjects'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((s) => Map<String, dynamic>.from(s))
        .toList();
    final color = _percentageColor(overall);
    final statusLabel = _headlineFor(overall);
    final showAcademics = _selectedCollege == 'aus' ||
        _selectedCollege == 'acet' ||
        _selectedCollege == 'aec';

    return ListView(
      padding: EdgeInsets.fromLTRB(20, 12, 20, _isClassicUi ? 104 : 32),
      children: [
        // ── Tier 1: Primary Anchor — Overall Standing, Margin & Sync Delta ──
        _buildOverallHeroCard(
          data: data,
          overall: overall,
          totalClasses: totalClasses,
          totalAttended: totalAttended,
          color: color,
          statusLabel: statusLabel,
        ),

        // ── Tier 2: Immediate Horizon — Today & Tomorrow ──
        if (_selectedCollege == 'acet' || _selectedCollege == 'aec') ...[
          const SizedBox(height: 12),
          _buildTodayAttendanceInlineCard(),
        ],

        if (_savedCredentials?['rollNumber']?.isNotEmpty == true) ...[
          const SizedBox(height: 12),
          _buildTodayAttendanceBubblesWidget(),
        ],

        if (_savedCredentials != null) ...[
          const SizedBox(height: 12),
          _buildTomorrowPredictor(),
        ],

        // ── Tier 3: Long-Term Record — Academics ──
        if (showAcademics) ...[
          const SizedBox(height: 22),
          _buildAcademicInsightsSection(data),
        ],

        // ── Tier 4: Spatial Overview — 3D Attendance ──
        if (subjects.isNotEmpty) ...[
          const SizedBox(height: 22),
          _build3DAttendanceSection(
            subjects: subjects,
            overall: overall,
            totalAttended: totalAttended,
            totalClasses: totalClasses,
          ),
        ],

        // ── Tier 5: Classmates — Ranking ──
        if (_isRankingEnabled &&
            showAcademics &&
            totalClasses > 0) ...[
          const SizedBox(height: 22),
          _buildRankingSection(),
        ],
      ],
    );
  }

  Widget _buildRankingSection() {
    if (AttendanceRankingService.isInvalidOver100(_attendanceData)) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;
    final cohort = _resolveCurrentCohort();

    if (cohort != null) {
      _ensureRankingLoaded();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 10),
          child: Text(
            _isClassicUi ? 'RANKING' : 'Ranking',
            style: _insightFont(
              color: _isClassicUi ? U.dim : textSub,
              fontSize: _isClassicUi ? 10.5 : 12.5,
              fontWeight: FontWeight.w700,
              letterSpacing: _isClassicUi ? 1.1 : 0.2,
            ),
          ),
        ),
        if (cohort == null)
          AttendanceRankingCard(
            result: null,
            isLoading: !_profileBranchLoaded,
            needsBranchSelection: _profileBranchLoaded,
            isClassicUi: _isClassicUi,
            onBranchSelected: (branch) async {
              await AttendanceRankingService.saveProfileBranch(branch);
              if (!mounted) return;
              setState(() {
                _profileBranch = branch;
                _rankingFuture = null;
                _rankingRequestKey = null;
                _ensureRankingLoaded(force: true);
              });
            },
          )
        else
          FutureBuilder<ClassRankingResult>(
            future: _rankingFuture,
            builder: (context, snapshot) {
              return AttendanceRankingCard(
                result: snapshot.data,
                isLoading:
                    snapshot.connectionState == ConnectionState.waiting &&
                        !snapshot.hasData,
                hasError: snapshot.hasError && !snapshot.hasData,
                isClassicUi: _isClassicUi,
                onRetry: () {
                  setState(() {
                    _ensureRankingLoaded(force: true);
                  });
                },
              );
            },
          ),
      ],
    );
  }

  Widget _build3DAttendanceSection({
    required List<Map<String, dynamic>> subjects,
    required double overall,
    required int totalAttended,
    required int totalClasses,
  }) {
    final cs = Theme.of(context).colorScheme;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 10),
          child: Text(
            _isClassicUi ? '3D ATTENDANCE' : '3D Attendance',
            style: _insightFont(
              color: _isClassicUi ? U.dim : textSub,
              fontSize: _isClassicUi ? 10.5 : 12.5,
              fontWeight: FontWeight.w700,
              letterSpacing: _isClassicUi ? 1.1 : 0.2,
            ),
          ),
        ),
        Attendance3DChartCard(
          subjects: subjects,
          overallPercentage: overall,
          totalAttended: totalAttended,
          totalClasses: totalClasses,
          targetPercentage: _targetPercentage,
          isColoredMode: _isColoredMode,
          isClassicUi: _isClassicUi,
          timetable: _userTimetable,
        ),
      ],
    );
  }

  Widget _buildOverallHeroCard({
    required Map<String, dynamic> data,
    required double overall,
    required int totalClasses,
    required int totalAttended,
    required Color color,
    required String statusLabel,
  }) {
    final missedClasses = (totalClasses - totalAttended).clamp(0, 9999);
    final cs = Theme.of(context).colorScheme;
    final isDark = appThemeNotifier.value.isDark;
    final textPrimary = _isClassicUi ? U.text : cs.onSurface;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;
    final accent = _isClassicUi ? U.primary : cs.primary;
    final divColor = _insightDividerColor(context);
    final statStripBg = (isDark ? Colors.white : Colors.black)
        .withValues(alpha: isDark ? 0.04 : 0.03);
    final trackBg = AttendanceColors.progressTrack(
      cs,
      color,
      isClassic: _isClassicUi,
      darkTrack: Colors.white.withValues(alpha: 0.09),
    );

    final roll = _savedCredentials?['rollNumber'] ?? '';
    final isAus = _selectedCollege == 'aus' && roll.isNotEmpty;
    if (isAus) {
      _ensureComparisonLoaded(roll, data);
    }

    final int missable = _missableClasses(totalAttended, totalClasses);
    final int needed = _classesNeededToRecover(totalAttended, totalClasses);

    final String marginLabel;
    final Color marginColor;
    if (totalClasses <= 0 || overall <= 0) {
      marginLabel = 'No records';
      marginColor = textSub;
    } else if (overall >= _targetPercentage) {
      marginLabel = missable == 0
          ? 'At $_targetPercentage% limit'
          : 'Can skip $missable';
      marginColor = missable == 0 ? color : AttendanceColors.safe(cs);
    } else {
      marginLabel = needed == 0
          ? 'Below $_targetPercentage%'
          : 'Attend $needed for $_targetPercentage%';
      marginColor = color;
    }

    final progressRatio = (overall / 100).clamp(0.0, 1.0);
    final targetRatio = _attendanceTarget.clamp(0.0, 1.0);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _insightCardDecoration(context, radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _isClassicUi ? 'OVERALL' : 'Overall',
                style: _insightFont(
                  color: _isClassicUi ? U.dim : textSub,
                  fontSize: _isClassicUi ? 10.5 : 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: _isClassicUi ? 1.1 : 0.1,
                ),
              ),
              const Spacer(),
              if (isAus && _comparisonFuture != null)
                FutureBuilder<AttendanceComparison>(
                  future: _comparisonFuture,
                  builder: (context, snap) {
                    final comp = snap.data;
                    if (comp == null ||
                        !comp.hasPrevious ||
                        comp.overallDelta.abs() <= 0.005) {
                      return const SizedBox.shrink();
                    }
                    final isUp = comp.overallDelta > 0;
                    final deltaColor = isUp
                        ? AttendanceColors.safe(cs)
                        : AttendanceColors.critical(cs);
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3.5,
                        ),
                        decoration: BoxDecoration(
                          color: AttendanceColors.badgeFill(
                            cs,
                            deltaColor,
                            darkAlpha: 0.12,
                            lightAlpha: 0.10,
                          ),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${isUp ? '+' : ''}${comp.overallDelta.toStringAsFixed(1)}%',
                          style: _insightFont(
                            color: deltaColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 3.5,
                ),
                decoration: BoxDecoration(
                  color: AttendanceColors.badgeFill(
                    cs,
                    color,
                    darkAlpha: 0.12,
                    lightAlpha: 0.10,
                  ),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusLabel,
                  style: _insightFont(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              AnimatedAttendancePercentage(
                value: overall,
                previousValue: (_livePrevOverall != null &&
                        overall > _livePrevOverall! + 0.005)
                    ? _livePrevOverall
                    : null,
                increaseKey: _livePrevOverall != null
                    ? 'live_$_liveIncreaseEpoch'
                    : null,
                playOncePerSession: true,
                style: _insightFont(
                  color: textPrimary,
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.2,
                  height: 1.0,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  marginLabel,
                  textAlign: TextAlign.right,
                  style: _insightFont(
                    color: marginColor,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final fillWidth = (width * progressRatio).clamp(0.0, width);
              final double targetX = (width * targetRatio - 1.0)
                  .clamp(0.0, math.max(0.0, width - 2.0))
                  .toDouble();
              return SizedBox(
                height: 10,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(
                      height: 6,
                      width: width,
                      decoration: BoxDecoration(
                        color: trackBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    if (fillWidth > 0)
                      Container(
                        height: 6,
                        width: fillWidth,
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    Positioned(
                      left: targetX,
                      child: Container(
                        width: 2,
                        height: 10,
                        decoration: BoxDecoration(
                          color: textSub.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
            decoration: BoxDecoration(
              color: statStripBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _buildMergedStatCol(
                    label: 'Attended',
                    value: '$totalAttended',
                    textPrimary: textPrimary,
                    textSub: textSub,
                  ),
                ),
                Container(width: 1, height: 22, color: divColor),
                Expanded(
                  child: _buildMergedStatCol(
                    label: 'Held',
                    value: '$totalClasses',
                    textPrimary: textPrimary,
                    textSub: textSub,
                  ),
                ),
                Container(width: 1, height: 22, color: divColor),
                Expanded(
                  child: _buildMergedStatCol(
                    label: 'Missed',
                    value: '$missedClasses',
                    textPrimary: textPrimary,
                    textSub: textSub,
                  ),
                ),
              ],
            ),
          ),
          if (isAus && _comparisonFuture != null)
            FutureBuilder<AttendanceComparison>(
              future: _comparisonFuture,
              builder: (context, snap) {
                final comp = snap.data;
                if (comp == null || !comp.hasPrevious) {
                  return const SizedBox.shrink();
                }
                final changedSubjects =
                    comp.subjectDeltas.where((s) => s.hasChanged).toList();
                if (changedSubjects.isEmpty) return const SizedBox.shrink();

                final prevTime = _formatShortTime(comp.previousTimestamp);
                return Column(
                  children: [
                    const SizedBox(height: 12),
                    Divider(height: 1, thickness: 0.5, color: divColor),
                    InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _showAllTrendSubjects = !_showAllTrendSubjects;
                        });
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 2),
                        child: Row(
                          children: [
                            Text(
                              '${changedSubjects.length} updated',
                              style: _insightFont(
                                color: accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              ' • vs $prevTime',
                              style: _insightFont(
                                color: textSub,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const Spacer(),
                            AnimatedRotation(
                              turns: _showAllTrendSubjects ? 0.5 : 0.0,
                              duration: const Duration(milliseconds: 180),
                              child: Icon(
                                Icons.keyboard_arrow_down_rounded,
                                color: textSub,
                                size: 18,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_showAllTrendSubjects) ...[
                      const SizedBox(height: 6),
                      for (int i = 0; i < changedSubjects.length; i++) ...[
                        Builder(
                          builder: (context) {
                            final sub = changedSubjects[i];
                            final delta = sub.deltaPercentage;
                            final isPos = delta > 0.005;
                            final isNeg = delta < -0.005;
                            final dColor =
                                isPos ? U.green : (isNeg ? U.red : textSub);
                            final classDiff = (sub.attendedDelta != 0 ||
                                    sub.heldDelta != 0)
                                ? '${sub.attendedDelta >= 0 ? '+' : ''}${sub.attendedDelta}/${sub.heldDelta}'
                                : '';
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      sub.subjectName,
                                      style: _insightFont(
                                        color: textPrimary,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (classDiff.isNotEmpty) ...[
                                    const SizedBox(width: 8),
                                    Text(
                                      classDiff,
                                      style: _insightFont(
                                        color: textSub,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 8),
                                  Text(
                                    '${isPos ? '+' : ''}${delta.toStringAsFixed(1)}%',
                                    style: _insightFont(
                                      color: dColor,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        if (i < changedSubjects.length - 1)
                          Divider(height: 1, thickness: 0.4, color: divColor),
                      ],
                    ],
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildMergedStatCol({
    required String label,
    required String value,
    required Color textPrimary,
    required Color textSub,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: _insightFont(
            color: textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: _insightFont(
            color: textSub,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  Widget _buildTodayAttendanceBubblesWidget() {
    final roll = _savedCredentials?['rollNumber'] ?? '';
    if (roll.isEmpty) return const SizedBox.shrink();

    _ensureTodayPointsLoaded(roll);
    final cs = Theme.of(context).colorScheme;
    final accent = _isClassicUi ? U.primary : cs.primary;
    final textPrimary = _isClassicUi ? U.text : cs.onSurface;
    final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;

    Future<void> saveCheckpointNow() async {
      final data = _attendanceData;
      if (data == null) return;
      HapticFeedback.lightImpact();
      await AttendanceHistoryService.recordDailyPoint(
        roll,
        data,
        force: true,
      );
      if (!mounted) return;
      _refreshTodayPoints(roll);
      showUtopiaSnackBar(
        context,
        message: 'Checkpoint saved',
        tone: UtopiaSnackBarTone.success,
      );
    }

    return FutureBuilder<List<DailyAttendancePoint>>(
      future: _todayPointsFuture,
      builder: (context, snapshot) {
        final points = snapshot.data ?? const <DailyAttendancePoint>[];

        if (points.isEmpty) {
          return Container(
            decoration: _insightCardDecoration(context),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.history_rounded, color: textSub, size: 17),
                const SizedBox(width: 10),
                Text(
                  'Checkpoints',
                  style: _insightFont(
                    color: textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  ' • None today',
                  style: _insightFont(
                    color: textSub,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Spacer(),
                if (_attendanceData != null)
                  InkWell(
                    onTap: saveCheckpointNow,
                    borderRadius: BorderRadius.circular(999),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        'Save',
                        style: _insightFont(
                          color: accent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        }

        final baseline = points.first;
        final latest = points.last;
        final netHeld = latest.totalClasses - baseline.totalClasses;
        final netAttended = latest.totalAttended - baseline.totalAttended;
        final netMissed = math.max(0, netHeld - netAttended);
        final netPctDelta =
            latest.overallPercentage - baseline.overallPercentage;

        final Color netColor;
        if (netHeld > 0) {
          netColor = netMissed == 0
              ? AttendanceColors.safe(cs)
              : (netAttended == 0
                  ? AttendanceColors.critical(cs)
                  : AttendanceColors.warning(cs));
        } else if (netPctDelta > 0.05) {
          netColor = AttendanceColors.safe(cs);
        } else if (netPctDelta < -0.05) {
          netColor = AttendanceColors.critical(cs);
        } else {
          netColor = textSub;
        }

        final String summaryLine;
        if (netHeld > 0) {
          if (netMissed == 0) {
            summaryLine = '+$netAttended attended today';
          } else if (netAttended == 0) {
            summaryLine = '$netMissed missed today';
          } else {
            summaryLine = '+$netAttended attended, $netMissed missed';
          }
        } else if (netHeld < 0) {
          summaryLine = 'Adjusted ($netHeld held)';
        } else if (points.length == 1) {
          summaryLine = 'Saved at ${baseline.compactTimeLabel}';
        } else {
          summaryLine = 'No change since ${baseline.compactTimeLabel}';
        }

        final hasPctDelta = points.length >= 2 && netPctDelta.abs() >= 0.05;

        return Container(
          decoration: _insightCardDecoration(context),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Checkpoints',
                    style: _insightFont(
                      color: textPrimary,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    ' • ${points.length}',
                    style: _insightFont(
                      color: textSub,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  if (hasPctDelta) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: netColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${netPctDelta >= 0 ? '+' : ''}${netPctDelta.toStringAsFixed(1)}%',
                        style: _insightFont(
                          color: netColor,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (_attendanceData != null)
                    InkWell(
                      onTap: saveCheckpointNow,
                      borderRadius: BorderRadius.circular(999),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        child: Text(
                          '+ Save',
                          style: _insightFont(
                            color: accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                summaryLine,
                style: _insightFont(
                  color: textSub,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 54,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: points.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final point = points[index];
                    final prevPoint = index > 0 ? points[index - 1] : null;
                    final isLast = index == points.length - 1;
                    final missed =
                        math.max(0, point.deltaHeld - point.deltaAttended);

                    final Color nodeColor;
                    if (point.deltaHeld > 0) {
                      nodeColor = missed == 0
                          ? AttendanceColors.safe(cs)
                          : (point.deltaAttended == 0
                              ? AttendanceColors.critical(cs)
                              : AttendanceColors.warning(cs));
                    } else if (point.deltaOverall > 0.05) {
                      nodeColor = AttendanceColors.safe(cs);
                    } else if (point.deltaOverall < -0.05) {
                      nodeColor = AttendanceColors.critical(cs);
                    } else {
                      nodeColor = accent;
                    }

                    final String? diffBadge = point.deltaHeld > 0
                        ? '+${point.deltaAttended}/${point.deltaHeld}'
                        : null;

                    return Material(
                      color: isLast
                          ? nodeColor.withValues(alpha: 0.12)
                          : cs.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _showDailyPointDetailModal(
                          context,
                          roll: roll,
                          point: point,
                          previousPoint: prevPoint,
                          index: index,
                          totalCount: points.length,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                point.compactTimeLabel,
                                style: _insightFont(
                                  color: textSub,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${point.overallPercentage.toStringAsFixed(1)}%',
                                    style: _insightFont(
                                      color: textPrimary,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  if (diffBadge != null) ...[
                                    const SizedBox(width: 5),
                                    Text(
                                      diffBadge,
                                      style: _insightFont(
                                        color: nodeColor,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showDailyPointDetailModal(
    BuildContext context, {
    required String roll,
    required DailyAttendancePoint point,
    required DailyAttendancePoint? previousPoint,
    required int index,
    required int totalCount,
  }) {
    final subjectDiffs =
        AttendanceHistoryService.diffCheckpointSubjects(point, previousPoint);
    final isFirst = index == 0;
    final isLast = index == totalCount - 1;
    final tag = isFirst
        ? 'Baseline'
        : (isLast ? 'Latest' : 'Checkpoint #${index + 1}');

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        final cs = Theme.of(sheetCtx).colorScheme;
        final isDark = appThemeNotifier.value.isDark;
        final accent = _isClassicUi ? U.primary : cs.primary;
        final sheetBg = _isClassicUi
            ? (isDark ? U.surfaceContainerHigh : U.surface)
            : cs.surfaceContainer;
        final textPrimary = _isClassicUi ? U.text : cs.onSurface;
        final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;
        final missed = math.max(0, point.deltaHeld - point.deltaAttended);

        return Container(
          height: MediaQuery.of(sheetCtx).size.height * 0.78,
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.25),
              width: 0.8,
            ),
          ),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: textSub.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Header
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.timeline_rounded,
                        color: accent,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                point.dayTimeLabel,
                                style: GoogleFonts.inter(
                                  color: textPrimary,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  tag,
                                  style: GoogleFonts.inter(
                                    color: accent,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            previousPoint != null
                                ? 'Compared against ${previousPoint.dayTimeLabel}'
                                : (point.isPriorDayBaseline
                                    ? 'Baseline from last saved attendance'
                                    : 'First checkpoint recorded on ${point.dateKey}'),
                            style: GoogleFonts.inter(
                              color: textSub,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Delete checkpoint',
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: cs.error.withValues(alpha: 0.8),
                        size: 20,
                      ),
                      onPressed: () async {
                        await AttendanceHistoryService.deleteDailyPoint(
                          roll,
                          point.id,
                        );
                        if (sheetCtx.mounted) {
                          Navigator.pop(sheetCtx);
                        }
                        _refreshTodayPoints(roll);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Overall Stat Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: accent.withValues(alpha: 0.2),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'OVERALL',
                            style: GoogleFonts.inter(
                              color: textSub,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                '${point.overallPercentage.toStringAsFixed(1)}%',
                                style: GoogleFonts.inter(
                                  color: textPrimary,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.8,
                                ),
                              ),
                              if (previousPoint != null &&
                                  point.deltaOverall.abs() >= 0.05) ...[
                                const SizedBox(width: 8),
                                Text(
                                  '${point.deltaOverall >= 0 ? '+' : ''}${point.deltaOverall.toStringAsFixed(1)}%',
                                  style: GoogleFonts.inter(
                                    color: point.deltaOverall >= 0
                                        ? U.green
                                        : U.red,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                      const Spacer(),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            'ATTENDED / HELD',
                            style: GoogleFonts.inter(
                              color: textSub,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${point.totalAttended} / ${point.totalClasses}',
                            style: GoogleFonts.inter(
                              color: textPrimary,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (point.deltaHeld > 0)
                            Text(
                              '+${point.deltaAttended} attended${missed > 0 ? ', $missed missed' : ''}',
                              style: GoogleFonts.inter(
                                color: missed == 0 ? U.green : U.red,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                Expanded(
                  child: ListView(
                    children: [
                      if (subjectDiffs.isNotEmpty) ...[
                        Text(
                          'CHANGED AT THIS CHECKPOINT',
                          style: GoogleFonts.inter(
                            color: textSub,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.7,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final diff in subjectDiffs) ...[
                          _buildCheckpointDiffRow(
                            diff,
                            textPrimary: textPrimary,
                            textSub: textSub,
                            cs: cs,
                          ),
                          const SizedBox(height: 8),
                        ],
                        const SizedBox(height: 12),
                      ],
                      Text(
                        'ALL SUBJECTS AT ${point.timeFormatted.toUpperCase()}',
                        style: GoogleFonts.inter(
                          color: textSub,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (point.subjects.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Center(
                            child: Text(
                              'No subject breakdown captured',
                              style: GoogleFonts.inter(
                                color: textSub,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        )
                      else
                        ...() {
                          final groupedPointSubjects =
                              groupAttendanceSubjects(point.subjects);
                          return [
                            for (int i = 0;
                                i < groupedPointSubjects.length;
                                i++) ...[
                              () {
                                final sub = groupedPointSubjects[i];
                                final sName = sub.name;
                                final sPct = sub.percentage;
                                final sHeld = sub.totalClasses;
                                final sAtt = sub.attendedClasses;
                                final pctColor = sub.isErrorData
                                    ? U.red
                                    : _percentageColor(sPct);
                                return Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              sName,
                                              style: GoogleFonts.inter(
                                                color: textPrimary,
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              sub.isErrorData
                                                  ? '${sub.duplicateCount} duplicate entries • Error data'
                                                  : '$sAtt / $sHeld classes attended',
                                              style: GoogleFonts.inter(
                                                color: sub.isErrorData
                                                    ? U.red
                                                    : textSub,
                                                fontSize: 11.5,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        sub.isErrorData
                                            ? 'Error ×${sub.duplicateCount}'
                                            : '${sPct.toStringAsFixed(1)}%',
                                        style: GoogleFonts.inter(
                                          color: pctColor,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }(),
                              if (i < groupedPointSubjects.length - 1)
                                Divider(
                                  height: 1,
                                  thickness: 0.4,
                                  color: cs.outlineVariant
                                      .withValues(alpha: 0.25),
                                ),
                            ],
                          ];
                        }(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCheckpointDiffRow(
    SubjectDelta diff, {
    required Color textPrimary,
    required Color textSub,
    required ColorScheme cs,
  }) {
    final missed = math.max(0, diff.heldDelta - diff.attendedDelta);
    final Color statusColor;
    final String statusLabel;

    if (diff.heldDelta > 0) {
      if (missed == 0) {
        statusColor = AttendanceColors.safe(cs);
        statusLabel = 'Present (+${diff.attendedDelta}/${diff.heldDelta})';
      } else if (diff.attendedDelta == 0) {
        statusColor = AttendanceColors.critical(cs);
        statusLabel = 'Absent (0/${diff.heldDelta})';
      } else {
        statusColor = AttendanceColors.warning(cs);
        statusLabel = '+${diff.attendedDelta}/${diff.heldDelta} attended';
      }
    } else {
      statusColor = diff.deltaPercentage >= 0
          ? AttendanceColors.safe(cs)
          : AttendanceColors.critical(cs);
      statusLabel =
          '${diff.deltaPercentage >= 0 ? '+' : ''}${diff.deltaPercentage.toStringAsFixed(1)}%';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: statusColor.withValues(alpha: 0.25),
          width: 0.7,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  diff.subjectName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    color: textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${diff.previousPercentage.toStringAsFixed(1)}% → ${diff.currentPercentage.toStringAsFixed(1)}%',
                  style: GoogleFonts.inter(
                    color: textSub,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              statusLabel,
              style: GoogleFonts.inter(
                color: statusColor,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _formatShortTime(DateTime? dt) {
    if (dt == null) return 'Baseline';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final targetDate = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(targetDate).inDays;

    final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final hourStr = hour12.toString().padLeft(2, '0');
    final minStr = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    final timeStr = '$hourStr:$minStr $ampm';

    if (diffDays == 0) {
      return 'Today, $timeStr';
    } else if (diffDays == 1) {
      return 'Yesterday, $timeStr';
    }

    final day = dt.day.toString().padLeft(2, '0');
    const monthNames = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final month = monthNames[dt.month - 1];
    return '$day $month, $timeStr';
  }

  Widget _buildDuplicateErrorSubjectCard(GroupedAttendanceSubject item) {
    final cs = Theme.of(context).colorScheme;
    final errorColor =
        _isClassicUi ? AttendanceColors.critical(cs) : cs.error;
    final cardColor = _isClassicUi
        ? AttendanceColors.cardSurface(cs, darkSurface: U.surfaceContainer)
        : (AttendanceColors.isDark(cs)
            ? cs.errorContainer.withValues(alpha: 0.24)
            : AttendanceColors.badgeFill(cs, cs.error, lightAlpha: 0.08));
    final borderColor = errorColor.withValues(alpha: _isClassicUi ? 0.42 : 0.35);
    final titleColor = _isClassicUi ? U.text : cs.onSurface;
    final subColor = _isClassicUi ? U.sub : cs.onSurfaceVariant;
    final summaryDetail = item.hasUniformValues
        ? '${item.duplicateCount} duplicate entries • ${item.attendedClasses}/${item.totalClasses} (${item.percentage.toStringAsFixed(1)}%)'
        : '${item.duplicateCount} duplicate entries • values differ';

    TextStyle fontStyle({
      required Color color,
      required double fontSize,
      FontWeight fontWeight = FontWeight.w500,
      double? letterSpacing,
    }) {
      return _isClassicUi
          ? GoogleFonts.robotoFlex(
              color: color,
              fontSize: fontSize,
              fontWeight: fontWeight,
              letterSpacing: letterSpacing,
            )
          : GoogleFonts.inter(
              color: color,
              fontSize: fontSize,
              fontWeight: fontWeight,
              letterSpacing: letterSpacing,
            );
    }

    return Material(
      color: cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: _isClassicUi
            ? M3Shapes.cardRadius
            : BorderRadius.circular(20),
        side: BorderSide(color: borderColor, width: 1.0),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          _showDuplicateErrorEntriesSheet(item);
        },
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: _isClassicUi ? 44 : 40,
                    height: _isClassicUi ? 44 : 40,
                    decoration: BoxDecoration(
                      color: errorColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(
                        _isClassicUi ? 14 : 12,
                      ),
                    ),
                    child: Icon(
                      Icons.error_outline_rounded,
                      color: errorColor,
                      size: _isClassicUi ? 22 : 20,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          style: fontStyle(
                            color: titleColor,
                            fontSize: _isClassicUi ? 15.5 : 15,
                            fontWeight: _isClassicUi
                                ? FontWeight.w700
                                : FontWeight.w600,
                            letterSpacing: _isClassicUi ? null : -0.2,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          summaryDetail,
                          style: fontStyle(
                            color: subColor,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: errorColor.withValues(alpha: 0.14),
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    child: Text(
                      'Error data',
                      style: fontStyle(
                        color: errorColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: errorColor.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: errorColor,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Site returned ${item.duplicateCount} subjects with this name. Grouped to keep view clean.',
                        style: fontStyle(
                          color: errorColor,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: errorColor,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showDuplicateErrorEntriesSheet(
    GroupedAttendanceSubject item,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        final cs = Theme.of(sheetCtx).colorScheme;
        final isDark = appThemeNotifier.value.isDark;
        final errorColor = _isClassicUi ? U.red : cs.error;
        final sheetBg = _isClassicUi
            ? (isDark ? U.surfaceContainerHigh : U.surface)
            : cs.surfaceContainer;
        final textPrimary = _isClassicUi ? U.text : cs.onSurface;
        final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;

        return Container(
          height: MediaQuery.of(sheetCtx).size.height * 0.72,
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.25),
              width: 0.8,
            ),
          ),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: textSub.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: errorColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.error_outline_rounded,
                        color: errorColor,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            style: GoogleFonts.inter(
                              color: textPrimary,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Error data • ${item.duplicateCount} duplicate entries',
                            style: GoogleFonts.inter(
                              color: errorColor,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: errorColor.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: errorColor.withValues(alpha: 0.25),
                      width: 0.8,
                    ),
                  ),
                  child: Text(
                    'The college portal returned ${item.duplicateCount} subjects with the exact same name. They have been grouped together and marked as error data.',
                    style: GoogleFonts.inter(
                      color: textPrimary,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'RAW PORTAL ENTRIES (${item.duplicateCount})',
                  style: GoogleFonts.inter(
                    color: textSub,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.separated(
                    itemCount: item.entries.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 1,
                      thickness: 0.4,
                      color: cs.outlineVariant.withValues(alpha: 0.25),
                    ),
                    itemBuilder: (_, index) {
                      final entry = item.entries[index];
                      final held =
                          (entry['totalClasses'] as num?)?.toInt() ??
                          (entry['held'] as num?)?.toInt() ??
                          0;
                      final attended =
                          (entry['attendedClasses'] as num?)?.toInt() ??
                          (entry['attended'] as num?)?.toInt() ??
                          0;
                      final pct =
                          (entry['percentage'] as num?)?.toDouble() ??
                          (held > 0 ? (attended / held) * 100.0 : 0.0);
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: errorColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '#${index + 1}',
                                style: GoogleFonts.inter(
                                  color: errorColor,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '$attended / $held classes',
                                style: GoogleFonts.inter(
                                  color: textPrimary,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Text(
                              '${pct.toStringAsFixed(1)}%',
                              style: GoogleFonts.inter(
                                color: textSub,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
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

  Widget _buildSubjectCard(
    GroupedAttendanceSubject item, {
    TodaySubjectChange? todayChange,
  }) {
    if (item.isErrorData) {
      return _buildDuplicateErrorSubjectCard(item);
    }
    final name = item.name;
    final totalClasses = item.totalClasses;
    final attendedClasses = item.attendedClasses;
    final percentage = item.percentage;
    final color = _percentageColor(percentage);
    final hasNoHeldClasses = item.hasNoClassesHeld;
    final classesNeeded = _classesNeededToRecover(
      attendedClasses,
      totalClasses,
    );
    final missableClasses = _missableClasses(attendedClasses, totalClasses);
    final bufferLine = hasNoHeldClasses
        ? 'No classes held'
        : percentage >= _targetPercentage
        ? missableClasses == 0
              ? 'At the $_targetPercentage% line'
              : 'Can miss $missableClasses more class${missableClasses == 1 ? '' : 'es'}'
        : classesNeeded == 0
        ? 'Needs attention'
        : 'Attend $classesNeeded more class${classesNeeded == 1 ? '' : 'es'} to reach $_targetPercentage%';

    final cs = Theme.of(context).colorScheme;
    final isDark = AttendanceColors.isDark(cs);
    final subjectKey = name.trim().toLowerCase();
    final livePrevSub = _livePrevSubjectPcts[subjectKey];
    final double? prevSubPct;
    final Object? subIncreaseKey;
    if (livePrevSub != null && percentage > livePrevSub + 0.005) {
      prevSubPct = livePrevSub;
      subIncreaseKey = 'live_sub_${subjectKey}_$_liveIncreaseEpoch';
    } else {
      prevSubPct = null;
      subIncreaseKey = null;
    }
    const subPlayOnce = true;
    final targetProgress =
        totalClasses == 0 ? 0.0 : (percentage / 100).clamp(0.0, 1.0);

    if (_isClassicUi) {
      return Container(
        decoration: BoxDecoration(
          color: AttendanceColors.cardSurface(
            cs,
            darkSurface: U.surfaceContainer,
          ),
          borderRadius: M3Shapes.cardRadius,
          border: Border.all(
            color: AttendanceColors.cardBorderColor(
              cs,
              isClassic: true,
              customBorder: U.outlineVariant,
            ),
            width: 0.8,
          ),
          boxShadow: AttendanceColors.cardShadow(cs),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AttendanceColors.badgeFill(
                        cs,
                        color,
                        darkAlpha: 0.14,
                        lightAlpha: 0.11,
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Center(
                      child: TimetableSubjectIconWidget(
                        googleIconId:
                            _userTimetable?.googleIconIdForAttendanceSubject(name),
                        fallbackIcon: _subjectIcon(name),
                        color: color,
                        size: 22,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: GoogleFonts.robotoFlex(
                            color: U.text,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$attendedClasses / $totalClasses classes attended',
                          style: GoogleFonts.robotoFlex(
                            color: U.sub,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AttendanceColors.badgeFill(
                            cs,
                            color,
                            darkAlpha: 0.12,
                            lightAlpha: 0.11,
                          ),
                          borderRadius: M3Shapes.fullRadius,
                        ),
                        child: AnimatedAttendancePercentage(
                          value: percentage,
                          previousValue: prevSubPct,
                          increaseKey: subIncreaseKey,
                          playOncePerSession: subPlayOnce,
                          style: GoogleFonts.robotoFlex(
                            color: color,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (todayChange != null && todayChange.hasChange) ...[
                        const SizedBox(height: 3),
                        _TodayDeltaIndicator(
                          deltaPercentage: todayChange.deltaPercentage,
                          attendedDelta: todayChange.attendedDelta,
                          missedDelta: todayChange.missedDelta,
                          isClassicUi: true,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: EdgeInsets.all(isDark ? 2 : 0),
                decoration: BoxDecoration(
                  color: AttendanceColors.progressTrack(
                    cs,
                    color,
                    isClassic: true,
                    darkTrack: U.surfaceContainerLowest,
                  ),
                  borderRadius: M3Shapes.fullRadius,
                ),
                child: ClipRRect(
                  borderRadius: M3Shapes.fullRadius,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: targetProgress),
                    duration: const Duration(milliseconds: 900),
                    curve: Curves.easeOutCubic,
                    builder: (_, barVal, _) => LinearProgressIndicator(
                      minHeight: 6,
                      backgroundColor: Colors.transparent,
                      valueColor: AlwaysStoppedAnimation<Color>(color),
                      value: barVal,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    hasNoHeldClasses
                        ? Icons.schedule_rounded
                        : percentage >= _targetPercentage
                        ? Icons.check_circle_outline_rounded
                        : Icons.info_outline_rounded,
                    size: 14,
                    color: (hasNoHeldClasses || percentage >= _targetPercentage)
                        ? U.sub
                        : color,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      bufferLine,
                      style: GoogleFonts.robotoFlex(
                        color:
                            (hasNoHeldClasses ||
                                percentage >= _targetPercentage)
                            ? U.sub
                            : color,
                        fontSize: 12,
                        fontWeight:
                            (hasNoHeldClasses ||
                                percentage >= _targetPercentage)
                            ? FontWeight.w500
                            : FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: AttendanceColors.cardSurface(cs),
        borderRadius: BorderRadius.circular(20),
        border: isDark
            ? null
            : Border.all(
                color: AttendanceColors.cardBorderColor(cs, isClassic: false),
                width: 0.8,
              ),
        boxShadow: AttendanceColors.cardShadow(cs),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AttendanceColors.badgeFill(
                      cs,
                      color,
                      darkAlpha: 0.14,
                      lightAlpha: 0.11,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: TimetableSubjectIconWidget(
                      googleIconId:
                          _userTimetable?.googleIconIdForAttendanceSubject(name),
                      fallbackIcon: _subjectIcon(name),
                      color: color,
                      size: 20,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$attendedClasses / $totalClasses classes',
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    AnimatedAttendancePercentage(
                      value: percentage,
                      previousValue: prevSubPct,
                      increaseKey: subIncreaseKey,
                      playOncePerSession: subPlayOnce,
                      style: GoogleFonts.inter(
                        color: color,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    if (todayChange != null && todayChange.hasChange) ...[
                      const SizedBox(height: 2),
                      _TodayDeltaIndicator(
                        deltaPercentage: todayChange.deltaPercentage,
                        attendedDelta: todayChange.attendedDelta,
                        missedDelta: todayChange.missedDelta,
                        isClassicUi: false,
                      ),
                    ],
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: targetProgress),
                duration: const Duration(milliseconds: 900),
                curve: Curves.easeOutCubic,
                builder: (_, barVal, _) => LinearProgressIndicator(
                  minHeight: 5,
                  backgroundColor: AttendanceColors.progressTrack(
                    cs,
                    color,
                    isClassic: false,
                  ),
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                  value: barVal,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              bufferLine,
              style: GoogleFonts.inter(
                color: (hasNoHeldClasses || percentage >= _targetPercentage)
                    ? cs.onSurfaceVariant
                    : color,
                fontSize: 12,
                fontWeight:
                    (hasNoHeldClasses || percentage >= _targetPercentage)
                    ? FontWeight.w400
                    : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState() {
    final cs = Theme.of(context).colorScheme;
    final failure = _lastFailure;
    final title = failure?.title ?? 'College portal unreachable';
    final summary = failure?.summary ??
        _errorMessage ??
        'The college website could not be reached right now.';
    final icon = switch (failure?.category) {
      AttendanceErrorCategory.noInternet => Icons.wifi_off_rounded,
      AttendanceErrorCategory.invalidCredentials => Icons.lock_outline_rounded,
      AttendanceErrorCategory.portalTimeout => Icons.schedule_rounded,
      AttendanceErrorCategory.serverError => Icons.dns_rounded,
      _ => Icons.cloud_off_rounded,
    };

    return Center(
      key: const ValueKey('attendance_error'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: cs.errorContainer.withValues(alpha: 0.6),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 32,
                color: cs.error,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              style: GoogleFonts.outfit(
                color: U.text,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              summary,
              style: GoogleFonts.outfit(
                color: U.sub,
                fontSize: 13.5,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
            if (failure != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Failed at: ${failure.stageLabel}'
                  '${failure.httpStatusCode != null ? ' • HTTP ${failure.httpStatusCode}' : ''}',
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 22),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                if (failure?.isCredentialIssue == true)
                  FilledButton.icon(
                    onPressed: () => setState(
                      () => _state = _AttendanceViewState.initial,
                    ),
                    icon: const Icon(Icons.edit_rounded, size: 18),
                    label: Text(
                      'Edit portal details',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                    ),
                  )
                else
                  FilledButton.icon(
                    onPressed: _savedCredentials == null
                        ? () => setState(
                              () => _state = _AttendanceViewState.initial,
                            )
                        : _refresh,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(
                      'Retry Connection',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                    ),
                  ),
                if (failure != null)
                  OutlinedButton.icon(
                    onPressed: () => _openFailureReport(failure),
                    icon: const Icon(Icons.bug_report_outlined, size: 18),
                    label: Text(
                      'View Report',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: _loadCachedAttendance,
                  icon: const Icon(Icons.history_rounded, size: 18),
                  label: Text(
                    'View Saved Attendance',
                    style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (failure?.isCredentialIssue != true) ...[
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: () => setState(
                  () => _state = _AttendanceViewState.initial,
                ),
                icon: Icon(Icons.edit_rounded, size: 16, color: cs.primary),
                label: Text(
                  'Edit portal details',
                  style: GoogleFonts.inter(
                    color: cs.primary,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      ),
    );
  }
}

/// Minimal borderless inline delta indicator for today's attendance change.
class _TodayDeltaIndicator extends StatelessWidget {
  const _TodayDeltaIndicator({
    required this.deltaPercentage,
    required this.attendedDelta,
    required this.missedDelta,
    required this.isClassicUi,
    this.showTodayLabel = false,
  });

  final double deltaPercentage;
  final int attendedDelta;
  final int missedDelta;
  final bool isClassicUi;
  final bool showTodayLabel;

  @override
  Widget build(BuildContext context) {
    final hasPct = deltaPercentage.abs() >= 0.05;
    final hasAtt = attendedDelta != 0;
    final hasMissed = missedDelta > 0;
    if (!hasPct && !hasAtt && !hasMissed) {
      return const SizedBox.shrink();
    }

    final cs = Theme.of(context).colorScheme;
    final bool isUp;
    final bool isDown;
    if (hasPct) {
      isUp = deltaPercentage > 0;
      isDown = deltaPercentage < 0;
    } else {
      isUp = attendedDelta > 0 && !hasMissed;
      isDown = (attendedDelta < 0 || hasMissed) && attendedDelta <= 0;
    }

    final Color arrowColor;
    final IconData arrowIcon;
    if (isUp) {
      arrowColor = AttendanceColors.safe(cs).withValues(alpha: 0.9);
      arrowIcon = Icons.north_east_rounded;
    } else if (isDown) {
      arrowColor = AttendanceColors.critical(cs).withValues(alpha: 0.9);
      arrowIcon = Icons.south_east_rounded;
    } else {
      arrowColor = AttendanceColors.warning(cs).withValues(alpha: 0.9);
      arrowIcon = Icons.swap_vert_rounded;
    }

    final String valueLabel;
    if (hasPct) {
      valueLabel = '${deltaPercentage.abs().toStringAsFixed(1)}%';
    } else if (attendedDelta > 0 && !hasMissed) {
      valueLabel = '+$attendedDelta';
    } else if (hasMissed && attendedDelta == 0) {
      valueLabel = '-$missedDelta';
    } else if (attendedDelta < 0 && !hasMissed) {
      valueLabel = '$attendedDelta';
    } else {
      valueLabel = '+$attendedDelta/-$missedDelta';
    }

    final primaryTextColor = isClassicUi
        ? U.sub.withValues(alpha: 0.92)
        : cs.onSurfaceVariant;
    final secondaryTextColor = isClassicUi
        ? U.sub.withValues(alpha: 0.72)
        : cs.onSurfaceVariant.withValues(alpha: 0.72);

    final fontSize = showTodayLabel ? 11.5 : 10.5;
    final iconSize = showTodayLabel ? 12.0 : 11.0;

    TextStyle textStyle(Color color, {FontWeight weight = FontWeight.w600}) {
      return isClassicUi
          ? GoogleFonts.robotoFlex(
              color: color,
              fontSize: fontSize,
              fontWeight: weight,
              height: 1.0,
              fontFeatures: const [FontFeature.tabularFigures()],
            )
          : GoogleFonts.inter(
              color: color,
              fontSize: fontSize,
              fontWeight: weight,
              letterSpacing: -0.1,
              height: 1.0,
              fontFeatures: const [FontFeature.tabularFigures()],
            );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(arrowIcon, size: iconSize, color: arrowColor),
        const SizedBox(width: 2),
        Text(valueLabel, style: textStyle(primaryTextColor)),
        if (showTodayLabel) ...[
          const SizedBox(width: 4),
          Text(
            'today',
            style: textStyle(secondaryTextColor, weight: FontWeight.w500),
          ),
        ],
      ],
    );
  }
}

class _GradientHero extends StatelessWidget {
  const _GradientHero({
    required this.icon,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    this.numericValue,
    this.previousNumericValue,
    this.increaseKey,
    this.playOncePerSession = false,
    this.accent,
    this.subtitleColor,
    this.detail,
    this.isClassicUi = false,
    this.todaySummary,
  });

  final IconData icon;
  final String eyebrow;
  final String title;
  final String subtitle;
  final double? numericValue;
  final double? previousNumericValue;
  final Object? increaseKey;
  final bool playOncePerSession;
  final Color? accent;
  final Color? subtitleColor;
  final String? detail;
  final bool isClassicUi;
  final TodayOverviewSummary? todaySummary;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = AttendanceColors.isDark(cs);
    final accentColor = accent ?? (isClassicUi ? U.primary : cs.primary);
    final showToday = todaySummary != null && todaySummary!.hasChange;

    if (isClassicUi) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: LinearGradient(
            colors: AttendanceColors.heroGradientColors(
              cs,
              accentColor,
              darkStart: U.card,
            ),
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          border: Border.all(
            color: AttendanceColors.heroBorderColor(
              cs,
              accentColor,
              darkBorder: U.border,
            ),
            width: 1.0,
          ),
          boxShadow: isDark
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 16,
                    offset: const Offset(0, 8),
                    spreadRadius: -2,
                  ),
                ]
              : AttendanceColors.cardShadow(cs),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: AttendanceColors.badgeFill(
                      cs,
                      accentColor,
                      darkAlpha: 0.16,
                      lightAlpha: 0.12,
                    ),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Icon(icon, color: accentColor, size: 24),
                ),
                const Spacer(),
                if (showToday)
                  _TodayDeltaIndicator(
                    deltaPercentage: todaySummary!.deltaPercentage,
                    attendedDelta: todaySummary!.attendedDelta,
                    missedDelta: todaySummary!.missedDelta,
                    isClassicUi: true,
                    showTodayLabel: true,
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              eyebrow,
              style: GoogleFonts.outfit(
                color: accentColor,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 8),
            if (numericValue != null)
              AnimatedAttendancePercentage(
                value: numericValue!,
                previousValue: previousNumericValue,
                increaseKey: increaseKey,
                playOncePerSession: playOncePerSession,
                style: GoogleFonts.outfit(
                  color: U.text,
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  height: 1,
                ),
              )
            else
              Text(
                title,
                style: GoogleFonts.outfit(
                  color: U.text,
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  height: 1,
                ),
              ),
            const SizedBox(height: 10),
            Text(
              subtitle,
              style: GoogleFonts.outfit(
                color: subtitleColor ?? U.sub,
                fontSize: 14,
                height: 1.45,
                fontWeight: subtitleColor == null
                    ? FontWeight.w500
                    : FontWeight.w700,
              ),
            ),
            if (detail != null && detail!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(Icons.person_outline_rounded, color: U.sub, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      detail!,
                      style: GoogleFonts.outfit(
                        color: U.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: AttendanceColors.cardSurface(cs),
        borderRadius: BorderRadius.circular(20),
        border: isDark
            ? null
            : Border.all(
                color: AttendanceColors.cardBorderColor(cs, isClassic: false),
                width: 0.8,
              ),
        boxShadow: AttendanceColors.cardShadow(cs),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                eyebrow,
                style: GoogleFonts.inter(
                  color: accentColor,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Icon(icon, color: accentColor, size: 20),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 8,
            runSpacing: 4,
            children: [
              if (numericValue != null)
                AnimatedAttendancePercentage(
                  value: numericValue!,
                  previousValue: previousNumericValue,
                  increaseKey: increaseKey,
                  playOncePerSession: playOncePerSession,
                  style: GoogleFonts.inter(
                    color: accentColor,
                    fontSize: 42,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -1.4,
                    height: 1.0,
                  ),
                )
              else
                Text(
                  title,
                  style: GoogleFonts.inter(
                    color: accentColor,
                    fontSize: 42,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -1.4,
                    height: 1.0,
                  ),
                ),
              if (showToday)
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: _TodayDeltaIndicator(
                    deltaPercentage: todaySummary!.deltaPercentage,
                    attendedDelta: todaySummary!.attendedDelta,
                    missedDelta: todaySummary!.missedDelta,
                    isClassicUi: false,
                    showTodayLabel: true,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            subtitle,
            style: GoogleFonts.inter(
              color: subtitleColor ?? cs.onSurfaceVariant,
              fontSize: 13.5,
              height: 1.4,
              fontWeight:
                  subtitleColor == null ? FontWeight.w400 : FontWeight.w600,
            ),
          ),
          if (detail != null && detail!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              detail!,
              style: GoogleFonts.inter(
                color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}


class _TodayStatusCard extends StatelessWidget {
  const _TodayStatusCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tint,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AttendanceColors.cardSurface(cs, darkSurface: U.surface),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: AttendanceColors.cardBorderColor(cs, customBorder: U.border),
        ),
        boxShadow: AttendanceColors.cardShadow(cs),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AttendanceColors.badgeFill(cs, tint),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: tint, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.outfit(
                    color: U.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: GoogleFonts.outfit(
                    color: U.sub,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TodayPulseButton extends StatelessWidget {
  const _TodayPulseButton({
    required this.animation,
    required this.onTap,
    this.isClassicUi = false,
  });

  final AnimationController animation;
  final VoidCallback onTap;
  final bool isClassicUi;

  @override
  Widget build(BuildContext context) {
    if (isClassicUi) {
      final isDark = appThemeNotifier.value.isDark;
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(100),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.08),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(100),
          child: Container(
            decoration: BoxDecoration(
              color: U.card,
              borderRadius: BorderRadius.circular(100),
              border: Border.all(
                color: U.border,
                width: 0.8,
              ),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(100),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.today_rounded,
                        color: U.primary,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Today',
                        style: GoogleFonts.plusJakartaSans(
                          color: U.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.primaryContainer,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.today_rounded,
                color: cs.onPrimaryContainer,
                size: 16,
              ),
              const SizedBox(width: 8),
              Text(
                'Today',
                style: GoogleFonts.inter(
                  color: cs.onPrimaryContainer,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TodaySubjectRow extends StatelessWidget {
  const _TodaySubjectRow({
    required this.name,
    required this.totalClasses,
    required this.attendedClasses,
    required this.percentage,
    required this.icon,
    this.googleIconId,
    required this.color,
  });

  final String name;
  final int totalClasses;
  final int attendedClasses;
  final double percentage;
  final IconData icon;
  final String? googleIconId;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AttendanceColors.cardSurface(cs, darkSurface: U.surface),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AttendanceColors.cardBorderColor(cs, customBorder: U.border),
        ),
        boxShadow: AttendanceColors.cardShadow(cs),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AttendanceColors.badgeFill(cs, color),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Center(
              child: TimetableSubjectIconWidget(
                googleIconId: googleIconId,
                fallbackIcon: icon,
                color: color,
                size: 18,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: GoogleFonts.outfit(
                    color: U.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '$attendedClasses / $totalClasses classes',
                  style: GoogleFonts.outfit(color: U.sub, fontSize: 12),
                ),
              ],
            ),
          ),
          Text(
            '${percentage.toStringAsFixed(0)}%',
            style: GoogleFonts.outfit(
              color: color,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _AttendanceDateSheet extends StatefulWidget {
  const _AttendanceDateSheet({
    required this.title,
    required this.dateLabel,
    required this.date,
    required this.credentials,
    required this.onRefresh,
    this.portalDateLabel,
    this.mode = _AttendanceRangeMode.period,
  });

  final String title;
  final String dateLabel;
  final DateTime date;
  final Map<String, String> credentials;
  final VoidCallback onRefresh;
  final String? portalDateLabel;
  final _AttendanceRangeMode mode;

  @override
  State<_AttendanceDateSheet> createState() => _AttendanceDateSheetState();
}

class _AttendanceDateSheetState extends State<_AttendanceDateSheet> {
  late Future<Map<String, dynamic>> _future;
  bool _isColoredMode = true;
  bool _isLoading = false;
  UserTimetable? _cachedTimetable;

  String _formatPortalDate(DateTime dt) {
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    return '$day-$month-${dt.year}';
  }

  @override
  void initState() {
    super.initState();
    debugPrint('[DEBUG][Sheet] initState called for: ${widget.title}');
    _loadPreference();
    _loadData();
    UserTimetableService.getCachedTimetable().then((tt) {
      if (mounted && tt != null) {
        setState(() => _cachedTimetable = tt);
      }
    });
  }

  Future<void> _loadPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool('attendance_colored_mode');
      if (mounted) {
        setState(() {
          _isColoredMode = saved ?? true;
        });
      }
    } catch (_) {}
  }

  void _loadData() {
    if (_isLoading) return;
    _isLoading = true;
    final portalDate = widget.portalDateLabel ?? _formatPortalDate(widget.date);
    debugPrint(
      '[DEBUG][Sheet] _loadData: title=${widget.title}, portalDate=$portalDate, mode=${widget.mode}',
    );

    final isAcet = widget.credentials['college'] == 'acet' || widget.credentials['college'] == 'aec';
    final serviceMode = isAcet
        ? (widget.mode == _AttendanceRangeMode.tillNow
              ? AttendanceRangeMode.tillNow
              : AttendanceRangeMode.period)
        : AttendanceRangeMode.period;

    debugPrint(
      '[DEBUG][Sheet] serviceMode=$serviceMode, college=${widget.credentials['college']}',
    );

    final Future<Map<String, dynamic>> fetchFuture;
    if (serviceMode == AttendanceRangeMode.tillNow) {
      debugPrint('[DEBUG][Sheet] Calling fetchAttendance (tillNow mode)');
      fetchFuture = AttendanceService.fetchAttendance(
        widget.credentials['rollNumber'] ?? '',
        widget.credentials['password'] ?? '',
        college: widget.credentials['college'] ?? 'aus',
        mode: serviceMode,
      );
    } else {
      debugPrint(
        '[DEBUG][Sheet] Calling fetchAttendance (period mode): fromDate=$portalDate, toDate=$portalDate',
      );
      fetchFuture = AttendanceService.fetchAttendance(
        widget.credentials['rollNumber'] ?? '',
        widget.credentials['password'] ?? '',
        college: widget.credentials['college'] ?? 'aus',
        fromDate: portalDate,
        toDate: portalDate,
        mode: serviceMode,
      );
    }
    _future = fetchFuture.then((data) {
      if (mounted &&
          data['fromCache'] != true &&
          data['attendanceUnavailable'] != true) {
        unawaited(WaveHaptics.smoothSuccess());
      }
      return data;
    }).whenComplete(() {
      _isLoading = false;
    });
  }

  Color _percentageColor(double value) {
    final cs = Theme.of(context).colorScheme;
    return AttendanceColors.statusForPercentage(
      cs,
      value,
      coloredMode: _isColoredMode,
      fallback: U.primary,
    );
  }

  IconData _subjectIcon(String subject) =>
      _resolveAttendanceSubjectIcon(subject, _cachedTimetable);

  String _friendlyErrorMessage(Object error) {
    final message = error.toString().replaceFirst('Exception: ', '').trim();
    if (message.isEmpty) {
      return 'Something went wrong while fetching attendance';
    }
    return message;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: U.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        border: Border.all(color: U.border),
      ),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: U.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                widget.title,
                style: GoogleFonts.outfit(
                  color: U.text,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Attendance for ${widget.dateLabel}',
                style: GoogleFonts.outfit(color: U.sub, fontSize: 13),
              ),
              const SizedBox(height: 18),
              StatefulBuilder(
                builder: (context, setSheetState) {
                  return FutureBuilder<Map<String, dynamic>>(
                    future: _future,
                    builder: (context, snapshot) {
                      debugPrint(
                        '[DEBUG][Sheet] FutureBuilder state: ${snapshot.connectionState}, hasError: ${snapshot.hasError}, hasData: ${snapshot.hasData}',
                      );

                      if (snapshot.connectionState == ConnectionState.waiting) {
                        debugPrint('[DEBUG][Sheet] Loading... showing spinner');
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 28),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const M3ExpressiveShapeLoader(size: 56),
                                const SizedBox(height: 12),
                                ValueListenableBuilder<AttendanceFetchStatus?>(
                                  valueListenable:
                                      AttendanceService.liveStatusNotifier,
                                  builder: (context, status, _) {
                                    final text = (status != null &&
                                            !status.isTerminal)
                                        ? status.message
                                        : 'Fetching attendance';
                                    return Text(
                                      text,
                                      style: GoogleFonts.outfit(
                                        color: U.sub,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      }

                      if (snapshot.hasError) {
                        debugPrint('[DEBUG][Sheet] Error: ${snapshot.error}');
                        final sheetFailure = snapshot.error is AttendanceFailure
                            ? snapshot.error as AttendanceFailure
                            : null;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _TodayStatusCard(
                              icon: Icons.cloud_off_rounded,
                              title: sheetFailure?.title ?? 'Could not load attendance',
                              subtitle: _friendlyErrorMessage(
                                snapshot.error ?? 'Something went wrong',
                              ),
                              tint: U.red,
                            ),
                            const SizedBox(height: 12),
                            if (sheetFailure != null) ...[
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: () {
                                    showAttendanceFailureReportDialog(
                                      context,
                                      failure: sheetFailure,
                                      onRetry: () {
                                        setSheetState(() {
                                          _loadData();
                                        });
                                      },
                                    );
                                  },
                                  icon: const Icon(Icons.bug_report_outlined),
                                  label: Text(
                                    'View problem report',
                                    style: GoogleFonts.outfit(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: () {
                                  setSheetState(() {
                                    _loadData();
                                  });
                                },
                                style: FilledButton.styleFrom(
                                  backgroundColor: U.primary,
                                  foregroundColor: U.bg,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                ),
                                icon: const Icon(Icons.refresh_rounded),
                                label: Text(
                                  'Try again',
                                  style: GoogleFonts.outfit(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      }

                      debugPrint('[DEBUG][Sheet] Data loaded successfully');
                      final dateData =
                          snapshot.data ?? const <String, dynamic>{};
                      final totalClasses =
                          (dateData['totalClasses'] as num?)?.toInt() ?? 0;
                      final totalAttended =
                          (dateData['totalAttended'] as num?)?.toInt() ?? 0;
                      final overall =
                          (dateData['overallPercentage'] as num?)?.toDouble() ??
                          0;
                      final subjects =
                          (dateData['subjects'] as List<dynamic>? ?? const [])
                              .cast<Map<String, dynamic>>();
                      final activeSubjects = groupAttendanceSubjects(
                        subjects.where((subject) {
                          final held =
                              (subject['totalClasses'] as num?)?.toInt() ?? 0;
                          return held > 0;
                        }).toList(),
                      );
                      final overallColor = _percentageColor(overall);

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _TodayStatusCard(
                            icon: totalClasses == 0
                                ? Icons.event_available_rounded
                                : Icons.calendar_today_rounded,
                            title: totalClasses == 0
                                ? 'No classes recorded'
                                : '$totalAttended of $totalClasses classes attended',
                            subtitle: totalClasses == 0
                                ? 'Nothing has been marked for this day.'
                                : '${overall.toStringAsFixed(1)}% attendance',
                            tint: totalClasses == 0 ? U.primary : overallColor,
                          ),
                          if (activeSubjects.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text(
                              'Subjects',
                              style: GoogleFonts.outfit(
                                color: U.text,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 10),
                            ...activeSubjects.map(
                              (subject) => Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _TodaySubjectRow(
                                  name: subject.isErrorData
                                      ? '${subject.name} (Error ×${subject.duplicateCount})'
                                      : subject.name,
                                  totalClasses: subject.totalClasses,
                                  attendedClasses: subject.attendedClasses,
                                  percentage: subject.percentage,
                                  icon: subject.isErrorData
                                      ? Icons.error_outline_rounded
                                      : _subjectIcon(subject.name),
                                  googleIconId: subject.isErrorData
                                      ? null
                                      : _cachedTimetable
                                          ?.googleIconIdForAttendanceSubject(
                                            subject.name,
                                          ),
                                  color: subject.isErrorData
                                      ? U.red
                                      : _percentageColor(subject.percentage),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: () {
                                setSheetState(() {
                                  _loadData();
                                });
                              },
                              style: FilledButton.styleFrom(
                                backgroundColor: U.primary,
                                foregroundColor: U.bg,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                              ),
                              icon: const Icon(Icons.refresh_rounded),
                              label: Text(
                                'Refresh',
                                style: GoogleFonts.outfit(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AcademicGrowthChartPainter extends CustomPainter {
  _AcademicGrowthChartPainter({
    required this.sgpas,
    required this.cgpa,
    required this.primaryColor,
    required this.textColor,
    required this.subTextColor,
    required this.gridColor,
    required this.isDark,
  });

  final List<double> sgpas;
  final double cgpa;
  final Color primaryColor;
  final Color textColor;
  final Color subTextColor;
  final Color gridColor;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (sgpas.isEmpty) return;

    final n = sgpas.length;
    const padL = 24.0;
    const padR = 24.0;
    const padT = 24.0;
    const padB = 26.0;

    final plotW = size.width - padL - padR;
    final plotH = size.height - padT - padB;

    double minVal = sgpas.reduce(math.min);
    double maxVal = sgpas.reduce(math.max);
    if (cgpa > 0) {
      if (cgpa < minVal) minVal = cgpa;
      if (cgpa > maxVal) maxVal = cgpa;
    }

    double range = maxVal - minVal;
    if (range < 0.8) range = 0.8;
    final plotMin = math.max(0.0, minVal - range * 0.4);
    final plotMax = math.min(10.0, maxVal + range * 0.35);

    double getY(double val) {
      final norm = (val - plotMin) / (plotMax - plotMin);
      return (size.height - padB) - norm * plotH;
    }

    double getX(int idx) {
      if (n == 1) return padL + plotW / 2;
      return padL + idx * (plotW / (n - 1));
    }

    // 1. Draw Average CGPA Dashed Reference Line
    if (cgpa > 0 && cgpa >= plotMin && cgpa <= plotMax) {
      final cgpaY = getY(cgpa);
      final dashPaint = Paint()
        ..color = primaryColor.withValues(alpha: 0.3)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke;

      const dashWidth = 4.0;
      const dashSpace = 4.0;
      double startX = padL;
      while (startX < size.width - padR) {
        canvas.drawLine(
          Offset(startX, cgpaY),
          Offset(math.min(startX + dashWidth, size.width - padR), cgpaY),
          dashPaint,
        );
        startX += dashWidth + dashSpace;
      }

      final cgpaSpan = TextSpan(
        text: 'Avg ${cgpa.toStringAsFixed(2)}',
        style: GoogleFonts.outfit(
          color: primaryColor.withValues(alpha: 0.75),
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
        ),
      );
      final tp = TextPainter(
        text: cgpaSpan,
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(size.width - padR - tp.width, cgpaY - tp.height - 2));
    }

    // 2. Compute Points
    final points = <Offset>[];
    for (int i = 0; i < n; i++) {
      points.add(Offset(getX(i), getY(sgpas[i])));
    }

    // 3. Draw Bezier Spline & Gradient Fill
    if (n > 1) {
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (int i = 0; i < n - 1; i++) {
        final p0 = points[i];
        final p1 = points[i + 1];
        final cx1 = p0.dx + (p1.dx - p0.dx) / 2;
        final cy1 = p0.dy;
        final cx2 = p0.dx + (p1.dx - p0.dx) / 2;
        final cy2 = p1.dy;
        path.cubicTo(cx1, cy1, cx2, cy2, p1.dx, p1.dy);
      }

      final fillPath = Path.from(path)
        ..lineTo(points.last.dx, size.height - padB + 6)
        ..lineTo(points.first.dx, size.height - padB + 6)
        ..close();

      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            primaryColor.withValues(alpha: 0.22),
            primaryColor.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromLTWH(padL, padT, plotW, plotH + 6))
        ..style = PaintingStyle.fill;

      canvas.drawPath(fillPath, fillPaint);

      final linePaint = Paint()
        ..color = primaryColor
        ..strokeWidth = 2.8
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;

      canvas.drawPath(path, linePaint);
    }

    // 4. Draw Data Points & Badges
    for (int i = 0; i < n; i++) {
      final pt = points[i];

      // Outer halo
      final haloPaint = Paint()
        ..color = primaryColor.withValues(alpha: 0.18)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(pt, 6.0, haloPaint);

      // Inner dot
      final dotPaint = Paint()
        ..color = primaryColor
        ..style = PaintingStyle.fill;
      canvas.drawCircle(pt, 3.8, dotPaint);

      final ringPaint = Paint()
        ..color = isDark ? const Color(0xFF1E201E) : Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8;
      canvas.drawCircle(pt, 3.8, ringPaint);

      // SGPA floating badge text above
      final sgpaText = sgpas[i].toStringAsFixed(2);
      final sgpaSpan = TextSpan(
        text: sgpaText,
        style: GoogleFonts.outfit(
          color: textColor,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
        ),
      );
      final sgpaTp = TextPainter(
        text: sgpaSpan,
        textDirection: TextDirection.ltr,
      )..layout();
      sgpaTp.paint(canvas, Offset(pt.dx - sgpaTp.width / 2, pt.dy - sgpaTp.height - 5));

      // Semester label below
      final semLabel = 'Sem ${i + 1}';
      final semSpan = TextSpan(
        text: semLabel,
        style: GoogleFonts.outfit(
          color: subTextColor,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      );
      final semTp = TextPainter(
        text: semSpan,
        textDirection: TextDirection.ltr,
      )..layout();
      semTp.paint(
        canvas,
        Offset(pt.dx - semTp.width / 2, size.height - padB + 8),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _AcademicGrowthChartPainter oldDelegate) {
    return oldDelegate.sgpas != sgpas ||
        oldDelegate.cgpa != cgpa ||
        oldDelegate.primaryColor != primaryColor ||
        oldDelegate.isDark != isDark;
  }
}

class _SheetOptionRow extends StatelessWidget {
  const _SheetOptionRow({
    required this.icon,
    required this.title,
    required this.onTap,
    this.trailing,
    this.trailingText,
    this.isDestructive = false,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final Widget? trailing;
  final String? trailingText;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = isDestructive ? cs.error : cs.onSurface;
    final iconColor = isDestructive ? cs.error : cs.onSurfaceVariant;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: iconColor),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                title,
                style: GoogleFonts.inter(
                  color: fg,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (trailing != null)
              trailing!
            else if (trailingText != null && trailingText!.isNotEmpty) ...[
              Text(
                trailingText!,
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: cs.onSurfaceVariant.withValues(alpha: 0.6),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SheetSortOptionRow extends StatelessWidget {
  const _SheetSortOptionRow({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Material(
      color: isSelected
          ? cs.primaryContainer.withValues(alpha: 0.4)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: isSelected ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  style: GoogleFonts.inter(
                    color: isSelected ? cs.primary : cs.onSurface,
                    fontSize: 14.5,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (isSelected)
                Icon(
                  Icons.check_rounded,
                  size: 20,
                  color: cs.primary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AttendanceUiStyleSheet extends StatelessWidget {
  const _AttendanceUiStyleSheet({
    required this.selectedStyle,
    required this.isFirstTimePrompt,
    required this.onSelect,
  });

  final AttendanceUiStyle selectedStyle;
  final bool isFirstTimePrompt;
  final ValueChanged<AttendanceUiStyle> onSelect;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                isFirstTimePrompt ? 'Choose Attendance UI' : 'Attendance UI',
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Pick your preferred layout',
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 16),
              _UiStyleOptionTile(
                title: 'Classic',
                subtitle: 'Gradient cards & glass nav',
                icon: Icons.layers_outlined,
                isSelected: selectedStyle == AttendanceUiStyle.classic,
                onTap: () => onSelect(AttendanceUiStyle.classic),
              ),
              const SizedBox(height: 10),
              _UiStyleOptionTile(
                title: 'Minimal',
                subtitle: 'Clean, flat M3 layout',
                icon: Icons.view_agenda_outlined,
                isSelected: selectedStyle == AttendanceUiStyle.minimal,
                onTap: () => onSelect(AttendanceUiStyle.minimal),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UiStyleOptionTile extends StatelessWidget {
  const _UiStyleOptionTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Material(
      color: isSelected
          ? cs.primaryContainer.withValues(alpha: 0.35)
          : cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isSelected
              ? cs.primary
              : cs.outlineVariant.withValues(alpha: 0.35),
          width: isSelected ? 1.6 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(
                icon,
                size: 22,
                color: isSelected ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                isSelected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 22,
                color: isSelected
                    ? cs.primary
                    : cs.onSurfaceVariant.withValues(alpha: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

