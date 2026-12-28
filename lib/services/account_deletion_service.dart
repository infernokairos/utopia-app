import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supa;

import '../main.dart';
import '../screens/app_shell.dart';
import '../widgets/home_attendance_cards.dart';
import 'academics_offline_service.dart';
import 'appearance_prefs.dart';
import 'attendance_card_tip_service.dart';
import 'cache_service.dart';
import 'file_cache_service.dart';
import 'focus_database_service.dart';
import 'focus_supabase_service.dart';
import 'google_drive_service.dart';
import 'moderation_service.dart';
import 'notification_service.dart';
import 'platform_support.dart';
import 'quick_auth_service.dart';
import 'role_service.dart';
import 'secure_storage_service.dart';
import 'supabase_global_service.dart';
import 'user_timetable_service.dart';

class AccountDeletionException implements Exception {
  final String message;
  const AccountDeletionException(this.message);

  @override
  String toString() => message;
}

/// Permanently deletes the current user's account and all associated remote
/// (Firebase Auth, Firestore, Supabase) and local device data.
class AccountDeletionService {
  AccountDeletionService._();
  static final AccountDeletionService instance = AccountDeletionService._();

  static const String _endpoint =
      'https://us-central1-utopia-app-33cf8.cloudfunctions.net/quickAuthApi';
  static const String _googleServerClientId =
      '402670858978-94eqn0qvvrtv59ijne3hn1g5flr4ahve.apps.googleusercontent.com';

  @visibleForTesting
  static Future<void> Function()? debugDeleteAccountOverride;

  /// Extracts relative object paths inside the Supabase `rockets` storage bucket
  /// from public or signed object URLs.
  @visibleForTesting
  static List<String> extractRocketStoragePaths(List<dynamic> urls) {
    final paths = <String>[];
    for (final raw in urls) {
      final url = (raw ?? '').toString().trim();
      if (url.isEmpty || url.startsWith('assets/')) continue;
      final marker = '/storage/v1/object/public/rockets/';
      final idx = url.indexOf(marker);
      if (idx != -1) {
        var path = url.substring(idx + marker.length);
        final qIdx = path.indexOf('?');
        if (qIdx != -1) path = path.substring(0, qIdx);
        if (path.isNotEmpty) {
          paths.add(Uri.decodeFull(path));
        }
      }
    }
    return paths;
  }

  /// Deletes the signed-in user's account and wipes all remote + local data.
  Future<void> deleteCurrentAccount() async {
    if (debugDeleteAccountOverride != null) {
      await debugDeleteAccountOverride!();
      return;
    }

    final auth = FirebaseAuth.instance;
    final user = auth.currentUser;
    if (user == null) {
      throw const AccountDeletionException('Please sign in first.');
    }

    final uid = user.uid;
    final String? idToken;
    try {
      idToken = await user.getIdToken(true);
    } on FirebaseAuthException catch (e) {
      throw AccountDeletionException(
        e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : 'Session expired. Please sign in again before deleting your account.',
      );
    }

    if (idToken == null || idToken.isEmpty) {
      throw const AccountDeletionException(
        'Could not verify your session. Please sign in again.',
      );
    }

    // 1. Delete Supabase records & storage assets belonging to this account
    //    (run best-effort before Firebase Auth user is deleted).
    await _deleteSupabaseUserData(uid);

    // 2. Cancel scheduled/active local notifications and revoke FCM token.
    await NotificationService.cancelAllLocalNotifications();

    // 3. Permanently delete all Firestore data + Firebase Auth user via backend.
    await _deleteRemoteFirebaseAccount(
      user: user,
      idToken: idToken,
    );

    // 4. Wipe all local caches, SQLite DBs, secure storage, prefs & sign out.
    await wipeAllLocalDataAndSignOut();
  }

