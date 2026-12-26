import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'role_service.dart';

enum AccountAccessStatus {
  active,
  suspended,
  banned,
}

class UserModerationState {
  final AccountAccessStatus accountStatus;
  final DateTime? suspendedUntil;
  final String banReason;
  final DateTime? bannedAt;
  final String? bannedBy;

  final bool academicsUploadBanned;
  final DateTime? academicsUploadBannedUntil;
  final String academicsUploadBanReason;

  final bool campusChatBanned;
  final DateTime? campusChatBannedUntil;
  final String campusChatBanReason;

  final bool isSuperUser;
  final AppUserRole role;
  final bool moderatorVerified;
  final DateTime? moderatorExpiresAt;
  final DateTime? lastModeratorActivityAt;
  final String verifiedRollNo;
  final String moderatorMethod;
  final String revokedReason;

  const UserModerationState({
    this.accountStatus = AccountAccessStatus.active,
    this.suspendedUntil,
    this.banReason = '',
    this.bannedAt,
    this.bannedBy,
    this.academicsUploadBanned = false,
    this.academicsUploadBannedUntil,
    this.academicsUploadBanReason = '',
    this.campusChatBanned = false,
    this.campusChatBannedUntil,
    this.campusChatBanReason = '',
    this.isSuperUser = false,
    this.role = AppUserRole.user,
    this.moderatorVerified = false,
    this.moderatorExpiresAt,
    this.lastModeratorActivityAt,
    this.verifiedRollNo = '',
    this.moderatorMethod = '',
    this.revokedReason = '',
  });

  static const empty = UserModerationState();

  static DateTime? _parseTimestamp(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
    if (raw is String) return DateTime.tryParse(raw);
    return null;
  }

  factory UserModerationState.fromMap(Map<String, dynamic>? data) {
    if (data == null) return empty;

    final effectiveRole = RoleService.parseRoleFromUserData(data);
    final rawRole = (data['role'] ?? '').toString().trim().toLowerCase();
    final isSuper = effectiveRole == AppUserRole.superuser;

    final rawStatus =
        (data['accountStatus'] ?? '').toString().trim().toLowerCase();
    final suspendedUntil = _parseTimestamp(data['suspendedUntil']);

    AccountAccessStatus status;
    if (rawStatus == 'banned' || data['isBanned'] == true) {
      status = AccountAccessStatus.banned;
    } else if (rawStatus == 'suspended' && suspendedUntil != null) {
      status = AccountAccessStatus.suspended;
    } else {
      status = AccountAccessStatus.active;
    }

    return UserModerationState(
      accountStatus: status,
      suspendedUntil: suspendedUntil,
      banReason: (data['banReason'] ?? '').toString().trim(),
      bannedAt: _parseTimestamp(data['bannedAt']),
      bannedBy: (data['bannedBy'] as String?)?.trim(),
      academicsUploadBanned: data['academicsUploadBanned'] == true,
      academicsUploadBannedUntil:
          _parseTimestamp(data['academicsUploadBannedUntil']),
      academicsUploadBanReason:
          (data['academicsUploadBanReason'] ?? '').toString().trim(),
      campusChatBanned: data['campusChatBanned'] == true,
      campusChatBannedUntil: _parseTimestamp(data['campusChatBannedUntil']),
      campusChatBanReason:
          (data['campusChatBanReason'] ?? '').toString().trim(),
      isSuperUser: isSuper,
      role: effectiveRole,
      moderatorVerified: rawRole == 'moderator' &&
          data['moderatorVerified'] != false &&
          effectiveRole == AppUserRole.moderator,
      moderatorExpiresAt: _parseTimestamp(data['moderatorExpiresAt']),
      lastModeratorActivityAt: _parseTimestamp(data['lastModeratorActivityAt']),
      verifiedRollNo: (data['verifiedRollNo'] ?? '').toString().trim(),
      moderatorMethod: (data['moderatorMethod'] ?? '').toString().trim(),
      revokedReason: (data['revokedReason'] ?? '').toString().trim(),
    );
  }

