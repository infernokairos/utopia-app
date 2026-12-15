import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/moderation_service.dart';
import '../services/role_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/moderation_dialogs.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';

enum _ChatModerationFilter { bannedOnly, allUsers }

class ChatModerationScreen extends StatefulWidget {
  final bool isSuperUser;
  const ChatModerationScreen({super.key, this.isSuperUser = true});

  @override
  State<ChatModerationScreen> createState() => _ChatModerationScreenState();
}

class _ChatModerationScreenState extends State<ChatModerationScreen> {
  final _searchController = TextEditingController();
  _ChatModerationFilter _filter = _ChatModerationFilter.bannedOnly;
  String _query = '';
  final Set<String> _busyUids = {};

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      if (mounted) {
        setState(() => _query = _searchController.text.trim().toLowerCase());
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _unbanUser(ModeratedUserSummary user) async {
    if (_busyUids.contains(user.uid)) return;
    HapticFeedback.selectionClick();
    setState(() => _busyUids.add(user.uid));
    try {
      await ModerationService.instance.setCampusChatBan(
        targetUid: user.uid,
        banned: false,
      );
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: '${user.displayName} can now post in Campus Chat',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to unban user: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busyUids.remove(user.uid));
    }
  }

  Future<void> _banUser(ModeratedUserSummary user) async {
    if (user.uid == _currentUid) {
      showUtopiaSnackBar(
        context,
        message: 'You cannot restrict your own account.',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }
    if (user.moderation.isSuperUser) {
      showUtopiaSnackBar(
        context,
        message: 'Superuser accounts cannot be restricted.',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }
    await showCampusChatBanDialog(
      context,
      targetUid: user.uid,
      targetName: user.displayName,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 20, 12),
                  child: Row(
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
                            text: 'chat moderation',
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -1.0,
                            ),
                            children: [
                              TextSpan(
                                text: '.',
                                style: TextStyle(color: cs.primary),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: TextField(
                    controller: _searchController,
                    style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Search student by name, email, roll, or UID...',
                      hintStyle: GoogleFonts.inter(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                        fontSize: 13.5,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: cs.onSurfaceVariant,
                      ),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              onPressed: _searchController.clear,
                              icon: const Icon(Icons.close_rounded, size: 18),
                            )
                          : null,
                      filled: true,
                      fillColor: cs.surfaceContainerHigh,
                      border: OutlineInputBorder(
                        borderRadius: M3Shapes.fullRadius,
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),

                Expanded(
                  child: StreamBuilder<List<ModeratedUserSummary>>(
                    stream: ModerationService.instance.streamAllUsers(),
                    builder: (context, snap) {
                      if (snap.connectionState == ConnectionState.waiting &&
                          !snap.hasData) {
                        return Center(
                          child: M3ExpressiveShapeLoader(
                            size: 64,
                            color: cs.primary,
                          ),
                        );
                      }

                      final allUsers = snap.data ?? const [];
                      final bannedCount = allUsers
                          .where((u) => u.moderation.isCampusChatRestricted)
                          .length;

                      final filtered = allUsers.where((u) {
                        if (_filter == _ChatModerationFilter.bannedOnly &&
                            !u.moderation.isCampusChatRestricted) {
                          return false;
                        }
                        if (_query.isEmpty) return true;
                        return u.displayName.toLowerCase().contains(_query) ||
                            u.email.toLowerCase().contains(_query) ||
                            u.rollNumber.toLowerCase().contains(_query) ||
                            u.universityId.toLowerCase().contains(_query) ||
                            u.uid.toLowerCase().contains(_query);
                      }).toList();

                      return Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                            child: Row(
                              children: [
                                _FilterChipButton(
                                  label: 'Muted ($bannedCount)',
                                  selected: _filter ==
                                      _ChatModerationFilter.bannedOnly,
                                  onTap: () => setState(
                                    () => _filter =
                                        _ChatModerationFilter.bannedOnly,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _FilterChipButton(
                                  label: 'All users (${allUsers.length})',
                                  selected:
                                      _filter == _ChatModerationFilter.allUsers,
                                  onTap: () => setState(
                                    () => _filter =
                                        _ChatModerationFilter.allUsers,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: filtered.isEmpty
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.forum_outlined,
                                            size: 44,
                                            color: cs.primary,
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            _filter ==
                                                    _ChatModerationFilter
                                                        .bannedOnly
                                                ? 'No muted chat users'
                                                : 'No matching users',
                                            style: GoogleFonts.inter(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                              color: cs.onSurface,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            _filter ==
                                                    _ChatModerationFilter
                                                        .bannedOnly
                                                ? 'Switch to All users to mute someone from Campus Chat.'
                                                : 'Try a different search query.',
                                            textAlign: TextAlign.center,
                                            style: GoogleFonts.inter(
                                              fontSize: 13,
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : ListView.separated(
                                    physics: const BouncingScrollPhysics(),
                                    padding: const EdgeInsets.fromLTRB(
                                      20,
                                      4,
                                      20,
                                      32,
                                    ),
                                    itemCount: filtered.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(height: 10),
                                    itemBuilder: (context, index) =>
                                        _buildUserRow(cs, filtered[index]),
                                  ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUserRow(ColorScheme cs, ModeratedUserSummary user) {
    final mod = user.moderation;
    final isMuted = mod.isCampusChatRestricted;
    final isProtected = user.uid == _currentUid || mod.isSuperUser;
    final busy = _busyUids.contains(user.uid);
    final photo = user.photoUrl ?? '';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 21,
            backgroundColor: cs.primaryContainer,
            backgroundImage:
                photo.isNotEmpty ? CachedNetworkImageProvider(photo) : null,
            child: photo.isEmpty
                ? Text(
                    user.displayName.isNotEmpty
                        ? user.displayName[0].toUpperCase()
                        : '?',
                    style: GoogleFonts.inter(
                      color: cs.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        user.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (mod.role != AppUserRole.user) ...[
                      const SizedBox(width: 6),
                      RoleBadge(role: mod.role, size: 14),
                    ],
                  ],
                ),
                if (user.rollNumber.isNotEmpty || user.universityId.isNotEmpty)
                  Text(
                    [
                      if (user.rollNumber.isNotEmpty) user.rollNumber,
                      if (user.universityId.isNotEmpty)
                        user.universityId.toUpperCase(),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      color: cs.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                if (isMuted) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: cs.errorContainer,
                          borderRadius: M3Shapes.fullRadius,
                        ),
                        child: Text(
                          mod.campusChatBannedUntil != null
                              ? 'Muted · ${ModerationService.formatExpiry(mod.campusChatBannedUntil)}'
                              : 'Muted · Permanent',
                          style: GoogleFonts.inter(
                            color: cs.onErrorContainer,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (mod.campusChatBanReason.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      mod.campusChatBanReason,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (!isProtected)
            isMuted
                ? FilledButton.tonal(
                    onPressed: busy ? null : () => _unbanUser(user),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      shape: const StadiumBorder(),
                    ),
                    child: busy
                        ? const M3ExpressiveShapeLoader(
                            size: 16,
                            showContainer: false,
                          )
                        : const Text('Unban'),
                  )
                : OutlinedButton(
                    onPressed: busy ? null : () => _banUser(user),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: cs.error,
                      side: BorderSide(color: cs.error.withValues(alpha: 0.45)),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Mute'),
                  ),
        ],
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChipButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: M3Shapes.fullRadius,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? cs.primaryContainer : cs.surfaceContainer,
          borderRadius: M3Shapes.fullRadius,
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
