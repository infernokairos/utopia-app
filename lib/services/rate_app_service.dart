import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../widgets/rate_app_dialog.dart';
import '../widgets/utopia_snackbar.dart';
import 'app_update_service.dart';

/// Persisted user decision state for the Google Play Store rating prompt.
enum RateAppStatus {
  /// Eligible once minimum opens & cooldown checks pass.
  eligible,

  /// User tapped "Later" (or dismissed outside) and is temporarily snoozed.
  snoozed,

  /// User tapped "Already rated" or launched Play Store to rate.
  rated,

  /// User tapped "Don't show this again".
  permanentlyDismissed,
}

/// Action taken inside [RateAppDialog].
enum RateAppAction {
  rateNow,
  rateNowInApp,
  alreadyRated,
  later,
  dontShowAgain,
  dismissed,
}

/// Manages persistence, eligibility, lifecycle return handling, and superuser
/// testing reset for the "Rate UTOPIA on Play Store" pop-up.
class RateAppService extends ChangeNotifier {
  RateAppService._();

  static final RateAppService instance = RateAppService._();

  static const String statusPrefKey = 'rate_app_status';
  static const String snoozedAtPrefKey = 'rate_app_snoozed_at';
  static const String openCountPrefKey = 'rate_app_open_count';
  static const String pendingThanksPrefKey = 'rate_app_pending_thanks';
  static const String forceNextPromptPrefKey = 'rate_app_force_next_prompt';

  static const int minOpensBeforeFirstPrompt = 3;
  static const Duration snoozeCooldown = Duration(days: 5);
  static const Duration defaultFallbackThanksDelay = Duration(
    milliseconds: 1500,
  );

  static const String _statusEligible = 'eligible';
  static const String _statusSnoozed = 'snoozed';
  static const String _statusRated = 'rated';
  static const String _statusDismissed = 'dismissed';

  bool _loaded = false;
  Future<void>? _loadFuture;
  RateAppStatus _status = RateAppStatus.eligible;
  int? _snoozedAtMs;
  int _openCount = 0;
  bool _pendingThanks = false;
  bool _forceNextPrompt = false;
  bool _checkedThisSession = false;
  bool _isDialogOpen = false;

  _PlayStoreReturnObserver? _returnObserver;
  Timer? _fallbackThanksTimer;

  /// Test seam: overrides Google Play In-App Review in unit/widget tests.
  /// Should return `true` when the native star-rating sheet was shown and
  /// completed, or `false` to trigger the Play Store listing fallback.
  @visibleForTesting
  Future<bool> Function()? inAppReviewOverride;

  /// Test seam: overrides [AppUpdateService.openStore] in unit/widget tests.
  @visibleForTesting
  Future<bool> Function()? storeLauncherOverride;

  /// Test seam: overrides the fallback delay when app lifecycle does not pause.
  @visibleForTesting
  Duration fallbackThanksDelay = defaultFallbackThanksDelay;

  /// Test seam: overrides clock for deterministic cooldown tests.
  @visibleForTesting
  DateTime Function() nowProvider = DateTime.now;

  bool get isLoaded => _loaded;
  RateAppStatus get status => _status;
  int get openCount => _openCount;
  bool get pendingThanks => _pendingThanks;
  bool get forceNextPrompt => _forceNextPrompt;
  int? get snoozedAtMs => _snoozedAtMs;

  /// Loads persisted state once before evaluating eligibility.
  Future<void> load() {
    if (_loaded) return Future.value();
    return _loadFuture ??= _performLoad();
  }

  Future<void> ensureLoaded() => load();

