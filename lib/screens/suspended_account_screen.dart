import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../main.dart';
import '../services/cache_service.dart';
import '../services/email_service.dart';
import '../services/moderation_service.dart';
import '../services/platform_support.dart';
import '../services/role_service.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/utopia_snackbar.dart';
import 'app_shell.dart';

class SuspendedAccountScreen extends StatefulWidget {
  final User user;
  final UserModerationState moderationState;
  final VoidCallback? onRecheck;

  const SuspendedAccountScreen({
    super.key,
    required this.user,
    required this.moderationState,
    this.onRecheck,
  });

  @override
  State<SuspendedAccountScreen> createState() => _SuspendedAccountScreenState();
}

class _SuspendedAccountScreenState extends State<SuspendedAccountScreen> {
  final _subjectController = TextEditingController();
  final _messageController = TextEditingController();
  bool _sendingMail = false;
  bool _mailSent = false;
  bool _signingOut = false;
  Timer? _countdownTimer;

  static const String _developerEmail = 'johnmosesg150@gmail.com';

  @override
  void initState() {
    super.initState();
    final isPermanent = widget.moderationState.isPermanentlyBanned;
    _subjectController.text = isPermanent
        ? 'Account Ban Appeal - ${widget.user.displayName ?? widget.user.email ?? widget.user.uid}'
        : 'Account Suspension Appeal - ${widget.user.displayName ?? widget.user.email ?? widget.user.uid}';

    if (widget.moderationState.isTemporarilySuspended) {
      _countdownTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!mounted) return;
        final until = widget.moderationState.suspendedUntil;
        if (until != null && !until.isAfter(DateTime.now())) {
          _countdownTimer?.cancel();
          widget.onRecheck?.call();
        } else {
          setState(() {});
        }
      });
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _subjectController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _sendInAppMail() async {
    final subject = _subjectController.text.trim();
    final body = _messageController.text.trim();
    if (body.isEmpty) {
      showUtopiaSnackBar(
        context,
        message: 'Please write a message explaining your appeal.',
        tone: UtopiaSnackBarTone.error,
      );
      return;
    }

    setState(() => _sendingMail = true);
    try {
      final state = widget.moderationState;
      final statusLine = state.isPermanentlyBanned
          ? 'Permanent Ban'
          : 'Temporary Suspension (until ${state.suspendedUntil != null ? DateFormat('MMM d, yyyy • h:mm a').format(state.suspendedUntil!.toLocal()) : 'unknown'})';

      final formattedMessage = '''
[IN-APP ACCOUNT APPEAL]
Account UID: ${widget.user.uid}
Account Name: ${widget.user.displayName ?? 'Student'}
Account Email: ${widget.user.email ?? 'N/A'}
Status: $statusLine
Admin Reason: ${state.banReason.isNotEmpty ? state.banReason : 'Not specified'}

User Message:
$body
''';

      final ok = await EmailService().sendIssueReport(
        userName: widget.user.displayName ?? 'Suspended Student',
        userEmail: widget.user.email ?? 'unknown@utopia.app',
        title: subject.isNotEmpty ? subject : 'Account Suspension / Ban Appeal',
        description: formattedMessage,
        imageUrls: 'Account Appeal (No attachments)',
      );

      if (!mounted) return;
      if (ok) {
        setState(() {
          _mailSent = true;
        });
        _messageController.clear();
        showUtopiaSnackBar(
          context,
          message: 'Your mail has been sent to the developer.',
          tone: UtopiaSnackBarTone.success,
        );
      } else {
        showUtopiaSnackBar(
          context,
          message: 'Could not send in-app mail. Try again or use external email.',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to send mail: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _sendingMail = false);
    }
  }

  Future<void> _openExternalMailFallback() async {
    final subject = Uri.encodeComponent(_subjectController.text.trim());
    final body = Uri.encodeComponent(
      'UID: ${widget.user.uid}\n'
      'Email: ${widget.user.email ?? ''}\n'
      'Status: ${widget.moderationState.accountStatusLabel}\n'
      'Reason: ${widget.moderationState.banReason}\n\n'
      '${_messageController.text.trim()}',
    );
    final uri = Uri.parse('mailto:$_developerEmail?subject=$subject&body=$body');
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'No external email app available. Use the in-app form above.',
          tone: UtopiaSnackBarTone.info,
        );
      }
    }
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    try {
      RoleService().clearCache();
      ModerationService.instance.clearCache();
      try {
        await CacheService().deleteAppSetting('cached_university_id');
        await CacheService().deleteAppSetting('cached_university_name');
      } catch (_) {}
      AppShell.resetSession();
      U.clearCachedUniversity();
      if (!kIsWeb && PlatformSupport.supportsGoogleSignIn) {
        try {
          await GoogleSignIn.instance.signOut();
        } catch (_) {}
      }
      await FirebaseAuth.instance.signOut();
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.moderationState;
    final isPermanent = state.isPermanentlyBanned;
    final until = state.suspendedUntil?.toLocal();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: U.bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: U.red.withValues(alpha: isDark ? 0.16 : 0.1),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: U.red.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Icon(
                        isPermanent
                            ? Icons.block_rounded
                            : Icons.hourglass_top_rounded,
                        color: U.red,
                        size: 32,
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    isPermanent ? 'Account Banned' : 'Account Suspended',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(
                      color: U.text,
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isPermanent
                        ? 'Your UTOPIA account has been permanently banned by an administrator.'
                        : 'Your UTOPIA account has been temporarily suspended.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      color: U.sub,
                      fontSize: 13.5,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Status & Reason card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: U.card,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: U.border.withValues(alpha: 0.6)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: U.red.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                isPermanent
                                    ? 'PERMANENT BAN'
                                    : 'TEMPORARY SUSPENSION',
                                style: GoogleFonts.outfit(
                                  color: U.red,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                            const Spacer(),
                            if (!isPermanent && until != null)
                              Text(
                                ModerationService.formatExpiry(until),
                                style: GoogleFonts.outfit(
                                  color: U.primary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                        if (!isPermanent && until != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            'Access restores on',
                            style: GoogleFonts.outfit(
                              color: U.dim,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            DateFormat('EEE, MMM d, yyyy • h:mm a').format(until),
                            style: GoogleFonts.plusJakartaSans(
                              color: U.text,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Text(
                          'Reason',
                          style: GoogleFonts.outfit(
                            color: U.dim,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          state.banReason.isNotEmpty
                              ? state.banReason
                              : 'Violation of UTOPIA community guidelines.',
                          style: GoogleFonts.plusJakartaSans(
                            color: U.text,
                            fontSize: 13.5,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Signed in as ${widget.user.email ?? widget.user.uid}',
                          style: GoogleFonts.plusJakartaSans(
                            color: U.sub,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),

                  // In-app Mail / Appeal Card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: U.card,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: U.border.withValues(alpha: 0.6)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.mail_outline_rounded,
                                color: U.primary, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Mail Developer (In-App)',
                                style: GoogleFonts.outfit(
                                  color: U.text,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Think this was a mistake or want to request a review? Send a message directly from here.',
                          style: GoogleFonts.plusJakartaSans(
                            color: U.sub,
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (_mailSent)
                          Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: U.green.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: U.green.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.check_circle_rounded,
                                    color: U.green, size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Appeal sent! We will review your account and respond to ${widget.user.email ?? 'your email'}.',
                                    style: GoogleFonts.plusJakartaSans(
                                      color: U.text,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        TextField(
                          controller: _subjectController,
                          style: GoogleFonts.plusJakartaSans(
                            color: U.text,
                            fontSize: 13.5,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Subject',
                            labelStyle: GoogleFonts.outfit(color: U.sub),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _messageController,
                          maxLines: 4,
                          style: GoogleFonts.plusJakartaSans(
                            color: U.text,
                            fontSize: 13.5,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Your message / appeal',
                            hintText:
                                'Explain what happened or why your access should be restored...',
                            labelStyle: GoogleFonts.outfit(color: U.sub),
                            hintStyle: GoogleFonts.plusJakartaSans(
                              color: U.dim,
                              fontSize: 12.5,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          height: 46,
                          child: FilledButton.icon(
                            onPressed: _sendingMail ? null : _sendInAppMail,
                            icon: _sendingMail
                                ? const M3ExpressiveShapeLoader(
                                    size: 18,
                                    showContainer: false,
                                    color: Colors.white,
                                  )
                                : const Icon(Icons.send_rounded, size: 18),
                            label: Text(
                              _sendingMail
                                  ? 'Sending Mail...'
                                  : (_mailSent
                                      ? 'Send Another Message'
                                      : 'Send Mail In-App'),
                              style: GoogleFonts.outfit(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: U.primary,
                              foregroundColor: U.colorScheme.onPrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Center(
                          child: TextButton.icon(
                            onPressed: _openExternalMailFallback,
                            icon: const Icon(Icons.open_in_new_rounded, size: 15),
                            label: Text(
                              'Or open in Mail app',
                              style: GoogleFonts.outfit(
                                color: U.sub,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),
                  Row(
                    children: [
                      if (!isPermanent)
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              widget.onRecheck?.call();
                            },
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: Text(
                              'Check Status',
                              style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: U.text,
                              side: BorderSide(color: U.border),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      if (!isPermanent) const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _signingOut ? null : _signOut,
                          icon: Icon(Icons.logout_rounded, size: 18, color: U.red),
                          label: Text(
                            _signingOut ? 'Signing Out...' : 'Sign Out',
                            style: GoogleFonts.outfit(
                              color: U.red,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: U.red.withValues(alpha: 0.45)),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
