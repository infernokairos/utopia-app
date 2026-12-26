import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists global opt-out state for the "Do you know?" discovery box and
/// tracks per-session dismissals so dismissing once hides a card temporarily
/// while choosing "Don't show again" permanently disables the entire feature.
class DoYouKnowService extends ChangeNotifier {
  DoYouKnowService._();

  static final DoYouKnowService instance = DoYouKnowService._();

  static const String permanentlyDisabledPrefKey =
      'do_you_know_permanently_disabled';

  bool _loaded = false;
  bool _permanentlyDisabled = false;
  Future<void>? _loadFuture;
  final Set<String> _sessionDismissedSections = <String>{};
  final Map<String, int> _tipIndices = <String, int>{};

  bool get isLoaded => _loaded;
  bool get isPermanentlyDisabled => _permanentlyDisabled;

  /// Whether the box should currently render for [sectionId].
  bool isVisibleFor(String sectionId) {
    if (!_loaded || _permanentlyDisabled) return false;
    return !_sessionDismissedSections.contains(sectionId);
  }

  /// Active tip index remembered for [sectionId] during this session.
  int tipIndexFor(String sectionId, int tipCount) {
    if (tipCount <= 0) return 0;
    final stored = _tipIndices[sectionId] ?? 0;
    return stored % tipCount;
  }

  void setTipIndex(String sectionId, int index, int tipCount) {
    if (tipCount <= 0) return;
    final normalized = ((index % tipCount) + tipCount) % tipCount;
    if (_tipIndices[sectionId] == normalized) return;
    _tipIndices[sectionId] = normalized;
  }

  /// Preloads the permanent opt-out flag before UI renders to prevent flicker.
  Future<void> load() {
    if (_loaded) return Future.value();
    return _loadFuture ??= _performLoad();
  }

  /// Ensures preferences are loaded if [load] was not called at app startup.
  Future<void> ensureLoaded() => load();

  Future<void> _performLoad() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _permanentlyDisabled = prefs.getBool(permanentlyDisabledPrefKey) ?? false;
    } catch (_) {
      _permanentlyDisabled = false;
    } finally {
      _loaded = true;
      _loadFuture = null;
      notifyListeners();
    }
  }

  /// Hides the box on [sectionId] for the rest of the current app session.
  void dismissForSession(String sectionId) {
    if (_sessionDismissedSections.add(sectionId)) {
      notifyListeners();
    }
  }

  /// Permanently disables the "Do you know?" feature across the whole app.
  Future<void> disableForever() async {
    if (!_permanentlyDisabled) {
      _permanentlyDisabled = true;
      _loaded = true;
      notifyListeners();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(permanentlyDisabledPrefKey, true);
    } catch (_) {}
  }

  /// Resets opt-out and session dismissals on this device for superuser testing.
  Future<void> resetForSelf() async {
    _permanentlyDisabled = false;
    _loaded = true;
    _sessionDismissedSections.clear();
    _tipIndices.clear();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(permanentlyDisabledPrefKey);
    } catch (_) {}
  }

  bool get hasSessionDismissals => _sessionDismissedSections.isNotEmpty;

  @visibleForTesting
  void resetForTesting({
    bool loaded = false,
    bool permanentlyDisabled = false,
  }) {
    _loaded = loaded;
    _permanentlyDisabled = permanentlyDisabled;
    _loadFuture = null;
    _sessionDismissedSections.clear();
    _tipIndices.clear();
    notifyListeners();
  }
}
