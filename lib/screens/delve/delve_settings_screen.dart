import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/delve_models.dart';
import '../../providers/delve_controller.dart';
import '../../utils/delve_transfer.dart';
import '../../widgets/delve/delve_how_to_play_dialog.dart';
import '../../widgets/utopia_snackbar.dart';
import 'delve_reminders_sheet.dart';

/// Delve Settings screen integrated with Utopia's themes & Firebase account,
/// including Study Reminders, Typography, Word Suggestions, Cloud Sync, and JSON/Text Backup.
class DelveSettingsScreen extends StatelessWidget {
  final bool embeddedInShell;
  final DelveController controller;

  const DelveSettingsScreen({
    super.key,
    this.embeddedInShell = false,
    required this.controller,
  });

  void _showFontPicker(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      backgroundColor: cs.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Word card font',
                style: GoogleFonts.inter(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 14),
              for (final preset in DelveFonts.presets)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  title: Text(
                    preset.name,
                    style: preset.displayWordStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                    ),
                  ),
                  subtitle: Text(
                    preset.subtitle,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  trailing: controller.fontId == preset.id
                      ? Icon(Icons.check_rounded, color: cs.primary)
                      : null,
                  onTap: () {
                    controller.setFont(preset.id);
                    Navigator.of(ctx).pop();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportBackup(
    BuildContext context, {
    required bool asJson,
  }) async {
    final content = asJson
        ? controller.exportJsonString()
        : controller.exportPlainTextString();
    final ext = asJson ? 'json' : 'txt';
    final sharedOrDownloaded = await downloadTextFile(
      filename: 'delve-slips-backup.$ext',
      content: content,
      mimeType: asJson ? 'application/json' : 'text/plain',
    );
    if (!context.mounted) return;
    showUtopiaSnackBar(
      context,
      message: sharedOrDownloaded
          ? 'Exported delve-slips-backup.$ext (also copied to clipboard).'
          : 'Export copied to clipboard.',
      tone: UtopiaSnackBarTone.success,
    );
  }

  void _showImportDialog(BuildContext context) {
    final ctrl = TextEditingController();
    bool replaceExisting = false;
    bool userToggledReplace = false;
    bool looksLikeDelveBackup = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          final colorScheme = Theme.of(dialogCtx).colorScheme;

          void handleTextUpdate(String value) {
            final isBackup = DelveController.isDelveBackupJson(value);
            setDialogState(() {
              looksLikeDelveBackup = isBackup;
              if (isBackup && !userToggledReplace) {
                replaceExisting = true;
              }
            });
          }

          return AlertDialog(
            backgroundColor: colorScheme.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: const Text('Import slips or backup'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: ctrl,
                    maxLines: 6,
                    onChanged: handleTextUpdate,
                    decoration: const InputDecoration(
                      labelText: 'Paste JSON backup or "word: meaning" lines',
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: () async {
                          final picked = await pickTextFile();
                          if (picked != null && picked.isNotEmpty) {
                            ctrl.text = picked;
                            handleTextUpdate(picked);
                          }
                        },
                        icon: const Icon(Icons.upload_file_outlined, size: 18),
                        label: const Text('Choose file'),
                      ),
                      const Spacer(),
                      Row(
                        children: [
                          Checkbox(
                            value: replaceExisting,
                            onChanged: (v) => setDialogState(() {
                              userToggledReplace = true;
                              replaceExisting = v ?? false;
                            }),
                          ),
                          GestureDetector(
                            onTap: () => setDialogState(() {
                              userToggledReplace = true;
                              replaceExisting = !replaceExisting;
                            }),
                            child: Text(
                              'Restore full backup',
                              style: GoogleFonts.inter(fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (looksLikeDelveBackup) ...[
                    const SizedBox(height: 6),
                    Text(
                      replaceExisting
                          ? 'Restores your exact decks, today\'s words, archive, and streak.'
                          : 'Merges slips, decks, archive, and streak with your current data.',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  final count = await controller.importFromString(
                    ctrl.text,
                    replaceExisting: replaceExisting,
                  );
                  if (!context.mounted) return;
                  Navigator.of(dialogCtx).pop();
                  final streak = controller.state.streakDays;
                  showUtopiaSnackBar(
                    context,
                    message: count > 0
                        ? (streak > 0
                            ? 'Imported $count ${count == 1 ? 'slip' : 'slips'} • ${streak}d streak restored.'
                            : 'Imported $count ${count == 1 ? 'slip' : 'slips'}.')
                        : 'Nothing imported — check format.',
                    tone: count > 0
                        ? UtopiaSnackBarTone.success
                        : UtopiaSnackBarTone.info,
                  );
                },
                child: Text(replaceExisting ? 'Restore' : 'Import'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _confirmClearData(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Clear all slips?'),
        content: const Text(
          'This removes all slips, packets, and Archive history from your Delve workspace. Export a JSON backup first if you want to keep them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colorScheme.error,
              foregroundColor: colorScheme.onError,
            ),
            onPressed: () async {
              await controller.clearAllData();
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
  }

  String _accountLabel() {
    if (Firebase.apps.isEmpty) return 'Local workspace';
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return 'Not signed in';
      final name = (user.displayName ?? '').trim();
      return name.isNotEmpty ? name : (user.email ?? 'Signed in');
    } catch (_) {
      return 'Local workspace';
    }
  }

  String? _accountEmail() {
    if (Firebase.apps.isEmpty) return null;
    try {
      return FirebaseAuth.instance.currentUser?.email;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final useTwoCol = embeddedInShell && screenWidth >= 1040;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final delveState = controller.state;
        final email = _accountEmail();

        final remindersAndSync = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _SectionLabel('REMINDER NOTIFICATIONS'),
            const SizedBox(height: 10),
            DelveRemindersContent(controller: controller),
            const SizedBox(height: 24),
            const _SectionLabel('CLOUD SYNC'),
            const SizedBox(height: 10),
            _SettingsGroup(
              children: [
                ListTile(
                  leading: Icon(
                    controller.isSignedIn
                        ? Icons.cloud_done_outlined
                        : Icons.cloud_off_outlined,
                    color: colorScheme.primary,
                  ),
                  title: Text(_accountLabel()),
                  subtitle: Text(
                    delveState.syncError ??
                        (delveState.isSyncing
                            ? 'Syncing with Firestore...'
                            : delveState.hasPendingCloudSync
                                ? '${email ?? 'Utopia account'} • Sync pending'
                                : (email != null
                                    ? '$email • Synced'
                                    : 'Local storage only')),
                  ),
                  trailing: delveState.isSyncing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : TextButton(
                          onPressed: controller.isSignedIn
                              ? () => controller.syncWithCloud()
                              : null,
                          child: const Text('Sync now'),
                        ),
                ),
              ],
            ),
          ],
        );

        final studyAndData = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _SectionLabel('GUIDE'),
            const SizedBox(height: 10),
            _SettingsGroup(
              children: [
                ListTile(
                  leading: Icon(
                    Icons.help_outline_rounded,
                    color: colorScheme.primary,
                  ),
                  title: const Text('How to play'),
                  subtitle: const Text('Quick guide to slips & decks'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showDelveHowToPlayDialog(context),
                ),
              ],
            ),
            const SizedBox(height: 24),
            const _SectionLabel('STUDY & TYPOGRAPHY'),
            const SizedBox(height: 10),
            _SettingsGroup(
              children: [
                ListTile(
                  leading: Icon(
                    Icons.text_fields_rounded,
                    color: colorScheme.primary,
                  ),
                  title: const Text('Word card font'),
                  subtitle: Text(controller.fontPreset.name),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showFontPicker(context),
                ),
                const Divider(height: 1, indent: 56),
                SwitchListTile.adaptive(
                  secondary: Icon(
                    Icons.translate_rounded,
                    color: colorScheme.primary,
                  ),
                  title: const Text('Word suggestions'),
                  subtitle: const Text(
                    'Auto-detect speech, meanings, and examples',
                  ),
                  value: controller.autoSuggestions,
                  activeTrackColor: colorScheme.primary,
                  onChanged: (v) => controller.setAutoSuggestions(v),
                ),
                const Divider(height: 1, indent: 56),
                ListTile(
                  leading: Icon(
                    Icons.palette_outlined,
                    color: colorScheme.primary,
                  ),
                  title: const Text('Theme'),
                  subtitle: const Text(
                    'Automatically follows your active Utopia theme',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            _SectionLabel('DATA (${delveState.slips.length} SLIPS)'),
            const SizedBox(height: 10),
            _SettingsGroup(
              children: [
                ListTile(
                  leading:
                      Icon(Icons.download_rounded, color: colorScheme.primary),
                  title: const Text('Export JSON backup'),
                  subtitle: const Text('Full decks, archive & streak history'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _exportBackup(context, asJson: true),
                ),
                const Divider(height: 1, indent: 56),
                ListTile(
                  leading: Icon(Icons.notes_rounded, color: colorScheme.primary),
                  title: const Text('Export plain text'),
                  subtitle: const Text('Word: meaning list'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _exportBackup(context, asJson: false),
                ),
                const Divider(height: 1, indent: 56),
                ListTile(
                  leading:
                      Icon(Icons.upload_rounded, color: colorScheme.primary),
                  title: const Text('Import'),
                  subtitle: const Text('JSON backup or "word: meaning" list'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showImportDialog(context),
                ),
                const Divider(height: 1, indent: 56),
                ListTile(
                  leading:
                      Icon(Icons.delete_sweep_outlined, color: colorScheme.error),
                  title: Text(
                    'Clear all data',
                    style: TextStyle(color: colorScheme.error),
                  ),
                  subtitle: const Text('Remove all slips and decks'),
                  onTap: () => _confirmClearData(context),
                ),
              ],
            ),
          ],
        );

        return Scaffold(
          backgroundColor: colorScheme.surfaceContainerLowest,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: useTwoCol ? 1140 : 740),
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    embeddedInShell ? 36 : 24,
                    embeddedInShell ? 24 : 20,
                    embeddedInShell ? 36 : 24,
                    48,
                  ),
                  children: [
                    Row(
                      children: [
                        if (!embeddedInShell) ...[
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
                        Text(
                          'Settings',
                          style: GoogleFonts.inter(
                            fontSize: embeddedInShell ? 30 : 28,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.9,
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    if (useTwoCol)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: remindersAndSync),
                          const SizedBox(width: 24),
                          Expanded(child: studyAndData),
                        ],
                      )
                    else ...[
                      remindersAndSync,
                      const SizedBox(height: 24),
                      studyAndData,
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

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: GoogleFonts.robotoMono(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 1.1,
        color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(
              alpha: 0.7,
            ),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  final List<Widget> children;
  const _SettingsGroup({required this.children});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}
