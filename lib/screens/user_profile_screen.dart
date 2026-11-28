import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../models/project_model.dart';
import '../services/follow_service.dart';
import '../services/people_interaction_service.dart';
import '../services/project_service.dart';
import '../services/role_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/report_user_sheet.dart';
import '../widgets/social_badge.dart';
import '../widgets/superuser_badge.dart';
import 'chat_screen.dart';
import 'create_project_screen.dart';
import 'followers_following_screen.dart';
import 'project_detail_screen.dart';

class UserProfileScreen extends StatefulWidget {
  const UserProfileScreen({
    super.key,
    required this.uid,
    required this.displayName,
    this.email = '',
    this.photoUrl,
  });

  final String uid;
  final String displayName;
  final String email;
  final String? photoUrl;

  @override
  State<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends State<UserProfileScreen> {
  final FollowService _followService = FollowService();
  final PeopleInteractionService _interactionService =
      PeopleInteractionService();
  final ScrollController _scrollController = ScrollController();

  bool _actionLoading = false;
  bool _waving = false;
  bool _hasWavedRecently = false;
  bool _showAppBarTitle = false;

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? '';
  bool get _isOwnProfile => _currentUid == widget.uid;
  String get _avatarHeroTag =>
      'public-profile-avatar-${widget.uid}-${identityHashCode(this)}';

  @override
  void initState() {
    super.initState();
    _checkWaveState();
    _scrollController.addListener(_handleScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final shouldShow = _scrollController.offset > 64;
    if (shouldShow != _showAppBarTitle && mounted) {
      setState(() => _showAppBarTitle = shouldShow);
    }
  }

  Future<void> _checkWaveState() async {
    if (_isOwnProfile) return;
    try {
      final waved = await _interactionService.hasWavedRecently(widget.uid);
      if (mounted) {
        setState(() => _hasWavedRecently = waved);
      }
    } catch (_) {}
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isError ? cs.error : cs.surfaceContainerHighest,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        content: Text(
          message,
          style: GoogleFonts.inter(
            color: isError ? cs.onError : cs.onSurface,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _handleWave() async {
    if (_isOwnProfile || _waving || _hasWavedRecently) return;
    HapticFeedback.lightImpact();
    setState(() => _waving = true);
    try {
      final success = await _interactionService.sendWave(widget.uid);
      if (mounted && success) {
        setState(() => _hasWavedRecently = true);
        _showSnack('Waved at ${widget.displayName}');
      }
    } catch (e) {
      debugPrint('Error waving: $e');
    } finally {
      if (mounted) setState(() => _waving = false);
    }
  }

  Future<bool?> _showConfirmSheet({
    required String title,
    required String message,
    required String cancelLabel,
    required String confirmLabel,
  }) {
    final cs = Theme.of(context).colorScheme;
    return showModalBottomSheet<bool>(
      context: context,
      backgroundColor: cs.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                title,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.onSurface,
                        side: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.6),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(
                        cancelLabel,
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.error,
                        foregroundColor: cs.onError,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(
                        confirmLabel,
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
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
    );
  }

  Future<void> _handleLinkToggle(LinkStatus status, String displayName) async {
    if (_actionLoading) return;

    if (status == LinkStatus.linked) {
      final confirm = await _showConfirmSheet(
        title: 'Unlink with $displayName?',
        message:
            'Both of you will be unlinked and will not be able to direct message each other until linked again.',
        cancelLabel: 'Cancel',
        confirmLabel: 'Unlink',
      );
      if (confirm != true) return;
    } else if (status == LinkStatus.requested) {
      final confirm = await _showConfirmSheet(
        title: 'Cancel link request?',
        message: 'Withdraw your link request to $displayName?',
        cancelLabel: 'Keep',
        confirmLabel: 'Cancel request',
      );
      if (confirm != true) return;
    }

    setState(() => _actionLoading = true);
    try {
      if (status == LinkStatus.linked) {
        await _followService.unlink(widget.uid);
        _showSnack('Unlinked from $displayName');
      } else if (status == LinkStatus.requested) {
        await _followService.cancelRequest(widget.uid);
        _showSnack('Link request cancelled');
      } else if (status == LinkStatus.hasIncomingRequest) {
        await _followService.acceptIncomingFrom(widget.uid);
        _showSnack('Linked up with $displayName');
      } else {
        await _followService.sendLinkRequest(widget.uid);
        _showSnack('Link request sent to $displayName');
      }
    } catch (_) {
      _showSnack('Action failed', isError: true);
    } finally {
      if (mounted) setState(() => _actionLoading = false);
    }
  }

  Future<void> _openChat() async {
    final canChat = await _followService.canChat(_currentUid, widget.uid);
    if (!mounted) return;
    if (!canChat) {
      _showSnack('You can only message students you are linked with.');
      return;
    }
    Navigator.of(context).push(
      buildForwardRoute(
        ChatScreen(
          otherUserId: widget.uid,
          displayName: widget.displayName,
          email: widget.email,
          photoUrl: widget.photoUrl,
        ),
      ),
    );
  }

  void _navigateToFollows(bool showFollowers, String name) {
    Navigator.of(context).push(
      buildForwardRoute(
        FollowersFollowingScreen(
          uid: widget.uid,
          displayName: name,
          showFollowers: showFollowers,
        ),
      ),
    );
  }

  void _openPhotoViewer(String photoUrl) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            elevation: 0,
            iconTheme: const IconThemeData(color: Colors.white),
          ),
          body: Center(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Hero(
                tag: _avatarHeroTag,
                child: CachedNetworkImage(
                  imageUrl: photoUrl,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _resolveUniversity(Map<String, dynamic> userData) {
    final direct =
        (userData['universityName'] ?? userData['university'] ?? '')
            .toString()
            .trim();
    if (direct.isNotEmpty) return direct;

    final uniId = (userData['selectedUniversityId'] ?? '').toString().trim();
    if (uniId.isNotEmpty) {
      if (uniId.toLowerCase() == U.cachedUniversityId.toLowerCase() &&
          U.cachedUniversityName.isNotEmpty) {
        return U.cachedUniversityName;
      }
      return uniId.toUpperCase();
    }

    final isCurrentUser =
        widget.uid == FirebaseAuth.instance.currentUser?.uid;
    if (isCurrentUser && U.cachedUniversityName.isNotEmpty) {
      return U.cachedUniversityName;
    }
    return '';
  }

  List<_SocialLinkEntry> _resolveSocialLinks(Map<String, dynamic> userData) {
    final entries = <_SocialLinkEntry>[];

    final instagramRaw = (userData['instagramId'] ?? '').toString();
    final instagramClean = _sanitizeInstagramHandle(instagramRaw);
    if (instagramClean.isNotEmpty) {
      entries.add(
        _SocialLinkEntry(
          icon: const RealInstagramIcon(size: 17),
          displayHandle: '@$instagramClean',
          onTap: () => InstagramBadge.launchInstagramProfile(instagramClean),
        ),
      );
    }

    final githubClean = GithubBadge.sanitizeHandle(
      (userData['githubId'] ?? userData['githubUsername'] ?? '').toString(),
    );
    if (githubClean.isNotEmpty) {
      entries.add(
        _SocialLinkEntry(
          icon: const RealGithubIcon(size: 17),
          displayHandle: '@$githubClean',
          onTap: () => GithubBadge.launchGithubProfile(githubClean),
        ),
      );
    }

    final discordClean = DiscordBadge.sanitizeHandle(
      (userData['discordId'] ?? userData['discordUsername'] ?? '').toString(),
    );
    if (discordClean.isNotEmpty) {
      final isUrl = discordClean.startsWith('http://') ||
          discordClean.startsWith('https://') ||
          discordClean.startsWith('discord.gg/') ||
          discordClean.startsWith('discord.com/') ||
          RegExp(r'^\d{17,20}$').hasMatch(discordClean);
      entries.add(
        _SocialLinkEntry(
          icon: const RealDiscordIcon(size: 17),
          displayHandle:
              discordClean.contains('#') || isUrl ? discordClean : '@$discordClean',
          onTap: () => DiscordBadge.launchDiscordProfile(discordClean, context),
        ),
      );
    }

    final letterboxdClean = LetterboxdBadge.sanitizeHandle(
      (userData['letterboxdId'] ?? userData['letterboxdUsername'] ?? '')
          .toString(),
    );
    if (letterboxdClean.isNotEmpty) {
      final isShortUrl = letterboxdClean.toLowerCase().startsWith('boxd.it/');
      entries.add(
        _SocialLinkEntry(
          icon: const RealLetterboxdIcon(size: 17),
          displayHandle: isShortUrl ? letterboxdClean : '@$letterboxdClean',
          onTap: () => LetterboxdBadge.launchLetterboxdProfile(letterboxdClean),
        ),
      );
    }

    return entries;
  }

  static String _sanitizeInstagramHandle(String raw) {
    var clean = raw.trim();
    if (clean.startsWith('@')) clean = clean.substring(1).trim();
    clean = clean.replaceFirst(
      RegExp(r'^https?://(www\.)?instagram\.com/', caseSensitive: false),
      '',
    );
    clean = clean.replaceFirst(
      RegExp(r'^(www\.)?instagram\.com/', caseSensitive: false),
      '',
    );
    return clean.replaceAll('/', '').trim();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('users')
            .doc(widget.uid)
            .snapshots(),
        builder: (context, userSnap) {
          final userData = userSnap.data?.data() ?? {};
          final displayName = UtopiaApp.sanitizeDisplayName(
            (userData['displayName'] ?? widget.displayName).toString(),
          );
          final photoUrl = (userData['photoUrl'] ?? widget.photoUrl)?.toString();
          final bio = (userData['bio'] ?? '').toString().trim();
          final websiteUrl = WebsiteBadge.sanitizeUrl(
            (userData['website'] ?? userData['websiteUrl'] ?? '').toString(),
          );
          final university = _resolveUniversity(userData);
          final branch =
              (userData['branch'] ?? userData['department'] ?? '')
                  .toString()
                  .trim();
          final rollNumber =
              (userData['rollNumber'] ?? userData['rollNo'] ?? '')
                  .toString()
                  .trim();
          final showRollNumber =
              (userData['showRollNumberOnProfile'] as bool?) ?? true;
          final userRole = RoleService.parseRoleFromUserData(userData);
          final wavesCount = (userData['wavesReceivedCount'] as num?)?.toInt() ?? 0;

          // Joined date:
          // - Own profile → always use Firebase Auth metadata (ground truth)
          // - Other users → read from Firestore createdAt Timestamp
          DateTime? joinedDate;
          if (_isOwnProfile) {
            joinedDate = FirebaseAuth.instance.currentUser?.metadata.creationTime;
          } else {
            final createdAtRaw = userData['createdAt'];
            if (createdAtRaw is Timestamp) {
              joinedDate = createdAtRaw.toDate();
            }
          }

          final showRollRow =
              rollNumber.isNotEmpty && (_isOwnProfile || showRollNumber);
          final rollDisplay = _isOwnProfile && !showRollNumber
              ? '$rollNumber (Hidden)'
              : rollNumber;
          final socialLinks = _resolveSocialLinks(userData);

          return CustomScrollView(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(),
            slivers: [
              // ── Minimal Transparent AppBar ──
              SliverAppBar(
                backgroundColor: cs.surfaceContainerLowest,
                elevation: 0,
                scrolledUnderElevation: 0,
                surfaceTintColor: Colors.transparent,
                pinned: true,
                leading: IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_rounded),
                  color: cs.onSurface,
                ),
                title: AnimatedOpacity(
                  opacity: _showAppBarTitle ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                centerTitle: false,
                actions: [
                  if (_isOwnProfile)
                    Padding(
                      padding: const EdgeInsets.only(right: 16),
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainer,
                            borderRadius: M3Shapes.fullRadius,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.visibility_outlined,
                                size: 13,
                                color: cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'Preview',
                                style: GoogleFonts.inter(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    IconButton(
                      onPressed: () => showReportUserSheet(
                        context,
                        reportedUid: widget.uid,
                        reportedName: displayName,
                        reportedEmail:
                            (userData['email'] ?? widget.email).toString(),
                        reportedRollNumber: rollNumber,
                        reportedUniversityId: (userData['selectedUniversityId'] ??
                                userData['universityId'] ??
                                university)
                            .toString(),
                        reportedPhotoUrl: photoUrl,
                      ),
                      tooltip: 'Report user',
                      icon: Icon(
                        Icons.flag_outlined,
                        size: 20,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                      ),
                    ),
                ],
              ),

              SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 10, 24, 56),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // ── 1. Open Editorial Identity Header ──
                          _ProfileIdentityHeader(
                            displayName: displayName,
                            userRole: userRole,
                            branch: branch,
                            university: university,
                            photoUrl: photoUrl,
                            heroTag: _avatarHeroTag,
                            onAvatarTap: photoUrl != null && photoUrl.isNotEmpty
                                ? () => _openPhotoViewer(photoUrl)
                                : null,
                          ),

                          // ── 2. Bio ──
                          if (bio.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text(
                              bio,
                              style: GoogleFonts.inter(
                                color: cs.onSurface.withValues(alpha: 0.88),
                                fontSize: 15,
                                fontWeight: FontWeight.w400,
                                height: 1.5,
                              ),
                            ),
                          ],

                          // ── 2.5 Personal Website (right under bio) ──
                          if (websiteUrl.isNotEmpty) ...[
                            SizedBox(height: bio.isNotEmpty ? 8 : 14),
                            WebsiteInlineLink(url: websiteUrl),
                          ],

                          // ── 3. Quiet Stats & Campus Metadata ──
                          const SizedBox(height: 16),
                          StreamBuilder<int>(
                            stream: _followService.linksCountStream(widget.uid),
                            builder: (context, linksSnap) {
                              final linksCount = linksSnap.data ?? 0;
                              return _ProfileMetaLines(
                                linksCount: linksCount,
                                wavesCount: wavesCount,
                                onLinksTap: () =>
                                    _navigateToFollows(true, displayName),
                                rollNumber: showRollRow ? rollDisplay : '',
                                joinedDate: joinedDate,
                              );
                            },
                          ),

                          // ── 4. Action Pills ──
                          if (!_isOwnProfile) ...[
                            const SizedBox(height: 20),
                            StreamBuilder<LinkStatus>(
                              stream: _followService.linkStatusStream(
                                _currentUid,
                                widget.uid,
                              ),
                              builder: (context, statusSnap) {
                                final status =
                                    statusSnap.data ?? LinkStatus.notLinked;
                                return StreamBuilder<bool>(
                                  stream: _followService.canChatStream(
                                    _currentUid,
                                    widget.uid,
                                  ),
                                  builder: (context, chatSnap) {
                                    final canChat = chatSnap.data ?? false;
                                    return Row(
                                      children: [
                                        Expanded(
                                          child: _LinkActionButton(
                                            status: status,
                                            loading: _actionLoading,
                                            onPressed: () => _handleLinkToggle(
                                              status,
                                              displayName,
                                            ),
                                          ),
                                        ),
                                        if (canChat) ...[
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: _MessageActionButton(
                                              onPressed: _openChat,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(width: 8),
                                        _WaveActionButton(
                                          hasWaved: _hasWavedRecently,
                                          loading: _waving,
                                          onWave: _handleWave,
                                        ),
                                      ],
                                    );
                                  },
                                );
                              },
                            ),
                          ],

                          // ── 5. Quiet Social Handles (no boxes/borders) ──
                          if (socialLinks.isNotEmpty) ...[
                            const SizedBox(height: 26),
                            Divider(
                              height: 1,
                              thickness: 0.6,
                              color: cs.outlineVariant.withValues(alpha: 0.35),
                            ),
                            const SizedBox(height: 20),
                            _ProfileSocialLinks(entries: socialLinks),
                          ],

                          // ── 6. Open Projects Section ──
                          _UserProjectsProfileSection(
                            userId: widget.uid,
                            isOwnProfile: _isOwnProfile,
                            showTopDivider: socialLinks.isEmpty,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ─── Profile Header & Metadata Widgets ───────────────────────────────────────

class _ProfileIdentityHeader extends StatelessWidget {
  const _ProfileIdentityHeader({
    required this.displayName,
    required this.userRole,
    required this.branch,
    required this.university,
    required this.photoUrl,
    required this.heroTag,
    required this.onAvatarTap,
  });

  final String displayName;
  final AppUserRole userRole;
  final String branch;
  final String university;
  final String? photoUrl;
  final String heroTag;
  final VoidCallback? onAvatarTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasPhoto = photoUrl != null && photoUrl!.isNotEmpty;
    final subtitleParts = <String>[
      if (branch.isNotEmpty) branch,
      if (university.isNotEmpty) university,
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        displayName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.7,
                          height: 1.15,
                        ),
                      ),
                    ),
                    if (userRole != AppUserRole.user) ...[
                      const SizedBox(width: 6),
                      RoleBadge(role: userRole, size: 18),
                    ],
                  ],
                ),
                if (subtitleParts.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    subtitleParts.join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      color: cs.onSurfaceVariant,
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      height: 1.38,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 18),
        GestureDetector(
          onTap: onAvatarTap,
          child: Hero(
            tag: heroTag,
            child: CircleAvatar(
              radius: 36,
              backgroundColor: cs.primaryContainer,
              backgroundImage:
                  hasPhoto ? CachedNetworkImageProvider(photoUrl!) : null,
              child: !hasPhoto
                  ? Text(
                      displayName.trim().isEmpty
                          ? 'U'
                          : displayName.trim()[0].toUpperCase(),
                      style: GoogleFonts.inter(
                        color: cs.onPrimaryContainer,
                        fontSize: 25,
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _ProfileMetaLines extends StatelessWidget {
  const _ProfileMetaLines({
    required this.linksCount,
    required this.wavesCount,
    required this.onLinksTap,
    required this.rollNumber,
    required this.joinedDate,
  });

  final int linksCount;
  final int wavesCount;
  final VoidCallback onLinksTap;
  final String rollNumber;
  final DateTime? joinedDate;

  String _formatCount(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
    return '$n';
  }

  String _formatJoined(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return 'Joined ${months[dt.month - 1]} ${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final muted = cs.onSurfaceVariant;
    final dotColor = cs.onSurfaceVariant.withValues(alpha: 0.45);
    final secondaryMeta = <String>[
      if (rollNumber.isNotEmpty) rollNumber,
      if (joinedDate != null) _formatJoined(joinedDate!),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            InkWell(
              onTap: onLinksTap,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: _InlineStatText(
                  count: _formatCount(linksCount),
                  label: linksCount == 1 ? 'link' : 'links',
                ),
              ),
            ),
            Text(
              '·',
              style: GoogleFonts.inter(
                color: dotColor,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: _InlineStatText(
                count: _formatCount(wavesCount),
                label: wavesCount == 1 ? 'wave' : 'waves',
              ),
            ),
          ],
        ),
        if (secondaryMeta.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            secondaryMeta.join(' · '),
            style: GoogleFonts.inter(
              color: muted.withValues(alpha: 0.72),
              fontSize: 12.5,
              fontWeight: FontWeight.w400,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

class _InlineStatText extends StatelessWidget {
  const _InlineStatText({required this.count, required this.label});

  final String count;
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: count,
            style: GoogleFonts.inter(
              color: cs.onSurface,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          TextSpan(
            text: ' $label',
            style: GoogleFonts.inter(
              color: cs.onSurfaceVariant,
              fontSize: 13.5,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Plain Social Links ──────────────────────────────────────────────────────

class _SocialLinkEntry {
  const _SocialLinkEntry({
    required this.icon,
    required this.displayHandle,
    required this.onTap,
  });

  final Widget icon;
  final String displayHandle;
  final VoidCallback onTap;
}

class _ProfileSocialLinks extends StatelessWidget {
  const _ProfileSocialLinks({required this.entries});

  final List<_SocialLinkEntry> entries;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Wrap(
      spacing: 16,
      runSpacing: 10,
      children: [
        for (final entry in entries)
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: entry.onTap,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 4,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    entry.icon,
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        entry.displayHandle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          letterSpacing: -0.1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ─── Action Buttons ──────────────────────────────────────────────────────────

class _LinkActionButton extends StatelessWidget {
  const _LinkActionButton({
    required this.status,
    required this.loading,
    required this.onPressed,
  });

  final LinkStatus status;
  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final String label;
    final IconData icon;
    final bool isPrimaryFilled;

    switch (status) {
      case LinkStatus.notLinked:
        label = 'Link Up';
        icon = Icons.link_rounded;
        isPrimaryFilled = true;
        break;
      case LinkStatus.requested:
        label = 'Requested';
        icon = Icons.schedule_rounded;
        isPrimaryFilled = false;
        break;
      case LinkStatus.hasIncomingRequest:
        label = 'Accept Link';
        icon = Icons.check_rounded;
        isPrimaryFilled = true;
        break;
      case LinkStatus.linked:
        label = 'Linked';
        icon = Icons.check_rounded;
        isPrimaryFilled = false;
        break;
    }

    final Color fg = isPrimaryFilled
        ? cs.onPrimary
        : (status == LinkStatus.requested ? cs.onSurfaceVariant : cs.onSurface);

    if (loading) {
      return Container(
        height: 40,
        decoration: BoxDecoration(
          borderRadius: M3Shapes.fullRadius,
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: 0.5),
            width: 0.9,
          ),
        ),
        child: Center(
          child: SizedBox(
            width: 15,
            height: 15,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: cs.primary,
            ),
          ),
        ),
      );
    }

    return M3Pressable(
      onTap: onPressed,
      scaleFactor: 0.97,
      borderRadius: M3Shapes.fullRadius,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: isPrimaryFilled ? cs.primary : Colors.transparent,
          borderRadius: M3Shapes.fullRadius,
          border: isPrimaryFilled
              ? null
              : Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.65),
                  width: 0.9,
                ),
        ),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    color: fg,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageActionButton extends StatelessWidget {
  const _MessageActionButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return M3Pressable(
      onTap: onPressed,
      scaleFactor: 0.97,
      borderRadius: M3Shapes.fullRadius,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: M3Shapes.fullRadius,
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: 0.65),
            width: 0.9,
          ),
        ),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.chat_bubble_outline_rounded,
                size: 14,
                color: cs.onSurface,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Message',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WaveActionButton extends StatelessWidget {
  const _WaveActionButton({
    required this.hasWaved,
    required this.loading,
    required this.onWave,
  });

  final bool hasWaved;
  final bool loading;
  final VoidCallback onWave;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = hasWaved ? cs.onPrimaryContainer : cs.onSurface;

    return M3Pressable(
      onTap: hasWaved ? null : onWave,
      scaleFactor: 0.96,
      borderRadius: M3Shapes.fullRadius,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: hasWaved ? cs.primaryContainer : Colors.transparent,
          borderRadius: M3Shapes.fullRadius,
          border: hasWaved
              ? null
              : Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.65),
                  width: 0.9,
                ),
        ),
        child: Center(
          child: loading
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: cs.primary,
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      hasWaved
                          ? Icons.waving_hand_rounded
                          : Icons.waving_hand_outlined,
                      size: 15,
                      color: fg,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      hasWaved ? 'Waved' : 'Wave',
                      style: GoogleFonts.inter(
                        color: fg,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

// ─── Open Projects Showcase Section ──────────────────────────────────────────

class _UserProjectsProfileSection extends StatelessWidget {
  const _UserProjectsProfileSection({
    required this.userId,
    required this.isOwnProfile,
    required this.showTopDivider,
  });

  final String userId;
  final bool isOwnProfile;
  final bool showTopDivider;

  @override
  Widget build(BuildContext context) {
    if (userId.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;

    return StreamBuilder<List<ProjectModel>>(
      stream: ProjectService().getUserProjectsStream(userId),
      builder: (context, snapshot) {
        final projects = snapshot.data ?? [];

        if (projects.isEmpty && !isOwnProfile) {
          return const SizedBox.shrink();
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 24),
            if (showTopDivider) ...[
              Divider(
                height: 1,
                thickness: 0.6,
                color: cs.outlineVariant.withValues(alpha: 0.35),
              ),
              const SizedBox(height: 22),
            ],
            Row(
              children: [
                Text(
                  'Projects',
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.1,
                  ),
                ),
                if (projects.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    '${projects.length}',
                    style: GoogleFonts.inter(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
                const Spacer(),
                if (isOwnProfile)
                  InkWell(
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const CreateProjectScreen(),
                        ),
                      );
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_rounded, size: 15, color: cs.primary),
                          const SizedBox(width: 3),
                          Text(
                            'Add',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: cs.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (projects.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'No projects showcased yet.',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                ),
              )
            else
              Column(
                children: [
                  for (int i = 0; i < projects.length; i++) ...[
                    _ProjectRow(
                      project: projects[i],
                      profileUserId: userId,
                    ),
                    if (i < projects.length - 1)
                      Divider(
                        height: 1,
                        thickness: 0.6,
                        color: cs.outlineVariant.withValues(alpha: 0.22),
                      ),
                  ],
                ],
              ),
          ],
        );
      },
    );
  }
}

class _ProjectRow extends StatelessWidget {
  const _ProjectRow({
    required this.project,
    required this.profileUserId,
  });

  final ProjectModel project;
  final String profileUserId;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isOwner = project.ownerId == profileUserId;
    final role = isOwner
        ? 'Owner'
        : (project.contributors
                .firstWhere(
                  (c) => c.userId == profileUserId,
                  orElse: () => ProjectContributor(
                    userId: profileUserId,
                    name: '',
                    role: 'Contributor',
                  ),
                )
                .role ??
            'Contributor');

    final metaParts = <String>[
      project.category.label,
      role,
      if (project.likesCount > 0)
        '${project.likesCount} ${project.likesCount == 1 ? 'like' : 'likes'}',
    ];

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ProjectDetailScreen(
                projectId: project.id,
                initialProject: project,
              ),
            ),
          );
        },
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 50,
                  height: 50,
                  color: cs.surfaceContainer,
                  child: project.coverImage.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: project.coverImage,
                          fit: BoxFit.cover,
                          placeholder: (context, url) => Center(
                            child: SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.5,
                                color: cs.primary,
                              ),
                            ),
                          ),
                          errorWidget: (context, url, error) => Icon(
                            Icons.code_rounded,
                            color: cs.onSurfaceVariant,
                            size: 20,
                          ),
                        )
                      : Icon(
                          Icons.layers_outlined,
                          color: cs.onSurfaceVariant,
                          size: 20,
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      project.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (project.tagline.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        project.tagline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 3),
                    Text(
                      metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: cs.onSurfaceVariant.withValues(alpha: 0.45),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
