import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_update_service.dart';
import '../services/role_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';
import 'admin_controls_screen.dart';
import 'become_moderator_screen.dart';
import 'developer_panel_screen.dart';

class UtopiaSectionScreen extends StatefulWidget {
  final bool initialIsSuperUser;
  final AppUserRole initialRole;

  const UtopiaSectionScreen({
    super.key,
    required this.initialIsSuperUser,
    this.initialRole = AppUserRole.user,
  });

  @override
  State<UtopiaSectionScreen> createState() => _UtopiaSectionScreenState();
}

class _UtopiaSectionScreenState extends State<UtopiaSectionScreen> {
  late AppUserRole _role;
  String _appVersion = '';
  String _buildNumber = '';
  bool _checkingUpdate = false;

  bool get _isSuperUser => _role == AppUserRole.superuser;
  bool get _canAccessAdminControls =>
      _role == AppUserRole.superuser || _role == AppUserRole.admin;

  @override
  void initState() {
    super.initState();
    _role = widget.initialRole != AppUserRole.user
        ? widget.initialRole
        : (widget.initialIsSuperUser
            ? AppUserRole.superuser
            : AppUserRole.user);
    _refreshRole();
    _loadAppVersion();
  }

  Future<void> _refreshRole() async {
    final role = await RoleService().getCurrentRole(forceRefresh: true);
    if (!mounted) return;
    setState(() => _role = role);
  }

  Future<void> _loadAppVersion() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _appVersion = packageInfo.version;
          _buildNumber = packageInfo.buildNumber;
        });
      }
    } catch (_) {}
  }

  Future<void> _launchExternal(Uri uri, {required String fallbackMessage}) async {
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        await launchUrl(uri);
      }
    } catch (_) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: fallbackMessage,
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _launchBugReport() async {
    final emailLaunchUri = Uri(
      scheme: 'mailto',
      path: 'johnmosesg150@gmail.com',
      query: 'subject=${Uri.encodeComponent("UTOPIA Bug Report / Suggestion")}',
    );
    await _launchExternal(
      emailLaunchUri,
      fallbackMessage: 'No email app found. Reach out to johnmosesg150@gmail.com',
    );
  }

  Future<void> _openPolicies() async {
    await _launchExternal(
      Uri.parse('https://infernokairos.in/utopia/policy/'),
      fallbackMessage: 'Unable to open browser for policies.',
    );
  }

  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      await AppUpdateService.checkForUpdate(context, isManual: true);
    } finally {
      if (mounted) {
        setState(() => _checkingUpdate = false);
      }
    }
  }

  String get _versionLabel {
    if (_appVersion.isEmpty) return 'Version loading...';
    if (_buildNumber.isEmpty) return 'v$_appVersion';
    return 'v$_appVersion · build $_buildNumber';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 36),
              children: [
                // ── Quiet Interceptor Header ──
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
                        text: 'about',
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
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                // ── Minimal Identity Hero ──
                Center(
                  child: Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: Image.asset(
                          'assets/icon_cropped.png',
                          width: 72,
                          height: 72,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text.rich(
                        TextSpan(
                          text: 'utopia',
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.6,
                          ),
                          children: [
                            TextSpan(
                              text: '.',
                              style: TextStyle(color: cs.primary),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainer,
                          borderRadius: M3Shapes.fullRadius,
                        ),
                        child: Text(
                          _versionLabel,
                          style: GoogleFonts.inter(
                            color: cs.onSurfaceVariant,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 28),

                // ── App & Access Group ──
                const _SectionLabel('App & Releases'),
                _AboutSettingsGroup(
                  children: [
                    _AboutSettingsTile(
                      icon: Icons.system_update_rounded,
                      iconColor: cs.primary,
                      title: 'Check for updates',
                      subtitle: _checkingUpdate
                          ? 'Checking for updates...'
                          : (_appVersion.isEmpty
                              ? 'Current release'
                              : 'Current: v$_appVersion'),
                      trailing: _checkingUpdate
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: cs.primary,
                              ),
                            )
                          : null,
                      onTap: _checkUpdate,
                    ),
                    _AboutSettingsTile(
                      icon: Icons.bug_report_outlined,
                      title: 'Report bugs & suggestions',
                      subtitle: 'Help improve UTOPIA',
                      onTap: _launchBugReport,
                    ),
                    _AboutSettingsTile(
                      icon: Icons.gavel_outlined,
                      title: 'Legal & policies',
                      subtitle: 'Privacy policy & terms of service',
                      onTap: _openPolicies,
                    ),
                    _AboutSettingsTile(
                      icon: Icons.verified_user_outlined,
                      title: 'Become moderator',
                      subtitle: 'Verify student status to upload Academics files',
                      onTap: () async {
                        await Navigator.push(
                          context,
                          buildForwardRoute(const BecomeModeratorScreen()),
                        );
                        _refreshRole();
                      },
                    ),
                    if (_isSuperUser)
                      _AboutSettingsTile(
                        icon: Icons.admin_panel_settings_outlined,
                        iconColor: cs.primary,
                        title: 'Super controls',
                        subtitle: 'Analytics, moderation & release config',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const RoleBadge(
                              role: AppUserRole.superuser,
                              size: 15,
                            ),
                            const SizedBox(width: 8),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                              color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                            ),
                          ],
                        ),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            buildForwardRoute(const DeveloperPanelScreen()),
                          );
                          _refreshRole();
                        },
                      ),
                    if (_canAccessAdminControls)
                      _AboutSettingsTile(
                        icon: Icons.shield_outlined,
                        iconColor: cs.onSurfaceVariant,
                        title: 'Admin controls',
                        subtitle: 'Verification, access & community moderation',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const RoleBadge(
                              role: AppUserRole.admin,
                              size: 15,
                            ),
                            const SizedBox(width: 8),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                              color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                            ),
                          ],
                        ),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            buildForwardRoute(const AdminControlsScreen()),
                          );
                          _refreshRole();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 22),

                // ── Creator Note Card ──
                const _SectionLabel('Creator'),
                Container(
                  padding: const EdgeInsets.all(20),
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
                            Icons.local_fire_department_rounded,
                            color: cs.primary,
                            size: 19,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'A note from Inferno',
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Built by Inferno, strictly for Inferno, purely out of desperate personal need. '
                        'Not commercial, not affiliated with any organization, and definitely not in the business of owning or selling your data.\n\n'
                        'Love it? Share it around and spread the good vibes. '
                        'Hate it? Kindly uninstall and request account deletion — no hard feelings. Thank you!',
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 13.5,
                          height: 1.55,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 28),

                Center(
                  child: Text(
                    'utopia.',
                    style: GoogleFonts.inter(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
              ]
                  .animate(interval: 30.ms)
                  .fadeIn(duration: 240.ms, curve: Curves.easeOut),
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 12, bottom: 8),
      child: Text(
        text,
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

class _AboutSettingsGroup extends StatelessWidget {
  final List<Widget> children;
  const _AboutSettingsGroup({required this.children});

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

class _AboutSettingsTile extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback onTap;

  const _AboutSettingsTile({
    required this.icon,
    this.iconColor,
    required this.title,
    required this.subtitle,
    this.trailing,
    required this.onTap,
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
              trailing ??
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
