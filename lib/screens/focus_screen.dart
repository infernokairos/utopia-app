import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../models/event_model.dart';
import '../models/university_model.dart';
import '../services/attendance_cache_service.dart';
import '../services/event_service.dart';
import '../services/focus_supabase_service.dart';
import '../services/google_icon_service.dart';
import '../services/notification_service.dart';
import '../services/secure_storage_service.dart';
import '../services/uni_chat_service.dart';
import '../widgets/app_motion.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/google_icon_picker.dart';
import '../widgets/utopia_snackbar.dart';
import 'academics_screen.dart';
import 'attendance_screen.dart';
import 'event_notifications_screen.dart';
import 'friends_screen.dart';
import 'projects_feed_screen.dart';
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

class _FocusScreenState extends State<FocusScreen> {
  final _service = FocusSupabaseService();
  double? _attendancePct;
  bool _isAttendanceConnected = false;
  DateTime? _lastAttendanceFetched;
  String _universityId = U.cachedUniversityId;
  String _universityName = U.cachedUniversityName;
  int _notificationCount = 0;
  bool _isCustomizingExplore = false;

  bool get _hasSelectedUniversity =>
      _universityId.trim().isNotEmpty || _universityName.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    U.universityNotifier.addListener(_onUniversityChanged);
    GoogleIconService.instance.ensureInitialized();
    _loadData();
    _loadNotificationCount();
  }

  Future<void> _pickIconFor(String key, String label) async {
    await showGoogleIconPicker(
      context,
      itemKey: key,
      itemLabel: label,
    );
  }

  @override
  void dispose() {
    U.universityNotifier.removeListener(_onUniversityChanged);
    super.dispose();
  }

  void _onUniversityChanged() {
    if (!mounted) return;
    setState(() {
      _universityId = U.cachedUniversityId;
      _universityName = U.cachedUniversityName;
    });
  }

  Future<void> _loadNotificationCount() async {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
      final dismissedIds =
          await NotificationService.getDismissedNotificationIds();
      final lastClearedAt =
          await NotificationService.getLastNotificationsClearedAt();

      int socialCount = 0;
      if (uid.isNotEmpty) {
        try {
          final pendingReqs = await FirebaseFirestore.instance
              .collection('follows')
              .where('followingId', isEqualTo: uid)
              .where('status', isEqualTo: 'pending')
              .get();
          final unseenWaves = await FirebaseFirestore.instance
              .collection('waves')
              .where('receiverId', isEqualTo: uid)
              .limit(10)
              .get();
          final unreadNotifs = await FirebaseFirestore.instance
              .collection('notifications')
              .where('recipientId', isEqualTo: uid)
              .limit(10)
              .get();

          final validReqs = pendingReqs.docs
              .where(
                (d) => !NotificationService.isNotificationDismissed(
                  d.id,
                  dismissedIds: dismissedIds,
                  lastClearedAt: lastClearedAt,
                ),
              )
              .length;

          final validWaves = unseenWaves.docs.where((d) {
            final createdAt = (d.data()['createdAt'] as Timestamp?)?.toDate();
            return !NotificationService.isNotificationDismissed(
              d.id,
              dismissedIds: dismissedIds,
              lastClearedAt: lastClearedAt,
              createdAt: createdAt,
            );
          }).length;

          final validNotifs = unreadNotifs.docs.where((d) {
            final createdAt = (d.data()['createdAt'] as Timestamp?)?.toDate();
            return !NotificationService.isNotificationDismissed(
              d.id,
              dismissedIds: dismissedIds,
              lastClearedAt: lastClearedAt,
              createdAt: createdAt,
            );
          }).length;

          socialCount = validReqs + validWaves + validNotifs;
        } catch (_) {}
      }

      final results = await Future.wait([
        EventService.instance.getEndingSoonEvents(limit: 5),
        EventService.instance.getUpcomingEvents(limit: 5),
        EventService.instance.getMyCertificates(),
      ]);

      final endingSoon = (results[0] as List<EventModel>)
          .where(
            (e) => !NotificationService.isNotificationDismissed(
              e.id,
              dismissedIds: dismissedIds,
              lastClearedAt: lastClearedAt,
              createdAt: e.createdAt ?? e.date,
            ),
          )
          .toList();
      final newEvents = (results[1] as List<EventModel>)
          .where(
            (e) => !NotificationService.isNotificationDismissed(
              e.id,
              dismissedIds: dismissedIds,
              lastClearedAt: lastClearedAt,
              createdAt: e.createdAt ?? e.date,
            ),
          )
          .toList();
      final certificates = (results[2] as List<EventCertificate>)
          .where(
            (c) => !NotificationService.isNotificationDismissed(
              c.id,
              dismissedIds: dismissedIds,
              lastClearedAt: lastClearedAt,
              createdAt: c.issuedAt,
            ),
          )
          .toList();

      if (mounted) {
        setState(() {
          _notificationCount =
              socialCount +
              endingSoon.length +
              newEvents.length +
              certificates.length;
        });
      }
    } catch (_) {}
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
        if (mounted) setState(() {});
      }
      await _service.initialize();
      _service.syncDownAllData().then((_) => _loadStats());
      _loadStats();
    } catch (_) {}
  }

  Future<void> _loadStats() async {
    try {
      double? attendancePct;
      bool isConnected = false;
      DateTime? lastFetched;
      try {
        final credentials = await SecureStorageService.getCredentials();
        if (credentials != null) {
          isConnected = true;
          final roll = credentials['rollNumber'];
          if (roll != null) {
            final cachedAttendance = await AttendanceCacheService.load(roll);
            if (cachedAttendance != null) {
              attendancePct =
                  (cachedAttendance.data['overallPercentage'] as num?)
                      ?.toDouble();
              lastFetched = cachedAttendance.cachedAt;
            } else {
              final prefs = await SharedPreferences.getInstance();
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
                  attendancePct ??=
                      (currMap['overallPercentage'] as num?)?.toDouble();
                } catch (_) {}
              }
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
        });
      }
    } catch (_) {}
  }

  String _formatDate(DateTime date) {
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

  String get _attendanceSubtitle {
    if (!_hasSelectedUniversity) {
      return 'Select university';
    }
    if (!_isAttendanceConnected) {
      return 'Connect portal';
    }
    if (_lastAttendanceFetched != null) {
      return 'Synced ${_formatDate(_lastAttendanceFetched!)}';
    }
    return 'Portal connected';
  }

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
      _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasSelectedUniversity = _hasSelectedUniversity;
    final isAditya = U.isAdityaCollege(_universityId, _universityName);
    final showAttendanceCard = !hasSelectedUniversity || isAditya;
    final hasAttendancePct =
        hasSelectedUniversity &&
        _isAttendanceConnected &&
        _attendancePct != null &&
        _attendancePct! > 0;

    final isDesktop = isDesktopLayout(context);
    if (isDesktop) {
      return _buildDesktopHome(
        context: context,
        colorScheme: colorScheme,
        showAttendanceCard: showAttendanceCard,
        hasAttendancePct: hasAttendancePct,
      );
    }

    return Scaffold(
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
                        child: ValueListenableBuilder<bool>(
                          valueListenable: FocusScreen.hideTitleForHandoff,
                          builder: (context, hideTitle, child) {
                            return Opacity(
                              opacity: hideTitle ? 0.0 : 1.0,
                              child: child,
                            );
                          },
                          child: Text.rich(
                            key: FocusScreen.titleKey,
                            TextSpan(
                              text: 'utopia',
                              style: GoogleFonts.inter(
                                fontSize: 32,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -1.2,
                                color: colorScheme.onSurface,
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
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Stack(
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
                          icon: const Icon(Icons.notifications_none_rounded),
                          color: colorScheme.onSurfaceVariant,
                          iconSize: 24,
                          tooltip: 'Notifications',
                        ),
                        if (_notificationCount > 0)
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
                    ),
                  ],
                ),
                const SizedBox(height: 32),

                // ── Primary Card (exact Interceptor Moodify card style) ──
                ValueListenableBuilder<Map<String, String>>(
                  valueListenable:
                      GoogleIconService.instance.customIconsNotifier,
                  builder: (context, customIcons, _) {
                    if (showAttendanceCard) {
                      return _PrimaryBannerCard(
                        icon: Icons.donut_large_rounded,
                        customIconId: customIcons[
                            GoogleIconService.keyExploreAttendance],
                        isEditingIcon: _isCustomizingExplore,
                        title: 'Attendance',
                        subtitle: _attendanceSubtitle,
                        trailingValue: hasAttendancePct
                            ? '${_attendancePct!.toStringAsFixed(1)}%'
                            : null,
                        onLongPress: () => _pickIconFor(
                          GoogleIconService.keyExploreAttendance,
                          'Attendance',
                        ),
                        onTap: _isCustomizingExplore
                            ? () => _pickIconFor(
                                  GoogleIconService.keyExploreAttendance,
                                  'Attendance',
                                )
                            : _openAttendance,
                      );
                    }
                    return _PrimaryBannerCard(
                      icon: Icons.rocket_launch_outlined,
                      customIconId:
                          customIcons[GoogleIconService.keyExploreProjects],
                      isEditingIcon: _isCustomizingExplore,
                      title: 'Projects',
                      subtitle: 'Explore & showcase campus builds',
                      onLongPress: () => _pickIconFor(
                        GoogleIconService.keyExploreProjects,
                        'Projects',
                      ),
                      onTap: _isCustomizingExplore
                          ? () => _pickIconFor(
                                GoogleIconService.keyExploreProjects,
                                'Projects',
                              )
                          : () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const ProjectsFeedScreen(),
                                ),
                              ),
                    );
                  },
                ),
                const SizedBox(height: 36),

                // ── Section Header (exact Interceptor Collection header style) ──
                Row(
                  children: [
                    Text(
                      'Explore',
                      style: GoogleFonts.inter(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const Spacer(),
                    _ExploreCustomizeButton(
                      isEditing: _isCustomizingExplore,
                      onTap: () => setState(
                        () => _isCustomizingExplore = !_isCustomizingExplore,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // ── Squared Cards Grid (exact Interceptor Drive-style cards) ──
                ValueListenableBuilder<Map<String, String>>(
                  valueListenable:
                      GoogleIconService.instance.customIconsNotifier,
                  builder: (context, customIcons, _) {
                    return GridView.count(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisCount: 2,
                      crossAxisSpacing: 14,
                      mainAxisSpacing: 14,
                      childAspectRatio: 1.0,
                      children: [
                        _CampusChatSquaredCard(
                          customIconId: customIcons[
                              GoogleIconService.keyExploreCampusChat],
                          isEditingIcon: _isCustomizingExplore,
                          onEditIcon: () => _pickIconFor(
                            GoogleIconService.keyExploreCampusChat,
                            'Campus Chat',
                          ),
                        ),
                        _SquaredHubCard(
                          title: 'Academics',
                          icon: Icons.menu_book_rounded,
                          customIconId: customIcons[
                              GoogleIconService.keyExploreAcademics],
                          isEditingIcon: _isCustomizingExplore,
                          onLongPress: () => _pickIconFor(
                            GoogleIconService.keyExploreAcademics,
                            'Academics',
                          ),
                          onTap: _isCustomizingExplore
                              ? () => _pickIconFor(
                                    GoogleIconService.keyExploreAcademics,
                                    'Academics',
                                  )
                              : () => Navigator.push(
                                    context,
                                    buildForwardRoute(
                                      AcademicsScreen(
                                        universityId: _universityId,
                                      ),
                                    ),
                                  ),
                        ),
                        _SquaredHubCard(
                          title: 'Friends',
                          icon: Icons.people_outline_rounded,
                          customIconId:
                              customIcons[GoogleIconService.keyExploreFriends],
                          isEditingIcon: _isCustomizingExplore,
                          onLongPress: () => _pickIconFor(
                            GoogleIconService.keyExploreFriends,
                            'Friends',
                          ),
                          onTap: _isCustomizingExplore
                              ? () => _pickIconFor(
                                    GoogleIconService.keyExploreFriends,
                                    'Friends',
                                  )
                              : () => Navigator.push(
                                    context,
                                    buildForwardRoute(const FriendsScreen()),
                                  ),
                        ),
                        if (showAttendanceCard)
                          _SquaredHubCard(
                            title: 'Projects',
                            icon: Icons.rocket_launch_outlined,
                            customIconId: customIcons[
                                GoogleIconService.keyExploreProjects],
                            isEditingIcon: _isCustomizingExplore,
                            onLongPress: () => _pickIconFor(
                              GoogleIconService.keyExploreProjects,
                              'Projects',
                            ),
                            onTap: _isCustomizingExplore
                                ? () => _pickIconFor(
                                      GoogleIconService.keyExploreProjects,
                                      'Projects',
                                    )
                                : () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            const ProjectsFeedScreen(),
                                      ),
                                    ),
                          ),
                      ],
                    );
                  },
                ),
              ]
                  .animate(interval: 40.ms)
                  .fadeIn(duration: 300.ms, curve: Curves.easeOut),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopHome({
    required BuildContext context,
    required ColorScheme colorScheme,
    required bool showAttendanceCard,
    required bool hasAttendancePct,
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
                              ValueListenableBuilder<bool>(
                                valueListenable: FocusScreen.hideTitleForHandoff,
                                builder: (context, hideTitle, child) {
                                  return Opacity(
                                    opacity: hideTitle ? 0.0 : 1.0,
                                    child: child,
                                  );
                                },
                                child: Text.rich(
                                  key: FocusScreen.titleKey,
                                  TextSpan(
                                    text: 'utopia',
                                    style: GoogleFonts.inter(
                                      fontSize: 34,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -1.2,
                                      color: colorScheme.onSurface,
                                    ),
                                    children: [
                                      TextSpan(
                                        text: '.',
                                        style: TextStyle(
                                          color: colorScheme.primary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  maxLines: 1,
                                ),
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
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.notifications_none_rounded,
                                    size: 19,
                                    color: _notificationCount > 0
                                        ? colorScheme.primary
                                        : colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _notificationCount > 0
                                        ? 'Notifications ($_notificationCount)'
                                        : 'Notifications',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),

                    // ── Primary Hero Card ──
                    ValueListenableBuilder<Map<String, String>>(
                      valueListenable:
                          GoogleIconService.instance.customIconsNotifier,
                      builder: (context, customIcons, _) {
                        if (showAttendanceCard) {
                          return _PrimaryBannerCard(
                            icon: Icons.donut_large_rounded,
                            customIconId: customIcons[
                                GoogleIconService.keyExploreAttendance],
                            isEditingIcon: _isCustomizingExplore,
                            title: 'Attendance',
                            subtitle: _attendanceSubtitle,
                            trailingValue: hasAttendancePct
                                ? '${_attendancePct!.toStringAsFixed(1)}%'
                                : null,
                            onLongPress: () => _pickIconFor(
                              GoogleIconService.keyExploreAttendance,
                              'Attendance',
                            ),
                            onTap: _isCustomizingExplore
                                ? () => _pickIconFor(
                                      GoogleIconService.keyExploreAttendance,
                                      'Attendance',
                                    )
                                : () {
                                    if (_hasSelectedUniversity &&
                                        desktopScope != null) {
                                      desktopScope.onSelectTab(
                                        DesktopTab.attendance,
                                      );
                                    } else {
                                      _openAttendance();
                                    }
                                  },
                          );
                        }
                        return _PrimaryBannerCard(
                          icon: Icons.rocket_launch_outlined,
                          customIconId: customIcons[
                              GoogleIconService.keyExploreProjects],
                          isEditingIcon: _isCustomizingExplore,
                          title: 'Projects',
                          subtitle: 'Explore & showcase campus builds',
                          onLongPress: () => _pickIconFor(
                            GoogleIconService.keyExploreProjects,
                            'Projects',
                          ),
                          onTap: _isCustomizingExplore
                              ? () => _pickIconFor(
                                    GoogleIconService.keyExploreProjects,
                                    'Projects',
                                  )
                              : () => navigateOrPush(
                                    DesktopTab.projects,
                                    (_) => const ProjectsFeedScreen(),
                                  ),
                        );
                      },
                    ),
                    const SizedBox(height: 32),

                    // ── Explore Grid (Compact Landscape Cards for PC) ──
                    Row(
                      children: [
                        Text(
                          'Explore',
                          style: GoogleFonts.inter(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const Spacer(),
                        _ExploreCustomizeButton(
                          isEditing: _isCustomizingExplore,
                          onTap: () => setState(
                            () =>
                                _isCustomizingExplore = !_isCustomizingExplore,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    ValueListenableBuilder<Map<String, String>>(
                      valueListenable:
                          GoogleIconService.instance.customIconsNotifier,
                      builder: (context, customIcons, _) {
                        return GridView.count(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          crossAxisCount: exploreCrossAxisCount,
                          crossAxisSpacing: 16,
                          mainAxisSpacing: 16,
                          childAspectRatio: 1.48,
                          children: [
                            _CampusChatDesktopCard(
                              customIconId: customIcons[
                                  GoogleIconService.keyExploreCampusChat],
                              isEditingIcon: _isCustomizingExplore,
                              onEditIcon: () => _pickIconFor(
                                GoogleIconService.keyExploreCampusChat,
                                'Campus Chat',
                              ),
                              onOpen: (uniId) => navigateOrPush(
                                DesktopTab.campusChat,
                                (_) => UniChatScreen(universityId: uniId),
                              ),
                            ),
                            _DesktopHubCard(
                              title: 'Academics',
                              subtitle: 'Notes, past papers & files',
                              icon: Icons.menu_book_rounded,
                              customIconId: customIcons[
                                  GoogleIconService.keyExploreAcademics],
                              isEditingIcon: _isCustomizingExplore,
                              onEditIcon: () => _pickIconFor(
                                GoogleIconService.keyExploreAcademics,
                                'Academics',
                              ),
                              onTap: _isCustomizingExplore
                                  ? () => _pickIconFor(
                                        GoogleIconService.keyExploreAcademics,
                                        'Academics',
                                      )
                                  : () => navigateOrPush(
                                        DesktopTab.academics,
                                        (_) => AcademicsScreen(
                                          universityId: _universityId,
                                        ),
                                      ),
                            ),
                            _DesktopHubCard(
                              title: 'Friends',
                              subtitle: 'Direct messages & links',
                              icon: Icons.people_outline_rounded,
                              customIconId: customIcons[
                                  GoogleIconService.keyExploreFriends],
                              isEditingIcon: _isCustomizingExplore,
                              onEditIcon: () => _pickIconFor(
                                GoogleIconService.keyExploreFriends,
                                'Friends',
                              ),
                              onTap: _isCustomizingExplore
                                  ? () => _pickIconFor(
                                        GoogleIconService.keyExploreFriends,
                                        'Friends',
                                      )
                                  : () => navigateOrPush(
                                        DesktopTab.friends,
                                        (_) => const FriendsScreen(),
                                      ),
                            ),
                            if (showAttendanceCard)
                              _DesktopHubCard(
                                title: 'Projects',
                                subtitle: 'Campus builds & showcases',
                                icon: Icons.rocket_launch_outlined,
                                customIconId: customIcons[
                                    GoogleIconService.keyExploreProjects],
                                isEditingIcon: _isCustomizingExplore,
                                onEditIcon: () => _pickIconFor(
                                  GoogleIconService.keyExploreProjects,
                                  'Projects',
                                ),
                                onTap: _isCustomizingExplore
                                    ? () => _pickIconFor(
                                          GoogleIconService.keyExploreProjects,
                                          'Projects',
                                        )
                                    : () => navigateOrPush(
                                          DesktopTab.projects,
                                          (_) => const ProjectsFeedScreen(),
                                        ),
                              ),
                          ],
                        );
                      },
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
}

class _ExploreCustomizeButton extends StatelessWidget {
  final bool isEditing;
  final VoidCallback onTap;

  const _ExploreCustomizeButton({
    required this.isEditing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: isEditing ? cs.primaryContainer : cs.surfaceContainer,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isEditing ? Icons.check_rounded : Icons.edit_outlined,
                size: 14,
                color: isEditing ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                isEditing ? 'Done' : 'Customize icons',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color:
                      isEditing ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopHubCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final String? customIconId;
  final bool isEditingIcon;
  final VoidCallback? onEditIcon;
  final bool showBadge;
  final VoidCallback onTap;

  const _DesktopHubCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    this.customIconId,
    this.isEditingIcon = false,
    this.onEditIcon,
    this.showBadge = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onEditIcon,
        borderRadius: BorderRadius.circular(20),
        hoverColor: cs.onSurface.withValues(alpha: 0.04),
        child: Ink(
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            border: isEditingIcon
                ? Border.all(color: cs.primary.withValues(alpha: 0.55), width: 1.2)
                : null,
          ),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: isEditingIcon
                          ? cs.primaryContainer
                          : cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Center(
                      child: OnlineGoogleIcon(
                        iconId: customIconId,
                        fallbackIcon: icon,
                        size: 20,
                        color: isEditingIcon
                            ? cs.onPrimaryContainer
                            : cs.primary,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (isEditingIcon)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.edit_rounded,
                            size: 12,
                            color: cs.onPrimaryContainer,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Icon',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (showBadge)
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        shape: BoxShape.circle,
                      ),
                    )
                  else
                    Icon(
                      Icons.arrow_outward_rounded,
                      size: 17,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                    ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    isEditingIcon ? 'Click to choose Google Icon' : subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: isEditingIcon ? cs.primary : cs.onSurfaceVariant,
                    ),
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

class _CampusChatDesktopCard extends StatelessWidget {
  final ValueChanged<String> onOpen;
  final String? customIconId;
  final bool isEditingIcon;
  final VoidCallback onEditIcon;

  const _CampusChatDesktopCard({
    required this.onOpen,
    this.customIconId,
    this.isEditingIcon = false,
    required this.onEditIcon,
  });

  @override
  Widget build(BuildContext context) {
    final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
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

        return StreamBuilder<bool>(
          stream: UniChatService().unreadStatusStream(uniId),
          initialData: false,
          builder: (context, snapshot) {
            final hasUnread = snapshot.data ?? false;
            return _DesktopHubCard(
              title: 'Campus Chat',
              subtitle: hasUnread ? 'New messages' : 'University community',
              icon: Icons.forum_outlined,
              customIconId: customIconId,
              isEditingIcon: isEditingIcon,
              onEditIcon: onEditIcon,
              showBadge: hasUnread,
              onTap: isEditingIcon ? onEditIcon : () => onOpen(uniId),
            );
          },
        );
      },
    );
  }
}

/// Primary stroke-free banner card modeled after Interceptor's Moodify card.
class _PrimaryBannerCard extends StatelessWidget {
  final IconData icon;
  final String? customIconId;
  final bool isEditingIcon;
  final String title;
  final String subtitle;
  final String? trailingValue;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _PrimaryBannerCard({
    required this.icon,
    this.customIconId,
    this.isEditingIcon = false,
    required this.title,
    required this.subtitle,
    this.trailingValue,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant.withValues(alpha: 0.65);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            border: isEditingIcon
                ? Border.all(
                    color: colorScheme.primary.withValues(alpha: 0.55),
                    width: 1.2,
                  )
                : null,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Row(
            children: [
              OnlineGoogleIcon(
                iconId: customIconId,
                fallbackIcon: icon,
                size: 24,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isEditingIcon ? 'Tap to pick a Google Icon' : subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: isEditingIcon ? colorScheme.primary : muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailingValue != null && !isEditingIcon) ...[
                const SizedBox(width: 12),
                Text(
                  trailingValue!,
                  style: GoogleFonts.inter(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 4),
              ],
              Icon(
                isEditingIcon
                    ? Icons.edit_rounded
                    : Icons.chevron_right_rounded,
                size: 20,
                color: isEditingIcon ? colorScheme.primary : muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Clean, stroke-free squared card modeled after Interceptor's _SquaredFolderCard.
class _SquaredHubCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final String? customIconId;
  final bool isEditingIcon;
  final bool showBadge;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _SquaredHubCard({
    required this.title,
    required this.icon,
    this.customIconId,
    this.isEditingIcon = false,
    this.showBadge = false,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            border: isEditingIcon
                ? Border.all(
                    color: colorScheme.primary.withValues(alpha: 0.55),
                    width: 1.2,
                  )
                : null,
          ),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  OnlineGoogleIcon(
                    iconId: customIconId,
                    fallbackIcon: icon,
                    size: 18,
                    color: isEditingIcon
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                        color: colorScheme.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (isEditingIcon)
                    Icon(
                      Icons.edit_rounded,
                      size: 15,
                      color: colorScheme.primary,
                    )
                  else if (showBadge)
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: colorScheme.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
              Expanded(
                child: Center(
                  child: OnlineGoogleIcon(
                    iconId: customIconId,
                    fallbackIcon: icon,
                    size: 76,
                    color: isEditingIcon
                        ? colorScheme.primary.withValues(alpha: 0.5)
                        : colorScheme.onSurfaceVariant.withValues(alpha: 0.35),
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

/// Campus Chat squared card with live unread stream indicator.
class _CampusChatSquaredCard extends StatelessWidget {
  final String? customIconId;
  final bool isEditingIcon;
  final VoidCallback onEditIcon;

  const _CampusChatSquaredCard({
    this.customIconId,
    this.isEditingIcon = false,
    required this.onEditIcon,
  });

  @override
  Widget build(BuildContext context) {
    final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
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

        return StreamBuilder<bool>(
          stream: UniChatService().unreadStatusStream(uniId),
          initialData: false,
          builder: (context, snapshot) {
            final hasUnread = snapshot.data ?? false;
            return _SquaredHubCard(
              title: 'Campus Chat',
              icon: Icons.forum_outlined,
              customIconId: customIconId,
              isEditingIcon: isEditingIcon,
              showBadge: hasUnread,
              onLongPress: onEditIcon,
              onTap: isEditingIcon
                  ? onEditIcon
                  : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => UniChatScreen(universityId: uniId),
                        ),
                      ),
            );
          },
        );
      },
    );
  }
}
