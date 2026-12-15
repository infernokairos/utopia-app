import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../main.dart';
import '../services/app_update_service.dart';
import '../services/attendance_cache_service.dart';
import '../services/cache_service.dart';
import '../services/email_service.dart';
import '../services/file_upload_service.dart';
import '../services/people_interaction_service.dart';
import '../services/platform_support.dart';
import '../services/quick_auth_service.dart';
import '../services/role_service.dart';
import '../services/secure_storage_service.dart';
import '../widgets/home_attendance_cards.dart';
import '../widgets/instagram_badge.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/wave_count_badge.dart';
import '../models/project_model.dart';
import '../services/project_service.dart';
import 'create_project_screen.dart';
import 'project_detail_screen.dart';
import 'admin_controls_screen.dart';
import 'app_shell.dart';
import 'become_moderator_screen.dart';
import 'developer_panel_screen.dart';
import 'university_selection_screen.dart';
import 'user_profile_screen.dart';
import 'utopia_section_screen.dart';
import 'whatsapp_profile_crop_screen.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/desktop_shell_scope.dart';

const List<String> kBTechBranches = [
  'Agri Engg',
  'CSE (AI & ML)',
  'CSE (AI & ML - Microsoft)',
  'CSE (AI & ML - Google)',
  'Civil Engg',
  'CSE',
  'CSE (Data Science)',
  'CSE (Data Science - Google)',
  'CSE (Google Cloud)',
  'CSE (SAP)',
  'EEE',
  'ECE',
  'Mechanical Engg',
  'Mining Engg',
  'Petroleum Tech',
];

/// Returns a branch-aware placeholder roll number (e.g. `25B11CS000`, `25B11AI000`).
String rollNumberExampleForBranch(String? branch) {
  const codes = <String, String>{
    'Agri Engg': 'AG',
    'CSE (AI & ML)': 'AI',
    'CSE (AI & ML - Microsoft)': 'AI',
    'CSE (AI & ML - Google)': 'AI',
    'Civil Engg': 'CE',
    'CSE': 'CS',
    'CSE (Data Science)': 'DS',
    'CSE (Data Science - Google)': 'DS',
    'CSE (Google Cloud)': 'CS',
    'CSE (SAP)': 'CS',
    'EEE': 'EE',
    'ECE': 'EC',
    'Mechanical Engg': 'ME',
    'Mining Engg': 'MN',
    'Petroleum Tech': 'PT',
  };
  final code = codes[branch] ?? 'XX';
  return '25B11${code}000';
}

