import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import 'platform_support.dart';

enum QuickGoogleLinkOutcome {
  linked,
  transferred,
  cancelled,
}

class QuickGoogleLinkResult {
  final QuickGoogleLinkOutcome outcome;
  final String? email;

  const QuickGoogleLinkResult({
    required this.outcome,
    this.email,
  });
}

class QuickCredentials {
  final String username;
  final String password;

  const QuickCredentials({
    required this.username,
    required this.password,
  });
}

class QuickAuthException implements Exception {
  final String message;
  const QuickAuthException(this.message);

  @override
  String toString() => message;
}

/// Manages username/password Quick Login credentials, uniqueness guarantees,
/// and cross-device authentication via Firebase Custom Tokens.
class QuickAuthService {
  QuickAuthService._();
  static final QuickAuthService instance = QuickAuthService._();

  static const String _endpoint =
      'https://us-central1-utopia-app-33cf8.cloudfunctions.net/quickAuthApi';
  static const String _googleServerClientId =
      '402670858978-94eqn0qvvrtv59ijne3hn1g5flr4ahve.apps.googleusercontent.com';

  static final RegExp _usernameRegex = RegExp(
    r'^[a-z0-9][a-z0-9._-]{1,22}[a-z0-9]$',
  );
  static const String _passwordAlphabet = 'abcdefghjkmnpqrstuvwxyz23456789';

  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  bool _ensuringInFlight = false;
  String? _ensuredForUid;
  bool _expiringInFlight = false;

  static bool hasGoogleProvider(User? user) {
    if (user == null) return false;
    return user.providerData.any((p) => p.providerId == 'google.com');
  }

  /// True for standalone Quick Login accounts (both legacy and 24h temporary)
  /// that have not linked a Google account yet.
  static bool isQuickOnlyAccount(User? user, Map<String, dynamic>? userData) {
    if (user == null) return false;
    if (hasGoogleProvider(user)) return false;
    final authProvider = (userData?['authProvider'] ?? '').toString().toLowerCase();
    if (authProvider == 'google') return false;
    final email = (user.email ?? '').trim().toLowerCase();
    return authProvider == 'quick' ||
        userData?['isTempQuickAccount'] == true ||
        email.endsWith('@quick.utopia.app');
  }

  /// True only for newly created 24-hour temporary Quick Login accounts.
  static bool isTempQuickAccount(User? user, Map<String, dynamic>? userData) {
    return isQuickOnlyAccount(user, userData) &&
        userData?['isTempQuickAccount'] == true;
  }

  static DateTime? quickExpiresAt(Map<String, dynamic>? userData) {
    final raw = userData?['quickExpiresAt'];
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
    return null;
  }

  static bool isTempQuickAccountExpired(
    User? user,
    Map<String, dynamic>? userData, {
    DateTime? now,
  }) {
    if (!isTempQuickAccount(user, userData)) return false;
    final exp = quickExpiresAt(userData);
    if (exp == null) return false;
    return !exp.isAfter(now ?? DateTime.now());
  }

  static String formatRemainingTime(DateTime expiresAt, {DateTime? now}) {
    final diff = expiresAt.difference(now ?? DateTime.now());
    if (diff <= Duration.zero) return 'Expired';
    final hours = diff.inHours;
    final minutes = diff.inMinutes.remainder(60);
    if (hours > 0) {
      return '${hours}h ${minutes}m';
    }
    if (minutes > 0) {
      return '${minutes}m';
    }
    return '<1m';
  }

  static String normalizeUsername(String raw) {
    return raw.trim().toLowerCase().replaceAll(RegExp(r'^@+'), '');
  }

  static String? validateUsername(String raw) {
    final username = normalizeUsername(raw);
    if (username.length < 3 || username.length > 24) {
      return 'Username must be 3 to 24 characters.';
    }
    if (username.contains('..')) {
      return 'Username cannot contain consecutive dots.';
    }
    if (!_usernameRegex.hasMatch(username)) {
      return 'Use letters, numbers, ".", "_" or "-" (start & end with letter/number).';
    }
    return null;
  }

  static String? validatePassword(String raw) {
    if (raw.length < 4 || raw.length > 64 || raw.trim().isEmpty) {
      return 'Password must be 4 to 64 characters.';
    }
    return null;
  }

