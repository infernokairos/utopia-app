import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/delve_models.dart';
import '../../providers/delve_controller.dart';
import '../../utils/delve_speech.dart';
import '../../widgets/delve/delve_paper_slip_card.dart';

/// Focused Paper-Slip Review Session (pushed when studying a Deck or Today's 2 Archive words).
class DelveStudyScreen extends StatefulWidget {
  final ActiveStudySession session;
  final DelveController? controller;

  const DelveStudyScreen({
    super.key,
    required this.session,
    this.controller,
  });

  @override
  State<DelveStudyScreen> createState() => _DelveStudyScreenState();
}

class _DelveStudyScreenState extends State<DelveStudyScreen> {
  final FocusNode _focusNode = FocusNode();

  DelveController get _ctrl => widget.controller ?? DelveController.instance;

  int _index = 0;
  bool _isRevealed = false;
  final Set<String> _gotItIds = {};
  final Set<String> _missedIds = {};
  bool _isCompleted = false;
  String _completionHeadline = '';
  String _completionSubtext = '';

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _handleDecision(
    VocabSlip currentSlip,
    bool gotIt,
  ) async {
    final session = widget.session;

    if (session.kind == StudySessionKind.archiveDraw) {
      await _ctrl.recordArchiveDrawResult(currentSlip.id, remembered: gotIt);

      if (gotIt) {
        _gotItIds.add(currentSlip.id);
      } else {
        _missedIds.add(currentSlip.id);
      }

      if (!mounted) return;
      if (_index + 1 < session.slipIds.length) {
        setState(() {
          _index++;
          _isRevealed = false;
        });
      } else {
        setState(() {
          _isCompleted = true;
          _completionHeadline = 'Archive checked';
          _completionSubtext = _missedIds.isEmpty
              ? 'All ${session.slipIds.length} archive slips remembered today.'
              : '${_gotItIds.length} kept in Archive • ${_missedIds.length} returned to Open Deck for another cycle.';
        });
      }
      return;
    }

    if (gotIt) {
      _gotItIds.add(currentSlip.id);
    } else {
      _missedIds.add(currentSlip.id);
    }

    if (_index + 1 < session.slipIds.length) {
      setState(() {
        _index++;
        _isRevealed = false;
      });
    } else {
      final result = await _ctrl.completePacketReview(
        session.packetId!,
        gotItIds: Set<String>.from(_gotItIds),
        missedIds: Set<String>.from(_missedIds),
      );

      final parts = <String>[];
      if (result.nextIntervalDays != null) {
        parts.add(
            'Deck scheduled in ${result.nextIntervalDays} ${result.nextIntervalDays == 1 ? 'day' : 'days'}');
      }
      if (result.graduatedCount > 0) {
        parts.add(
            '${result.graduatedCount} ${result.graduatedCount == 1 ? 'word' : 'words'} graduated to Archive');
      }
      if (result.rolledBackCount > 0) {
        parts.add(
            '${result.rolledBackCount} ${result.rolledBackCount == 1 ? 'word' : 'words'} returned to Open Deck');
      }

      if (!mounted) return;
      setState(() {
        _isCompleted = true;
        _completionHeadline = result.nextIntervalDays == null
            ? 'Cycle complete'
            : 'Deck reviewed';
        _completionSubtext = parts.join(' • ');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isWide = MediaQuery.sizeOf(context).width >= 840;

    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        final state = _ctrl.state;
        final session = widget.session;

        if (_isCompleted) {
          return Scaffold(
            backgroundColor: colorScheme.surfaceContainerLowest,
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: colorScheme.primaryContainer,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.check_rounded,
                            size: 36,
                            color: colorScheme.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          _completionHeadline,
                          style: GoogleFonts.inter(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.6,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _completionSubtext,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 14.5,
                            color: colorScheme.onSurfaceVariant,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainer,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.local_fire_department_rounded,
                                  size: 16, color: colorScheme.primary),
                              const SizedBox(width: 6),
                              Text(
                                '${state.streakDays}-day streak • ${state.totalReviewsCompleted} reviews',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 28),
                        FilledButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Done'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        final slipMap = {for (final s in state.slips) s.id: s};
        final sessionSlips = [
          for (final id in session.slipIds)
            if (slipMap[id] != null) slipMap[id]!,
        ];

        if (sessionSlips.isEmpty) {
          return Scaffold(
            backgroundColor: colorScheme.surfaceContainerLowest,
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Back'),
              ),
            ),
          );
        }

        final safeIdx = _index.clamp(0, sessionSlips.length - 1);
        final currentSlip = sessionSlips[safeIdx];
        final isArchive = session.kind == StudySessionKind.archiveDraw;

        return KeyboardListener(
          focusNode: _focusNode,
          autofocus: true,
          onKeyEvent: (event) {
            if (event is! KeyDownEvent) return;
            if (event.logicalKey == LogicalKeyboardKey.escape) {
              Navigator.of(context).pop();
            } else if (event.logicalKey == LogicalKeyboardKey.space) {
              setState(() => _isRevealed = !_isRevealed);
            } else if (event.logicalKey == LogicalKeyboardKey.keyP) {
              speakWord(currentSlip.word);
            } else if (_isRevealed &&
                (event.logicalKey == LogicalKeyboardKey.arrowRight ||
                    event.logicalKey == LogicalKeyboardKey.digit2)) {
              _handleDecision(currentSlip, true);
            } else if (_isRevealed &&
                (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                    event.logicalKey == LogicalKeyboardKey.digit1)) {
              _handleDecision(currentSlip, false);
            }
          },
          child: Scaffold(
            backgroundColor: colorScheme.surfaceContainerLowest,
            body: SafeArea(
              child: Column(
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          20,
                          isWide ? 24 : 16,
                          20,
                          8,
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  tooltip: 'Close (Esc)',
                                  onPressed: () => Navigator.of(context).pop(),
                                  icon:
                                      const Icon(Icons.close_rounded, size: 20),
                                  style: IconButton.styleFrom(
                                    backgroundColor:
                                        colorScheme.surfaceContainer,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    session.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${safeIdx + 1} of ${sessionSlips.length}',
                                  style: GoogleFonts.robotoMono(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: colorScheme.primary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: (safeIdx + 1) / sessionSlips.length,
                                minHeight: 4,
                                backgroundColor:
                                    colorScheme.surfaceContainerHigh,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.only(top: 12, bottom: 32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            DelvePaperSlipCard(
                              slip: currentSlip,
                              contextLabel:
                                  isArchive ? 'Archive' : session.title,
                              isRevealed: _isRevealed,
                              controller: _ctrl,
                              gotItLabel:
                                  isArchive ? 'Still know it' : 'Got it',
                              notYetLabel: isArchive ? 'Forgot' : 'Not yet',
                              onFlip: () =>
                                  setState(() => _isRevealed = !_isRevealed),
                              onGotIt: () => _handleDecision(currentSlip, true),
                              onNotYet: () =>
                                  _handleDecision(currentSlip, false),
                            ),
                            if (isWide) ...[
                              const SizedBox(height: 18),
                              Wrap(
                                spacing: 18,
                                runSpacing: 8,
                                children: [
                                  const _ShortcutHint(
                                      keyLabel: 'Space', text: 'Flip'),
                                  const _ShortcutHint(
                                      keyLabel: 'P', text: 'Pronounce'),
                                  _ShortcutHint(
                                    keyLabel: '←',
                                    text: isArchive ? 'Forgot' : 'Not yet',
                                  ),
                                  _ShortcutHint(
                                    keyLabel: '→',
                                    text:
                                        isArchive ? 'Still know it' : 'Got it',
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ShortcutHint extends StatelessWidget {
  final String keyLabel;
  final String text;

  const _ShortcutHint({required this.keyLabel, required this.text});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            keyLabel,
            style: GoogleFonts.robotoMono(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          text,
          style: GoogleFonts.inter(
            fontSize: 12,
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }
}