  /// True when the account is permanently banned.
  bool get isPermanentlyBanned =>
      !isSuperUser && accountStatus == AccountAccessStatus.banned;

  /// True when the account has an active (non-expired) temporary suspension.
  bool get isTemporarilySuspended =>
      !isSuperUser &&
      accountStatus == AccountAccessStatus.suspended &&
      suspendedUntil != null &&
      suspendedUntil!.isAfter(DateTime.now());

  /// True when the user should be locked out of the app.
  bool get isAccountBlocked => isPermanentlyBanned || isTemporarilySuspended;

  /// True when the user is currently restricted from uploading to Academics.
  bool get isAcademicsUploadRestricted {
    if (isSuperUser) return false;
    if (!academicsUploadBanned) return false;
    if (academicsUploadBannedUntil == null) return true;
    return academicsUploadBannedUntil!.isAfter(DateTime.now());
  }

  /// True when the user is currently banned from Campus Chat.
  bool get isCampusChatRestricted {
    if (isSuperUser) return false;
    if (!campusChatBanned) return false;
    if (campusChatBannedUntil == null) return true;
    return campusChatBannedUntil!.isAfter(DateTime.now());
  }

  /// True when the user is Level 1 Superuser or Level 2 Admin.
  bool get isAdminOrAbove =>
      role == AppUserRole.superuser || role == AppUserRole.admin;

  /// True when the user has an active, verified Level 3 Moderator status.
  bool get isModeratorActive =>
      role == AppUserRole.moderator &&
      moderatorVerified &&
      (moderatorExpiresAt == null ||
          moderatorExpiresAt!.isAfter(DateTime.now()));

  /// True when the user can upload to Academics (Level 1/2 OR verified Level 3,
  /// and not banned or upload-restricted).
  bool get canUploadAcademics =>
      !isAccountBlocked &&
      !isAcademicsUploadRestricted &&
      (isAdminOrAbove || isModeratorActive);

  /// True when the user is otherwise in good standing, just missing Moderator verification.
  bool get needsModeratorVerification =>
      !isAccountBlocked && !isAcademicsUploadRestricted && !canUploadAcademics;

  bool get hasAnyActiveRestriction =>
      isAccountBlocked || isAcademicsUploadRestricted || isCampusChatRestricted;

  String get accountStatusLabel {
    if (isPermanentlyBanned) return 'Permanently Banned';
    if (isTemporarilySuspended) return 'Suspended';
    return 'Active';
  }
}

class ModeratedUserSummary {
  final String uid;
  final String displayName;
  final String email;
  final String rollNumber;
  final String universityId;
  final String? photoUrl;
  final DateTime? lastSeen;
  final UserModerationState moderation;

  const ModeratedUserSummary({
    required this.uid,
    required this.displayName,
    required this.email,
    required this.rollNumber,
    required this.universityId,
    required this.photoUrl,
    required this.lastSeen,
    required this.moderation,
  });

  factory ModeratedUserSummary.fromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    final rawName = (data['displayName'] ?? data['name'] ?? '').toString().trim();
    final email = (data['email'] ?? '').toString().trim();
    final roll = (data['rollNumber'] ?? data['roll'] ?? '').toString().trim();
    final uni = (data['selectedUniversityId'] ??
            data['universityId'] ??
            data['university'] ??
            '')
        .toString()
        .trim();
    final photo = (data['photoUrl'] ?? data['photoURL'])?.toString().trim();

    return ModeratedUserSummary(
      uid: doc.id,
      displayName: rawName.isNotEmpty
          ? rawName
          : (email.isNotEmpty ? email.split('@').first : 'Student'),
      email: email,
      rollNumber: roll,
      universityId: uni,
      photoUrl: (photo != null && photo.isNotEmpty) ? photo : null,
      lastSeen: UserModerationState._parseTimestamp(data['lastSeen']),
      moderation: UserModerationState.fromMap(data),
    );
  }
}

