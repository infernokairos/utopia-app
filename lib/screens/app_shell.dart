import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../providers/delve_controller.dart';
import '../services/app_update_service.dart';
import '../services/attendance_card_tip_service.dart';
import '../services/chat_service.dart';
import '../services/follow_service.dart';
import '../services/notification_service.dart';
import '../services/quick_auth_service.dart';
import '../services/rate_app_service.dart';
import '../services/uni_chat_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/link_google_account_dialog.dart';
import 'academics_screen.dart';
import 'attendance_screen.dart';
import 'delve/delve_shell.dart';
import 'event_notifications_screen.dart';
import 'focus_screen.dart';
import 'friends_screen.dart';
import 'people_screen.dart';
import 'profile_screen.dart';
import 'saved_files_screen.dart';
import 'timetable_screen.dart';
import 'uni_chat_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  static bool _sessionCounted = false;

  static void resetSession() {
    _sessionCounted = false;
    AttendanceCardTipService.instance.resetSession();
  }

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  late final PageController _pageController;

  // PC desktop workspace state
  DesktopTab _desktopTab = DesktopTab.home;
  bool _sidebarCollapsed = false;
  final Set<DesktopTab> _visitedDesktopTabs = {DesktopTab.home};
  final Map<DesktopTab, GlobalKey<NavigatorState>> _desktopNavKeys = {
    for (final tab in DesktopTab.values) tab: GlobalKey<NavigatorState>(),
  };
  final FollowService _followService = FollowService();
  bool Function()? _academicsBackHandler;
  bool Function()? _savedFilesBackHandler;

  final List<Widget?> _screens = [
    const FocusScreen(),
    null,
    null,
    null,
    null,
  ];

  Widget _getScreen(int index) {
    if (_screens[index] == null) {
      switch (index) {
        case 1:
          _screens[index] = AcademicsScreen(
            universityId: U.cachedUniversityId.isNotEmpty
                ? U.cachedUniversityId
                : null,
            onRegisterBackHandler: (handler) {
              _academicsBackHandler = handler;
            },
          );
          break;
        case 2:
          _screens[index] = const PeopleScreen();
          break;
        case 3:
          _screens[index] = FriendsScreen(
            showBackButton: false,
            onBrowsePeople: () => _setIndex(2),
          );
          break;
        case 4:
          _screens[index] = const ProfileScreen();
          break;
      }
    }
    return _screens[index]!;
  }

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _index);
    _syncCreatedAt(); // backfill join date for existing logged-in users
    unawaited(QuickAuthService.instance.ensureCredentialsForCurrentUser());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      var shownDialog = false;
      if (mounted) {
        shownDialog = await AppUpdateService.checkForUpdate(context);
      }
      if (mounted) {
        final shownLinkPopup = await _checkQuickLinkPopup();
        if (mounted && !shownDialog && !shownLinkPopup) {
          final shownSharePopup = await _checkPopupEvent();
          if (mounted && !shownSharePopup) {
            await RateAppService.instance.maybeShowRateDialog(context);
          }
        }
      }
    });
  }

  Future<bool> _checkQuickLinkPopup() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return false;
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      final userData = doc.data();
      if (!QuickAuthService.isQuickOnlyAccount(user, userData)) {
        return false;
      }
      if (QuickAuthService.isTempQuickAccountExpired(user, userData)) {
        unawaited(QuickAuthService.instance.cleanupExpiredSelfAndSignOut());
        return true;
      }
      if (!mounted) return false;
      await LinkGoogleAccountDialog.show(
        context,
        isTempAccount: QuickAuthService.isTempQuickAccount(user, userData),
        expiresAt: QuickAuthService.quickExpiresAt(userData),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Writes the real Firebase Auth account-creation date to Firestore once,
  /// so other users can see this user's true join date on their public profile.
  /// Runs on every app open — always uses Auth metadata (ground truth), so it
  /// also self-corrects anyone who previously got a wrong timestamp.
  Future<void> _syncCreatedAt() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final joinDate = user.metadata.creationTime;
      if (joinDate == null) return;
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set(
        {'createdAt': Timestamp.fromDate(joinDate)},
        SetOptions(merge: true),
      );
    } catch (_) {}
  }

  Future<bool> _checkPopupEvent() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      if (!AppShell._sessionCounted) {
        AppShell._sessionCounted = true;
        final currentCount = prefs.getInt('app_open_count') ?? 0;
        await prefs.setInt('app_open_count', currentCount + 1);
      }

      final openCount = prefs.getInt('app_open_count') ?? 0;
      if (openCount < 2) {
        return false;
      }

      final doc = await FirebaseFirestore.instance
          .collection('config')
          .doc('app_config')
          .get();

      final eventId = doc.data()?['popup_event_id'] as String?;
      if (eventId != null && eventId.isNotEmpty) {
        final lastSeen = prefs.getString('last_seen_popup_event_id');
        if (lastSeen != eventId) {
          if (mounted) {
            await showDialog(
              context: context,
              barrierDismissible: true,
              builder: (_) => const _ShareUtopiaDialog(),
            );
            await prefs.setString('last_seen_popup_event_id', eventId);
            return true;
          }
        }
      }
    } catch (e) {
      // Ignore errors silently
    }
    return false;
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _setIndex(int nextIndex) {
    HapticFeedback.lightImpact();
    if (nextIndex == _index) {
      return;
    }
    setState(() => _index = nextIndex);
    if (_pageController.hasClients) {
      _pageController.jumpToPage(nextIndex);
    }
  }

  void _selectDesktopTab(DesktopTab tab) {
    HapticFeedback.selectionClick();
    FocusManager.instance.primaryFocus?.unfocus();
    if (tab == DesktopTab.home) {
      unawaited(NotificationService.refreshInAppNotificationCount());
    }
    if (_desktopTab == tab) {
      _desktopNavKeys[tab]?.currentState?.popUntil((r) => r.isFirst);
      return;
    }
    setState(() {
      _desktopTab = tab;
      _visitedDesktopTabs.add(tab);
    });
  }

  Widget _buildDesktopTabRoot(DesktopTab tab, String uniId) {
    return switch (tab) {
      DesktopTab.home => const FocusScreen(),
      DesktopTab.attendance => const AttendanceScreen(),
      DesktopTab.timetable => const TimetableScreen(),
      DesktopTab.campusChat => UniChatScreen(universityId: uniId),
      DesktopTab.savedFiles => SavedFilesScreen(
        onRegisterBackHandler: (handler) {
          _savedFilesBackHandler = handler;
        },
      ),
      DesktopTab.academics => AcademicsScreen(
        universityId: uniId,
        onRegisterBackHandler: (handler) {
          _academicsBackHandler = handler;
        },
      ),
      DesktopTab.friends => const FriendsScreen(showBackButton: false),
      DesktopTab.delve => const DelveShell(),
      DesktopTab.people => const PeopleScreen(),
      DesktopTab.notifications => const EventNotificationsScreen(),
      DesktopTab.profile => const ProfileScreen(showBackButton: false),
    };
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppTheme>(
      valueListenable: appThemeNotifier,
      builder: (context, theme, _) {
        final cs = theme.colorScheme;
        final isDark = theme.isDark;
        final screenWidth = MediaQuery.sizeOf(context).width;
        final isDesktop = screenWidth >= kDesktopBreakpoint;

        final systemUiStyle = SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: cs.surfaceContainerLow,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarContrastEnforced: false,
        );

        if (isDesktop) {
          return _buildDesktopShell(
            cs: cs,
            screenWidth: screenWidth,
            systemUiStyle: systemUiStyle,
          );
        }

        // Mobile layout (< 900dp) — kept completely intact
        Widget wrapPage(Widget child) {
          return _KeepAliveWrapper(child: child);
        }

        return PopScope(
          canPop: _index == 0,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _index != 0) {
              if (_index == 1 && (_academicsBackHandler?.call() ?? false)) {
                return;
              }
              FocusManager.instance.primaryFocus?.unfocus();
              _setIndex(0);
            }
          },
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: systemUiStyle,
            child: Builder(
              builder: (context) => Scaffold(
                backgroundColor:
                    Theme.of(context).colorScheme.surfaceContainerLowest,
                extendBody: false,
                body: Column(
                  children: [
                    _QuickLinkStatusStrip(
                      onLinkTap: () => unawaited(runLinkOrTransferGoogleFlow(context)),
                    ),
                    Expanded(
                      child: PageView(
                        controller: _pageController,
                        onPageChanged: (index) {
                          if (_index != index) {
                            setState(() => _index = index);
                          }
                        },
                        physics: const ClampingScrollPhysics(),
                        children: [
                          TickerMode(
                            enabled: _index == 0,
                            child: wrapPage(_getScreen(0)),
                          ),
                          wrapPage(_getScreen(1)),
                          wrapPage(_getScreen(2)),
                          wrapPage(_getScreen(3)),
                          wrapPage(_getScreen(4)),
                        ],
                      ),
                    ),
                  ],
                ),
                bottomNavigationBar: _SharpBottomNavBar(
                  currentIndex: _index,
                  onTap: _setIndex,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDesktopShell({
    required ColorScheme cs,
    required double screenWidth,
    required SystemUiOverlayStyle systemUiStyle,
  }) {
    final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final effectiveCompact = _sidebarCollapsed || screenWidth < 1120;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = _desktopNavKeys[_desktopTab]?.currentState;
        if (nav != null && nav.canPop()) {
          await nav.maybePop();
          return;
        }
        if (_desktopTab == DesktopTab.academics &&
            (_academicsBackHandler?.call() ?? false)) {
          return;
        }
        if (_desktopTab == DesktopTab.savedFiles &&
            (_savedFilesBackHandler?.call() ?? false)) {
          return;
        }
        if (_desktopTab != DesktopTab.home) {
          _selectDesktopTab(DesktopTab.home);
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemUiStyle,
        child: DesktopShellScope(
          activeTab: _desktopTab,
          onSelectTab: _selectDesktopTab,
          child: Builder(
            builder: (context) => Scaffold(
              backgroundColor:
                  Theme.of(context).colorScheme.surfaceContainerLowest,
              body: ValueListenableBuilder<int>(
              valueListenable: U.universityNotifier,
              builder: (context, _, _) {
                return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: currentUid.isNotEmpty
                      ? FirebaseFirestore.instance
                          .collection('users')
                          .doc(currentUid)
                          .snapshots()
                      : const Stream.empty(),
                  builder: (context, userSnap) {
                    final userData = userSnap.data?.data() ?? const {};
                    final liveUniId =
                        (userData['selectedUniversityId'] as String? ?? '')
                            .trim();
                    final liveUniName = (userData['universityName'] as String? ??
                            userData['university'] as String? ??
                            '')
                        .trim();
                    final uniId = liveUniId.isNotEmpty
                        ? liveUniId
                        : (U.cachedUniversityId.isNotEmpty
                            ? U.cachedUniversityId
                            : 'support');
                    final uniName = liveUniName.isNotEmpty
                        ? liveUniName
                        : U.cachedUniversityName;
                    final hasSelectedUniversity =
                        liveUniId.isNotEmpty ||
                        U.cachedUniversityId.isNotEmpty ||
                        uniName.isNotEmpty;
                    final showAttendance = !hasSelectedUniversity ||
                        U.isAdityaCollege(uniId, uniName);

                    return Row(
                      children: [
                        _DesktopSidebar(
                          activeTab: _desktopTab,
                          compact: effectiveCompact,
                          canToggleCollapse: screenWidth >= 1120,
                          onToggleCollapse: () {
                            HapticFeedback.selectionClick();
                            setState(
                              () => _sidebarCollapsed = !_sidebarCollapsed,
                            );
                          },
                          onSelectTab: _selectDesktopTab,
                          showAttendance: showAttendance,
                          universityId: uniId,
                          currentUid: currentUid,
                          userData: userData,
                          followService: _followService,
                        ),
                        Expanded(
                          child: Column(
                            children: [
                              QuickLinkGoogleBanner(
                                user: FirebaseAuth.instance.currentUser,
                                userData: userData,
                                onLinkTap: () => unawaited(
                                  runLinkOrTransferGoogleFlow(context),
                                ),
                              ),
                              Expanded(
                                child: IndexedStack(
                                  index: _desktopTab.index,
                                  children: [
                                    for (final tab in DesktopTab.values)
                                      _visitedDesktopTabs.contains(tab)
                                          ? TickerMode(
                                              enabled:
                                                  tab != DesktopTab.home ||
                                                  _desktopTab == DesktopTab.home,
                                              child: Navigator(
                                                key: _desktopNavKeys[tab],
                                                onGenerateRoute: (_) =>
                                                    MaterialPageRoute<void>(
                                                  builder: (_) => _buildDesktopTabRoot(
                                                    tab,
                                                    uniId,
                                                  ),
                                                ),
                                              ),
                                            )
                                          : const SizedBox.shrink(),
                                  ],
                                ),
                              ),
                            ],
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
      ),
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.activeTab,
    required this.compact,
    required this.canToggleCollapse,
    required this.onToggleCollapse,
    required this.onSelectTab,
    required this.showAttendance,
    required this.universityId,
    required this.currentUid,
    required this.userData,
    required this.followService,
  });

  final DesktopTab activeTab;
  final bool compact;
  final bool canToggleCollapse;
  final VoidCallback onToggleCollapse;
  final ValueChanged<DesktopTab> onSelectTab;
  final bool showAttendance;
  final String universityId;
  final String currentUid;
  final Map<String, dynamic> userData;
  final FollowService followService;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final authUser = FirebaseAuth.instance.currentUser;
    final displayName = UtopiaApp.sanitizeDisplayName(
      (userData['displayName'] as String?) ?? authUser?.displayName,
    );
    final rawPhoto = (userData['photoUrl'] as String?)?.trim();
    final photoUrl = (rawPhoto != null && rawPhoto.isNotEmpty)
        ? rawPhoto
        : authUser?.photoURL;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: compact ? 74 : 232,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(
          right: BorderSide(
            color: cs.outlineVariant.withValues(alpha: 0.25),
            width: 1,
          ),
        ),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Brand + Collapse Control
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 12 : 20,
                20,
                compact ? 12 : 12,
                16,
              ),
              child: compact
                  ? Center(
                      child: InkWell(
                        onTap: () => onSelectTab(DesktopTab.home),
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Text.rich(
                            TextSpan(
                              text: 'u',
                              style: GoogleFonts.inter(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.8,
                                color: cs.onSurface,
                              ),
                              children: [
                                TextSpan(
                                  text: '.',
                                  style: TextStyle(color: cs.primary),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: () => onSelectTab(DesktopTab.home),
                            behavior: HitTestBehavior.opaque,
                            child: Text.rich(
                              TextSpan(
                                text: 'utopia',
                                style: GoogleFonts.inter(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -1.0,
                                  color: cs.onSurface,
                                ),
                                children: [
                                  TextSpan(
                                    text: '.',
                                    style: TextStyle(color: cs.primary),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                            ),
                          ),
                        ),
                        if (canToggleCollapse)
                          IconButton(
                            onPressed: onToggleCollapse,
                            tooltip: 'Collapse sidebar',
                            icon: const Icon(
                              Icons.keyboard_double_arrow_left_rounded,
                              size: 19,
                            ),
                            color: cs.onSurfaceVariant,
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
            ),

            if (compact && canToggleCollapse)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Center(
                  child: IconButton(
                    onPressed: onToggleCollapse,
                    tooltip: 'Expand sidebar',
                    icon: const Icon(
                      Icons.keyboard_double_arrow_right_rounded,
                      size: 19,
                    ),
                    color: cs.onSurfaceVariant,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),

            // Primary Navigation
            Expanded(
              child: ListView(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 10 : 12,
                  vertical: 4,
                ),
                children: [
                  _SidebarItem(
                    label: 'Home',
                    icon: Icons.home_outlined,
                    activeIcon: Icons.home_rounded,
                    selected: activeTab == DesktopTab.home,
                    compact: compact,
                    onTap: () => onSelectTab(DesktopTab.home),
                  ),
                  if (showAttendance)
                    _SidebarItem(
                      label: 'Attendance',
                      icon: Icons.donut_large_outlined,
                      activeIcon: Icons.donut_large_rounded,
                      selected: activeTab == DesktopTab.attendance,
                      compact: compact,
                      onTap: () => onSelectTab(DesktopTab.attendance),
                    ),
                  _SidebarItem(
                    label: 'Timetable',
                    icon: Icons.calendar_view_week_outlined,
                    activeIcon: Icons.calendar_view_week_rounded,
                    selected: activeTab == DesktopTab.timetable,
                    compact: compact,
                    onTap: () => onSelectTab(DesktopTab.timetable),
                  ),
                  StreamBuilder<bool>(
                    stream: UniChatService().unreadStatusStream(universityId),
                    initialData: false,
                    builder: (context, snap) {
                      final hasUnread = snap.data ?? false;
                      return _SidebarItem(
                        label: 'Campus Chat',
                        icon: Icons.forum_outlined,
                        activeIcon: Icons.forum_rounded,
                        selected: activeTab == DesktopTab.campusChat,
                        compact: compact,
                        showDot: hasUnread,
                        dotColor: kUnreadMessageDotColor,
                        onTap: () => onSelectTab(DesktopTab.campusChat),
                      );
                    },
                  ),
                  _SidebarItem(
                    label: 'Saved Files',
                    icon: Icons.folder_copy_outlined,
                    activeIcon: Icons.folder_copy_rounded,
                    selected: activeTab == DesktopTab.savedFiles,
                    compact: compact,
                    onTap: () => onSelectTab(DesktopTab.savedFiles),
                  ),
                  _SidebarItem(
                    label: 'Academics',
                    icon: Icons.book_outlined,
                    activeIcon: Icons.book_rounded,
                    selected: activeTab == DesktopTab.academics,
                    compact: compact,
                    onTap: () => onSelectTab(DesktopTab.academics),
                  ),
                  StreamBuilder<int>(
                    stream: currentUid.isNotEmpty
                        ? followService.pendingRequestsCountStream(currentUid)
                        : const Stream.empty(),
                    initialData: 0,
                    builder: (context, snap) {
                      final count = snap.data ?? 0;
                      return _SidebarItem(
                        label: 'Friends',
                        icon: Icons.favorite_border_rounded,
                        activeIcon: Icons.favorite_rounded,
                        selected: activeTab == DesktopTab.friends,
                        compact: compact,
                        badgeCount: count,
                        onTap: () => onSelectTab(DesktopTab.friends),
                      );
                    },
                  ),
                  ListenableBuilder(
                    listenable: DelveController.instance,
                    builder: (context, _) => _SidebarItem(
                      label: 'Delve',
                      icon: Icons.style_outlined,
                      activeIcon: Icons.style_rounded,
                      selected: activeTab == DesktopTab.delve,
                      compact: compact,
                      badgeText: DelveController.instance.isNewBadgeVisible
                          ? 'NEW'
                          : null,
                      onTap: () => onSelectTab(DesktopTab.delve),
                    ),
                  ),
                  _SidebarItem(
                    label: 'People',
                    icon: Icons.people_outline_rounded,
                    activeIcon: Icons.people_rounded,
                    selected: activeTab == DesktopTab.people,
                    compact: compact,
                    onTap: () => onSelectTab(DesktopTab.people),
                  ),
                ],
              ),
            ),

            // Bottom Utilities (Notifications & Profile)
            Divider(
              height: 1,
              thickness: 1,
              indent: compact ? 14 : 18,
              endIndent: compact ? 14 : 18,
              color: cs.outlineVariant.withValues(alpha: 0.22),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 10 : 12,
                10,
                compact ? 10 : 12,
                14,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SidebarItem(
                    label: 'Notifications',
                    icon: Icons.notifications_none_rounded,
                    activeIcon: Icons.notifications_rounded,
                    selected: activeTab == DesktopTab.notifications,
                    compact: compact,
                    onTap: () => onSelectTab(DesktopTab.notifications),
                  ),
                  const SizedBox(height: 4),
                  _SidebarProfileTile(
                    displayName: displayName,
                    photoUrl: photoUrl,
                    selected: activeTab == DesktopTab.profile,
                    compact: compact,
                    onTap: () => onSelectTab(DesktopTab.profile),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.selected,
    required this.compact,
    required this.onTap,
    this.showDot = false,
    this.dotColor,
    this.badgeCount = 0,
    this.badgeText,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;
  final bool showDot;
  final Color? dotColor;
  final int badgeCount;
  final String? badgeText;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = selected ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    final hasBadgeText = badgeText != null && badgeText!.isNotEmpty;
    final iconWidget = Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(selected ? activeIcon : icon, size: 20, color: fg),
        if (compact && (showDot || badgeCount > 0 || hasBadgeText))
          Positioned(
            right: -3,
            top: -3,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: showDot ? (dotColor ?? cs.primary) : cs.primary,
                shape: BoxShape.circle,
              ),
            ),
          ),
      ],
    );

    final tile = Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          hoverColor: cs.onSurface.withValues(alpha: 0.04),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 0 : 14,
              vertical: 10,
            ),
            decoration: BoxDecoration(
              color: selected ? cs.primaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: compact
                ? Center(child: iconWidget)
                : Row(
                    children: [
                      iconWidget,
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            fontWeight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                            letterSpacing: -0.1,
                            color: selected ? cs.onPrimaryContainer : cs.onSurface,
                          ),
                        ),
                      ),
                      if (hasBadgeText)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primary,
                            borderRadius: M3Shapes.fullRadius,
                          ),
                          child: Text(
                            badgeText!,
                            style: GoogleFonts.inter(
                              color: cs.onPrimary,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                        )
                      else if (badgeCount > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primary,
                            borderRadius: M3Shapes.fullRadius,
                          ),
                          child: Text(
                            badgeCount > 9 ? '9+' : '$badgeCount',
                            style: GoogleFonts.inter(
                              color: cs.onPrimary,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        )
                      else if (showDot)
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: dotColor ?? cs.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );

    return compact ? Tooltip(message: label, child: tile) : tile;
  }
}

class _SidebarProfileTile extends StatelessWidget {
  const _SidebarProfileTile({
    required this.displayName,
    required this.photoUrl,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final String displayName;
  final String? photoUrl;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final avatar = CircleAvatar(
      radius: 14,
      backgroundColor: selected ? cs.primary : cs.primaryContainer,
      backgroundImage: (photoUrl != null && photoUrl!.isNotEmpty)
          ? CachedNetworkImageProvider(photoUrl!)
          : null,
      child: (photoUrl == null || photoUrl!.isEmpty)
          ? Text(
              displayName.isNotEmpty ? displayName[0].toUpperCase() : 'U',
              style: GoogleFonts.inter(
                color: selected ? cs.onPrimary : cs.onPrimaryContainer,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            )
          : null,
    );

    final tile = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        hoverColor: cs.onSurface.withValues(alpha: 0.04),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 0 : 12,
            vertical: 9,
          ),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: compact
              ? Center(child: avatar)
              : Row(
                  children: [
                    avatar,
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: selected
                                  ? cs.onPrimaryContainer
                                  : cs.onSurface,
                            ),
                          ),
                          Text(
                            'Profile & settings',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: selected
                                  ? cs.onPrimaryContainer.withValues(alpha: 0.78)
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );

    return compact ? Tooltip(message: 'Profile', child: tile) : tile;
  }
}

/// Standard sharp rectangular bottom navigation bar with icon background highlight.
class _SharpBottomNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const _SharpBottomNavBar({
    required this.currentIndex,
    required this.onTap,
  });

  static const _items = [
    (
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
      label: 'Home',
    ),
    (
      icon: Icons.book_outlined,
      activeIcon: Icons.book_rounded,
      label: 'Academics',
    ),
    (
      icon: Icons.people_outline_rounded,
      activeIcon: Icons.people_rounded,
      label: 'People',
    ),
    (
      icon: Icons.favorite_border_rounded,
      activeIcon: Icons.favorite_rounded,
      label: 'Friends',
    ),
    (
      icon: Icons.person_outline_rounded,
      activeIcon: Icons.person_rounded,
      label: 'Profile',
    ),
  ];

  @override
  Widget build(BuildContext context) {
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
          height: 56,
          child: Row(
            children: List.generate(_items.length, (i) {
              final item = _items[i];
              final isActive = i == currentIndex;

              return Expanded(
                child: Semantics(
                  label: item.label,
                  button: true,
                  selected: isActive,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onTap(i),
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        width: isActive ? 54 : 36,
                        height: 32,
                        decoration: BoxDecoration(
                          color: isActive
                              ? cs.primaryContainer
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Center(
                          child: i == 3
                              ? _FriendsNavIcon(
                                  icon: isActive
                                      ? item.activeIcon
                                      : item.icon,
                                  color: isActive
                                      ? cs.onPrimaryContainer
                                      : cs.onSurfaceVariant,
                                )
                              : Icon(
                                  isActive ? item.activeIcon : item.icon,
                                  size: 22,
                                  color: isActive
                                      ? cs.onPrimaryContainer
                                      : cs.onSurfaceVariant,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

class _FriendsNavIcon extends StatelessWidget {
  const _FriendsNavIcon({
    required this.icon,
    required this.color,
  });

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    String uid = '';
    try {
      uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {}

    if (uid.isEmpty) {
      return Icon(icon, size: 21, color: color);
    }

    return StreamBuilder<int>(
      stream: ChatService().unreadCountStream(),
      initialData: 0,
      builder: (context, unreadSnap) {
        final unread = unreadSnap.data ?? 0;
        return StreamBuilder<int>(
          stream: FollowService().pendingRequestsCountStream(uid),
          initialData: 0,
          builder: (context, reqSnap) {
            final pending = reqSnap.data ?? 0;
            final showDot = unread > 0 || pending > 0;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(icon, size: 21, color: color),
                if (showDot)
                  Positioned(
                    right: -3,
                    top: -2,
                    child: Container(
                      width: 7.5,
                      height: 7.5,
                      decoration: BoxDecoration(
                        color: unread > 0
                            ? kUnreadMessageDotColor
                            : cs.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _KeepAliveWrapper extends StatefulWidget {
  final Widget child;
  const _KeepAliveWrapper({required this.child});

  @override
  State<_KeepAliveWrapper> createState() => _KeepAliveWrapperState();
}

class _KeepAliveWrapperState extends State<_KeepAliveWrapper>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Interceptor-style tonal Share UTOPIA dialog with one-tap link copy and native share.
class _ShareUtopiaDialog extends StatefulWidget {
  const _ShareUtopiaDialog();

  @override
  State<_ShareUtopiaDialog> createState() => _ShareUtopiaDialogState();
}

class _ShareUtopiaDialogState extends State<_ShareUtopiaDialog> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyLink() async {
    HapticFeedback.lightImpact();
    await Clipboard.setData(
      const ClipboardData(text: AppUpdateService.defaultStoreUrl),
    );
    if (!mounted) return;
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
  }

  void _shareApp() {
    HapticFeedback.lightImpact();
    SharePlus.instance.share(
      ShareParams(text: AppUpdateService.defaultStoreUrl),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final displayUrl = AppUpdateService.defaultStoreUrl.replaceFirst(
      'https://',
      '',
    );

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: M3Shapes.extraLargeRadius,
          ),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.ios_share_rounded,
                      color: cs.onPrimaryContainer,
                      size: 20,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    child: Text.rich(
                      TextSpan(
                        text: 'utopia',
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                        children: [
                          TextSpan(
                            text: '.',
                            style: TextStyle(color: cs.primary),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text.rich(
                TextSpan(
                  text: 'share utopia',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 25,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.9,
                  ),
                  children: [
                    TextSpan(
                      text: '.',
                      style: TextStyle(color: cs.primary),
                    ),
                  ],
                ),
                maxLines: 1,
              ),
              const SizedBox(height: 8),
              Text(
                'Invite friends on campus to UTOPIA — attendance, academics, events, and chats in one place.',
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 13.5,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 18),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _copyLink,
                  borderRadius: BorderRadius.circular(14),
                  child: Ink(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _copied ? Icons.check_rounded : Icons.link_rounded,
                          size: 18,
                          color: _copied ? cs.primary : cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _copied ? 'Link copied to clipboard' : displayUrl,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              color: _copied ? cs.onSurface : cs.onSurfaceVariant,
                              fontSize: 12.5,
                              fontWeight: _copied
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _copied ? 'Copied' : 'Copy',
                          style: GoogleFonts.inter(
                            color: cs.primary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.surfaceContainerHighest,
                        foregroundColor: cs.onSurface,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        Navigator.pop(context);
                      },
                      child: Text(
                        'Later',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.primary,
                        foregroundColor: cs.onPrimary,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _shareApp,
                      icon: const Icon(Icons.arrow_outward_rounded, size: 17),
                      label: Text(
                        'Share app',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        )
            .animate()
            .fadeIn(duration: 200.ms, curve: M3Motion.emphasizedDecelerate)
            .scale(
              begin: const Offset(0.96, 0.96),
              end: const Offset(1.0, 1.0),
              duration: 240.ms,
              curve: M3Motion.emphasizedDecelerate,
            ),
      ),
    );
  }
}

class _QuickLinkStatusStrip extends StatelessWidget {
  const _QuickLinkStatusStrip({required this.onLinkTap});

  final VoidCallback onLinkTap;

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const SizedBox.shrink();

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        final userData = snapshot.data?.data();
        if (!QuickAuthService.isQuickOnlyAccount(user, userData)) {
          return const SizedBox.shrink();
        }
        return SafeArea(
          bottom: false,
          child: QuickLinkGoogleBanner(
            user: user,
            userData: userData,
            onLinkTap: onLinkTap,
          ),
        );
      },
    );
  }
}
