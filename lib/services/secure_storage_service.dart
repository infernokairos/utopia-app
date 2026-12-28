import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SecureStorageService {
  static const String _rollKey = 'attendance_roll';
  static const String _passwordKey = 'attendance_pwd';
  static const String _collegeKey = 'college';
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const Duration _storageTimeout = Duration(seconds: 2);

  static bool lastReadUsedFallback = false;
  static String? lastReadDiagnostic;

  static const String _googleAccessTokenKey = 'google_calendar_access_token';
  static const String _googleRefreshTokenKey = 'google_calendar_refresh_token';
  static const String _googleTokenExpiryKey = 'google_calendar_token_expiry';

  static Future<void> saveCredentials(
    String rollNumber,
    String password,
    String college,
  ) async {
    final cleanRoll = rollNumber.trim();
    // 1. Write to SharedPreferences first for fast, reliable local persistence
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_rollKey, cleanRoll);
      await prefs.setString(_passwordKey, password);
      await prefs.setString(_collegeKey, college);
    } catch (e) {
      debugPrint('SecureStorageService: prefs write error: $e');
    }

    // 2. Write to FlutterSecureStorage with timeout so KeyStore hangs cannot block UI
    try {
      await Future.wait([
        _storage.write(key: _rollKey, value: cleanRoll),
        _storage.write(key: _passwordKey, value: password),
        _storage.write(key: _collegeKey, value: college),
      ]).timeout(_storageTimeout);
    } catch (e) {
      debugPrint('SecureStorageService: storage write error: $e');
    }
  }

  static Future<Map<String, String>?> getCredentials() async {
    String? rollNumber;
    String? password;
    String? college;
    lastReadUsedFallback = false;
    lastReadDiagnostic = null;

    // 1. Try FlutterSecureStorage first (bounded by timeout for buggy KeyStores)
    try {
      final values = await Future.wait([
        _storage.read(key: _rollKey),
        _storage.read(key: _passwordKey),
        _storage.read(key: _collegeKey),
      ]).timeout(_storageTimeout);
      rollNumber = values[0];
      password = values[1];
      college = values[2];
    } catch (e) {
      lastReadDiagnostic = e is TimeoutException
          ? 'secure_storage_timeout'
          : 'secure_storage_error: ${e.runtimeType}';
      debugPrint('SecureStorageService: storage read error: $e');
    }

    // 2. Fallback to SharedPreferences if secure storage returned null or errored
    if (rollNumber == null || password == null || rollNumber.isEmpty || password.isEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final prefsRoll = prefs.getString(_rollKey);
        final prefsPwd = prefs.getString(_passwordKey);
        final prefsCollege = prefs.getString(_collegeKey);
        if (prefsRoll != null &&
            prefsPwd != null &&
            prefsRoll.isNotEmpty &&
            prefsPwd.isNotEmpty) {
          lastReadUsedFallback = true;
          rollNumber = prefsRoll;
          password = prefsPwd;
          college = prefsCollege;
        }
      } catch (e) {
        debugPrint('SecureStorageService: prefs read error: $e');
      }
    }

    if (rollNumber == null || password == null || rollNumber.isEmpty || password.isEmpty) {
      return null;
    }

    return {
      'rollNumber': rollNumber,
      'password': password,
      'college': college ?? 'aus',
    };
  }

  static Future<void> clearCredentials() async {
    try {
      await _storage.delete(key: _rollKey);
      await _storage.delete(key: _passwordKey);
      await _storage.delete(key: _collegeKey);
    } catch (_) {}

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_rollKey);
      await prefs.remove(_passwordKey);
      await prefs.remove(_collegeKey);
    } catch (_) {}
  }

  static Future<void> saveGoogleTokens({
    required String accessToken,
    String? refreshToken,
    DateTime? expiry,
  }) async {
    await _storage.write(key: _googleAccessTokenKey, value: accessToken);
    if (refreshToken != null) {
      await _storage.write(key: _googleRefreshTokenKey, value: refreshToken);
    }
    if (expiry != null) {
      await _storage.write(
        key: _googleTokenExpiryKey,
        value: expiry.millisecondsSinceEpoch.toString(),
      );
    }
  }

  static Future<String?> getGoogleAccessToken() async {
    return await _storage.read(key: _googleAccessTokenKey);
  }

  static Future<String?> getGoogleRefreshToken() async {
    return await _storage.read(key: _googleRefreshTokenKey);
  }

  static Future<DateTime?> getGoogleTokenExpiry() async {
    final val = await _storage.read(key: _googleTokenExpiryKey);
    if (val == null) return null;
    final ms = int.tryParse(val);
    if (ms == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static const String _googleDriveAccessTokenKey = 'google_drive_access_token';
  static const String _googleDriveEmailKey = 'google_drive_email';
  static const String _googleDriveTokenExpiryKey = 'google_drive_token_expiry';
  static const String _googleDriveConnectedKey = 'google_drive_connected';

  static Future<void> saveGoogleDriveAuth({
    required String accessToken,
    required String email,
    DateTime? expiry,
  }) async {
    await _storage.write(key: _googleDriveAccessTokenKey, value: accessToken);
    await _storage.write(key: _googleDriveEmailKey, value: email);
    await _storage.write(key: _googleDriveConnectedKey, value: 'true');
    if (expiry != null) {
      await _storage.write(
        key: _googleDriveTokenExpiryKey,
        value: expiry.millisecondsSinceEpoch.toString(),
      );
    }
  }

  static Future<String?> getGoogleDriveAccessToken() async {
    return await _storage.read(key: _googleDriveAccessTokenKey);
  }

  static Future<String?> getGoogleDriveEmail() async {
    return await _storage.read(key: _googleDriveEmailKey);
  }

  static Future<bool> isGoogleDriveConnected() async {
    final val = await _storage.read(key: _googleDriveConnectedKey);
    return val == 'true';
  }

  static Future<void> clearGoogleDriveAuth() async {
    await _storage.delete(key: _googleDriveAccessTokenKey);
    await _storage.delete(key: _googleDriveEmailKey);
    await _storage.delete(key: _googleDriveTokenExpiryKey);
    await _storage.delete(key: _googleDriveConnectedKey);
  }

  /// Clears all stored credentials and OAuth tokens on this device.
  static Future<void> clearAll() async {
    await clearCredentials();
    try {
      await clearGoogleDriveAuth().timeout(_storageTimeout);
    } catch (_) {}
    try {
      await Future.wait([
        _storage.delete(key: _googleAccessTokenKey),
        _storage.delete(key: _googleRefreshTokenKey),
        _storage.delete(key: _googleTokenExpiryKey),
      ]).timeout(_storageTimeout);
    } catch (_) {}
    try {
      await _storage.deleteAll().timeout(_storageTimeout);
    } catch (_) {}
  }
}