class UserReportRecord {
  final String id;
  final String reportedUid;
  final String reportedName;
  final String reportedEmail;
  final String reportedRollNumber;
  final String reportedUniversityId;
  final String? reportedPhotoUrl;
  final String reporterUid;
  final String reporterName;
  final String reason;
  final String details;
  final String status; // 'open', 'resolved', 'dismissed'
  final DateTime? createdAt;
  final DateTime? reviewedAt;
  final String? reviewedBy;
  final String resolutionNote;

  const UserReportRecord({
    required this.id,
    required this.reportedUid,
    required this.reportedName,
    required this.reportedEmail,
    required this.reportedRollNumber,
    required this.reportedUniversityId,
    required this.reportedPhotoUrl,
    required this.reporterUid,
    required this.reporterName,
    required this.reason,
    required this.details,
    required this.status,
    required this.createdAt,
    required this.reviewedAt,
    required this.reviewedBy,
    required this.resolutionNote,
  });

  bool get isOpen => status == 'open';

  factory UserReportRecord.fromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    final photo = (data['reportedPhotoUrl'] ?? '').toString().trim();
    return UserReportRecord(
      id: doc.id,
      reportedUid: (data['reportedUid'] ?? '').toString().trim(),
      reportedName: (data['reportedName'] ?? 'Student').toString().trim(),
      reportedEmail: (data['reportedEmail'] ?? '').toString().trim(),
      reportedRollNumber: (data['reportedRollNumber'] ?? '').toString().trim(),
      reportedUniversityId:
          (data['reportedUniversityId'] ?? '').toString().trim(),
      reportedPhotoUrl: photo.isNotEmpty ? photo : null,
      reporterUid: (data['reporterUid'] ?? '').toString().trim(),
      reporterName: (data['reporterName'] ?? 'Student').toString().trim(),
      reason: (data['reason'] ?? 'Other').toString().trim(),
      details: (data['details'] ?? '').toString().trim(),
      status: (data['status'] ?? 'open').toString().trim().toLowerCase(),
      createdAt: UserModerationState._parseTimestamp(data['createdAt']),
      reviewedAt: UserModerationState._parseTimestamp(data['reviewedAt']),
      reviewedBy: (data['reviewedBy'] as String?)?.trim(),
      resolutionNote: (data['resolutionNote'] ?? '').toString().trim(),
    );
  }
}

class ModerationService {
  ModerationService._();
  static final ModerationService instance = ModerationService._();

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  UserModerationState _cachedCurrentState = UserModerationState.empty;
  String? _cachedUid;

  UserModerationState get currentCachedState => _cachedCurrentState;

  void updateCachedState(String uid, Map<String, dynamic>? data) {
    _cachedUid = uid;
    _cachedCurrentState = UserModerationState.fromMap(data);
  }

  void clearCache() {
    _cachedUid = null;
    _cachedCurrentState = UserModerationState.empty;
  }

  /// Real-time stream of the signed-in user's moderation state.
  Stream<UserModerationState> streamCurrentUserModeration() {
    final user = _auth.currentUser;
    if (user == null) {
      return Stream.value(UserModerationState.empty);
    }
    return _firestore
        .collection('users')
        .doc(user.uid)
        .snapshots()
        .map((snap) {
      final state = UserModerationState.fromMap(snap.data());
      _cachedUid = user.uid;
      _cachedCurrentState = state;
      return state;
    });
  }

  /// Fetches the latest moderation state for the current user from Firestore.
  Future<UserModerationState> fetchCurrentUserModeration({
    bool forceServer = false,
  }) async {
    final user = _auth.currentUser;
    if (user == null) return UserModerationState.empty;
    try {
      final snap = await _firestore
          .collection('users')
          .doc(user.uid)
          .get(forceServer ? const GetOptions(source: Source.server) : null);
      final state = UserModerationState.fromMap(snap.data());
      _cachedUid = user.uid;
      _cachedCurrentState = state;
      return state;
    } catch (e) {
      debugPrint('ModerationService: failed to fetch current state: $e');
      if (_cachedUid == user.uid) return _cachedCurrentState;
      return UserModerationState.empty;
    }
  }