  static String generateReadablePassword({int length = 8}) {
    final rng = Random.secure();
    return List.generate(
      length,
      (_) => _passwordAlphabet[rng.nextInt(_passwordAlphabet.length)],
    ).join();
  }

  static String _generateSaltHex() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _hashSha256(String salt, String password) {
    return sha256.convert(utf8.encode('$salt:$password')).toString();
  }

  static String _buildUsernameSeed(String? displayName, String? email) {
    final emailPrefix = (email ?? '').split('@').first;
    final raw = (emailPrefix.isNotEmpty ? emailPrefix : (displayName ?? 'student'))
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'^[._-]+|[._-]+$'), '')
        .replaceAll(RegExp(r'\.{2,}'), '.');
    var base = raw.length > 16 ? raw.substring(0, 16) : raw;
    if (base.length < 3) {
      base = 'user_$base'.replaceAll(RegExp(r'[^a-z0-9_]'), '');
    }
    if (!RegExp(r'^[a-z0-9]').hasMatch(base)) base = 'u$base';
    if (!RegExp(r'[a-z0-9]$').hasMatch(base)) base = '${base}0';
    return base.length > 18 ? base.substring(0, 18) : base;
  }

  Future<Map<String, dynamic>> _post(
    String action,
    Map<String, dynamic> payload, {
    bool requireAuth = false,
  }) async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    final user = _auth.currentUser;
    if (requireAuth) {
      if (user == null) {
        throw const QuickAuthException('Please sign in first.');
      }
      final token = await user.getIdToken(true);
      headers['Authorization'] = 'Bearer $token';
    } else if (user != null) {
      try {
        final token = await user.getIdToken();
        if (token != null && token.isNotEmpty) {
          headers['Authorization'] = 'Bearer $token';
        }
      } catch (_) {}
    }

    final res = await http
        .post(
          Uri.parse(_endpoint),
          headers: headers,
          body: jsonEncode({'action': action, ...payload}),
        )
        .timeout(const Duration(seconds: 20));

    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        body = decoded;
      }
    } catch (_) {}

    if (res.statusCode == 404 && body.isEmpty) {
      throw const _EndpointNotDeployedException();
    }

    if (res.statusCode < 200 || res.statusCode >= 300 || body['ok'] != true) {
      final msg = (body['error'] ?? 'Request failed (${res.statusCode})').toString();
      throw QuickAuthException(msg);
    }
    return body;
  }

  /// Checks whether [rawUsername] is valid and available.
  Future<({bool available, String? error})> checkUsernameAvailability(
    String rawUsername,
  ) async {
    final username = normalizeUsername(rawUsername);
    final formatErr = validateUsername(username);
    if (formatErr != null) {
      return (available: false, error: formatErr);
    }

    try {
      final res = await _post('check_username', {'username': username});
      return (
        available: res['available'] == true,
        error: res['error'] as String?,
      );
    } on _EndpointNotDeployedException {
      return _checkUsernameClientFallback(username);
    } catch (e) {
      if (_auth.currentUser != null) {
        return _checkUsernameClientFallback(username);
      }
      return (available: false, error: e.toString());
    }
  }

  Future<({bool available, String? error})> _checkUsernameClientFallback(
    String username,
  ) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) {
      return (available: true, error: null);
    }
    final snap = await _firestore.collection('usernames').doc(username).get();
    final available = !snap.exists || snap.data()?['uid'] == uid;
    return (
      available: available,
      error: available ? null : 'Username is already taken.',
    );
  }

  /// Signs in to an existing account using Quick Login username & password.
  Future<UserCredential> signInWithQuickCredentials({
    required String username,
    required String password,
  }) async {
    final normalized = normalizeUsername(username);
    if (normalized.isEmpty || password.isEmpty) {
      throw const QuickAuthException('Username and password are required.');
    }

    try {
      final res = await _post('quick_login', {
        'username': normalized,
        'password': password,
      });
      final customToken = (res['customToken'] ?? '').toString().trim();
      if (customToken.isEmpty) {
        throw const QuickAuthException('Could not complete sign-in. Try again.');
      }
      return await _auth.signInWithCustomToken(customToken);
    } on _EndpointNotDeployedException {
      throw const QuickAuthException(
        'Quick Login server is not deployed yet. Deploy Firebase Functions to enable browser Quick Login.',
      );
    }
  }

  /// Registers a brand-new account with unique username & password and signs in.
  Future<UserCredential> joinWithQuickCredentials({
    required String username,
    required String password,
    String? displayName,
  }) async {
    final normalized = normalizeUsername(username);
    final userErr = validateUsername(normalized);
    if (userErr != null) throw QuickAuthException(userErr);

    final passErr = validatePassword(password);
    if (passErr != null) throw QuickAuthException(passErr);

    try {
      final res = await _post('quick_join', {
        'username': normalized,
        'password': password,
        if (displayName != null && displayName.trim().isNotEmpty)
          'displayName': displayName.trim(),
      });
      final customToken = (res['customToken'] ?? '').toString().trim();
      if (customToken.isEmpty) {
        throw const QuickAuthException('Could not complete sign-up. Try again.');
      }
      return await _auth.signInWithCustomToken(customToken);
    } on _EndpointNotDeployedException {
      throw const QuickAuthException(
        'Quick Join server is not deployed yet. Deploy Firebase Functions to enable browser Quick Join.',
      );
    }
  }

  /// Ensures the currently signed-in user has an assigned unique username & password.
  Future<QuickCredentials?> ensureCredentialsForCurrentUser({
    bool force = false,
  }) async {
    final user = _auth.currentUser;
    if (user == null) return null;
    if (!force && _ensuredForUid == user.uid) {
      return getCurrentCredentials();
    }
    if (_ensuringInFlight) return null;
    _ensuringInFlight = true;

    try {
      final existing = await getCurrentCredentials();
      if (existing != null) {
        _ensuredForUid = user.uid;
        return existing;
      }

      try {
        final res = await _post('ensure_credentials', {}, requireAuth: true);
        _ensuredForUid = user.uid;
        return QuickCredentials(
          username: (res['username'] ?? '').toString(),
          password: (res['password'] ?? '').toString(),
        );
      } on _EndpointNotDeployedException {
        final created = await _ensureCredentialsClientFallback(user);
        _ensuredForUid = user.uid;
        return created;
      }
    } catch (e) {
      debugPrint('QuickAuthService.ensureCredentials error: $e');
      return null;
    } finally {
      _ensuringInFlight = false;
    }
  }

  Future<QuickCredentials> _ensureCredentialsClientFallback(User user) async {
    final uid = user.uid;
    final userRef = _firestore.collection('users').doc(uid);
    final credRef = userRef.collection('private').doc('quick_auth');

    final existing = await credRef.get();
    if (existing.exists) {
      final data = existing.data() ?? {};
      final u = normalizeUsername((data['usernameLower'] ?? data['username'] ?? '').toString());
      final p = (data['quickPassword'] ?? '').toString();
      if (u.isNotEmpty && p.isNotEmpty) {
        return QuickCredentials(username: u, password: p);
      }
    }

    final userSnap = await userRef.get();
    final userData = userSnap.data() ?? {};
    final seed = _buildUsernameSeed(
      (userData['displayName'] as String?) ?? user.displayName,
      (userData['email'] as String?) ?? user.email,
    );
    final password = generateReadablePassword();
    final salt = _generateSaltHex();
    final hash = _hashSha256(salt, password);
    final rng = Random.secure();

    for (var attempt = 0; attempt < 12; attempt++) {
      final suffix = attempt == 0 ? '' : '_${100 + rng.nextInt(9899)}';
      final maxPrefixLen = 24 - suffix.length;
      final prefix = seed.length > maxPrefixLen ? seed.substring(0, maxPrefixLen) : seed;
      final candidate = '$prefix$suffix';
      if (validateUsername(candidate) != null) continue;

      final unameRef = _firestore.collection('usernames').doc(candidate);
      final existingUname = await unameRef.get();
      if (existingUname.exists && existingUname.data()?['uid'] != uid) {
        continue;
      }

      try {
        await _firestore.runTransaction((tx) async {
          final unameSnap = await tx.get(unameRef);
          if (unameSnap.exists && unameSnap.data()?['uid'] != uid) {
            throw const _ConflictException();
          }
          final now = FieldValue.serverTimestamp();
          if (!unameSnap.exists) {
            tx.set(unameRef, {
              'uid': uid,
              'username': candidate,
              'createdAt': now,
              'updatedAt': now,
            });
          }
          tx.set(
            userRef,
            {
              'quickUsername': candidate,
              'hasQuickCredentials': true,
              'updatedAt': now,
            },
            SetOptions(merge: true),
          );
          tx.set(credRef, {
            'username': candidate,
            'usernameLower': candidate,
            'quickPassword': password,
            'passwordHash': hash,
            'passwordSalt': salt,
            'hashAlg': 'sha256',
            'createdAt': now,
            'updatedAt': now,
          });
        });
        return QuickCredentials(username: candidate, password: password);
      } on _ConflictException {
        continue;
      }
    }
    throw const QuickAuthException('Could not assign a unique username.');
  }

  /// Updates the current user's Quick Login username and/or password atomically.
  Future<QuickCredentials> updateCredentials({
    required String username,
    String? password,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw const QuickAuthException('Please sign in first.');
    }

    final normalized = normalizeUsername(username);
    final userErr = validateUsername(normalized);
    if (userErr != null) throw QuickAuthException(userErr);

    final trimmedPw = password;
    if (trimmedPw != null && trimmedPw.isNotEmpty) {
      final passErr = validatePassword(trimmedPw);
      if (passErr != null) throw QuickAuthException(passErr);
    }

    try {
      await _post(
        'update_credentials',
        {
          'username': normalized,
          if (trimmedPw != null && trimmedPw.isNotEmpty) 'password': trimmedPw,
        },
        requireAuth: true,
      );
      final updated = await getCurrentCredentials();
      return updated ??
          QuickCredentials(
            username: normalized,
            password: trimmedPw ?? '',
          );
    } on _EndpointNotDeployedException {
      return _updateCredentialsClientFallback(
        user: user,
        nextUsername: normalized,
        nextPassword: trimmedPw,
      );
    }
  }

  Future<QuickCredentials> _updateCredentialsClientFallback({
    required User user,
    required String nextUsername,
    required String? nextPassword,
  }) async {
    final uid = user.uid;
    final userRef = _firestore.collection('users').doc(uid);
    final credRef = userRef.collection('private').doc('quick_auth');
    final newUnameRef = _firestore.collection('usernames').doc(nextUsername);

    // Pre-check availability before running transaction
    final preCheck = await newUnameRef.get();
    if (preCheck.exists && preCheck.data()?['uid'] != uid) {
      throw const QuickAuthException(
        'That username is already taken. Please choose another.',
      );
    }

    String effectivePassword = nextPassword ?? '';
    await _firestore.runTransaction((tx) async {
      final credSnap = await tx.get(credRef);
      final newUnameSnap = await tx.get(newUnameRef);

      if (newUnameSnap.exists && newUnameSnap.data()?['uid'] != uid) {
        throw const QuickAuthException(
          'That username is already taken. Please choose another.',
        );
      }

      final oldData = credSnap.data() ?? {};
      final oldUsername = normalizeUsername(
        (oldData['usernameLower'] ?? oldData['username'] ?? '').toString(),
      );
      final now = FieldValue.serverTimestamp();

      if (oldUsername.isNotEmpty && oldUsername != nextUsername) {
        final oldRef = _firestore.collection('usernames').doc(oldUsername);
        final oldSnap = await tx.get(oldRef);
        if (oldSnap.exists && oldSnap.data()?['uid'] == uid) {
          tx.delete(oldRef);
        }
      }

      if (!newUnameSnap.exists) {
        tx.set(newUnameRef, {
          'uid': uid,
          'username': nextUsername,
          'createdAt': now,
          'updatedAt': now,
        });
      }

      tx.set(
        userRef,
        {
          'quickUsername': nextUsername,
          'hasQuickCredentials': true,
          'updatedAt': now,
        },
        SetOptions(merge: true),
      );

      final existingPw = (oldData['quickPassword'] ?? '').toString();
      effectivePassword = (nextPassword != null && nextPassword.isNotEmpty)
          ? nextPassword
          : (existingPw.isNotEmpty ? existingPw : generateReadablePassword());

      final salt = _generateSaltHex();
      final hash = _hashSha256(salt, effectivePassword);
      tx.set(
        credRef,
        {
          'username': nextUsername,
          'usernameLower': nextUsername,
          'quickPassword': effectivePassword,
          'passwordHash': hash,
          'passwordSalt': salt,
          'hashAlg': 'sha256',
          'updatedAt': now,
        },
        SetOptions(merge: true),
      );
    });

    return QuickCredentials(username: nextUsername, password: effectivePassword);
  }

  Future<QuickCredentials?> getCurrentCredentials() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return null;
    try {
      final snap = await _firestore
          .collection('users')
          .doc(uid)
          .collection('private')
          .doc('quick_auth')
          .get();
      if (!snap.exists) return null;
      final data = snap.data() ?? {};
      final username = normalizeUsername(
        (data['usernameLower'] ?? data['username'] ?? '').toString(),
      );
      final password = (data['quickPassword'] ?? '').toString();
      if (username.isEmpty) return null;
      return QuickCredentials(username: username, password: password);
    } catch (_) {
      return null;
    }
  }

  Stream<QuickCredentials?> streamCurrentCredentials() {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return Stream.value(null);
    return _firestore
        .collection('users')
        .doc(uid)
        .collection('private')
        .doc('quick_auth')
        .snapshots()
        .map((snap) {
      if (!snap.exists) return null;
      final data = snap.data() ?? {};
      final username = normalizeUsername(
        (data['usernameLower'] ?? data['username'] ?? '').toString(),
      );
      final password = (data['quickPassword'] ?? '').toString();
      if (username.isEmpty) return null;
      return QuickCredentials(username: username, password: password);
    });
  }

  void resetSessionCache() {
    _ensuredForUid = null;
  }

  /// Links a Google account to the current Quick Login user, or transfers the
  /// Quick Login account's data to an existing Google account and deletes the
  /// old Quick Login account.
  Future<QuickGoogleLinkResult> linkOrTransferGoogleAccount({
    required Future<bool> Function(String? googleEmail) confirmTransfer,
  }) async {
    if (!PlatformSupport.supportsGoogleSignIn) {
      throw const QuickAuthException(
        'Google sign-in is not available on this platform.',
      );
    }
    final user = _auth.currentUser;
    if (user == null) {
      throw const QuickAuthException('Please sign in first.');
    }

    if (kIsWeb) {
      try {
        await user.linkWithPopup(GoogleAuthProvider());
        final res = await _post('complete_google_link', {}, requireAuth: true);
        await _auth.currentUser?.reload();
        resetSessionCache();
        return QuickGoogleLinkResult(
          outcome: QuickGoogleLinkOutcome.linked,
          email: res['email'] as String?,
        );
      } on FirebaseAuthException catch (e) {
        if (e.code == 'popup-closed-by-user' ||
            e.code == 'cancelled-popup-request') {
          return const QuickGoogleLinkResult(
            outcome: QuickGoogleLinkOutcome.cancelled,
          );
        }
        if (e.code == 'provider-already-linked') {
          final res = await _post('complete_google_link', {}, requireAuth: true);
          await _auth.currentUser?.reload();
          resetSessionCache();
          return QuickGoogleLinkResult(
            outcome: QuickGoogleLinkOutcome.linked,
            email: res['email'] as String?,
          );
        }
        if (e.code == 'credential-already-in-use' ||
            e.code == 'email-already-in-use') {
          final pendingCred = e.credential;
          final tokenRes = await _post(
            'create_transfer_token',
            {},
            requireAuth: true,
          );
          final transferToken = (tokenRes['transferToken'] ?? '').toString();
          if (transferToken.isEmpty) {
            throw const QuickAuthException('Could not start account transfer.');
          }
          final confirmed = await confirmTransfer(e.email);
          if (!confirmed) {
            return const QuickGoogleLinkResult(
              outcome: QuickGoogleLinkOutcome.cancelled,
            );
          }

          if (pendingCred != null) {
            try {
              await _auth.signInWithCredential(pendingCred);
            } on FirebaseAuthException {
              await _auth.signInWithPopup(GoogleAuthProvider());
            }
          } else {
            await _auth.signInWithPopup(GoogleAuthProvider());
          }

          await _post(
            'execute_google_transfer',
            {'transferToken': transferToken},
            requireAuth: true,
          );
          await _auth.currentUser?.reload();
          resetSessionCache();
          unawaited(ensureCredentialsForCurrentUser(force: true));
          return QuickGoogleLinkResult(
            outcome: QuickGoogleLinkOutcome.transferred,
            email: _auth.currentUser?.email ?? e.email,
          );
        }
        throw QuickAuthException(
          e.message?.trim().isNotEmpty == true
              ? e.message!.trim()
              : 'Could not link Google account (${e.code}).',
        );
      }
    }

    try {
      await GoogleSignIn.instance.initialize(
        clientId: null,
        serverClientId: _googleServerClientId,
      );
      try {
        await GoogleSignIn.instance.signOut();
      } catch (_) {}
      final googleUser = await GoogleSignIn.instance.authenticate();
      final auth = googleUser.authentication;
      final cred = GoogleAuthProvider.credential(idToken: auth.idToken);

      try {
        await user.linkWithCredential(cred);
        final res = await _post('complete_google_link', {}, requireAuth: true);
        await _auth.currentUser?.reload();
        resetSessionCache();
        return QuickGoogleLinkResult(
          outcome: QuickGoogleLinkOutcome.linked,
          email: (res['email'] as String?) ?? googleUser.email,
        );
      } on FirebaseAuthException catch (e) {
        if (e.code == 'provider-already-linked') {
          final res = await _post('complete_google_link', {}, requireAuth: true);
          await _auth.currentUser?.reload();
          resetSessionCache();
          return QuickGoogleLinkResult(
            outcome: QuickGoogleLinkOutcome.linked,
            email: (res['email'] as String?) ?? googleUser.email,
          );
        }
        if (e.code == 'credential-already-in-use' ||
            e.code == 'email-already-in-use') {
          final confirmed = await confirmTransfer(googleUser.email);
          if (!confirmed) {
            return const QuickGoogleLinkResult(
              outcome: QuickGoogleLinkOutcome.cancelled,
            );
          }
          final tokenRes = await _post(
            'create_transfer_token',
            {},
            requireAuth: true,
          );
          final transferToken = (tokenRes['transferToken'] ?? '').toString();
          if (transferToken.isEmpty) {
            throw const QuickAuthException('Could not start account transfer.');
          }
          await _auth.signInWithCredential(cred);
          await _post(
            'execute_google_transfer',
            {'transferToken': transferToken},
            requireAuth: true,
          );
          await _auth.currentUser?.reload();
          resetSessionCache();
          unawaited(ensureCredentialsForCurrentUser(force: true));
          return QuickGoogleLinkResult(
            outcome: QuickGoogleLinkOutcome.transferred,
            email: _auth.currentUser?.email ?? googleUser.email,
          );
        }
        throw QuickAuthException(
          e.message?.trim().isNotEmpty == true
              ? e.message!.trim()
              : 'Could not link Google account (${e.code}).',
        );
      }
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled ||
          e.code == GoogleSignInExceptionCode.interrupted) {
        return const QuickGoogleLinkResult(
          outcome: QuickGoogleLinkOutcome.cancelled,
        );
      }
      throw QuickAuthException(
        e.description?.trim().isNotEmpty == true
            ? e.description!.trim()
            : 'Google sign-in failed (${e.code.name}).',
      );
    }
  }

  /// Cleans up an expired temporary Quick Login account on the backend and
  /// signs out locally.
  Future<void> cleanupExpiredSelfAndSignOut() async {
    if (_expiringInFlight) return;
    _expiringInFlight = true;
    try {
      if (_auth.currentUser != null) {
        try {
          await _post('cleanup_expired_self', {}, requireAuth: true);
        } catch (e) {
          debugPrint('cleanup_expired_self failed: $e');
        }
      }
      resetSessionCache();
      await _auth.signOut();
    } finally {
      _expiringInFlight = false;
    }
  }
}

class _EndpointNotDeployedException implements Exception {
  const _EndpointNotDeployedException();
}

class _ConflictException implements Exception {
  const _ConflictException();
}
