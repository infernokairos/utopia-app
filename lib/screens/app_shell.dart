import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:share_plus/share_plus.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../services/app_update_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import 'focus_screen.dart';
import 'people_screen.dart';
import 'profile_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  static bool _sessionCounted = false;

  static void resetSession() {
    _sessionCounted = false;
  }

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  late final PageController _pageController;

  final List<Widget?> _screens = [
    const FocusScreen(),
    null,
    null,
  ];

  Widget _getScreen(int index) {
    if (_screens[index] == null) {
      switch (index) {
        case 1:
          _screens[index] = const PeopleScreen();
          break;
        case 2:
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
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) {
        await AppUpdateService.checkForUpdate(context);
      }
      if (mounted) {
        _checkPopupEvent();
      }
    });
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

  Future<void> _checkPopupEvent() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      if (!AppShell._sessionCounted) {
        AppShell._sessionCounted = true;
        final currentCount = prefs.getInt('app_open_count') ?? 0;
        await prefs.setInt('app_open_count', currentCount + 1);
      }

      final openCount = prefs.getInt('app_open_count') ?? 0;
      if (openCount < 2) {
        return;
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
          }
        }
      }
    } catch (e) {
      // Ignore errors silently
    }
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

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppTheme>(
      valueListenable: appThemeNotifier,
      builder: (context, theme, _) {
        final cs = theme.colorScheme;
        final isDark = theme.isDark;
        final screenWidth = MediaQuery.sizeOf(context).width;
        final isDesktopWeb = kIsWeb || screenWidth > 768;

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

        Widget wrapPage(Widget child) {
          return _KeepAliveWrapper(
            child: isDesktopWeb
                ? Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 960),
                      child: child,
                    ),
                  )
                : child,
          );
        }

        return PopScope(
          canPop: _index == 0,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _index != 0) {
              FocusManager.instance.primaryFocus?.unfocus();
              _setIndex(0);
            }
          },
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: systemUiStyle,
            child: Scaffold(
              backgroundColor: cs.surfaceContainerLowest,
              extendBody: false,
              body: PageView(
                controller: _pageController,
                onPageChanged: (index) {
                  if (_index != index) {
                    setState(() => _index = index);
                  }
                },
                physics: const ClampingScrollPhysics(),
                children: [
                  wrapPage(_getScreen(0)),
                  wrapPage(_getScreen(1)),
                  wrapPage(_getScreen(2)),
                ],
              ),
              bottomNavigationBar: _SharpBottomNavBar(
                currentIndex: _index,
                onTap: _setIndex,
              ),
            ),
          ),
        );
      },
    );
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
      icon: Icons.groups_outlined,
      activeIcon: Icons.groups_rounded,
      label: 'People',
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
          height: 68,
          child: Row(
            children: List.generate(_items.length, (i) {
              final item = _items[i];
              final isActive = i == currentIndex;

              return Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onTap(i),
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          width: isActive ? 58 : 36,
                          height: 32,
                          decoration: BoxDecoration(
                            color: isActive
                                ? cs.primaryContainer
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Center(
                            child: Icon(
                              isActive ? item.activeIcon : item.icon,
                              size: 22,
                              color: isActive
                                  ? cs.onPrimaryContainer
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight:
                                isActive ? FontWeight.w600 : FontWeight.w500,
                            color: isActive
                                ? cs.onSurface
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ],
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
