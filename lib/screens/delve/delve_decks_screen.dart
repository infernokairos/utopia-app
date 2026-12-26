import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/delve_models.dart';
import '../../providers/delve_controller.dart';
import 'delve_deck_detail_screen.dart';

/// Decks Screen:
/// Clean squared cards ordered by deck number, showing words inside each deck
/// and clear word count + schedule status at the bottom.
class DelveDecksScreen extends StatelessWidget {
  final bool isDesktopShell;
  final DelveController controller;

  const DelveDecksScreen({
    super.key,
    this.isDesktopShell = false,
    required this.controller,
  });

  String _statusText(StudyPacket deck, DateTime now, bool isToday, int count) {
    final wordLabel = '$count ${count == 1 ? 'word' : 'words'}';
    if (deck.isOpen) return '$count of $kDefaultPacketCapacity words • Open';
    if (isToday) return '$wordLabel • ${deck.stageBadge} • Due today';
    final days = deck.daysUntilDue(now);
    if (days <= 0) return '$wordLabel • ${deck.stageBadge} • Queued';
    if (days == 1) return '$wordLabel • ${deck.stageBadge} • Tomorrow';
    return '$wordLabel • ${deck.stageBadge} • In ${days}d';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final now = DateTime.now();

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final state = controller.state;
        final openDeck = state.openPacket;
        final todayDeck = state.todayDueDeck(now);
        final scheduled = state.scheduledDecks(now);

        final allDecks = <StudyPacket>[
          ?openDeck,
          ...scheduled,
        ]..sort((a, b) => a.number.compareTo(b.number));

        final screenWidth = MediaQuery.sizeOf(context).width;
        final int gridCols = screenWidth >= 1040
            ? 3
            : screenWidth >= 600
                ? 2
                : 1;

        final bottomInset = math.max(
          MediaQuery.viewPaddingOf(context).bottom,
          MediaQuery.paddingOf(context).bottom,
        );

        return Scaffold(
          backgroundColor: colorScheme.surfaceContainerLowest,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints:
                    BoxConstraints(maxWidth: isDesktopShell ? 980 : 680),
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    isDesktopShell ? 36 : 24,
                    isDesktopShell ? 24 : 20,
                    isDesktopShell ? 36 : 24,
                    isDesktopShell ? 48 : bottomInset + 108,
                  ),
                  children: [
                    Row(
                      children: [
                        if (!isDesktopShell && Navigator.canPop(context)) ...[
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
                          const SizedBox(width: 12),
                        ],
                        Text(
                          'Decks',
                          style: GoogleFonts.inter(
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.9,
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: gridCols,
                        crossAxisSpacing: 14,
                        mainAxisSpacing: 14,
                        mainAxisExtent: 210,
                      ),
                      itemCount: allDecks.length + 1,
                      itemBuilder: (context, index) {
                        if (index == allDecks.length) {
                          return _AddCard(
                            onTap: () => controller.setTab(2),
                          );
                        }

                        final deck = allDecks[index];
                        final slips = state.slipsInPacket(deck.id);
                        final isToday = !deck.isOpen && deck.id == todayDeck?.id;
                        final stageTint = 0.06 + (deck.stage * 0.035);
                        final cardColor = deck.isOpen
                            ? colorScheme.delveToneSecondary(0.28)
                            : isToday
                                ? colorScheme.delveToneContainer(0.46)
                                : colorScheme.delveToneSurface(stageTint);

                        return _DeckCard(
                          title: deck.displayTitle,
                          words: slips.map((s) => s.word).toList(),
                          status:
                              _statusText(deck, now, isToday, slips.length),
                          cardColor: cardColor,
                          isHighlighted: isToday,
                          isOpen: deck.isOpen,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => DelveDeckDetailScreen(
                                packet: deck,
                                controller: controller,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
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

class _DeckCard extends StatelessWidget {
  final String title;
  final List<String> words;
  final String status;
  final Color cardColor;
  final bool isHighlighted;
  final bool isOpen;
  final VoidCallback onTap;

  const _DeckCard({
    required this.title,
    required this.words,
    required this.status,
    required this.cardColor,
    required this.isHighlighted,
    required this.isOpen,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isOpen ? Icons.note_add_outlined : Icons.layers_outlined,
                    size: 18,
                    color: isHighlighted
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Expanded(
                child: words.isEmpty
                    ? Text(
                        'Empty — tap New Slip to add words',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: colorScheme.onSurfaceVariant
                              .withValues(alpha: 0.7),
                        ),
                      )
                    : Text(
                        words.join('  •  '),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          color: colorScheme.onSurface.withValues(alpha: 0.8),
                          height: 1.5,
                        ),
                      ),
              ),
              const SizedBox(height: 10),
              Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: isHighlighted ? FontWeight.w600 : FontWeight.w400,
                  color: isHighlighted
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddCard extends StatelessWidget {
  final VoidCallback onTap;

  const _AddCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: colorScheme.delveToneSurface(0.05),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_rounded, size: 30, color: colorScheme.primary),
                const SizedBox(height: 8),
                Text(
                  'Add Slip',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurfaceVariant,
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
