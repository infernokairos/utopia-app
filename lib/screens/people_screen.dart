import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../services/appearance_prefs.dart';
import '../services/follow_service.dart';
import '../services/people_interaction_service.dart';
import '../services/role_service.dart';
import '../widgets/app_motion.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/do_you_know_box.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/instagram_badge.dart';
import '../widgets/report_user_sheet.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';
import '../widgets/utopia_wave_button.dart';
import '../widgets/wave_count_badge.dart';
import 'chat_screen.dart';
import 'friends_screen.dart';
import 'user_profile_screen.dart';
import '../theme/m3_expressive_theme.dart';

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
  final PeopleInteractionService _interactionService = PeopleInteractionService();
  final FollowService _followService = FollowService();

  String _selectedFilter = 'All'; // 'All', 'Verified', 'My Branch', or Branch name
  String _selectedBranch = 'All';

  bool get _isSpecificBranchSelected =>
      _selectedFilter != 'All' &&
      _selectedFilter != 'Verified' &&
      _selectedFilter != 'My Branch';
  bool _hasAutoPromptedBranch = false;
  bool _isSearchFocused = false;
  bool _showScrollToTop = false;

  late final Stream<QuerySnapshot<Map<String, dynamic>>> _usersStream;

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    _usersStream = FirebaseFirestore.instance
        .collection('users')
        .orderBy('displayName')
        .snapshots();

    _scrollController.addListener(() {
      final shouldShow = _scrollController.hasClients && _scrollController.offset > 350;
      if (shouldShow != _showScrollToTop) {
        if (mounted) {
          setState(() {
            _showScrollToTop = shouldShow;
          });
        }
      }
    });

    _searchFocusNode.addListener(() {
      if (mounted) {
        setState(() {
          _isSearchFocused = _searchFocusNode.hasFocus;
        });
      }
    });

    _searchController.addListener(() {
      if (mounted) setState(() {});
    });
  }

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

  @override
  void dispose() {
    _scrollController.dispose();
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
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

            // All campus users
            final allUsers = rawDocs.map((d) => {...d.data(), 'uid': d.id}).toList();

            // Find current user data
            final currentUserDoc = allUsers.firstWhere(
              (u) => u['uid'] == _currentUid,
              orElse: () => {},
            );
            final myBranch = (currentUserDoc['branch'] ?? '').toString().trim();
            final hasSelectedBranch = myBranch.isNotEmpty;

            // Calculate branch member counts and verified count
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

            // Auto-prompt branch picker once if user hasn't selected their branch
            if (!hasSelectedBranch && !_hasAutoPromptedBranch && _currentUid.isNotEmpty && rawDocs.isNotEmpty) {
              _hasAutoPromptedBranch = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  _openSetMyBranchModal();
                }
              });
            }

            // Filter logic
            final filteredUsers = allUsers.where((u) {
              final branch = (u['branch'] ?? '').toString().trim();
              final bio = (u['bio'] ?? '').toString().toLowerCase();

              if (_selectedFilter == 'Verified') {
                if (RoleService.parseRoleFromUserData(u) == AppUserRole.user) {
                  return false;
                }
              } else if (_selectedFilter == 'My Branch') {
                if (myBranch.isEmpty || branch.toLowerCase() != myBranch.toLowerCase()) {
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
              final gh = (u['githubId'] ?? u['githubUsername'] ?? '').toString().toLowerCase();
              final dc = (u['discordId'] ?? u['discordUsername'] ?? '').toString().toLowerCase();
              final lb = (u['letterboxdId'] ?? u['letterboxdUsername'] ?? '').toString().toLowerCase();
              final web = (u['website'] ?? u['websiteUrl'] ?? '').toString().toLowerCase();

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
                final nameA = (a['displayName'] ?? '').toString().toLowerCase();
                final nameB = (b['displayName'] ?? '').toString().toLowerCase();
                return nameA.compareTo(nameB);
              });

            final desktopScope = DesktopShellScope.maybeOf(context);
            final screenWidth = MediaQuery.sizeOf(context).width;
            final isDesktop = screenWidth >= kDesktopBreakpoint;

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
                physics: const BouncingScrollPhysics(),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  // ── 1. Interceptor-style Minimal Header Bar ──────────────────────
                  desktopWrap(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          isDesktop ? 0 : 24,
                          24,
                          isDesktop ? 0 : 16,
                          12,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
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
                                    totalCount > 0
                                        ? '$totalCount members'
                                        : 'Campus directory',
                                    style: GoogleFonts.inter(
                                      color: cs.onSurfaceVariant,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            // Friends / Requests icon button
                            StreamBuilder<int>(
                              stream: _followService.pendingRequestsCountStream(
                                _currentUid,
                              ),
                              builder: (context, reqSnap) {
                                final reqCount = reqSnap.data ?? 0;
                                return Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    IconButton(
                                      onPressed: () {
                                        _searchFocusNode.unfocus();
                                        if (desktopScope != null) {
                                          desktopScope.onSelectTab(
                                            DesktopTab.friends,
                                          );
                                        } else {
                                          Navigator.of(context).push(
                                            buildForwardRoute(
                                              const FriendsScreen(),
                                            ),
                                          );
                                        }
                                      },
                                      icon: const Icon(
                                        Icons.people_outline_rounded,
                                      ),
                                      color: cs.onSurfaceVariant,
                                      iconSize: 23,
                                      tooltip: 'Friends',
                                    ),
                                    if (reqCount > 0)
                                      Positioned(
                                        right: 8,
                                        top: 8,
                                        child: Container(
                                          width: 8,
                                          height: 8,
                                          decoration: BoxDecoration(
                                            color: cs.primary,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // ── 2. Search Bar (Preserved Pill Style with Interceptor Tokens) ──
                  desktopWrap(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          isDesktop ? 0 : 20,
                          6,
                          isDesktop ? 0 : 20,
                          12,
                        ),
                        child: Row(
                        children: [
                          Expanded(
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              height: 50,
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
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.search_rounded,
                                    color: _isSearchFocused
                                        ? cs.primary
                                        : cs.onSurfaceVariant,
                                    size: 21,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: TextField(
                                      controller: _searchController,
                                      focusNode: _searchFocusNode,
                                      textInputAction: TextInputAction.search,
                                      onSubmitted: (_) => _searchFocusNode.unfocus(),
                                      cursorColor: cs.primary,
                                      style: GoogleFonts.inter(
                                        color: cs.onSurface,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: 'Search people, branch, bio...',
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
                                        setState(() {});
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
                                          size: 16,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (_isSearchFocused || _searchController.text.isNotEmpty) ...[
                            const SizedBox(width: 10),
                            TextButton(
                              onPressed: () {
                                HapticFeedback.lightImpact();
                                _searchFocusNode.unfocus();
                                if (_searchController.text.isNotEmpty) {
                                  _searchController.clear();
                                }
                                setState(() {});
                              },
                              style: TextButton.styleFrom(
                                foregroundColor: cs.primary,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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

                  // ── 3. Filter Chips ────────────────────────────
                  desktopWrap(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(0, 4, 0, 12),
                        child: SizedBox(
                          height: 38,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            padding: EdgeInsets.symmetric(
                              horizontal: isDesktop ? 0 : 20,
                            ),
                            children: [
                            _buildFilterPill(
                              id: 'All',
                              label: 'All',
                              count: totalCount,
                            ),
                            const SizedBox(width: 8),
                            if (hasSelectedBranch) ...[
                              _buildFilterPill(
                                id: 'My Branch',
                                label: myBranch,
                                icon: Icons.school_rounded,
                                count: branchCounts[myBranch],
                              ),
                              const SizedBox(width: 8),
                            ],
                            // Branch selector dropdown chip
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => _openBranchPickerModal(branchCounts, totalCount),
                                borderRadius: M3Shapes.fullRadius,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  curve: Curves.easeOutCubic,
                                  alignment: Alignment.center,
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  decoration: BoxDecoration(
                                    color: _isSpecificBranchSelected
                                        ? cs.primaryContainer
                                        : cs.surfaceContainer,
                                    borderRadius: M3Shapes.fullRadius,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.center,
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
                                          fontWeight: _isSpecificBranchSelected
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
                            _buildFilterPill(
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
                                'Hold any card to view socials and send a wave.',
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
                            title: 'Search by social handles',
                            description:
                                'Find people by GitHub, Instagram, Discord, or bio.',
                          ),
                          DoYouKnowTip(
                            title: 'Jump to DMs & requests',
                            description:
                                'Tap Friends in the top right for chats and requests.',
                            actionLabel: 'Friends',
                            onAction: () {
                              _searchFocusNode.unfocus();
                              if (desktopScope != null) {
                                desktopScope.onSelectTab(DesktopTab.friends);
                              } else {
                                Navigator.of(context).push(
                                  buildForwardRoute(const FriendsScreen()),
                                );
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ),

                  // ── 4. Main List Content ──────────────────────────────────────
                  if (userSnap.connectionState == ConnectionState.waiting)
                    desktopWrap(const SliverToBoxAdapter(child: _PeopleSkeleton()))
                  else if (userSnap.hasError)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _EmptyState(
                        icon: Icons.error_outline_rounded,
                        title: 'Could not load directory',
                        subtitle: 'Please check your connection and try again.',
                      ),
                    )
                  else if (filteredUsers.isEmpty)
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
                      ).animate().fadeIn(duration: 250.ms).scaleXY(begin: 0.9, end: 1.0, curve: Curves.easeOutBack),
                    )
                  else if (isDesktop)
                    desktopWrap(
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(0, 4, 0, 32),
                        sliver: SliverGrid(
                          key: ValueKey(
                            'grid-$_selectedFilter-${query.isNotEmpty}',
                          ),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: screenWidth >= 1280 ? 3 : 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            mainAxisExtent: 82,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (context, index) {
                              final user = filteredUsers[index];
                              final uid = user['uid'].toString();
                              final cleanName = UtopiaApp.sanitizeDisplayName(
                                (user['displayName'] ?? 'Student').toString(),
                              );

                              return Container(
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainer,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Center(
                                  child: _PeerListTile(
                                    key: ValueKey('peer-grid-$uid'),
                                    user: user,
                                    currentUid: _currentUid,
                                    followService: _followService,
                                    onTap: () {
                                      Navigator.of(context).push(
                                        buildForwardRoute(
                                          UserProfileScreen(
                                            uid: uid,
                                            displayName: cleanName,
                                            email:
                                                (user['email'] ?? '').toString(),
                                            photoUrl:
                                                user['photoUrl']?.toString(),
                                          ),
                                        ),
                                      );
                                    },
                                    onLongPress: () =>
                                        _openQuickPeekSheet(user),
                                  ),
                                ),
                              );
                            },
                            childCount: filteredUsers.length,
                          ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(0, 4, 0, 28),
                      sliver: SliverList(
                        key: ValueKey('list-$_selectedFilter-${query.isNotEmpty}'),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final user = filteredUsers[index];
                            final uid = user['uid'].toString();
                            final cleanName = UtopiaApp.sanitizeDisplayName(
                              (user['displayName'] ?? 'Student').toString(),
                            );

                            final tile = _PeerListTile(
                              key: ValueKey('peer-list-$uid'),
                              user: user,
                              currentUid: _currentUid,
                              followService: _followService,
                              onTap: () {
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
                              },
                              onLongPress: () => _openQuickPeekSheet(user),
                            );

                            if (index < 12) {
                              return tile
                                  .animate(key: ValueKey('anim-list-$uid-$_selectedFilter'))
                                  .fadeIn(duration: 180.ms, curve: Curves.easeOut)
                                  .slideY(
                                    begin: 0.04,
                                    end: 0,
                                    duration: 200.ms,
                                    delay: (index * 15).ms,
                                    curve: Curves.easeOutCubic,
                                  );
                            }
                            return tile;
                          },
                          childCount: filteredUsers.length,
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

  Widget _buildFilterPill({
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
// PEER LIST TILE (Clean Instagram-style profile row, borderless & unboxed)
// ────────────────────────────────────────────────────────────────────────────
class _PeerListTile extends StatefulWidget {
  const _PeerListTile({
    super.key,
    required this.user,
    required this.currentUid,
    required this.followService,
    required this.onTap,
    required this.onLongPress,
  });

  final Map<String, dynamic> user;
  final String currentUid;
  final FollowService followService;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  State<_PeerListTile> createState() => _PeerListTileState();
}

class _PeerListTileState extends State<_PeerListTile> {
  bool _loadingFollow = false;

  Future<void> _handleFollow(LinkStatus status) async {
    if (_loadingFollow) return;
    final name = UtopiaApp.sanitizeDisplayName((widget.user['displayName'] ?? 'Student').toString());
    final targetUid = widget.user['uid'].toString();

    if (status == LinkStatus.linked) {
      final confirm = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: U.card,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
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
                    color: U.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Unlink with $name?',
                  style: GoogleFonts.outfit(
                    color: U.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Both of you will be unlinked and won\'t be able to direct message each other until linked again.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.outfit(color: U.sub, fontSize: 13),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: U.text,
                          side: BorderSide(color: U.border),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(
                          'Cancel',
                          style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: U.red,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(
                          'Unlink',
                          style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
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
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            backgroundColor: U.card,
            content: Text('Linked up with $name! 🔗', style: GoogleFonts.outfit(color: U.text)),
          ));
        }
      } else {
        await widget.followService.sendLinkRequest(targetUid);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            backgroundColor: U.card,
            content: Text('Link request sent to $name', style: GoogleFonts.outfit(color: U.text)),
          ));
        }
      }
    } finally {
      if (mounted) setState(() => _loadingFollow = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = widget.user['uid'].toString();
    final displayName = UtopiaApp.sanitizeDisplayName(
      (widget.user['displayName'] ?? 'Student').toString(),
    );
    final photoUrl = widget.user['photoUrl']?.toString();
    final branch = (widget.user['branch'] ?? '').toString().trim();
    final roleBadge = RoleBadge.fromUserData(widget.user, size: 13);
    final isMe = uid == widget.currentUid;

    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        splashColor: cs.onSurface.withValues(alpha: 0.04),
        highlightColor: cs.onSurface.withValues(alpha: 0.03),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            children: [
              CircleAvatar(
                radius: 25,
                backgroundColor: cs.primaryContainer,
                backgroundImage: photoUrl != null && photoUrl.isNotEmpty
                    ? CachedNetworkImageProvider(photoUrl)
                    : null,
                child: (photoUrl == null || photoUrl.isEmpty)
                    ? Text(
                        displayName.isNotEmpty
                            ? displayName[0].toUpperCase()
                            : 'U',
                        style: GoogleFonts.inter(
                          color: cs.onPrimaryContainer,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 14),

              // Profile info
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
                      ],
                    ),
                    if (branch.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        branch,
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

              // Action button
              if (!isMe)
                StreamBuilder<FollowStatus>(
                  stream: widget.followService.followStatusStream(widget.currentUid, uid),
                  builder: (context, statusSnap) {
                    final status = statusSnap.data ?? FollowStatus.notFollowing;
                    return _InlineFollowButton(
                      status: status,
                      loading: _loadingFollow,
                      onTap: () => _handleFollow(status),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// INLINE FOLLOW BUTTON (Clean Instagram-style compact pill)
// ────────────────────────────────────────────────────────────────────────────
class _InlineFollowButton extends StatelessWidget {
  const _InlineFollowButton({
    required this.status,
    required this.loading,
    required this.onTap,
  });

  final FollowStatus status;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final String label;
    final Color bg;
    final Color fg;

    switch (status) {
      case LinkStatus.notLinked:
        label = 'Link';
        bg = cs.primary;
        fg = cs.onPrimary;
        break;
      case LinkStatus.requested:
        label = 'Requested';
        bg = cs.surfaceContainerHigh;
        fg = cs.onSurfaceVariant;
        break;
      case LinkStatus.hasIncomingRequest:
        label = 'Accept';
        bg = cs.primary;
        fg = cs.onPrimary;
        break;
      case LinkStatus.linked:
        label = 'Linked';
        bg = cs.surfaceContainerHigh;
        fg = cs.onSurface;
        break;
    }

    return M3Pressable(
      onTap: onTap,
      scaleFactor: 0.94,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        height: 32,
        constraints: const BoxConstraints(minWidth: 78),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Center(
          child: loading
              ? M3ExpressiveShapeLoader(
                  size: 16,
                  showContainer: false,
                  color: fg,
                )
              : Text(
                  label,
                  maxLines: 1,
                  style: GoogleFonts.inter(
                    color: fg,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.1,
                  ),
                ),
        ),
      ),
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
    widget.interactionService.hasWavedRecently(widget.user['uid'].toString()).then((waved) {
      if (mounted) setState(() => _hasWaved = waved);
    });
  }

  Future<void> _handleFollow(LinkStatus status) async {
    if (_loadingFollow) return;
    final name = UtopiaApp.sanitizeDisplayName((widget.user['displayName'] ?? 'Student').toString());
    final targetUid = widget.user['uid'].toString();

    if (status == LinkStatus.linked) {
      final confirm = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: U.card,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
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
                    color: U.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Unlink with $name?',
                  style: GoogleFonts.outfit(
                    color: U.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Both of you will be unlinked and won\'t be able to direct message each other until linked again.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.outfit(color: U.sub, fontSize: 13),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: U.text,
                          side: BorderSide(color: U.border),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(
                          'Cancel',
                          style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: U.red,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(
                          'Unlink',
                          style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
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
            message: 'Linked up with $name! 🔗',
            tone: UtopiaSnackBarTone.success,
          );
        }
      } else {
        await widget.followService.sendLinkRequest(targetUid);
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Link request sent to $name',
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
        message: 'You can message students you are linked with.',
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
    final uid = widget.user['uid'].toString();
    final displayName = UtopiaApp.sanitizeDisplayName(
      (widget.user['displayName'] ?? 'Student').toString(),
    );
    final photoUrl = widget.user['photoUrl']?.toString();
    final bio = (widget.user['bio'] ?? '').toString().trim();
    final branch = (widget.user['branch'] ?? '').toString().trim();
    final instagramId = (widget.user['instagramId'] ?? '').toString().trim();
    final githubId = (widget.user['githubId'] ?? widget.user['githubUsername'] ?? '').toString().trim();
    final discordId = (widget.user['discordId'] ?? widget.user['discordUsername'] ?? '').toString().trim();
    final letterboxdId = (widget.user['letterboxdId'] ?? widget.user['letterboxdUsername'] ?? '').toString().trim();
    final websiteUrl = WebsiteBadge.sanitizeUrl(
      (widget.user['website'] ?? widget.user['websiteUrl'] ?? '').toString(),
    );
    final roleBadge = RoleBadge.fromUserData(widget.user, size: 15);
    final wavesCount = (widget.user['wavesReceivedCount'] as num?)?.toInt() ?? 0;
    final isMe = uid == widget.currentUid;

    return Container(
      decoration: BoxDecoration(
        color: U.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: U.outlineVariant.withValues(alpha: 0.35), width: 0.8),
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
                  color: U.outlineVariant.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Profile Header Row
            Row(
              children: [
                CircleAvatar(
                  radius: 30,
                  backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                  backgroundImage: photoUrl != null && photoUrl.isNotEmpty
                      ? CachedNetworkImageProvider(photoUrl)
                      : null,
                  child: (photoUrl == null || photoUrl.isEmpty)
                      ? Text(
                          displayName.isEmpty ? 'U' : displayName[0].toUpperCase(),
                          style: GoogleFonts.inter(
                            color: Theme.of(context).colorScheme.onPrimaryContainer,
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
                                color: Theme.of(context).colorScheme.onSurface,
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
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                branch,
                                style: GoogleFonts.inter(
                                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          if (instagramId.isNotEmpty)
                            InstagramBadge(handle: instagramId, iconSize: 13, compact: true),
                          if (githubId.isNotEmpty)
                            GithubBadge(handle: githubId, iconSize: 13, compact: true),
                          if (discordId.isNotEmpty)
                            DiscordBadge(handle: discordId, iconSize: 13, compact: true),
                          if (letterboxdId.isNotEmpty)
                            LetterboxdBadge(handle: letterboxdId, iconSize: 13, compact: true),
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
                      reportedRollNumber:
                          (widget.user['rollNumber'] ?? widget.user['rollNo'] ?? '')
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
                      color: Theme.of(context)
                          .colorScheme
                          .onSurfaceVariant
                          .withValues(alpha: 0.72),
                    ),
                  ),
              ],
            ),

            // Bio
            if (bio.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                bio,
                style: GoogleFonts.robotoFlex(color: U.text, fontSize: 13, height: 1.35),
              ),
            ],
            if (websiteUrl.isNotEmpty) ...[
              SizedBox(height: bio.isNotEmpty ? 6 : 12),
              WebsiteInlineLink(url: websiteUrl, fontSize: 13, iconSize: 14.5),
            ],

            const SizedBox(height: 18),

            // Actions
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
                        side: BorderSide(color: U.outlineVariant.withValues(alpha: 0.4)),
                        shape: RoundedRectangleBorder(borderRadius: M3Shapes.fullRadius),
                      ),
                      onPressed: _openChat,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.chat_bubble_outline_rounded, size: 14, color: U.text),
                          const SizedBox(width: 6),
                          Text('Message', style: GoogleFonts.robotoFlex(color: U.text, fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StreamBuilder<LinkStatus>(
                      stream: widget.followService.linkStatusStream(widget.currentUid, uid),
                      builder: (context, statusSnap) {
                        final status = statusSnap.data ?? LinkStatus.notLinked;
                        final isLinked = status == LinkStatus.linked;
                        final isRequested = status == LinkStatus.requested;
                        final hasIncoming = status == LinkStatus.hasIncomingRequest;

                        final String label;
                        if (status == LinkStatus.notLinked) {
                          label = 'Link';
                        } else if (isRequested) {
                          label = 'Requested';
                        } else if (hasIncoming) {
                          label = 'Accept Link';
                        } else {
                          label = 'Linked';
                        }

                        final isMuted = isLinked || isRequested;

                        return FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: isMuted ? U.surfaceContainerHigh : U.primary,
                            foregroundColor: isMuted ? U.text : U.getContrastColor(U.primary),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: M3Shapes.fullRadius,
                              side: isMuted ? BorderSide(color: U.outlineVariant.withValues(alpha: 0.4)) : BorderSide.none,
                            ),
                          ),
                          onPressed: () => _handleFollow(status),
                          child: Text(
                            label,
                            style: GoogleFonts.robotoFlex(fontWeight: FontWeight.w800),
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
// BRANCH PICKER SHEET (Material 3 Expressive)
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
    final filtered = kBTechBranches;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      decoration: BoxDecoration(
        color: U.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: U.outlineVariant.withValues(alpha: 0.35), width: 0.8),
      ),
      padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(context).viewInsets.bottom + 20),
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
                    color: U.outlineVariant.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Filter by Academic Branch',
                style: GoogleFonts.robotoFlex(
                  color: U.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),

              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(borderRadius: M3Shapes.mediumRadius),
                      tileColor: widget.selectedBranch == 'All' ? U.primary.withValues(alpha: 0.12) : null,
                      title: Text(
                        'All Branches',
                        style: GoogleFonts.robotoFlex(
                          color: widget.selectedBranch == 'All' ? U.primary : U.text,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.totalCount > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: widget.selectedBranch == 'All'
                                    ? U.primary.withValues(alpha: 0.18)
                                    : U.surfaceContainerHighest,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                '${widget.totalCount} members',
                                style: GoogleFonts.robotoFlex(
                                  color: widget.selectedBranch == 'All' ? U.primary : U.sub,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          if (widget.selectedBranch == 'All') ...[
                            const SizedBox(width: 6),
                            Icon(Icons.check_circle_rounded, color: U.primary, size: 18),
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
                        shape: RoundedRectangleBorder(borderRadius: M3Shapes.mediumRadius),
                        tileColor: isSelected ? U.primary.withValues(alpha: 0.12) : null,
                        title: Text(
                          b,
                          style: GoogleFonts.robotoFlex(
                            color: isSelected ? U.primary : U.text,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? U.primary.withValues(alpha: 0.18)
                                    : count > 0
                                        ? U.surfaceContainerHighest
                                        : Colors.transparent,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                count > 0 ? '$count ${count == 1 ? 'member' : 'members'}' : '0',
                                style: GoogleFonts.robotoFlex(
                                  color: isSelected
                                      ? U.primary
                                      : count > 0
                                          ? U.text
                                          : U.sub.withValues(alpha: 0.5),
                                  fontSize: 11,
                                  fontWeight: count > 0 ? FontWeight.w700 : FontWeight.w500,
                                ),
                              ),
                            ),
                            if (isSelected) ...[
                              const SizedBox(width: 6),
                              Icon(Icons.check_circle_rounded, color: U.primary, size: 18),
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
// SET USER BRANCH BOTTOM SHEET (Material 3 Expressive)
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
        await FirebaseFirestore.instance.collection('users').doc(widget.currentUid).set({
          'branch': branch,
        }, SetOptions(merge: true));
      }
      if (mounted) {
        Navigator.pop(context);
        widget.onBranchSaved(branch);
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(context, message: 'Failed to save branch: $e', tone: UtopiaSnackBarTone.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = kBTechBranches.where((b) {
      if (_query.isEmpty) return true;
      return b.toLowerCase().contains(_query.toLowerCase());
    }).toList();

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      decoration: BoxDecoration(
        color: U.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: U.outlineVariant.withValues(alpha: 0.35), width: 0.8),
      ),
      padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(context).viewInsets.bottom + 20),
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
                    color: U.outlineVariant.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Select Academic Branch',
                style: GoogleFonts.robotoFlex(
                  color: U.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Personalize your peer directory and campus connections.',
                style: GoogleFonts.robotoFlex(color: U.sub, fontSize: 12),
              ),
              const SizedBox(height: 12),

              // Search field (Stadium)
              Container(
                height: 46,
                decoration: BoxDecoration(
                  color: U.surfaceContainerHigh,
                  borderRadius: M3Shapes.fullRadius,
                  border: Border.all(color: U.outlineVariant.withValues(alpha: 0.35)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, color: U.sub, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _filterController,
                        style: GoogleFonts.robotoFlex(color: U.text, fontSize: 13.5),
                        decoration: InputDecoration(
                          hintText: 'Search branches...',
                          hintStyle: GoogleFonts.robotoFlex(color: U.sub, fontSize: 13.5),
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
                  separatorBuilder: (context, _) => const SizedBox(height: 4),
                  itemBuilder: (context, index) {
                    final branch = filtered[index];
                    final count = widget.branchCounts[branch] ?? 0;
                    return ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(borderRadius: M3Shapes.mediumRadius),
                      title: Text(
                        branch,
                        style: GoogleFonts.robotoFlex(color: U.text, fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                      subtitle: count > 0
                          ? Text(
                              '$count ${count == 1 ? 'student' : 'students'} in this branch',
                              style: GoogleFonts.robotoFlex(color: U.sub, fontSize: 11),
                            )
                          : null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (count > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: U.surfaceContainerHighest,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                '$count',
                                style: GoogleFonts.robotoFlex(color: U.primary, fontSize: 11, fontWeight: FontWeight.w800),
                              ),
                            ),
                          const SizedBox(width: 4),
                          Icon(Icons.chevron_right_rounded, color: U.sub, size: 18),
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
// SKELETON LOADING
// ────────────────────────────────────────────────────────────────────────────
class _PeopleSkeleton extends StatelessWidget {
  const _PeopleSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 80),
      child: Center(
        child: M3ExpressiveShapeLoader(size: 64),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// EMPTY STATE
// ────────────────────────────────────────────────────────────────────────────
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
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: U.surfaceContainerHigh,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 36, color: U.primary),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: GoogleFonts.robotoFlex(
                color: U.text,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: GoogleFonts.robotoFlex(color: U.sub, fontSize: 12.5),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
