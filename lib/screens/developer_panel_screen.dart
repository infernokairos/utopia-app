import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../services/academics_service.dart';
import '../services/app_update_service.dart';
import '../services/do_you_know_service.dart';
import '../services/moderation_service.dart';
import '../services/moderator_verification_service.dart';
import '../services/notification_service.dart';
import '../services/rate_app_service.dart';
import '../services/role_service.dart';
import '../services/uni_chat_service.dart';
import '../services/writer_firestore_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';
import 'academics_moderation_screen.dart';
import 'broadcast_screen.dart';
import 'campus_chat_reports_screen.dart';
import 'chat_moderation_screen.dart';
import 'moderator_requests_screen.dart';
import 'user_moderation_screen.dart';
import 'user_reports_moderation_screen.dart';

class DeveloperPanelScreen extends StatefulWidget {
  final bool adminOnlyMode;

  const DeveloperPanelScreen({
    super.key,
    this.adminOnlyMode = false,
  });

  @override
  State<DeveloperPanelScreen> createState() => _DeveloperPanelScreenState();
}

class _DeveloperPanelScreenState extends State<DeveloperPanelScreen> {
  // ── Role & Analytics stats ──
  late AppUserRole _currentRole;
  late bool _roleLoading;
  bool _statsLoading = true;
  int _totalAccounts = 0;
  int _dailyActiveUsers = 0;
  int _weeklyActiveUsers = 0;

