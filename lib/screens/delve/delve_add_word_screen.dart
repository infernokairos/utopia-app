import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/delve_models.dart';
import '../../providers/delve_controller.dart';
import '../../services/delve_dictionary_service.dart';
import '../../utils/delve_transfer.dart';
import '../../widgets/utopia_snackbar.dart';

enum _CaptureMode { singleSlip, bulkImport }

/// Fast, friction-free Slip Capture & Bulk Import screen.
class DelveAddWordScreen extends StatefulWidget {
  final bool isDesktopShell;
  final DelveController controller;

  const DelveAddWordScreen({
    super.key,
    this.isDesktopShell = false,
    required this.controller,
  });

  @override
  State<DelveAddWordScreen> createState() => _DelveAddWordScreenState();
}

class _DelveAddWordScreenState extends State<DelveAddWordScreen> {
  _CaptureMode _mode = _CaptureMode.singleSlip;

  final _wordCtrl = TextEditingController();
  final _meaningCtrl = TextEditingController();
  final _exampleCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _bulkCtrl = TextEditingController();
  final _wordFocus = FocusNode();

  String _partOfSpeech = 'noun';
  bool _manualPosSelected = false;
  bool _isLookingUp = false;
  bool _dismissedMeanings = false;
  bool _dismissedExample = false;
  WordLookupResult? _lookupResult;
  Timer? _lookupDebounce;
  int _lookupSeq = 0;
  int _handledFocusRequestId = 0;

  static const List<String> _partsOfSpeech = [
    'noun',
    'verb',
    'adjective',
    'adverb',
    'idiom',
    'phrase',
    'preposition',
    'conjunction',
    'pronoun',
    'interjection',
  ];

  @override
  void initState() {
    super.initState();
    _wordCtrl.addListener(_onWordChanged);
    _meaningCtrl.addListener(_onTextEdited);
    _exampleCtrl.addListener(_onTextEdited);
    widget.controller.addListener(_onControllerChanged);
    _syncFocusRequest();
  }

  void _onControllerChanged() {
    _syncFocusRequest();
  }