/// Simple, clean, Material 3 Expressive Profile Screen
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.showBackButton = false});

  final bool showBackButton;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  AppUserRole _userRole = AppUserRole.user;
  bool _updatingTheme = false;

  @override
  void initState() {
    super.initState();
    unawaited(HomeAttendancePrefs.load());
    PeopleInteractionService().syncMyWavesCount();
    unawaited(QuickAuthService.instance.ensureCredentialsForCurrentUser());
    RoleService().getCurrentRole().then((role) {
      if (mounted) {
        setState(() {
          _userRole = role;
        });
      }
    });
  }

  Future<void> _refreshRole() async {
    final role = await RoleService().getCurrentRole(forceRefresh: true);
    if (!mounted) return;
    setState(() => _userRole = role);
  }

  Future<void> _signOut() async {
    RoleService().clearCache();
    QuickAuthService.instance.resetSessionCache();
    await CacheService().deleteAppSetting('cached_university_id');
    await CacheService().deleteAppSetting('cached_university_name');
    AppShell.resetSession();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('app_open_count');
    await prefs.remove('last_seen_popup_event_id');
    U.clearCachedUniversity();
    if (PlatformSupport.supportsGoogleSignIn) {
      await GoogleSignIn.instance.initialize(
        serverClientId:
            '402670858978-94eqn0qvvrtv59ijne3hn1g5flr4ahve.apps.googleusercontent.com',
      );
      await GoogleSignIn.instance.signOut();
    }
    await FirebaseAuth.instance.signOut();
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  void _showSignOutDialog() {
    final isDark = appThemeNotifier.value.isDark;
    const dangerRed = Color(0xFFEF4444);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: U.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(
            color: U.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.5),
            width: 0.8,
          ),
        ),
        title: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: dangerRed.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: Icon(Icons.logout_rounded, color: dangerRed, size: 24),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Sign Out',
              style: GoogleFonts.robotoFlex(
                color: U.text,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to sign out of UTOPIA?',
          textAlign: TextAlign.center,
          style: GoogleFonts.robotoFlex(
            color: U.sub,
            fontSize: 13.5,
            height: 1.45,
          ),
        ),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: U.text,
                    side: BorderSide(color: U.outlineVariant.withValues(alpha: 0.6)),
                    shape: RoundedRectangleBorder(borderRadius: M3Shapes.fullRadius),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: Text(
                    'Cancel',
                    style: GoogleFonts.robotoFlex(
                      color: U.text,
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _signOut();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: dangerRed,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: M3Shapes.fullRadius),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: Text(
                    'Sign Out',
                    style: GoogleFonts.robotoFlex(
                      color: Colors.white,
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

  Future<void> _selectThemeStyle() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _updatingTheme) return;

    final initialThemeKey = U.currentThemeKey;
    final selectedKey = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _ThemeStyleSheet(currentKey: initialThemeKey),
    );

    final finalKey = selectedKey ?? U.currentThemeKey;
    if (finalKey != initialThemeKey) {
      setState(() => _updatingTheme = true);
      U.applyTheme(finalKey);
      await CacheService().saveAppSetting('theme_accent', finalKey);
      try {
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
          'themeAccent': finalKey,
        }, SetOptions(merge: true));
      } catch (e) {
        debugPrint('Error saving theme: $e');
      }

      if (mounted) {
        setState(() => _updatingTheme = false);
      }
    }
  }

  Future<void> _toggleDarkMode(bool isDark) async {
    HapticFeedback.selectionClick();
    final nextKey = U.counterpartKey(U.currentThemeKey, isDark);
    U.applyTheme(nextKey);
    await CacheService().saveAppSetting('theme_accent', nextKey);
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      try {
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
          'themeAccent': nextKey,
        }, SetOptions(merge: true));
      } catch (e) {
        debugPrint('Error saving dark mode: $e');
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _openAttendanceCardStylePicker() async {
    HomeAttendanceSnapshot? preview;
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedTarget = prefs.getDouble('attendance_target');
      final targetRatio =
          (savedTarget == 0.65 || savedTarget == 0.75) ? savedTarget! : 0.75;
      final credentials = await SecureStorageService.getCredentials();
      final roll = credentials?['rollNumber'];
      if (roll != null && roll.isNotEmpty) {
        final cached = await AttendanceCacheService.load(roll);
        if (cached != null) {
          final pct = (cached.data['overallPercentage'] as num?)?.toDouble();
          final attended = (cached.data['totalAttended'] as num?)?.toInt() ?? 0;
          final total = (cached.data['totalClasses'] as num?)?.toInt() ?? 0;
          if (pct != null && pct > 0) {
            preview = HomeAttendanceSnapshot(
              hasSelectedUniversity: true,
              isConnected: true,
              overallPercentage: pct,
              totalAttended: attended,
              totalClasses: total,
              targetRatio: targetRatio,
              lastFetched: cached.cachedAt,
            );
          }
        }
      }
    } catch (_) {}

    if (!mounted) return;
    await showAttendanceCardStyleSheet(context, previewSnapshot: preview);
  }

  Future<void> _openEditProfile({
    required String name,
    required String bio,
    required String instagram,
    required String github,
    required String discord,
    required String letterboxd,
    required String website,
    required String branch,
    required String rollNumber,
    required String? photoUrl,
  }) async {
    final updated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _EditProfileSheet(
        initialName: name,
        initialBio: bio,
        initialInstagram: instagram,
        initialGithub: github,
        initialDiscord: discord,
        initialLetterboxd: letterboxd,
        initialWebsite: website,
        initialBranch: branch,
        initialRollNumber: rollNumber,
        initialPhotoUrl: photoUrl,
      ),
    );
    if (updated == true && mounted) {
      setState(() {});
    }
  }

  void _openRaiseIssue() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => const _RaiseIssueSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = appThemeNotifier.value;
    final cs = Theme.of(context).colorScheme;
    final user = FirebaseAuth.instance.currentUser;
    final userDocStream = user == null
        ? null
        : FirebaseFirestore.instance.collection('users').doc(user.uid).snapshots();

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        bottom: false,
        child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: userDocStream,
          builder: (context, snapshot) {
            final userData = snapshot.data?.data() ?? {};
            final displayName = UtopiaApp.sanitizeDisplayName(
              (userData['displayName'] as String?) ?? user?.displayName,
            );
            final bio = (userData['bio'] ?? '').toString().trim();
            final branch = (userData['branch'] ?? '').toString().trim();
            final instagramId = (userData['instagramId'] ?? '').toString().trim();
            final githubId = (userData['githubId'] ?? userData['githubUsername'] ?? '').toString().trim();
            final discordId = (userData['discordId'] ?? userData['discordUsername'] ?? '').toString().trim();
            final letterboxdId = (userData['letterboxdId'] ?? userData['letterboxdUsername'] ?? '').toString().trim();
            final websiteUrl = WebsiteBadge.sanitizeUrl(
              (userData['website'] ?? userData['websiteUrl'] ?? '').toString(),
            );
            final rollNumber = (userData['rollNumber'] ?? '').toString().trim();
            final showRollNumber = (userData['showRollNumberOnProfile'] as bool?) ?? true;
            final wavesCount = (userData['wavesReceivedCount'] as num?)?.toInt() ?? 0;
            final rawPhotoUrl = (userData['photoUrl'] as String?)?.trim();
            final displayPhotoUrl = (rawPhotoUrl != null && rawPhotoUrl.isNotEmpty)
                ? rawPhotoUrl
                : user?.photoURL;
            final email = user?.email ?? '';
            final isDesktop = isDesktopLayout(context);

            final hasSocialLinks = instagramId.isNotEmpty ||
                githubId.isNotEmpty ||
                discordId.isNotEmpty ||
                letterboxdId.isNotEmpty ||
                websiteUrl.isNotEmpty;

            final headerRow = Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (widget.showBackButton &&
                      (ModalRoute.of(context)?.isFirst == false))
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.arrow_back_rounded),
                          color: cs.onSurface,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Profile',
                          style: GoogleFonts.inter(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                            color: cs.onSurface,
                          ),
                        ),
                      ],
                    )
                  else
                    Text.rich(
                      TextSpan(
                        text: 'profile',
                        style: GoogleFonts.inter(
                          fontSize: 32,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1.2,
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
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (user != null)
                        IconButton(
                          onPressed: () {
                            Navigator.of(context).push(
                              buildForwardRoute(
                                UserProfileScreen(
                                  uid: user.uid,
                                  displayName: displayName,
                                  email: email,
                                  photoUrl: displayPhotoUrl,
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.arrow_outward_rounded),
                          color: cs.onSurfaceVariant,
                          iconSize: 21,
                          tooltip: 'View public profile',
                        ),
                      IconButton(
                        onPressed: () {
                          SharePlus.instance.share(
                            ShareParams(
                              text: AppUpdateService.defaultStoreUrl,
                            ),
                          );
                        },
                        icon: const Icon(Icons.ios_share_rounded),
                        color: cs.onSurfaceVariant,
                        iconSize: 20,
                        tooltip: 'Share app',
                      ),
                    ],
                  ),
                ],
              ),
            );

            final identityCard = Container(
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
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: cs.primaryContainer,
                        backgroundImage:
                            displayPhotoUrl != null && displayPhotoUrl.isNotEmpty
                                ? CachedNetworkImageProvider(displayPhotoUrl)
                                : null,
                        child: (displayPhotoUrl == null || displayPhotoUrl.isEmpty)
                            ? Text(
                                (displayName.isNotEmpty ? displayName[0] : 'U')
                                    .toUpperCase(),
                                style: GoogleFonts.inter(
                                  color: cs.onPrimaryContainer,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    displayName,
                                    style: GoogleFonts.inter(
                                      color: cs.onSurface,
                                      fontSize: 19,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.4,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (_userRole != AppUserRole.user) ...[
                                  const SizedBox(width: 6),
                                  RoleBadge(role: _userRole, size: 16),
                                ],
                              ],
                            ),
                            if (email.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              GestureDetector(
                                onTap: () {
                                  Clipboard.setData(ClipboardData(text: email));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Email copied',
                                        style: GoogleFonts.inter(fontSize: 13),
                                      ),
                                      behavior: SnackBarBehavior.floating,
                                      duration: const Duration(milliseconds: 1500),
                                    ),
                                  );
                                },
                                child: Text(
                                  email,
                                  style: GoogleFonts.inter(
                                    color: cs.onSurfaceVariant,
                                    fontSize: 12.5,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (bio.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      bio,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 13.5,
                        height: 1.45,
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (branch.isNotEmpty ||
                      wavesCount > 0 ||
                      (rollNumber.isNotEmpty && showRollNumber)) ...[
                    const SizedBox(height: 14),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (branch.isNotEmpty)
                          _FlatChip(
                            icon: Icons.school_outlined,
                            label: branch,
                            color: cs.primary,
                          ),
                        if (rollNumber.isNotEmpty && showRollNumber)
                          _FlatChip(
                            icon: Icons.badge_outlined,
                            label: rollNumber,
                            color: cs.onSurfaceVariant,
                          ),
                        WaveCountBadge(count: wavesCount),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  // ── Joined date ──
                  if (user?.metadata.creationTime != null)
                    _JoinedDateRow(joinedDate: user!.metadata.creationTime!),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: () => _openEditProfile(
                        name: displayName,
                        bio: bio,
                        instagram: instagramId,
                        github: githubId,
                        discord: discordId,
                        letterboxd: letterboxdId,
                        website: websiteUrl,
                        branch: branch,
                        rollNumber: rollNumber,
                        photoUrl: displayPhotoUrl,
                      ),
                      icon: Icon(Icons.edit_outlined, size: 16, color: cs.onSurface),
                      label: Text(
                        'Edit profile',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.surfaceContainerHigh,
                        foregroundColor: cs.onSurface,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  if (hasSocialLinks) ...[
                    const SizedBox(height: 16),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: cs.outlineVariant.withValues(alpha: 0.22),
                    ),
                    const SizedBox(height: 12),
                    _SocialLinksDropdown(
                      instagramId: instagramId,
                      githubId: githubId,
                      discordId: discordId,
                      letterboxdId: letterboxdId,
                      websiteUrl: websiteUrl,
                    ),
                  ],
                  if (user != null) ...[
                    const SizedBox(height: 16),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: cs.outlineVariant.withValues(alpha: 0.22),
                    ),
                    const SizedBox(height: 12),
                    _UserProjectsProfileSection(userId: user.uid),
                  ],
                ],
              ),
            );

            final settingsColumnItems = <Widget>[
              // ── Section 0: Quick Browser Login Credentials ──
              const _ProfileSectionHeader('Quick Login'),
              _QuickCredentialsCard(
                onEdit: (creds) async {
                  final updated = await showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    backgroundColor: Colors.transparent,
                    builder: (_) => _EditQuickCredentialsSheet(
                      initialUsername: creds?.username ?? '',
                      initialPassword: creds?.password ?? '',
                    ),
                  );
                  if (updated == true && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Quick login credentials updated',
                          style: GoogleFonts.inter(fontSize: 13),
                        ),
                        behavior: SnackBarBehavior.floating,
                        duration: const Duration(milliseconds: 1800),
                      ),
                    );
                  }
                },
              ),
              const SizedBox(height: 24),

              // ── Section 1: Appearance (exact Interceptor Chrome M3 Settings layout) ──
              const _ProfileSectionHeader('Appearance'),
              _ProfileSettingsGroup(
                children: [
                  _ProfileSettingsTile(
                    leading: Icon(
                      Icons.dark_mode_outlined,
                      size: 22,
                      color: cs.onSurfaceVariant,
                    ),
                    title: 'Dark theme',
                    subtitle: theme.isDark ? 'On' : 'Off',
                    trailing: Switch.adaptive(
                      value: theme.isDark,
                      activeTrackColor: cs.primary,
                      onChanged: _toggleDarkMode,
                    ),
                    onTap: () => _toggleDarkMode(!theme.isDark),
                  ),
                  _ProfileSettingsTile(
                    leading: Icon(
                      Icons.palette_outlined,
                      size: 22,
                      color: cs.onSurfaceVariant,
                    ),
                    title: 'Theme accent',
                    subtitle: _updatingTheme
                        ? 'Updating...'
                        : U.themeForKey(U.currentThemeKey).label,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: cs.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                      ],
                    ),
                    onTap: _selectThemeStyle,
                  ),
                  ValueListenableBuilder<HomeAttendanceVariant>(
                    valueListenable: HomeAttendancePrefs.variantNotifier,
                    builder: (context, selectedVariant, _) {
                      final idx =
                          HomeAttendanceVariant.values.indexOf(selectedVariant) +
                          1;
                      return _ProfileSettingsTile(
                        leading: Icon(
                          Icons.style_outlined,
                          size: 22,
                          color: cs.onSurfaceVariant,
                        ),
                        title: 'Attendance card style',
                        subtitle: '$idx · ${selectedVariant.shortLabel}',
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                        onTap: _openAttendanceCardStylePicker,
                      );
                    },
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable:
                        HomeAttendancePrefs.colorByPercentageNotifier,
                    builder: (context, colorByPct, _) {
                      return _ProfileSettingsTile(
                        leading: Icon(
                          Icons.water_drop_outlined,
                          size: 22,
                          color: cs.onSurfaceVariant,
                        ),
                        title: 'Color by attendance %',
                        subtitle: colorByPct
                            ? 'Red, orange, yellow & green'
                            : 'Follow app theme',
                        trailing: Switch.adaptive(
                          value: colorByPct,
                          activeTrackColor: cs.primary,
                          onChanged: HomeAttendancePrefs.setColorByPercentage,
                        ),
                        onTap: () => HomeAttendancePrefs.setColorByPercentage(
                          !colorByPct,
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // ── Section 2: General ──
              const _ProfileSectionHeader('General'),
              _ProfileSettingsGroup(
                children: [
                  _ProfileSettingsTile(
                    leading: Icon(
                      Icons.school_outlined,
                      size: 22,
                      color: cs.onSurfaceVariant,
                    ),
                    title: 'University Campus',
                    subtitle: () {
                      final userUniName = (userData['universityName'] ??
                              userData['university'] ??
                              '')
                          .toString()
                          .trim();
                      final userUniId =
                          (userData['selectedUniversityId'] ?? '')
                              .toString()
                              .trim();
                      if (userUniName.isNotEmpty) return userUniName;
                      if (U.cachedUniversityName.isNotEmpty) {
                        return U.cachedUniversityName;
                      }
                      if (userUniId.isNotEmpty) return userUniId;
                      return 'Not selected';
                    }(),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const UniversitySelectionScreen(),
                        ),
                      );
                      if (mounted) setState(() {});
                    },
                  ),
                  _ProfileSettingsTile(
                    leading: Icon(
                      Icons.verified_user_outlined,
                      size: 22,
                      color: cs.onSurfaceVariant,
                    ),
                    title: 'Become moderator',
                    subtitle: 'Verify student status to upload Academics files',
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                    onTap: () async {
                      await Navigator.push(
                        context,
                        buildForwardRoute(const BecomeModeratorScreen()),
                      );
                      _refreshRole();
                    },
                  ),
                  if (_userRole == AppUserRole.superuser)
                    _ProfileSettingsTile(
                      leading: Icon(
                        Icons.admin_panel_settings_outlined,
                        size: 22,
                        color: cs.primary,
                      ),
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
                  if (_userRole == AppUserRole.superuser ||
                      _userRole == AppUserRole.admin)
                    _ProfileSettingsTile(
                      leading: Icon(
                        Icons.shield_outlined,
                        size: 22,
                        color: cs.onSurfaceVariant,
                      ),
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
                  _ProfileSettingsTile(
                    leading: Icon(
                      Icons.info_outline_rounded,
                      size: 22,
                      color: cs.onSurfaceVariant,
                    ),
                    title: 'About UTOPIA',
                    subtitle: 'Info & releases',
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const UtopiaSectionScreen(),
                      ),
                    ),
                  ),
                  _ProfileSettingsTile(
                    leading: Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 22,
                      color: cs.onSurfaceVariant,
                    ),
                    title: 'Feedback & Support',
                    subtitle: 'Bugs & features',
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                    onTap: _openRaiseIssue,
                  ),
                ],
              ),
              const SizedBox(height: 28),

              // ── Sign Out ──
              Center(
                child: FilledButton.tonalIcon(
                  onPressed: _showSignOutDialog,
                  icon: Icon(
                    Icons.logout_rounded,
                    size: 18,
                    color: cs.error,
                  ),
                  label: Text(
                    'Sign out',
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                      color: cs.error,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.error.withValues(alpha: 0.1),
                    foregroundColor: cs.error,
                    elevation: 0,
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: M3Shapes.fullRadius,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),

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
            ];

            if (isDesktop) {
              return ListView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(36, 28, 36, 40),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1080),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          headerRow,
                          const SizedBox(height: 24),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 5, child: identityCard),
                              const SizedBox(width: 24),
                              Expanded(
                                flex: 6,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: settingsColumnItems,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }

            return ListView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 36),
              children: [
                headerRow,
                const SizedBox(height: 22),
                identityCard,
                const SizedBox(height: 24),
                ...settingsColumnItems,
              ]
                  .animate(interval: 30.ms)
                  .fadeIn(duration: 250.ms, curve: Curves.easeOut),
            );
          },
        ),
      ),
    );
  }
}

