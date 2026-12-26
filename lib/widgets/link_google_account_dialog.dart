import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/quick_auth_service.dart';
import '../widgets/m3_expressive_shape_loader.dart';

/// Launches the Google link / account-transfer flow from any screen and shows
/// confirmation / feedback dialogs.
Future<bool> runLinkOrTransferGoogleFlow(BuildContext context) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final result = await QuickAuthService.instance.linkOrTransferGoogleAccount(
      confirmTransfer: (googleEmail) async {
        if (!context.mounted) return false;
        final cs = Theme.of(context).colorScheme;
        final emailLabel = (googleEmail ?? '').trim().isNotEmpty
            ? ' ($googleEmail)'
            : '';
        final confirmed = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            backgroundColor: cs.surfaceContainerHigh,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: Text(
              'Transfer to existing Google account?',
              style: GoogleFonts.inter(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            content: Text(
              'That Google account$emailLabel already has a UTOPIA account.\n\nAll your Quick Login data (saved files, attendance, profile preferences, and quick username if unused) will be transferred to your Google account, and this old Quick Login account will be permanently deleted.',
              style: GoogleFonts.inter(
                fontSize: 13.5,
                height: 1.45,
                color: cs.onSurfaceVariant,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(
                  'Cancel',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                ),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                style: FilledButton.styleFrom(
                  backgroundColor: cs.primary,
                  foregroundColor: cs.onPrimary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  'Transfer & delete old',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        );
        return confirmed == true;
      },
    );

    if (result.outcome == QuickGoogleLinkOutcome.cancelled) {
      return false;
    }

    final message = result.outcome == QuickGoogleLinkOutcome.transferred
        ? 'Transferred data to Google account${result.email != null ? ' (${result.email})' : ''} and removed old Quick Login.'
        : 'Google account linked${result.email != null ? ' (${result.email})' : ''}. Your account is now permanent!';

    messenger?.showSnackBar(
      SnackBar(
        content: Text(message, style: GoogleFonts.inter(fontSize: 13)),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ),
    );
    return true;
  } catch (e) {
    final msg = e is QuickAuthException
        ? e.message
        : e.toString().replaceFirst('Exception: ', '').trim();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          msg.isEmpty ? 'Failed to link Google account.' : msg,
          style: GoogleFonts.inter(fontSize: 13),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return false;
  }
}

/// Persistent pop-up urging Quick Login users (both legacy and 24h temp)
/// to link their Google account and transfer their data.
class LinkGoogleAccountDialog extends StatefulWidget {
  const LinkGoogleAccountDialog({
    super.key,
    required this.isTempAccount,
    this.expiresAt,
  });

  final bool isTempAccount;
  final DateTime? expiresAt;

  static Future<bool?> show(
    BuildContext context, {
    required bool isTempAccount,
    DateTime? expiresAt,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => LinkGoogleAccountDialog(
        isTempAccount: isTempAccount,
        expiresAt: expiresAt,
      ),
    );
  }

  @override
  State<LinkGoogleAccountDialog> createState() =>
      _LinkGoogleAccountDialogState();
}

class _LinkGoogleAccountDialogState extends State<LinkGoogleAccountDialog> {
  bool _linking = false;
  String? _error;

  Future<void> _handleLink() async {
    setState(() {
      _linking = true;
      _error = null;
    });
    final ok = await runLinkOrTransferGoogleFlow(context);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _linking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final remaining = widget.expiresAt != null
        ? QuickAuthService.formatRemainingTime(widget.expiresAt!)
        : null;

    return AlertDialog(
      backgroundColor: cs.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      title: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: (widget.isTempAccount ? cs.errorContainer : cs.primaryContainer)
                  .withValues(alpha: 0.9),
              shape: BoxShape.circle,
            ),
            child: Icon(
              widget.isTempAccount
                  ? Icons.timer_outlined
                  : Icons.link_rounded,
              size: 26,
              color: widget.isTempAccount
                  ? cs.onErrorContainer
                  : cs.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            widget.isTempAccount
                ? 'Temporary Quick Login'
                : 'Link your Google account',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 18.5,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              color: cs.onSurface,
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.isTempAccount && remaining != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: cs.errorContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                remaining == 'Expired'
                    ? 'Account expired'
                    : 'Deletes permanently in $remaining',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: cs.onErrorContainer,
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          Text(
            widget.isTempAccount
                ? 'This Quick Login account will automatically expire and be permanently deleted after 24 hours.\n\nLink your Google account now to transfer your data and keep your account permanently.'
                : 'Quick Login-only accounts are being replaced by Google Sign-In.\n\nLink your Google account now to transfer your data and remove the old Quick Login account. If you already have a Google UTOPIA account, your data will merge into it.',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              height: 1.45,
              color: cs.onSurfaceVariant,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: cs.error,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
      actionsAlignment: MainAxisAlignment.center,
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      actions: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.icon(
              onPressed: _linking ? null : _handleLink,
              icon: _linking
                  ? M3ExpressiveShapeLoader(
                      size: 16,
                      showContainer: false,
                      color: cs.onPrimary,
                    )
                  : const Icon(Icons.g_mobiledata_rounded, size: 22),
              label: Text(
                _linking
                    ? 'Linking Google...'
                    : (widget.isTempAccount
                        ? 'Link Google to keep account'
                        : 'Link & transfer to Google'),
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: _linking ? null : () => Navigator.of(context).pop(false),
              child: Text(
                'Later',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Compact persistent banner shown in AppShell / Profile for Quick-only users.
class QuickLinkGoogleBanner extends StatelessWidget {
  const QuickLinkGoogleBanner({
    super.key,
    required this.user,
    required this.userData,
    required this.onLinkTap,
    this.margin = const EdgeInsets.fromLTRB(16, 8, 16, 4),
  });

  final User? user;
  final Map<String, dynamic>? userData;
  final VoidCallback onLinkTap;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    if (!QuickAuthService.isQuickOnlyAccount(user, userData)) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;
    final isTemp = QuickAuthService.isTempQuickAccount(user, userData);
    final exp = QuickAuthService.quickExpiresAt(userData);
    final remaining =
        exp != null ? QuickAuthService.formatRemainingTime(exp) : null;

    final bgColor = isTemp
        ? cs.errorContainer
        : cs.primaryContainer.withValues(alpha: 0.75);
    final fgColor = isTemp ? cs.onErrorContainer : cs.onPrimaryContainer;

    return Padding(
      padding: margin,
      child: Material(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onLinkTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(
                  isTemp ? Icons.timer_outlined : Icons.link_rounded,
                  size: 19,
                  color: fgColor,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        isTemp
                            ? (remaining != null && remaining != 'Expired'
                                ? 'Temp Quick Login · Deletes in $remaining'
                                : 'Temporary 24h Quick Login')
                            : 'Link your Google account',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: fgColor,
                        ),
                      ),
                      Text(
                        isTemp
                            ? 'Tap to link Google & keep your account permanently'
                            : 'Tap to transfer your data to Google Sign-In',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: fgColor.withValues(alpha: 0.88),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surface.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Link',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: cs.primary,
                    ),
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