  void _syncFocusRequest() {
    final reqId = widget.controller.wordFocusRequestId;
    if (reqId == _handledFocusRequestId) return;
    _handledFocusRequestId = reqId;
    if (_mode != _CaptureMode.singleSlip && mounted) {
      setState(() => _mode = _CaptureMode.singleSlip);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _wordFocus.requestFocus();
      }
    });
  }

  void _onTextEdited() {
    if (mounted) setState(() {});
  }

  void _onWordChanged() {
    final text = _wordCtrl.text.trim();
    _lookupDebounce?.cancel();

    final suggestionsEnabled = widget.controller.autoSuggestions;
    if (!suggestionsEnabled) {
      if (_isLookingUp || _lookupResult != null) {
        _lookupSeq++;
        setState(() {
          _isLookingUp = false;
          _lookupResult = null;
        });
      }
      return;
    }

    if (text.isEmpty) {
      _lookupSeq++;
      setState(() {
        _manualPosSelected = false;
        _isLookingUp = false;
        _dismissedMeanings = false;
        _dismissedExample = false;
        _lookupResult = null;
      });
      return;
    }

    setState(() {
      _dismissedMeanings = false;
      _dismissedExample = false;
    });

    final quickPos = DelveDictionaryService.guessPartOfSpeech(text);
    if (quickPos != null && !_manualPosSelected) {
      setState(() {
        _partOfSpeech = quickPos;
      });
    }

    if (text.length < 2) {
      setState(() {
        _lookupResult = null;
        _isLookingUp = false;
      });
      return;
    }

    _lookupDebounce = Timer(const Duration(milliseconds: 380), () {
      _runLookup(text);
    });
  }

  Future<void> _runLookup(String query) async {
    final seq = ++_lookupSeq;
    if (!mounted) return;
    setState(() => _isLookingUp = true);

    final result = await DelveDictionaryService.lookupWord(query);
    if (!mounted || seq != _lookupSeq) return;

    setState(() {
      _isLookingUp = false;
      _lookupResult = result;
      if (result.detectedPartOfSpeech != null && !_manualPosSelected) {
        _partOfSpeech = result.detectedPartOfSpeech!;
      }
    });
  }

  List<WordMeaningSuggestion> _filteredSuggestions() {
    final all = _lookupResult?.suggestions ?? const [];
    if (all.isEmpty) return const [];
    final matching = all.where((s) => s.partOfSpeech == _partOfSpeech).toList();
    final ordered = matching.isNotEmpty ? matching : all;
    return ordered.take(3).toList();
  }

  void _applySuggestion(WordMeaningSuggestion suggestion) {
    setState(() {
      _partOfSpeech = suggestion.partOfSpeech;
      _meaningCtrl.text = suggestion.meaning;
      final ex = suggestion.example ??
          (_lookupResult?.exampleSuggestions.isNotEmpty == true
              ? _lookupResult!.exampleSuggestions.first
              : null);
      if (ex != null && ex.isNotEmpty && _exampleCtrl.text.trim().isEmpty) {
        _exampleCtrl.text = ex;
      }
    });
  }

  @override
  void dispose() {
    _lookupDebounce?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    _wordCtrl.removeListener(_onWordChanged);
    _meaningCtrl.removeListener(_onTextEdited);
    _exampleCtrl.removeListener(_onTextEdited);
    _wordCtrl.dispose();
    _meaningCtrl.dispose();
    _exampleCtrl.dispose();
    _notesCtrl.dispose();
    _bulkCtrl.dispose();
    _wordFocus.dispose();
    super.dispose();
  }

  Future<void> _saveSlip() async {
    final word = _wordCtrl.text.trim();
    final meaning = _meaningCtrl.text.trim();
    if (word.isEmpty || meaning.isEmpty) {
      showUtopiaSnackBar(
        context,
        message: 'Enter both a word and its meaning.',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }

    await widget.controller.addSlip(
      word: word,
      meaning: meaning,
      phonetic: _lookupResult?.phonetic ?? '',
      partOfSpeech: _partOfSpeech,
      example: _exampleCtrl.text.trim(),
      notes: _notesCtrl.text.trim(),
    );

    _lookupDebounce?.cancel();
    _lookupSeq++;
    _wordCtrl.clear();
    _meaningCtrl.clear();
    _exampleCtrl.clear();
    _notesCtrl.clear();
    setState(() {
      _manualPosSelected = false;
      _isLookingUp = false;
      _dismissedMeanings = false;
      _dismissedExample = false;
      _lookupResult = null;
    });
    _wordFocus.requestFocus();

    if (!mounted) return;
    final syncErr = widget.controller.state.syncError;
    showUtopiaSnackBar(
      context,
      message: syncErr != null
          ? 'Saved "$word" locally (cloud sync pending)'
          : 'Saved "$word"',
      tone: syncErr != null
          ? UtopiaSnackBarTone.info
          : UtopiaSnackBarTone.success,
    );
  }

  Future<void> _importBulk() async {
    final raw = _bulkCtrl.text.trim();
    if (raw.isEmpty) return;

    bool? replaceExisting;
    if (DelveController.isDelveBackupJson(raw) &&
        widget.controller.state.hasMeaningfulData) {
      final cs = Theme.of(context).colorScheme;
      final choice = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: cs.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text('Restore Delve backup?'),
          content: const Text(
            'This JSON file is a full Delve backup. Restore replaces your current workspace so your decks, today\'s words, archive, and streak match.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Merge'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Restore backup'),
            ),
          ],
        ),
      );
      if (choice == null || !mounted) return;
      replaceExisting = choice;
    }

    final count = await widget.controller.importFromString(
      raw,
      replaceExisting: replaceExisting,
    );
    _bulkCtrl.clear();

    if (!mounted) return;
    final streak = widget.controller.state.streakDays;
    showUtopiaSnackBar(
      context,
      message: count > 0
          ? (streak > 0 && DelveController.isDelveBackupJson(raw)
              ? 'Restored $count ${count == 1 ? 'slip' : 'slips'} • ${streak}d streak.'
              : 'Imported $count ${count == 1 ? 'slip' : 'slips'}.')
          : 'No slips found. Use "word: meaning" per line or JSON.',
      tone: count > 0
          ? UtopiaSnackBarTone.success
          : UtopiaSnackBarTone.info,
    );
  }

  InputDecoration _inputDecoration(ColorScheme cs, String hint,
      {Widget? suffixIcon}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: GoogleFonts.inter(
        color: cs.onSurfaceVariant.withValues(alpha: 0.5),
      ),
      filled: true,
      fillColor: Color.lerp(cs.surfaceContainer, cs.primary, 0.05),
      suffixIcon: suffixIcon,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(
          color: cs.primary.withValues(alpha: 0.55),
          width: 1.5,
        ),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bottomInset = math.max(
      MediaQuery.viewPaddingOf(context).bottom,
      MediaQuery.paddingOf(context).bottom,
    );

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final state = widget.controller.state;
        final suggestionsEnabled = widget.controller.autoSuggestions;
        final openDeck = state.openPacket;
        final openCount =
            openDeck == null ? 0 : state.slipsInPacket(openDeck.id).length;

        return Scaffold(
          backgroundColor: colorScheme.surfaceContainerLowest,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: widget.isDesktopShell ? 680 : 640,
                ),
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    widget.isDesktopShell ? 36 : 24,
                    widget.isDesktopShell ? 24 : 20,
                    widget.isDesktopShell ? 36 : 24,
                    widget.isDesktopShell ? 48 : bottomInset + 108,
                  ),
                  children: [
                    Row(
                      children: [
                        if (!widget.isDesktopShell &&
                            Navigator.canPop(context)) ...[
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
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'New Slip',
                                style: GoogleFonts.inter(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.9,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${openDeck?.displayTitle ?? 'Deck'} • $openCount of $kDefaultPacketCapacity slips',
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _ModePillSwitch(
                          selected: _mode,
                          onChanged: (m) => setState(() => _mode = m),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    if (_mode == _CaptureMode.singleSlip) ...[
                      TextField(
                        controller: _wordCtrl,
                        focusNode: _wordFocus,
                        textInputAction: TextInputAction.next,
                        style: GoogleFonts.inter(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                        decoration: _inputDecoration(
                          colorScheme,
                          'Word',
                          suffixIcon: _isLookingUp
                              ? const Padding(
                                  padding: EdgeInsets.all(14),
                                  child: SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  ),
                                )
                              : null,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _partsOfSpeech.map((pos) {
                          final active = _partOfSpeech == pos;
                          final label = pos[0].toUpperCase() + pos.substring(1);
                          return MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: () => setState(() {
                                _partOfSpeech = pos;
                                _manualPosSelected = true;
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? colorScheme.primaryContainer
                                      : colorScheme.surfaceContainer,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  label,
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: active
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: active
                                        ? colorScheme.onPrimaryContainer
                                        : colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _meaningCtrl,
                        minLines: 1,
                        maxLines: 4,
                        style: GoogleFonts.inter(fontSize: 15.5),
                        decoration: _inputDecoration(colorScheme, 'Meaning'),
                      ),
                      if (suggestionsEnabled &&
                          !_dismissedMeanings &&
                          _meaningCtrl.text.trim().isEmpty &&
                          _filteredSuggestions().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Material(
                          color: colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(14),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(14, 8, 6, 4),
                                child: Row(
                                  children: [
                                    Text(
                                      'Suggestions',
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                    const Spacer(),
                                    IconButton(
                                      tooltip: 'Close suggestions',
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 28,
                                        minHeight: 28,
                                      ),
                                      onPressed: () => setState(
                                          () => _dismissedMeanings = true),
                                      icon: Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              for (int i = 0;
                                  i < _filteredSuggestions().length;
                                  i++) ...[
                                Divider(
                                  height: 1,
                                  color: colorScheme.outlineVariant
                                      .withValues(alpha: 0.25),
                                ),
                                InkWell(
                                  onTap: () => _applySuggestion(
                                      _filteredSuggestions()[i]),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    child: Text(
                                      _filteredSuggestions()[i].meaning,
                                      style: GoogleFonts.inter(
                                        fontSize: 13.5,
                                        color: colorScheme.onSurface
                                            .withValues(alpha: 0.88),
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextField(
                        controller: _exampleCtrl,
                        style: GoogleFonts.inter(fontSize: 14.5),
                        decoration: _inputDecoration(
                          colorScheme,
                          'Example sentence (optional)',
                        ),
                      ),
                      if (suggestionsEnabled &&
                          !_dismissedExample &&
                          _exampleCtrl.text.trim().isEmpty &&
                          _lookupResult != null &&
                          _lookupResult!.exampleSuggestions.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Material(
                          color: colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(12),
                          clipBehavior: Clip.antiAlias,
                          child: Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: () => setState(() {
                                    _exampleCtrl.text =
                                        _lookupResult!.exampleSuggestions.first;
                                  }),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        14, 10, 6, 10),
                                    child: Text(
                                      'Example: “${_lookupResult!.exampleSuggestions.first}”',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        color: colorScheme.onSurfaceVariant,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Close example',
                                visualDensity: VisualDensity.compact,
                                onPressed: () =>
                                    setState(() => _dismissedExample = true),
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextField(
                        controller: _notesCtrl,
                        style: GoogleFonts.inter(fontSize: 14.5),
                        decoration: _inputDecoration(
                          colorScheme,
                          'Notes (optional, e.g. Telugu word)',
                        ),
                      ),
                      const SizedBox(height: 20),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton(
                          onPressed: _saveSlip,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 26,
                              vertical: 15,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text('Save Slip'),
                        ),
                      ),
                    ] else ...[
                      TextField(
                        controller: _bulkCtrl,
                        maxLines: 9,
                        style: GoogleFonts.inter(fontSize: 14.5, height: 1.55),
                        decoration: _inputDecoration(
                          colorScheme,
                          'ephemeral: lasting for a very short time\nlaconic: using very few words\n\nAlso supports "-", "=", ",", or Delve JSON',
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          TextButton.icon(
                            onPressed: () async {
                              final picked = await pickTextFile();
                              if (picked != null && picked.isNotEmpty) {
                                _bulkCtrl.text = picked;
                              }
                            },
                            icon: const Icon(Icons.folder_open_outlined,
                                size: 18),
                            label: const Text('Choose file'),
                          ),
                          const Spacer(),
                          FilledButton(
                            onPressed: _importBulk,
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 15,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: const Text('Import'),
                          ),
                        ],
                      ),
                    ],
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

class _ModePillSwitch extends StatelessWidget {
  final _CaptureMode selected;
  final ValueChanged<_CaptureMode> onChanged;

  const _ModePillSwitch({
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _pill(context, 'Single', _CaptureMode.singleSlip),
          _pill(context, 'Bulk', _CaptureMode.bulkImport),
        ],
      ),
    );
  }

  Widget _pill(BuildContext context, String label, _CaptureMode mode) {
    final colorScheme = Theme.of(context).colorScheme;
    final active = selected == mode;
    return GestureDetector(
      onTap: () => onChanged(mode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: active ? colorScheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: active
                ? colorScheme.onPrimaryContainer
                : colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
