import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../services/follow_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';
import 'user_profile_screen.dart';

class FollowRequestsScreen extends StatefulWidget {
  const FollowRequestsScreen({super.key, required this.currentUid});
  final String currentUid;

  @override
  State<FollowRequestsScreen> createState() => _FollowRequestsScreenState();
}

class _FollowRequestsScreenState extends State<FollowRequestsScreen> {
  final FollowService _followService = FollowService();
  late Stream<List<Map<String, dynamic>>> _requestsStream;

  @override
  void initState() {
    super.initState();
    _requestsStream = _followService.pendingRequestsStream(widget.currentUid);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerLowest,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.6),
          child: Divider(
            height: 0.6,
            thickness: 0.6,
            color: cs.outlineVariant.withValues(alpha: 0.3),
          ),
        ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Link requests',
          style: GoogleFonts.inter(
            color: cs.onSurface,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _requestsStream,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
            return const _RequestsSkeleton();
          }

          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.wifi_off_rounded, size: 40, color: cs.error),
                    const SizedBox(height: 14),
                    Text(
                      'Could not load requests',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.tonal(
                      onPressed: () => setState(() {
                        _requestsStream = _followService.pendingRequestsStream(
                          widget.currentUid,
                        );
                      }),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }

          final requests = snap.data ?? [];

          if (requests.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: cs.surfaceContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.link_off_rounded,
                        size: 28,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'No link requests',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'When someone sends you a link request, it will appear here.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.separated(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: requests.length,
            separatorBuilder: (_, _) => Divider(
              color: cs.outlineVariant.withValues(alpha: 0.2),
              height: 1,
              thickness: 0.5,
              indent: 80,
              endIndent: 20,
            ),
            itemBuilder: (context, index) {
              final req = requests[index];
              return _RequestRow(
                key: ValueKey('req-${req['requestDocId'] ?? req['uid']}'),
                request: req,
                followService: _followService,
              );
            },
          );
        },
      ),
    );
  }
}

class _RequestRow extends StatefulWidget {
  const _RequestRow({
    super.key,
    required this.request,
    required this.followService,
  });

  final Map<String, dynamic> request;
  final FollowService followService;

  @override
  State<_RequestRow> createState() => _RequestRowState();
}

class _RequestRowState extends State<_RequestRow> {
  bool _accepting = false;
  bool _declining = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final uid = (widget.request['uid'] ?? '').toString();
    final displayName = UtopiaApp.sanitizeDisplayName(
      (widget.request['displayName'] ?? 'Student').toString(),
    );
    final email = (widget.request['email'] ?? '').toString();
    final photoUrl = widget.request['photoUrl']?.toString();
    final bio = (widget.request['bio'] ?? '').toString().trim();
    final branch = (widget.request['branch'] ?? '').toString().trim();
    final subtitle = bio.isNotEmpty ? bio : branch;
    final requestDocId = (widget.request['requestDocId'] ?? '').toString();
    final roleBadge = RoleBadge.fromUserData(widget.request, size: 14);

    return InkWell(
      onTap: () {
        Navigator.of(context).push(
          buildForwardRoute(
            UserProfileScreen(
              uid: uid,
              displayName: displayName,
              email: email,
              photoUrl: photoUrl,
            ),
          ),
        );
      },
      splashColor: cs.primary.withValues(alpha: 0.05),
      highlightColor: cs.primary.withValues(alpha: 0.03),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: cs.primaryContainer,
              backgroundImage: photoUrl != null && photoUrl.isNotEmpty
                  ? CachedNetworkImageProvider(photoUrl)
                  : null,
              child: photoUrl == null || photoUrl.isEmpty
                  ? Text(
                      displayName.isEmpty ? 'U' : displayName[0].toUpperCase(),
                      style: GoogleFonts.inter(
                        color: cs.onPrimaryContainer,
                        fontSize: 16,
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
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (roleBadge is! SizedBox) ...[
                        const SizedBox(width: 4),
                        roleBadge,
                      ],
                    ],
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12.5,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            _ActionButton(
              label: 'Accept',
              color: cs.primary,
              fg: cs.onPrimary,
              loading: _accepting,
              onTap: () async {
                if (_accepting || _declining || requestDocId.isEmpty) return;
                HapticFeedback.lightImpact();
                setState(() => _accepting = true);
                try {
                  await widget.followService.acceptRequest(requestDocId);
                  if (context.mounted) {
                    showUtopiaSnackBar(
                      context,
                      message: 'Linked up with $displayName',
                      tone: UtopiaSnackBarTone.success,
                    );
                  }
                } finally {
                  if (mounted) setState(() => _accepting = false);
                }
              },
            ),
            const SizedBox(width: 8),
            _ActionButton(
              label: 'Decline',
              color: cs.surfaceContainerHigh,
              fg: cs.onSurfaceVariant,
              loading: _declining,
              onTap: () async {
                if (_accepting || _declining || requestDocId.isEmpty) return;
                HapticFeedback.selectionClick();
                setState(() => _declining = true);
                try {
                  await widget.followService.declineRequest(requestDocId);
                } finally {
                  if (mounted) setState(() => _declining = false);
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.color,
    required this.fg,
    required this.loading,
    required this.onTap,
  });

  final String label;
  final Color color;
  final Color fg;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: M3Shapes.fullRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: loading
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                )
              : Text(
                  label,
                  style: GoogleFonts.inter(
                    color: fg,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }
}

class _RequestsSkeleton extends StatelessWidget {
  const _RequestsSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: 6,
      itemBuilder: (_, _) => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            SkeletonBox(height: 48, width: 48, radius: 24),
            SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(height: 14, width: 130, radius: 7),
                  SizedBox(height: 8),
                  SkeletonBox(height: 11, width: 180, radius: 6),
                ],
              ),
            ),
            SizedBox(width: 10),
            SkeletonBox(height: 32, width: 68, radius: 16),
            SizedBox(width: 8),
            SkeletonBox(height: 32, width: 64, radius: 16),
          ],
        ),
      ),
    );
  }
}

/// LinkRequestsScreen alias
typedef LinkRequestsScreen = FollowRequestsScreen;
