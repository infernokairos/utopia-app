import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../providers/delve_controller.dart';
import '../../widgets/delve/delve_how_to_play_dialog.dart';
import '../../widgets/delve/delve_logo.dart';
import '../../widgets/delve/delve_nav_bar.dart';
import '../../widgets/desktop_shell_scope.dart';
import 'delve_add_word_screen.dart';
import 'delve_deck_detail_screen.dart';
import 'delve_decks_screen.dart';
import 'delve_settings_screen.dart';
import 'delve_today_screen.dart';

/// Responsive Delve workspace integrated into Utopia:
/// - Desktop/PC (>= 900px): Clean top tab bar (Today, Decks, New Slip, Archive, Settings)
///   that harmonizes with Utopia's desktop sidebar without double-sidebars.
/// - Mobile (< 900px): Floating glassmorphic bottom bar (Today, Decks, New Slip) +
///   quick header icons for Reminders, Archive, and Settings.
class DelveShell extends StatefulWidget {
  final DelveController? controller;

  const DelveShell({super.key, this.controller});

  static int _activeInstances = 0;
  static bool get isOpen => _activeInstances > 0;

  @override
  State<DelveShell> createState() => _DelveShellState();
}

class _DelveShellState extends State<DelveShell> with WidgetsBindingObserver {
  DelveController get _ctrl => widget.controller ?? DelveController.instance;
  bool _checkedInitialHowToPlay = false;

  @override
  void initState() {
    super.initState();
    DelveShell._activeInstances++;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_ctrl.applyMissedDayResets());
      if (_ctrl.isSignedIn) {
        unawaited(_ctrl.syncWithCloud());
      }
      unawaited(_maybeShowHowToPlayOnFirstOpen());
    });
  }

  Future<void> _maybeShowHowToPlayOnFirstOpen() async {
    if (_checkedInitialHowToPlay) return;
    _checkedInitialHowToPlay = true;
    final shouldShow = await _ctrl.shouldShowInitialHowToPlay();
    if (!mounted || !shouldShow) return;
    await _ctrl.markHowToPlaySeen();
    if (!mounted) return;
    await showDelveHowToPlayDialog(context);
  }

  @override
  void dispose() {
    DelveShell._activeInstances = math.max(0, DelveShell._activeInstances - 1);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_ctrl.applyMissedDayResets());
      if (_ctrl.isSignedIn) {
        unawaited(_ctrl.syncWithCloud());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDesktop = isDesktopLayout(context);

    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        final currentTab = _ctrl.currentTab;
        final state = _ctrl.state;
        final now = DateTime.now();

        if (isDesktop) {
          final activeIndex = currentTab.clamp(0, 4);
          final dueDeck = state.todayDueDeck(now);
          final dueDeckCount =
              dueDeck == null ? 0 : state.slipsInPacket(dueDeck.id).length;
          final totalDueToday =
              dueDeckCount + state.remainingArchiveDrawSlips.length;
          final totalDecks = state.packets
              .where((p) => p.isOpen || state.slipsInPacket(p.id).isNotEmpty)
              .length;
          final archiveCount = state.archivedSlips.length;

          return Scaffold(
            backgroundColor: cs.surfaceContainerLowest,
            body: SafeArea(
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(28, 16, 28, 12),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLowest,
                      border: Border(
                        bottom: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.22),
                          width: 0.8,
                        ),
                      ),
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1120),
                        child: Row(
                          children: [
                            if (Navigator.canPop(context)) ...[
                              IconButton(
                                tooltip: 'Back',
                                onPressed: () => Navigator.of(context).pop(),
                                icon: const Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    size: 18),
                                style: IconButton.styleFrom(
                                  backgroundColor: cs.surfaceContainer,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                            ],
                            const DelveLogo(size: 28),
                            const SizedBox(width: 10),
                            Text.rich(
                              TextSpan(
                                text: 'delve',
                                style: GoogleFonts.inter(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.9,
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
                            const SizedBox(width: 16),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainer,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _DesktopTabChip(
                                        icon: Icons.today_outlined,
                                        label: 'Today',
                                        badge: totalDueToday > 0
                                            ? '$totalDueToday'
                                            : null,
                                        selected: activeIndex == 0,
                                        onTap: () => _ctrl.setTab(0),
                                      ),
                                      _DesktopTabChip(
                                        icon: Icons.layers_outlined,
                                        label: 'Decks',
                                        badge: totalDecks > 0
                                            ? '$totalDecks'
                                            : null,
                                        selected: activeIndex == 1,
                                        onTap: () => _ctrl.setTab(1),
                                      ),
                                      _DesktopTabChip(
                                        icon: Icons.add_circle_outline_rounded,
                                        label: 'New Slip',
                                        selected: activeIndex == 2,
                                        onTap: () => _ctrl.setTab(2),
                                      ),
                                      _DesktopTabChip(
                                        icon: Icons.inventory_2_outlined,
                                        label: 'Archive',
                                        badge: archiveCount > 0
                                            ? '$archiveCount'
                                            : null,
                                        selected: activeIndex == 3,
                                        onTap: () => _ctrl.setTab(3),
                                      ),
                                      _DesktopTabChip(
                                        icon: Icons.settings_outlined,
                                        label: 'Settings',
                                        selected: activeIndex == 4,
                                        onTap: () => _ctrl.setTab(4),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: IndexedStack(
                      index: activeIndex,
                      children: [
                        DelveTodayScreen(
                          key: const ValueKey('delve_today'),
                          isDesktopShell: true,
                          controller: _ctrl,
                        ),
                        DelveDecksScreen(
                          key: const ValueKey('delve_decks'),
                          isDesktopShell: true,
                          controller: _ctrl,
                        ),
                        DelveAddWordScreen(
                          key: const ValueKey('delve_capture'),
                          isDesktopShell: true,
                          controller: _ctrl,
                        ),
                        DelveDeckDetailScreen(
                          key: const ValueKey('delve_archive'),
                          isArchiveView: true,
                          embeddedInShell: true,
                          controller: _ctrl,
                        ),
                        DelveSettingsScreen(
                          key: const ValueKey('delve_settings'),
                          embeddedInShell: true,
                          controller: _ctrl,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        final mobileIndex = currentTab > 2 ? 0 : currentTab.clamp(0, 2);
        return Scaffold(
          backgroundColor: cs.surfaceContainerLowest,
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              IndexedStack(
                index: mobileIndex,
                children: [
                  DelveTodayScreen(
                    key: const ValueKey('delve_today_mobile'),
                    controller: _ctrl,
                  ),
                  DelveDecksScreen(
                    key: const ValueKey('delve_decks_mobile'),
                    controller: _ctrl,
                  ),
                  DelveAddWordScreen(
                    key: const ValueKey('delve_capture_mobile'),
                    controller: _ctrl,
                  ),
                ],
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: DelveFloatingNavBar(
                  currentIndex: mobileIndex,
                  onTap: _ctrl.setTab,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DesktopTabChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? badge;
  final bool selected;
  final VoidCallback onTap;

  const _DesktopTabChip({
    required this.icon,
    required this.label,
    this.badge,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = selected ? cs.onPrimaryContainer : cs.onSurfaceVariant;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 7),
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
              if (badge != null) ...[
                const SizedBox(width: 6),
                Text(
                  badge!,
                  style: GoogleFonts.robotoMono(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: fg.withValues(alpha: 0.8),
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