  Future<void> _performLoad() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _status = _decodeStatus(prefs.getString(statusPrefKey));
      _snoozedAtMs = prefs.getInt(snoozedAtPrefKey);
      _openCount = prefs.getInt(openCountPrefKey) ?? 0;
      _pendingThanks = prefs.getBool(pendingThanksPrefKey) ?? false;
      _forceNextPrompt = prefs.getBool(forceNextPromptPrefKey) ?? false;
    } catch (_) {
      _status = RateAppStatus.eligible;
      _snoozedAtMs = null;
      _openCount = 0;
      _pendingThanks = false;
      _forceNextPrompt = false;
    } finally {
      _loaded = true;
      _loadFuture = null;
      notifyListeners();
    }
  }

  static RateAppStatus _decodeStatus(String? raw) {
    return switch (raw) {
      _statusRated => RateAppStatus.rated,
      _statusDismissed => RateAppStatus.permanentlyDismissed,
      _statusSnoozed => RateAppStatus.snoozed,
      _ => RateAppStatus.eligible,
    };
  }

  static String _encodeStatus(RateAppStatus status) {
    return switch (status) {
      RateAppStatus.eligible => _statusEligible,
      RateAppStatus.snoozed => _statusSnoozed,
      RateAppStatus.rated => _statusRated,
      RateAppStatus.permanentlyDismissed => _statusDismissed,
    };
  }

  /// Checks if a pending Play Store thank-you or rate prompt should be shown.
  /// Returns true if a dialog was displayed.
  Future<bool> maybeShowRateDialog(BuildContext context) async {
    await ensureLoaded();
    if (!context.mounted || _isDialogOpen) return false;

    // If the app was background-killed while the user was in Play Store,
    // finish greeting them on the next launch.
    if (_pendingThanks) {
      await _consumePendingThanks();
      if (!context.mounted) return false;
      await showThanksGreetingDialog(context);
      return true;
    }

    if (_forceNextPrompt) {
      await _consumeForceNextPrompt();
      _checkedThisSession = true;
      if (!context.mounted) return false;
      await showRateDialog(context);
      return true;
    }

    if (_checkedThisSession) return false;
    _checkedThisSession = true;

    if (_status == RateAppStatus.rated ||
        _status == RateAppStatus.permanentlyDismissed) {
      return false;
    }

    _openCount += 1;
    await _saveInt(openCountPrefKey, _openCount);

    if (_status == RateAppStatus.snoozed) {
      final snoozedAt = _snoozedAtMs ?? 0;
      final elapsedMs = nowProvider().millisecondsSinceEpoch - snoozedAt;
      if (elapsedMs < snoozeCooldown.inMilliseconds) {
        return false;
      }
      _status = RateAppStatus.eligible;
      _snoozedAtMs = null;
      await _persistStatus(RateAppStatus.eligible);
      notifyListeners();
    }

    if (_openCount < minOpensBeforeFirstPrompt) {
      return false;
    }

    if (!context.mounted) return false;
    await showRateDialog(context);
    return true;
  }

  /// Presents the "Rate UTOPIA on Play Store" pop-up and handles the chosen
  /// action (Rate on Play Store, Already rated, Later, Don't show this again).
  Future<RateAppAction> showRateDialog(BuildContext context) async {
    await ensureLoaded();
    if (!context.mounted || _isDialogOpen) {
      return RateAppAction.dismissed;
    }

    _isDialogOpen = true;
    RateAppAction result = RateAppAction.dismissed;
    try {
      final chosen = await showDialog<RateAppAction>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => RateAppDialog(
          onRatePressed: () async {
            HapticFeedback.lightImpact();
            final ratedInApp = await _tryInAppReview();
            if (ratedInApp) {
              await markAlreadyRated();
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop(RateAppAction.rateNowInApp);
              }
              return;
            }

            final launched = await _launchPlayStore();
            if (!launched) {
              if (dialogContext.mounted) {
                _safeSnackBar(
                  dialogContext,
                  message: 'Could not open Google Play Store right now.',
                  tone: UtopiaSnackBarTone.error,
                );
              }
              return;
            }
            await _markRatedPendingThanks();
            if (dialogContext.mounted) {
              Navigator.of(dialogContext).pop(RateAppAction.rateNow);
            }
          },
          onAlreadyRatedPressed: () async {
            HapticFeedback.selectionClick();
            await markAlreadyRated();
            if (dialogContext.mounted) {
              Navigator.of(dialogContext).pop(RateAppAction.alreadyRated);
            }
          },
          onLaterPressed: () async {
            HapticFeedback.selectionClick();
            await snooze();
            if (dialogContext.mounted) {
              Navigator.of(dialogContext).pop(RateAppAction.later);
            }
          },
          onDontShowAgainPressed: () async {
            HapticFeedback.selectionClick();
            await disableForever();
            if (dialogContext.mounted) {
              Navigator.of(dialogContext).pop(RateAppAction.dontShowAgain);
            }
          },
        ),
      );

      result = chosen ?? RateAppAction.dismissed;

      if (result == RateAppAction.dismissed) {
        await snooze();
      }
    } finally {
      _isDialogOpen = false;
    }

    if (!context.mounted) {
      if (result == RateAppAction.rateNow) {
        _watchForPlayStoreReturn(null);
      }
      return result;
    }

    switch (result) {
      case RateAppAction.rateNowInApp:
        await showThanksGreetingDialog(context);
      case RateAppAction.rateNow:
        _watchForPlayStoreReturn(context);
      case RateAppAction.alreadyRated:
        _safeSnackBar(
          context,
          message: "Thanks for already rating UTOPIA! We really appreciate it.",
          tone: UtopiaSnackBarTone.success,
        );
      case RateAppAction.later:
        _safeSnackBar(
          context,
          message: "No worries — we'll catch up with you later!",
          tone: UtopiaSnackBarTone.info,
        );
      case RateAppAction.dontShowAgain:
        _safeSnackBar(
          context,
          message: "Got it — we won't show this pop-up again.",
          tone: UtopiaSnackBarTone.info,
        );
      case RateAppAction.dismissed:
        break;
    }

    return result;
  }

  /// Presents the warm "thank you." greeting dialog after the user rates UTOPIA
  /// on Google Play Store.
  Future<void> showThanksGreetingDialog(BuildContext context) async {
    if (!context.mounted || _isDialogOpen) return;
    _isDialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => RateThanksDialog(
          onDone: () {
            HapticFeedback.selectionClick();
            Navigator.of(dialogContext).pop();
          },
        ),
      );
    } finally {
      _isDialogOpen = false;
    }
  }

  /// Attempts Google Play's native In-App Review sheet (1-5 star bottom
  /// sheet inside the app). Returns `true` only if the sheet actually took
  /// focus or stayed open long enough to indicate it was displayed; returns
  /// `false` if unavailable or silently suppressed by Play's quota / sideload,
  /// so the caller can fall back to opening the Play Store listing.
  Future<bool> _tryInAppReview() async {
    final override = inAppReviewOverride;
    if (override != null) {
      return override();
    }

    if (kIsWeb || !Platform.isAndroid) {
      return false;
    }

    try {
      final inAppReview = InAppReview.instance;
      if (!await inAppReview.isAvailable()) {
        return false;
      }

      final focusObserver = _InAppReviewFocusObserver();
      WidgetsBinding.instance.addObserver(focusObserver);
      final startedAt = nowProvider();
      try {
        await inAppReview.requestReview();
      } finally {
        WidgetsBinding.instance.removeObserver(focusObserver);
      }

      final elapsed = nowProvider().difference(startedAt);
      return focusObserver.lostFocus ||
          elapsed >= const Duration(milliseconds: 500);
    } catch (e) {
      debugPrint('RateAppService._tryInAppReview error: $e');
      return false;
    }
  }

  Future<bool> _launchPlayStore() async {
    final override = storeLauncherOverride;
    if (override != null) {
      return override();
    }
    return AppUpdateService.openStore();
  }

  void _watchForPlayStoreReturn(BuildContext? hostContext) {
    _cancelReturnWatcher();

    final observer = _PlayStoreReturnObserver(
      onResumedAfterBackground: () {
        unawaited(_deliverThanksGreeting(hostContext));
      },
    );
    _returnObserver = observer;
    WidgetsBinding.instance.addObserver(observer);

    // If the platform (e.g., desktop/web browser tab or widget test) does not
    // pause the Flutter app when launching the external store URL, greet after
    // a short delay instead of waiting indefinitely for a resume event.
    _fallbackThanksTimer = Timer(fallbackThanksDelay, () {
      if (_returnObserver != observer) return;
      if (!observer.sawBackground) {
        unawaited(_deliverThanksGreeting(hostContext));
      }
    });
  }

  Future<void> _deliverThanksGreeting(BuildContext? hostContext) async {
    _cancelReturnWatcher();
    if (!_pendingThanks) return;
    await _consumePendingThanks();

    if (hostContext != null && hostContext.mounted) {
      await showThanksGreetingDialog(hostContext);
      return;
    }
    final navCtx = navigatorKey.currentContext;
    if (navCtx != null && navCtx.mounted) {
      await showThanksGreetingDialog(navCtx);
    }
  }

  void _cancelReturnWatcher() {
    _fallbackThanksTimer?.cancel();
    _fallbackThanksTimer = null;
    final observer = _returnObserver;
    _returnObserver = null;
    if (observer != null) {
      WidgetsBinding.instance.removeObserver(observer);
    }
  }

  Future<void> _markRatedPendingThanks() async {
    _status = RateAppStatus.rated;
    _snoozedAtMs = null;
    _pendingThanks = true;
    _forceNextPrompt = false;
    _loaded = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(statusPrefKey, _statusRated);
      await prefs.remove(snoozedAtPrefKey);
      await prefs.setBool(pendingThanksPrefKey, true);
      await prefs.setBool(forceNextPromptPrefKey, false);
    } catch (_) {}
  }

  Future<void> _consumePendingThanks() async {
    _pendingThanks = false;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(pendingThanksPrefKey, false);
    } catch (_) {}
  }

  Future<void> _consumeForceNextPrompt() async {
    _forceNextPrompt = false;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(forceNextPromptPrefKey, false);
    } catch (_) {}
  }

  Future<void> markAlreadyRated() async {
    _status = RateAppStatus.rated;
    _snoozedAtMs = null;
    _pendingThanks = false;
    _forceNextPrompt = false;
    _loaded = true;
    notifyListeners();
    await _persistStatus(RateAppStatus.rated);
  }

  Future<void> snooze() async {
    final nowMs = nowProvider().millisecondsSinceEpoch;
    _status = RateAppStatus.snoozed;
    _snoozedAtMs = nowMs;
    _pendingThanks = false;
    _forceNextPrompt = false;
    _loaded = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(statusPrefKey, _statusSnoozed);
      await prefs.setInt(snoozedAtPrefKey, nowMs);
      await prefs.setBool(pendingThanksPrefKey, false);
      await prefs.setBool(forceNextPromptPrefKey, false);
    } catch (_) {}
  }

  Future<void> disableForever() async {
    _status = RateAppStatus.permanentlyDismissed;
    _snoozedAtMs = null;
    _pendingThanks = false;
    _forceNextPrompt = false;
    _loaded = true;
    notifyListeners();
    await _persistStatus(RateAppStatus.permanentlyDismissed);
  }

  Future<void> _persistStatus(RateAppStatus status) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(statusPrefKey, _encodeStatus(status));
      if (status != RateAppStatus.snoozed) {
        await prefs.remove(snoozedAtPrefKey);
      }
      await prefs.setBool(pendingThanksPrefKey, false);
      await prefs.setBool(forceNextPromptPrefKey, false);
    } catch (_) {}
  }

  Future<void> _saveInt(String key, int value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(key, value);
    } catch (_) {}
  }

  /// Resets all persisted rating prompt flags on this device and arms the
  /// pop-up for the next launch check so superusers can re-test the flow.
  Future<void> resetForSelf({bool armNextLaunch = true}) async {
    _cancelReturnWatcher();
    _status = RateAppStatus.eligible;
    _snoozedAtMs = null;
    _openCount = 0;
    _pendingThanks = false;
    _forceNextPrompt = armNextLaunch;
    _checkedThisSession = false;
    _loaded = true;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(statusPrefKey);
      await prefs.remove(snoozedAtPrefKey);
      await prefs.remove(openCountPrefKey);
      await prefs.remove(pendingThanksPrefKey);
      if (armNextLaunch) {
        await prefs.setBool(forceNextPromptPrefKey, true);
      } else {
        await prefs.remove(forceNextPromptPrefKey);
      }
    } catch (_) {}
  }

  void _safeSnackBar(
    BuildContext context, {
    required String message,
    required UtopiaSnackBarTone tone,
  }) {
    if (!context.mounted) return;
    if (ScaffoldMessenger.maybeOf(context) == null) return;
    showUtopiaSnackBar(context, message: message, tone: tone);
  }

  @visibleForTesting
  void resetForTesting({
    bool loaded = false,
    RateAppStatus status = RateAppStatus.eligible,
    int? snoozedAtMs,
    int openCount = 0,
    bool pendingThanks = false,
    bool forceNextPrompt = false,
  }) {
    _cancelReturnWatcher();
    _loaded = loaded;
    _loadFuture = null;
    _status = status;
    _snoozedAtMs = snoozedAtMs;
    _openCount = openCount;
    _pendingThanks = pendingThanks;
    _forceNextPrompt = forceNextPrompt;
    _checkedThisSession = false;
    _isDialogOpen = false;
    inAppReviewOverride = null;
    storeLauncherOverride = null;
    fallbackThanksDelay = defaultFallbackThanksDelay;
    nowProvider = DateTime.now;
    notifyListeners();
  }
}

class _InAppReviewFocusObserver with WidgetsBindingObserver {
  bool lostFocus = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      lostFocus = true;
    }
  }
}

class _PlayStoreReturnObserver with WidgetsBindingObserver {
  _PlayStoreReturnObserver({required this.onResumedAfterBackground});

  final VoidCallback onResumedAfterBackground;
  bool sawBackground = false;
  bool _triggered = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_triggered) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      sawBackground = true;
    } else if (state == AppLifecycleState.resumed && sawBackground) {
      _triggered = true;
      onResumedAfterBackground();
    }
  }
}
