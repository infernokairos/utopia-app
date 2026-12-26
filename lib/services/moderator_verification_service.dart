import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'file_upload_service.dart';
import 'role_service.dart';

class ModeratorRequestItem {
  final String id;
  final String uid;
  final String name;
  final String email;
  final String universityId;
  final String universityName;
  final String rollNo;
  final String branch;
  final String reason;
  final String idCardUrl;
  final String status; // pending, approved, rejected
  final String rejectionReason;
  final bool isAditya;
  final DateTime? createdAt;

  const ModeratorRequestItem({
    required this.id,
    required this.uid,
    required this.name,
    required this.email,
    required this.universityId,
    required this.universityName,
    required this.rollNo,
    required this.branch,
    required this.reason,
    required this.idCardUrl,
    required this.status,
    required this.rejectionReason,
    required this.isAditya,
    required this.createdAt,
  });

  factory ModeratorRequestItem.fromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final d = doc.data() ?? const <String, dynamic>{};
    final ts = d['createdAt'];
    return ModeratorRequestItem(
      id: doc.id,
      uid: (d['uid'] ?? '').toString(),
      name: (d['name'] ?? '').toString(),
      email: (d['email'] ?? '').toString(),
      universityId: (d['universityId'] ?? '').toString(),
      universityName: (d['universityName'] ?? '').toString(),
      rollNo: (d['rollNo'] ?? '').toString(),
      branch: (d['branch'] ?? '').toString(),
      reason: (d['reason'] ?? '').toString(),
      idCardUrl: (d['idCardUrl'] ?? '').toString(),
      status: (d['status'] ?? 'pending').toString().toLowerCase(),
      rejectionReason: (d['rejectionReason'] ?? '').toString(),
      isAditya: d['isAditya'] == true,
      createdAt: ts is Timestamp ? ts.toDate() : null,
    );
  }
}

class PhoneLookupResult {
  final String rollNo;
  final String phoneE164;
  final String name;
  final String branch;

  const PhoneLookupResult({
    required this.rollNo,
    required this.phoneE164,
    required this.name,
    required this.branch,
  });
}

class ModeratorVerificationService {
  ModeratorVerificationService._();
  static final ModeratorVerificationService instance =
      ModeratorVerificationService._();

