import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/delve_models.dart';
import '../../providers/delve_controller.dart';
import '../../widgets/delve/delve_habit_tracker.dart';
import '../../widgets/delve/delve_logo.dart';
import 'delve_deck_detail_screen.dart';
import 'delve_reminders_sheet.dart';
import 'delve_settings_screen.dart';
import 'delve_study_screen.dart';

/// Today Screen:
/// Balanced Bento-style cards styled with Utopia's active Material 3 ColorScheme.
class DelveTodayScreen extends StatelessWidget {
  final bool isDesktopShell;
  final DelveController controller;

  const DelveTodayScreen({
    super.key,
    this.isDesktopShell = false,
    required this.controller,
  });

  void _launchSession(BuildContext context, ActiveStudySession session) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DelveStudyScreen(
          session: session,
          controller: controller,
        ),
      ),
    );
  }

  void _startTodayDeck(
    BuildContext context,
    DelveState state,
    StudyPacket deck,
  ) {
    final slips = state.slipsInPacket(deck.id);
    if (slips.isEmpty) return;
    _launchSession(
      context,
      ActiveStudySession(
        kind: StudySessionKind.packet,
        packetId: deck.id,
        title: '${deck.displayTitle} • ${deck.stageBadge}',
        slipIds: slips.map((s) => s.id).toList(),
      ),
    );
  }

  void _startArchiveDraw(BuildContext context, DelveState state) {
    final remaining = state.remainingArchiveDrawSlips;
    final slips =
        remaining.isNotEmpty ? remaining : state.todayArchiveDrawSlips;
    if (slips.isEmpty) return;
    _launchSession(
      context,
      ActiveStudySession(
        kind: StudySessionKind.archiveDraw,
        title: 'Archive',
        slipIds: slips.map((s) => s.id).toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final now = DateTime.now();

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final state = controller.state;
        final reminderPrefs = controller.reminderPrefs;

        final dueDeck = state.todayDueDeck(now);
        final reviewedTodayDeck =
            dueDeck == null ? state.todayReviewedDeck(now) : null;
        final nextDeck = (dueDeck == null && reviewedTodayDeck == null)
            ? state.nextScheduledDeck(now)
            : null;
        final openDeck = (dueDeck == null &&
                reviewedTodayDeck == null &&
                nextDeck == null)
            ? state.openPacket
            : null;
        final displayDeck =
            dueDeck ?? reviewedTodayDeck ?? nextDeck ?? openDeck;
        final displaySlips = displayDeck == null
            ? const <VocabSlip>[]
            : state.slipsInPacket(displayDeck.id);

        final archiveTotal = state.archivedSlips.length;
        final drawRemaining = state.remainingArchiveDrawSlips.length;
        final doneArchiveToday = archiveTotal > 0 && drawRemaining == 0;

        final screenWidth = MediaQuery.sizeOf(context).width;
        final isWide = screenWidth >= 760;

        final bottomInset = math.max(
          MediaQuery.viewPaddingOf(context).bottom,
          MediaQuery.paddingOf(context).bottom,
        );

        final deckCard = _TodayDeckTile(
          deck: displayDeck,
          slips: displaySlips,
          isDueToday: dueDeck != null,
          isReviewedToday: dueDeck == null && reviewedTodayDeck != null,
          isNextScheduled:
              dueDeck == null && reviewedTodayDeck == null && nextDeck != null,
          now: now,
          onStudy: dueDeck != null
              ? () => _startTodayDeck(context, state, dueDeck)
              : () => controller.setTab(2),
          onInspect: displayDeck != null
              ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DelveDeckDetailScreen(
                        packet: displayDeck,
                        controller: controller,
                      ),
                    ),
                  )
              : () => controller.setTab(1),
          onAllDecks: () => controller.setTab(1),
        );

        final archiveCard = _TodayArchiveTile(
          archiveTotal: archiveTotal,
          drawRemaining: drawRemaining,
          doneToday: doneArchiveToday,
          onTestTwo: archiveTotal > 0
              ? () => _startArchiveDraw(context, state)
              : () {
                  if (isDesktopShell) {
                    controller.setTab(3);
                  } else {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => DelveDeckDetailScreen(
                          isArchiveView: true,
                          controller: controller,
                        ),
                      ),
                    );
                  }
                },
          onBrowse: () {
            if (isDesktopShell) {
              controller.setTab(3);
            } else {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => DelveDeckDetailScreen(
                    isArchiveView: true,
                    controller: controller,
                  ),
                ),
              );
            }
          },
        );

        return Scaffold(
          backgroundColor: colorScheme.surfaceContainerLowest,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints:
                    BoxConstraints(maxWidth: isDesktopShell ? 920 : 680),
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    isDesktopShell ? 36 : 24,
                    isDesktopShell ? 24 : 20,
                    isDesktopShell ? 36 : 24,
                    isDesktopShell ? 48 : bottomInset + 108,
                  ),
                  children: [
                    if (!isDesktopShell) ...[
                      Row(
                        children: [
                          if (Navigator.canPop(context)) ...[
                            IconButton(
                              tooltip: 'Back to Utopia',
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.arrow_back_ios_new_rounded,
                                  size: 18),
                              style: IconButton.styleFrom(
                                backgroundColor: colorScheme.surfaceContainer,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          const DelveLogo(size: 30),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                text: 'delve',
                                style: GoogleFonts.inter(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -1.1,
                                  color: colorScheme.onSurface,
                                ),
                                children: [
                                  TextSpan(
                                    text: '.',
                                    style:
                                        TextStyle(color: colorScheme.primary),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              IconButton(
                                tooltip: 'Reminders',
                                onPressed: () => showDelveRemindersSheet(
                                  context,
                                  controller: controller,
                                ),
                                icon: Icon(
                                  reminderPrefs.enabled
                                      ? Icons.notifications_active_outlined
                                      : Icons.notifications_none_rounded,
                                ),
                                color: reminderPrefs.enabled
                                    ? colorScheme.primary
                                    : colorScheme.onSurfaceVariant,
                              ),
                              if (reminderPrefs.enabled &&
                                  reminderPrefs.activeSlots.isNotEmpty)
                                Positioned(
                                  top: 9,
                                  right: 9,
                                  child: Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: colorScheme.primary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          IconButton(
                            tooltip: 'Archive',
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => DelveDeckDetailScreen(
                                  isArchiveView: true,
                                  controller: controller,
                                ),
                              ),
                            ),
                            icon: const Icon(Icons.inventory_2_outlined),
                            color: colorScheme.onSurfaceVariant,
                          ),
                          IconButton(
                            tooltip: 'Settings',
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => DelveSettingsScreen(
                                  controller: controller,
                                ),
                              ),
                            ),
                            icon: const Icon(Icons.settings_outlined),
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                    ] else ...[
                      Row(
                        children: [
                          Text(
                            'Today',
                            style: GoogleFonts.inter(
                              fontSize: 30,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.9,
                              color: colorScheme.onSurface,
                            ),
                          ),
                          const Spacer(),
                          FilledButton.tonalIcon(
                            onPressed: () => showDelveRemindersSheet(
                              context,
                              controller: controller,
                            ),
                            icon: Icon(
                              reminderPrefs.enabled
                                  ? Icons.notifications_active_outlined
                                  : Icons.notifications_none_rounded,
                              size: 18,
                            ),
                            label: Text(
                              reminderPrefs.enabled
                                  ? 'Reminders (${reminderPrefs.activeSlots.length})'
                                  : 'Set reminders',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),
                    ],
                    if (isWide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 3, child: deckCard),
                          const SizedBox(width: 18),
                          Expanded(flex: 2, child: archiveCard),
                        ],
                      )
                    else ...[
                      deckCard,
                      const SizedBox(height: 16),
                      archiveCard,
                    ],
                    const SizedBox(height: 22),
                    DelveHabitTrackerSection(controller: controller),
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

class _TodayDeckTile extends StatelessWidget {
  final StudyPacket? deck;
  final List<VocabSlip> slips;
  final bool isDueToday;
  final bool isReviewedToday;
  final bool isNextScheduled;
  final DateTime now;
  final VoidCallback onStudy;
  final VoidCallback onInspect;
  final VoidCallback onAllDecks;

  const _TodayDeckTile({
    required this.deck,
    required this.slips,
    required this.isDueToday,
    required this.isReviewedToday,
    required this.isNextScheduled,
    required this.now,
    required this.onStudy,
    required this.onInspect,
    required this.onAllDecks,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final badgeText = isDueToday
        ? deck!.stageBadge
        : isReviewedToday
            ? 'Done today'
            : isNextScheduled
                ? 'Up next • ${deck!.scheduleLabel(now)}'
                : 'Open Deck';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onInspect,
        borderRadius: BorderRadius.circular(24),
        child: Ink(
          padding: const EdgeInsets.all(26),
          decoration: BoxDecoration(
            color: (isDueToday || isReviewedToday)
                ? colorScheme.delveToneContainer(0.52)
                : colorScheme.delveToneSurface(0.08),
            borderRadius: BorderRadius.circular(24),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 196),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          isReviewedToday
                              ? Icons.check_circle_outline_rounded
                              : Icons.layers_outlined,
                          size: 20,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            badgeText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.primary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          slips.isNotEmpty
                              ? '${slips.length} ${slips.length == 1 ? 'word' : 'words'}'
                              : '0 of $kDefaultPacketCapacity',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      deck?.displayTitle ?? 'Deck #1',
                      style: GoogleFonts.inter(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.7,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      slips.isNotEmpty
                          ? slips.map((s) => s.word).join('  •  ')
                          : 'Add 5 to 6 slips to build your first spaced-repetition deck.',
                      style: GoogleFonts.inter(
                        fontSize: 14.5,
                        color: colorScheme.onSurface.withValues(alpha: 0.82),
                        height: 1.55,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    if (isDueToday) ...[
                      FilledButton(
                        onPressed: onStudy,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text('Study'),
                      ),
                      FilledButton.tonal(
                        onPressed: onInspect,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text('View Deck'),
                      ),
                    ] else if (isReviewedToday || isNextScheduled) ...[
                      FilledButton(
                        onPressed: onInspect,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 22, vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text('View Deck'),
                      ),
                      FilledButton.tonal(
                        onPressed: onAllDecks,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text('All Decks'),
                      ),
                    ] else ...[
                      FilledButton(
                        onPressed: onStudy,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 22, vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text('New Slip'),
                      ),
                      if (slips.isNotEmpty)
                        FilledButton.tonal(
                          onPressed: onInspect,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text('View Deck'),
                        )
                      else
                        FilledButton.tonal(
                          onPressed: onAllDecks,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text('All Decks'),
                        ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TodayArchiveTile extends StatelessWidget {
  final int archiveTotal;
  final int drawRemaining;
  final bool doneToday;
  final VoidCallback onTestTwo;
  final VoidCallback onBrowse;

  const _TodayArchiveTile({
    required this.archiveTotal,
    required this.drawRemaining,
    required this.doneToday,
    required this.onTestTwo,
    required this.onBrowse,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onBrowse,
        borderRadius: BorderRadius.circular(24),
        child: Ink(
          padding: const EdgeInsets.all(26),
          decoration: BoxDecoration(
            color: colorScheme.delveToneTertiary(0.36),
            borderRadius: BorderRadius.circular(24),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 196),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.inventory_2_outlined,
                          size: 20,
                          color: colorScheme.tertiary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Daily 2',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.tertiary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Archive Check',
                      style: GoogleFonts.inter(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      archiveTotal == 0
                          ? 'Completed decks land here after Day 9.'
                          : doneToday
                              ? 'Done for today. $archiveTotal words in Archive.'
                              : '$drawRemaining of 2 random words ready to test from $archiveTotal archived.',
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        color: colorScheme.onSurface.withValues(alpha: 0.8),
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                FilledButton.tonal(
                  onPressed: onTestTwo,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 22, vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Text(
                    archiveTotal == 0
                        ? 'Browse'
                        : (doneToday ? 'Again' : 'Test 2'),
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
