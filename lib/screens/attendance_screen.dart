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
import '../services/attendance_service.dart';
import '../services/secure_storage_service.dart';
import '../widgets/utopia_snackbar.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../models/user_timetable.dart';
import '../services/google_icon_service.dart';
import '../services/user_timetable_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/connect_attendance_view.dart';
import '../widgets/desktop_shell_scope.dart';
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
  String? _portalErrorMessage;
  DateTime? _lastSyncTime;
  final Set<int> _expandedSemesters = {};
  final Map<String, Future<Map<String, dynamic>>> _calendarFutures = {};
  Future<List<DailyAttendancePoint>>? _todayPointsFuture;
  String? _todayPointsRoll;
  Future<AttendanceComparison>? _comparisonFuture;
  String? _comparisonKey;
  bool _showAllTrendSubjects = false;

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

  // ── Attendance UI style (Classic vs Minimal) ──
  static const String _uiStylePrefKey = 'attendance_ui_style';
  AttendanceUiStyle _uiStyle = AttendanceUiStyle.minimal;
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
          _needsUiStylePrompt = true;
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
    unawaited(_loadShowTodayPreference());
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
      final timetable = await UserTimetableService.getTimetable();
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
      if (!mounted) {
        return;
      }
      setState(() {
        _errorMessage = 'Could not load saved attendance credentials';
        _state = _AttendanceViewState.error;
      });
    }
  }

  /// Directly fetches fresh attendance from college portal in background.
  /// Updates screen immediately on success. If failed, preserves cached data and flags portal as down.
  Future<void> _fetchAttendanceLive({
    required String rollNumber,
    required String password,
    required String college,
    _AttendanceRangeMode mode = _AttendanceRangeMode.tillNow,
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
        _portalErrorMessage = null;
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

      unawaited(
        AttendanceHistoryService.recordSnapshot(trimmedRoll, result).then((_) {
          _refreshTodayPoints(trimmedRoll);
        }),
      );

      // SUCCESS: Immediately update values on the screen!
      setState(() {
        _attendanceData = result;
        _isFromCache = false;
        _lastSyncTime = DateTime.now();
        _cacheAgeLabel = 'just now';
        _isSyncingLive = false;
        _portalDown = false;
        _portalErrorMessage = null;
        _state = _AttendanceViewState.loaded;
      });
    } catch (e) {
      debugPrint('[AttendanceScreen] live fetch failed: $e');
      if (!mounted || reqId != _fetchUiRequestId) {
        return;
      }

      final message = _friendlyErrorMessage(e);
      if (_attendanceData != null) {
        // Keep previous cached attendance on screen and mark portal as down!
        // Also check if academic insights were saved in cache during the attempt!
        final cached = await AttendanceCacheService.load(trimmedRoll);
        if (!mounted || reqId != _fetchUiRequestId) return;
        setState(() {
          _isSyncingLive = false;
          _portalDown = true;
          _portalErrorMessage = message;
          if (cached?.data['academicInsights'] != null) {
            _attendanceData!['academicInsights'] =
                cached!.data['academicInsights'];
          }
        });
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
            _portalErrorMessage = message;
            _state = _AttendanceViewState.loaded;
          });
        } else {
          setState(() {
            _errorMessage = message;
            _state = _AttendanceViewState.error;
            _isSyncingLive = false;
            _portalDown = true;
          });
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
      unawaited(
        AttendanceHistoryService.recordSnapshot(trimmedRoll, result).then((_) {
          _refreshTodayPoints(trimmedRoll);
        }),
      );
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
        _attendanceData = finalData;
        _isFromCache = isPreservedFromCache;
        _cacheAgeLabel = finalData['cacheAgeLabel'] as String? ?? 'just now';
        _lastSyncTime = DateTime.now();
        _isSyncingLive = false;
        _portalDown = false;
        _portalErrorMessage = finalData['attendanceUnavailable'] == true ? 'Attendance records unavailable' : null;
        _state = _AttendanceViewState.loaded;
      });
    } catch (e) {
      if (!mounted || reqId != _fetchUiRequestId) {
        return;
      }
      _isFetchingInitial = false;
      final message = _friendlyErrorMessage(e);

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
          _portalErrorMessage = message;
          _state = _AttendanceViewState.loaded;
        });
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Portal is currently down. Showing saved attendance.',
            tone: UtopiaSnackBarTone.info,
          );
        }
        return;
      }

      if (keepFormOnFailure) {
        if (!mounted) return;
        setState(() => _state = _AttendanceViewState.initial);
        showUtopiaSnackBar(
          context,
          message: message,
          tone: UtopiaSnackBarTone.error,
        );
        return;
      }

      setState(() {
        _errorMessage = message;
        _state = _AttendanceViewState.error;
      });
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
      );
    } else {
      await _fetchAttendance(
        rollNumber: credentials['rollNumber'] ?? '',
        password: credentials['password'] ?? '',
        college: credentials['college'] ?? 'aus',
        saveCredentials: false,
        keepFormOnFailure: false,
        mode: _AttendanceRangeMode.tillNow,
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
              ? const Color(0xFF10B981)
              : cs.primary;
        } else if (_portalDown) {
          label = 'Sync failed';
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
          onTap: _isSyncingLive ? null : _refresh,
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
                ],
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: Text(
                    label,
                    key: ValueKey<String>(label),
                    style: GoogleFonts.inter(
                      color: color,
                      fontSize: 12.5,
                      fontWeight: _isSyncingLive ? FontWeight.w600 : FontWeight.w500,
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
            child: _portalDown &&
                    _portalErrorMessage != null &&
                    _portalErrorMessage!.isNotEmpty
                ? Tooltip(
                    message: _portalErrorMessage!,
                    child: indicator,
                  )
                : indicator,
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
    if (!mounted) {
      return;
    }
    setState(() {
      _savedCredentials = null;
      _attendanceData = null;
      _errorMessage = null;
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
                        icon: Icons.dashboard_customize_outlined,
                        title: 'Attendance UI',
                        trailingText: _isClassicUi ? 'Classic' : 'Minimal',
                        onTap: () {
                          Navigator.pop(ctx);
                          _showUiStylePickerSheet();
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

  // ── Academic Insights Section (AUS Portal) ──
  Widget _buildAcademicInsightsSection(Map<String, dynamic> data) {
    final academic = data['academicInsights'] as Map<String, dynamic>?;

    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.school_rounded, color: U.dim, size: 16),
              const SizedBox(width: 8),
              Text(
                'ACADEMIC INSIGHTS',
                style: GoogleFonts.outfit(
                  color: U.dim,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (academic == null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: U.surfaceContainer,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: U.outlineVariant.withValues(alpha: 0.3),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, color: U.sub, size: 18),
                  const SizedBox(width: 10),
                  Text(
                    _isSyncingLive ? 'Fetching marks...' : 'Marks unavailable',
                    style: GoogleFonts.outfit(
                      color: U.sub,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            _buildCgpaHeroCard(academic),
            const SizedBox(height: 12),
            _buildSemestersBreakdown(academic),
            const SizedBox(height: 14),
            _buildAcademicGrowthGraph(academic),
          ],
        ],
      ),
    ).animate().fadeIn(duration: 250.ms);
  }

  Widget _buildCgpaHeroCard(Map<String, dynamic> academic) {
    final cgpa = (academic['cgpa'] as num?)?.toDouble() ?? 0.0;
    final passed = (academic['passed'] as num?)?.toInt() ?? 0;
    final failed = (academic['failed'] as num?)?.toInt() ?? 0;
    final credits = (academic['credits'] ?? '').toString().trim();

    final isDark = appThemeNotifier.value.isDark;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? U.surfaceContainerHigh : U.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: U.outlineVariant.withValues(alpha: 0.3),
          width: 0.8,
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                'CGPA',
                style: GoogleFonts.outfit(
                  color: U.sub,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                cgpa.toStringAsFixed(2),
                style: GoogleFonts.outfit(
                  color: U.text,
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  height: 1.0,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '/ 10',
                style: GoogleFonts.outfit(
                  color: U.sub,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildSimpleStatPill(
                label: 'Passed',
                value: '$passed',
                color: U.green,
              ),
              _buildSimpleStatPill(
                label: 'Backlogs',
                value: '$failed',
                color: failed == 0 ? U.green : U.red,
              ),
              if (credits.isNotEmpty && credits != '0' && credits != '0.0')
                _buildSimpleStatPill(
                  label: 'Credits',
                  value: credits,
                  color: U.primary,
                ),
              if ((academic['percentage'] ?? '').toString().trim().isNotEmpty)
                _buildSimpleStatPill(
                  label: 'Overall',
                  value: '${(academic['percentage'] ?? '').toString().trim()}%',
                  color: U.peach,
                ),
              if ((academic['activityPoints'] ?? '').toString().trim().isNotEmpty &&
                  (academic['activityPoints'] ?? '').toString().trim() != '0')
                _buildSimpleStatPill(
                  label: 'Activity',
                  value: '${(academic['activityPoints'] ?? '').toString().trim()} pts',
                  color: const Color(0xFF6366F1),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSimpleStatPill({
    required String label,
    required String value,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$value ',
            style: GoogleFonts.outfit(
              color: color,
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            label,
            style: GoogleFonts.outfit(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSemestersBreakdown(Map<String, dynamic> academic) {
    final semesters = (academic['semesters'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>();

    if (semesters.isEmpty) return const SizedBox.shrink();

    final isDark = appThemeNotifier.value.isDark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: semesters.asMap().entries.map((entry) {
        final idx = entry.key;
        final sem = entry.value;
        final title = sem['title'] as String? ?? 'Semester ${idx + 1}';
        final sgpa = (sem['sgpa'] as num?)?.toDouble() ?? 0.0;
        final credits = (sem['credits'] as String? ?? '').trim();
        final courses = (sem['courses'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>();
        final isExpanded = _expandedSemesters.contains(idx);

        String displayTitle = title;
        if (title.contains('Semester')) {
          displayTitle = title.replaceAll('-', ' – ');
        }

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: isDark ? U.surfaceContainerHigh : U.surfaceContainer,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isExpanded
                  ? U.primary.withValues(alpha: 0.35)
                  : U.outlineVariant.withValues(alpha: 0.22),
              width: 0.8,
            ),
          ),
          child: Column(
            children: [
              InkWell(
                onTap: () {
                  setState(() {
                    if (isExpanded) {
                      _expandedSemesters.remove(idx);
                    } else {
                      _expandedSemesters.add(idx);
                    }
                  });
                },
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: U.primary.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Center(
                          child: Text(
                            'S${idx + 1}',
                            style: GoogleFonts.outfit(
                              color: U.primary,
                              fontSize: 13,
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
                              style: GoogleFonts.outfit(
                                color: U.text,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${courses.length} subjects${credits.isNotEmpty ? ' • $credits cr' : ''}',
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
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                        decoration: BoxDecoration(
                          color: U.primary.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: U.primary.withValues(alpha: 0.20),
                            width: 0.6,
                          ),
                        ),
                        child: Text(
                          '${sgpa.toStringAsFixed(2)} SGPA',
                          style: GoogleFonts.outfit(
                            color: U.primary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      AnimatedRotation(
                        turns: isExpanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: U.sub,
                          size: 22,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              if (isExpanded && courses.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Divider(
                    height: 1,
                    thickness: 0.6,
                    color: U.outlineVariant.withValues(alpha: 0.2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  child: Column(
                    children: courses.map((c) => _buildCourseRow(c)).toList(),
                  ),
                ),
              ],
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildCourseRow(Map<String, dynamic> c) {
    final code = c['courseCode'] as String? ?? '';
    final name = c['courseName'] as String? ?? '';
    final grade = (c['grade'] as String? ?? '').trim();
    final points = (c['points'] as String? ?? '').trim();
    final credits = (c['credits'] as String? ?? '').trim();
    final isFail = grade == 'F' || (c['result'] ?? '').toString().toUpperCase() == 'FAIL';

    final isDark = appThemeNotifier.value.isDark;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: isDark
            ? U.surfaceContainerLowest.withValues(alpha: 0.5)
            : U.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: U.outlineVariant.withValues(alpha: 0.18),
          width: 0.6,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: isFail
                  ? U.red.withValues(alpha: 0.12)
                  : (grade == 'O' || grade == 'S' || grade == 'A'
                      ? U.primary.withValues(alpha: 0.10)
                      : (isDark ? U.surfaceContainerHigh : U.surfaceContainerHighest.withValues(alpha: 0.6))),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: isFail
                    ? U.red.withValues(alpha: 0.3)
                    : (grade == 'O' || grade == 'S' || grade == 'A'
                        ? U.primary.withValues(alpha: 0.25)
                        : U.outlineVariant.withValues(alpha: 0.2)),
                width: 0.6,
              ),
            ),
            child: Center(
              child: Text(
                grade.isNotEmpty ? grade : '—',
                style: GoogleFonts.outfit(
                  color: isFail
                      ? U.red
                      : (grade == 'O' || grade == 'S' || grade == 'A' ? U.primary : U.text),
                  fontSize: 13,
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
                  name,
                  style: GoogleFonts.outfit(
                    color: U.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.1,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (credits.isNotEmpty && credits != '0' && credits != '0.0') '$credits credits',
                    if (code.isNotEmpty && code != name) code,
                    if (isFail) 'Backlog',
                  ].join(' • '),
                  style: GoogleFonts.outfit(
                    color: isFail ? U.red : U.sub,
                    fontSize: 11,
                    fontWeight: isFail ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (isFail)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: U.red.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: U.red.withValues(alpha: 0.3), width: 0.7),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '0',
                    style: GoogleFonts.outfit(
                      color: U.red,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    'pts',
                    style: GoogleFonts.outfit(
                      color: U.red,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: (points == '10' || points == '9')
                    ? U.primary.withValues(alpha: 0.12)
                    : (isDark
                        ? U.surfaceContainerHigh
                        : U.surfaceContainerHighest.withValues(alpha: 0.5)),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: (points == '10' || points == '9')
                      ? U.primary.withValues(alpha: 0.25)
                      : U.outlineVariant.withValues(alpha: 0.2),
                  width: 0.6,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    points.isNotEmpty ? points : '—',
                    style: GoogleFonts.outfit(
                      color: (points == '10' || points == '9') ? U.primary : U.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    'pts',
                    style: GoogleFonts.outfit(
                      color: (points == '10' || points == '9')
                          ? U.primary.withValues(alpha: 0.8)
                          : U.sub,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAcademicGrowthGraph(Map<String, dynamic> academic) {
    final semesters = (academic['semesters'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>();

    if (semesters.isEmpty) return const SizedBox.shrink();

    final sgpas = <double>[];
    for (final s in semesters) {
      sgpas.add((s['sgpa'] as num?)?.toDouble() ?? 0.0);
    }

    final cgpa = (academic['cgpa'] as num?)?.toDouble() ?? 0.0;
    final isDark = appThemeNotifier.value.isDark;

    double delta = 0.0;
    if (sgpas.length >= 2) {
      delta = sgpas.last - sgpas.first;
    }

    double highestSgpa = 0.0;
    int highestSemIdx = 0;
    for (int i = 0; i < sgpas.length; i++) {
      if (sgpas[i] >= highestSgpa) {
        highestSgpa = sgpas[i];
        highestSemIdx = i + 1;
      }
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark ? U.surfaceContainerHigh : U.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: U.outlineVariant.withValues(alpha: 0.25),
          width: 0.8,
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: U.primary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.trending_up_rounded, color: U.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Performance & Growth',
                      style: GoogleFonts.outfit(
                        color: U.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'SGPA progression across semesters',
                      style: GoogleFonts.outfit(
                        color: U.sub,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (sgpas.length >= 2)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: (delta >= 0 ? U.green : U.red).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: (delta >= 0 ? U.green : U.red).withValues(alpha: 0.25),
                      width: 0.6,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        delta >= 0
                            ? Icons.arrow_upward_rounded
                            : Icons.arrow_downward_rounded,
                        color: delta >= 0 ? U.green : U.red,
                        size: 13,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(2)}',
                        style: GoogleFonts.outfit(
                          color: delta >= 0 ? U.green : U.red,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),

          // Graph Canvas
          SizedBox(
            height: 140,
            width: double.infinity,
            child: CustomPaint(
              painter: _AcademicGrowthChartPainter(
                sgpas: sgpas,
                cgpa: cgpa,
                primaryColor: U.primary,
                textColor: U.text,
                subTextColor: U.sub,
                gridColor: U.outlineVariant.withValues(alpha: 0.25),
                isDark: isDark,
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Metric Insight Tiles
          Row(
            children: [
              Expanded(
                child: _buildGrowthMetricTile(
                  label: 'Highest SGPA',
                  value: highestSgpa.toStringAsFixed(2),
                  subValue: 'Sem $highestSemIdx',
                  color: U.green,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildGrowthMetricTile(
                  label: 'Latest SGPA',
                  value: sgpas.isNotEmpty ? sgpas.last.toStringAsFixed(2) : '—',
                  subValue: 'Sem ${sgpas.length}',
                  color: U.primary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildGrowthMetricTile(
                  label: 'Cumulative',
                  value: cgpa > 0 ? cgpa.toStringAsFixed(2) : '—',
                  subValue: 'CGPA',
                  color: U.peach,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildGrowthMetricTile({
    required String label,
    required String value,
    required String subValue,
    required Color color,
  }) {
    final isDark = appThemeNotifier.value.isDark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? U.surfaceContainerLowest.withValues(alpha: 0.5) : U.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: U.outlineVariant.withValues(alpha: 0.15),
          width: 0.6,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.outfit(
              color: U.sub,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 3),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: GoogleFonts.outfit(
                  color: color,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  subValue,
                  style: GoogleFonts.outfit(
                    color: U.sub,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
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
    if (value <= 0) {
      return U.primary;
    }
    if (_isColoredMode) {
      if (value < 65) {
        return const Color(0xFFEF4444); // Red (<65%)
      }
      if (value <= 75) {
        return const Color(0xFFF59E0B); // Yellow (65-75%)
      }
      return const Color(0xFF10B981); // Green (>75%)
    }
    // Coloured Mode OFF: Return default theme primary accent
    return U.primary;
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

  String _heroStatusText(int belowTargetCount, {int totalSubjects = 1, double overall = 100}) {
    if (totalSubjects == 0 || overall <= 0) {
      return 'Attendance records unavailable';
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
                            ? 'Portal offline • Showing cached'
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
                  badgeColor = const Color(0xFF10B981);
                  badgeIcon = Icons.check_circle_rounded;
                } else if (isRecovering) {
                  badgeColor = const Color(0xFFF59E0B);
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

  Widget _buildLoadedState() {
    final cs = Theme.of(context).colorScheme;
    final isDesktop = isDesktopLayout(context);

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

  List<Map<String, dynamic>> _getProcessedSubjects(List<Map<String, dynamic>> rawSubjects) {
    List<Map<String, dynamic>> list = List.from(rawSubjects);

    switch (_selectedSortFilter) {
      case AttendanceFilterSort.defaultOrder:
        return list;
      case AttendanceFilterSort.lowestFirst:
        list.sort((a, b) {
          final aPct = (a['percentage'] as num?)?.toDouble() ?? 0.0;
          final bPct = (b['percentage'] as num?)?.toDouble() ?? 0.0;
          return aPct.compareTo(bPct);
        });
        return list;
      case AttendanceFilterSort.highestFirst:
        list.sort((a, b) {
          final aPct = (a['percentage'] as num?)?.toDouble() ?? 0.0;
          final bPct = (b['percentage'] as num?)?.toDouble() ?? 0.0;
          return bPct.compareTo(aPct);
        });
        return list;
      case AttendanceFilterSort.criticalOnly:
        return list.where((s) {
          final pct = (s['percentage'] as num?)?.toDouble() ?? 0.0;
          return pct < _targetPercentage.toDouble();
        }).toList();
      case AttendanceFilterSort.alphabetical:
        list.sort((a, b) {
          final aName = (a['subject'] ?? '').toString();
          final bName = (b['subject'] ?? '').toString();
          return aName.toLowerCase().compareTo(bName.toLowerCase());
        });
        return list;
      case AttendanceFilterSort.mostClasses:
        list.sort((a, b) {
          final aHeld = (a['totalClasses'] as num?)?.toInt() ?? 0;
          final bHeld = (b['totalClasses'] as num?)?.toInt() ?? 0;
          return bHeld.compareTo(aHeld);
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
            : U.surfaceContainerHigh)
        : (isFiltered ? cs.primaryContainer : cs.surfaceContainer);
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
    final data = _attendanceData ?? const <String, dynamic>{};
    final subjects = (data['subjects'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final processedSubjects = _getProcessedSubjects(subjects);
    final studentName = (data['studentName'] as String? ?? '').trim();
    final overall = (data['overallPercentage'] as num?)?.toDouble() ?? 0;
    final overallColor = _percentageColor(overall);
    final belowTarget = subjects.where((subject) {
      final percentage = (subject['percentage'] as num?)?.toDouble() ?? 0;
      return percentage < _targetPercentage;
    }).length;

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
                        subtitle: _heroStatusText(
                          belowTarget,
                          totalSubjects: subjects.length,
                          overall: overall,
                        ),
                        detail: studentName.isEmpty ? null : studentName,
                        accent: (overall <= 0 || subjects.isEmpty)
                            ? U.primary
                            : overallColor,
                        subtitleColor: (overall <= 0 || subjects.isEmpty)
                            ? U.sub
                            : (belowTarget > 0 ? U.red : null),
                        isClassicUi: _isClassicUi,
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
                                          ? '${processedSubjects.length} of ${subjects.length} subjects in danger'
                                          : '${processedSubjects.length} subjects enrolled')
                                      : (_selectedSortFilter ==
                                              AttendanceFilterSort.criticalOnly
                                          ? '${processedSubjects.length} of ${subjects.length} below target'
                                          : '${processedSubjects.length} subjects'),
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
                        color: U.surfaceContainer,
                        borderRadius: M3Shapes.cardRadius,
                        border: Border.all(
                          color: U.outlineVariant.withValues(alpha: 0.35),
                          width: 0.8,
                        ),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: U.green.withValues(alpha: 0.14),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(Icons.verified_rounded, color: U.green, size: 26),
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
                      (context, index) => Padding(
                        padding: EdgeInsets.only(
                          bottom: index == processedSubjects.length - 1 ? 0 : 12,
                        ),
                        child: _buildSubjectCard(processedSubjects[index]),
                      ),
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
            color: U.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: U.border),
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
                      color: U.card,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: U.border),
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

    if (_userTimetable == null) {
      return Container(
        margin: const EdgeInsets.only(top: 20),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: U.card,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: U.border.withValues(alpha: 0.8),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: appThemeNotifier.value.isDark ? 0.2 : 0.03),
              blurRadius: 16,
              offset: const Offset(0, 8),
              spreadRadius: -2,
            ),
          ],
        ),
        child: Column(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: U.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.calendar_month_rounded, color: U.primary, size: 22),
            ),
            const SizedBox(height: 14),
            Text(
              "Tomorrow's Predictor Not Synced",
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                color: U.text,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              "Set up your timetable in Explore → Timetable to see if you can safely miss tomorrow's classes!",
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                color: U.sub,
                fontSize: 12,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.tonalIcon(
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const TimetableScreen()),
                );
                await _reloadTimetableOnly();
              },
              icon: const Icon(Icons.calendar_view_week_rounded, size: 17),
              label: Text(
                'Open Timetable',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final now = DateTime.now();
    final tomorrow = now.add(const Duration(days: 1));
    final tomorrowDayKey = _weekdayKey(tomorrow);

    final timetableDay = _userTimetable!.week.firstWhere(
      (d) => d.day.toLowerCase().startsWith(tomorrowDayKey.toLowerCase()),
      orElse: () => const TimetableDay(day: '', slots: []),
    );

    final tomorrowSlots = timetableDay.slots
        .where((slot) => slot.trim().isNotEmpty && slot.trim().toLowerCase() != 'free')
        .toList();

    if (tomorrowSlots.isEmpty) {
      return Container(
        margin: const EdgeInsets.only(top: 20),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: U.card,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: U.border.withValues(alpha: 0.8),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: appThemeNotifier.value.isDark ? 0.2 : 0.03),
              blurRadius: 16,
              offset: const Offset(0, 8),
              spreadRadius: -2,
            ),
          ],
        ),
        child: Column(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: U.green.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.wb_sunny_outlined, color: U.green, size: 22),
            ),
            const SizedBox(height: 14),
            Text(
              "Tomorrow: No Classes!",
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                color: U.text,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              "Tomorrow is a free day or weekend. Sleep in and relax!",
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                color: U.sub,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
        ),
      );
    }

    // Parse overall subjects and build predictions
    final data = _attendanceData ?? const <String, dynamic>{};
    final subjects = (data['subjects'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();

    final List<Map<String, dynamic>> subjectPredictions = [];
    int totalTomorrowCount = 0;
    int totalCanMissCount = 0;
    bool hasDanger = false;

    for (final subject in subjects) {
      final name = (subject['subject'] ?? 'Subject').toString();
      final totalClasses = (subject['totalClasses'] as num?)?.toInt() ?? 0;
      final attendedClasses = (subject['attendedClasses'] as num?)?.toInt() ?? 0;
      final percentage = (subject['percentage'] as num?)?.toDouble() ?? 0;

      final tomorrowCount = tomorrowSlots.where((slot) => _isSubjectMatch(name, slot)).length;
      if (tomorrowCount == 0) continue;

      totalTomorrowCount += tomorrowCount;

      // Predictions
      final newTotal = totalClasses + tomorrowCount;
      final newAttendedIfAttendAll = attendedClasses + tomorrowCount;
      final percentageIfAttendAll = newTotal == 0 ? 0.0 : (newAttendedIfAttendAll / newTotal) * 100;
      final percentageIfMissAll = newTotal == 0 ? 0.0 : (attendedClasses / newTotal) * 100;

      int maxMissableTomorrow = 0;
      for (int m = tomorrowCount; m >= 0; m--) {
        final newAttended = attendedClasses + tomorrowCount - m;
        final pct = (newAttended / newTotal) * 100;
        if (pct >= _targetPercentage.toDouble()) {
          maxMissableTomorrow = m;
          break;
        }
      }

      final isDangerTomorrow = percentageIfAttendAll < _targetPercentage.toDouble();
      if (isDangerTomorrow) {
        hasDanger = true;
      }

      totalCanMissCount += maxMissableTomorrow;

      subjectPredictions.add({
        'name': name,
        'tomorrowCount': tomorrowCount,
        'maxMissableTomorrow': maxMissableTomorrow,
        'isDangerTomorrow': isDangerTomorrow,
        'percentageIfAttendAll': percentageIfAttendAll,
        'percentageIfMissAll': percentageIfMissAll,
        'currentPercentage': percentage,
      });
    }

    // If no tomorrow subject matches, then we have classes but they aren't matched with subjects
    if (subjectPredictions.isEmpty) {
      return const SizedBox.shrink();
    }

    // Overall verdict
    final String verdictTitle;
    final String verdictDesc;
    final Color verdictColor;
    final IconData verdictIcon;

    if (hasDanger) {
      verdictTitle = "Danger Zone!";
      verdictDesc = "You are below $_targetPercentage% in some of tomorrow's subjects. Even if you attend all tomorrow, you'll still be below $_targetPercentage%. Critical action required!";
      verdictColor = U.red;
      verdictIcon = Icons.report_problem_rounded;
    } else if (totalCanMissCount == totalTomorrowCount) {
      verdictTitle = "Safe to Skip Entire Day!";
      verdictDesc = "🎉 Incredible! You can safely miss all $totalTomorrowCount classes tomorrow without dropping below $_targetPercentage% in any subject!";
      verdictColor = U.green;
      verdictIcon = Icons.check_circle_rounded;
    } else if (totalCanMissCount > 0) {
      verdictTitle = "Safe to Miss Some Classes";
      verdictDesc = "You can safely miss up to $totalCanMissCount out of $totalTomorrowCount classes tomorrow. Check subject-wise details below.";
      verdictColor = U.peach;
      verdictIcon = Icons.info_outline_rounded;
    } else {
      verdictTitle = "Attendance Required Tomorrow";
      verdictDesc = "⚠️ You must attend all $totalTomorrowCount classes tomorrow to keep your attendance above $_targetPercentage% in all subjects.";
      verdictColor = U.primary;
      verdictIcon = Icons.event_busy_rounded;
    }

    final isDark = appThemeNotifier.value.isDark;

    return Container(
      margin: const EdgeInsets.only(top: 16),
      decoration: BoxDecoration(
        color: isDark ? U.surfaceContainerHigh : U.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: U.outlineVariant.withValues(alpha: 0.3),
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header of tomorrow section
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Row(
              children: [
                Icon(Icons.psychology_outlined, color: U.dim, size: 16),
                const SizedBox(width: 8),
                Text(
                  "TOMORROW'S PREDICTOR",
                  style: GoogleFonts.outfit(
                    color: U.dim,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const TimetableScreen()),
                    );
                    await _reloadTimetableOnly();
                  },
                  borderRadius: BorderRadius.circular(999),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    child: Text(
                      'Timetable',
                      style: GoogleFonts.inter(
                        color: U.primary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Verdict banner
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 20),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: verdictColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: verdictColor.withValues(alpha: 0.2)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(verdictIcon, color: verdictColor, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        verdictTitle,
                        style: GoogleFonts.outfit(
                          color: verdictColor,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        verdictDesc,
                        style: GoogleFonts.outfit(
                          color: verdictColor.withValues(alpha: 0.85),
                          fontSize: 12,
                          height: 1.45,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Subject breakdown header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              "SUBJECT-WISE FORECAST",
              style: GoogleFonts.outfit(
                color: U.sub,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
              ),
            ),
          ),

          const SizedBox(height: 8),

          // List of subject details
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            itemCount: subjectPredictions.length,
            separatorBuilder: (context, index) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final pred = subjectPredictions[index];
              final name = pred['name'] as String;
              final tCount = pred['tomorrowCount'] as int;
              final maxMissable = pred['maxMissableTomorrow'] as int;
              final isDanger = pred['isDangerTomorrow'] as bool;
              final pctAll = pred['percentageIfAttendAll'] as double;
              final pctMiss = pred['percentageIfMissAll'] as double;
              final currentPct = pred['currentPercentage'] as double;

              final Color badgeColor;
              final String badgeText;

              if (isDanger) {
                badgeColor = U.red;
                badgeText = "Critical Zone";
              } else if (maxMissable == tCount) {
                badgeColor = U.green;
                badgeText = "Safe to miss all $tCount";
              } else if (maxMissable > 0) {
                badgeColor = U.peach;
                badgeText = "Can miss $maxMissable of $tCount";
              } else {
                badgeColor = U.primary;
                badgeText = "Must attend all $tCount";
              }

              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: U.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: U.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            style: GoogleFonts.outfit(
                              color: U.text,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: badgeColor.withValues(alpha: 0.2)),
                          ),
                          child: Text(
                            badgeText,
                            style: GoogleFonts.outfit(
                              color: badgeColor,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "Current: ${currentPct.toStringAsFixed(1)}%",
                          style: GoogleFonts.outfit(color: U.sub, fontSize: 11),
                        ),
                        Text(
                          isDanger
                              ? "Attend all: ${pctAll.toStringAsFixed(1)}% (Danger)"
                              : maxMissable == tCount
                              ? "Miss all: ${pctMiss.toStringAsFixed(1)}% (Safe)"
                              : "Attend: ${pctAll.toStringAsFixed(1)}% | Miss: ${pctMiss.toStringAsFixed(1)}%",
                          style: GoogleFonts.outfit(
                            color: isDanger
                                ? U.red
                                : maxMissable == tCount
                                ? U.green
                                : U.sub,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTodayAttendanceInlineCard() {
    _ensureTodayAttendanceLoaded();

    return Container(
      decoration: BoxDecoration(
        color: U.surfaceContainer,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: U.outlineVariant.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: U.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.today_rounded, color: U.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "TODAY'S ATTENDANCE",
                      style: GoogleFonts.outfit(
                        color: U.dim,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatDisplayDate(DateTime.now()),
                      style: GoogleFonts.outfit(
                        color: U.sub,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.refresh_rounded, size: 18, color: U.sub),
                visualDensity: VisualDensity.compact,
                tooltip: 'Refresh today',
                onPressed: () {
                  setState(() {
                    _ensureTodayAttendanceLoaded(force: true);
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          FutureBuilder<Map<String, dynamic>>(
            future: _todayAttendanceFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const M3ExpressiveShapeLoader(
                          size: 20,
                          showContainer: false,
                        ),
                        const SizedBox(width: 12),
                        ValueListenableBuilder<AttendanceFetchStatus?>(
                          valueListenable: AttendanceService.liveStatusNotifier,
                          builder: (context, status, _) {
                            final text = (status != null && !status.isTerminal)
                                ? status.message
                                : 'Checking today\'s classes';
                            return Text(
                              text,
                              style: GoogleFonts.outfit(
                                color: U.sub,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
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
                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: U.red.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline_rounded, color: U.red, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Could not load today\'s attendance',
                          style: GoogleFonts.outfit(
                            color: U.red,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _ensureTodayAttendanceLoaded(force: true);
                          });
                        },
                        child: Text(
                          'Retry',
                          style: GoogleFonts.outfit(
                            color: U.primary,
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }

              final todayData = snapshot.data ?? const <String, dynamic>{};
              final totalClasses = (todayData['totalClasses'] as num?)?.toInt() ?? 0;
              final totalAttended = (todayData['totalAttended'] as num?)?.toInt() ?? 0;
              final overall = (todayData['overallPercentage'] as num?)?.toDouble() ?? 0;
              final subjects = (todayData['subjects'] as List<dynamic>? ?? const [])
                  .cast<Map<String, dynamic>>();
              final activeSubjects = subjects.where((s) {
                final held = (s['totalClasses'] as num?)?.toInt() ?? (s['held'] as num?)?.toInt() ?? 0;
                return held > 0;
              }).toList();

              if (totalClasses == 0 || activeSubjects.isEmpty) {
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: U.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: U.outlineVariant.withValues(alpha: 0.25),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.event_available_rounded, color: U.green, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'No periods marked today or records unavailable',
                          style: GoogleFonts.outfit(
                            color: U.sub,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }

              final pctColor = _percentageColor(overall);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: U.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check_circle_rounded, size: 14, color: U.primary),
                            const SizedBox(width: 6),
                            Text(
                              '$totalAttended of $totalClasses attended',
                              style: GoogleFonts.outfit(
                                color: U.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: pctColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '${overall.toStringAsFixed(1)}%',
                          style: GoogleFonts.outfit(
                            color: pctColor,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: activeSubjects.map((sub) {
                      final name = (sub['name'] ?? sub['subject'] ?? 'Subject').toString();
                      final held = (sub['totalClasses'] as num?)?.toInt() ?? (sub['held'] as num?)?.toInt() ?? 0;
                      final att = (sub['attendedClasses'] as num?)?.toInt() ?? (sub['attended'] as num?)?.toInt() ?? 0;
                      final isPresent = att > 0;
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: U.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isPresent
                                ? U.green.withValues(alpha: 0.3)
                                : U.red.withValues(alpha: 0.3),
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isPresent ? Icons.check_circle_outline_rounded : Icons.highlight_off_rounded,
                              size: 14,
                              color: isPresent ? U.green : U.red,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              name,
                              style: GoogleFonts.outfit(
                                color: U.text,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '($att/$held)',
                              style: GoogleFonts.outfit(
                                color: U.sub,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: InkWell(
                      onTap: _showTodaySheet,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Full details',
                              style: GoogleFonts.outfit(
                                color: U.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(Icons.arrow_forward_ios_rounded, size: 10, color: U.primary),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildInsightsTab() {
    final data = _attendanceData ?? const <String, dynamic>{};
    final overall = (data['overallPercentage'] as num?)?.toDouble() ?? 0;
    final totalClasses = (data['totalClasses'] as num?)?.toInt() ?? 0;
    final totalAttended = (data['totalAttended'] as num?)?.toInt() ?? 0;
    final studentName = (data['studentName'] as String? ?? '').trim();
    final color = _percentageColor(overall);
    final statusLabel = _headlineFor(overall);

    return ListView(
      padding: EdgeInsets.fromLTRB(20, 12, 20, _isClassicUi ? 104 : 32),
      children: [
        // ── 0. Today's Attendance (Directly at top for ACET) ──
        if (_selectedCollege == 'acet' || _selectedCollege == 'aec') ...[
          _buildTodayAttendanceInlineCard(),
          const SizedBox(height: 16),
        ],

        // ── 1. Attendance Progress (Only for AUS where attendance is estimated) ──
        if (_selectedCollege == 'aus') ...[
          _buildAttendanceTrendCard(data),
          const SizedBox(height: 16),
        ],

        // ── 2. Tomorrow's Predictor (Positioned right after Attendance Progress) ──
        _buildTomorrowPredictor(),

        const SizedBox(height: 16),

        // ── 3. Merged Overall Attendance Hero Card (Includes Held / Attended / Missed metrics) ──
        _buildOverallHeroCard(
          overall: overall,
          totalClasses: totalClasses,
          totalAttended: totalAttended,
          studentName: studentName,
          color: color,
          statusLabel: statusLabel,
        ),

        const SizedBox(height: 18),

        // ── 3.5 Today's Timed Attendance Bubble Storage ──
        _buildTodayAttendanceBubblesWidget(),

        const SizedBox(height: 24),

        // ── 4. Insight Tip Banner ──
        _buildInsightTipBanner(overall: overall, attended: totalAttended, held: totalClasses),

        // ── 5. Academic Insights (AUS & ACET Portal) ──
        if (_selectedCollege == 'aus' || _selectedCollege == 'acet' || _selectedCollege == 'aec') ...[
          const SizedBox(height: 24),
          _buildAcademicInsightsSection(data),
        ],
      ],
    );
  }

  Widget _buildOverallHeroCard({
    required double overall,
    required int totalClasses,
    required int totalAttended,
    required String studentName,
    required Color color,
    required String statusLabel,
  }) {
    final missedClasses = (totalClasses - totalAttended).clamp(0, 9999);
    final cs = Theme.of(context).colorScheme;
    final isDark = appThemeNotifier.value.isDark;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _isClassicUi
            ? (isDark ? U.surfaceContainerHigh : U.surfaceContainer)
            : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
        border: _isClassicUi
            ? Border.all(
                color: color.withValues(alpha: 0.25),
                width: 0.8,
              )
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'OVERALL ATTENDANCE',
                style: GoogleFonts.outfit(
                  color: U.dim,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  statusLabel,
                  style: GoogleFonts.outfit(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${overall.toStringAsFixed(1)}%',
                style: GoogleFonts.outfit(
                  color: U.text,
                  fontSize: 42,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.0,
                  height: 1.0,
                ),
              ),
              if (studentName.isNotEmpty) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    studentName,
                    style: GoogleFonts.outfit(
                      color: U.sub,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              minHeight: 6,
              backgroundColor: U.border.withValues(alpha: 0.2),
              valueColor: AlwaysStoppedAnimation<Color>(color),
              value: (overall / 100).clamp(0.0, 1.0),
            ),
          ),
          const SizedBox(height: 18),
          Divider(height: 1, thickness: 0.4, color: U.border.withValues(alpha: 0.3)),
          const SizedBox(height: 14),

          // Flat stat row without nested card
          Row(
            children: [
              Expanded(
                child: _buildMergedStatCol(
                  label: 'Classes Held',
                  value: '$totalClasses',
                  icon: Icons.event_note_rounded,
                  color: U.primary,
                ),
              ),
              Container(width: 1, height: 24, color: U.border.withValues(alpha: 0.3)),
              Expanded(
                child: _buildMergedStatCol(
                  label: 'Attended',
                  value: '$totalAttended',
                  icon: Icons.check_circle_outline_rounded,
                  color: color,
                ),
              ),
              Container(width: 1, height: 24, color: U.border.withValues(alpha: 0.3)),
              Expanded(
                child: _buildMergedStatCol(
                  label: 'Missed',
                  value: '$missedClasses',
                  icon: Icons.cancel_outlined,
                  color: U.red,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMergedStatCol({
    required String label,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 5),
            Text(
              value,
              style: GoogleFonts.outfit(
                color: U.text,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: GoogleFonts.outfit(
            color: U.sub,
            fontSize: 10.5,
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
    final isDark = appThemeNotifier.value.isDark;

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
        message: 'Today checkpoint saved',
        tone: UtopiaSnackBarTone.success,
      );
    }

    return FutureBuilder<List<DailyAttendancePoint>>(
      future: _todayPointsFuture,
      builder: (context, snapshot) {
        final points = snapshot.data ?? const <DailyAttendancePoint>[];
        final cardBg = _isClassicUi
            ? (isDark ? U.surfaceContainerHigh : U.surfaceContainer)
            : cs.surfaceContainer;
        final cardBorder = _isClassicUi
            ? Border.all(
                color: U.outlineVariant.withValues(alpha: 0.3),
                width: 0.8,
              )
            : null;
        final accent = _isClassicUi ? U.primary : cs.primary;
        final textPrimary = _isClassicUi ? U.text : cs.onSurface;
        final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;

        TextStyle headerStyle() => _isClassicUi
            ? GoogleFonts.outfit(
                color: U.dim,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              )
            : GoogleFonts.inter(
                color: cs.onSurfaceVariant,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Section Header ──
            Row(
              children: [
                Icon(Icons.timeline_rounded, color: accent, size: 17),
                const SizedBox(width: 8),
                Text(
                  _isClassicUi
                      ? "TODAY'S CHECKPOINTS"
                      : "Today's Checkpoints",
                  style: headerStyle(),
                ),
                if (points.isNotEmpty) ...[
                  const SizedBox(width: 7),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${points.length}',
                      style: GoogleFonts.inter(
                        color: accent,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                if (_attendanceData != null)
                  Material(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: saveCheckpointNow,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.bookmark_add_outlined,
                              size: 13.5,
                              color: accent,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Save now',
                              style: GoogleFonts.inter(
                                color: accent,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),

            if (points.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(20),
                  border: cardBorder,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.schedule_rounded,
                        color: accent,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Track today\'s class updates',
                            style: GoogleFonts.inter(
                              color: textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Each sync today captures new classes marked, % impact, and which subjects changed.',
                            style: GoogleFonts.inter(
                              color: textSub,
                              fontSize: 12,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            else
              _buildTodayCheckpointsCard(
                context: context,
                roll: roll,
                points: points,
                cardBg: cardBg,
                cardBorder: cardBorder,
                accent: accent,
                textPrimary: textPrimary,
                textSub: textSub,
              ),
          ],
        );
      },
    );
  }

  Widget _buildTodayCheckpointsCard({
    required BuildContext context,
    required String roll,
    required List<DailyAttendancePoint> points,
    required Color cardBg,
    required BoxBorder? cardBorder,
    required Color accent,
    required Color textPrimary,
    required Color textSub,
  }) {
    final cs = Theme.of(context).colorScheme;
    final baseline = points.first;
    final latest = points.last;
    final netHeld = latest.totalClasses - baseline.totalClasses;
    final netAttended = latest.totalAttended - baseline.totalAttended;
    final netMissed = math.max(0, netHeld - netAttended);
    final netPctDelta = latest.overallPercentage - baseline.overallPercentage;
    final todaySubjectDiffs = points.length >= 2
        ? AttendanceHistoryService.diffCheckpointSubjects(latest, baseline)
        : const <SubjectDelta>[];

    final Color netColor;
    if (netHeld > 0) {
      if (netMissed == 0) {
        netColor = U.green;
      } else if (netAttended == 0) {
        netColor = U.red;
      } else {
        netColor = const Color(0xFFF59E0B);
      }
    } else if (netPctDelta > 0.05) {
      netColor = U.green;
    } else if (netPctDelta < -0.05) {
      netColor = U.red;
    } else {
      netColor = accent;
    }

    final String summaryHeadline;
    final String summarySub;
    if (netHeld > 0) {
      if (netMissed == 0) {
        summaryHeadline =
            '$netAttended class${netAttended == 1 ? '' : 'es'} attended today';
      } else if (netAttended == 0) {
        summaryHeadline =
            '$netMissed class${netMissed == 1 ? '' : 'es'} missed today';
      } else {
        summaryHeadline = '$netAttended attended, $netMissed missed today';
      }
      summarySub = '${baseline.timeFormatted} to ${latest.timeFormatted}';
    } else if (netHeld < 0) {
      summaryHeadline = 'Attendance corrected ($netHeld held)';
      summarySub = '${baseline.timeFormatted} to ${latest.timeFormatted}';
    } else if (points.length == 1) {
      summaryHeadline = 'Baseline saved at ${baseline.timeFormatted}';
      summarySub =
          '${baseline.totalAttended}/${baseline.totalClasses} classes • Updates today show class diffs';
    } else {
      summaryHeadline = 'No new classes since ${baseline.timeFormatted}';
      summarySub = 'Last checked at ${latest.timeFormatted}';
    }

    final hasPctDelta = points.length >= 2 && netPctDelta.abs() >= 0.05;
    final deltaLabel =
        '${netPctDelta >= 0 ? '+' : ''}${netPctDelta.toStringAsFixed(1)}%';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        border: cardBorder,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Today's Net Impact Summary ──
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: netColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  netHeld > 0
                      ? (netMissed == 0
                          ? Icons.check_circle_rounded
                          : (netAttended == 0
                              ? Icons.cancel_rounded
                              : Icons.swap_vert_rounded))
                      : Icons.flag_outlined,
                  color: netColor,
                  size: 19,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summaryHeadline,
                      style: GoogleFonts.inter(
                        color: textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      summarySub,
                      style: GoogleFonts.inter(
                        color: textSub,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasPctDelta)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: netColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    deltaLabel,
                    style: GoogleFonts.inter(
                      color: netColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),

          // ── Subjects Changed Today Strip ──
          if (todaySubjectDiffs.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: todaySubjectDiffs.map((diff) {
                final missed = math.max(0, diff.heldDelta - diff.attendedDelta);
                final Color chipColor;
                final String badge;
                if (diff.heldDelta > 0) {
                  if (missed == 0) {
                    chipColor = U.green;
                    badge = '+${diff.attendedDelta}/${diff.heldDelta}';
                  } else if (diff.attendedDelta == 0) {
                    chipColor = U.red;
                    badge = '0/${diff.heldDelta}';
                  } else {
                    chipColor = const Color(0xFFF59E0B);
                    badge = '+${diff.attendedDelta}/${diff.heldDelta}';
                  }
                } else {
                  chipColor = diff.deltaPercentage >= 0 ? U.green : U.red;
                  badge =
                      '${diff.deltaPercentage >= 0 ? '+' : ''}${diff.deltaPercentage.toStringAsFixed(1)}%';
                }

                return InkWell(
                  onTap: () => _showDailyPointDetailModal(
                    context,
                    roll: roll,
                    point: latest,
                    previousPoint: points.length >= 2
                        ? points[points.length - 2]
                        : null,
                    index: points.length - 1,
                    totalCount: points.length,
                  ),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: chipColor.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: chipColor.withValues(alpha: 0.25),
                        width: 0.7,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 165),
                          child: Text(
                            diff.subjectName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              color: textPrimary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          badge,
                          style: GoogleFonts.inter(
                            color: chipColor,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],

          const SizedBox(height: 14),
          Divider(
            height: 1,
            thickness: 0.6,
            color: (_isClassicUi ? U.outlineVariant : cs.outlineVariant)
                .withValues(alpha: 0.25),
          ),
          const SizedBox(height: 14),

          // ── Horizontal Interactive Checkpoint Timeline ──
          SizedBox(
            height: 82,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: points.length,
              itemBuilder: (context, index) {
                final point = points[index];
                final prevPoint = index > 0 ? points[index - 1] : null;
                final isFirst = index == 0;
                final isLast = index == points.length - 1;
                final hasClassDiff = point.deltaHeld != 0;
                final missed =
                    math.max(0, point.deltaHeld - point.deltaAttended);

                final Color nodeColor;
                if (point.deltaHeld > 0) {
                  if (missed == 0) {
                    nodeColor = U.green;
                  } else if (point.deltaAttended == 0) {
                    nodeColor = U.red;
                  } else {
                    nodeColor = const Color(0xFFF59E0B);
                  }
                } else if (point.deltaOverall > 0.05) {
                  nodeColor = U.green;
                } else if (point.deltaOverall < -0.05) {
                  nodeColor = U.red;
                } else {
                  nodeColor = accent;
                }

                final String tag = isFirst
                    ? 'Baseline'
                    : (isLast ? 'Latest' : '#${index + 1}');

                final String eventLine;
                if (isFirst) {
                  eventLine = '${point.totalAttended}/${point.totalClasses}';
                } else if (hasClassDiff) {
                  final pctTxt =
                      '${point.deltaOverall >= 0 ? '+' : ''}${point.deltaOverall.toStringAsFixed(1)}%';
                  eventLine =
                      '+${point.deltaAttended}/${point.deltaHeld} • $pctTxt';
                } else if (point.deltaOverall.abs() >= 0.05) {
                  eventLine =
                      '${point.deltaOverall >= 0 ? '+' : ''}${point.deltaOverall.toStringAsFixed(1)}%';
                } else {
                  eventLine = 'Synced';
                }

                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Material(
                      color: isLast
                          ? nodeColor.withValues(alpha: 0.11)
                          : cs.surfaceContainerHighest.withValues(alpha: 0.45),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: isLast
                              ? nodeColor.withValues(alpha: 0.45)
                              : (_isClassicUi
                                      ? U.outlineVariant
                                      : cs.outlineVariant)
                                  .withValues(alpha: 0.3),
                          width: isLast ? 1.1 : 0.7,
                        ),
                      ),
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
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 112),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: nodeColor,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    tag,
                                    style: GoogleFonts.inter(
                                      color: nodeColor,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    point.timeFormatted,
                                    style: GoogleFonts.inter(
                                      color: textSub,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                '${point.overallPercentage.toStringAsFixed(1)}%',
                                style: GoogleFonts.inter(
                                  color: textPrimary,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                  height: 1.05,
                                ),
                              ),
                              Text(
                                eventLine,
                                style: GoogleFonts.inter(
                                  color: hasClassDiff ? nodeColor : textSub,
                                  fontSize: 10.5,
                                  fontWeight: hasClassDiff
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (!isLast)
                      Container(
                        width: 14,
                        height: 2,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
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
                                point.timeFormatted,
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
                                ? 'Compared against ${previousPoint.timeFormatted}'
                                : 'First checkpoint recorded on ${point.dateKey}',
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
                        for (int i = 0; i < point.subjects.length; i++) ...[
                          () {
                            final sub = point.subjects[i];
                            final sName =
                                (sub['subject'] ?? 'Subject').toString();
                            final sPct =
                                (sub['percentage'] as num?)?.toDouble() ?? 0.0;
                            final sHeld =
                                (sub['totalClasses'] as num?)?.toInt() ?? 0;
                            final sAtt =
                                (sub['attendedClasses'] as num?)?.toInt() ?? 0;
                            final pctColor = _percentageColor(sPct);
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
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
                                          '$sAtt / $sHeld classes attended',
                                          style: GoogleFonts.inter(
                                            color: textSub,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    '${sPct.toStringAsFixed(1)}%',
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
                          if (i < point.subjects.length - 1)
                            Divider(
                              height: 1,
                              thickness: 0.4,
                              color: cs.outlineVariant.withValues(alpha: 0.25),
                            ),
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
        statusColor = U.green;
        statusLabel = 'Present (+${diff.attendedDelta}/${diff.heldDelta})';
      } else if (diff.attendedDelta == 0) {
        statusColor = U.red;
        statusLabel = 'Absent (0/${diff.heldDelta})';
      } else {
        statusColor = const Color(0xFFF59E0B);
        statusLabel = '+${diff.attendedDelta}/${diff.heldDelta} attended';
      }
    } else {
      statusColor = diff.deltaPercentage >= 0 ? U.green : U.red;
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

  Widget _buildAttendanceTrendCard(Map<String, dynamic> data) {
    final roll = _savedCredentials?['rollNumber'] ?? '';
    if (roll.isEmpty) return const SizedBox.shrink();

    _ensureComparisonLoaded(roll, data);

    return FutureBuilder<AttendanceComparison>(
      future: _comparisonFuture,
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const SizedBox.shrink();
        final comp = snapshot.data!;
        final cs = Theme.of(context).colorScheme;
        final isDark = appThemeNotifier.value.isDark;

        final accent = _isClassicUi ? U.primary : cs.primary;
        final textPrimary = _isClassicUi ? U.text : cs.onSurface;
        final textSub = _isClassicUi ? U.sub : cs.onSurfaceVariant;
        final dividerColor = _isClassicUi
            ? U.outlineVariant.withValues(alpha: 0.25)
            : cs.outlineVariant.withValues(alpha: 0.35);
        final cardBg = _isClassicUi
            ? (isDark ? U.surfaceContainerHigh : U.surfaceContainer)
            : cs.surfaceContainer;
        final cardBorder = _isClassicUi
            ? Border.all(
                color: U.outlineVariant.withValues(alpha: 0.3),
                width: 0.8,
              )
            : null;

        final bool hasDelta = comp.hasPrevious && comp.overallDelta.abs() > 0.005;
        final Color badgeColor;
        final IconData trendIcon;
        final String deltaText;

        if (!comp.hasPrevious) {
          badgeColor = accent;
          trendIcon = Icons.flag_outlined;
          deltaText = 'Baseline';
        } else if (comp.overallDelta > 0.005) {
          badgeColor = U.green;
          trendIcon = Icons.trending_up_rounded;
          deltaText = '+${comp.overallDelta.toStringAsFixed(1)}%';
        } else if (comp.overallDelta < -0.005) {
          badgeColor = U.red;
          trendIcon = Icons.trending_down_rounded;
          deltaText = '${comp.overallDelta.toStringAsFixed(1)}%';
        } else {
          badgeColor = textSub;
          trendIcon = Icons.trending_flat_rounded;
          deltaText = '0.0%';
        }

        final prevDateLabel = comp.hasPrevious && comp.previousTimestamp != null
            ? _formatShortTime(comp.previousTimestamp)
            : null;

        final changedSubjects = comp.subjectDeltas
            .where((sub) => sub.hasChanged)
            .toList();
        final unchangedCount =
            comp.subjectDeltas.length - changedSubjects.length;
        final visibleSubjects = _showAllTrendSubjects
            ? comp.subjectDeltas
            : changedSubjects;

        String classDeltaText(int delta) {
          if (delta == 0) return 'No change';
          final sign = delta > 0 ? '+' : '';
          final abs = delta.abs();
          return '$sign$delta ${abs == 1 ? 'class' : 'classes'}';
        }

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(20),
            border: cardBorder,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: (hasDelta ? badgeColor : accent)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      trendIcon,
                      color: hasDelta ? badgeColor : accent,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isClassicUi
                              ? 'ATTENDANCE TREND'
                              : 'Attendance Trend',
                          style: _isClassicUi
                              ? GoogleFonts.outfit(
                                  color: U.dim,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.1,
                                )
                              : GoogleFonts.inter(
                                  color: textPrimary,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.25,
                                ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          prevDateLabel != null
                              ? 'vs $prevDateLabel'
                              : 'Baseline recorded',
                          style: GoogleFonts.inter(
                            color: textSub,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(trendIcon, color: badgeColor, size: 13),
                        const SizedBox(width: 4),
                        Text(
                          deltaText,
                          style: GoogleFonts.inter(
                            color: badgeColor,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (comp.hasPrevious) ...[
                const SizedBox(height: 14),
                Divider(height: 1, thickness: 0.6, color: dividerColor),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _buildTrendStatCol(
                        label: 'Overall',
                        value: '${comp.currentOverall.toStringAsFixed(1)}%',
                        deltaText: comp.overallDelta.abs() <= 0.005
                            ? 'No change'
                            : '${comp.overallDelta > 0 ? '+' : ''}${comp.overallDelta.toStringAsFixed(1)}%',
                        deltaColor: comp.overallDelta.abs() <= 0.005
                            ? textSub
                            : (comp.overallDelta > 0 ? U.green : U.red),
                        textPrimary: textPrimary,
                        textSub: textSub,
                      ),
                    ),
                    Container(width: 1, height: 32, color: dividerColor),
                    Expanded(
                      child: _buildTrendStatCol(
                        label: 'Held',
                        value: '${comp.currentHeld}',
                        deltaText: classDeltaText(comp.heldDelta),
                        deltaColor:
                            comp.heldDelta == 0 ? textSub : textPrimary,
                        textPrimary: textPrimary,
                        textSub: textSub,
                      ),
                    ),
                    Container(width: 1, height: 32, color: dividerColor),
                    Expanded(
                      child: _buildTrendStatCol(
                        label: 'Attended',
                        value: '${comp.currentAttended}',
                        deltaText: classDeltaText(comp.attendedDelta),
                        deltaColor: comp.attendedDelta == 0
                            ? textSub
                            : (comp.attendedDelta > 0 ? U.green : U.red),
                        textPrimary: textPrimary,
                        textSub: textSub,
                      ),
                    ),
                  ],
                ),
                if (comp.subjectDeltas.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Divider(height: 1, thickness: 0.6, color: dividerColor),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(
                        changedSubjects.isNotEmpty
                            ? (_showAllTrendSubjects
                                ? 'All subjects (${comp.subjectDeltas.length})'
                                : 'Changed (${changedSubjects.length})')
                            : 'No subject changes',
                        style: GoogleFonts.inter(
                          color: textSub,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      if (unchangedCount > 0)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _showAllTrendSubjects = !_showAllTrendSubjects;
                            });
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            child: Text(
                              _showAllTrendSubjects
                                  ? (changedSubjects.isEmpty
                                      ? 'Collapse'
                                      : 'Changed only')
                                  : 'Show all ${comp.subjectDeltas.length}',
                              style: GoogleFonts.inter(
                                color: accent,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (visibleSubjects.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    for (var i = 0; i < visibleSubjects.length; i++) ...[
                      _buildMinimalSubjectDeltaRow(
                        visibleSubjects[i],
                        textPrimary: textPrimary,
                        textSub: textSub,
                      ),
                      if (i < visibleSubjects.length - 1)
                        Divider(height: 1, thickness: 0.5, color: dividerColor),
                    ],
                  ],
                ],
              ] else ...[
                const SizedBox(height: 10),
                Text(
                  '${(data['subjects'] as List?)?.length ?? 0} subjects tracked. Future syncs compare against this snapshot.',
                  style: GoogleFonts.inter(
                    color: textSub,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          ),
        );
      },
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

  Widget _buildTrendStatCol({
    required String label,
    required String value,
    required String deltaText,
    required Color deltaColor,
    required Color textPrimary,
    required Color textSub,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            color: textSub,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: GoogleFonts.inter(
            color: textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        Text(
          deltaText,
          style: GoogleFonts.inter(
            color: deltaColor,
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  Widget _buildMinimalSubjectDeltaRow(
    SubjectDelta sub, {
    required Color textPrimary,
    required Color textSub,
  }) {
    final delta = sub.deltaPercentage;
    final isPositive = delta > 0.005;
    final isNegative = delta < -0.005;

    final color = isPositive
        ? U.green
        : isNegative
            ? U.red
            : textSub;

    final String badgeLabel;
    if (isPositive) {
      badgeLabel = '+${delta.toStringAsFixed(1)}%';
    } else if (isNegative) {
      badgeLabel = '${delta.toStringAsFixed(1)}%';
    } else {
      badgeLabel = '0.0%';
    }

    final classDiff = (sub.attendedDelta != 0 || sub.heldDelta != 0)
        ? ' • ${sub.attendedDelta >= 0 ? '+' : ''}${sub.attendedDelta}/${sub.heldDelta >= 0 ? '+' : ''}${sub.heldDelta}'
        : '';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sub.subjectName,
                  style: GoogleFonts.inter(
                    color: textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${sub.currentAttended}/${sub.currentHeld} • ${sub.currentPercentage.toStringAsFixed(1)}%$classDiff',
                  style: GoogleFonts.inter(
                    color: textSub,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              badgeLabel,
              style: GoogleFonts.inter(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInsightStatCard({
    required String label,
    required String value,
    required IconData icon,
    required Color color,
    bool wide = false,
  }) {
    return Container(
      width: wide ? double.infinity : null,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: U.card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: U.border.withValues(alpha: 0.8),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: appThemeNotifier.value.isDark ? 0.2 : 0.03),
            blurRadius: 16,
            offset: const Offset(0, 8),
            spreadRadius: -2,
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: GoogleFonts.outfit(
                    color: U.text,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    height: 1,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: GoogleFonts.outfit(
                    color: U.sub,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInsightTipBanner({
    required double overall,
    required int attended,
    required int held,
  }) {
    final double target = _attendanceTarget;
    final int missable = (held <= 0 || attended <= 0)
        ? 0
        : ((attended / target) - held).floor().clamp(0, 9999);
    final int needed = held <= 0
        ? 0
        : (((target * held) - attended) / (1 - target)).ceil().clamp(0, 9999);

    final String message;
    final Color tint;
    final IconData icon;

    if (held <= 0 || overall <= 0) {
      message = 'Attendance records unavailable.';
      tint = U.primary;
      icon = Icons.info_outline_rounded;
    } else if (overall >= _targetPercentage) {
      message = missable == 0
          ? 'You are exactly at the $_targetPercentage% threshold. Attend all upcoming classes to stay safe.'
          : 'You can miss up to $missable more class${missable == 1 ? '' : 'es'} and still stay above $_targetPercentage%.';
      tint = U.green;
      icon = Icons.verified_outlined;
    } else {
      message = needed == 0
          ? 'Your attendance needs attention. Attend classes regularly to improve.'
          : 'Attend $needed consecutive class${needed == 1 ? '' : 'es'} to reach the $_targetPercentage% target.';
      tint = overall >= (_targetPercentage - 10) ? U.peach : U.red;
      icon = Icons.info_outline_rounded;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: tint.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: tint, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.outfit(
                color: tint,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubjectCard(Map<String, dynamic> subject) {
    final name = (subject['subject'] ?? 'Subject').toString();
    final totalClasses = (subject['totalClasses'] as num?)?.toInt() ?? 0;
    final attendedClasses = (subject['attendedClasses'] as num?)?.toInt() ?? 0;
    final percentage = (subject['percentage'] as num?)?.toDouble() ?? 0;
    final color = _percentageColor(percentage);
    final classesNeeded = _classesNeededToRecover(
      attendedClasses,
      totalClasses,
    );
    final missableClasses = _missableClasses(attendedClasses, totalClasses);
    final bufferLine = percentage >= _targetPercentage
        ? missableClasses == 0
              ? 'At the $_targetPercentage% line'
              : 'Can miss $missableClasses more class${missableClasses == 1 ? '' : 'es'}'
        : classesNeeded == 0
        ? 'Needs attention'
        : 'Attend $classesNeeded more class${classesNeeded == 1 ? '' : 'es'} to reach $_targetPercentage%';

    final cs = Theme.of(context).colorScheme;
    if (_isClassicUi) {
      return Container(
        decoration: BoxDecoration(
          color: U.surfaceContainer,
          borderRadius: M3Shapes.cardRadius,
          border: Border.all(
            color: U.outlineVariant.withValues(alpha: 0.35),
            width: 0.8,
          ),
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
                      color: color.withValues(alpha: 0.14),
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
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    child: Text(
                      '${percentage.toStringAsFixed(1)}%',
                      style: GoogleFonts.robotoFlex(
                        color: color,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: U.surfaceContainerLowest,
                  borderRadius: M3Shapes.fullRadius,
                ),
                child: ClipRRect(
                  borderRadius: M3Shapes.fullRadius,
                  child: LinearProgressIndicator(
                    minHeight: 6,
                    backgroundColor: Colors.transparent,
                    valueColor: AlwaysStoppedAnimation<Color>(color),
                    value: totalClasses == 0
                        ? 0
                        : (percentage / 100).clamp(0.0, 1.0),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    percentage >= _targetPercentage
                        ? Icons.check_circle_outline_rounded
                        : Icons.info_outline_rounded,
                    size: 14,
                    color: percentage >= _targetPercentage ? U.sub : color,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      bufferLine,
                      style: GoogleFonts.robotoFlex(
                        color: percentage >= _targetPercentage ? U.sub : color,
                        fontSize: 12,
                        fontWeight: percentage >= _targetPercentage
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
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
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
                    color: color.withValues(alpha: 0.14),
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
                Text(
                  '${percentage.toStringAsFixed(1)}%',
                  style: GoogleFonts.inter(
                    color: color,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                minHeight: 5,
                backgroundColor: cs.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(color),
                value: totalClasses == 0
                    ? 0
                    : (percentage / 100).clamp(0.0, 1.0),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              bufferLine,
              style: GoogleFonts.inter(
                color: percentage >= _targetPercentage
                    ? cs.onSurfaceVariant
                    : color,
                fontSize: 12,
                fontWeight: percentage >= _targetPercentage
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
                Icons.cloud_off_rounded,
                size: 32,
                color: cs.error,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Portal unreachable',
              style: GoogleFonts.outfit(
                color: U.text,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              _errorMessage ??
                  'College portal server timed out or is unreachable.',
              style: GoogleFonts.outfit(
                color: U.sub,
                fontSize: 13.5,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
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
        ),
      ),
      ),
    );
  }
}

class _GradientHero extends StatelessWidget {
  const _GradientHero({
    required this.icon,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    this.accent,
    this.subtitleColor,
    this.detail,
    this.isClassicUi = false,
  });

  final IconData icon;
  final String eyebrow;
  final String title;
  final String subtitle;
  final Color? accent;
  final Color? subtitleColor;
  final String? detail;
  final bool isClassicUi;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accentColor = accent ?? (isClassicUi ? U.primary : cs.primary);

    if (isClassicUi) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: LinearGradient(
            colors: [U.card, accentColor.withValues(alpha: 0.18)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          border: Border.all(
            color: U.border.withValues(alpha: 0.8),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: appThemeNotifier.value.isDark ? 0.2 : 0.03,
              ),
              blurRadius: 16,
              offset: const Offset(0, 8),
              spreadRadius: -2,
            ),
          ],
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
                    color: accentColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Icon(icon, color: accentColor, size: 24),
                ),
                const Spacer(),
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
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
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
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: U.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: U.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.14),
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
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: U.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: U.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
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
    _future = fetchFuture.whenComplete(() {
      _isLoading = false;
    });
  }

  Color _percentageColor(double value) {
    if (_isColoredMode) {
      if (value < 65) {
        return const Color(0xFFEF4444); // Red (<65%)
      }
      if (value <= 75) {
        return const Color(0xFFF59E0B); // Yellow (65-75%)
      }
      return const Color(0xFF10B981); // Green (>75%)
    }
    // Coloured Mode OFF: Return default theme primary accent
    return U.primary;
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
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _TodayStatusCard(
                              icon: Icons.cloud_off_rounded,
                              title: 'Could not load attendance',
                              subtitle: _friendlyErrorMessage(
                                snapshot.error ?? 'Something went wrong',
                              ),
                              tint: U.red,
                            ),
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
                      final activeSubjects = subjects.where((subject) {
                        final held =
                            (subject['totalClasses'] as num?)?.toInt() ?? 0;
                        return held > 0;
                      }).toList();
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
                                  name: subject['subject'].toString(),
                                  totalClasses:
                                      (subject['totalClasses'] as num?)
                                          ?.toInt() ??
                                      0,
                                  attendedClasses:
                                      (subject['attendedClasses'] as num?)
                                          ?.toInt() ??
                                      0,
                                  percentage:
                                      (subject['percentage'] as num?)
                                          ?.toDouble() ??
                                      0,
                                  icon: _subjectIcon(
                                    subject['subject'].toString(),
                                  ),
                                  googleIconId: _cachedTimetable
                                      ?.googleIconIdForAttendanceSubject(
                                    subject['subject'].toString(),
                                  ),
                                  color: _percentageColor(
                                    (subject['percentage'] as num?)
                                            ?.toDouble() ??
                                        0,
                                  ),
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
                title: 'Minimal',
                subtitle: 'Clean, flat M3 layout',
                icon: Icons.view_agenda_outlined,
                isSelected: selectedStyle == AttendanceUiStyle.minimal,
                onTap: () => onSelect(AttendanceUiStyle.minimal),
              ),
              const SizedBox(height: 10),
              _UiStyleOptionTile(
                title: 'Classic',
                subtitle: 'Gradient cards & glass nav',
                icon: Icons.layers_outlined,
                isSelected: selectedStyle == AttendanceUiStyle.classic,
                onTap: () => onSelect(AttendanceUiStyle.classic),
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

