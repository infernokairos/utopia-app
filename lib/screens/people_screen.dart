import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../services/appearance_prefs.dart';
import '../services/follow_service.dart';
import '../services/people_interaction_service.dart';
import '../services/role_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/do_you_know_box.dart';
import '../widgets/instagram_badge.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/report_user_sheet.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';
import '../widgets/utopia_wave_button.dart';
import '../widgets/wave_count_badge.dart';
import 'chat_screen.dart';
import 'user_profile_screen.dart';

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

class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key});

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final PeopleInteractionService _interactionService =
      PeopleInteractionService();
  final FollowService _followService = FollowService();

  String _selectedFilter = 'All'; // 'All', 'Verified', 'My Branch', or Branch
  String _selectedBranch = 'All';

  bool get _isSpecificBranchSelected =>
      _selectedFilter != 'All' &&
      _selectedFilter != 'Verified' &&
      _selectedFilter != 'My Branch';
  bool _hasAutoPromptedBranch = false;
  bool _isSearchFocused = false;
  bool _showScrollToTop = false;

  // Per-session seed so inactive/tie-broken users aren't sorted alphabetically
  late final int _exploreShuffleSeed = math.Random().nextInt(1 << 30);

  // Streams
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _usersStream;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _outgoingFollowsSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _incomingFollowsSub;

  // Link state indexed by peer UID (zero per-card Firestore listeners)
  Map<String, String> _outgoingStatusByUid = {};
  Map<String, String> _incomingStatusByUid = {};

  // Per-card inline loading tracking
  final Set<String> _loadingFollowUids = {};

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    _usersStream = FirebaseFirestore.instance
        .collection('users')
        .orderBy('displayName')
        .snapshots();

    _startFollowStreams();

    _scrollController.addListener(() {
      final shouldShow =
          _scrollController.hasClients && _scrollController.offset > 350;
      if (shouldShow != _showScrollToTop && mounted) {
        setState(() => _showScrollToTop = shouldShow);
      }
    });

    _searchFocusNode.addListener(() {
      if (mounted) {
        setState(() => _isSearchFocused = _searchFocusNode.hasFocus);
      }
    });

    _searchController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _outgoingFollowsSub?.cancel();
    _incomingFollowsSub?.cancel();
    _scrollController.dispose();
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _startFollowStreams() {
    final uid = _currentUid;
    if (uid.isEmpty) return;

    _outgoingFollowsSub?.cancel();
    _incomingFollowsSub?.cancel();

    _outgoingFollowsSub = FirebaseFirestore.instance
        .collection('follows')
        .where('followerId', isEqualTo: uid)
        .snapshots()
        .listen(
      (snap) {
        final next = <String, String>{};
        for (final doc in snap.docs) {
          final data = doc.data();
          final targetId = (data['followingId'] ?? '').toString();
          final status = (data['status'] ?? '').toString();
          if (targetId.isEmpty || targetId == uid) continue;
          if (status == 'accepted' || next[targetId] != 'accepted') {
            next[targetId] = status;
          }
        }
        if (mounted) setState(() => _outgoingStatusByUid = next);
      },
      onError: (_) {},
    );

    _incomingFollowsSub = FirebaseFirestore.instance
        .collection('follows')
        .where('followingId', isEqualTo: uid)
        .snapshots()
        .listen(
      (snap) {
        final next = <String, String>{};
        for (final doc in snap.docs) {
          final data = doc.data();
          final followerId = (data['followerId'] ?? '').toString();
          final status = (data['status'] ?? '').toString();
          if (followerId.isEmpty || followerId == uid) continue;
          if (status == 'accepted' || next[followerId] != 'accepted') {
            next[followerId] = status;
          }
        }
        if (mounted) {
          setState(() => _incomingStatusByUid = next);
        }
      },
      onError: (_) {},
    );
  }

  // ── Pure Helpers ──────────────────────────────────────────────────────────

  LinkStatus _linkStatusFor(String targetUid) {
    if (targetUid.isEmpty || targetUid == _currentUid) {
      return LinkStatus.notLinked;
    }
    if (_outgoingStatusByUid[targetUid] == 'accepted' ||
        _incomingStatusByUid[targetUid] == 'accepted') {
      return LinkStatus.linked;
    }
    if (_outgoingStatusByUid[targetUid] == 'pending') {
      return LinkStatus.requested;
    }
    if (_incomingStatusByUid[targetUid] == 'pending') {
      return LinkStatus.hasIncomingRequest;
    }
    return LinkStatus.notLinked;
  }

  static bool _isUserOnline(Map<String, dynamic> user) {
    final lastSeen = user['lastSeen'];
    return lastSeen is Timestamp &&
        DateTime.now().difference(lastSeen.toDate()) <=
            const Duration(minutes: 5);
  }

  static int _lastSeenMillis(Map<String, dynamic> user) {
    final raw = user['lastSeen'];
    if (raw is Timestamp) return raw.millisecondsSinceEpoch;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) {
      return DateTime.tryParse(raw)?.millisecondsSinceEpoch ?? 0;
    }
    return 0;
  }

  int _sessionOrderScore(String uid) {
    var hash = _exploreShuffleSeed;
    for (var i = 0; i < uid.length; i++) {
      hash = 0x1fffffff & (hash * 31 + uid.codeUnitAt(i));
    }
    return hash;
  }

  // ── Navigation & Actions ──────────────────────────────────────────────────

  void _scrollToTop() {
    HapticFeedback.lightImpact();
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _openProfile(Map<String, dynamic> user) {
    _searchFocusNode.unfocus();
    final uid = user['uid'].toString();
    final cleanName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Student').toString(),
    );
    Navigator.of(context).push(
      buildForwardRoute(
        UserProfileScreen(
          uid: uid,
          displayName: cleanName,
          email: (user['email'] ?? '').toString(),
          photoUrl: user['photoUrl']?.toString(),
        ),
      ),
    );
  }

  void _openChat(Map<String, dynamic> user) {
    _searchFocusNode.unfocus();
    HapticFeedback.selectionClick();
    final uid = user['uid'].toString();
    final displayName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Friend').toString(),
    );
    Navigator.of(context).push(
      buildForwardRoute(
        ChatScreen(
          otherUserId: uid,
          displayName: displayName,
          email: (user['email'] ?? '').toString(),
          photoUrl: user['photoUrl']?.toString(),
        ),
      ),
    );
  }

  Future<void> _handleFollowAction(
    Map<String, dynamic> user,
    LinkStatus status,
  ) async {
    final targetUid = user['uid'].toString();
    if (targetUid.isEmpty || _loadingFollowUids.contains(targetUid)) return;
    final name = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Student').toString(),
    );

    if (status == LinkStatus.linked) {
      final confirm = await _showUnlinkSheet(name);
      if (confirm != true) return;
    }

    setState(() => _loadingFollowUids.add(targetUid));
    try {
      if (status == LinkStatus.linked) {
        await _followService.unlink(targetUid);
      } else if (status == LinkStatus.requested) {
        await _followService.cancelRequest(targetUid);
      } else if (status == LinkStatus.hasIncomingRequest) {
        await _followService.acceptIncomingFrom(targetUid);
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'You and $name are now friends!',
            tone: UtopiaSnackBarTone.success,
          );
        }
      } else {
        await _followService.sendLinkRequest(targetUid);
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Friend request sent to $name',
            tone: UtopiaSnackBarTone.info,
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() => _loadingFollowUids.remove(targetUid));
      }
    }
  }

  Future<bool?> _showUnlinkSheet(String name) {
    final cs = Theme.of(context).colorScheme;
    return showModalBottomSheet<bool>(
      context: context,
      backgroundColor: cs.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Unfriend $name?',
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'You will no longer be friends and won\'t be able to direct message each other until you become friends again.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.onSurface,
                        side: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.6),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(
                        'Cancel',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.error,
                        foregroundColor: cs.onError,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(
                        'Unfriend',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w700),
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

  void _openSetMyBranchModal([Map<String, int> branchCounts = const {}]) {
    _searchFocusNode.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _SetUserBranchSheet(
        currentUid: _currentUid,
        branchCounts: branchCounts,
        onBranchSaved: (branch) {
          if (mounted) {
            setState(() {
              _selectedBranch = branch;
              _selectedFilter = 'My Branch';
            });
            showUtopiaSnackBar(
              context,
              message: 'Branch set to $branch',
              tone: UtopiaSnackBarTone.success,
            );
          }
        },
      ),
    );
  }

  void _openQuickPeekSheet(Map<String, dynamic> user) {
    _searchFocusNode.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _QuickPeekProfileSheet(
        user: user,
        currentUid: _currentUid,
        interactionService: _interactionService,
        followService: _followService,
      ),
    );
  }

  void _openBranchPickerModal(Map<String, int> branchCounts, int totalCount) {
    _searchFocusNode.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _BranchPickerSheet(
        selectedBranch: _selectedBranch,
        branchCounts: branchCounts,
        totalCount: totalCount,
        onSelectBranch: (branch) {
          setState(() {
            _selectedBranch = branch;
            _selectedFilter = branch;
          });
        },
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isDesktop = screenWidth >= kDesktopBreakpoint;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        bottom: false,
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _usersStream,
          builder: (context, userSnap) {
            final rawDocs = userSnap.data?.docs ?? [];
            final totalCount = rawDocs.length;
            final query = _searchController.text.trim().toLowerCase();

            final allUsers =
                rawDocs.map((d) => {...d.data(), 'uid': d.id}).toList();
            final currentUserDoc = allUsers.firstWhere(
              (u) => u['uid'] == _currentUid,
              orElse: () => const {},
            );
            final myBranch =
                (currentUserDoc['branch'] ?? '').toString().trim();
            final hasSelectedBranch = myBranch.isNotEmpty;

            final branchCounts = <String, int>{};
            int verifiedCount = 0;
            for (final u in allUsers) {
              if (RoleService.parseRoleFromUserData(u) != AppUserRole.user) {
                verifiedCount++;
              }
              final b = (u['branch'] ?? '').toString().trim();
              if (b.isNotEmpty) {
                branchCounts[b] = (branchCounts[b] ?? 0) + 1;
              }
            }

            if (!hasSelectedBranch &&
                !_hasAutoPromptedBranch &&
                _currentUid.isNotEmpty &&
                rawDocs.isNotEmpty) {
              _hasAutoPromptedBranch = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _openSetMyBranchModal();
              });
            }

            final filteredPeople = allUsers.where((u) {
              final branch = (u['branch'] ?? '').toString().trim();
              final bio = (u['bio'] ?? '').toString().toLowerCase();

              if (_selectedFilter == 'Verified') {
                if (RoleService.parseRoleFromUserData(u) == AppUserRole.user) {
                  return false;
                }
              } else if (_selectedFilter == 'My Branch') {
                if (myBranch.isEmpty ||
                    branch.toLowerCase() != myBranch.toLowerCase()) {
                  return false;
                }
              } else if (_selectedFilter != 'All') {
                if (branch != _selectedFilter) return false;
              }

              if (query.isEmpty) return true;
              final name = (u['displayName'] ?? '').toString().toLowerCase();
              final email = (u['email'] ?? '').toString().toLowerCase();
              final b = branch.toLowerCase();
              final insta = (u['instagramId'] ?? '').toString().toLowerCase();
              final gh = (u['githubId'] ?? u['githubUsername'] ?? '')
                  .toString()
                  .toLowerCase();
              final dc = (u['discordId'] ?? u['discordUsername'] ?? '')
                  .toString()
                  .toLowerCase();
              final lb = (u['letterboxdId'] ?? u['letterboxdUsername'] ?? '')
                  .toString()
                  .toLowerCase();
              final web = (u['website'] ?? u['websiteUrl'] ?? '')
                  .toString()
                  .toLowerCase();

              return name.contains(query) ||
                  email.contains(query) ||
                  b.contains(query) ||
                  insta.contains(query) ||
                  gh.contains(query) ||
                  dc.contains(query) ||
                  lb.contains(query) ||
                  web.contains(query) ||
                  bio.contains(query);
            }).toList()
              ..sort((a, b) {
                if (_selectedFilter == 'Verified') {
                  final levelA = RoleService.roleLevel(
                    RoleService.parseRoleFromUserData(a),
                  );
                  final levelB = RoleService.roleLevel(
                    RoleService.parseRoleFromUserData(b),
                  );
                  final levelCmp = levelA.compareTo(levelB);
                  if (levelCmp != 0) return levelCmp;
                }
                final seenA = _lastSeenMillis(a);
                final seenB = _lastSeenMillis(b);
                final seenCmp = seenB.compareTo(seenA);
                if (seenCmp != 0) return seenCmp;

                return _sessionOrderScore(a['uid'].toString())
                    .compareTo(_sessionOrderScore(b['uid'].toString()));
              });

            final subtitleText = totalCount > 0
                ? '$totalCount members'
                : 'Campus directory';

            Widget desktopWrap(Widget sliver) {
              if (!isDesktop) return sliver;
              return SliverLayoutBuilder(
                builder: (context, constraints) {
                  final side = math.max(
                    28.0,
                    (constraints.crossAxisExtent - 1160.0) / 2.0,
                  );
                  return SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    sliver: sliver,
                  );
                },
              );
            }

            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => _searchFocusNode.unfocus(),
              child: CustomScrollView(
                controller: _scrollController,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  // ── 1. Interceptor Header ──────────────────────────────────
                  desktopWrap(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          isDesktop ? 0 : 22,
                          22,
                          isDesktop ? 0 : 22,
                          10,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text.rich(
                              TextSpan(
                                text: 'people',
                                style: AppearancePrefs.displayStyle(
                                  color: cs.onSurface,
                                  fontSize: 32,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -1.2,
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
                            const SizedBox(height: 2),
                            Text(
                              subtitleText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                color: cs.onSurfaceVariant,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // ── 2. Unified Pill Search Bar ─────────────────────────────
                  desktopWrap(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          isDesktop ? 0 : 20,
                          4,
                          isDesktop ? 0 : 20,
                          12,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: _isSearchFocused
                                      ? cs.surfaceContainerHighest
                                      : cs.surfaceContainerHigh,
                                  borderRadius: M3Shapes.fullRadius,
                                  border: Border.all(
                                    color: _isSearchFocused
                                        ? cs.primary
                                        : Colors.transparent,
                                    width: 1.4,
                                  ),
                                ),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.search_rounded,
                                      color: _isSearchFocused
                                          ? cs.primary
                                          : cs.onSurfaceVariant,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: TextField(
                                        controller: _searchController,
                                        focusNode: _searchFocusNode,
                                        textInputAction: TextInputAction.search,
                                        onSubmitted: (_) =>
                                            _searchFocusNode.unfocus(),
                                        cursorColor: cs.primary,
                                        style: GoogleFonts.inter(
                                          color: cs.onSurface,
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w500,
                                        ),
                                        decoration: InputDecoration(
                                          hintText:
                                              'Search people, branch, bio...',
                                          hintStyle: GoogleFonts.inter(
                                            color: cs.onSurfaceVariant
                                                .withValues(alpha: 0.7),
                                            fontSize: 14,
                                            fontWeight: FontWeight.w400,
                                          ),
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                          isDense: true,
                                          filled: false,
                                          contentPadding: EdgeInsets.zero,
                                        ),
                                      ),
                                    ),
                                    if (_searchController.text.isNotEmpty)
                                      GestureDetector(
                                        onTap: () {
                                          HapticFeedback.lightImpact();
                                          _searchController.clear();
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.all(4),
                                          decoration: BoxDecoration(
                                            color: cs.surfaceContainerLowest,
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            Icons.close_rounded,
                                            color: cs.onSurfaceVariant,
                                            size: 15,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            if (_isSearchFocused ||
                                _searchController.text.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  _searchFocusNode.unfocus();
                                  if (_searchController.text.isNotEmpty) {
                                    _searchController.clear();
                                  }
                                },
                                style: TextButton.styleFrom(
                                  foregroundColor: cs.primary,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text(
                                  'Cancel',
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),

                  // ── 3. Filter Chips ────────────────────────────────────────
                  desktopWrap(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(0, 0, 0, 12),
                        child: SizedBox(
                          height: 36,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            padding: EdgeInsets.symmetric(
                              horizontal: isDesktop ? 0 : 20,
                            ),
                            children: [
                              _buildExploreFilterPill(
                                id: 'All',
                                label: 'All',
                                count: totalCount,
                              ),
                              const SizedBox(width: 8),
                              if (hasSelectedBranch) ...[
                                _buildExploreFilterPill(
                                  id: 'My Branch',
                                  label: myBranch,
                                  icon: Icons.school_rounded,
                                  count: branchCounts[myBranch],
                                ),
                                const SizedBox(width: 8),
                              ],
                              Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () => _openBranchPickerModal(
                                    branchCounts,
                                    totalCount,
                                  ),
                                  borderRadius: M3Shapes.fullRadius,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    curve: Curves.easeOutCubic,
                                    alignment: Alignment.center,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _isSpecificBranchSelected
                                          ? cs.primaryContainer
                                          : cs.surfaceContainer,
                                      borderRadius: M3Shapes.fullRadius,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.tune_rounded,
                                          size: 14,
                                          color: _isSpecificBranchSelected
                                              ? cs.onPrimaryContainer
                                              : cs.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          !_isSpecificBranchSelected ||
                                                  _selectedBranch == 'All'
                                              ? 'Branches'
                                              : _selectedBranch,
                                          style: GoogleFonts.inter(
                                            color: _isSpecificBranchSelected
                                                ? cs.onPrimaryContainer
                                                : cs.onSurfaceVariant,
                                            fontSize: 12.5,
                                            fontWeight:
                                                _isSpecificBranchSelected
                                                    ? FontWeight.w600
                                                    : FontWeight.w500,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        Icon(
                                          Icons.keyboard_arrow_down_rounded,
                                          size: 16,
                                          color: _isSpecificBranchSelected
                                              ? cs.onPrimaryContainer
                                              : cs.onSurfaceVariant,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _buildExploreFilterPill(
                                id: 'Verified',
                                label: 'Verified',
                                icon: Icons.verified_rounded,
                                count: verifiedCount,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // ── 4. Discovery Tips ──────────────────────────────────────
                  desktopWrap(
                    SliverToBoxAdapter(
                      child: DoYouKnowBox(
                        sectionId: 'people',
                        margin: EdgeInsets.fromLTRB(
                          isDesktop ? 0 : 20,
                          0,
                          isDesktop ? 0 : 20,
                          12,
                        ),
                        tips: [
                          const DoYouKnowTip(
                            title: 'Long-press to Quick Peek',
                            description:
                                'Hold any person to view socials, bio, and send a howdy.',
                          ),
                          DoYouKnowTip(
                            title: 'Filter by your branch',
                            description:
                                'Find classmates from your department in one tap.',
                            actionLabel: 'Branches',
                            onAction: () => _openBranchPickerModal(
                              branchCounts,
                              totalCount,
                            ),
                          ),
                          const DoYouKnowTip(
                            title: 'Tap a person to view profile',
                            description:
                                'See their full campus profile, socials, and classes.',
                          ),
                        ],
                      ),
                    ),
                  ),

                  // ── 5. Campus Directory List ───────────────────────────────
                  if (userSnap.connectionState == ConnectionState.waiting &&
                      allUsers.isEmpty)
                    desktopWrap(
                      const SliverToBoxAdapter(child: _PeopleSkeleton()),
                    )
                  else if (userSnap.hasError)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: _EmptyState(
                        icon: Icons.error_outline_rounded,
                        title: 'Could not load directory',
                        subtitle:
                            'Please check your connection and try again.',
                      ),
                    )
                  else if (filteredPeople.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _EmptyState(
                        icon: Icons.person_search_rounded,
                        title: 'No members found',
                        subtitle: query.isNotEmpty
                            ? 'Try searching with another name, branch, or skill.'
                            : (_selectedFilter == 'Verified'
                                ? 'No verified members found.'
                                : 'Try changing your branch filter.'),
                      )
                          .animate()
                          .fadeIn(duration: 250.ms)
                          .scaleXY(
                            begin: 0.94,
                            end: 1.0,
                            curve: Curves.easeOutBack,
                          ),
                    )
                  else
                    desktopWrap(
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          0,
                          2,
                          0,
                          MediaQuery.paddingOf(context).bottom + 32,
                        ),
                        sliver: SliverList.separated(
                          key: ValueKey(
                            'explore-list-$_selectedFilter-${query.isNotEmpty}',
                          ),
                          itemCount: filteredPeople.length,
                          separatorBuilder: (_, _) => Divider(
                            color: cs.outlineVariant.withValues(alpha: 0.16),
                            height: 1,
                            thickness: 0.5,
                            indent: (isDesktop ? 8 : 20) + 64,
                            endIndent: isDesktop ? 8 : 20,
                          ),
                          itemBuilder: (context, index) {
                            final user = filteredPeople[index];
                            final uid = user['uid'].toString();
                            final status = _linkStatusFor(uid);
                            final isLinked = status == LinkStatus.linked;

                            return _ExplorePersonRow(
                              key: ValueKey('explore-row-$uid'),
                              user: user,
                              currentUid: _currentUid,
                              linkStatus: status,
                              isOnline: _isUserOnline(user),
                              actionLoading: _loadingFollowUids.contains(uid),
                              horizontalPadding: isDesktop ? 8 : 20,
                              onTap: () => _openProfile(user),
                              onLongPress: () => _openQuickPeekSheet(user),
                              onPrimaryAction: isLinked
                                  ? () => _openChat(user)
                                  : () => _handleFollowAction(user, status),
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
      floatingActionButton: AnimatedSlide(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        offset: _showScrollToTop ? Offset.zero : const Offset(0, 1.5),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          opacity: _showScrollToTop ? 1.0 : 0.0,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _showScrollToTop ? _scrollToTop : null,
                customBorder: const CircleBorder(),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Icon(
                      Icons.arrow_upward_rounded,
                      color: cs.onPrimaryContainer,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }

  Widget _buildExploreFilterPill({
    required String id,
    required String label,
    int? count,
    IconData? icon,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isSelected = _selectedFilter == id;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          _searchFocusNode.unfocus();
          setState(() {
            _selectedFilter = id;
            if (id == 'All' || id == 'Verified') _selectedBranch = 'All';
          });
        },
        borderRadius: M3Shapes.fullRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: isSelected ? cs.primaryContainer : cs.surfaceContainer,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (icon != null && !isSelected) ...[
                Icon(icon, size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: GoogleFonts.inter(
                  color: isSelected
                      ? cs.onPrimaryContainer
                      : cs.onSurfaceVariant,
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (count != null && count > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: GoogleFonts.inter(
                    color: isSelected
                        ? cs.onPrimaryContainer.withValues(alpha: 0.75)
                        : cs.onSurfaceVariant.withValues(alpha: 0.6),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// PERSON ROW (Instagram / Follower-tab Style List)
// ────────────────────────────────────────────────────────────────────────────
class _ExplorePersonRow extends StatelessWidget {
  const _ExplorePersonRow({
    super.key,
    required this.user,
    required this.currentUid,
    required this.linkStatus,
    required this.isOnline,
    required this.actionLoading,
    required this.horizontalPadding,
    required this.onTap,
    required this.onLongPress,
    required this.onPrimaryAction,
  });

  final Map<String, dynamic> user;
  final String currentUid;
  final LinkStatus linkStatus;
  final bool isOnline;
  final bool actionLoading;
  final double horizontalPadding;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onPrimaryAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final uid = user['uid'].toString();
    final isMe = uid == currentUid;
    final displayName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Student').toString(),
    );
    final photoUrl = user['photoUrl']?.toString();
    final branch = (user['branch'] ?? '').toString().trim();
    final bio = (user['bio'] ?? '').toString().trim();
    final subtitle = branch.isNotEmpty ? branch : bio;
    final wavesCount = (user['wavesReceivedCount'] as num?)?.toInt() ?? 0;
    final roleBadge = RoleBadge.fromUserData(user, size: 14);

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      splashColor: cs.primary.withValues(alpha: 0.05),
      highlightColor: cs.primary.withValues(alpha: 0.03),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: 11,
        ),
        child: Row(
          children: [
            _AvatarWithOnlineDot(
              displayName: displayName,
              photoUrl: photoUrl,
              radius: 25,
              isOnline: isOnline,
              ringColor: cs.surfaceContainerLowest,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                      if (roleBadge is! SizedBox) ...[
                        const SizedBox(width: 4),
                        roleBadge,
                      ],
                      if (wavesCount > 0) ...[
                        const SizedBox(width: 6),
                        WaveCountBadge(count: wavesCount, compact: true),
                      ],
                    ],
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (isMe)
              Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: M3Shapes.fullRadius,
                ),
                child: Center(
                  child: Text(
                    'You',
                    style: GoogleFonts.inter(
                      color: cs.onSurfaceVariant,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              )
            else
              _ExploreRowActionButton(
                status: linkStatus,
                loading: actionLoading,
                onTap: onPrimaryAction,
              ),
          ],
        ),
      ),
    );
  }
}

class _ExploreRowActionButton extends StatelessWidget {
  const _ExploreRowActionButton({
    required this.status,
    required this.loading,
    required this.onTap,
  });

  final LinkStatus status;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final String label;
    final IconData icon;
    final Color bg;
    final Color fg;

    switch (status) {
      case LinkStatus.notLinked:
        label = 'Friend';
        icon = Icons.person_add_alt_1_rounded;
        bg = cs.primary;
        fg = cs.onPrimary;
        break;
      case LinkStatus.requested:
        label = 'Requested';
        icon = Icons.schedule_rounded;
        bg = cs.surfaceContainerHigh;
        fg = cs.onSurfaceVariant;
        break;
      case LinkStatus.hasIncomingRequest:
        label = 'Accept';
        icon = Icons.check_rounded;
        bg = cs.primary;
        fg = cs.onPrimary;
        break;
      case LinkStatus.linked:
        label = 'Chat';
        icon = Icons.chat_bubble_outline_rounded;
        bg = cs.primaryContainer;
        fg = cs.onPrimaryContainer;
        break;
    }

    return M3Pressable(
      onTap: onTap,
      scaleFactor: 0.96,
      borderRadius: M3Shapes.fullRadius,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: M3Shapes.fullRadius,
        ),
        child: Center(
          child: loading
              ? M3ExpressiveShapeLoader(
                  size: 14,
                  showContainer: false,
                  color: fg,
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 13.5, color: fg),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      maxLines: 1,
                      style: GoogleFonts.inter(
                        color: fg,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// SHARED AVATAR WITH ONLINE INDICATOR
// ────────────────────────────────────────────────────────────────────────────
class _AvatarWithOnlineDot extends StatelessWidget {
  const _AvatarWithOnlineDot({
    required this.displayName,
    required this.photoUrl,
    required this.radius,
    required this.isOnline,
    required this.ringColor,
  });

  final String displayName;
  final String? photoUrl;
  final double radius;
  final bool isOnline;
  final Color ringColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dotSize = radius >= 24 ? 13.0 : 11.0;
    final url = photoUrl;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: radius,
          backgroundColor: cs.primaryContainer,
          backgroundImage: url != null && url.isNotEmpty
              ? CachedNetworkImageProvider(url)
              : null,
          child: (url == null || url.isEmpty)
              ? Text(
                  displayName.isNotEmpty ? displayName[0].toUpperCase() : 'U',
                  style: GoogleFonts.inter(
                    color: cs.onPrimaryContainer,
                    fontSize: radius * 0.74,
                    fontWeight: FontWeight.w700,
                  ),
                )
              : null,
        ),
        if (isOnline)
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: dotSize,
              height: dotSize,
              decoration: BoxDecoration(
                color: const Color(0xFF22C55E),
                shape: BoxShape.circle,
                border: Border.all(
                  color: ringColor,
                  width: 2.2,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// QUICK PEEK PROFILE SHEET
// ────────────────────────────────────────────────────────────────────────────
class _QuickPeekProfileSheet extends StatefulWidget {
  const _QuickPeekProfileSheet({
    required this.user,
    required this.currentUid,
    required this.interactionService,
    required this.followService,
  });

  final Map<String, dynamic> user;
  final String currentUid;
  final PeopleInteractionService interactionService;
  final FollowService followService;

  @override
  State<_QuickPeekProfileSheet> createState() => _QuickPeekProfileSheetState();
}

class _QuickPeekProfileSheetState extends State<_QuickPeekProfileSheet> {
  bool _loadingFollow = false;
  bool _hasWaved = false;

  @override
  void initState() {
    super.initState();
    widget.interactionService
        .hasWavedRecently(widget.user['uid'].toString())
        .then((waved) {
      if (mounted) setState(() => _hasWaved = waved);
    });
  }

  Future<void> _handleFollow(LinkStatus status) async {
    if (_loadingFollow) return;
    final name = UtopiaApp.sanitizeDisplayName(
      (widget.user['displayName'] ?? 'Student').toString(),
    );
    final targetUid = widget.user['uid'].toString();
    final cs = Theme.of(context).colorScheme;

    if (status == LinkStatus.linked) {
      final confirm = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: cs.surfaceContainer,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Unfriend $name?',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'You will no longer be friends and won\'t be able to direct message each other until you become friends again.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 13,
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
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: M3Shapes.fullRadius,
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(
                          'Cancel',
                          style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: cs.error,
                          foregroundColor: cs.onError,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: M3Shapes.fullRadius,
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(
                          'Unfriend',
                          style: GoogleFonts.inter(fontWeight: FontWeight.w700),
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
      if (confirm != true) return;
    }

    setState(() => _loadingFollow = true);
    try {
      if (status == LinkStatus.linked) {
        await widget.followService.unlink(targetUid);
      } else if (status == LinkStatus.requested) {
        await widget.followService.cancelRequest(targetUid);
      } else if (status == LinkStatus.hasIncomingRequest) {
        await widget.followService.acceptIncomingFrom(targetUid);
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'You and $name are now friends!',
            tone: UtopiaSnackBarTone.success,
          );
        }
      } else {
        await widget.followService.sendLinkRequest(targetUid);
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Friend request sent to $name',
            tone: UtopiaSnackBarTone.info,
          );
        }
      }
    } finally {
      if (mounted) setState(() => _loadingFollow = false);
    }
  }

  Future<void> _handleWave() async {
    if (_hasWaved) return;
    setState(() => _hasWaved = true);
    await widget.interactionService.sendWave(widget.user['uid'].toString());
  }

  Future<void> _openChat() async {
    final uid = widget.user['uid'].toString();
    final canChat = await widget.followService.canChat(widget.currentUid, uid);
    if (!mounted) return;
    if (!canChat) {
      showUtopiaSnackBar(
        context,
        message: 'You can message students you are friends with.',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }
    Navigator.pop(context);
    final cleanName = UtopiaApp.sanitizeDisplayName(
      (widget.user['displayName'] ?? 'Student').toString(),
    );
    Navigator.of(context).push(
      buildForwardRoute(
        ChatScreen(
          otherUserId: uid,
          displayName: cleanName,
          email: widget.user['email'] ?? '',
          photoUrl: widget.user['photoUrl']?.toString(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final uid = widget.user['uid'].toString();
    final displayName = UtopiaApp.sanitizeDisplayName(
      (widget.user['displayName'] ?? 'Student').toString(),
    );
    final photoUrl = widget.user['photoUrl']?.toString();
    final bio = (widget.user['bio'] ?? '').toString().trim();
    final branch = (widget.user['branch'] ?? '').toString().trim();
    final instagramId = (widget.user['instagramId'] ?? '').toString().trim();
    final githubId = (widget.user['githubId'] ??
            widget.user['githubUsername'] ??
            '')
        .toString()
        .trim();
    final discordId = (widget.user['discordId'] ??
            widget.user['discordUsername'] ??
            '')
        .toString()
        .trim();
    final letterboxdId = (widget.user['letterboxdId'] ??
            widget.user['letterboxdUsername'] ??
            '')
        .toString()
        .trim();
    final websiteUrl = WebsiteBadge.sanitizeUrl(
      (widget.user['website'] ?? widget.user['websiteUrl'] ?? '').toString(),
    );
    final roleBadge = RoleBadge.fromUserData(widget.user, size: 15);
    final wavesCount = (widget.user['wavesReceivedCount'] as num?)?.toInt() ?? 0;
    final isMe = uid == widget.currentUid;

    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),

            Row(
              children: [
                CircleAvatar(
                  radius: 30,
                  backgroundColor: cs.primaryContainer,
                  backgroundImage: photoUrl != null && photoUrl.isNotEmpty
                      ? CachedNetworkImageProvider(photoUrl)
                      : null,
                  child: (photoUrl == null || photoUrl.isEmpty)
                      ? Text(
                          displayName.isEmpty
                              ? 'U'
                              : displayName[0].toUpperCase(),
                          style: GoogleFonts.inter(
                            color: cs.onPrimaryContainer,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                color: cs.onSurface,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ),
                          if (roleBadge is! SizedBox) ...[
                            const SizedBox(width: 4),
                            roleBadge,
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (branch.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHigh,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                branch,
                                style: GoogleFonts.inter(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          if (instagramId.isNotEmpty)
                            InstagramBadge(
                              handle: instagramId,
                              iconSize: 13,
                              compact: true,
                            ),
                          if (githubId.isNotEmpty)
                            GithubBadge(
                              handle: githubId,
                              iconSize: 13,
                              compact: true,
                            ),
                          if (discordId.isNotEmpty)
                            DiscordBadge(
                              handle: discordId,
                              iconSize: 13,
                              compact: true,
                            ),
                          if (letterboxdId.isNotEmpty)
                            LetterboxdBadge(
                              handle: letterboxdId,
                              iconSize: 13,
                              compact: true,
                            ),
                          if (wavesCount > 0)
                            WaveCountBadge(count: wavesCount, compact: true),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!isMe)
                  IconButton(
                    tooltip: 'Report user',
                    onPressed: () => showReportUserSheet(
                      context,
                      reportedUid: uid,
                      reportedName: displayName,
                      reportedEmail: (widget.user['email'] ?? '').toString(),
                      reportedRollNumber: (widget.user['rollNumber'] ??
                              widget.user['rollNo'] ??
                              '')
                          .toString(),
                      reportedUniversityId:
                          (widget.user['selectedUniversityId'] ??
                                  widget.user['universityId'] ??
                                  '')
                              .toString(),
                      reportedPhotoUrl: photoUrl,
                    ),
                    icon: Icon(
                      Icons.flag_outlined,
                      size: 19,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                    ),
                  ),
              ],
            ),

            if (bio.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                bio,
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
            ],
            if (websiteUrl.isNotEmpty) ...[
              SizedBox(height: bio.isNotEmpty ? 6 : 12),
              WebsiteInlineLink(url: websiteUrl, fontSize: 13, iconSize: 14.5),
            ],

            const SizedBox(height: 18),

            if (!isMe)
              Row(
                children: [
                  Expanded(
                    child: UtopiaWaveButton(
                      hasWaved: _hasWaved,
                      onWave: _handleWave,
                      variant: WaveButtonVariant.outlined,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        side: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.4),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                      onPressed: _openChat,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 14,
                            color: cs.onSurface,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Message',
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StreamBuilder<LinkStatus>(
                      stream: widget.followService.linkStatusStream(
                        widget.currentUid,
                        uid,
                      ),
                      builder: (context, statusSnap) {
                        final status = statusSnap.data ?? LinkStatus.notLinked;
                        final isLinked = status == LinkStatus.linked;
                        final isRequested = status == LinkStatus.requested;
                        final hasIncoming =
                            status == LinkStatus.hasIncomingRequest;

                        final String label;
                        if (status == LinkStatus.notLinked) {
                          label = 'Friend';
                        } else if (isRequested) {
                          label = 'Requested';
                        } else if (hasIncoming) {
                          label = 'Accept';
                        } else {
                          label = 'Friends';
                        }

                        final isMuted = isLinked || isRequested;

                        return FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                isMuted ? cs.surfaceContainerHigh : cs.primary,
                            foregroundColor:
                                isMuted ? cs.onSurface : cs.onPrimary,
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: M3Shapes.fullRadius,
                              side: isMuted
                                  ? BorderSide(
                                      color: cs.outlineVariant
                                          .withValues(alpha: 0.4),
                                    )
                                  : BorderSide.none,
                            ),
                          ),
                          onPressed: () => _handleFollow(status),
                          child: Text(
                            label,
                            style: GoogleFonts.inter(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// BRANCH PICKER SHEET
// ────────────────────────────────────────────────────────────────────────────
class _BranchPickerSheet extends StatefulWidget {
  const _BranchPickerSheet({
    required this.selectedBranch,
    this.branchCounts = const {},
    this.totalCount = 0,
    required this.onSelectBranch,
  });

  final String selectedBranch;
  final Map<String, int> branchCounts;
  final int totalCount;
  final ValueChanged<String> onSelectBranch;

  @override
  State<_BranchPickerSheet> createState() => _BranchPickerSheetState();
}

class _BranchPickerSheetState extends State<_BranchPickerSheet> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = kBTechBranches;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SafeArea(
        top: false,
        child: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Filter by Academic Branch',
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(
                        borderRadius: M3Shapes.mediumRadius,
                      ),
                      tileColor: widget.selectedBranch == 'All'
                          ? cs.primary.withValues(alpha: 0.12)
                          : null,
                      title: Text(
                        'All Branches',
                        style: GoogleFonts.inter(
                          color: widget.selectedBranch == 'All'
                              ? cs.primary
                              : cs.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.totalCount > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: widget.selectedBranch == 'All'
                                    ? cs.primary.withValues(alpha: 0.18)
                                    : cs.surfaceContainerHighest,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                '${widget.totalCount} members',
                                style: GoogleFonts.inter(
                                  color: widget.selectedBranch == 'All'
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          if (widget.selectedBranch == 'All') ...[
                            const SizedBox(width: 6),
                            Icon(
                              Icons.check_circle_rounded,
                              color: cs.primary,
                              size: 18,
                            ),
                          ],
                        ],
                      ),
                      onTap: () {
                        widget.onSelectBranch('All');
                        Navigator.pop(context);
                      },
                    ),
                    ...filtered.map((b) {
                      final count = widget.branchCounts[b] ?? 0;
                      final isSelected = widget.selectedBranch == b;
                      return ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.mediumRadius,
                        ),
                        tileColor: isSelected
                            ? cs.primary.withValues(alpha: 0.12)
                            : null,
                        title: Text(
                          b,
                          style: GoogleFonts.inter(
                            color: isSelected ? cs.primary : cs.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? cs.primary.withValues(alpha: 0.18)
                                    : count > 0
                                        ? cs.surfaceContainerHighest
                                        : Colors.transparent,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                count > 0
                                    ? '$count ${count == 1 ? 'member' : 'members'}'
                                    : '0',
                                style: GoogleFonts.inter(
                                  color: isSelected
                                      ? cs.primary
                                      : count > 0
                                          ? cs.onSurface
                                          : cs.onSurfaceVariant
                                              .withValues(alpha: 0.5),
                                  fontSize: 11,
                                  fontWeight: count > 0
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                            if (isSelected) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.check_circle_rounded,
                                color: cs.primary,
                                size: 18,
                              ),
                            ],
                          ],
                        ),
                        onTap: () {
                          widget.onSelectBranch(b);
                          Navigator.pop(context);
                        },
                      );
                    }),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// SET USER BRANCH BOTTOM SHEET
// ────────────────────────────────────────────────────────────────────────────
class _SetUserBranchSheet extends StatefulWidget {
  const _SetUserBranchSheet({
    required this.currentUid,
    this.branchCounts = const {},
    required this.onBranchSaved,
  });

  final String currentUid;
  final Map<String, int> branchCounts;
  final ValueChanged<String> onBranchSaved;

  @override
  State<_SetUserBranchSheet> createState() => _SetUserBranchSheetState();
}

class _SetUserBranchSheetState extends State<_SetUserBranchSheet> {
  final TextEditingController _filterController = TextEditingController();
  String _query = '';
  bool _saving = false;

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  Future<void> _selectBranch(String branch) async {
    if (_saving) return;
    setState(() => _saving = true);
    HapticFeedback.selectionClick();

    try {
      if (widget.currentUid.isNotEmpty) {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(widget.currentUid)
            .set({'branch': branch}, SetOptions(merge: true));
      }
      if (mounted) {
        Navigator.pop(context);
        widget.onBranchSaved(branch);
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to save branch: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = kBTechBranches.where((b) {
      if (_query.isEmpty) return true;
      return b.toLowerCase().contains(_query.toLowerCase());
    }).toList();

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SafeArea(
        top: false,
        child: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Select Academic Branch',
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Personalize your peer directory and campus connections.',
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                height: 46,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: M3Shapes.fullRadius,
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.35),
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(
                      Icons.search_rounded,
                      color: cs.onSurfaceVariant,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _filterController,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 13.5,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Search branches...',
                          hintStyle: GoogleFonts.inter(
                            color: cs.onSurfaceVariant,
                            fontSize: 13.5,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _query = v.trim()),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 4),
                  itemBuilder: (context, index) {
                    final branch = filtered[index];
                    final count = widget.branchCounts[branch] ?? 0;
                    return ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(
                        borderRadius: M3Shapes.mediumRadius,
                      ),
                      title: Text(
                        branch,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: count > 0
                          ? Text(
                              '$count ${count == 1 ? 'student' : 'students'} in this branch',
                              style: GoogleFonts.inter(
                                color: cs.onSurfaceVariant,
                                fontSize: 11,
                              ),
                            )
                          : null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (count > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                '$count',
                                style: GoogleFonts.inter(
                                  color: cs.primary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant,
                            size: 18,
                          ),
                        ],
                      ),
                      onTap: () => _selectBranch(branch),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// SKELETON & EMPTY STATE
// ────────────────────────────────────────────────────────────────────────────
class _PeopleSkeleton extends StatelessWidget {
  const _PeopleSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 80),
      child: Center(child: M3ExpressiveShapeLoader(size: 64)),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 34, color: cs.primary),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: GoogleFonts.inter(
                color: cs.onSurface,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: GoogleFonts.inter(
                color: cs.onSurfaceVariant,
                fontSize: 12.5,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
