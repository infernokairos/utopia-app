import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../models/university_model.dart';
import '../providers/delve_controller.dart';
import '../services/appearance_prefs.dart';
import '../services/attendance_cache_service.dart';
import '../services/attendance_card_tip_service.dart';
import '../services/attendance_history_service.dart';
import '../services/cache_service.dart';
import '../services/focus_supabase_service.dart';
import '../services/notification_service.dart';
import '../services/secure_storage_service.dart';
import '../services/uni_chat_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/attendance_card_tip_indicator.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/do_you_know_box.dart';
import '../widgets/dynamic_home_greeting.dart';
import '../widgets/home_attendance_cards.dart';
import '../widgets/home_explore_card.dart';
import '../widgets/utopia_snackbar.dart';
import 'appearance_screen.dart';
import 'attendance_screen.dart';
import 'delve/delve_shell.dart';
import 'event_notifications_screen.dart';
import 'saved_files_screen.dart';
import 'timetable_screen.dart';
import 'uni_chat_screen.dart';
import 'university_selection_screen.dart';

/// Minimal Interceptor-inspired Home screen for UTOPIA.
class FocusScreen extends StatefulWidget {
  const FocusScreen({super.key});

  /// Exact render key for the home `utopia.` header used during post-login title merge.
  static final GlobalKey titleKey = GlobalKey(debugLabel: 'focus_utopia_title');

  /// Hides the home `utopia.` header in-place while [PostLoginHandoff] glides onto it.
  static final ValueNotifier<bool> hideTitleForHandoff = ValueNotifier<bool>(
    false,
  );

  @override
  State<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends State<FocusScreen>
    with TickerProviderStateMixin {
  final GlobalKey _homeStackKey = GlobalKey();
  static const String _recentGreetingsPrefKey = 'home_recent_greeting_ids';
  HomeGreetingData? _greetingData;
  String _greetingName = '';
  List<String> _recentGreetingIds = const <String>[];
  double? _attendancePct;
  bool _isAttendanceConnected = false;
  DateTime? _lastAttendanceFetched;
  int _totalAttended = 0;
  int _totalClasses = 0;
  double _attendanceTarget = 0.75;
  List<HomeSubjectSummary> _subjectSummaries = const [];
  bool _hasPreviousDelta = false;
  double _overallDelta = 0.0;
  int _attendedDelta = 0;
  int _heldDelta = 0;
  String? _topMoverSubject;
  double? _topMoverDelta;
  List<double> _trendPoints = const [];
  String _universityId = U.cachedUniversityId;
  String _universityName = U.cachedUniversityName;

  late final AnimationController _rippleController;
  late final AnimationController _pulseController;
  Offset _rippleOrigin = const Offset(72, 64);
  Color _rippleColor = Colors.transparent;
  bool _rippleIsDark = true;
  AppTheme? _activeThemeBadge;
  Timer? _badgeHideTimer;
  Timer? _firestoreThemeSyncTimer;
  String? _pendingFirestoreThemeKey;

  bool get _hasSelectedUniversity =>
      _universityId.trim().isNotEmpty || _universityName.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    final preloaded = HomeAttendancePrefs.cachedSnapshot;
    if (preloaded != null) {
      _attendancePct = preloaded.overallPercentage;
      _isAttendanceConnected = preloaded.isConnected;
      _lastAttendanceFetched = preloaded.lastFetched;
      _totalAttended = preloaded.totalAttended;
      _totalClasses = preloaded.totalClasses;
      _attendanceTarget = preloaded.targetRatio;
    }
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    U.universityNotifier.addListener(_onUniversityChanged);
    HomeAttendancePrefs.variantNotifier.addListener(_onAttendancePrefsChanged);
    HomeAttendancePrefs.colorByPercentageNotifier.addListener(
      _onAttendancePrefsChanged,
    );
    AppearancePrefs.revisionNotifier.addListener(_onAttendancePrefsChanged);
    _greetingName = _readAuthDisplayName();
    _greetingData = _composeGreeting();
    unawaited(AttendanceCardTipService.instance.recordAppOpen());
    unawaited(_loadStats());
    _loadData();
    unawaited(_initDynamicGreeting());
    _loadNotificationCount();
  }

  @override
  void dispose() {
    _badgeHideTimer?.cancel();
    if (_firestoreThemeSyncTimer?.isActive ?? false) {
      _firestoreThemeSyncTimer?.cancel();
      final pending = _pendingFirestoreThemeKey;
      if (pending != null) {
        unawaited(_persistThemeToFirestore(pending));
      }
    }
    _rippleController.dispose();
    _pulseController.dispose();
    U.universityNotifier.removeListener(_onUniversityChanged);
    HomeAttendancePrefs.variantNotifier.removeListener(
      _onAttendancePrefsChanged,
    );
    HomeAttendancePrefs.colorByPercentageNotifier.removeListener(
      _onAttendancePrefsChanged,
    );
    AppearancePrefs.revisionNotifier.removeListener(_onAttendancePrefsChanged);
    super.dispose();
  }

