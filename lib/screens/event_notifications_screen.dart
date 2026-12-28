import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../models/event_model.dart';
import '../services/event_service.dart';
import '../services/follow_service.dart';
import '../services/notification_service.dart';
import '../services/people_interaction_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/utopia_snackbar.dart';
import '../widgets/utopia_wave_button.dart';
import 'chat_screen.dart';
import 'event_certificates_screen.dart';
import 'event_details_screen.dart';
import 'notification_settings_screen.dart';
import 'user_profile_screen.dart';

class EventNotificationsScreen extends StatefulWidget {
  const EventNotificationsScreen({super.key});

  @override
  State<EventNotificationsScreen> createState() =>
      _EventNotificationsScreenState();
}

class _EventNotificationsScreenState extends State<EventNotificationsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final FollowService _followService = FollowService();
  final PeopleInteractionService _interactionService =
      PeopleInteractionService();

  List<EventModel> _endingSoon = [];
  List<EventModel> _newEvents = [];
  List<EventCertificate> _certificates = [];
  List<Map<String, dynamic>> _inAppNotifications = [];
  List<Map<String, dynamic>> _pendingFollowRequests = [];
  List<Map<String, dynamic>> _waves = [];

  Set<String> _dismissedIds = {};
  DateTime? _lastClearedAt;
  bool _isLoading = true;
  StreamSubscription? _notifSub;
  StreamSubscription? _requestsSub;
  StreamSubscription? _wavesSub;

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      animationDuration: const Duration(milliseconds: 200),
    );
    _loadDismissedAndData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _notifSub?.cancel();
    _requestsSub?.cancel();
    _wavesSub?.cancel();
    super.dispose();
  }

  Future<void> _loadDismissedAndData() async {
    _dismissedIds = await NotificationService.getDismissedNotificationIds();
    _lastClearedAt = await NotificationService.getLastNotificationsClearedAt();
    _setupSubscriptions();
    _interactionService.syncMyWavesCount();
    await _loadEventsAndCertificates();
  }

  void _setupSubscriptions() {
    if (_currentUid.isEmpty) return;

    _requestsSub?.cancel();
    _requestsSub =
        _followService.pendingRequestsStream(_currentUid).listen((requests) {
      if (mounted) {
        setState(() {
          _pendingFollowRequests = requests
              .where((r) => !NotificationService.isNotificationDismissed(
                    r['requestDocId']?.toString(),
                    dismissedIds: _dismissedIds,
                    lastClearedAt: _lastClearedAt,
                    createdAt: (r['requestCreatedAt'] as Timestamp?)?.toDate(),
                  ))
              .toList();
        });
        _syncHomeNotificationCount();
      }
    }, onError: (e) {
      debugPrint('Error listening to pending follow requests: $e');
    });

    _wavesSub?.cancel();
    _wavesSub = _interactionService.getMyWavesStream().listen((wavesList) {
      if (mounted) {
        setState(() {
          _waves = wavesList
              .where((w) => !NotificationService.isNotificationDismissed(
                    w['waveId']?.toString(),
                    dismissedIds: _dismissedIds,
                    lastClearedAt: _lastClearedAt,
                    createdAt: (w['createdAt'] as Timestamp?)?.toDate(),
                  ))
              .toList();
        });
        _syncHomeNotificationCount();
      }
    }, onError: (e) {
      debugPrint('Error listening to waves: $e');
    });

    _notifSub?.cancel();
    _notifSub = FirebaseFirestore.instance
        .collection('notifications')
        .where('recipientId', isEqualTo: _currentUid)
        .limit(30)
        .snapshots()
        .listen((snapshot) {
      if (mounted) {
        final list = snapshot.docs
            .map((d) {
              final data = Map<String, dynamic>.from(d.data());
              final rawId = data['id']?.toString();
              if (rawId == null || rawId.isEmpty) {
                data['id'] = d.id;
              }
              return data;
            })
            .where((n) => !NotificationService.isNotificationDismissed(
                  n['id']?.toString(),
                  dismissedIds: _dismissedIds,
                  lastClearedAt: _lastClearedAt,
                  createdAt: (n['createdAt'] as Timestamp?)?.toDate(),
                ))
            .toList();
        list.sort((a, b) {
          final aTime =
              (a['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now();
          final bTime =
              (b['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now();
          return bTime.compareTo(aTime);
        });
        setState(() {
          _inAppNotifications = list;
        });
        _syncHomeNotificationCount();
      }
    }, onError: (e) {
      debugPrint('Error listening to notifications: $e');
    });
  }

  Future<void> _loadEventsAndCertificates() async {
    if (_isLoading == false && mounted) {
      // Keep list visible during pull-to-refresh.
    } else if (mounted) {
      setState(() => _isLoading = true);
    }

    try {
      final results = await Future.wait([
        EventService.instance.getEndingSoonEvents(limit: 5),
        EventService.instance.getUpcomingEvents(limit: 5),
        EventService.instance.getMyCertificates(),
      ]);
      if (mounted) {
        setState(() {
          _endingSoon = (results[0] as List<EventModel>)
              .where((e) => !NotificationService.isNotificationDismissed(
                    e.id,
                    dismissedIds: _dismissedIds,
                    lastClearedAt: _lastClearedAt,
                    createdAt: e.createdAt ?? e.date,
                  ))
              .toList();
          _newEvents = (results[1] as List<EventModel>)
              .where((e) => !NotificationService.isNotificationDismissed(
                    e.id,
                    dismissedIds: _dismissedIds,
                    lastClearedAt: _lastClearedAt,
                    createdAt: e.createdAt ?? e.date,
                  ))
              .toList();
          _certificates = (results[2] as List<EventCertificate>)
              .where((c) => !NotificationService.isNotificationDismissed(
                    c.id,
                    dismissedIds: _dismissedIds,
                    lastClearedAt: _lastClearedAt,
                    createdAt: c.issuedAt,
                  ))
              .toList();
          _isLoading = false;
        });
        _syncHomeNotificationCount();
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _syncHomeNotificationCount() {
    if (!_isLoading) {
      NotificationService.inAppNotificationCountNotifier.value = _totalCount;
    }
  }

  Future<void> _dismissNotification(String notifId) async {
    if (notifId.isEmpty) return;
    HapticFeedback.selectionClick();
    _dismissedIds.add(notifId);

    if (mounted) {
      setState(() {
        _endingSoon.removeWhere((e) => e.id == notifId);
        _newEvents.removeWhere((e) => e.id == notifId);
        _certificates.removeWhere((c) => c.id == notifId);
        _inAppNotifications.removeWhere((n) => n['id'] == notifId);
        _pendingFollowRequests.removeWhere((r) => r['requestDocId'] == notifId);
        _waves.removeWhere((w) => w['waveId'] == notifId);
      });
      _syncHomeNotificationCount();
    }

    await NotificationService.dismissNotification(notifId);
  }

  Future<void> _clearAllNotifications() async {
    HapticFeedback.lightImpact();
    final List<String> allIdsToDismiss = [];

    for (final event in _endingSoon) {
      if (event.id != null) allIdsToDismiss.add(event.id!);
    }
    for (final event in _newEvents) {
      if (event.id != null) allIdsToDismiss.add(event.id!);
    }
    for (final cert in _certificates) {
      if (cert.id != null) allIdsToDismiss.add(cert.id!);
    }
    for (final n in _inAppNotifications) {
      final id = n['id']?.toString();
      if (id != null && id.isNotEmpty) allIdsToDismiss.add(id);
    }
    for (final w in _waves) {
      final id = w['waveId']?.toString();
      if (id != null && id.isNotEmpty) allIdsToDismiss.add(id);
    }
    for (final r in _pendingFollowRequests) {
      final id = r['requestDocId']?.toString();
      if (id != null && id.isNotEmpty) allIdsToDismiss.add(id);
    }

    _dismissedIds.addAll(allIdsToDismiss);
    _lastClearedAt = DateTime.now();

    if (mounted) {
      setState(() {
        _endingSoon.clear();
        _newEvents.clear();
        _certificates.clear();
        _inAppNotifications.clear();
        _waves.clear();
        _pendingFollowRequests.clear();
      });
    }

    NotificationService.inAppNotificationCountNotifier.value = 0;

    await NotificationService.clearAllNotifications(
      additionalIds: allIdsToDismiss,
    );

    if (mounted) {
      showUtopiaSnackBar(
        context,
        message: 'All notifications cleared',
        tone: UtopiaSnackBarTone.info,
      );
    }
  }

  List<Map<String, dynamic>> get _generalInAppNotifications {
    return _inAppNotifications.where((n) {
      return !NotificationService.isHiddenInAppNotificationType(
        n['type']?.toString(),
      );
    }).toList();
  }

  List<Map<String, dynamic>> get _socialInAppNotifications {
    return _generalInAppNotifications.where((n) {
      final type = (n['type'] ?? '').toString();
      return type == 'follow_accept' ||
          type == 'link_accept' ||
          type == 'chat' ||
          type == 'broadcast';
    }).toList();
  }

  int get _totalCount =>
      _pendingFollowRequests.length +
      _waves.length +
      _generalInAppNotifications.length +
      _certificates.length +
      _endingSoon.length +
      _newEvents.length;

  int get _socialCount =>
      _pendingFollowRequests.length +
      _waves.length +
      _socialInAppNotifications.length;

  int get _eventsCount =>
      _certificates.length + _endingSoon.length + _newEvents.length;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDesktop = isDesktopLayout(context);
    final canPop = Navigator.canPop(context);

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: isDesktop ? 760 : 620),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── Quiet Interceptor Header ──
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    isDesktop ? 28 : 20,
                    isDesktop ? 22 : 14,
                    14,
                    12,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (canPop) ...[
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.arrow_back_rounded),
                          color: cs.onSurface,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          tooltip: 'Back',
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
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
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: _isLoading ? null : _clearAllNotifications,
                        icon: Icon(
                          Icons.clear_all_rounded,
                          size: 17,
                          color: _totalCount > 0
                              ? cs.primary
                              : cs.onSurfaceVariant,
                        ),
                        label: Text(
                          'Clear all',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: _totalCount > 0
                              ? cs.primary
                              : cs.onSurfaceVariant,
                          backgroundColor: _totalCount > 0
                              ? cs.primaryContainer.withValues(alpha: 0.45)
                              : cs.surfaceContainer,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: M3Shapes.fullRadius,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        icon: Icon(
                          Icons.tune_rounded,
                          color: cs.onSurfaceVariant,
                          size: 21,
                        ),
                        tooltip: 'Notification Settings',
                        onPressed: () {
                          Navigator.push(
                            context,
                            buildForwardRoute(
                              const NotificationSettingsScreen(),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),

                // ── Minimal Pill Filter Track ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: _FilterPillBar(
                    controller: _tabController,
                    totalCount: _totalCount,
                    socialCount: _socialCount,
                    eventsCount: _eventsCount,
                    onSelect: (index) {
                      final animValue = _tabController.animation?.value ??
                          _tabController.index.toDouble();
                      if (_tabController.index != index ||
                          (animValue - index).abs() > 0.01) {
                        HapticFeedback.selectionClick();
                        _tabController.animateTo(
                          index,
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                        );
                      }
                    },
                  ),
                ),

                // ── Content ──
                Expanded(
                  child: _isLoading
                      ? const Center(child: M3ExpressiveShapeLoader(size: 64))
                      : TabBarView(
                          controller: _tabController,
                          children: [
                            _buildAllTab(),
                            _buildSocialTab(),
                            _buildEventsTab(),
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

  Widget _buildAllTab() {
    if (_totalCount == 0) {
      return _buildRefreshableEmptyState(
        'All caught up',
        'No new notifications right now',
      );
    }

    final generalNotifs = _generalInAppNotifications;

    return _buildNotificationList([
      if (_pendingFollowRequests.isNotEmpty) ...[
        _SectionHeader('Friend requests (${_pendingFollowRequests.length})'),
        _NotificationGroup(
          children: _pendingFollowRequests
              .map((r) => _buildFollowRequestRow(r))
              .toList(),
        ),
        const SizedBox(height: 22),
      ],
      if (_waves.isNotEmpty) ...[
        _SectionHeader('Howdies (${_waves.length})'),
        _NotificationGroup(
          children: _waves.map((w) => _buildWaveRow(w)).toList(),
        ),
        const SizedBox(height: 22),
      ],
      if (generalNotifs.isNotEmpty) ...[
        const _SectionHeader('Recent'),
        _NotificationGroup(
          children:
              generalNotifs.map((n) => _buildInAppNotificationRow(n)).toList(),
        ),
        const SizedBox(height: 22),
      ],
      if (_certificates.isNotEmpty) ...[
        const _SectionHeader('Certificates'),
        _NotificationGroup(
          children:
              _certificates.map((cert) => _buildCertificateRow(cert)).toList(),
        ),
        const SizedBox(height: 22),
      ],
      if (_endingSoon.isNotEmpty) ...[
        const _SectionHeader('Ending soon'),
        _NotificationGroup(
          children: _endingSoon
              .map((event) => _buildEventEndingSoonRow(event))
              .toList(),
        ),
        const SizedBox(height: 22),
      ],
      if (_newEvents.isNotEmpty) ...[
        const _SectionHeader('Upcoming events'),
        _NotificationGroup(
          children:
              _newEvents.map((event) => _buildNewEventRow(event)).toList(),
        ),
      ],
    ]);
  }

  Widget _buildSocialTab() {
    if (_socialCount == 0) {
      return _buildRefreshableEmptyState(
        'No social alerts',
        'Friend requests, howdies, and messages appear here',
      );
    }

    final socialNotifications = _socialInAppNotifications;

    return _buildNotificationList([
      if (_pendingFollowRequests.isNotEmpty) ...[
        _SectionHeader('Friend requests (${_pendingFollowRequests.length})'),
        _NotificationGroup(
          children: _pendingFollowRequests
              .map((r) => _buildFollowRequestRow(r))
              .toList(),
        ),
        const SizedBox(height: 22),
      ],
      if (_waves.isNotEmpty) ...[
        _SectionHeader('Howdies (${_waves.length})'),
        _NotificationGroup(
          children: _waves.map((w) => _buildWaveRow(w)).toList(),
        ),
        const SizedBox(height: 22),
      ],
      if (socialNotifications.isNotEmpty) ...[
        const _SectionHeader('Activity'),
        _NotificationGroup(
          children: socialNotifications
              .map((n) => _buildInAppNotificationRow(n))
              .toList(),
        ),
      ],
    ]);
  }

  Widget _buildEventsTab() {
    if (_eventsCount == 0) {
      return _buildRefreshableEmptyState(
        'No event alerts',
        'Event updates and certificates appear here',
      );
    }

    return _buildNotificationList([
      if (_certificates.isNotEmpty) ...[
        const _SectionHeader('Certificates'),
        _NotificationGroup(
          children:
              _certificates.map((cert) => _buildCertificateRow(cert)).toList(),
        ),
        const SizedBox(height: 22),
      ],
      if (_endingSoon.isNotEmpty) ...[
        const _SectionHeader('Ending soon'),
        _NotificationGroup(
          children: _endingSoon
              .map((event) => _buildEventEndingSoonRow(event))
              .toList(),
        ),
        const SizedBox(height: 22),
      ],
      if (_newEvents.isNotEmpty) ...[
        const _SectionHeader('Upcoming events'),
        _NotificationGroup(
          children:
              _newEvents.map((event) => _buildNewEventRow(event)).toList(),
        ),
      ],
    ]);
  }

  Widget _buildNotificationList(List<Widget> children) {
    final cs = Theme.of(context).colorScheme;
    return RefreshIndicator(
      color: cs.primary,
      backgroundColor: cs.surfaceContainer,
      onRefresh: _loadEventsAndCertificates,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 40),
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        children: children,
      ),
    );
  }

  Widget _buildRefreshableEmptyState(String title, String subtitle) {
    final cs = Theme.of(context).colorScheme;
    return RefreshIndicator(
      color: cs.primary,
      backgroundColor: cs.surfaceContainer,
      onRefresh: _loadEventsAndCertificates,
      child: LayoutBuilder(
        builder: (context, constraints) => ListView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          children: [
            SizedBox(
              height: constraints.maxHeight,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: cs.surfaceContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.notifications_none_rounded,
                          size: 26,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        title,
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _wrapDismissible({
    required String id,
    required Widget child,
  }) {
    if (id.isEmpty) return child;
    final cs = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey('notif_$id'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => _dismissNotification(id),
      background: Container(
        color: cs.errorContainer.withValues(alpha: 0.45),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: Icon(
          Icons.delete_outline_rounded,
          color: cs.error,
          size: 20,
        ),
      ),
      child: child,
    );
  }

  Widget _buildDismissButton(String id) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      icon: Icon(
        Icons.close_rounded,
        color: cs.onSurfaceVariant.withValues(alpha: 0.55),
        size: 18,
      ),
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      splashRadius: 16,
      tooltip: 'Dismiss',
      onPressed: () => _dismissNotification(id),
    );
  }

  void _openProfile({
    required String uid,
    required String displayName,
    String email = '',
    String? photoUrl,
  }) {
    if (uid.isEmpty) return;
    Navigator.push(
      context,
      buildForwardRoute(
        UserProfileScreen(
          uid: uid,
          displayName: displayName,
          email: email,
          photoUrl: photoUrl,
        ),
      ),
    );
  }

  // ── Follow / Link Request Row ──
  Widget _buildFollowRequestRow(Map<String, dynamic> request) {
    final cs = Theme.of(context).colorScheme;
    final docId = (request['requestDocId'] ?? '').toString();
    final uid = (request['uid'] ?? '').toString();
    final displayName = UtopiaApp.sanitizeDisplayName(
      (request['displayName'] ?? 'Student').toString(),
    );
    final email = (request['email'] ?? '').toString();
    final photoUrl = (request['photoUrl'] ?? request['photoURL'])?.toString();
    final branch =
        (request['branch'] ?? request['department'] ?? '').toString().trim();

    return _wrapDismissible(
      id: docId,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: uid.isNotEmpty
              ? () => _openProfile(
                    uid: uid,
                    displayName: displayName,
                    email: email,
                    photoUrl: photoUrl,
                  )
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: cs.primaryContainer,
                  backgroundImage: (photoUrl != null && photoUrl.isNotEmpty)
                      ? CachedNetworkImageProvider(photoUrl)
                      : null,
                  child: (photoUrl == null || photoUrl.isEmpty)
                      ? Text(
                          displayName.isNotEmpty
                              ? displayName[0].toUpperCase()
                              : 'S',
                          style: GoogleFonts.inter(
                            color: cs.onPrimaryContainer,
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        branch.isNotEmpty && branch.toLowerCase() != 'student'
                            ? 'Friend request · $branch'
                            : 'Sent a friend request',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: () async {
                    HapticFeedback.lightImpact();
                    await _followService.acceptRequest(docId);
                    await _dismissNotification(docId);
                    if (mounted) {
                      showUtopiaSnackBar(
                        context,
                        message: 'You and $displayName are now friends',
                        tone: UtopiaSnackBarTone.success,
                      );
                    }
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    elevation: 0,
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: M3Shapes.fullRadius,
                    ),
                  ),
                  child: Text(
                    'Friend',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                IconButton(
                  icon: Icon(
                    Icons.close_rounded,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                    size: 18,
                  ),
                  padding: const EdgeInsets.all(6),
                  constraints:
                      const BoxConstraints(minWidth: 30, minHeight: 30),
                  splashRadius: 16,
                  tooltip: 'Decline',
                  onPressed: () async {
                    await _followService.declineRequest(docId);
                    await _dismissNotification(docId);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Wave Row ──
  Widget _buildWaveRow(Map<String, dynamic> wave) {
    final cs = Theme.of(context).colorScheme;
    final waveId = (wave['waveId'] ?? '').toString();
    final senderId = (wave['senderId'] ?? '').toString();
    final senderName = UtopiaApp.sanitizeDisplayName(
      (wave['senderName'] ?? 'A student').toString(),
    );
    final photoUrl = wave['senderPhotoUrl']?.toString();
    final isReply = wave['isReply'] == true;
    final replied = wave['replied'] == true;

    return _wrapDismissible(
      id: waveId,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: senderId.isNotEmpty
              ? () => _openProfile(
                    uid: senderId,
                    displayName: senderName,
                    photoUrl: photoUrl,
                  )
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: cs.primaryContainer,
                  backgroundImage: (photoUrl != null && photoUrl.isNotEmpty)
                      ? CachedNetworkImageProvider(photoUrl)
                      : null,
                  child: (photoUrl == null || photoUrl.isEmpty)
                      ? Icon(
                          Icons.waving_hand_outlined,
                          size: 18,
                          color: cs.onPrimaryContainer,
                        )
                      : null,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        senderName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isReply
                            ? "Howdy'd back at you"
                            : (replied
                                ? "You howdy'd back"
                                : 'Sent you a Howdy'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (!isReply && !replied)
                  UtopiaWaveButton(
                    variant: WaveButtonVariant.pill,
                    isReply: true,
                    label: 'Howdy back',
                    wavedLabel: "Howdy'd",
                    hasWaved: false,
                    onWave: () async {
                      await _interactionService.sendWave(
                        senderId,
                        isReply: true,
                        replyToWaveId: waveId,
                      );
                      await _dismissNotification(waveId);
                      if (mounted) {
                        showUtopiaSnackBar(
                          context,
                          message: "Howdy'd back at $senderName",
                          tone: UtopiaSnackBarTone.success,
                        );
                      }
                    },
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    child: Text(
                      "Howdy'd",
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(width: 2),
                _buildDismissButton(waveId),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── In-App Notification Row ──
  Widget _buildInAppNotificationRow(Map<String, dynamic> notif) {
    final cs = Theme.of(context).colorScheme;
    final id = (notif['id'] ?? '').toString();
    final rawTitle = (notif['title'] ?? 'Notification').toString().trim();
    var cleanTitle = rawTitle.replaceAll('👤', '').trim();
    if (cleanTitle.isEmpty) cleanTitle = 'Notification';

    final body = (notif['body'] ?? '').toString().trim();
    final type = (notif['type'] ?? 'general').toString();
    final senderId = (notif['senderId'] ?? '').toString();
    final senderName = UtopiaApp.sanitizeDisplayName(
      (notif['senderName'] ?? cleanTitle).toString(),
    );
    final photoUrl = notif['senderPhotoUrl']?.toString();
    final email = (notif['senderEmail'] ?? '').toString();

    IconData icon = Icons.notifications_none_rounded;
    Color iconColor = cs.onSurfaceVariant;
    VoidCallback? onTap;

    if (type == 'follow_accept' || type == 'link_accept' || type == 'chat') {
      icon = (type == 'follow_accept' || type == 'link_accept')
          ? Icons.people_outline_rounded
          : Icons.chat_bubble_outline_rounded;
      iconColor = cs.primary;
      onTap = () async {
        if (senderId.isNotEmpty) {
          var userEmail = email;
          var userDisplayName = senderName;
          var userPhoto = photoUrl;
          if (userEmail.isEmpty) {
            try {
              final doc = await FirebaseFirestore.instance
                  .collection('users')
                  .doc(senderId)
                  .get();
              final data = doc.data();
              if (data != null) {
                userEmail = (data['email'] ?? '').toString();
                userDisplayName = UtopiaApp.sanitizeDisplayName(
                  (data['displayName'] ?? senderName).toString(),
                );
                userPhoto = data['photoUrl']?.toString();
              }
            } catch (_) {}
          }
          if (mounted) {
            Navigator.push(
              context,
              buildForwardRoute(
                ChatScreen(
                  otherUserId: senderId,
                  displayName: userDisplayName,
                  email: userEmail,
                  photoUrl: userPhoto,
                ),
              ),
            );
          }
        }
      };
    } else if (type == 'broadcast') {
      icon = Icons.campaign_outlined;
      iconColor = cs.primary;
    } else if (type == 'event' || type == 'certificate') {
      icon = Icons.workspace_premium_outlined;
      iconColor = cs.primary;
    }

    return _wrapDismissible(
      id: id,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: iconColor, size: 19),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        cleanTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: cs.onSurface,
                        ),
                      ),
                      if (body.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          body,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                            height: 1.3,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (onTap != null) ...[
                  const SizedBox(width: 6),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                  ),
                ],
                const SizedBox(width: 2),
                _buildDismissButton(id),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Certificate Row ──
  Widget _buildCertificateRow(EventCertificate cert) {
    final cs = Theme.of(context).colorScheme;
    final id = cert.id ?? '';

    return _wrapDismissible(
      id: id,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.push(
              context,
              buildForwardRoute(const EventCertificatesScreen()),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.workspace_premium_outlined,
                    color: cs.primary,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Certificate awarded',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        cert.eventTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.tonal(
                  onPressed: () {
                    Navigator.push(
                      context,
                      buildForwardRoute(const EventCertificatesScreen()),
                    );
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.surfaceContainerHigh,
                    foregroundColor: cs.onSurface,
                    elevation: 0,
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: M3Shapes.fullRadius,
                    ),
                  ),
                  child: Text(
                    'View',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                _buildDismissButton(id),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Event Ending Soon Row ──
  Widget _buildEventEndingSoonRow(EventModel event) {
    final cs = Theme.of(context).colorScheme;
    final id = event.id ?? '';

    return _wrapDismissible(
      id: id,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.push(
              context,
              buildForwardRoute(EventDetailsScreen(event: event)),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: cs.errorContainer.withValues(alpha: 0.45),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.schedule_rounded,
                    color: cs.error,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        event.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Registration closes ${_formatDate(event.registrationDeadline ?? event.date)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                _buildDismissButton(id),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── New Event Row ──
  Widget _buildNewEventRow(EventModel event) {
    final cs = Theme.of(context).colorScheme;
    final id = event.id ?? '';
    final conductor =
        event.conductedBy.isNotEmpty ? event.conductedBy : event.organizerName;

    return _wrapDismissible(
      id: id,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.push(
              context,
              buildForwardRoute(EventDetailsScreen(event: event)),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.event_outlined,
                    color: cs.primary,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        event.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        conductor.isNotEmpty
                            ? '$conductor · ${_formatDate(event.date)}'
                            : _formatDate(event.date),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                _buildDismissButton(id),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatDate(DateTime d) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }
}

class _FilterPillBar extends StatelessWidget {
  final TabController controller;
  final int totalCount;
  final int socialCount;
  final int eventsCount;
  final ValueChanged<int> onSelect;

  const _FilterPillBar({
    required this.controller,
    required this.totalCount,
    required this.socialCount,
    required this.eventsCount,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tabs = [
      totalCount > 0 ? 'All · $totalCount' : 'All',
      socialCount > 0 ? 'Social · $socialCount' : 'Social',
      eventsCount > 0 ? 'Events · $eventsCount' : 'Events',
    ];
    final Listenable animation = controller.animation ?? controller;

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: M3Shapes.fullRadius,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pillWidth = constraints.maxWidth / tabs.length;

          return AnimatedBuilder(
            animation: animation,
            builder: (context, _) {
              final rawValue = controller.animation?.value ??
                  controller.index.toDouble();
              final animValue =
                  rawValue.clamp(0.0, (tabs.length - 1).toDouble());

              return Stack(
                children: [
                  PositionedDirectional(
                    start: animValue * pillWidth,
                    top: 0,
                    bottom: 0,
                    width: pillWidth,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: cs.primary,
                        borderRadius: M3Shapes.fullRadius,
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < tabs.length; i++)
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onSelect(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 8,
                                horizontal: 6,
                              ),
                              child: Center(
                                child: Builder(
                                  builder: (context) {
                                    final t = (1.0 - (animValue - i).abs())
                                        .clamp(0.0, 1.0);
                                    return Text(
                                      tabs[i],
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        fontWeight: t >= 0.5
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                        color: Color.lerp(
                                          cs.onSurfaceVariant,
                                          cs.onPrimary,
                                          t,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          );
        },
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

class _NotificationGroup extends StatelessWidget {
  final List<Widget> children;

  const _NotificationGroup({required this.children});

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
                indent: 70,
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
