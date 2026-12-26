import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../services/moderation_service.dart';
import '../services/moderator_verification_service.dart';
import '../services/role_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';

enum _UserFilterMode {
  all,
  moderators,
  restricted,
  accountBlocked,
  uploadRestricted,
  chatBanned,
}

class UserModerationScreen extends StatefulWidget {
  final bool isSuperUser;
  final String? initialQuery;
  const UserModerationScreen({
    super.key,
    this.isSuperUser = true,
    this.initialQuery,
  });

  @override
  State<UserModerationScreen> createState() => _UserModerationScreenState();
}

class _UserModerationScreenState extends State<UserModerationScreen> {
  final _searchController = TextEditingController();
  bool _loading = true;
  List<ModeratedUserSummary> _users = [];
  _UserFilterMode _filter = _UserFilterMode.all;
  String _query = '';

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery?.trim() ?? '';
    if (initial.isNotEmpty) {
      _searchController.text = initial;
      _query = initial.toLowerCase();
    }
    _loadUsers();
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

  Future<void> _loadUsers() async {
    setState(() => _loading = true);
    try {
      final list = await ModerationService.instance.fetchUsers(
        forceServer: true,
      );
      if (mounted) {
        setState(() {
          _users = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showUtopiaSnackBar(
          context,
          message: 'Failed to load users: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _lookupByExactUid() async {
    final raw = _searchController.text.trim();
    if (raw.isEmpty) return;
    final found = await ModerationService.instance.fetchUserByUid(
      raw,
      forceServer: true,
    );
    if (!mounted) return;
    if (found == null) {
      showUtopiaSnackBar(
        context,
        message: 'No user found with UID "$raw"',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }
    setState(() {
      _users.removeWhere((u) => u.uid == found.uid);
      _users.insert(0, found);
    });
    _openModerationSheet(found);
  }

  List<ModeratedUserSummary> get _filteredUsers {
    return _users.where((u) {
      final mod = u.moderation;
      switch (_filter) {
        case _UserFilterMode.all:
          break;
        case _UserFilterMode.moderators:
          if (mod.role != AppUserRole.moderator) return false;
          break;
        case _UserFilterMode.restricted:
          if (!mod.hasAnyActiveRestriction) return false;
          break;
        case _UserFilterMode.accountBlocked:
          if (!mod.isAccountBlocked) return false;
          break;
        case _UserFilterMode.uploadRestricted:
          if (!mod.isAcademicsUploadRestricted) return false;
          break;
        case _UserFilterMode.chatBanned:
          if (!mod.isCampusChatRestricted) return false;
          break;
      }

      if (_query.isEmpty) return true;
      return u.displayName.toLowerCase().contains(_query) ||
          u.email.toLowerCase().contains(_query) ||
          u.rollNumber.toLowerCase().contains(_query) ||
          u.universityId.toLowerCase().contains(_query) ||
          u.uid.toLowerCase().contains(_query);
    }).toList();
  }

  Future<void> _openModerationSheet(ModeratedUserSummary user) async {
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
        message: 'Superuser accounts cannot be restricted from here.',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }

    final cs = Theme.of(context).colorScheme;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cs.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => _UserModerationEditorSheet(
        user: user,
        isSuperUser: widget.isSuperUser,
      ),
    );

    if (saved == true) {
      await _loadUsers();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = _filteredUsers;
    final moderatorsCount =
        _users.where((u) => u.moderation.role == AppUserRole.moderator).length;
    final restrictedCount =
        _users.where((u) => u.moderation.hasAnyActiveRestriction).length;
    final blockedCount =
        _users.where((u) => u.moderation.isAccountBlocked).length;
    final uploadBanCount =
        _users.where((u) => u.moderation.isAcademicsUploadRestricted).length;
    final chatBanCount =
        _users.where((u) => u.moderation.isCampusChatRestricted).length;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── Quiet Interceptor Header ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 12, 12),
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
                            text: 'users',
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
                      ),
                      IconButton(
                        onPressed: _loadUsers,
                        tooltip: 'Refresh users',
                        icon: const Icon(Icons.refresh_rounded),
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),

                // ── Search Field ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: TextField(
                    controller: _searchController,
                    style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Search name, email, roll no, college, or UID...',
                      hintStyle: GoogleFonts.inter(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                        fontSize: 13.5,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: cs.onSurfaceVariant,
                        size: 20,
                      ),
                      suffixIcon: _query.isNotEmpty
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Lookup exact UID',
                                  onPressed: _lookupByExactUid,
                                  icon: Icon(
                                    Icons.person_search_rounded,
                                    color: cs.primary,
                                    size: 20,
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => _searchController.clear(),
                                  icon: Icon(
                                    Icons.close_rounded,
                                    color: cs.onSurfaceVariant,
                                    size: 18,
                                  ),
                                ),
                              ],
                            )
                          : null,
                      filled: true,
                      fillColor: cs.surfaceContainer,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 13,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: M3Shapes.fullRadius,
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: M3Shapes.fullRadius,
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: M3Shapes.fullRadius,
                        borderSide: BorderSide(color: cs.primary, width: 1.4),
                      ),
                    ),
                  ),
                ),

                // ── Filter Pills ──
                SizedBox(
                  height: 38,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    children: [
                      _filterPill(
                        cs,
                        label: 'All (${_users.length})',
                        mode: _UserFilterMode.all,
                      ),
                      const SizedBox(width: 8),
                      _filterPill(
                        cs,
                        label: 'Moderators ($moderatorsCount)',
                        mode: _UserFilterMode.moderators,
                      ),
                      const SizedBox(width: 8),
                      _filterPill(
                        cs,
                        label: 'Restricted ($restrictedCount)',
                        mode: _UserFilterMode.restricted,
                      ),
                      const SizedBox(width: 8),
                      _filterPill(
                        cs,
                        label: 'Blocked ($blockedCount)',
                        mode: _UserFilterMode.accountBlocked,
                      ),
                      const SizedBox(width: 8),
                      _filterPill(
                        cs,
                        label: 'Upload Banned ($uploadBanCount)',
                        mode: _UserFilterMode.uploadRestricted,
                      ),
                      const SizedBox(width: 8),
                      _filterPill(
                        cs,
                        label: 'Chat Banned ($chatBanCount)',
                        mode: _UserFilterMode.chatBanned,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                Expanded(
                  child: _loading
                      ? Center(
                          child: M3ExpressiveShapeLoader(
                            size: 64,
                            color: cs.primary,
                          ),
                        )
                      : filtered.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.people_outline_rounded,
                                      size: 44,
                                      color: cs.onSurfaceVariant
                                          .withValues(alpha: 0.5),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'No matching users',
                                      style: GoogleFonts.inter(
                                        color: cs.onSurface,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (_query.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      TextButton.icon(
                                        onPressed: _lookupByExactUid,
                                        icon: const Icon(
                                          Icons.person_search_rounded,
                                        ),
                                        label: const Text('Fetch by exact UID'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            )
                          : RefreshIndicator(
                              color: cs.primary,
                              onRefresh: _loadUsers,
                              child: ListView.separated(
                                physics: const AlwaysScrollableScrollPhysics(
                                  parent: BouncingScrollPhysics(),
                                ),
                                padding:
                                    const EdgeInsets.fromLTRB(20, 4, 20, 28),
                                itemCount: filtered.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (ctx, i) =>
                                    _buildUserCard(cs, filtered[i]),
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

  Widget _filterPill(
    ColorScheme cs, {
    required String label,
    required _UserFilterMode mode,
  }) {
    final selected = _filter == mode;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _filter = mode);
        },
        borderRadius: M3Shapes.fullRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : cs.surfaceContainer,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Center(
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUserCard(ColorScheme cs, ModeratedUserSummary user) {
    final mod = user.moderation;
    final badges = <Widget>[];

    if (mod.role == AppUserRole.superuser) {
      badges.add(_statusChip(
        'Level 1',
        cs.primaryContainer,
        cs.onPrimaryContainer,
      ));
    } else if (mod.role == AppUserRole.admin) {
      badges.add(_statusChip(
        'Level 2',
        cs.secondaryContainer,
        cs.onSecondaryContainer,
      ));
    } else if (mod.role == AppUserRole.moderator) {
      badges.add(_statusChip(
        'Level 3',
        cs.surfaceContainerHigh,
        cs.onSurfaceVariant,
      ));
    }
    if (mod.verifiedRollNo.isNotEmpty) {
      badges.add(_statusChip(
        mod.verifiedRollNo,
        cs.surfaceContainerHigh,
        cs.onSurface,
      ));
    }
    if (mod.isPermanentlyBanned) {
      badges.add(_statusChip('Banned', cs.errorContainer, cs.onErrorContainer));
    } else if (mod.isTemporarilySuspended) {
      badges.add(_statusChip(
        'Suspended · ${ModerationService.formatExpiry(mod.suspendedUntil)}',
        cs.errorContainer,
        cs.onErrorContainer,
      ));
    }
    if (mod.isAcademicsUploadRestricted) {
      final exp = mod.academicsUploadBannedUntil != null
          ? ' · ${ModerationService.formatExpiry(mod.academicsUploadBannedUntil)}'
          : '';
      badges.add(_statusChip(
        'Upload restricted$exp',
        cs.tertiaryContainer,
        cs.onTertiaryContainer,
      ));
    }
    if (mod.isCampusChatRestricted) {
      final exp = mod.campusChatBannedUntil != null
          ? ' · ${ModerationService.formatExpiry(mod.campusChatBannedUntil)}'
          : '';
      badges.add(_statusChip(
        'Chat banned$exp',
        cs.tertiaryContainer,
        cs.onTertiaryContainer,
      ));
    }

    final photo = user.photoUrl?.trim() ?? '';
    final hasPhoto = photo.isNotEmpty;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openModerationSheet(user),
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 21,
                backgroundColor: cs.primaryContainer,
                backgroundImage:
                    hasPhoto ? CachedNetworkImageProvider(photo) : null,
                onBackgroundImageError: hasPhoto ? (_, _) {} : null,
                child: !hasPhoto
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
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        if (mod.role != AppUserRole.user) ...[
                          const SizedBox(width: 6),
                          RoleBadge(role: mod.role, size: 15),
                        ],
                      ],
                    ),
                    if (user.email.isNotEmpty)
                      Text(
                        user.email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (user.rollNumber.isNotEmpty) user.rollNumber,
                        if (user.universityId.isNotEmpty)
                          user.universityId.toUpperCase(),
                        if (user.lastSeen != null)
                          'Seen ${DateFormat('MMM d, h:mm a').format(user.lastSeen!.toLocal())}',
                      ].join(' · '),
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                        fontSize: 11.5,
                      ),
                    ),
                    if (badges.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(spacing: 6, runSpacing: 6, children: badges),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.tune_rounded,
                color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                size: 19,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusChip(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: M3Shapes.fullRadius,
      ),
      child: Text(
        text,
        style: GoogleFonts.inter(
          color: fg,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _UserModerationEditorSheet extends StatefulWidget {
  final ModeratedUserSummary user;
  final bool isSuperUser;
  const _UserModerationEditorSheet({
    required this.user,
    required this.isSuperUser,
  });

  @override
  State<_UserModerationEditorSheet> createState() =>
      _UserModerationEditorSheetState();
}

class _UserModerationEditorSheetState
    extends State<_UserModerationEditorSheet> {
  late AppUserRole _selectedRole;
  late AccountAccessStatus _accountStatus;
  DateTime? _suspendedUntil;
  late TextEditingController _banReasonController;

  late bool _academicsUploadBanned;
  DateTime? _academicsUploadBannedUntil;
  late TextEditingController _uploadBanReasonController;

  late bool _campusChatBanned;
  DateTime? _campusChatBannedUntil;
  late TextEditingController _chatBanReasonController;

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final mod = widget.user.moderation;
    _selectedRole = mod.role;

    if (mod.isPermanentlyBanned) {
      _accountStatus = AccountAccessStatus.banned;
    } else if (mod.isTemporarilySuspended) {
      _accountStatus = AccountAccessStatus.suspended;
    } else {
      _accountStatus = AccountAccessStatus.active;
    }
    _suspendedUntil = mod.isTemporarilySuspended
        ? mod.suspendedUntil
        : DateTime.now().add(const Duration(days: 1));
    _banReasonController = TextEditingController(text: mod.banReason);

    _academicsUploadBanned = mod.isAcademicsUploadRestricted;
    _academicsUploadBannedUntil = mod.academicsUploadBannedUntil;
    _uploadBanReasonController =
        TextEditingController(text: mod.academicsUploadBanReason);

    _campusChatBanned = mod.isCampusChatRestricted;
    _campusChatBannedUntil = mod.campusChatBannedUntil;
    _chatBanReasonController =
        TextEditingController(text: mod.campusChatBanReason);
  }

  @override
  void dispose() {
    _banReasonController.dispose();
    _uploadBanReasonController.dispose();
    _chatBanReasonController.dispose();
    super.dispose();
  }

  Future<void> _pickCustomSuspensionEnd() async {
    final now = DateTime.now();
    final initial = (_suspendedUntil != null && _suspendedUntil!.isAfter(now))
        ? _suspendedUntil!
        : now.add(const Duration(days: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: now,
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) return;
    final combined = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (!combined.isAfter(DateTime.now())) {
      showUtopiaSnackBar(
        context,
        message: 'Please choose a future date and time.',
        tone: UtopiaSnackBarTone.error,
      );
      return;
    }
    setState(() => _suspendedUntil = combined);
  }

  bool get _canManageRole =>
      widget.isSuperUser ||
      (widget.user.moderation.role != AppUserRole.superuser &&
          widget.user.moderation.role != AppUserRole.admin);

  bool get _hasRestrictionChanges {
    final mod = widget.user.moderation;
    final initialStatus = mod.isPermanentlyBanned
        ? AccountAccessStatus.banned
        : (mod.isTemporarilySuspended
            ? AccountAccessStatus.suspended
            : AccountAccessStatus.active);
    final accountChanged = widget.isSuperUser &&
        (_accountStatus != initialStatus ||
            (_accountStatus == AccountAccessStatus.suspended &&
                _suspendedUntil != mod.suspendedUntil) ||
            (_accountStatus != AccountAccessStatus.active &&
                _banReasonController.text.trim() != mod.banReason));
    final uploadChanged =
        _academicsUploadBanned != mod.isAcademicsUploadRestricted ||
            _academicsUploadBannedUntil != mod.academicsUploadBannedUntil ||
            _uploadBanReasonController.text.trim() !=
                mod.academicsUploadBanReason;
    final chatChanged = _campusChatBanned != mod.isCampusChatRestricted ||
        _campusChatBannedUntil != mod.campusChatBannedUntil ||
        _chatBanReasonController.text.trim() != mod.campusChatBanReason;
    return accountChanged || uploadChanged || chatChanged;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (widget.isSuperUser &&
        _accountStatus == AccountAccessStatus.suspended &&
        (_suspendedUntil == null ||
            !_suspendedUntil!.isAfter(DateTime.now()))) {
      showUtopiaSnackBar(
        context,
        message: 'Select a valid future expiry for temporary suspension.',
        tone: UtopiaSnackBarTone.error,
      );
      return;
    }

    final roleChanged =
        _canManageRole && _selectedRole != widget.user.moderation.role;
    final restrictionsChanged = _hasRestrictionChanges;

    if (!roleChanged && !restrictionsChanged) {
      Navigator.pop(context, false);
      return;
    }

    setState(() => _saving = true);
    try {
      if (roleChanged) {
        await ModeratorVerificationService.instance.setUserRole(
          targetUid: widget.user.uid,
          role: _selectedRole,
          isSuperUser: widget.isSuperUser,
        );
      }
      if (restrictionsChanged) {
        await ModerationService.instance.updateUserModeration(
          targetUid: widget.user.uid,
          includeAccountAccess: widget.isSuperUser,
          accountStatus: widget.isSuperUser
              ? _accountStatus
              : (widget.user.moderation.isPermanentlyBanned
                  ? AccountAccessStatus.banned
                  : (widget.user.moderation.isTemporarilySuspended
                      ? AccountAccessStatus.suspended
                      : AccountAccessStatus.active)),
          suspendedUntil: widget.isSuperUser
              ? _suspendedUntil
              : widget.user.moderation.suspendedUntil,
          banReason: widget.isSuperUser
              ? _banReasonController.text.trim()
              : widget.user.moderation.banReason,
          academicsUploadBanned: _academicsUploadBanned,
          academicsUploadBannedUntil: _academicsUploadBannedUntil,
          academicsUploadBanReason: _uploadBanReasonController.text.trim(),
          campusChatBanned: _campusChatBanned,
          campusChatBannedUntil: _campusChatBannedUntil,
          campusChatBanReason: _chatBanReasonController.text.trim(),
        );
      }
      if (!mounted) return;
      showUtopiaSnackBar(
        context,
        message: 'Access settings updated for ${widget.user.displayName}',
        tone: UtopiaSnackBarTone.success,
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showUtopiaSnackBar(
          context,
          message: 'Failed to update settings: ${e.toString().replaceFirst('Exception: ', '')}',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _unlinkRoll() async {
    final roll = widget.user.moderation.verifiedRollNo;
    if (roll.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      await ModeratorVerificationService.instance.unlinkRollNumber(roll);
      if (!mounted) return;
      showUtopiaSnackBar(
        context,
        message: 'Unlinked roll number $roll',
        tone: UtopiaSnackBarTone.success,
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showUtopiaSnackBar(
          context,
          message: 'Failed to unlink roll: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  void _clearAll() {
    setState(() {
      _accountStatus = AccountAccessStatus.active;
      _banReasonController.clear();
      _academicsUploadBanned = false;
      _academicsUploadBannedUntil = null;
      _uploadBanReasonController.clear();
      _campusChatBanned = false;
      _campusChatBannedUntil = null;
      _chatBanReasonController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isRestricting = _accountStatus != AccountAccessStatus.active;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant,
                    borderRadius: M3Shapes.fullRadius,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.user.displayName,
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.user.email.isNotEmpty
                              ? widget.user.email
                              : widget.user.uid,
                          style: GoogleFonts.inter(
                            color: cs.onSurfaceVariant,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _clearAll,
                    child: Text(
                      'Reset all',
                      style: GoogleFonts.inter(
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              Divider(
                height: 24,
                thickness: 1,
                color: cs.outlineVariant.withValues(alpha: 0.25),
              ),

              if (_canManageRole) ...[
                _sheetLabel(cs, 'Role level'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in [
                      (
                        AppUserRole.user,
                        'Student',
                        cs.secondaryContainer,
                        cs.onSecondaryContainer,
                      ),
                      (
                        AppUserRole.moderator,
                        'Level 3 · Moderator',
                        cs.tertiaryContainer,
                        cs.onTertiaryContainer,
                      ),
                      if (widget.isSuperUser)
                        (
                          AppUserRole.admin,
                          'Level 2 · Admin',
                          cs.primaryContainer,
                          cs.onPrimaryContainer,
                        ),
                    ])
                      _tonalChoicePill(
                        cs,
                        label: entry.$2,
                        selected: _selectedRole == entry.$1,
                        selectedBg: entry.$3,
                        selectedFg: entry.$4,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _selectedRole = entry.$1);
                        },
                      ),
                  ],
                ),
                if (widget.isSuperUser &&
                    widget.user.moderation.verifiedRollNo.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _unlinkRoll,
                    icon: const Icon(Icons.link_off_rounded, size: 17),
                    label: Text(
                      'Unlink Roll No (${widget.user.moderation.verifiedRollNo})',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: cs.tertiary,
                      side: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.6),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ],
                Divider(
                  height: 26,
                  thickness: 1,
                  color: cs.outlineVariant.withValues(alpha: 0.25),
                ),
              ] else if (widget.user.moderation.role == AppUserRole.admin) ...[
                _sheetLabel(cs, 'Role level'),
                const SizedBox(height: 6),
                Text(
                  'Level 2 · Admin (only Superusers can change Admin roles)',
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Divider(
                  height: 26,
                  thickness: 1,
                  color: cs.outlineVariant.withValues(alpha: 0.25),
                ),
              ],

              if (widget.isSuperUser) ...[
                _sheetLabel(cs, 'Account access'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _tonalChoicePill(
                      cs,
                      label: 'Active',
                      selected: _accountStatus == AccountAccessStatus.active,
                      selectedBg: cs.primaryContainer,
                      selectedFg: cs.onPrimaryContainer,
                      onTap: () => setState(
                        () => _accountStatus = AccountAccessStatus.active,
                      ),
                    ),
                    _tonalChoicePill(
                      cs,
                      label: 'Suspend',
                      selected: _accountStatus == AccountAccessStatus.suspended,
                      selectedBg: cs.tertiaryContainer,
                      selectedFg: cs.onTertiaryContainer,
                      onTap: () => setState(
                        () => _accountStatus = AccountAccessStatus.suspended,
                      ),
                    ),
                    _tonalChoicePill(
                      cs,
                      label: 'Ban permanently',
                      selected: _accountStatus == AccountAccessStatus.banned,
                      selectedBg: cs.errorContainer,
                      selectedFg: cs.onErrorContainer,
                      onTap: () => setState(
                        () => _accountStatus = AccountAccessStatus.banned,
                      ),
                    ),
                  ],
                ),
                if (_accountStatus == AccountAccessStatus.suspended) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final preset in [
                        ('12h', const Duration(hours: 12)),
                        ('24h', const Duration(hours: 24)),
                        ('3d', const Duration(days: 3)),
                        ('7d', const Duration(days: 7)),
                        ('30d', const Duration(days: 30)),
                      ])
                        ActionChip(
                          label: Text(preset.$1),
                          onPressed: () {
                            setState(() {
                              _suspendedUntil =
                                  DateTime.now().add(preset.$2);
                            });
                          },
                        ),
                      ActionChip(
                        avatar: const Icon(
                          Icons.calendar_today_rounded,
                          size: 14,
                        ),
                        label: const Text('Custom'),
                        onPressed: _pickCustomSuspensionEnd,
                      ),
                    ],
                  ),
                  if (_suspendedUntil != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Until ${DateFormat('MMM d, yyyy · h:mm a').format(_suspendedUntil!.toLocal())} (${ModerationService.formatExpiry(_suspendedUntil)})',
                        style: GoogleFonts.inter(
                          color: cs.primary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
                if (isRestricting) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _banReasonController,
                    style: GoogleFonts.inter(color: cs.onSurface, fontSize: 13.5),
                    decoration: _sheetInputDec(
                      cs,
                      label: 'Suspension / ban reason',
                      hint: 'e.g. Spamming, fake notes, abusive behavior',
                    ),
                  ),
                ],
                Divider(
                  height: 26,
                  thickness: 1,
                  color: cs.outlineVariant.withValues(alpha: 0.25),
                ),
              ],

              // 2. Academics Upload Restriction
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                activeTrackColor: cs.tertiary,
                activeThumbColor: cs.onTertiary,
                title: Text(
                  'Restrict Academics upload',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  _academicsUploadBanned
                      ? (_academicsUploadBannedUntil != null
                          ? 'Blocked (${ModerationService.formatExpiry(_academicsUploadBannedUntil)})'
                          : 'Blocked permanently from uploading Academics files')
                      : 'User can upload Academics resources',
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                value: _academicsUploadBanned,
                onChanged: (val) =>
                    setState(() => _academicsUploadBanned = val),
              ),
              if (_academicsUploadBanned) ...[
                _durationChipsRow(
                  cs,
                  currentUntil: _academicsUploadBannedUntil,
                  onSelected: (d) =>
                      setState(() => _academicsUploadBannedUntil = d),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _uploadBanReasonController,
                  style: GoogleFonts.inter(color: cs.onSurface, fontSize: 13),
                  decoration: _sheetInputDec(
                    cs,
                    label: 'Upload restriction reason (optional)',
                  ),
                ),
              ],

              Divider(
                height: 22,
                thickness: 1,
                color: cs.outlineVariant.withValues(alpha: 0.25),
              ),

              // 3. Campus Chat Ban
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                activeTrackColor: cs.error,
                activeThumbColor: cs.onError,
                title: Text(
                  'Ban from Campus Chat',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  _campusChatBanned
                      ? (_campusChatBannedUntil != null
                          ? 'Muted (${ModerationService.formatExpiry(_campusChatBannedUntil)})'
                          : 'Permanently banned from Campus Chat')
                      : 'User can post in Campus Chat',
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                value: _campusChatBanned,
                onChanged: (val) => setState(() => _campusChatBanned = val),
              ),
              if (_campusChatBanned) ...[
                _durationChipsRow(
                  cs,
                  currentUntil: _campusChatBannedUntil,
                  onSelected: (d) =>
                      setState(() => _campusChatBannedUntil = d),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _chatBanReasonController,
                  style: GoogleFonts.inter(color: cs.onSurface, fontSize: 13),
                  decoration: _sheetInputDec(
                    cs,
                    label: 'Campus Chat ban reason (optional)',
                  ),
                ),
              ],

              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? M3ExpressiveShapeLoader(
                          size: 18,
                          showContainer: false,
                          color: isRestricting ? cs.onError : cs.onPrimary,
                        )
                      : const Icon(Icons.shield_outlined, size: 18),
                  label: Text(
                    _saving ? 'Saving...' : 'Apply changes',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w600,
                      fontSize: 14.5,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: isRestricting ? cs.error : cs.primary,
                    foregroundColor:
                        isRestricting ? cs.onError : cs.onPrimary,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetLabel(ColorScheme cs, String text) {
    return Text(
      text,
      style: GoogleFonts.inter(
        color: cs.onSurfaceVariant,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _tonalChoicePill(
    ColorScheme cs, {
    required String label,
    required bool selected,
    required Color selectedBg,
    required Color selectedFg,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: M3Shapes.fullRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? selectedBg : cs.surfaceContainer,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              color: selected ? selectedFg : cs.onSurface,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _sheetInputDec(
    ColorScheme cs, {
    required String label,
    String? hint,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: GoogleFonts.inter(color: cs.onSurfaceVariant, fontSize: 13),
      hintStyle: GoogleFonts.inter(
        color: cs.onSurfaceVariant.withValues(alpha: 0.55),
        fontSize: 13,
      ),
      filled: true,
      fillColor: cs.surfaceContainer,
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

  Widget _durationChipsRow(
    ColorScheme cs, {
    required DateTime? currentUntil,
    required ValueChanged<DateTime?> onSelected,
  }) {
    final isPermanent = currentUntil == null;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        _tonalChoicePill(
          cs,
          label: 'Permanent',
          selected: isPermanent,
          selectedBg: cs.primaryContainer,
          selectedFg: cs.onPrimaryContainer,
          onTap: () => onSelected(null),
        ),
        for (final preset in [
          ('24h', const Duration(hours: 24)),
          ('7d', const Duration(days: 7)),
          ('30d', const Duration(days: 30)),
        ])
          ActionChip(
            label: Text(preset.$1),
            onPressed: () => onSelected(DateTime.now().add(preset.$2)),
          ),
      ],
    );
  }
}
