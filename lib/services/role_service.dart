import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// 3-tier elevated role hierarchy + standard student role.
///
/// - Level 1: [superuser] — Gold/Yellow + Blue badge, full Super Controls, no verification needed.
/// - Level 2: [admin] — White tick badge, scoped Super Controls, no verification needed.
/// - Level 3: [moderator] — Grey tick badge (while verified & active), Academics uploads only.
/// - Default: [user] — No badge, must verify to become Level 3 Moderator for Academics uploads.
enum AppUserRole {
  user,
  moderator,
  admin,
  superuser,
}

class RoleService {
  static final RoleService _instance = RoleService._internal();
  factory RoleService() => _instance;
  RoleService._internal();

  AppUserRole? _cachedRole;
  String? _cachedUid;

  AppUserRole? get cachedRole {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || _cachedUid != uid) return null;
    return _cachedRole;
  }

  Future<bool> _isOnline() async {
    final results = await Connectivity().checkConnectivity();
    return results.any((result) => result != ConnectivityResult.none);
  }

  static DateTime? _parseTimestamp(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
    if (raw is String) return DateTime.tryParse(raw);
    return null;
  }

  /// Resolves the effective [AppUserRole] from a Firestore `users/{uid}` map.
  /// Automatically treats expired Level 3 moderators (no Academics activity > 30 days)
  /// as [AppUserRole.user].
  static AppUserRole parseRoleFromUserData(Map<String, dynamic>? data) {
    if (data == null) return AppUserRole.user;
    final raw = (data['role'] ?? '').toString().trim().toLowerCase();
    switch (raw) {
      case 'superuser':
        return AppUserRole.superuser;
      case 'admin':
        return AppUserRole.admin;
      case 'moderator':
        final verified = data['moderatorVerified'] != false;
        if (!verified) return AppUserRole.user;
        final expiresAt = _parseTimestamp(data['moderatorExpiresAt']);
        if (expiresAt != null && !expiresAt.isAfter(DateTime.now())) {
          return AppUserRole.user;
        }
        return AppUserRole.moderator;
      default:
        return AppUserRole.user;
    }
  }

  /// Numeric hierarchy level for sorting (1 = highest, 4 = standard student).
  static int roleLevel(AppUserRole role) {
    switch (role) {
      case AppUserRole.superuser:
        return 1;
      case AppUserRole.admin:
        return 2;
      case AppUserRole.moderator:
        return 3;
      case AppUserRole.user:
        return 4;
    }
  }

  static String roleLabel(AppUserRole role) {
    switch (role) {
      case AppUserRole.superuser:
        return 'Level 1 • Superuser';
      case AppUserRole.admin:
        return 'Level 2 • Admin';
      case AppUserRole.moderator:
        return 'Level 3 • Moderator';
      case AppUserRole.user:
        return 'Student';
    }
  }

  Future<AppUserRole> getCurrentRole({bool forceRefresh = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return AppUserRole.user;
    }

    if (_cachedUid != user.uid || forceRefresh) {
      _cachedRole = null;
      _cachedUid = user.uid;
    }

    if (_cachedRole != null) {
      return _cachedRole!;
    }

    if (!await _isOnline()) {
      return AppUserRole.user;
    }

    try {
      final docRef =
          FirebaseFirestore.instance.collection('users').doc(user.uid);
      DocumentSnapshot<Map<String, dynamic>> doc;
      if (forceRefresh) {
        try {
          doc = await docRef.get(const GetOptions(source: Source.server));
        } catch (_) {
          doc = await docRef.get();
        }
      } else {
        doc = await docRef.get();
      }
      _cachedRole = doc.exists
          ? parseRoleFromUserData(doc.data())
          : AppUserRole.user;
      return _cachedRole!;
    } catch (_) {
      _cachedRole = AppUserRole.user;
      return AppUserRole.user;
    }
  }

  /// Level 1 check (full Super Controls access).
  Future<bool> isSuperUser() async {
    return (await getCurrentRole()) == AppUserRole.superuser;
  }

  /// Level 1 or Level 2 check (can open Super Controls, scoped for Admins).
  Future<bool> canAccessSuperControls() async {
    final role = await getCurrentRole();
    return role == AppUserRole.superuser || role == AppUserRole.admin;
  }

  /// Whether the user can upload to Academics without verification (Level 1 & 2)
  /// or via active Level 3 Moderator verification.
  Future<bool> canUploadAcademics() async {
    final role = await getCurrentRole();
    return role == AppUserRole.superuser ||
        role == AppUserRole.admin ||
        role == AppUserRole.moderator;
  }

  void updateCachedRoleFromData(String uid, Map<String, dynamic>? data) {
    _cachedUid = uid;
    _cachedRole = parseRoleFromUserData(data);
  }

  void clearCache() {
    _cachedRole = null;
    _cachedUid = null;
  }
}