  // ── App Update controls ──
  bool _updateExpanded = false;
  bool _updateEnabled = true;
  bool _forceUpdate = false;
  bool _savingUpdate = false;
  bool _whatsNewExpanded = false;
  bool _whatsNewEnabled = true;
  bool _savingWhatsNew = false;
  bool _testingPush = false;
  bool _triggeringPopup = false;
  String _currentAppVersion = '';
  final _latestVersionController = TextEditingController();
  final _minVersionController = TextEditingController();
  final _updateTitleController = TextEditingController();
  final _updateMsgController = TextEditingController();
  final _updateUrlController = TextEditingController();
  final _whatsNewMsgController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final cached = RoleService().cachedRole;
    _currentRole = cached ?? AppUserRole.user;
    _roleLoading = cached == null;
    _loadRole();
    if (!widget.adminOnlyMode) {
      unawaited(RateAppService.instance.ensureLoaded());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadStats();
        _loadUpdateConfig();
      });
    }
  }

  Future<void> _loadRole() async {
    final role = await RoleService().getCurrentRole(forceRefresh: true);
    if (mounted) {
      setState(() {
        _currentRole = role;
        _roleLoading = false;
      });
    }
  }

  bool get _isSuperUser => _currentRole == AppUserRole.superuser;
  bool get _isAdminReplica => widget.adminOnlyMode;
  bool get _hasAccess => _isAdminReplica
      ? (_currentRole == AppUserRole.superuser ||
          _currentRole == AppUserRole.admin)
      : _currentRole == AppUserRole.superuser;

  @override
  void dispose() {
    _latestVersionController.dispose();
    _minVersionController.dispose();
    _updateTitleController.dispose();
    _updateMsgController.dispose();
    _updateUrlController.dispose();
    _whatsNewMsgController.dispose();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    if (_isAdminReplica) {
      await _loadRole();
      return;
    }
    await Future.wait([
      _loadRole(),
      _loadStats(),
      _loadUpdateConfig(),
    ]);
  }

  Future<void> _loadUpdateConfig() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();

      if (mounted) {
        setState(() {
          _currentAppVersion = packageInfo.version;
          if (packageInfo.buildNumber.isNotEmpty) {
            _currentAppVersion += '+${packageInfo.buildNumber}';
          }
        });
      }

      final doc = await FirebaseFirestore.instance
          .collection('config')
          .doc('app_config')
          .get();

      if (doc.exists) {
        final data = doc.data() ?? {};

        if (mounted) {
          setState(() {
            _updateEnabled = data['update_enabled'] as bool? ?? true;
            _forceUpdate = data['force_update'] as bool? ?? false;
            _whatsNewEnabled = data['whats_new_enabled'] as bool? ?? true;
            _latestVersionController.text =
                data['latest_version'] as String? ?? _currentAppVersion;
            _minVersionController.text =
                data['min_supported_version'] as String? ?? '0.0.0';
            _updateTitleController.text =
                data['update_title'] as String? ?? 'Update available';
            _updateMsgController.text =
                data['update_message'] as String? ??
                'A new version of UTOPIA is available on Google Play with new features and performance improvements.';
            _updateUrlController.text =
                data['update_url'] as String? ??
                AppUpdateService.defaultStoreUrl;
            _whatsNewMsgController.text =
                data['whats_new_features'] as String? ?? '';
          });
        }
      } else if (mounted) {
        setState(() {
          _latestVersionController.text = _currentAppVersion;
          _minVersionController.text = '0.0.0';
          _updateTitleController.text = 'Update available';
          _updateMsgController.text =
              'A new version of UTOPIA is available on Google Play with new features and performance improvements.';
          _updateUrlController.text = AppUpdateService.defaultStoreUrl;
        });
      }
    } catch (_) {}
  }

  Future<void> _mergeAppConfig(Map<String, dynamic> updates) async {
    final currentDoc = await FirebaseFirestore.instance
        .collection('config')
        .doc('app_config')
        .get();
    final data = currentDoc.exists
        ? Map<String, dynamic>.from(currentDoc.data() ?? {})
        : <String, dynamic>{};

    data.addAll(updates);
    await WriterFirestoreService.updateConfig('app_config', data);
  }

  Future<void> _saveUpdateConfig() async {
    if (_savingUpdate) return;
    setState(() => _savingUpdate = true);
    try {
      await _mergeAppConfig({
        'update_enabled': _updateEnabled,
        'force_update': _forceUpdate,
        'latest_version': _latestVersionController.text.trim(),
        'min_supported_version': _minVersionController.text.trim(),
        'update_title': _updateTitleController.text.trim(),
        'update_message': _updateMsgController.text.trim(),
        'update_url': _updateUrlController.text.trim(),
        'update_updated_at': FieldValue.serverTimestamp(),
      });

      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Update settings saved',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to save update settings: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _savingUpdate = false);
    }
  }

  Future<void> _saveWhatsNewConfig() async {
    if (_savingWhatsNew) return;
    setState(() => _savingWhatsNew = true);
    try {
      await _mergeAppConfig({
        'whats_new_enabled': _whatsNewEnabled,
        'whats_new_features': _whatsNewMsgController.text.trim(),
        'whats_new_updated_at': FieldValue.serverTimestamp(),
      });

      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: "What's new settings saved",
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: "Failed to save what's new settings: $e",
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _savingWhatsNew = false);
    }
  }

  void _previewWhatsNewDialog() {
    final features = _whatsNewMsgController.text.trim();
    if (AppUpdateService.parseReleaseFeatures(features).isEmpty) {
      showUtopiaSnackBar(
        context,
        message: 'Add feature lines first to preview',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }

    final latest = _latestVersionController.text.trim();
    final ver = latest.isNotEmpty
        ? latest
        : (_currentAppVersion.isNotEmpty ? _currentAppVersion : '5.0.0');

    AppUpdateService.showWhatsNewDialog(
      context,
      version: ver,
      featuresText: features,
    );
  }

  void _previewUpdateDialog() {
    final fallbackVer =
        _currentAppVersion.isNotEmpty ? _currentAppVersion : '5.0.0';
    final info = UtopiaUpdateInfo(
      currentVersion: fallbackVer,
      latestVersion: _latestVersionController.text.trim().isNotEmpty
          ? _latestVersionController.text.trim()
          : fallbackVer,
      minSupportedVersion: _minVersionController.text.trim().isNotEmpty
          ? _minVersionController.text.trim()
          : '0.0.0',
      title: _updateTitleController.text.trim().isNotEmpty
          ? _updateTitleController.text.trim()
          : 'Update available',
      message: _updateMsgController.text.trim().isNotEmpty
          ? _updateMsgController.text.trim()
          : 'A new version of UTOPIA is available on Google Play with new features and performance improvements.',
      storeUrl: _updateUrlController.text.trim().isNotEmpty
          ? _updateUrlController.text.trim()
          : AppUpdateService.defaultStoreUrl,
      isForced: _forceUpdate,
      hasUpdate: true,
      enabled: _updateEnabled,
    );

    AppUpdateService.showUpdateDialog(context, info);
  }

  Future<void> _checkPlayCoreStatus() async {
    showUtopiaSnackBar(
      context,
      message: 'Checking Google Play In-App Update API...',
      tone: UtopiaSnackBarTone.info,
    );
    final status = await AppUpdateService.checkGooglePlayUpdateStatus();
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cs.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          'Google Play API Status',
          style: GoogleFonts.inter(
            color: cs.onSurface,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          status,
          style: GoogleFonts.inter(
            color: cs.onSurfaceVariant,
            fontSize: 13.5,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Close',
              style: GoogleFonts.inter(
                color: cs.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadStats() async {
    if (mounted) setState(() => _statsLoading = true);
    try {
      final usersRef = FirebaseFirestore.instance.collection('users');
      final now = DateTime.now();
      final dauCutoff = Timestamp.fromDate(now.subtract(const Duration(hours: 24)));
      final wauCutoff = Timestamp.fromDate(now.subtract(const Duration(days: 7)));

      final results = await Future.wait([
        usersRef.count().get(),
        usersRef.where('lastSeen', isGreaterThan: dauCutoff).count().get(),
        usersRef.where('lastSeen', isGreaterThan: wauCutoff).count().get(),
      ]);

      if (mounted) {
        setState(() {
          _totalAccounts = results[0].count ?? 0;
          _dailyActiveUsers = results[1].count ?? 0;
          _weeklyActiveUsers = results[2].count ?? 0;
          _statsLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _statsLoading = false);
      }
    }
  }

  Future<void> _sendTestPush() async {
    if (_testingPush) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      showUtopiaSnackBar(
        context,
        message: 'Please sign in to test push notifications',
        tone: UtopiaSnackBarTone.error,
      );
      return;
    }
    setState(() => _testingPush = true);
    try {
      await NotificationService.sendPersonalTestNotification(
        message: 'Live push & system notifications are working on this device.',
      );
      await NotificationService.dispatchPushNotification(
        recipientId: user.uid,
        title: 'UTOPIA Live Test',
        message: 'Live push notification is working on this device.',
        type: 'general',
        allowSelf: true,
      );
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Test notification triggered. Check your notification tray.',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to trigger test push: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _testingPush = false);
    }
  }

  Future<void> _resetDoYouKnowForSelf() async {
    HapticFeedback.lightImpact();
    await DoYouKnowService.instance.resetForSelf();
    if (!mounted) return;
    showUtopiaSnackBar(
      context,
      message: "Reset 'Do you know?' tips for this device",
      tone: UtopiaSnackBarTone.success,
    );
  }

  Future<void> _resetRateAppForSelf() async {
    HapticFeedback.lightImpact();
    await RateAppService.instance.resetForSelf();
    if (!mounted) return;
    showUtopiaSnackBar(
      context,
      message: "Reset 'Rate on Play Store' pop-up — armed for next launch",
      tone: UtopiaSnackBarTone.success,
    );
  }

  Future<void> _previewRateAppPopup() async {
    HapticFeedback.selectionClick();
    await RateAppService.instance.showRateDialog(context);
  }

  String _rateAppStatusText(RateAppService svc) {
    return switch (svc.status) {
      RateAppStatus.rated => 'Already rated · Tap to reset',
      RateAppStatus.permanentlyDismissed =>
        'Disabled on this device · Tap to reset',
      RateAppStatus.snoozed => 'Snoozed for later · Tap to reset',
      RateAppStatus.eligible => svc.forceNextPrompt
          ? 'Armed for next open · Tap to reset'
          : 'Active (${svc.openCount}/${RateAppService.minOpensBeforeFirstPrompt} opens) · Tap to reset',
    };
  }

  Future<void> _triggerPopupEvent() async {
    if (_triggeringPopup) return;
    setState(() => _triggeringPopup = true);
    try {
      final newEventId = DateTime.now().millisecondsSinceEpoch.toString();
      final data = await WriterFirestoreService.fetchConfig('app_config');
      final currentData = data is Map<String, dynamic>
          ? Map<String, dynamic>.from(data)
          : <String, dynamic>{};
      currentData['popup_event_id'] = newEventId;
      await WriterFirestoreService.updateConfig('app_config', currentData);
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Share pop-up scheduled for next launch',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (_) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not trigger pop-up event',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _triggeringPopup = false);
    }
  }

  String get _updateSummaryLabel {
    final latest = _latestVersionController.text.trim();
    final ver = latest.isNotEmpty
        ? latest
        : (_currentAppVersion.isNotEmpty ? _currentAppVersion : '—');
    if (!_updateEnabled) return 'Prompts paused · v$ver';
    return _forceUpdate ? 'v$ver · Mandatory' : 'v$ver · Optional';
  }

  String get _whatsNewSummaryLabel {
    if (!_whatsNewEnabled) return 'Pop-up paused';
    final count =
        AppUpdateService.parseReleaseFeatures(_whatsNewMsgController.text)
            .length;
    if (count == 0) return 'No features added yet';
    return '$count ${count == 1 ? 'item' : 'items'} · Shown after update';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final displayRole = _isAdminReplica ? AppUserRole.admin : _currentRole;
    final headerTitle = _isAdminReplica ? 'admin controls' : 'super controls';
    final effectiveSuperMode = _isSuperUser && !_isAdminReplica;

    if (_roleLoading) {
      return Scaffold(
        backgroundColor: cs.surfaceContainerLowest,
        body: Center(
          child: M3ExpressiveShapeLoader(size: 56, color: cs.primary),
        ),
      );
    }

    if (!_roleLoading && !_hasAccess) {
      return Scaffold(
        backgroundColor: cs.surfaceContainerLowest,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 40, color: cs.error),
                  const SizedBox(height: 12),
                  Text(
                    'Restricted access',
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'You do not have permission to view this panel.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      color: cs.onSurfaceVariant,
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: () => Navigator.pop(context),
                    style: FilledButton.styleFrom(shape: const StadiumBorder()),
                    child: const Text('Go back'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: RefreshIndicator(
              color: cs.primary,
              onRefresh: _refreshAll,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 40),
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
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text.rich(
                                    TextSpan(
                                      text: headerTitle,
                                      style: GoogleFonts.inter(
                                        fontSize: 28,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -1.0,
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
                                if (displayRole != AppUserRole.user) ...[
                                  const SizedBox(width: 8),
                                  RoleBadge(role: displayRole, size: 17),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              RoleService.roleLabel(displayRole),
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: _refreshAll,
                        icon: const Icon(Icons.refresh_rounded),
                        color: cs.onSurfaceVariant,
                        iconSize: 21,
                        tooltip: 'Refresh',
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  if (effectiveSuperMode) ...[
                    // ── Analytics 2x2 Grid (Superuser only) ──
                    const _ControlSectionHeader('Overview'),
                    Row(
                      children: [
                        Expanded(
                          child: _MetricCard(
                            icon: Icons.people_outline_rounded,
                            label: 'Total accounts',
                            value: _statsLoading ? '—' : '$_totalAccounts',
                            accent: cs.onSurface,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _MetricCard(
                            icon: Icons.bolt_rounded,
                            label: 'Active today',
                            value: _statsLoading ? '—' : '$_dailyActiveUsers',
                            accent: cs.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _MetricCard(
                            icon: Icons.calendar_today_outlined,
                            label: 'Active (7d)',
                            value:
                                _statsLoading ? '—' : '$_weeklyActiveUsers',
                            accent: cs.tertiary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: StreamBuilder<int>(
                            stream: ModerationService.instance
                                .streamRestrictedUsersCount(),
                            initialData: 0,
                            builder: (context, restrictedSnap) {
                              final count = restrictedSnap.data ?? 0;
                              return _MetricCard(
                                icon: Icons.gpp_bad_outlined,
                                label: 'Restricted',
                                value: '$count',
                                accent:
                                    count > 0 ? cs.error : cs.onSurfaceVariant,
                                onTap: () => Navigator.push(
                                  context,
                                  buildForwardRoute(
                                    UserModerationScreen(
                                      isSuperUser: effectiveSuperMode,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 26),
                  ],

                  // ── User Access & Verification ──
                  const _ControlSectionHeader('Verification & Access'),
                  _ControlGroup(
                    children: [
                      StreamBuilder<int>(
                        stream: ModerationService.instance
                            .streamRestrictedUsersCount(),
                        initialData: 0,
                        builder: (context, restrictedSnap) {
                          final count = restrictedSnap.data ?? 0;
                          return _ControlTile(
                            icon: Icons.manage_accounts_outlined,
                            iconColor: count > 0 ? cs.error : cs.primary,
                            title: effectiveSuperMode
                                ? 'Users, roles & bans'
                                : 'Users, moderators & limits',
                            subtitle: count > 0
                                ? '$count user(s) suspended, banned or restricted'
                                : (effectiveSuperMode
                                    ? 'Manage Admin/Mod roles, bans & limits'
                                    : 'Make moderators, restrict chat & Academics'),
                            badgeCount: count,
                            badgeColor: cs.errorContainer,
                            badgeTextColor: cs.onErrorContainer,
                            onTap: () => Navigator.push(
                              context,
                              buildForwardRoute(
                                UserModerationScreen(
                                  isSuperUser: effectiveSuperMode,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      StreamBuilder<int>(
                        stream: ModeratorVerificationService.instance
                            .streamPendingRequestsCount(),
                        initialData: 0,
                        builder: (context, reqSnap) {
                          final pending = reqSnap.data ?? 0;
                          return _ControlTile(
                            icon: Icons.verified_user_outlined,
                            iconColor:
                                pending > 0 ? cs.primary : cs.onSurfaceVariant,
                            title: 'Moderator requests',
                            subtitle: pending > 0
                                ? '$pending pending verification(s)'
                                : 'Review manual Moderator ID requests',
                            badgeCount: pending,
                            badgeColor: cs.primaryContainer,
                            badgeTextColor: cs.onPrimaryContainer,
                            onTap: () => Navigator.push(
                              context,
                              buildForwardRoute(
                                const ModeratorRequestsScreen(),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // ── Community Moderation (4 modules for Admin & Superuser) ──
                  const _ControlSectionHeader('Moderation'),
                  _ControlGroup(
                    children: [
                      StreamBuilder<int>(
                        stream: AcademicsService.instance.streamHiddenCount(),
                        initialData: 0,
                        builder: (context, hiddenSnap) {
                          final hiddenCount = hiddenSnap.data ?? 0;
                          return _ControlTile(
                            icon: Icons.menu_book_outlined,
                            iconColor: hiddenCount > 0
                                ? cs.error
                                : cs.onSurfaceVariant,
                            title: 'Academics moderation',
                            subtitle: hiddenCount > 0
                                ? '$hiddenCount hidden item(s) awaiting review'
                                : 'Auto-hidden & flagged academic uploads',
                            badgeCount: hiddenCount,
                            badgeColor: cs.errorContainer,
                            badgeTextColor: cs.onErrorContainer,
                            onTap: () => Navigator.push(
                              context,
                              buildForwardRoute(
                                const AcademicsModerationScreen(),
                              ),
                            ),
                          );
                        },
                      ),
                      StreamBuilder<int>(
                        stream: ModerationService.instance
                            .streamChatRestrictedUsersCount(),
                        initialData: 0,
                        builder: (context, chatSnap) {
                          final mutedCount = chatSnap.data ?? 0;
                          return _ControlTile(
                            icon: Icons.forum_outlined,
                            iconColor: mutedCount > 0
                                ? cs.error
                                : cs.onSurfaceVariant,
                            title: 'Chat moderation',
                            subtitle: mutedCount > 0
                                ? '$mutedCount user(s) muted in Campus Chat'
                                : 'Mute, ban & unban Campus Chat users',
                            badgeCount: mutedCount,
                            badgeColor: cs.errorContainer,
                            badgeTextColor: cs.onErrorContainer,
                            onTap: () => Navigator.push(
                              context,
                              buildForwardRoute(
                                ChatModerationScreen(
                                  isSuperUser: effectiveSuperMode,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      StreamBuilder<int>(
                        stream: ModerationService.instance
                            .streamOpenUserReportsCount(),
                        initialData: 0,
                        builder: (context, userRepSnap) {
                          final openCount = userRepSnap.data ?? 0;
                          return _ControlTile(
                            icon: Icons.outlined_flag_rounded,
                            iconColor: openCount > 0
                                ? cs.error
                                : cs.onSurfaceVariant,
                            title: 'Report user moderation',
                            subtitle: openCount > 0
                                ? '$openCount open profile report(s)'
                                : 'Reports from people public profiles',
                            badgeCount: openCount,
                            badgeColor: cs.errorContainer,
                            badgeTextColor: cs.onErrorContainer,
                            onTap: () => Navigator.push(
                              context,
                              buildForwardRoute(
                                UserReportsModerationScreen(
                                  isSuperUser: effectiveSuperMode,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      StreamBuilder<int>(
                        stream: UniChatService()
                            .streamOpenCampusChatReportsCount(),
                        initialData: 0,
                        builder: (context, msgRepSnap) {
                          final openCount = msgRepSnap.data ?? 0;
                          return _ControlTile(
                            icon: Icons.report_gmailerrorred_outlined,
                            iconColor: openCount > 0
                                ? cs.error
                                : cs.onSurfaceVariant,
                            title: 'Campus chat message reports',
                            subtitle: openCount > 0
                                ? '$openCount reported chat message(s)'
                                : 'Review & remove flagged chat messages',
                            badgeCount: openCount,
                            badgeColor: cs.errorContainer,
                            badgeTextColor: cs.onErrorContainer,
                            onTap: () => Navigator.push(
                              context,
                              buildForwardRoute(
                                CampusChatReportsScreen(
                                  isSuperUser: effectiveSuperMode,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),

                  if (effectiveSuperMode) ...[
                    const SizedBox(height: 24),
                    const _ControlSectionHeader('App Release'),
                    _buildUpdateSection(cs),
                    const SizedBox(height: 12),
                    _buildWhatsNewSection(cs),
                    const SizedBox(height: 24),
                    const _ControlSectionHeader('Announcements & Tools'),
                    _ControlGroup(
                      children: [
                        _ControlTile(
                          icon: Icons.campaign_outlined,
                          title: 'Broadcast message',
                          subtitle: 'Send notification to all students',
                          onTap: () => Navigator.push(
                            context,
                            buildForwardRoute(const BroadcastScreen()),
                          ),
                        ),
                        _ControlTile(
                          icon: Icons.notifications_active_outlined,
                          title: 'Test live push',
                          subtitle: _testingPush
                              ? 'Dispatching test notification...'
                              : 'Send high-priority test push to this device',
                          trailing: _testingPush
                              ? M3ExpressiveShapeLoader(
                                  size: 18,
                                  showContainer: false,
                                  color: cs.primary,
                                )
                              : null,
                          onTap: _sendTestPush,
                        ),
                        _ControlTile(
                          icon: Icons.ios_share_rounded,
                          title: 'Trigger share pop-up',
                          subtitle: 'Prompt users to share UTOPIA on next open',
                          trailing: _triggeringPopup
                              ? M3ExpressiveShapeLoader(
                                  size: 18,
                                  showContainer: false,
                                  color: cs.primary,
                                )
                              : null,
                          onTap: _triggerPopupEvent,
                        ),
                        ListenableBuilder(
                          listenable: DoYouKnowService.instance,
                          builder: (context, _) {
                            final svc = DoYouKnowService.instance;
                            final statusText = svc.isPermanentlyDisabled
                                ? 'Disabled on this device · Tap to restore'
                                : (svc.hasPermanentlyDisabledSections
                                    ? '${svc.permanentlyDisabledSections.length} hidden permanently · Tap to reset'
                                    : (svc.hasSessionDismissals
                                        ? 'Some boxes hidden · Tap to reset'
                                        : 'Active on this device · Tap to reset'));
                            return _ControlTile(
                              icon: Icons.tips_and_updates_outlined,
                              title: "Reset 'Do you know?' (self)",
                              subtitle: statusText,
                              onTap: _resetDoYouKnowForSelf,
                            );
                          },
                        ),
                        ListenableBuilder(
                          listenable: RateAppService.instance,
                          builder: (context, _) {
                            final svc = RateAppService.instance;
                            return _ControlTile(
                              icon: Icons.star_outline_rounded,
                              title: "Reset 'Rate on Play Store' (self)",
                              subtitle: _rateAppStatusText(svc),
                              trailing: TextButton(
                                onPressed: _previewRateAppPopup,
                                style: TextButton.styleFrom(
                                  foregroundColor: cs.primary,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  shape: const StadiumBorder(),
                                ),
                                child: Text(
                                  'Test',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              onTap: _resetRateAppForSelf,
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ]
                    .animate(interval: 30.ms)
                    .fadeIn(duration: 240.ms, curve: Curves.easeOut),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUpdateSection(ColorScheme cs) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _updateExpanded = !_updateExpanded);
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    SizedBox(
                      width: 36,
                      child: Center(
                        child: Icon(
                          Icons.system_update_rounded,
                          size: 22,
                          color: _forceUpdate ? cs.error : cs.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Update configuration',
                            style: GoogleFonts.inter(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w500,
                              letterSpacing: -0.2,
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _updateSummaryLabel,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              color: _forceUpdate
                                  ? cs.error
                                  : cs.onSurfaceVariant.withValues(alpha: 0.8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      _updateExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_updateExpanded) ...[
            Divider(
              height: 1,
              thickness: 1,
              color: cs.outlineVariant.withValues(alpha: 0.22),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _currentAppVersion.isNotEmpty
                                ? 'Installed on this device: v$_currentAppVersion'
                                : 'Detecting installed version...',
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    activeTrackColor: cs.primary,
                    activeThumbColor: cs.onPrimary,
                    title: Text(
                      'Enable update prompts',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                      ),
                    ),
                    subtitle: Text(
                      'Check version on launch and show prompt if outdated',
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                    value: _updateEnabled,
                    onChanged: (val) => setState(() => _updateEnabled = val),
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    activeTrackColor: cs.error,
                    activeThumbColor: cs.onError,
                    title: Text(
                      'Force update (mandatory)',
                      style: GoogleFonts.inter(
                        color: _forceUpdate ? cs.error : cs.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                      ),
                    ),
                    subtitle: Text(
                      'Hides "Later" button until user updates',
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                    value: _forceUpdate,
                    onChanged: (val) => setState(() => _forceUpdate = val),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _latestVersionController,
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 14,
                          ),
                          decoration: _minimalInputDec(
                            cs,
                            label: 'Latest version',
                            hint: '5.0.0',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _minVersionController,
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 14,
                          ),
                          decoration: _minimalInputDec(
                            cs,
                            label: 'Min version',
                            hint: '4.0.0',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _updateTitleController,
                    style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14),
                    decoration: _minimalInputDec(
                      cs,
                      label: 'Dialog title',
                      hint: 'Update available',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _updateMsgController,
                    maxLines: 3,
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 13.5,
                    ),
                    decoration: _minimalInputDec(
                      cs,
                      label: 'Release notes',
                      hint: 'Describe new features or bug fixes...',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _updateUrlController,
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 13,
                    ),
                    decoration: _minimalInputDec(
                      cs,
                      label: 'Store / download URL',
                      hint: AppUpdateService.defaultStoreUrl,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _previewUpdateDialog,
                          icon: const Icon(Icons.visibility_outlined, size: 18),
                          label: Text(
                            'Preview',
                            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: cs.onSurface,
                            side: BorderSide(
                              color: cs.outlineVariant.withValues(alpha: 0.6),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _savingUpdate ? null : _saveUpdateConfig,
                          icon: _savingUpdate
                              ? M3ExpressiveShapeLoader(
                                  size: 16,
                                  showContainer: false,
                                  color: cs.onPrimary,
                                )
                              : const Icon(Icons.save_outlined, size: 18),
                          label: Text(
                            _savingUpdate ? 'Saving...' : 'Save',
                            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: cs.primary,
                            foregroundColor: cs.onPrimary,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: _checkPlayCoreStatus,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(
                      'Check Google Play In-App API status',
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWhatsNewSection(ColorScheme cs) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _whatsNewExpanded = !_whatsNewExpanded);
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    SizedBox(
                      width: 36,
                      child: Center(
                        child: Icon(
                          Icons.auto_awesome_rounded,
                          size: 21,
                          color: _whatsNewEnabled
                              ? cs.primary
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "What's new pop-up",
                            style: GoogleFonts.inter(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w500,
                              letterSpacing: -0.2,
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _whatsNewSummaryLabel,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      _whatsNewExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_whatsNewExpanded) ...[
            Divider(
              height: 1,
              thickness: 1,
              color: cs.outlineVariant.withValues(alpha: 0.22),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    activeTrackColor: cs.primary,
                    activeThumbColor: cs.onPrimary,
                    title: Text(
                      'Show after update',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                      ),
                    ),
                    subtitle: Text(
                      'Display once after updating to the latest version',
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                    value: _whatsNewEnabled,
                    onChanged: (val) => setState(() => _whatsNewEnabled = val),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _whatsNewMsgController,
                    minLines: 3,
                    maxLines: 6,
                    onChanged: (_) => setState(() {}),
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 13.5,
                      height: 1.45,
                    ),
                    decoration: _minimalInputDec(
                      cs,
                      label: 'Release features',
                      hint:
                          '- Faster attendance sync\n- Cleaner timetable view\n- Bug fixes & polish',
                    ).copyWith(
                      alignLabelWithHint: true,
                      helperText: 'Start each line with "-" to render a dot.',
                      helperStyle: GoogleFonts.inter(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _previewWhatsNewDialog,
                          icon: const Icon(Icons.visibility_outlined, size: 18),
                          label: Text(
                            'Preview',
                            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: cs.onSurface,
                            side: BorderSide(
                              color: cs.outlineVariant.withValues(alpha: 0.6),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed:
                              _savingWhatsNew ? null : _saveWhatsNewConfig,
                          icon: _savingWhatsNew
                              ? M3ExpressiveShapeLoader(
                                  size: 16,
                                  showContainer: false,
                                  color: cs.onPrimary,
                                )
                              : const Icon(Icons.save_outlined, size: 18),
                          label: Text(
                            _savingWhatsNew ? 'Saving...' : 'Save',
                            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: cs.primary,
                            foregroundColor: cs.onPrimary,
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
          ],
        ],
      ),
    );
  }

  InputDecoration _minimalInputDec(
    ColorScheme cs, {
    required String label,
    required String hint,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: GoogleFonts.inter(color: cs.onSurfaceVariant, fontSize: 13),
      hintStyle: GoogleFonts.inter(
        color: cs.onSurfaceVariant.withValues(alpha: 0.5),
        fontSize: 13,
      ),
      filled: true,
      fillColor: cs.surfaceContainerLow,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: cs.primary, width: 1.4),
      ),
    );
  }
}

class _ControlSectionHeader extends StatelessWidget {
  final String title;
  const _ControlSectionHeader(this.title);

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

class _MetricCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color accent;
  final VoidCallback? onTap;

  const _MetricCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.accent,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(icon, color: accent, size: 19),
                  if (onTap != null)
                    Icon(
                      Icons.arrow_outward_rounded,
                      size: 15,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                value,
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.8,
                  height: 1,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                label,
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ControlGroup extends StatelessWidget {
  final List<Widget> children;
  const _ControlGroup({required this.children});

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
                indent: 66,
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

class _ControlTile extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String subtitle;
  final int badgeCount;
  final Color? badgeColor;
  final Color? badgeTextColor;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _ControlTile({
    required this.icon,
    this.iconColor,
    required this.title,
    required this.subtitle,
    this.badgeCount = 0,
    this.badgeColor,
    this.badgeTextColor,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              SizedBox(
                width: 36,
                child: Center(
                  child: Icon(
                    icon,
                    size: 22,
                    color: iconColor ?? cs.onSurfaceVariant,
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
              if (trailing != null)
                trailing!
              else ...[
                if (badgeCount > 0) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor ?? cs.primaryContainer,
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    child: Text(
                      '$badgeCount',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: badgeTextColor ?? cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