  Future<void> _deleteSupabaseUserData(String uid) async {
    // A. Focus Supabase (only if already initialized; skipped when unused/offline)
    try {
      final focusService = FocusSupabaseService();
      final focusClient = focusService.isInitialized ? focusService.client : null;
      if (focusClient != null) {
        try {
          final rocketRows = await focusClient
              .from('focus_rockets')
              .select('supabase_audio_urls')
              .eq('user_id', uid)
              .timeout(const Duration(seconds: 2));
          final storagePaths = <String>[];
          for (final row in List<Map<String, dynamic>>.from(rocketRows)) {
            final urls = row['supabase_audio_urls'];
            if (urls is List) {
              storagePaths.addAll(extractRocketStoragePaths(urls));
            }
          }
          if (storagePaths.isNotEmpty) {
            await focusClient.storage
                .from('rockets')
                .remove(storagePaths)
                .timeout(const Duration(seconds: 2));
          }
        } catch (_) {}

        const userIdTables = [
          'focus_rockets',
          'focus_folders',
          'rocket_player_configs',
          'habit_records',
          'habits',
          'habit_completions',
          'daily_notes',
          'focus_user_habits',
          'reminders',
        ];
        const delveUidTables = [
          'delve_inventory',
          'delve_archive',
          'delve_active_deck',
          'delve_profiles',
        ];
        await Future.wait([
          for (final table in userIdTables)
            focusClient
                .from(table)
                .delete()
                .eq('user_id', uid)
                .timeout(const Duration(seconds: 2))
                .catchError((_) {}),
          for (final table in delveUidTables)
            focusClient
                .from(table)
                .delete()
                .eq('uid', uid)
                .timeout(const Duration(seconds: 2))
                .catchError((_) {}),
        ]);
      }
    } catch (_) {}

    // B. Primary Supabase (best-effort if initialized)
    try {
      final primaryClient = supa.Supabase.instance.client;
      await Future.wait([
        primaryClient
            .from('event_registrations')
            .delete()
            .eq('user_id', uid)
            .timeout(const Duration(seconds: 2))
            .catchError((_) {}),
        primaryClient
            .from('event_likes')
            .delete()
            .eq('user_id', uid)
            .timeout(const Duration(seconds: 2))
            .catchError((_) {}),
        primaryClient
            .from('event_chats')
            .delete()
            .eq('user_id', uid)
            .timeout(const Duration(seconds: 2))
            .catchError((_) {}),
        primaryClient
            .from('event_certificates')
            .delete()
            .eq('user_id', uid)
            .timeout(const Duration(seconds: 2))
            .catchError((_) {}),
        primaryClient
            .from('events')
            .delete()
            .eq('organizer_uid', uid)
            .timeout(const Duration(seconds: 2))
            .catchError((_) {}),
      ]);

      SupabaseGlobalService.instance.clearCache();
    } catch (_) {}
  }

  Future<void> _deleteRemoteFirebaseAccount({
    required User user,
    required String idToken,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse(_endpoint),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $idToken',
            },
            body: jsonEncode({'action': 'delete_account'}),
          )
          .timeout(const Duration(seconds: 60));

