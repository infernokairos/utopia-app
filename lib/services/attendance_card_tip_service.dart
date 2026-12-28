import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Tracks app opens and dismissal state for the Home attendance card
/// long-press discovery tip ("Long press to change this").
class AttendanceCardTipService extends ChangeNotifier {
  AttendanceCardTipService._();

  static final AttendanceCardTipService instance = AttendanceCardTipService._();

  static const String openCountPrefKey = 'attendance_card_tip_open_count';
  static const String dontShowAgainPrefKey =
      'attendance_card_tip_dont_show_again';

  /// Show the tip indicator once the user has opened the app a few times.
  static const int minOpensBeforePrompt = 3;

  bool _loaded = false;
  Future<void>? _loadFuture;
  int _openCount = 0;
  bool _permanentlyDisabled = false;
  bool _dismissedThisSession = false;
  bool _recordedThisSession = false;

  bool get isLoaded => _loaded;
  int get openCount => _openCount;
  bool get isPermanentlyDisabled => _permanentlyDisabled;
  bool get isDismissedThisSession => _dismissedThisSession;

  /// Whether the tip indicator should currently be displayed beneath the
  /// Home attendance card.
  bool get shouldShowTip {
    if (!_loaded || _permanentlyDisabled || _dismissedThisSession) {
      return false;
    }
    return _openCount >= minOpensBeforePrompt;
  }

  /// Preloads persisted state before UI builds to avoid layout flicker.
  Future<void> load() {
    if (_loaded) return Future.value();
    return _loadFuture ??= _performLoad();
  }

  Future<void> ensureLoaded() => load();

  Future<void> _performLoad() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _openCount = prefs.getInt(openCountPrefKey) ?? 0;
      _permanentlyDisabled = prefs.getBool(dontShowAgainPrefKey) ?? false;
    } catch (_) {
      _openCount = 0;
      _permanentlyDisabled = false;
    } finally {
      _loaded = true;
      _loadFuture = null;
      notifyListeners();
    }
  }

  /// Increments the app-open counter once per session when Home initializes.
  Future<void> recordAppOpen() async {
    await ensureLoaded();
    if (_recordedThisSession) return;
    _recordedThisSession = true;
    if (_permanentlyDisabled) return;

    _openCount += 1;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(openCountPrefKey, _openCount);
    } catch (_) {}
  }

  /// Dismisses the tip when the user taps "OK", optionally opting out forever
  /// if "Don't show this again" is checked.
  Future<void> acknowledge({required bool dontShowAgain}) async {
    var changed = false;
    if (!_dismissedThisSession) {
      _dismissedThisSession = true;
      changed = true;
    }
    if (dontShowAgain && !_permanentlyDisabled) {
      _permanentlyDisabled = true;
      _loaded = true;
      changed = true;
    }
    if (changed) {
      notifyListeners();
    }
    if (dontShowAgain) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(dontShowAgainPrefKey, true);
      } catch (_) {}
    }
  }

  /// Hides the tip for the current session (e.g. after long-pressing the card).
  void dismissForSession() {
    if (_dismissedThisSession) return;
    _dismissedThisSession = true;
    notifyListeners();
  }

  /// Resets in-memory per-session flags on sign-out without wiping preferences.
  void resetSession() {
    _recordedThisSession = false;
    _dismissedThisSession = false;
    notifyListeners();
  }

  /// Clears all persisted and in-memory state (e.g. account deletion).
  Future<void> resetForSelf() async {
    _openCount = 0;
    _permanentlyDisabled = false;
    _dismissedThisSession = false;
    _recordedThisSession = false;
    _loaded = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(openCountPrefKey);
      await prefs.remove(dontShowAgainPrefKey);
    } catch (_) {}
  }

  @visibleForTesting
  void resetForTesting({
    bool loaded = false,
    int openCount = 0,
    bool permanentlyDisabled = false,
    bool dismissedThisSession = false,
    bool recordedThisSession = false,
  }) {
    _loaded = loaded;
    _loadFuture = null;
    _openCount = openCount;
    _permanentlyDisabled = permanentlyDisabled;
    _dismissedThisSession = dismissedThisSession;
    _recordedThisSession = recordedThisSession;
    notifyListeners();
  }
}