  /// Fetches all users for Super / Admin Controls management (no 250-user cap
  /// and includes accounts missing `lastSeen`).
  Future<List<ModeratedUserSummary>> fetchUsers({
    int? limit,
    bool forceServer = false,
  }) async {
    Query<Map<String, dynamic>> query = _firestore.collection('users');
    if (limit != null && limit > 0) {
      query = query.limit(limit);
    }
    QuerySnapshot<Map<String, dynamic>> snap;
    if (forceServer) {
      try {
        snap = await query.get(const GetOptions(source: Source.server));
      } catch (_) {
        snap = await query.get();
      }
    } else {
      snap = await query.get();
    }
    final list = snap.docs.map(ModeratedUserSummary.fromDoc).toList();
    list.sort((a, b) {
      final aSeen = a.lastSeen ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bSeen = b.lastSeen ?? DateTime.fromMillisecondsSinceEpoch(0);
      final cmp = bSeen.compareTo(aSeen);
      if (cmp != 0) return cmp;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return list;
  }

  /// Searches for a user by exact UID or case-insensitive substring across loaded users.
  Future<ModeratedUserSummary?> fetchUserByUid(
    String uid, {
    bool forceServer = false,
  }) async {
    final clean = uid.trim();
    if (clean.isEmpty) return null;
    final docRef = _firestore.collection('users').doc(clean);
    DocumentSnapshot<Map<String, dynamic>> doc;
    if (forceServer) {
      try {
        doc = await docRef.get(const GetOptions(source: Source.server));
      } catch (_) {
        doc = await docRef.get();
      }
    } else {
      doc = await docRef.get();
    }
    if (!doc.exists) return null;
    return ModeratedUserSummary.fromDoc(doc);
  }

  /// Streams users who currently have any ban/suspension/restriction flag set.
  Stream<int> streamRestrictedUsersCount() {
    return _firestore.collection('users').snapshots().map((snap) {
      int count = 0;
      for (final doc in snap.docs) {
        final state = UserModerationState.fromMap(doc.data());
        if (state.hasAnyActiveRestriction) count++;
      }
      return count;
    });
  }

  /// Streams the live count of users currently muted/banned in Campus Chat.
  Stream<int> streamChatRestrictedUsersCount() {
    return _firestore.collection('users').snapshots().map((snap) {
      int count = 0;
      for (final doc in snap.docs) {
        final state = UserModerationState.fromMap(doc.data());
        if (state.isCampusChatRestricted) count++;
      }
      return count;
    });
  }

  /// Streams live list of all users for moderation screens.
  Stream<List<ModeratedUserSummary>> streamAllUsers() {
    return _firestore.collection('users').snapshots().map((snap) {
      final list = snap.docs.map(ModeratedUserSummary.fromDoc).toList();
      list.sort((a, b) {
        final aRestricted = a.moderation.isCampusChatRestricted ? 0 : 1;
        final bRestricted = b.moderation.isCampusChatRestricted ? 0 : 1;
        if (aRestricted != bRestricted) return aRestricted.compareTo(bRestricted);
        final aSeen = a.lastSeen ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bSeen = b.lastSeen ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bSeen.compareTo(aSeen);
      });
      return list;
    });
  }

  /// Updates moderation flags for [targetUid] atomically.
  /// Set [includeAccountAccess] to false for Level 2 Admins, whose Firestore
  /// security rules only permit modifying upload/chat restriction fields.
  Future<void> updateUserModeration({
    required String targetUid,
    bool includeAccountAccess = true,
    required AccountAccessStatus accountStatus,
    DateTime? suspendedUntil,
    String banReason = '',
    required bool academicsUploadBanned,
    DateTime? academicsUploadBannedUntil,
    String academicsUploadBanReason = '',
    required bool campusChatBanned,
    DateTime? campusChatBannedUntil,
    String campusChatBanReason = '',
  }) async {
    final adminUid = _auth.currentUser?.uid;
    if (adminUid == null || adminUid.isEmpty) {
      throw StateError('Must be signed in as admin or superuser.');
    }
    if (targetUid == adminUid) {
      throw StateError('You cannot apply restrictions to your own account.');
    }

    if (includeAccountAccess &&
        accountStatus == AccountAccessStatus.suspended &&
        (suspendedUntil == null || !suspendedUntil.isAfter(DateTime.now()))) {
      throw ArgumentError('Temporary suspension requires a future end date.');
    }

    final payload = <String, dynamic>{
      if (includeAccountAccess) ...{
        'accountStatus': accountStatus.name,
        'isBanned': accountStatus == AccountAccessStatus.banned,
        'banType': accountStatus == AccountAccessStatus.active
            ? 'none'
            : (accountStatus == AccountAccessStatus.banned
                ? 'permanent'
                : 'temporary'),
        'suspendedUntil': accountStatus == AccountAccessStatus.suspended &&
                suspendedUntil != null
            ? Timestamp.fromDate(suspendedUntil)
            : null,
        'banReason': accountStatus == AccountAccessStatus.active
            ? ''
            : banReason.trim(),
        'bannedAt': accountStatus == AccountAccessStatus.active
            ? null
            : FieldValue.serverTimestamp(),
        'bannedBy': accountStatus == AccountAccessStatus.active ? null : adminUid,
      },
      'academicsUploadBanned': academicsUploadBanned,
      'academicsUploadBannedUntil':
          academicsUploadBanned && academicsUploadBannedUntil != null
              ? Timestamp.fromDate(academicsUploadBannedUntil)
              : null,
      'academicsUploadBanReason':
          academicsUploadBanned ? academicsUploadBanReason.trim() : '',
      'campusChatBanned': campusChatBanned,
      'campusChatBannedUntil':
          campusChatBanned && campusChatBannedUntil != null
              ? Timestamp.fromDate(campusChatBannedUntil)
              : null,
      'campusChatBanReason':
          campusChatBanned ? campusChatBanReason.trim() : '',
      'moderatedAt': FieldValue.serverTimestamp(),
      'moderatedBy': adminUid,
    };

    await _firestore
        .collection('users')
        .doc(targetUid)
        .set(payload, SetOptions(merge: true));
  }

  /// Quick helper to ban/unban a user from Campus Chat (e.g., from chat moderation).
  Future<void> setCampusChatBan({
    required String targetUid,
    required bool banned,
    DateTime? bannedUntil,
    String reason = '',
  }) async {
    final adminUid = _auth.currentUser?.uid;
    if (adminUid == null || adminUid.isEmpty) {
      throw StateError('Must be signed in as admin or superuser.');
    }
    if (targetUid == adminUid) {
      throw StateError('You cannot ban yourself from Campus Chat.');
    }

    await _firestore.collection('users').doc(targetUid).set({
      'campusChatBanned': banned,
      'campusChatBannedUntil':
          banned && bannedUntil != null ? Timestamp.fromDate(bannedUntil) : null,
      'campusChatBanReason': banned ? reason.trim() : '',
      'moderatedAt': FieldValue.serverTimestamp(),
      'moderatedBy': adminUid,
    }, SetOptions(merge: true));
  }

  static const String userReportsCollection = 'user_reports';

  /// Returns true when the current user already has an open report for [reportedUid].
  Future<bool> hasOpenUserReport(String reportedUid) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty || reportedUid.isEmpty) return false;
    try {
      final snap = await _firestore
          .collection(userReportsCollection)
          .where('reporterUid', isEqualTo: uid)
          .get();
      for (final doc in snap.docs) {
        final data = doc.data();
        if ((data['reportedUid'] ?? '') == reportedUid &&
            (data['status'] ?? 'open') == 'open') {
          return true;
        }
      }
    } catch (e) {
      debugPrint('ModerationService.hasOpenUserReport error: $e');
    }
    return false;
  }

