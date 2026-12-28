import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/delve_controller.dart';
import '../services/notification_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import 'delve/delve_reminders_sheet.dart';

class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen>
    with WidgetsBindingObserver {
  bool _isLoading = true;
  bool _chatEnabled = true;
  String _utopiaChatMode = 'replies'; // 'all', 'replies', 'off'
  bool _wavesEnabled = true;
  bool _followsEnabled = true;

  bool _systemPermissionsGranted = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPreferences();
    _checkSystemPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkSystemPermissions();
    }
  }

  Future<void> _checkSystemPermissions() async {
    final granted =
        await NotificationService.areNotificationPermissionsEnabled();
    if (mounted && granted != _systemPermissionsGranted) {
      setState(() => _systemPermissionsGranted = granted);
    }
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();

    if (!mounted) return;
    setState(() {
      _chatEnabled = prefs.getBool('pref_notif_chat') ?? true;
      _utopiaChatMode =
          prefs.getString('pref_notif_utopia_chat_mode') ?? 'replies';
      _wavesEnabled = prefs.getBool('pref_notif_waves') ?? true;
      _followsEnabled = prefs.getBool('pref_notif_follows') ?? true;
      _isLoading = false;
    });

    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null && uid.isNotEmpty) {
      try {
        final doc =
            await FirebaseFirestore.instance.collection('users').doc(uid).get();
        if (doc.exists && mounted) {
          final data = doc.data() ?? {};
          final notifPrefs =
              (data['notification_preferences'] as Map<String, dynamic>?) ?? {};

          setState(() {
            _chatEnabled = notifPrefs['chat'] as bool? ??
                data['notif_chat_enabled'] as bool? ??
                _chatEnabled;
            _utopiaChatMode = (notifPrefs['utopia_chat'] as String?) ??
                (data['notif_utopia_chat_mode'] as String?) ??
                _utopiaChatMode;
            _wavesEnabled = notifPrefs['waves'] as bool? ??
                data['notif_waves_enabled'] as bool? ??
                _wavesEnabled;
            _followsEnabled = notifPrefs['follows'] as bool? ??
                data['notif_follows_enabled'] as bool? ??
                _followsEnabled;
          });

          await prefs.setBool('pref_notif_chat', _chatEnabled);
          await prefs.setString('pref_notif_utopia_chat_mode', _utopiaChatMode);
          await prefs.setBool('pref_notif_waves', _wavesEnabled);
          await prefs.setBool('pref_notif_follows', _followsEnabled);
        }
      } catch (_) {}
    }
  }

  Future<void> _syncToFirestore({String? updatedBoolKey, bool? value}) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty) return;

    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).set({
        'notification_preferences': {
          'chat': _chatEnabled,
          'utopia_chat': _utopiaChatMode,
          'waves': _wavesEnabled,
          'follows': _followsEnabled,
        },
        if (updatedBoolKey != null && value != null)
          'notif_${updatedBoolKey}_enabled': value,
        'notif_chat_enabled': _chatEnabled,
        'notif_utopia_chat_mode': _utopiaChatMode,
        'notif_waves_enabled': _wavesEnabled,
        'notif_follows_enabled': _followsEnabled,
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Error updating notification preferences: $e');
    }
  }

  Future<void> _updateUtopiaChatMode(String mode) async {
    if (_utopiaChatMode == mode) return;
    HapticFeedback.selectionClick();

    setState(() => _utopiaChatMode = mode);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pref_notif_utopia_chat_mode', mode);
    await _syncToFirestore();
  }

  Future<void> _updatePreference(String key, bool value) async {
    HapticFeedback.selectionClick();

    setState(() {
      switch (key) {
        case 'chat':
          _chatEnabled = value;
          break;
        case 'waves':
          _wavesEnabled = value;
          break;
        case 'follows':
          _followsEnabled = value;
          break;
      }
    });

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('pref_notif_$key', value);
    await _syncToFirestore(updatedBoolKey: key, value: value);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDesktop = isDesktopLayout(context);

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        child: _isLoading
            ? const Center(child: M3ExpressiveShapeLoader(size: 64))
            : ListView(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  isDesktop ? 32 : 20,
                  isDesktop ? 24 : 14,
                  isDesktop ? 32 : 20,
                  40,
                ),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: isDesktop ? 720 : 620),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                      // ── Quiet Interceptor Header ──
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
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
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                text: 'notifications',
                                style: GoogleFonts.inter(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -1.1,
                                  color: cs.onSurface,
                                ),
                                children: [
                                  TextSpan(
                                    text: '.',
                                    style: TextStyle(color: cs.primary),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),

                      if (!_systemPermissionsGranted) ...[
                        _SystemPermissionBanner(
                          onEnable: () async {
                            await NotificationService
                                .ensureNotificationPermissions();
                            await _checkSystemPermissions();
                          },
                        ),
                        const SizedBox(height: 22),
                      ],

                      // ── Messages ──
                      const _SectionHeader('Messages'),
                      _SettingsGroup(
                        children: [
                          _ToggleSettingsTile(
                            icon: Icons.chat_bubble_outline_rounded,
                            title: 'Direct messages',
                            subtitle: '1-on-1 chats and shared notes',
                            value: _chatEnabled,
                            onChanged: (val) => _updatePreference('chat', val),
                          ),
                          _UtopiaChatModeTile(
                            mode: _utopiaChatMode,
                            onChanged: _updateUtopiaChatMode,
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),

                      // ── Activity ──
                      const _SectionHeader('Activity'),
                      _SettingsGroup(
                        children: [
                          _ToggleSettingsTile(
                            icon: Icons.waving_hand_outlined,
                            title: 'Howdies',
                            subtitle: 'When classmates send you a howdy',
                            value: _wavesEnabled,
                            onChanged: (val) =>
                                _updatePreference('waves', val),
                          ),
                          _ToggleSettingsTile(
                            icon: Icons.person_add_outlined,
                            title: 'Friend requests',
                            subtitle: 'New requests and accepted friends',
                            value: _followsEnabled,
                            onChanged: (val) =>
                                _updatePreference('follows', val),
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),

                      // ── Study & Vocabulary ──
                      const _SectionHeader('Study & Vocabulary'),
                      ListenableBuilder(
                        listenable: DelveController.instance,
                        builder: (context, _) {
                          final delveReminders =
                              DelveController.instance.reminderPrefs;
                          return _SettingsGroup(
                            children: [
                              Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () => showDelveRemindersSheet(context),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 14,
                                    ),
                                    child: Row(
                                      children: [
                                        SizedBox(
                                          width: 38,
                                          child: Center(
                                            child: Icon(
                                              delveReminders.enabled
                                                  ? Icons
                                                      .notifications_active_outlined
                                                  : Icons.style_outlined,
                                              size: 22,
                                              color: delveReminders.enabled
                                                  ? cs.primary
                                                  : cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                'Delve reminders',
                                                style: GoogleFonts.inter(
                                                  fontSize: 15.5,
                                                  fontWeight: FontWeight.w500,
                                                  letterSpacing: -0.2,
                                                  color: cs.onSurface,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                delveReminders.summaryText(),
                                                style: GoogleFonts.inter(
                                                  fontSize: 12.5,
                                                  height: 1.25,
                                                  color: cs.onSurfaceVariant
                                                      .withValues(alpha: 0.8),
                                                ),
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Icon(
                                          Icons.chevron_right_rounded,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 28),

                      Center(
                        child: Text(
                          'Preferences sync across devices',
                          style: GoogleFonts.inter(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _SystemPermissionBanner extends StatelessWidget {
  final VoidCallback onEnable;

  const _SystemPermissionBanner({required this.onEnable});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(
            Icons.notifications_off_outlined,
            color: cs.error,
            size: 22,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'System alerts off',
                  style: GoogleFonts.inter(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Enable device notifications to receive live alerts',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    height: 1.25,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.tonal(
            onPressed: onEnable,
            style: FilledButton.styleFrom(
              backgroundColor: cs.error.withValues(alpha: 0.14),
              foregroundColor: cs.error,
              elevation: 0,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(
                borderRadius: M3Shapes.fullRadius,
              ),
            ),
            child: Text(
              'Enable',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader(this.title);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 12, bottom: 8),
      child: Text(
        title,
        style: GoogleFonts.inter(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
          color: cs.onSurfaceVariant.withValues(alpha: 0.85),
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
    final cs = Theme.of(context).colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: 68,
                endIndent: 16,
                color: cs.outlineVariant.withValues(alpha: 0.22),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _ToggleSettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _ToggleSettingsTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              SizedBox(
                width: 38,
                child: Center(
                  child: Icon(
                    icon,
                    size: 22,
                    color: value ? cs.primary : cs.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.2,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        height: 1.25,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Switch.adaptive(
                value: value,
                activeTrackColor: cs.primary,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UtopiaChatModeTile extends StatelessWidget {
  final String mode;
  final ValueChanged<String> onChanged;

  const _UtopiaChatModeTile({
    required this.mode,
    required this.onChanged,
  });

  static const _options = [
    (mode: 'all', label: 'All'),
    (mode: 'replies', label: 'Replies'),
    (mode: 'off', label: 'Muted'),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final subtitle = switch (mode) {
      'all' => 'Every new campus chat message',
      'replies' => 'Only when someone replies to you',
      _ => 'Campus chat notifications muted',
    };

    final icon = switch (mode) {
      'all' => Icons.forum_outlined,
      'replies' => Icons.reply_all_rounded,
      _ => Icons.notifications_off_outlined,
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 38,
                child: Center(
                  child: Icon(
                    icon,
                    size: 22,
                    color: mode == 'off' ? cs.onSurfaceVariant : cs.primary,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Utopia chat',
                      style: GoogleFonts.inter(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.2,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        height: 1.25,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: M3Shapes.fullRadius,
            ),
            child: Row(
              children: _options.map((option) {
                final isSelected = mode == option.mode;
                return Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChanged(option.mode),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: isSelected ? cs.primary : Colors.transparent,
                        borderRadius: M3Shapes.fullRadius,
                      ),
                      child: Center(
                        child: Text(
                          option.label,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight:
                                isSelected ? FontWeight.w600 : FontWeight.w500,
                            color: isSelected
                                ? cs.onPrimary
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}