  static const String _endpoint =
      'https://us-central1-utopia-app-33cf8.cloudfunctions.net/moderatorApi';

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  Future<Map<String, dynamic>> _postAction(
    String action,
    Map<String, dynamic> payload,
  ) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('Please sign in first.');
    }
    final token = await user.getIdToken(true);
    final res = await http
        .post(
          Uri.parse(_endpoint),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'action': action, ...payload}),
        )
        .timeout(const Duration(seconds: 25));

    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) body = decoded;
    } catch (_) {}

    if (res.statusCode < 200 || res.statusCode >= 300 || body['ok'] != true) {
      throw Exception(
        (body['error'] ?? 'Request failed (${res.statusCode})').toString(),
      );
    }
    return body;
  }

  Future<PhoneLookupResult> lookupPhoneForOtp({
    required String rollNo,
    required String last4,
  }) async {
    final data = await _postAction('lookup_phone_for_otp', {
      'rollNo': rollNo.trim().toUpperCase(),
      'last4': last4.trim(),
    });
    return PhoneLookupResult(
      rollNo: (data['rollNo'] ?? '').toString(),
      phoneE164: (data['phoneE164'] ?? '').toString(),
      name: (data['name'] ?? '').toString(),
      branch: (data['branch'] ?? '').toString(),
    );
  }

  Future<void> completePhoneVerification({required String rollNo}) async {
    await _postAction('complete_phone_verification', {
      'rollNo': rollNo.trim().toUpperCase(),
    });
    RoleService().clearCache();
  }

  Future<({String email, String rollNo})> requestEmailOtp({
    required String rollNo,
    String? college,
  }) async {
    final cleanRoll = rollNo.trim().toUpperCase();
    final cleanCollege = college?.trim().toLowerCase();
    final data = await _postAction('request_email_otp', {
      'rollNo': cleanRoll,
      if (cleanCollege != null && cleanCollege.isNotEmpty)
        'college': cleanCollege,
    });
    return (
      email: (data['email'] ?? '').toString(),
      rollNo: (data['rollNo'] ?? cleanRoll).toString(),
    );
  }

  Future<void> verifyEmailOtp({required String code}) async {
    await _postAction('verify_email_otp', {'code': code.trim()});
    RoleService().clearCache();
  }

  Future<void> submitManualRequest({
    required String name,
    required String universityId,
    required String universityName,
    required String rollNo,
    required String branch,
    required String reason,
    required File idCardFile,
    required String idCardFileName,
    required bool isAditya,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('Please sign in first.');
    }

    final existingPending = await _firestore
        .collection('moderator_requests')
        .where('uid', isEqualTo: user.uid)
        .where('status', isEqualTo: 'pending')
        .limit(1)
        .get();
    if (existingPending.docs.isNotEmpty) {
      throw Exception(
        'You already have a pending moderator request under review (24–48 hrs).',
      );
    }

    final idCardUrl = await FileUploadService().uploadFile(
      file: idCardFile,
      originalFilename: idCardFileName,
      universityId: universityId.isNotEmpty ? universityId : 'general',
    );

    await _firestore.collection('moderator_requests').add({
      'uid': user.uid,
      'name': name.trim(),
      'email': (user.email ?? '').trim(),
      'universityId': universityId.trim().toLowerCase(),
      'universityName': universityName.trim(),
      'rollNo': rollNo.trim().toUpperCase(),
      'branch': branch.trim(),
      'reason': reason.trim(),
      'idCardUrl': idCardUrl,
      'isAditya': isAditya,
      'status': 'pending',
      'rejectionReason': '',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Stream<ModeratorRequestItem?> streamMyLatestRequest() {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) return Stream.value(null);
    return _firestore
        .collection('moderator_requests')
        .where('uid', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .limit(1)
        .snapshots()
        .map((snap) {
      if (snap.docs.isEmpty) return null;
      return ModeratorRequestItem.fromDoc(snap.docs.first);
    });
  }

  Stream<List<ModeratorRequestItem>> streamRequests({String? status}) {
    Query<Map<String, dynamic>> query = _firestore
        .collection('moderator_requests')
        .orderBy('createdAt', descending: true)
        .limit(100);
    if (status != null && status.isNotEmpty) {
      query = _firestore
          .collection('moderator_requests')
          .where('status', isEqualTo: status)
          .orderBy('createdAt', descending: true)
          .limit(100);
    }
    return query.snapshots().map(
          (snap) => snap.docs.map(ModeratorRequestItem.fromDoc).toList(),
        );
  }

  Stream<int> streamPendingRequestsCount() {
    return _firestore
        .collection('moderator_requests')
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .map((snap) => snap.docs.length);
  }

  Future<void> approveRequest(String requestId) async {
    await _postAction('admin_action', {
      'subAction': 'approve_moderator_request',
      'requestId': requestId,
    });
  }

  Future<void> rejectRequest(String requestId, String reason) async {
    await _postAction('admin_action', {
      'subAction': 'reject_moderator_request',
      'requestId': requestId,
      'reason': reason.trim(),
    });
  }

  Future<void> setUserRole({
    required String targetUid,
    required AppUserRole role,
    bool isSuperUser = false,
  }) async {
    if (role == AppUserRole.superuser) {
      throw ArgumentError('Superuser role cannot be assigned from client UI.');
    }
    final callerUid = _auth.currentUser?.uid;
    if (callerUid == null || callerUid.isEmpty) {
      throw Exception('Please sign in first.');
    }
    if (targetUid == callerUid) {
      throw Exception('You cannot change your own role here.');
    }

    // Level 1 Superusers have direct Firestore update permission in firestore.rules,
    // which updates local persistence cache immediately and avoids stale server-only writes.
    if (isSuperUser) {
      final payload = <String, dynamic>{
        'role': role.name,
        'moderatedAt': FieldValue.serverTimestamp(),
        'moderatedBy': callerUid,
      };
      if (role == AppUserRole.moderator) {
        payload['moderatorVerified'] = true;
        payload['moderatorMethod'] = 'admin_grant';
        payload['lastModeratorActivityAt'] = FieldValue.serverTimestamp();
        payload['moderatorExpiresAt'] = Timestamp.fromDate(
          DateTime.now().add(const Duration(days: 30)),
        );
        payload['revokedReason'] = FieldValue.delete();
      } else if (role == AppUserRole.user) {
        payload['moderatorVerified'] = false;
      }

      try {
        await _firestore.collection('users').doc(targetUid).update(payload);
        return;
      } catch (_) {
        // Fall through to the backend API if direct Firestore update is rejected.
      }
    }

    await _postAction('admin_action', {
      'subAction': 'set_user_role',
      'targetUid': targetUid,
      'targetRole': role.name,
    });
  }

  Future<void> unlinkRollNumber(String rollNo) async {
    await _postAction('admin_action', {
      'subAction': 'unlink_roll',
      'rollNo': rollNo.trim().toUpperCase(),
    });
  }

  /// Resets the 30-day moderator inactivity clock immediately after uploading
  /// or editing an Academics resource.
  Future<void> refreshModeratorActivity({required String resourceId}) async {
    final cleanId = resourceId.trim();
    if (cleanId.isEmpty) return;
    await _postAction('refresh_moderator_activity', {
      'resourceId': cleanId,
    });
    RoleService().clearCache();
  }
}