      Map<String, dynamic> body = {};
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          body = decoded;
        }
      } catch (_) {}

      final errorMsg = (body['error'] ?? '').toString();
      final isUnsupportedEndpoint =
          (res.statusCode == 404 && body.isEmpty) ||
          (res.statusCode == 400 &&
              errorMsg.toLowerCase().contains('unknown action'));
      if (isUnsupportedEndpoint) {
        await _deleteRemoteFirebaseFallback(user);
        return;
      }

      if (res.statusCode < 200 || res.statusCode >= 300 || body['ok'] != true) {
        final msg = errorMsg.isNotEmpty
            ? errorMsg
            : 'Could not delete account (${res.statusCode}).';
        throw AccountDeletionException(msg);
      }
    } on TimeoutException {
      throw const AccountDeletionException(
        'Account deletion timed out. Please check your connection and try again.',
      );
    } on AccountDeletionException {
      rethrow;
    } catch (e) {
      throw AccountDeletionException(
        'Failed to delete account: ${e.toString().replaceFirst('Exception: ', '')}',
      );
    }
  }

  /// Client-side fallback when Cloud Functions endpoint is not deployed.
  Future<void> _deleteRemoteFirebaseFallback(User user) async {
    final db = FirebaseFirestore.instance;
    final uid = user.uid;

    Future<void> deleteQuery(Query<Map<String, dynamic>> query) async {
      try {
        final snap = await query.get();
        if (snap.docs.isEmpty) return;
        for (var i = 0; i < snap.docs.length; i += 400) {
          final batch = db.batch();
          for (final doc in snap.docs.skip(i).take(400)) {
            batch.delete(doc.reference);
          }
          await batch.commit();
        }
      } catch (_) {}
    }

    Future<void> deleteSubcollection(
      DocumentReference<Map<String, dynamic>> parent,
      String sub,
    ) async {
      await deleteQuery(parent.collection(sub));
    }

    final userRef = db.collection('users').doc(uid);
    for (final sub in const [
      'saved_files',
      'workspace',
      'items',
      'settings',
      'memberships',
      'private',
    ]) {
      await deleteSubcollection(userRef, sub);
    }

    await deleteSubcollection(db.collection('attendance_cache').doc(uid), 'records');
    await db.collection('attendance_cache').doc(uid).delete().catchError((_) {});
    await db.collection('sciwordle_scores').doc(uid).delete().catchError((_) {});
    await db.collection('sciwordle_progress').doc(uid).delete().catchError((_) {});

    await Future.wait([
      deleteQuery(db.collection('usernames').where('uid', isEqualTo: uid)),
      deleteQuery(db.collection('follows').where('followerId', isEqualTo: uid)),
      deleteQuery(db.collection('follows').where('followingId', isEqualTo: uid)),
      deleteQuery(db.collection('waves').where('senderId', isEqualTo: uid)),
      deleteQuery(db.collection('waves').where('receiverId', isEqualTo: uid)),
      deleteQuery(db.collection('notifications').where('uid', isEqualTo: uid)),
      deleteQuery(db.collection('notifications').where('recipientId', isEqualTo: uid)),
      deleteQuery(db.collection('notifications').where('senderId', isEqualTo: uid)),
      deleteQuery(db.collection('assignments').where('teacherId', isEqualTo: uid)),
      deleteQuery(db.collection('projects').where('ownerId', isEqualTo: uid)),
      deleteQuery(db.collection('honest_reviews').where('authorAccountId', isEqualTo: uid)),
      deleteQuery(db.collection('academic_resources').where('uploaderUid', isEqualTo: uid)),
      deleteQuery(db.collection('public_timetables').where('authorUid', isEqualTo: uid)),
      deleteQuery(db.collection('university_docs').where('createdBy', isEqualTo: uid)),
      deleteQuery(db.collection('campus_spark_votes').where('uid', isEqualTo: uid)),
      deleteQuery(db.collection('classes').where('creatorUid', isEqualTo: uid)),
    ]);

    // Best-effort cleanup of direct chats messages & campus chat messages
    try {
      final chatSnap = await db
          .collection('chats')
          .where('participants', arrayContains: uid)
          .get();
      for (final chatDoc in chatSnap.docs) {
        await deleteQuery(
          chatDoc.reference.collection('messages').where('senderId', isEqualTo: uid),
        );
      }
    } catch (_) {}

    final uniIds = <String>{
      'support',
      if (U.cachedUniversityId.trim().isNotEmpty)
        U.cachedUniversityId.trim().toLowerCase(),
    };
    for (final uniId in uniIds) {
      await deleteQuery(
        db
            .collection('uni_chats')
            .doc(uniId)
            .collection('messages')
            .where('senderId', isEqualTo: uid),
      );
    }

    await userRef.delete().catchError((_) {});

    try {
      await user.delete();
    } on FirebaseAuthException catch (e) {
      if (e.code == 'requires-recent-login') {
        final hasGoogle = user.providerData.any((p) => p.providerId == 'google.com');
        if (hasGoogle && PlatformSupport.supportsGoogleSignIn) {
          if (kIsWeb) {
            await user.reauthenticateWithPopup(GoogleAuthProvider());
          } else {
            await GoogleSignIn.instance.initialize(
              serverClientId: _googleServerClientId,
            );
            final googleUser = await GoogleSignIn.instance.authenticate();
            final auth = googleUser.authentication;
            await user.reauthenticateWithCredential(
              GoogleAuthProvider.credential(idToken: auth.idToken),
            );
          }
          await user.delete();
        } else {
          throw const AccountDeletionException(
            'For security, please sign out and sign back in before deleting your account.',
          );
        }
      } else {
        throw AccountDeletionException(
          e.message?.trim().isNotEmpty == true
              ? e.message!.trim()
              : 'Could not delete Firebase Auth user (${e.code}).',
        );
      }
    }
  }

  /// Wipes all local databases, cached files, secure storage, shared preferences,
  /// in-memory state, and signs out of Google & Firebase Auth.
  Future<void> wipeAllLocalDataAndSignOut() async {
    RoleService().clearCache();
    QuickAuthService.instance.resetSessionCache();
    ModerationService.instance.clearCache();
    AppShell.resetSession();
    U.clearCachedUniversity();

    try {
      await GoogleDriveService.instance.disconnect();
    } catch (_) {}

    await Future.wait([
      SecureStorageService.clearAll(),
      FocusDatabaseService().clearAllData(),
      CacheService().clearAll(),
      AcademicsOfflineService.instance.clearAllDownloads(),
      FileCacheService().clearAll(),
      AppearancePrefs.resetAll(),
      HomeAttendancePrefs.reset(),
      AttendanceCardTipService.instance.resetForSelf(),
    ]);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (_) {}

    UserTimetableService.timetableRevision.value++;

    if (!kIsWeb && PlatformSupport.supportsGoogleSignIn) {
      try {
        await GoogleSignIn.instance.initialize(
          serverClientId: _googleServerClientId,
        );
        await GoogleSignIn.instance.signOut();
      } catch (e) {
        debugPrint('AccountDeletion: GoogleSignIn sign-out failed: $e');
      }
    }

    try {
      await FirebaseAuth.instance.signOut();
    } catch (_) {}
  }
}