  /// Submits a profile report from the signed-in user against [reportedUid].
  /// Returns `true` if a new report was created, `false` if already reported.
  Future<bool> submitUserReport({
    required String reportedUid,
    required String reportedName,
    String reportedEmail = '',
    String reportedRollNumber = '',
    String reportedUniversityId = '',
    String? reportedPhotoUrl,
    required String reason,
    String details = '',
  }) async {
    final user = _auth.currentUser;
    if (user == null || user.uid.isEmpty) {
      throw StateError('Please sign in to report a user.');
    }
    if (reportedUid.trim().isEmpty || reportedUid == user.uid) {
      throw StateError('You cannot report your own profile.');
    }
    if (await hasOpenUserReport(reportedUid)) {
      return false;
    }

    final reporterName = (user.displayName ?? '').trim().isNotEmpty
        ? user.displayName!.trim()
        : (user.email ?? 'Student').split('@').first;

    await _firestore.collection(userReportsCollection).add({
      'reportedUid': reportedUid,
      'reportedName': reportedName.trim().isNotEmpty
          ? reportedName.trim()
          : 'Student',
      'reportedEmail': reportedEmail.trim(),
      'reportedRollNumber': reportedRollNumber.trim(),
      'reportedUniversityId': reportedUniversityId.trim(),
      'reportedPhotoUrl': (reportedPhotoUrl ?? '').trim(),
      'reporterUid': user.uid,
      'reporterName': reporterName,
      'reason': reason.trim(),
      'details': details.trim(),
      'status': 'open',
      'createdAt': FieldValue.serverTimestamp(),
    });
    return true;
  }

