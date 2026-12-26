import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/delve_models.dart';
import '../../providers/delve_controller.dart';
import '../../utils/delve_speech.dart';
import '../../widgets/utopia_snackbar.dart';
import 'delve_study_screen.dart';

/// Detail view for inspecting, editing, and managing a StudyPacket or the Archive.
class DelveDeckDetailScreen extends StatefulWidget {
  final StudyPacket? packet;
  final bool isArchiveView;
  final bool embeddedInShell;
  final DelveController? controller;

  const DelveDeckDetailScreen({
    super.key,
    this.packet,
    this.isArchiveView = false,
    this.embeddedInShell = false,
    this.controller,
  });

  @override
  State<DelveDeckDetailScreen> createState() => _DelveDeckDetailScreenState();
}

class _DelveDeckDetailScreenState extends State<DelveDeckDetailScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  DelveController get _ctrl => widget.controller ?? DelveController.instance;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _showRenamePacketDialog(StudyPacket packet) {
    final ctrl = TextEditingController(text: packet.displayTitle);
    showDialog(
      context: context,
      builder: (ctx) {
        final colorScheme = Theme.of(ctx).colorScheme;
        return AlertDialog(
          backgroundColor: colorScheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text('Rename packet'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Deck name',
              hintText: 'e.g. Deck #1 - Literary',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                await _ctrl.renamePacket(packet.id, ctrl.text);
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  void _showEditSlipDialog(VocabSlip slip) {
    final wordCtrl = TextEditingController(text: slip.word);
    final phoneticCtrl = TextEditingController(text: slip.phonetic);
    final meaningCtrl = TextEditingController(text: slip.meaning);
    final exampleCtrl = TextEditingController(text: slip.example);
    final notesCtrl = TextEditingController(text: slip.notes ?? '');
    final tagCtrl = TextEditingController(text: slip.tag ?? '');
    String pos = slip.partOfSpeech;

    const posOptions = [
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

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          final colorScheme = Theme.of(dialogCtx).colorScheme;
          return AlertDialog(
            backgroundColor: colorScheme.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: const Text('Edit slip'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: wordCtrl,
                      decoration: const InputDecoration(labelText: 'Word'),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: phoneticCtrl,
                            decoration:
                                const InputDecoration(labelText: 'Phonetic'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: tagCtrl,
                            decoration: const InputDecoration(labelText: 'Tag'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: posOptions.map((p) {
                        return ChoiceChip(
                          label: Text(p),
                          selected: pos == p,
                          onSelected: (_) => setDialogState(() => pos = p),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: meaningCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(labelText: 'Meaning'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: exampleCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'Example'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Notes (optional)',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  if (wordCtrl.text.trim().isEmpty ||
                      meaningCtrl.text.trim().isEmpty) {
                    return;
                  }
                  final updated = slip.copyWith(
                    word: wordCtrl.text.trim(),
                    phonetic: phoneticCtrl.text.trim(),
                    partOfSpeech: pos,
                    meaning: meaningCtrl.text.trim(),
                    example: exampleCtrl.text.trim(),
                    notes: notesCtrl.text.trim(),
                    clearNotes: notesCtrl.text.trim().isEmpty,
                    tag: tagCtrl.text.trim(),
                    clearTag: tagCtrl.text.trim().isEmpty,
                  );
                  await _ctrl.updateSlip(updated);
                  if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                },
                child: const Text('Save changes'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _deleteWithUndo(VocabSlip slip) async {
    await _ctrl.deleteSlip(slip.id);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text('Removed "${slip.word}".'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => _ctrl.restoreSlip(slip),
          ),
        ),
      );
  }

  Future<void> _pronounce(VocabSlip slip) async {
    final ok = await speakWord(slip.word);
    if (!ok && mounted) {
      showUtopiaSnackBar(
        context,
        message: 'Pronunciation unavailable for "${slip.word}" right now.',
        tone: UtopiaSnackBarTone.info,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isWide = screenWidth >= 840;

    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        final fontPreset = _ctrl.fontPreset;
        final state = _ctrl.state;

        final livePacket = widget.packet == null
            ? null
            : state.packets.cast<StudyPacket?>().firstWhere(
                  (p) => p?.id == widget.packet!.id,
                  orElse: () => widget.packet,
                );

        final baseSlips = widget.isArchiveView
            ? state.archivedSlips
            : (livePacket == null
                ? const <VocabSlip>[]
                : state.slipsInPacket(livePacket.id));

        final slips = baseSlips
            .where(
              (s) =>
                  _query.isEmpty ||
                  s.word.toLowerCase().contains(_query.toLowerCase()) ||
                  s.meaning.toLowerCase().contains(_query.toLowerCase()) ||
                  (s.notes?.toLowerCase().contains(_query.toLowerCase()) ??
                      false) ||
                  (s.tag?.toLowerCase().contains(_query.toLowerCase()) ??
                      false),
            )
            .toList();

        final title = widget.isArchiveView
            ? 'Archive'
            : (livePacket?.displayTitle ?? 'Packet');
        final subtitle = widget.isArchiveView
            ? '${baseSlips.length} mastered words • 2 drawn daily'
            : livePacket!.isOpen
                ? 'Open packet • ${baseSlips.length} / $kDefaultPacketCapacity slips'
                : '${livePacket.stageBadge} • ${baseSlips.length} slips';

        return Scaffold(
          backgroundColor: colorScheme.surfaceContainerLowest,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isWide ? 1140 : 820),
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    isWide ? 36 : 24,
                    isWide ? 28 : 20,
                    isWide ? 36 : 24,
                    48,
                  ),
                  children: [
                    Row(
                      children: [
                        if (!widget.embeddedInShell) ...[
                          IconButton(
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
                          const SizedBox(width: 14),
                        ],
                        Icon(
                          widget.isArchiveView
                              ? Icons.inventory_2_outlined
                              : Icons.layers_outlined,
                          color: colorScheme.primary,
                          size: 26,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: isWide ? 28 : 24,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.7,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  if (!widget.isArchiveView &&
                                      livePacket != null)
                                    IconButton(
                                      tooltip: 'Rename packet',
                                      onPressed: () =>
                                          _showRenamePacketDialog(livePacket),
                                      icon: Icon(
                                        Icons.edit_outlined,
                                        size: 17,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                ],
                              ),
                              Text(
                                subtitle,
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!widget.isArchiveView &&
                            livePacket != null &&
                            baseSlips.isNotEmpty)
                          FilledButton.tonalIcon(
                            onPressed: () async {
                              final nav = Navigator.of(context);
                              if (livePacket.isOpen) {
                                await _ctrl.sealOpenPacketNow(livePacket.id);
                              }
                              if (!mounted) return;
                              final session = ActiveStudySession(
                                kind: StudySessionKind.packet,
                                packetId: livePacket.id,
                                title:
                                    '${livePacket.displayTitle} • ${livePacket.isOpen ? 'Day 2' : livePacket.stageBadge}',
                                slipIds: baseSlips.map((s) => s.id).toList(),
                              );
                              if (!widget.embeddedInShell) {
                                nav.pop();
                              }
                              nav.push(
                                MaterialPageRoute(
                                  builder: (_) => DelveStudyScreen(
                                    session: session,
                                    controller: _ctrl,
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.play_arrow_rounded, size: 18),
                            label: Text(
                              livePacket.isOpen ? 'Start Day 2' : 'Review now',
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _searchController,
                      onChanged: (v) => setState(() => _query = v.trim()),
                      decoration: InputDecoration(
                        hintText: 'Search slips by word, meaning, or tag...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        filled: true,
                        fillColor: colorScheme.surfaceContainer,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                        suffixIcon: _query.isNotEmpty
                            ? IconButton(
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _query = '');
                                },
                                icon:
                                    const Icon(Icons.close_rounded, size: 18),
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (slips.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(36),
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.inbox_outlined,
                              size: 36,
                              color: colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.5),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No slips found',
                              style: GoogleFonts.inter(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ],
                        ),
                      )
                    else if (isWide)
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          crossAxisSpacing: 16,
                          mainAxisSpacing: 16,
                          mainAxisExtent: 174,
                        ),
                        itemCount: slips.length,
                        itemBuilder: (context, index) => _SlipTile(
                          slip: slips[index],
                          fontPreset: fontPreset,
                          onPronounce: () => _pronounce(slips[index]),
                          onEdit: () => _showEditSlipDialog(slips[index]),
                          onArchive: slips[index].isArchived
                              ? null
                              : () => _ctrl.moveSlipToArchive(slips[index].id),
                          onDelete: () => _deleteWithUndo(slips[index]),
                        ),
                      )
                    else
                      for (final slip in slips)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _SlipTile(
                            slip: slip,
                            fontPreset: fontPreset,
                            onPronounce: () => _pronounce(slip),
                            onEdit: () => _showEditSlipDialog(slip),
                            onArchive: slip.isArchived
                                ? null
                                : () => _ctrl.moveSlipToArchive(slip.id),
                            onDelete: () => _deleteWithUndo(slip),
                          ),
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

class _SlipTile extends StatelessWidget {
  final VocabSlip slip;
  final DelveFontPreset fontPreset;
  final VoidCallback onPronounce;
  final VoidCallback onEdit;
  final VoidCallback? onArchive;
  final VoidCallback onDelete;

  const _SlipTile({
    required this.slip,
    required this.fontPreset,
    required this.onPronounce,
    required this.onEdit,
    this.onArchive,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
      decoration: BoxDecoration(
        color: colorScheme.delveToneSurface(0.08),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        slip.word,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: fontPreset.displayWordStyle(
                          fontSize: 21.0,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      slip.partOfSpeech,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Pronounce',
                onPressed: onPronounce,
                icon: Icon(
                  Icons.volume_up_rounded,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
                onSelected: (val) {
                  if (val == 'edit') onEdit();
                  if (val == 'archive') onArchive?.call();
                  if (val == 'delete') onDelete();
                },
                itemBuilder: (ctx) => [
                  const PopupMenuItem(
                    value: 'edit',
                    child: Text('Edit slip'),
                  ),
                  if (onArchive != null)
                    const PopupMenuItem(
                      value: 'archive',
                      child: Text('Move to Archive'),
                    ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            slip.meaning,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 14.5,
              color: colorScheme.onSurface.withValues(alpha: 0.86),
              height: 1.5,
            ),
          ),
          if (slip.notes != null && slip.notes!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              slip.notes!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: colorScheme.primary.withValues(alpha: 0.9),
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