  void _onAttendancePrefsChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Offset _measureTitleCenter() {
    final titleCtx = FocusScreen.titleKey.currentContext;
    final stackCtx = _homeStackKey.currentContext;
    if (titleCtx != null && stackCtx != null) {
      final titleBox = titleCtx.findRenderObject() as RenderBox?;
      final stackBox = stackCtx.findRenderObject() as RenderBox?;
      if (titleBox != null &&
          stackBox != null &&
          titleBox.hasSize &&
          stackBox.hasSize) {
        final globalCenter = titleBox.localToGlobal(
          Offset(titleBox.size.width * 0.85, titleBox.size.height * 0.5),
        );
        return stackBox.globalToLocal(globalCenter);
      }
    }
    return const Offset(72, 64);
  }

  Future<void> _persistThemeToFirestore(String themeKey) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'themeAccent': themeKey,
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  void _cycleThemeOnDoubleTap() {
    HapticFeedback.lightImpact();
    final origin = _measureTitleCenter();
    final next = U.cycleNextTheme();

    setState(() {
      _rippleOrigin = origin;
      _rippleColor = next.primary;
      _rippleIsDark = next.isDark;
      _activeThemeBadge = next;
    });

    _pulseController.forward(from: 0.0);
    _rippleController.forward(from: 0.0);

    _badgeHideTimer?.cancel();
    _badgeHideTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) {
        setState(() => _activeThemeBadge = null);
      }
    });

    unawaited(() async {
      try {
        await CacheService().saveAppSetting('theme_accent', next.key);
      } catch (_) {}
    }());

    _pendingFirestoreThemeKey = next.key;
    _firestoreThemeSyncTimer?.cancel();
    _firestoreThemeSyncTimer = Timer(const Duration(milliseconds: 900), () {
      final keyToSave = _pendingFirestoreThemeKey;
      _pendingFirestoreThemeKey = null;
      if (keyToSave != null) {
        unawaited(_persistThemeToFirestore(keyToSave));
      }
    });
  }

  Widget _buildInteractiveTitle(
    ColorScheme colorScheme, {
    required double fontSize,
  }) {
    final wordmarkStyle = AppearancePrefs.wordmarkStyleNotifier.value;
    final Widget titleMark = switch (wordmarkStyle) {
      HomeWordmarkStyle.classicLeaf => Row(
        key: FocusScreen.titleKey,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            'Utopia',
            style: TextStyle(
              fontFamily: 'OrangeAvenue',
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              color: colorScheme.onSurface,
              letterSpacing: -0.5,
              height: 1.05,
            ),
          ),
          const SizedBox(width: 4),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Transform.rotate(
              angle: 30 * 3.1415926535 / 180,
              child: Transform.scale(
                scaleX: -1,
                child: Image.asset(
                  'assets/focus screen/leaves.png',
                  width: fontSize * 0.58,
                  height: fontSize * 0.58,
                  fit: BoxFit.contain,
                  color: colorScheme.primary,
                  colorBlendMode: BlendMode.srcIn,
                ),
              ),
            ),
          ),
        ],
      ),
      HomeWordmarkStyle.interceptor => Text.rich(
        key: FocusScreen.titleKey,
        TextSpan(
          text: 'utopia',
          style: GoogleFonts.inter(
            fontSize: fontSize * 0.92,
            fontWeight: FontWeight.w700,
            color: colorScheme.onSurface,
            letterSpacing: -1.3,
            height: 1.05,
          ),
          children: [
            TextSpan(
              text: '.',
              style: TextStyle(color: colorScheme.primary),
            ),
          ],
        ),
        maxLines: 1,
      ),
      HomeWordmarkStyle.editorial => Text.rich(
        key: FocusScreen.titleKey,
        TextSpan(
          text: 'Utopia',
          style: GoogleFonts.newsreader(
            fontSize: fontSize * 1.02,
            fontWeight: FontWeight.w600,
            fontStyle: FontStyle.italic,
            color: colorScheme.onSurface,
            letterSpacing: -0.8,
            height: 1.05,
          ),
          children: [
            TextSpan(
              text: '.',
              style: TextStyle(color: colorScheme.primary),
            ),
          ],
        ),
        maxLines: 1,
      ),
      HomeWordmarkStyle.mono => Text.rich(
        key: FocusScreen.titleKey,
        TextSpan(
          text: 'UTOPIA',
          style: GoogleFonts.jetBrainsMono(
            fontSize: fontSize * 0.78,
            fontWeight: FontWeight.w700,
            color: colorScheme.onSurface,
            letterSpacing: 1.6,
            height: 1.05,
          ),
          children: [
            TextSpan(
              text: '_',
              style: TextStyle(color: colorScheme.primary),
            ),
          ],
        ),
        maxLines: 1,
      ),
    };

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: _cycleThemeOnDoubleTap,
      child: AnimatedBuilder(
        animation: _pulseController,
        builder: (context, child) {
          final t = _pulseController.value;
          final scale = t == 0.0 ? 1.0 : 1.0 - (0.06 * math.sin(t * math.pi));
          return Transform.scale(
            scale: scale,
            alignment: Alignment.centerLeft,
            child: child,
          );
        },
        child: ValueListenableBuilder<bool>(
          valueListenable: FocusScreen.hideTitleForHandoff,
          builder: (context, hideTitle, child) {
            return Opacity(
              opacity: hideTitle ? 0.0 : 1.0,
              child: child,
            );
          },
          child: titleMark,
        ),
      ),
    );
  }

  void _onUniversityChanged() {
    if (!mounted) return;
    setState(() {
      _universityId = U.cachedUniversityId;
      _universityName = U.cachedUniversityName;
    });
  }

  Future<void> _loadNotificationCount() async {
    await NotificationService.refreshInAppNotificationCount();
  }

  String _readAuthDisplayName() {
    try {
      return (FirebaseAuth.instance.currentUser?.displayName ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  HomeGreetingData _composeGreeting({List<String>? recentIds}) {
    return HomeGreetingComposer.generate(
      rawName: _greetingName.isNotEmpty ? _greetingName : _readAuthDisplayName(),
      recentIds: recentIds ?? _recentGreetingIds,
      isAttendanceConnected: _isAttendanceConnected,
      attendancePct: _attendancePct,
      attendanceTarget: _attendanceTarget,
    );
  }

  Future<void> _recordGreetingId(String id) async {
    final updated = <String>[
      ..._recentGreetingIds.where((existing) => existing != id),
      id,
    ];
    final trimmed =
        updated.length > 6 ? updated.sublist(updated.length - 6) : updated;
    _recentGreetingIds = trimmed;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentGreetingsPrefKey, trimmed);
    } catch (_) {}
  }

  Future<void> _initDynamicGreeting() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final recent =
          prefs.getStringList(_recentGreetingsPrefKey) ?? const <String>[];
      _recentGreetingIds = recent;
      final fresh = _composeGreeting(recentIds: recent);
      if (mounted) {
        setState(() {
          _greetingData = fresh;
        });
      }
      await _recordGreetingId(fresh.id);
    } catch (_) {
      if (_greetingData != null) {
        await _recordGreetingId(_greetingData!.id);
      }
    }
  }

  void _cycleGreeting() {
    HapticFeedback.selectionClick();
    final next = _composeGreeting();
    setState(() {
      _greetingData = next;
    });
    unawaited(_recordGreetingId(next.id));
  }

  Widget _buildGreetingSection() {
    final data = _greetingData ?? _composeGreeting();
    return DynamicHomeGreeting(
      data: data,
      onTap: _cycleGreeting,
    );
  }

  Future<void> _loadData() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();
        final uniId =
            (userDoc.data()?['selectedUniversityId'] as String? ?? '').trim();
        final uniName = (userDoc.data()?['universityName'] as String? ??
                userDoc.data()?['university'] as String? ??
                '')
            .trim();
        if (uniId.isNotEmpty) {
          _universityId = uniId;
          _universityName = uniName.isNotEmpty ? uniName : U.cachedUniversityName;
          U.setCachedUniversity(
            uniId,
            _universityName,
          );
        } else {
          _universityId = U.cachedUniversityId;
          _universityName = U.cachedUniversityName;
        }
        final firestoreName = (userDoc.data()?['name'] as String? ??
                userDoc.data()?['displayName'] as String? ??
                '')
            .trim();
        if (_greetingName.isEmpty && firestoreName.isNotEmpty) {
          _greetingName = firestoreName;
          _greetingData = _composeGreeting();
        }
        if (mounted) setState(() {});
      }
      final service = FocusSupabaseService();
      await service.initialize();
      service.syncDownAllData().then((_) => _loadStats());
    } catch (_) {}
  }

  Future<void> _loadStats() async {
    try {
      double? attendancePct;
      bool isConnected = false;
      DateTime? lastFetched;
      int totalAttended = 0;
      int totalClasses = 0;
      double attendanceTarget = 0.75;
      List<HomeSubjectSummary> subjectSummaries = const [];
      bool hasPreviousDelta = false;
      double overallDelta = 0.0;
      int attendedDelta = 0;
      int heldDelta = 0;
      String? topMoverSubject;
      double? topMoverDelta;
      List<double> trendPoints = const [];

      await HomeAttendancePrefs.load(force: true);
      final prefs = await SharedPreferences.getInstance();
      final savedTarget = prefs.getDouble('attendance_target');
      if (savedTarget != null &&
          (savedTarget == 0.65 || savedTarget == 0.75)) {
        attendanceTarget = savedTarget;
      }

      try {
        final credentials = await SecureStorageService.getCredentials();
        if (credentials != null) {
          isConnected = true;
          final roll = credentials['rollNumber'];
          if (roll != null) {
            Map<String, dynamic>? sourceData;
            final cachedAttendance = await AttendanceCacheService.load(roll);
            if (cachedAttendance != null) {
              sourceData = cachedAttendance.data;
              lastFetched = cachedAttendance.cachedAt;
            } else {
              final currJson = prefs.getString(
                'attendance_history_curr_${roll.trim().toUpperCase()}',
              );
              if (currJson != null) {
                try {
                  final Map<String, dynamic> currMap = jsonDecode(currJson);
                  final tsStr = currMap['timestamp'] as String?;
                  if (tsStr != null) {
                    lastFetched = DateTime.tryParse(tsStr);
                  }
                  sourceData = currMap;
                } catch (_) {}
              }
            }

            if (sourceData != null) {
              attendancePct =
                  (sourceData['overallPercentage'] as num?)?.toDouble();
              totalAttended =
                  (sourceData['totalAttended'] as num?)?.toInt() ?? 0;
              totalClasses =
                  (sourceData['totalClasses'] as num?)?.toInt() ?? 0;
              final rawSubjects = sourceData['subjects'] as List<dynamic>? ?? const [];
              final parsed = <HomeSubjectSummary>[];
              var sumAttended = 0;
              var sumTotal = 0;
              for (final item in rawSubjects) {
                if (item is! Map) continue;
                final map = Map<String, dynamic>.from(item);
                final name = (map['subject'] ?? 'Subject').toString().trim();
                final attended =
                    (map['attendedClasses'] as num?)?.toInt() ??
                    (map['attended'] as num?)?.toInt() ??
                    0;
                final total =
                    (map['totalClasses'] as num?)?.toInt() ??
                    (map['held'] as num?)?.toInt() ??
                    0;
                final pct =
                    (map['percentage'] as num?)?.toDouble() ??
                    (total > 0 ? (attended / total) * 100 : 0.0);
                sumAttended += attended;
                sumTotal += total;
                parsed.add(
                  HomeSubjectSummary(
                    name: name.isEmpty ? 'Subject' : name,
                    attended: attended,
                    total: total,
                    percentage: pct,
                  ),
                );
              }
              if (totalClasses <= 0 && sumTotal > 0) {
                totalClasses = sumTotal;
                totalAttended = sumAttended;
              }
              subjectSummaries = parsed;

              try {
                final comparison = await AttendanceHistoryService.getComparison(
                  roll,
                  sourceData,
                );
                hasPreviousDelta = comparison.hasPrevious;
                overallDelta = comparison.overallDelta;
                attendedDelta = comparison.attendedDelta;
                heldDelta = comparison.heldDelta;
                if (comparison.subjectDeltas.isNotEmpty) {
                  final changed = comparison.subjectDeltas
                      .where((s) => s.deltaPercentage.abs() >= 0.05)
                      .toList()
                    ..sort(
                      (a, b) => b.deltaPercentage.abs().compareTo(
                        a.deltaPercentage.abs(),
                      ),
                    );
                  if (changed.isNotEmpty) {
                    topMoverSubject = changed.first.subjectName;
                    topMoverDelta = changed.first.deltaPercentage;
                  }
                }
                final dailyPoints =
                    await AttendanceHistoryService.getTodayDailyPoints(roll);
                if (dailyPoints.length >= 2) {
                  trendPoints = dailyPoints
                      .map((p) => p.overallPercentage)
                      .toList();
                } else if (comparison.hasPrevious) {
                  trendPoints = [
                    comparison.previousOverall,
                    comparison.currentOverall,
                  ];
                }
              } catch (_) {}
            }
          }
        }
      } catch (e) {
        debugPrint('Error loading cached attendance: $e');
      }

      if (mounted) {
        setState(() {
          _attendancePct = attendancePct;
          _isAttendanceConnected = isConnected;
          _lastAttendanceFetched = lastFetched;
          _totalAttended = totalAttended;
          _totalClasses = totalClasses;
          _attendanceTarget = attendanceTarget;
          _subjectSummaries = subjectSummaries;
          _hasPreviousDelta = hasPreviousDelta;
          _overallDelta = overallDelta;
          _attendedDelta = attendedDelta;
          _heldDelta = heldDelta;
          _topMoverSubject = topMoverSubject;
          _topMoverDelta = topMoverDelta;
          _trendPoints = trendPoints;
        });
        unawaited(HomeAttendancePrefs.saveSnapshot(_attendanceSnapshot));
      }
    } catch (_) {}
  }

  HomeAttendanceSnapshot get _attendanceSnapshot => HomeAttendanceSnapshot(
    hasSelectedUniversity:
        _hasSelectedUniversity ||
        (_isAttendanceConnected && _attendancePct != null),
    isConnected: _isAttendanceConnected,
    overallPercentage: _attendancePct,
    totalAttended: _totalAttended,
    totalClasses: _totalClasses,
    targetRatio: _attendanceTarget,
    lastFetched: _lastAttendanceFetched,
    subjects: _subjectSummaries,
    hasPreviousDelta: _hasPreviousDelta,
    overallDelta: _overallDelta,
    attendedDelta: _attendedDelta,
    heldDelta: _heldDelta,
    topMoverSubject: _topMoverSubject,
    topMoverDelta: _topMoverDelta,
    trendPoints: _trendPoints,
  );

  Future<void> _openAttendance() async {
    if (!_hasSelectedUniversity) {
      final selected = await Navigator.push<UniversityModel>(
        context,
        MaterialPageRoute(
          builder: (_) => const UniversitySelectionScreen(
            reasonMessage: 'Choose your university to access attendance.',
          ),
        ),
      );
      if (!mounted || selected == null) {
        return;
      }
      setState(() {
        _universityId = selected.id.trim().toLowerCase();
        _universityName = selected.name.trim();
      });
      if (!selected.isAditya) {
        showUtopiaSnackBar(
          context,
          message: 'Attendance is currently available for Aditya campuses only.',
          tone: UtopiaSnackBarTone.info,
        );
        return;
      }
    }

    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const AttendanceScreen(),
      ),
    );
    if (mounted) {
      unawaited(_loadStats());
      _loadData();
    }
  }

  Future<void> _openAttendanceCardStylePicker() async {
    HapticFeedback.mediumImpact();
    AttendanceCardTipService.instance.dismissForSession();
    await showAttendanceCardStyleSheet(
      context,
      previewSnapshot:
          _attendanceSnapshot.hasPercentage ? _attendanceSnapshot : null,
    );
  }

  Widget _buildHomeAttendanceSection({
    required ColorScheme colorScheme,
    required VoidCallback onTapCard,
    bool isDesktop = false,
  }) {
    final tipIndicator = const AttendanceCardTipIndicator(
      margin: EdgeInsets.only(top: 6),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeAttendanceCardHost(
          variant: HomeAttendancePrefs.variantNotifier.value,
          colorByPercentage:
              HomeAttendancePrefs.colorByPercentageNotifier.value,
          snapshot: _attendanceSnapshot,
          onTap: onTapCard,
          onLongPress: _openAttendanceCardStylePicker,
        ),
        if (isDesktop)
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: tipIndicator,
            ),
          )
        else
          tipIndicator,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasSelectedUniversity = _hasSelectedUniversity;
    final isAditya = U.isAdityaCollege(_universityId, _universityName);
    final showAttendanceCard = !hasSelectedUniversity || isAditya;
    final isDesktop = isDesktopLayout(context);
    final homeContent = isDesktop
        ? _buildDesktopHome(
            context: context,
            colorScheme: colorScheme,
            showAttendanceCard: showAttendanceCard,
          )
        : Scaffold(
            backgroundColor: colorScheme.surfaceContainerLowest,
            body: SafeArea(
              bottom: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: ListView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
                    children: [
                      // ── Header (exact Interceptor HubScreen style) ──
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: _buildInteractiveTitle(
                                colorScheme,
                                fontSize: 38,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          ValueListenableBuilder<int>(
                            valueListenable:
                                NotificationService.inAppNotificationCountNotifier,
                            builder: (context, notificationCount, _) {
                              return Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  IconButton(
                                    onPressed: () async {
                                      await Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const EventNotificationsScreen(),
                                        ),
                                      );
                                      _loadNotificationCount();
                                    },
                                    icon: const Icon(
                                      Icons.notifications_none_rounded,
                                    ),
                                    color: colorScheme.onSurfaceVariant,
                                    iconSize: 24,
                                    tooltip: 'Notifications',
                                  ),
                                  if (notificationCount > 0)
                                    Positioned(
                                      top: 8,
                                      right: 8,
                                      child: Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          color: colorScheme.primary,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _buildGreetingSection(),
                      const SizedBox(height: 22),

                      // ── Primary Card ──
                      if (showAttendanceCard) ...[
                        _buildHomeAttendanceSection(
                          colorScheme: colorScheme,
                          onTapCard: _openAttendance,
                        ),
                        const SizedBox(height: 36),
                      ],

                      // ── Section Header (exact Interceptor Collection header style) ──
                      if (AppearancePrefs.visibleShortcuts.isNotEmpty) ...[
                        Text(
                          'Explore',
                          style: AppearancePrefs.displayStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 14),

                        // ── Designer-Made Explore Grid ──
                        GridView.count(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          crossAxisCount: 2,
                          crossAxisSpacing: 14,
                          mainAxisSpacing: 14,
                          childAspectRatio:
                              AppearancePrefs.exploreCardStyleNotifier.value ==
                                      HomeExploreCardStyle.iconic
                                  ? 1.0
                                  : 1.24,
                          children: _buildExploreCards(
                            isDesktop: false,
                            cardStyle:
                                AppearancePrefs.exploreCardStyleNotifier.value,
                            navigateOrPush: (_, builder) => Navigator.push(
                              context,
                              buildForwardRoute(builder(context)),
                            ),
                          ),
                        ),
                      ],
                      DoYouKnowBox(
                        sectionId: 'home',
                        margin: const EdgeInsets.only(top: 18),
                        tips: [
                          DoYouKnowTip(
                            title: 'Make Utopia your own',
                            description:
                                'Customize colors, fonts, cards & shortcuts.',
                            actionLabel: 'Appearance',
                            onAction: () => Navigator.push(
                              context,
                              buildForwardRoute(const AppearanceScreen()),
                            ),
                          ),
                          const DoYouKnowTip(
                            title: 'Double-tap utopia. for themes',
                            description:
                                'Double-tap the title to cycle colors with a ripple.',
                          ),
                          DoYouKnowTip(
                            title: 'Send files to lab PCs',
                            description:
                                'Drop notes or files in Saved Files for any device.',
                            actionLabel: 'Open',
                            onAction: () => Navigator.push(
                              context,
                              buildForwardRoute(const SavedFilesScreen()),
                            ),
                          ),
                          DoYouKnowTip(
                            title: 'Daily vocab in Delve',
                            description:
                                'Review word slips with spaced repetition.',
                            actionLabel: 'Open',
                            onAction: () => Navigator.push(
                              context,
                              buildForwardRoute(const DelveShell()),
                            ),
                          ),
                        ],
                      ),
                    ]
                        .animate(interval: 40.ms)
                        .fadeIn(duration: 300.ms, curve: Curves.easeOut),
                  ),
                ),
              ),
            ),
          );

    return Stack(
      key: _homeStackKey,
      children: [
        homeContent,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _rippleController,
              builder: (context, _) {
                final progress = _rippleController.value;
                if (progress <= 0.0 || progress >= 1.0) {
                  return const SizedBox.shrink();
                }
                return CustomPaint(
                  painter: _ThemeRipplePainter(
                    progress: progress,
                    origin: _rippleOrigin,
                    color: _rippleColor,
                    isDark: _rippleIsDark,
                  ),
                );
              },
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 18,
          child: IgnorePointer(
            child: SafeArea(
              top: false,
              child: Center(
                child: AnimatedSlide(
                  offset: _activeThemeBadge != null
                      ? Offset.zero
                      : const Offset(0, 0.35),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: AnimatedOpacity(
                    opacity: _activeThemeBadge != null ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    child: _activeThemeBadge == null
                        ? const SizedBox.shrink()
                        : _ThemeSwitchPill(theme: _activeThemeBadge!),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopHome({
    required BuildContext context,
    required ColorScheme colorScheme,
    required bool showAttendanceCard,
  }) {
    final desktopScope = DesktopShellScope.maybeOf(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final exploreCrossAxisCount = screenWidth >= 1220 ? 4 : 3;

    void navigateOrPush(DesktopTab tab, WidgetBuilder builder) {
      if (desktopScope != null) {
        desktopScope.onSelectTab(tab);
      } else {
        Navigator.push(context, MaterialPageRoute(builder: builder));
      }
    }

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      body: SafeArea(
        bottom: false,
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(36, 28, 36, 40),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Desktop Header ──
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildInteractiveTitle(
                                colorScheme,
                                fontSize: 38,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _universityName.isNotEmpty
                                    ? _universityName
                                    : 'Campus workspace',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () async {
                              if (desktopScope != null) {
                                desktopScope.onSelectTab(
                                  DesktopTab.notifications,
                                );
                              } else {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        const EventNotificationsScreen(),
                                  ),
                                );
                                _loadNotificationCount();
                              }
                            },
                            borderRadius: BorderRadius.circular(999),
                            child: Ink(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainer,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: ValueListenableBuilder<int>(
                                valueListenable: NotificationService
                                    .inAppNotificationCountNotifier,
                                builder: (context, notificationCount, _) {
                                  return Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.notifications_none_rounded,
                                        size: 19,
                                        color: notificationCount > 0
                                            ? colorScheme.primary
                                            : colorScheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        notificationCount > 0
                                            ? 'Notifications ($notificationCount)'
                                            : 'Notifications',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: colorScheme.onSurface,
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _buildGreetingSection(),
                    const SizedBox(height: 22),

                    // ── Primary Hero Card ──
                    if (showAttendanceCard) ...[
                      _buildHomeAttendanceSection(
                        colorScheme: colorScheme,
                        isDesktop: true,
                        onTapCard: () {
                          if (_hasSelectedUniversity && desktopScope != null) {
                            desktopScope.onSelectTab(DesktopTab.attendance);
                          } else {
                            _openAttendance();
                          }
                        },
                      ),
                      const SizedBox(height: 32),
                    ],

                    // ── Explore Grid (Compact Landscape Cards for PC) ──
                    if (AppearancePrefs.visibleShortcuts.isNotEmpty) ...[
                      Text(
                        'Explore',
                        style: AppearancePrefs.displayStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 14),
                      GridView.count(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: exploreCrossAxisCount,
                        crossAxisSpacing: 16,
                        mainAxisSpacing: 16,
                        childAspectRatio: 1.48,
                        children: _buildExploreCards(
                          isDesktop: true,
                          cardStyle:
                              AppearancePrefs.exploreCardStyleNotifier.value,
                          navigateOrPush: navigateOrPush,
                        ),
                      ),
                    ],
                    DoYouKnowBox(
                      sectionId: 'home',
                      margin: const EdgeInsets.only(top: 20),
                      tips: [
                        DoYouKnowTip(
                          title: 'Make Utopia your own',
                          description:
                              'Customize colors, fonts, cards & shortcuts.',
                          actionLabel: 'Appearance',
                          onAction: () => Navigator.push(
                            context,
                            buildForwardRoute(const AppearanceScreen()),
                          ),
                        ),
                        const DoYouKnowTip(
                          title: 'Double-tap utopia. for themes',
                          description:
                              'Double-tap the title to cycle colors with a ripple.',
                        ),
                        DoYouKnowTip(
                          title: 'Send files to lab PCs',
                          description:
                              'Drop notes or files in Saved Files for any device.',
                          actionLabel: 'Open',
                          onAction: () => navigateOrPush(
                            DesktopTab.savedFiles,
                            (_) => const SavedFilesScreen(),
                          ),
                        ),
                        DoYouKnowTip(
                          title: 'Daily vocab in Delve',
                          description:
                              'Review word slips with spaced repetition.',
                          actionLabel: 'Open',
                          onAction: () => navigateOrPush(
                            DesktopTab.delve,
                            (_) => const DelveShell(),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildExploreCards({
    required bool isDesktop,
    required HomeExploreCardStyle cardStyle,
    required void Function(DesktopTab tab, WidgetBuilder builder) navigateOrPush,
  }) {
    final shortcuts = AppearancePrefs.visibleShortcuts;
    return [
      for (final id in shortcuts)
        switch (id) {
          HomeShortcutId.campusChat => _CampusChatExploreCard(
            indexCode: id.indexCode,
            style: cardStyle,
            isDesktop: isDesktop,
            onOpen: (uniId) => navigateOrPush(
              DesktopTab.campusChat,
              (_) => UniChatScreen(universityId: uniId),
            ),
          ),
          HomeShortcutId.timetable => HomeExploreCard(
            title: id.title,
            subtitle: id.subtitle,
            icon: id.icon,
            indexCode: id.indexCode,
            style: cardStyle,
            isDesktop: isDesktop,
            onTap: () => navigateOrPush(
              DesktopTab.timetable,
              (_) => const TimetableScreen(),
            ),
          ),
          HomeShortcutId.savedFiles => HomeExploreCard(
            title: id.title,
            subtitle: id.subtitle,
            icon: id.icon,
            indexCode: id.indexCode,
            style: cardStyle,
            isDesktop: isDesktop,
            onTap: () => navigateOrPush(
              DesktopTab.savedFiles,
              (_) => const SavedFilesScreen(),
            ),
          ),
          HomeShortcutId.delve => ListenableBuilder(
            listenable: DelveController.instance,
            builder: (context, _) {
              final delveCtrl = DelveController.instance;
              final delveState = delveCtrl.state;
              final now = DateTime.now();
              final dueDeck = delveState.todayDueDeck(now);
              final archiveRem = delveState.remainingArchiveDrawSlips.length;
              final hasDue = dueDeck != null || archiveRem > 0;
              final isNew = delveCtrl.isNewBadgeVisible;
              final subtitle = dueDeck != null
                  ? '${dueDeck.displayTitle} due today'
                  : archiveRem > 0
                      ? '$archiveRem archive slips ready'
                      : id.subtitle;
              return HomeExploreCard(
                title: id.title,
                subtitle: subtitle,
                icon: id.icon,
                indexCode: id.indexCode,
                style: cardStyle,
                isDesktop: isDesktop,
                showBadge: hasDue,
                badgeText: isNew ? 'NEW' : null,
                onTap: () => navigateOrPush(
                  DesktopTab.delve,
                  (_) => const DelveShell(),
                ),
              );
            },
          ),
        },
    ];
  }
}

class _CampusChatExploreCard extends StatelessWidget {
  const _CampusChatExploreCard({
    required this.indexCode,
    required this.style,
    required this.isDesktop,
    required this.onOpen,
  });

  final String indexCode;
  final HomeExploreCardStyle style;
  final bool isDesktop;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    String currentUid = '';
    try {
      currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {}

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: currentUid.isNotEmpty
          ? FirebaseFirestore.instance
              .collection('users')
              .doc(currentUid)
              .snapshots()
          : const Stream.empty(),
      builder: (context, userSnap) {
        final liveUniId =
            userSnap.data?.data()?['selectedUniversityId'] as String?;
        final uniId = (liveUniId != null && liveUniId.isNotEmpty)
            ? liveUniId
            : (U.cachedUniversityId.isNotEmpty
                ? U.cachedUniversityId
                : 'support');
        if (liveUniId != null &&
            liveUniId.isNotEmpty &&
            liveUniId != U.cachedUniversityId) {
          U.cachedUniversityId = liveUniId;
        }

        Stream<bool> unreadStream = Stream.value(false);
        if (currentUid.isNotEmpty) {
          try {
            unreadStream = UniChatService().unreadStatusStream(uniId);
          } catch (_) {}
        }

        return StreamBuilder<bool>(
          stream: unreadStream,
          initialData: false,
          builder: (context, snapshot) {
            final hasUnread = snapshot.data ?? false;
            return HomeExploreCard(
              title: HomeShortcutId.campusChat.title,
              subtitle: hasUnread
                  ? 'New messages'
                  : HomeShortcutId.campusChat.subtitle,
              icon: HomeShortcutId.campusChat.icon,
              indexCode: indexCode,
              style: style,
              isDesktop: isDesktop,
              showBadge: hasUnread,
              badgeColor: kUnreadMessageDotColor,
              onTap: () => onOpen(uniId),
            );
          },
        );
      },
    );
  }
}

class _ThemeRipplePainter extends CustomPainter {
  const _ThemeRipplePainter({
    required this.progress,
    required this.origin,
    required this.color,
    required this.isDark,
  });

  final double progress;
  final Offset origin;
  final Color color;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.0 || progress >= 1.0) return;
    final t = Curves.easeOutCubic.transform(progress);
    final maxRadius = math.sqrt(
      math.pow(math.max(origin.dx, size.width - origin.dx), 2) +
          math.pow(math.max(origin.dy, size.height - origin.dy), 2),
    );
    final radius = maxRadius * t;
    final fade = 1.0 - Curves.easeIn.transform(progress);

    final washPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          color.withValues(alpha: (isDark ? 0.16 : 0.12) * fade),
          color.withValues(alpha: (isDark ? 0.06 : 0.04) * fade),
          color.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.7, 1.0],
      ).createShader(
        Rect.fromCircle(center: origin, radius: math.max(radius, 1.0)),
      );
    canvas.drawCircle(origin, radius, washPaint);

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * (1.0 - t * 0.5)
      ..color = color.withValues(alpha: (isDark ? 0.34 : 0.28) * fade);
    canvas.drawCircle(origin, radius, ringPaint);
  }

  @override
  bool shouldRepaint(covariant _ThemeRipplePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.origin != origin ||
        oldDelegate.color != color ||
        oldDelegate.isDark != isDark;
  }
}

class _ThemeSwitchPill extends StatelessWidget {
  const _ThemeSwitchPill({required this.theme});

  final AppTheme theme;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: 0.7),
            width: 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: theme.isDark ? 0.36 : 0.10),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: Row(
            key: ValueKey(theme.key),
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: theme.primary,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                theme.label,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.1,
                  color: cs.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