class _SocialLinksDropdown extends StatefulWidget {
  const _SocialLinksDropdown({
    required this.instagramId,
    required this.githubId,
    required this.discordId,
    required this.letterboxdId,
    required this.websiteUrl,
  });

  final String instagramId;
  final String githubId;
  final String discordId;
  final String letterboxdId;
  final String websiteUrl;

  @override
  State<_SocialLinksDropdown> createState() => _SocialLinksDropdownState();
}

class _SocialLinksDropdownState extends State<_SocialLinksDropdown> {
  bool _isExpanded = false;

  int get _linkCount => [
        widget.instagramId,
        widget.githubId,
        widget.discordId,
        widget.letterboxdId,
        widget.websiteUrl,
      ].where((value) => value.isNotEmpty).length;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasBadges = widget.instagramId.isNotEmpty ||
        widget.githubId.isNotEmpty ||
        widget.discordId.isNotEmpty ||
        widget.letterboxdId.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _isExpanded = !_isExpanded);
          },
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Icon(
                  Icons.link_rounded,
                  color: cs.primary,
                  size: 19,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          'Social links',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHigh,
                          borderRadius: M3Shapes.fullRadius,
                        ),
                        child: Text(
                          '$_linkCount',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  _isExpanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: cs.onSurfaceVariant,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _isExpanded
              ? Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.websiteUrl.isNotEmpty) ...[
                        WebsiteInlineLink(url: widget.websiteUrl),
                        if (hasBadges) const SizedBox(height: 10),
                      ],
                      if (hasBadges)
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (widget.instagramId.isNotEmpty)
                              InstagramBadge(handle: widget.instagramId),
                            if (widget.githubId.isNotEmpty)
                              GithubBadge(handle: widget.githubId),
                            if (widget.discordId.isNotEmpty)
                              DiscordBadge(handle: widget.discordId),
                            if (widget.letterboxdId.isNotEmpty)
                              LetterboxdBadge(handle: widget.letterboxdId),
                          ],
                        ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _JoinedDateRow extends StatelessWidget {
  const _JoinedDateRow({required this.joinedDate});
  final DateTime joinedDate;

  String _format(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return 'Joined ${months[dt.month - 1]} ${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.calendar_today_outlined,
          size: 12.5,
          color: cs.onSurfaceVariant.withValues(alpha: 0.6),
        ),
        const SizedBox(width: 5),
        Text(
          _format(joinedDate),
          style: GoogleFonts.inter(
            color: cs.onSurfaceVariant.withValues(alpha: 0.6),
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _ProfileSectionHeader extends StatelessWidget {
  final String title;
  const _ProfileSectionHeader(this.title);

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

class _ProfileSettingsGroup extends StatelessWidget {
  final List<Widget> children;
  const _ProfileSettingsGroup({required this.children});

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
            if (i > 0 && children[i] is! ValueListenableBuilder)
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

class _ProfileSettingsTile extends StatelessWidget {
  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _ProfileSettingsTile({
    required this.leading,
    required this.title,
    this.subtitle,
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
                width: 38,
                child: Center(child: leading),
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
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          height: 1.25,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 10),
                trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Minimal flat chip — no border, just subtle tinted background
class _FlatChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _FlatChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: M3Shapes.fullRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.inter(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Simple, Clean, Single-Source Edit Profile Sheet ──
class _EditProfileSheet extends StatefulWidget {
  const _EditProfileSheet({
    required this.initialName,
    required this.initialBio,
    required this.initialInstagram,
    required this.initialGithub,
    required this.initialDiscord,
    required this.initialLetterboxd,
    required this.initialWebsite,
    required this.initialBranch,
    required this.initialRollNumber,
    required this.initialPhotoUrl,
  });

  final String initialName;
  final String initialBio;
  final String initialInstagram;
  final String initialGithub;
  final String initialDiscord;
  final String initialLetterboxd;
  final String initialWebsite;
  final String initialBranch;
  final String initialRollNumber;
  final String? initialPhotoUrl;

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _bioController;
  late final TextEditingController _instagramController;
  late final TextEditingController _githubController;
  late final TextEditingController _discordController;
  late final TextEditingController _letterboxdController;
  late final TextEditingController _websiteController;
  late final TextEditingController _rollController;
  String? _selectedBranch;
  String? _photoUrl;
  bool _uploadingPhoto = false;
  bool _saving = false;
  bool _showRollNumberOnProfile = true;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
    _bioController = TextEditingController(text: widget.initialBio);
    _instagramController = TextEditingController(text: widget.initialInstagram);
    _githubController = TextEditingController(text: widget.initialGithub);
    _discordController = TextEditingController(text: widget.initialDiscord);
    _letterboxdController = TextEditingController(text: widget.initialLetterboxd);
    _websiteController = TextEditingController(text: widget.initialWebsite);
    _rollController = TextEditingController(text: widget.initialRollNumber);
    _photoUrl = widget.initialPhotoUrl;
    _selectedBranch = widget.initialBranch.isNotEmpty && kBTechBranches.contains(widget.initialBranch)
        ? widget.initialBranch
        : null;
    _loadProfileSettings();
  }

  Future<void> _loadProfileSettings() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      final doc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      final rollVal = doc.data()?['showRollNumberOnProfile'] as bool?;
      if (mounted) {
        setState(() {
          _showRollNumberOnProfile = rollVal ?? true;
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _nameController.dispose();
    _bioController.dispose();
    _instagramController.dispose();
    _githubController.dispose();
    _discordController.dispose();
    _letterboxdController.dispose();
    _websiteController.dispose();
    _rollController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 92,
      );
      if (picked == null) return;

      if (!mounted) return;
      final croppedFile = await Navigator.push<File>(
        context,
        MaterialPageRoute(
          builder: (_) => WhatsAppProfileCropScreen(
            imageFile: File(picked.path),
          ),
        ),
      );
      if (croppedFile == null) return; // User cancelled cropping

      setState(() => _uploadingPhoto = true);
      final uniId = U.cachedUniversityId.isNotEmpty ? U.cachedUniversityId : 'profiles';
      final downloadUrl = await FileUploadService().uploadProfilePhoto(
        file: croppedFile,
        universityId: uniId,
      );

      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await user.updatePhotoURL(downloadUrl);
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
          'photoUrl': downloadUrl,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        await user.reload();
      }

      if (mounted) {
        setState(() => _photoUrl = downloadUrl);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: U.red,
            content: Text(
              e is FileUploadException ? e.message : 'Failed to update photo',
              style: GoogleFonts.robotoFlex(color: Colors.white, fontSize: 13),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  Future<void> _removePhoto() async {
    try {
      setState(() => _uploadingPhoto = true);
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await user.updatePhotoURL(null);
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
          'photoUrl': null,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        await user.reload();
      }
      if (mounted) {
        setState(() => _photoUrl = null);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: U.red,
            content: Text('Failed to remove photo', style: GoogleFonts.robotoFlex(color: Colors.white, fontSize: 13)),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  Future<void> _save() async {
    final nextName = _nameController.text.trim();
    final nextBio = _bioController.text.trim();
    final nextInstagram = _instagramController.text.trim().replaceAll('@', '');
    final nextGithub = GithubBadge.sanitizeHandle(_githubController.text);
    final nextDiscord = DiscordBadge.sanitizeHandle(_discordController.text);
    final nextLetterboxd = LetterboxdBadge.sanitizeHandle(_letterboxdController.text);
    final rawWebsite = _websiteController.text.trim();
    final nextWebsite = WebsiteBadge.sanitizeUrl(rawWebsite);
    final nextRollNumber = _rollController.text.trim().toUpperCase();

    if (nextName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: U.red,
          content: Text('Name cannot be empty', style: GoogleFonts.robotoFlex(color: Colors.white, fontSize: 13)),
        ),
      );
      return;
    }

    if (rawWebsite.isNotEmpty && nextWebsite.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: U.red,
          content: Text(
            'Please enter a valid website URL (e.g. yoursite.com)',
            style: GoogleFonts.robotoFlex(color: Colors.white, fontSize: 13),
          ),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await user.updateDisplayName(nextName);
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set(
          {
            'displayName': nextName,
            'bio': nextBio,
            'instagramId': nextInstagram,
            'githubId': nextGithub,
            'discordId': nextDiscord,
            'letterboxdId': nextLetterboxd,
            'website': nextWebsite,
            'branch': _selectedBranch ?? '',
            'showRollNumberOnProfile': _showRollNumberOnProfile,
            'rollNumber': nextRollNumber,
            'email': user.email ?? '',
            'lastSeen': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
            if (_photoUrl != null) 'photoUrl': _photoUrl,
          },
          SetOptions(merge: true),
        );
        await user.reload();
      }
      if (mounted) {
        HapticFeedback.lightImpact();
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: U.red,
            content: Text('Could not update profile', style: GoogleFonts.robotoFlex(color: Colors.white, fontSize: 13)),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = appThemeNotifier.value;
    final isDark = theme.isDark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        initialChildSize: 0.90,
        minChildSize: 0.50,
        maxChildSize: 0.96,
        expand: false,
        builder: (context, scrollController) {
          return Container(
            decoration: BoxDecoration(
              color: U.surfaceContainerHigh,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(
                color: U.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.5),
                width: 0.8,
              ),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  // Drag handle
                  const SizedBox(height: 12),
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: U.outlineVariant,
                        borderRadius: M3Shapes.fullRadius,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Top Header Row
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: _saving ? null : () => Navigator.pop(context),
                          child: Text(
                            'Cancel',
                            style: GoogleFonts.robotoFlex(
                              color: U.sub,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          'Edit Profile',
                          style: GoogleFonts.robotoFlex(
                            color: U.text,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        FilledButton(
                          onPressed: _saving ? null : _save,
                          style: FilledButton.styleFrom(
                            backgroundColor: theme.primary,
                            foregroundColor: theme.colorScheme.onPrimary,
                            shape: RoundedRectangleBorder(borderRadius: M3Shapes.fullRadius),
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                            minimumSize: const Size(0, 36),
                          ),
                          child: _saving
                              ? M3ExpressiveShapeLoader(
                                  size: 16,
                                  showContainer: false,
                                  color: theme.colorScheme.onPrimary,
                                )
                              : Text(
                                  'Save',
                                  style: GoogleFonts.robotoFlex(fontSize: 13.5, fontWeight: FontWeight.w700),
                                ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Divider(height: 1, thickness: 0.5, color: U.outlineVariant.withValues(alpha: 0.35)),

                  // Form List
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(22, 18, 22, 36),
                      children: [
                        // Avatar Editor
                        Center(
                          child: Column(
                            children: [
                              Stack(
                                alignment: Alignment.center,
                                children: [
                                  CircleAvatar(
                                    radius: 42,
                                    backgroundColor: theme.primary.withValues(alpha: 0.12),
                                    backgroundImage: _photoUrl != null && _photoUrl!.isNotEmpty
                                        ? CachedNetworkImageProvider(_photoUrl!)
                                        : null,
                                    child: (_photoUrl == null || _photoUrl!.isEmpty)
                                        ? Text(
                                            (_nameController.text.isNotEmpty ? _nameController.text : 'U')[0].toUpperCase(),
                                            style: GoogleFonts.robotoFlex(
                                              color: theme.primary,
                                              fontSize: 32,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          )
                                        : null,
                                  ),
                                  if (_uploadingPhoto)
                                    Container(
                                      width: 84,
                                      height: 84,
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(alpha: 0.6),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Center(
                                        child: M3ExpressiveShapeLoader(
                                          size: 38,
                                          showContainer: false,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 10),

                              // Photo Action Chips
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  ActionChip(
                                    avatar: Icon(Icons.photo_camera_rounded, size: 15, color: theme.primary),
                                    label: Text('Camera', style: GoogleFonts.robotoFlex(fontSize: 12, fontWeight: FontWeight.w600)),
                                    onPressed: _uploadingPhoto ? null : () => _pickPhoto(ImageSource.camera),
                                  ),
                                  const SizedBox(width: 8),
                                  ActionChip(
                                    avatar: Icon(Icons.photo_library_rounded, size: 15, color: theme.primary),
                                    label: Text('Gallery', style: GoogleFonts.robotoFlex(fontSize: 12, fontWeight: FontWeight.w600)),
                                    onPressed: _uploadingPhoto ? null : () => _pickPhoto(ImageSource.gallery),
                                  ),
                                  if (_photoUrl != null && _photoUrl!.isNotEmpty) ...[
                                    const SizedBox(width: 8),
                                    ActionChip(
                                      avatar: Icon(Icons.delete_outline_rounded, size: 15, color: U.red),
                                      label: Text('Remove', style: GoogleFonts.robotoFlex(fontSize: 12, fontWeight: FontWeight.w600, color: U.red)),
                                      onPressed: _uploadingPhoto ? null : _removePhoto,
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),

                        // Name
                        _fieldLabel('FULL NAME'),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _nameController,
                          maxLength: 40,
                          textInputAction: TextInputAction.next,
                          scrollPadding: const EdgeInsets.only(bottom: 80, top: 20),
                          style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14.5),
                          cursorColor: theme.primary,
                          decoration: _inputDec(
                            hint: 'Your name',
                            icon: Icon(Icons.person_outline_rounded, size: 20, color: theme.primary),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Bio
                        _fieldLabel('BIO'),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _bioController,
                          maxLines: 3,
                          maxLength: 150,
                          scrollPadding: const EdgeInsets.only(bottom: 80, top: 20),
                          style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14),
                          cursorColor: theme.primary,
                          decoration: _inputDec(
                            hint: 'About you...',
                            icon: Padding(
                              padding: const EdgeInsets.only(bottom: 36),
                              child: Icon(Icons.format_quote_rounded, size: 20, color: theme.primary),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Instagram
                        _fieldLabel('INSTAGRAM USERNAME'),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _instagramController,
                          maxLength: 30,
                          textInputAction: TextInputAction.next,
                          scrollPadding: const EdgeInsets.only(bottom: 80, top: 20),
                          style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14.5),
                          cursorColor: theme.primary,
                          decoration: _inputDec(
                            hint: 'username',
                            prefixText: '@ ',
                            icon: const Padding(
                              padding: EdgeInsets.all(12),
                              child: RealInstagramIcon(size: 18),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // GitHub
                        _fieldLabel('GITHUB USERNAME'),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _githubController,
                          maxLength: 39,
                          textInputAction: TextInputAction.next,
                          scrollPadding: const EdgeInsets.only(bottom: 80, top: 20),
                          style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14.5),
                          cursorColor: theme.primary,
                          decoration: _inputDec(
                            hint: 'username',
                            prefixText: '@ ',
                            icon: const Padding(
                              padding: EdgeInsets.all(12),
                              child: RealGithubIcon(size: 18),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Discord
                        _fieldLabel('DISCORD USERNAME OR TAG'),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _discordController,
                          maxLength: 37,
                          textInputAction: TextInputAction.next,
                          scrollPadding: const EdgeInsets.only(bottom: 80, top: 20),
                          style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14.5),
                          cursorColor: theme.primary,
                          decoration: _inputDec(
                            hint: 'username or username#0000',
                            prefixText: '@ ',
                            icon: const Padding(
                              padding: EdgeInsets.all(12),
                              child: RealDiscordIcon(size: 18),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Letterboxd
                        _fieldLabel('LETTERBOXD LINK OR USERNAME'),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _letterboxdController,
                          maxLength: 80,
                          textInputAction: TextInputAction.next,
                          scrollPadding: const EdgeInsets.only(bottom: 80, top: 20),
                          style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14.5),
                          cursorColor: theme.primary,
                          decoration: _inputDec(
                            hint: 'letterboxd.com/username or username',
                            icon: const Padding(
                              padding: EdgeInsets.all(12),
                              child: RealLetterboxdIcon(size: 18),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Personal Website
                        _fieldLabel('PERSONAL WEBSITE'),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _websiteController,
                          maxLength: 120,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          textInputAction: TextInputAction.next,
                          scrollPadding: const EdgeInsets.only(bottom: 80, top: 20),
                          style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14.5),
                          cursorColor: theme.primary,
                          decoration: _inputDec(
                            hint: 'https://yoursite.com',
                            icon: const Padding(
                              padding: EdgeInsets.all(12),
                              child: RealWebsiteIcon(size: 18),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Branch Dropdown
                        _fieldLabel('BRANCH / SPECIALIZATION'),
                        const SizedBox(height: 6),
                        DropdownButtonFormField<String>(
                          initialValue: _selectedBranch,
                          isExpanded: true,
                          dropdownColor: U.surfaceContainerHigh,
                          style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14),
                          icon: Icon(Icons.keyboard_arrow_down_rounded, color: U.sub),
                          decoration: _inputDec(
                            hint: 'Select branch...',
                            icon: Icon(Icons.school_outlined, size: 20, color: theme.primary),
                          ),
                          items: kBTechBranches.map((branch) {
                            return DropdownMenuItem<String>(
                              value: branch,
                              child: Text(
                                branch,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.robotoFlex(color: U.text, fontSize: 13.5),
                              ),
                            );
                          }).toList(),
                          onChanged: (val) => setState(() => _selectedBranch = val),
                        ),
                        const SizedBox(height: 16),

                        // Roll Number
                        _fieldLabel('ROLL NUMBER (OPTIONAL)'),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _rollController,
                          maxLength: 20,
                          textCapitalization: TextCapitalization.characters,
                          textInputAction: TextInputAction.done,
                          scrollPadding: const EdgeInsets.only(bottom: 80, top: 20),
                          style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14.5, letterSpacing: 0.5),
                          cursorColor: theme.primary,
                          decoration: _inputDec(
                            hint: 'e.g. ${rollNumberExampleForBranch(_selectedBranch)}',
                            icon: Icon(Icons.badge_outlined, size: 20, color: theme.primary),
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Show Roll Number on Profile toggle
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: isDark
                                ? U.surfaceContainerLowest.withValues(alpha: 0.6)
                                : U.surfaceContainerHighest.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: U.outlineVariant.withValues(alpha: 0.4),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.badge_outlined, size: 20, color: theme.primary),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Show Roll Number on Profile',
                                      style: GoogleFonts.robotoFlex(
                                        color: U.text,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      'Make your student roll ID visible to other students',
                                      style: GoogleFonts.robotoFlex(
                                        color: U.sub,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: _showRollNumberOnProfile,
                                activeThumbColor: theme.primary,
                                activeTrackColor: theme.primary.withValues(alpha: 0.25),
                                inactiveThumbColor: isDark ? const Color(0xFFD4D4D8) : U.sub,
                                inactiveTrackColor: isDark ? const Color(0xFF27272A) : U.surfaceContainerHighest,
                                trackOutlineColor: WidgetStateProperty.resolveWith(
                                  (states) => states.contains(WidgetState.selected)
                                      ? theme.primary.withValues(alpha: 0.5)
                                      : U.outlineVariant.withValues(alpha: 0.5),
                                ),
                                onChanged: (val) => setState(() => _showRollNumberOnProfile = val),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _fieldLabel(String label) {
    return Text(
      label,
      style: GoogleFonts.robotoFlex(
        color: U.sub,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.1,
      ),
    );
  }

  InputDecoration _inputDec({
    required String hint,
    required Widget icon,
    String? prefixText,
  }) {
    final theme = appThemeNotifier.value;
    final isDark = theme.isDark;
    return InputDecoration(
      hintText: hint,
      hintStyle: GoogleFonts.robotoFlex(color: U.dim, fontSize: 13.5),
      prefixIcon: icon,
      prefixText: prefixText,
      prefixStyle: GoogleFonts.robotoFlex(color: theme.primary, fontWeight: FontWeight.w700, fontSize: 14.5),
      filled: true,
      fillColor: isDark
          ? U.surfaceContainerLowest.withValues(alpha: 0.6)
          : U.surfaceContainerHighest.withValues(alpha: 0.5),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: U.outlineVariant.withValues(alpha: 0.4), width: 0.8),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: U.outlineVariant.withValues(alpha: 0.4), width: 0.8),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: theme.primary, width: 1.5),
      ),
    );
  }
}

// ── Chrome-style Theme Selector Sheet (Dark/Light + 15 Tri-Tone Swatches + Custom) ──
class _ThemeStyleSheet extends StatefulWidget {
  const _ThemeStyleSheet({required this.currentKey});

  final String currentKey;

  @override
  State<_ThemeStyleSheet> createState() => _ThemeStyleSheetState();
}

class _ThemeStyleSheetState extends State<_ThemeStyleSheet> {
  Future<void> _openCustomColorPicker(AppTheme activeTheme) async {
    final isDark = activeTheme.isDark;
    final initialColor =
        U.parseCustomThemeColor(activeTheme.key) ?? activeTheme.primary;
    final picked = await showModalBottomSheet<Color>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CustomColorPickerSheet(
        initialColor: initialColor,
        isDark: isDark,
      ),
    );
    if (picked != null && mounted) {
      HapticFeedback.selectionClick();
      U.applyTheme(U.customThemeKey(picked, isDark));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppTheme>(
      valueListenable: appThemeNotifier,
      builder: (context, activeTheme, _) {
        final cs = activeTheme.colorScheme;
        final isDark = activeTheme.isDark;
        final accents = U.themesForBrightness(isDark);
        final isCustomActive = U.isCustomThemeKey(activeTheme.key);

        return Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Theme color',
                            style: GoogleFonts.inter(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isCustomActive
                                ? '${activeTheme.label} · ${activeTheme.description}'
                                : activeTheme.label,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: cs.primary,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.close_rounded,
                          color: cs.onSurfaceVariant,
                          size: 20,
                        ),
                        onPressed: () =>
                            Navigator.pop(context, activeTheme.key),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Dark Theme Toggle
                  InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      final nextKey = U.counterpartKey(
                        activeTheme.key,
                        !isDark,
                      );
                      U.applyTheme(nextKey);
                    },
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isDark
                                ? Icons.dark_mode_outlined
                                : Icons.light_mode_outlined,
                            color: cs.primary,
                            size: 22,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Dark theme',
                                  style: GoogleFonts.inter(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurface,
                                  ),
                                ),
                                Text(
                                  isDark ? 'On' : 'Off',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch.adaptive(
                            value: isDark,
                            activeTrackColor: cs.primary,
                            onChanged: (val) {
                              HapticFeedback.selectionClick();
                              final nextKey = U.counterpartKey(
                                activeTheme.key,
                                val,
                              );
                              U.applyTheme(nextKey);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Chrome-style 4x4 Tri-Tone Color Grid + Custom Eyedropper
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 1.0,
                        ),
                    itemCount: accents.length + 1,
                    itemBuilder: (context, index) {
                      if (index == accents.length) {
                        return _ChromeColorTile(
                          tileColor: cs.surfaceContainerHigh,
                          isSelected: isCustomActive,
                          checkBgColor: cs.primary,
                          checkFgColor: cs.onPrimary,
                          tooltip: 'Custom color',
                          onTap: () => _openCustomColorPicker(activeTheme),
                          child: Container(
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: Icon(
                                Icons.colorize_rounded,
                                size: 22,
                                color: cs.onPrimaryContainer,
                              ),
                            ),
                          ),
                        );
                      }

                      final t = accents[index];
                      final isSelected = t.key == activeTheme.key;

                      return _ChromeColorTile(
                        tileColor: cs.surfaceContainerHigh,
                        isSelected: isSelected,
                        checkBgColor: cs.primary,
                        checkFgColor: cs.onPrimary,
                        tooltip: t.label,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          U.applyTheme(t.key);
                        },
                        child: _ChromeTriToneSwatch(theme: t),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ChromeColorTile extends StatelessWidget {
  const _ChromeColorTile({
    required this.tileColor,
    required this.isSelected,
    required this.checkBgColor,
    required this.checkFgColor,
    required this.tooltip,
    required this.onTap,
    required this.child,
  });

  final Color tileColor;
  final bool isSelected;
  final Color checkBgColor;
  final Color checkFgColor;
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: tileColor,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(11),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(child: child),
                if (isSelected)
                  Positioned(
                    top: -2,
                    right: -2,
                    child: Container(
                      width: 21,
                      height: 21,
                      decoration: BoxDecoration(
                        color: checkBgColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: tileColor,
                          width: 2,
                        ),
                      ),
                      child: Icon(
                        Icons.check_rounded,
                        size: 13,
                        color: checkFgColor,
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

class _ChromeTriToneSwatch extends StatelessWidget {
  const _ChromeTriToneSwatch({required this.theme});

  final AppTheme theme;

  @override
  Widget build(BuildContext context) {
    final cs = theme.colorScheme;
    final isDark = theme.isDark;
    final topColor = isDark ? cs.primaryContainer : cs.primary;
    final bottomLeftColor = isDark ? cs.primary : cs.primaryContainer;
    final bottomRightColor = Color.lerp(
      cs.secondaryContainer,
      cs.outline,
      isDark ? 0.42 : 0.25,
    )!;

    return ClipOval(
      child: Column(
        children: [
          Expanded(
            child: Container(color: topColor),
          ),
          Expanded(
            child: Row(
              children: [
                Expanded(child: Container(color: bottomLeftColor)),
                Expanded(child: Container(color: bottomRightColor)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomColorPickerSheet extends StatefulWidget {
  const _CustomColorPickerSheet({
    required this.initialColor,
    required this.isDark,
  });

  final Color initialColor;
  final bool isDark;

  @override
  State<_CustomColorPickerSheet> createState() =>
      _CustomColorPickerSheetState();
}

class _CustomColorPickerSheetState extends State<_CustomColorPickerSheet> {
  late HSVColor _hsv;
  late final TextEditingController _hexController;
  bool _editingHex = false;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initialColor);
    _hexController = TextEditingController(text: _formatHex(_hsv.toColor()));
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  String _formatHex(Color color) {
    final rgb = color.toARGB32() & 0x00FFFFFF;
    return rgb.toRadixString(16).padLeft(6, '0').toUpperCase();
  }

  void _updateHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      if (!_editingHex) {
        _hexController.text = _formatHex(next.toColor());
      }
    });
  }

  void _onHexChanged(String value) {
    final clean = value.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final parsed = int.tryParse(clean, radix: 16);
      if (parsed != null) {
        setState(() {
          _hsv = HSVColor.fromColor(Color(0xFF000000 | parsed));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pickedColor = _hsv.toColor();
    final previewTheme = AppTheme.fromSeed(
      key: 'preview',
      accentId: 'custom',
      label: 'Custom',
      description: '#${_formatHex(pickedColor)}',
      seedColor: pickedColor,
      brightness: widget.isDark ? Brightness.dark : Brightness.light,
    );
    final cs = previewTheme.colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    SizedBox(
                      width: 42,
                      height: 42,
                      child: _ChromeTriToneSwatch(theme: previewTheme),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Custom color',
                            style: GoogleFonts.inter(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: cs.onSurface,
                            ),
                          ),
                          Text(
                            '#${_formatHex(pickedColor)}',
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
                      icon: Icon(
                        Icons.close_rounded,
                        color: cs.onSurfaceVariant,
                        size: 20,
                      ),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // 2D Saturation / Value Picker
                LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    const height = 176.0;
                    void updateFromLocal(Offset pos) {
                      final s = (pos.dx / width).clamp(0.0, 1.0);
                      final v = 1.0 - (pos.dy / height).clamp(0.0, 1.0);
                      _editingHex = false;
                      _updateHsv(_hsv.withSaturation(s).withValue(v));
                    }

                    return GestureDetector(
                      onPanDown: (d) => updateFromLocal(d.localPosition),
                      onPanUpdate: (d) => updateFromLocal(d.localPosition),
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Stack(
                            children: [
                              Container(
                                color: HSVColor.fromAHSV(1, _hsv.hue, 1, 1)
                                    .toColor(),
                              ),
                              Container(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [Colors.white, Color(0x00FFFFFF)],
                                  ),
                                ),
                              ),
                              Container(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [Color(0x00000000), Colors.black],
                                  ),
                                ),
                              ),
                              Positioned(
                                left: (_hsv.saturation * width - 11).clamp(
                                  0.0,
                                  width - 22,
                                ),
                                top: ((1.0 - _hsv.value) * height - 11).clamp(
                                  0.0,
                                  height - 22,
                                ),
                                child: Container(
                                  width: 22,
                                  height: 22,
                                  decoration: BoxDecoration(
                                    color: pickedColor,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 2.5,
                                    ),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Colors.black38,
                                        blurRadius: 4,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),

                // Rainbow Hue Bar
                LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    const height = 28.0;
                    void updateHue(Offset pos) {
                      final hue = ((pos.dx / width).clamp(0.0, 1.0)) * 360.0;
                      _editingHex = false;
                      _updateHsv(_hsv.withHue(hue));
                    }

                    return GestureDetector(
                      onPanDown: (d) => updateHue(d.localPosition),
                      onPanUpdate: (d) => updateHue(d.localPosition),
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            Container(
                              height: 18,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(9),
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFFFF0000),
                                    Color(0xFFFFFF00),
                                    Color(0xFF00FF00),
                                    Color(0xFF00FFFF),
                                    Color(0xFF0000FF),
                                    Color(0xFFFF00FF),
                                    Color(0xFFFF0000),
                                  ],
                                ),
                              ),
                            ),
                            Positioned(
                              left: ((_hsv.hue / 360.0) * width - 12).clamp(
                                0.0,
                                width - 24,
                              ),
                              child: Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: HSVColor.fromAHSV(1, _hsv.hue, 1, 1)
                                      .toColor(),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2.5,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Colors.black38,
                                      blurRadius: 4,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),

                // Hex input & Apply row
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _hexController,
                        onTap: () => _editingHex = true,
                        onChanged: _onHexChanged,
                        maxLength: 6,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'[0-9a-fA-F]'),
                          ),
                        ],
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                        decoration: InputDecoration(
                          counterText: '',
                          prefixText: '# ',
                          prefixStyle: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurfaceVariant,
                          ),
                          filled: true,
                          fillColor: cs.surfaceContainerHigh,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.primary,
                        foregroundColor: cs.onPrimary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 14,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () => Navigator.pop(context, pickedColor),
                      child: Text(
                        'Apply',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Raise Issue / Contact Support Sheet ──
class _RaiseIssueSheet extends StatefulWidget {
  const _RaiseIssueSheet();

  @override
  State<_RaiseIssueSheet> createState() => _RaiseIssueSheetState();
}

class _RaiseIssueSheetState extends State<_RaiseIssueSheet> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descController = TextEditingController();

  File? _selectedFile;
  String? _selectedFilename;
  bool _submitting = false;

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    try {
      final result = await FileUploadService().pickFile();
      if (result != null) {
        final size = await result.$1.length();
        if (size > 5 * 1024 * 1024) {
          throw Exception('Image size must be less than 5 MB.');
        }
        setState(() {
          _selectedFile = result.$1;
          _selectedFilename = result.$2;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: U.red,
            content: Text(e.toString(), style: GoogleFonts.robotoFlex(color: Colors.white, fontSize: 13)),
          ),
        );
      }
    }
  }

  void _clearImage() {
    setState(() {
      _selectedFile = null;
      _selectedFilename = null;
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _submitting = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      final userName = user?.displayName ?? 'Student';
      final userEmail = user?.email ?? 'anonymous';

      String imageUrl = '';
      if (_selectedFile != null) {
        final univId = U.cachedUniversityId.isNotEmpty ? U.cachedUniversityId : 'support';
        imageUrl = await FileUploadService().uploadFile(
          file: _selectedFile!,
          originalFilename: _selectedFilename ?? 'image.png',
          universityId: univId,
        );
      }

      final success = await EmailService().sendIssueReport(
        userName: userName,
        userEmail: userEmail,
        title: _titleController.text.trim(),
        description: _descController.text.trim(),
        imageUrls: imageUrl,
      );

      if (success) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: U.green,
              content: Text(
                'Report submitted successfully!',
                style: GoogleFonts.robotoFlex(color: U.bg, fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ),
          );
          Navigator.pop(context);
        }
      } else {
        throw Exception('Failed to send report');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: U.red,
            content: Text(e.toString(), style: GoogleFonts.robotoFlex(color: Colors.white, fontSize: 13)),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = appThemeNotifier.value;
    final isDark = theme.isDark;

    return Container(
      decoration: BoxDecoration(
        color: U.surfaceContainerHigh,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: U.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.5),
          width: 0.8,
        ),
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: U.outlineVariant,
                      borderRadius: M3Shapes.fullRadius,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: _submitting ? null : () => Navigator.pop(context),
                      child: Text('Cancel', style: GoogleFonts.robotoFlex(color: U.sub, fontSize: 14.5)),
                    ),
                    Text(
                      'Feedback & Support',
                      style: GoogleFonts.robotoFlex(color: U.text, fontSize: 16.5, fontWeight: FontWeight.w700),
                    ),
                    FilledButton(
                      onPressed: _submitting ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: theme.primary,
                        foregroundColor: theme.colorScheme.onPrimary,
                        shape: RoundedRectangleBorder(borderRadius: M3Shapes.fullRadius),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      ),
                      child: _submitting
                          ? M3ExpressiveShapeLoader(
                              size: 16,
                              showContainer: false,
                              color: theme.colorScheme.onPrimary,
                            )
                          : Text('Submit', style: GoogleFonts.robotoFlex(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _titleController,
                  enabled: !_submitting,
                  style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14.5),
                  decoration: InputDecoration(
                    labelText: 'TITLE',
                    hintText: 'e.g. Attendance page sync issue',
                    filled: true,
                    fillColor: isDark
                        ? U.surfaceContainerLowest.withValues(alpha: 0.6)
                        : U.surfaceContainerHighest.withValues(alpha: 0.5),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  validator: (val) => val == null || val.trim().isEmpty ? 'Enter a title' : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _descController,
                  enabled: !_submitting,
                  maxLines: 4,
                  style: GoogleFonts.robotoFlex(color: U.text, fontSize: 14),
                  decoration: InputDecoration(
                    labelText: 'DESCRIPTION',
                    hintText: 'Describe the issue in detail...',
                    filled: true,
                    fillColor: isDark
                        ? U.surfaceContainerLowest.withValues(alpha: 0.6)
                        : U.surfaceContainerHighest.withValues(alpha: 0.5),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  validator: (val) => val == null || val.trim().isEmpty ? 'Enter a description' : null,
                ),
                const SizedBox(height: 14),
                if (_selectedFile == null)
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _submitting ? null : _pickImage,
                      icon: Icon(Icons.add_a_photo_outlined, size: 17, color: theme.primary),
                      label: Text('Attach Screenshot (Optional)', style: GoogleFonts.robotoFlex(color: theme.primary, fontSize: 13)),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  )
                else
                  Container(
                    decoration: BoxDecoration(
                      color: isDark ? U.surfaceContainerLowest : U.surfaceContainer,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: U.outlineVariant.withValues(alpha: 0.45)),
                    ),
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: Image.file(_selectedFile!, fit: BoxFit.cover),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _selectedFilename ?? 'screenshot.png',
                            style: GoogleFonts.robotoFlex(color: U.text, fontSize: 13, fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          onPressed: _submitting ? null : _clearImage,
                          icon: Icon(Icons.close_rounded, color: U.red, size: 18),
                        ),
                      ],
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

/// Profile Section displaying projects authored or contributed to by the user.
class _UserProjectsProfileSection extends StatefulWidget {
  final String userId;

  const _UserProjectsProfileSection({required this.userId});

  @override
  State<_UserProjectsProfileSection> createState() => _UserProjectsProfileSectionState();
}

class _UserProjectsProfileSectionState extends State<_UserProjectsProfileSection> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    if (widget.userId.isEmpty) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;

    return StreamBuilder<List<ProjectModel>>(
      stream: ProjectService().getUserProjectsStream(widget.userId),
      builder: (context, snapshot) {
        final projects = snapshot.data ?? [];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header (Tappable to Expand / Collapse)
            InkWell(
              onTap: () {
                setState(() {
                  _isExpanded = !_isExpanded;
                });
              },
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.rocket_launch_outlined,
                      color: cs.primary,
                      size: 19,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              'Projects',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.2,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                          if (projects.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHigh,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                '${projects.length}',
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const CreateProjectScreen(),
                          ),
                        );
                      },
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('Add'),
                      style: TextButton.styleFrom(
                        foregroundColor: cs.primary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _isExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: cs.onSurfaceVariant,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),

            if (_isExpanded) ...[
              const SizedBox(height: 12),

              if (projects.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.lightbulb_outline_rounded,
                        size: 24,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'No projects showcased yet',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Publish your academic projects, hackathons, or apps to get recognized.',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: projects.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final p = projects[index];
                    final isOwner = p.ownerId == widget.userId;
                    final role = isOwner
                        ? 'Owner & Lead'
                        : (p.contributors.firstWhere(
                              (c) => c.userId == widget.userId,
                              orElse: () => ProjectContributor(
                                userId: widget.userId,
                                name: '',
                                role: 'Contributor',
                              ),
                            ).role ??
                            'Contributor');

                    return Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ProjectDetailScreen(
                                projectId: p.id,
                                initialProject: p,
                              ),
                            ),
                          );
                        },
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  width: 48,
                                  height: 48,
                                  color: cs.surfaceContainerHighest,
                                  child: p.coverImage.isNotEmpty
                                      ? CachedNetworkImage(
                                          imageUrl: p.coverImage,
                                          fit: BoxFit.cover,
                                          placeholder: (context, url) => Center(
                                            child: M3ExpressiveShapeLoader(
                                              size: 24,
                                              showContainer: false,
                                              color: cs.primary,
                                            ),
                                          ),
                                          errorWidget:
                                              (context, url, error) => Icon(
                                            Icons.code_rounded,
                                            color: cs.onSurfaceVariant,
                                            size: 20,
                                          ),
                                        )
                                      : Icon(
                                          Icons.palette_outlined,
                                          color: cs.onSurfaceVariant,
                                          size: 20,
                                        ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            '$role · ${p.relativeTime}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: GoogleFonts.inter(
                                              fontSize: 11.5,
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                        if (p.likesCount > 0) ...[
                                          Text(
                                            ' · ',
                                            style: GoogleFonts.inter(
                                              fontSize: 11.5,
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                          Icon(
                                            Icons.favorite_rounded,
                                            size: 11,
                                            color: cs.error,
                                          ),
                                          const SizedBox(width: 3),
                                          Text(
                                            '${p.likesCount}',
                                            style: GoogleFonts.inter(
                                              fontSize: 11.5,
                                              color: cs.onSurfaceVariant,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ],
        );
      },
    );
  }
}

class _QuickCredentialsCard extends StatefulWidget {
  const _QuickCredentialsCard({required this.onEdit});

  final ValueChanged<QuickCredentials?> onEdit;

  @override
  State<_QuickCredentialsCard> createState() => _QuickCredentialsCardState();
}

class _QuickCredentialsCardState extends State<_QuickCredentialsCard> {
  static const String _webAddress = 'utopia.infernokairos.in';
  static const String _webUrl = 'https://utopia.infernokairos.in';

  bool _showPassword = false;
  String? _copiedField;

  Future<void> _openWebAddress() async {
    HapticFeedback.selectionClick();
    final uri = Uri.parse(_webUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _copy(String field, String value) {
    if (value.isEmpty) return;
    HapticFeedback.selectionClick();
    Clipboard.setData(ClipboardData(text: value));
    // Avoid showing an in-app bottom SnackBar since OS clipboard toasts
    // already notify the user; show subtle inline check feedback instead.
    setState(() => _copiedField = field);
    Future.delayed(const Duration(milliseconds: 1400), () {
      if (mounted && _copiedField == field) {
        setState(() => _copiedField = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return StreamBuilder<QuickCredentials?>(
      stream: QuickAuthService.instance.streamCurrentCredentials(),
      builder: (context, snapshot) {
        final creds = snapshot.data;
        final username = creds?.username ?? '';
        final password = creds?.password ?? '';

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.key_rounded,
                      size: 18,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Browser quick login',
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'Sign in on any lab PC or browser without Google',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.tonal(
                    onPressed: () => widget.onEdit(creds),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      backgroundColor: cs.surfaceContainerHigh,
                      foregroundColor: cs.onSurface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      'Edit',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (creds == null)
                Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Assigning your username & password...',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Text(
                            'Web address',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: GestureDetector(
                              onTap: _openWebAddress,
                              behavior: HitTestBehavior.opaque,
                              child: Text(
                                _webAddress,
                                textAlign: TextAlign.right,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: cs.primary,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            onPressed: () => _copy('web', _webUrl),
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 30,
                              minHeight: 30,
                            ),
                            padding: EdgeInsets.zero,
                            tooltip: 'Copy web address',
                            icon: Icon(
                              _copiedField == 'web'
                                  ? Icons.check_rounded
                                  : Icons.copy_rounded,
                              size: 16,
                              color: _copiedField == 'web'
                                  ? cs.primary
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      Divider(
                        height: 12,
                        thickness: 0.7,
                        color: cs.outlineVariant.withValues(alpha: 0.22),
                      ),
                      Row(
                        children: [
                          Text(
                            'Username',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '@$username',
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            onPressed: () => _copy('username', username),
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 30,
                              minHeight: 30,
                            ),
                            padding: EdgeInsets.zero,
                            tooltip: 'Copy username',
                            icon: Icon(
                              _copiedField == 'username'
                                  ? Icons.check_rounded
                                  : Icons.copy_rounded,
                              size: 16,
                              color: _copiedField == 'username'
                                  ? cs.primary
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      Divider(
                        height: 12,
                        thickness: 0.7,
                        color: cs.outlineVariant.withValues(alpha: 0.22),
                      ),
                      Row(
                        children: [
                          Text(
                            'Password',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              password.isEmpty
                                  ? 'Not set'
                                  : (_showPassword
                                      ? password
                                      : '•' * password.length.clamp(6, 12)),
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          if (password.isNotEmpty) ...[
                            IconButton(
                              onPressed: () {
                                setState(() => _showPassword = !_showPassword);
                              },
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                minWidth: 30,
                                minHeight: 30,
                              ),
                              padding: EdgeInsets.zero,
                              tooltip: _showPassword ? 'Hide password' : 'Show password',
                              icon: Icon(
                                _showPassword
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                size: 17,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            IconButton(
                              onPressed: () => _copy('password', password),
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                minWidth: 30,
                                minHeight: 30,
                              ),
                              padding: EdgeInsets.zero,
                              tooltip: 'Copy password',
                              icon: Icon(
                                _copiedField == 'password'
                                    ? Icons.check_rounded
                                    : Icons.copy_rounded,
                                size: 16,
                                color: _copiedField == 'password'
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _EditQuickCredentialsSheet extends StatefulWidget {
  const _EditQuickCredentialsSheet({
    required this.initialUsername,
    required this.initialPassword,
  });

  final String initialUsername;
  final String initialPassword;

  @override
  State<_EditQuickCredentialsSheet> createState() =>
      _EditQuickCredentialsSheetState();
}

class _EditQuickCredentialsSheetState extends State<_EditQuickCredentialsSheet> {
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  bool _obscure = false;
  bool _saving = false;
  String? _error;

  Timer? _debounce;
  bool _checking = false;
  bool? _available;
  String? _hint;

  @override
  void initState() {
    super.initState();
    _usernameController = TextEditingController(text: widget.initialUsername);
    _passwordController = TextEditingController(text: widget.initialPassword);
    _usernameController.addListener(_onUsernameChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _usernameController.removeListener(_onUsernameChanged);
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _onUsernameChanged() {
    _debounce?.cancel();
    final normalized = QuickAuthService.normalizeUsername(_usernameController.text);
    if (normalized.isEmpty) {
      setState(() {
        _checking = false;
        _available = null;
        _hint = null;
      });
      return;
    }
    if (normalized == widget.initialUsername) {
      setState(() {
        _checking = false;
        _available = true;
        _hint = 'Current username';
      });
      return;
    }
    final err = QuickAuthService.validateUsername(normalized);
    if (err != null) {
      setState(() {
        _checking = false;
        _available = false;
        _hint = err;
      });
      return;
    }
    setState(() {
      _checking = true;
      _available = null;
      _hint = 'Checking availability...';
    });
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final res = await QuickAuthService.instance.checkUsernameAvailability(
        normalized,
      );
      if (!mounted) return;
      if (QuickAuthService.normalizeUsername(_usernameController.text) != normalized) {
        return;
      }
      setState(() {
        _checking = false;
        _available = res.available;
        _hint = res.available
            ? '@$normalized is available'
            : (res.error ?? 'Username is already taken.');
      });
    });
  }

  Future<void> _save() async {
    final username = QuickAuthService.normalizeUsername(_usernameController.text);
    final password = _passwordController.text;

    final userErr = QuickAuthService.validateUsername(username);
    if (userErr != null) {
      setState(() => _error = userErr);
      return;
    }
    final passErr = QuickAuthService.validatePassword(password);
    if (passErr != null) {
      setState(() => _error = passErr);
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await QuickAuthService.instance.updateCredentials(
        username: username,
        password: password,
      );
      if (mounted) {
        HapticFeedback.lightImpact();
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is QuickAuthException
            ? e.message
            : e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: cs.outlineVariant.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Edit quick login',
                            style: GoogleFonts.inter(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: _saving ? null : () => Navigator.pop(context),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _usernameController,
                      enabled: !_saving,
                      autocorrect: false,
                      style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14.5),
                      decoration: InputDecoration(
                        labelText: 'Username',
                        prefixText: '@ ',
                        prefixStyle: GoogleFonts.inter(
                          color: cs.primary,
                          fontWeight: FontWeight.w700,
                        ),
                        suffixIcon: _checking
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            : (_available != null
                                ? Icon(
                                    _available!
                                        ? Icons.check_circle_rounded
                                        : Icons.cancel_rounded,
                                    size: 19,
                                    color: _available! ? cs.primary : cs.error,
                                  )
                                : null),
                        filled: true,
                        fillColor: cs.surfaceContainer,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    if (_hint != null) ...[
                      const SizedBox(height: 6),
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          _hint!,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: _available == false
                                ? cs.error
                                : (_available == true
                                    ? cs.primary
                                    : cs.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passwordController,
                      enabled: !_saving,
                      obscureText: _obscure,
                      style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14.5),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: _saving
                                  ? null
                                  : () {
                                      _passwordController.text =
                                          QuickAuthService.generateReadablePassword();
                                      setState(() => _obscure = false);
                                    },
                              child: Text(
                                'Random',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: () => setState(() => _obscure = !_obscure),
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 19,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        filled: true,
                        fillColor: cs.surfaceContainer,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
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
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _saving ? null : _save,
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.primary,
                        foregroundColor: cs.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: _saving
                          ? M3ExpressiveShapeLoader(
                              size: 18,
                              showContainer: false,
                              color: cs.onPrimary,
                            )
                          : Text(
                              'Save credentials',
                              style: GoogleFonts.inter(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

