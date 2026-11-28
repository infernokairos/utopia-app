import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/broadcast_service.dart';
import '../widgets/utopia_snackbar.dart';

class BroadcastScreen extends StatefulWidget {
  const BroadcastScreen({super.key});

  @override
  State<BroadcastScreen> createState() => _BroadcastScreenState();
}

class _BroadcastScreenState extends State<BroadcastScreen> {
  final _titleController = TextEditingController();
  final _messageController = TextEditingController();
  bool _sending = false;

  String get _senderName =>
      FirebaseAuth.instance.currentUser?.displayName ?? 'Admin';

  bool get _canSend =>
      _titleController.text.trim().isNotEmpty &&
      _messageController.text.trim().isNotEmpty &&
      !_sending;

  @override
  void initState() {
    super.initState();
    _titleController.addListener(_handleInputChanged);
    _messageController.addListener(_handleInputChanged);
  }

  @override
  void dispose() {
    _titleController.removeListener(_handleInputChanged);
    _messageController.removeListener(_handleInputChanged);
    _titleController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  void _handleInputChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _sendBroadcast() async {
    final title = _titleController.text.trim();
    final message = _messageController.text.trim();

    if (title.isEmpty || message.isEmpty) {
      return;
    }

    setState(() => _sending = true);

    try {
      await BroadcastService.sendBroadcast(
        title: title,
        message: message,
        senderName: _senderName,
      );

      if (!mounted) return;

      _titleController.clear();
      _messageController.clear();
      showUtopiaSnackBar(
        context,
        message: 'Broadcast sent successfully',
        tone: UtopiaSnackBarTone.success,
      );
    } catch (_) {
      if (!mounted) return;
      showUtopiaSnackBar(
        context,
        message: 'Failed to send broadcast',
        tone: UtopiaSnackBarTone.error,
      );
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final previewTitle = _titleController.text.trim().isEmpty
        ? 'Your title will appear here'
        : _titleController.text.trim();
    final previewMessage = _messageController.text.trim().isEmpty
        ? 'Your message preview will appear here.'
        : _messageController.text.trim();

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 32),
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.arrow_back_rounded),
                      color: cs.onSurface,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      tooltip: 'Back',
                    ),
                    const SizedBox(width: 12),
                    Text.rich(
                      TextSpan(
                        text: 'broadcast',
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1.1,
                        ),
                        children: [
                          TextSpan(
                            text: '.',
                            style: TextStyle(color: cs.primary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.only(left: 40),
                  child: Text(
                    'Send an urgent notification to all students',
                    style: GoogleFonts.inter(
                      color: cs.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _titleController,
                  maxLength: 60,
                  style: GoogleFonts.inter(color: cs.onSurface, fontSize: 15),
                  decoration: InputDecoration(
                    labelText: 'Title',
                    hintText: 'e.g. Lab cancelled today',
                    labelStyle: GoogleFonts.inter(color: cs.onSurfaceVariant),
                    hintStyle: GoogleFonts.inter(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                    ),
                    filled: true,
                    fillColor: cs.surfaceContainer,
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
                      borderSide: BorderSide(color: cs.primary, width: 1.4),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _messageController,
                  maxLength: 200,
                  maxLines: 4,
                  style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14.5),
                  decoration: InputDecoration(
                    labelText: 'Message',
                    hintText: 'e.g. BEEE lab is cancelled. Report to classroom.',
                    labelStyle: GoogleFonts.inter(color: cs.onSurfaceVariant),
                    hintStyle: GoogleFonts.inter(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                    ),
                    filled: true,
                    fillColor: cs.surfaceContainer,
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
                      borderSide: BorderSide(color: cs.primary, width: 1.4),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.campaign_outlined,
                            size: 17,
                            color: cs.primary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Preview',
                            style: GoogleFonts.inter(
                              color: cs.primary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        previewTitle,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '$previewMessage\n— $_senderName',
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 13.5,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 28),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    onPressed: _canSend ? _sendBroadcast : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      shape: const StadiumBorder(),
                    ),
                    child: _sending
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: cs.onPrimary,
                            ),
                          )
                        : Text(
                            'Send to all students',
                            style: GoogleFonts.inter(
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                            ),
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