  /// Streams user profile reports newest-first for Admin & Superuser moderation.
  Stream<List<UserReportRecord>> streamUserReports() {
    return _firestore
        .collection(userReportsCollection)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map(UserReportRecord.fromDoc).toList());
  }

  /// Streams the live count of open user reports.
  Stream<int> streamOpenUserReportsCount() {
    return _firestore
        .collection(userReportsCollection)
        .where('status', isEqualTo: 'open')
        .snapshots()
        .map((snap) => snap.docs.length);
  }

  /// Updates the moderation status (`resolved` or `dismissed`) for a user report.
  Future<void> resolveUserReport({
    required String reportId,
    required String status,
    String note = '',
  }) async {
    final adminUid = _auth.currentUser?.uid;
    if (adminUid == null || adminUid.isEmpty) {
      throw StateError('Must be signed in as admin or superuser.');
    }
    await _firestore.collection(userReportsCollection).doc(reportId).update({
      'status': status,
      'reviewedBy': adminUid,
      'reviewedAt': FieldValue.serverTimestamp(),
      if (note.trim().isNotEmpty) 'resolutionNote': note.trim(),
    });
  }

  /// Quick helper to restrict/unrestrict Academics uploads for a user.
  Future<void> setAcademicsUploadBan({
    required String targetUid,
    required bool banned,
    DateTime? bannedUntil,
    String reason = '',
  }) async {
    final adminUid = _auth.currentUser?.uid;
    if (adminUid == null || adminUid.isEmpty) {
      throw StateError('Must be signed in as superuser.');
    }
    if (targetUid == adminUid) {
      throw StateError('You cannot restrict your own uploads.');
    }

    await _firestore.collection('users').doc(targetUid).set({
      'academicsUploadBanned': banned,
      'academicsUploadBannedUntil':
          banned && bannedUntil != null ? Timestamp.fromDate(bannedUntil) : null,
      'academicsUploadBanReason': banned ? reason.trim() : '',
      'moderatedAt': FieldValue.serverTimestamp(),
      'moderatedBy': adminUid,
    }, SetOptions(merge: true));
  }

  static String formatExpiry(DateTime? until) {
    if (until == null) return 'Permanent';
    final diff = until.difference(DateTime.now());
    if (diff.isNegative) return 'Expired';
    if (diff.inMinutes >= (30 * 24 * 60) - 5) {
      return '30d left';
    }
    if (diff.inDays >= 1) {
      final hours = diff.inHours % 24;
      return hours > 0
          ? '${diff.inDays}d ${hours}h left'
          : '${diff.inDays}d left';
    }
    if (diff.inHours >= 1) {
      final mins = diff.inMinutes % 60;
      return '${diff.inHours}h ${mins}m left';
    }
    return '${diff.inMinutes.clamp(1, 59)}m left';
  }
}
