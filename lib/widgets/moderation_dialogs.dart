import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../services/moderation_service.dart';
import 'utopia_snackbar.dart';

String formatModerationTimestamp(DateTime? dt) {
  if (dt == null) return 'Just now';
  final diff = DateTime.now().difference(dt);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return DateFormat('MMM d, y').format(dt.toLocal());
}

/// Shared M3 dialog to mute/ban a user from Campus Chat (usable by Admins & Superusers).
Future<bool> showCampusChatBanDialog(
  BuildContext context, {
  required String targetUid,
  required String targetName,
  String initialReason = 'Violated Campus Chat guidelines',
}) async {
  final cs = Theme.of(context).colorScheme;
  final reasonController = TextEditingController(text: initialReason);
  DateTime? selectedUntil = DateTime.now().add(const Duration(days: 1));
  String selectedLabel = '24 Hours';
  bool saving = false;

  final applied = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (dialogCtx, setDialogState) {
        return AlertDialog(
          backgroundColor: cs.surfaceContainerHigh,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: Text(
            'Restrict $targetName in Chat',
            style: GoogleFonts.inter(
              color: cs.onSurface,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Choose duration',
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in [
                    ('24 Hours', const Duration(hours: 24)),
                    ('7 Days', const Duration(days: 7)),
                    ('30 Days', const Duration(days: 30)),
                    ('Permanent', null),
                  ])
                    ChoiceChip(
                      label: Text(option.$1),
                      selected: selectedLabel == option.$1,
                      onSelected: saving
                          ? null
                          : (_) {
                              HapticFeedback.selectionClick();
                              setDialogState(() {
                                selectedLabel = option.$1;
                                selectedUntil = option.$2 == null
                                    ? null
                                    : DateTime.now().add(option.$2!);
                              });
                            },
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: reasonController,
                enabled: !saving,
                maxLines: 2,
                style: GoogleFonts.inter(color: cs.onSurface, fontSize: 13.5),
                decoration: InputDecoration(
                  labelText: 'Reason',
                  labelStyle: GoogleFonts.inter(color: cs.onSurfaceVariant),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogCtx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: cs.error,
                foregroundColor: cs.onError,
              ),
              onPressed: saving
                  ? null
                  : () async {
                      setDialogState(() => saving = true);
                      try {
                        await ModerationService.instance.setCampusChatBan(
                          targetUid: targetUid,
                          banned: true,
                          bannedUntil: selectedUntil,
                          reason: reasonController.text.trim(),
                        );
                        if (dialogCtx.mounted) {
                          Navigator.pop(dialogCtx, true);
                        }
                      } catch (e) {
                        if (dialogCtx.mounted) {
                          setDialogState(() => saving = false);
                          showUtopiaSnackBar(
                            dialogCtx,
                            message: e
                                .toString()
                                .replaceFirst('Bad state: ', ''),
                            tone: UtopiaSnackBarTone.error,
                          );
                        }
                      }
                    },
              child: saving
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: cs.onError,
                      ),
                    )
                  : const Text('Restrict'),
            ),
          ],
        );
      },
    ),
  );

  reasonController.dispose();

  if (applied == true && context.mounted) {
    showUtopiaSnackBar(
      context,
      message: '$targetName restricted from Campus Chat ($selectedLabel)',
      tone: UtopiaSnackBarTone.success,
    );
    return true;
  }
  return false;
}
