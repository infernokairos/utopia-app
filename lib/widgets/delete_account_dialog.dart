import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/account_deletion_service.dart';
import '../theme/m3_expressive_theme.dart';
import 'm3_expressive_shape_loader.dart';

/// Confirmation dialog for permanently deleting the user's UTOPIA account
/// and all associated remote and local data.
class DeleteAccountDialog extends StatefulWidget {
  const DeleteAccountDialog({
    super.key,
    this.onConfirmDelete,
  });

  /// Optional override for testing; defaults to [AccountDeletionService.deleteCurrentAccount].
  final Future<void> Function()? onConfirmDelete;

  static Future<bool?> show(
    BuildContext context, {
    Future<void> Function()? onConfirmDelete,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => DeleteAccountDialog(onConfirmDelete: onConfirmDelete),
    );
  }

  @override
  State<DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<DeleteAccountDialog> {
  final TextEditingController _confirmController = TextEditingController();
  bool _deleting = false;
  String? _error;

  bool get _isConfirmed =>
      _confirmController.text.trim().toUpperCase() == 'DELETE';

  @override
  void initState() {
    super.initState();
    _confirmController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _executeDelete() async {
    if (_deleting || !_isConfirmed) return;
    HapticFeedback.heavyImpact();
    setState(() {
      _deleting = true;
      _error = null;
    });

    try {
      final action = widget.onConfirmDelete ??
          AccountDeletionService.instance.deleteCurrentAccount;
      await action();
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (!mounted) return;
      final raw = e is AccountDeletionException
          ? e.message
          : e.toString().replaceFirst('Exception: ', '').trim();
      setState(() {
        _deleting = false;
        _error = raw.isEmpty
            ? 'Failed to delete account. Please try again.'
            : raw;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      canPop: !_deleting,
      child: AlertDialog(
        backgroundColor: cs.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(
            color: cs.error.withValues(alpha: isDark ? 0.35 : 0.4),
            width: 0.9,
          ),
        ),
        title: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: cs.error.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Icon(
                  Icons.delete_forever_rounded,
                  color: cs.error,
                  size: 26,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Delete Account?',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                color: cs.onSurface,
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'This permanently erases your account and everything tied to it across UTOPIA and this device:',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      _DeleteScopeLine('Profile, credentials & sign-in account'),
                      SizedBox(height: 5),
                      _DeleteScopeLine('Saved files, timetables & Delve progress'),
                      SizedBox(height: 5),
                      _DeleteScopeLine('Chats, campus messages, friends & waves'),
                      SizedBox(height: 5),
                      _DeleteScopeLine('Attendance cache, offline academics & app data'),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Type DELETE to confirm',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _confirmController,
                  enabled: !_deleting,
                  autocorrect: false,
                  textCapitalization: TextCapitalization.characters,
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.0,
                  ),
                  decoration: InputDecoration(
                    hintText: 'DELETE',
                    hintStyle: GoogleFonts.inter(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.45),
                      fontWeight: FontWeight.w500,
                    ),
                    filled: true,
                    fillColor: cs.surfaceContainerLowest,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.5),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.5),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: cs.error, width: 1.3),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: GoogleFonts.inter(
                      color: cs.error,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _deleting ? null : () => Navigator.pop(context, false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: cs.onSurface,
                    side: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.6),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: Text(
                    'Cancel',
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: (!_deleting && _isConfirmed)
                      ? _executeDelete
                      : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.error,
                    foregroundColor: cs.onError,
                    disabledBackgroundColor: cs.error.withValues(alpha: 0.28),
                    disabledForegroundColor: cs.onError.withValues(alpha: 0.55),
                    shape: RoundedRectangleBorder(
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: _deleting
                      ? M3ExpressiveShapeLoader(
                          size: 18,
                          showContainer: false,
                          color: cs.onError,
                        )
                      : Text(
                          'Delete all',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DeleteScopeLine extends StatelessWidget {
  const _DeleteScopeLine(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: cs.error.withValues(alpha: 0.85),
              shape: BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: GoogleFonts.inter(
              color: cs.onSurfaceVariant,
              fontSize: 12,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}
