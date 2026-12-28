import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/delve_models.dart';
import '../services/platform_support.dart';

/// Abstraction over cloud workspace persistence so sync logic is testable.
abstract class CloudWorkspaceStore {
  String? get currentUserId;
  Stream<String?> authUserIdChanges();
  Future<Map<String, dynamic>?> fetchWorkspace(String uid);
  Future<void> saveWorkspace(String uid, Map<String, dynamic> payload);
  Stream<Map<String, dynamic>?> watchWorkspace(String uid);
}

class FirestoreWorkspaceStore implements CloudWorkspaceStore {
  @override
  String? get currentUserId {
    if (Firebase.apps.isEmpty) return null;
    try {
      return FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<String?> authUserIdChanges() {
    if (Firebase.apps.isEmpty) return const Stream.empty();
    return FirebaseAuth.instance
        .authStateChanges()
        .map((user) => user?.uid)
        .distinct();
  }

  DocumentReference<Map<String, dynamic>> _docRef(String uid) {
    return FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('workspace')
        .doc('state');
  }

  static dynamic _normalizeValue(dynamic value) {
    if (value is Timestamp) {
      return value.toDate().toUtc().toIso8601String();
    }
    if (value is Map) {
      return {
        for (final entry in value.entries)
          entry.key.toString(): _normalizeValue(entry.value),
      };
    }
    if (value is List) {
      return value.map(_normalizeValue).toList();
    }
    return value;
  }

  static Map<String, dynamic>? _normalizeSnapshot(
    DocumentSnapshot<Map<String, dynamic>> snap,
  ) {
    if (!snap.exists || snap.data() == null) return null;
    final normalized = _normalizeValue(snap.data()!);
    return normalized is Map<String, dynamic> ? normalized : null;
  }

  @override
  Future<Map<String, dynamic>?> fetchWorkspace(String uid) async {
    if (Firebase.apps.isEmpty) return null;
    final snap = await _docRef(uid).get();
    return _normalizeSnapshot(snap);
  }

  @override
  Future<void> saveWorkspace(String uid, Map<String, dynamic> payload) async {
    if (Firebase.apps.isEmpty) return;
    await _docRef(uid).set({
      ...payload,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Stream<Map<String, dynamic>?> watchWorkspace(String uid) {
    if (Firebase.apps.isEmpty) return const Stream.empty();
    return _docRef(uid)
        .snapshots()
        .where((snap) => !snap.metadata.hasPendingWrites)
        .map(_normalizeSnapshot);
  }
}

class DelveState {
  final List<VocabSlip> slips;
  final List<StudyPacket> packets;
  final Set<String> achievedDates; // "yyyy-MM-dd" days when a deck was completed
  final String archiveDrawDate; // YYYY-MM-DD
  final List<String> archiveDrawSlipIds;
  final List<String> archiveCheckedIds;
  final int streakDays;
  final String lastStudyDate; // YYYY-MM-DD
  final int totalReviewsCompleted;
  final bool isLoaded;
  final DateTime? updatedAt;
  final bool clearedByUser;
  final bool hasPendingCloudSync;
  final bool isSyncing;
  final String? syncError;
  final DateTime? lastSyncedAt;

  const DelveState({
    this.slips = const [],
    this.packets = const [],
    this.achievedDates = const {},
    this.archiveDrawDate = '',
    this.archiveDrawSlipIds = const [],
    this.archiveCheckedIds = const [],
    this.streakDays = 0,
    this.lastStudyDate = '',
    this.totalReviewsCompleted = 0,
    this.isLoaded = false,
    this.updatedAt,
    this.clearedByUser = false,
    this.hasPendingCloudSync = false,
    this.isSyncing = false,
    this.syncError,
    this.lastSyncedAt,
  });

  bool get hasMeaningfulData =>
      slips.isNotEmpty || achievedDates.isNotEmpty || totalReviewsCompleted > 0;

  List<VocabSlip> get archivedSlips =>
      slips.where((s) => s.isArchived).toList();

  List<VocabSlip> slipsInPacket(String packetId) =>
      slips.where((s) => !s.isArchived && s.packetId == packetId).toList();

  StudyPacket? get openPacket {
    for (final p in packets) {
      if (p.isOpen) return p;
    }
    return null;
  }

  /// Strict 1-deck-per-day rule: returns at most ONE deck scheduled for today (oldest due first).
  StudyPacket? todayDueDeck(DateTime now) {
    final due = packets
        .where((p) => p.isDueOn(now) && slipsInPacket(p.id).isNotEmpty)
        .toList()
      ..sort((a, b) {
        final aDate = a.nextReviewAt ?? a.createdAt;
        final bDate = b.nextReviewAt ?? b.createdAt;
        return aDate.compareTo(bDate);
      });
    return due.isNotEmpty ? due.first : null;
  }

  /// Sealed deck already reviewed earlier today (so the user can still view today's deck).
  StudyPacket? todayReviewedDeck(DateTime now) {
    final reviewed = packets.where((p) {
      final rev = p.lastReviewedAt;
      if (p.isOpen || rev == null || slipsInPacket(p.id).isEmpty) return false;
      return rev.year == now.year &&
          rev.month == now.month &&
          rev.day == now.day;
    }).toList()
      ..sort((a, b) => b.lastReviewedAt!.compareTo(a.lastReviewedAt!));
    return reviewed.isNotEmpty ? reviewed.first : null;
  }

  /// Nearest upcoming sealed deck.
  StudyPacket? nextScheduledDeck(DateTime now) {
    final list = scheduledDecks(now);
    return list.isNotEmpty ? list.first : null;
  }

  /// All active sealed decks sorted by next review date.
  List<StudyPacket> scheduledDecks(DateTime now) {
    final list = packets
        .where((p) => !p.isOpen && slipsInPacket(p.id).isNotEmpty)
        .toList()
      ..sort((a, b) => a.daysUntilDue(now).compareTo(b.daysUntilDue(now)));
    return list;
  }

  List<VocabSlip> get remainingArchiveDrawSlips {
    final map = {for (final s in slips) s.id: s};
    return [
      for (final id in archiveDrawSlipIds)
        if (!archiveCheckedIds.contains(id) &&
            map[id] != null &&
            map[id]!.isArchived)
          map[id]!,
    ];
  }

  List<VocabSlip> get todayArchiveDrawSlips {
    final map = {for (final s in slips) s.id: s};
    return [
      for (final id in archiveDrawSlipIds)
        if (map[id] != null) map[id]!,
    ];
  }

  DelveState copyWith({
    List<VocabSlip>? slips,
    List<StudyPacket>? packets,
    Set<String>? achievedDates,
    String? archiveDrawDate,
    List<String>? archiveDrawSlipIds,
    List<String>? archiveCheckedIds,
    int? streakDays,
    String? lastStudyDate,
    int? totalReviewsCompleted,
    bool? isLoaded,
    DateTime? updatedAt,
    bool clearUpdatedAt = false,
    bool? clearedByUser,
    bool? hasPendingCloudSync,
    bool? isSyncing,
    String? syncError,
    bool clearSyncError = false,
    DateTime? lastSyncedAt,
  }) {
    return DelveState(
      slips: slips ?? this.slips,
      packets: packets ?? this.packets,
      achievedDates: achievedDates ?? this.achievedDates,
      archiveDrawDate: archiveDrawDate ?? this.archiveDrawDate,
      archiveDrawSlipIds: archiveDrawSlipIds ?? this.archiveDrawSlipIds,
      archiveCheckedIds: archiveCheckedIds ?? this.archiveCheckedIds,
      streakDays: streakDays ?? this.streakDays,
      lastStudyDate: lastStudyDate ?? this.lastStudyDate,
      totalReviewsCompleted:
          totalReviewsCompleted ?? this.totalReviewsCompleted,
      isLoaded: isLoaded ?? this.isLoaded,
      updatedAt: clearUpdatedAt ? null : (updatedAt ?? this.updatedAt),
      clearedByUser: clearedByUser ?? this.clearedByUser,
      hasPendingCloudSync: hasPendingCloudSync ?? this.hasPendingCloudSync,
      isSyncing: isSyncing ?? this.isSyncing,
      syncError: clearSyncError ? null : (syncError ?? this.syncError),
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    );
  }

  Map<String, dynamic> toJson() {
    final sortedAchieved = achievedDates.toList()..sort();
    return {
      'version': 3,
      'exportedAt': DateTime.now().toIso8601String(),
      'clientUpdatedAt': updatedAt?.toUtc().toIso8601String(),
      'clearedByUser': clearedByUser,
      'slips': slips.map((s) => s.toJson()).toList(),
      'packets': packets.map((p) => p.toJson()).toList(),
      'achievedDates': sortedAchieved,
      'archiveDrawDate': archiveDrawDate,
      'archiveDrawSlipIds': archiveDrawSlipIds,
      'archiveCheckedIds': archiveCheckedIds,
      'streakDays': streakDays,
      'lastStudyDate': lastStudyDate,
      'totalReviewsCompleted': totalReviewsCompleted,
    };
  }

  static int _parseInt(dynamic value, {int fallback = 0}) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  factory DelveState.fromJson(Map<String, dynamic> json) {
    final rawSlips = (json['slips'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((m) => VocabSlip.fromJson(Map<String, dynamic>.from(m)))
        .where((s) => s.word.isNotEmpty)
        .toList();
    final rawPackets = (json['packets'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((m) => StudyPacket.fromJson(Map<String, dynamic>.from(m)))
        .toList();
    final rawAchieved = {
      for (final item in (json['achievedDates'] as List<dynamic>? ?? const []))
        if (item != null && item.toString().isNotEmpty) item.toString(),
    };
    final parsedUpdatedAt = VocabSlip.parseDateTime(json['clientUpdatedAt']) ??
        VocabSlip.parseDateTime(json['updatedAt']) ??
        VocabSlip.parseDateTime(json['exportedAt']);

    return DelveState(
      slips: rawSlips,
      packets: rawPackets,
      achievedDates: rawAchieved,
      archiveDrawDate: json['archiveDrawDate']?.toString() ?? '',
      archiveDrawSlipIds: [
        for (final item
            in (json['archiveDrawSlipIds'] as List<dynamic>? ?? const []))
          if (item != null) item.toString(),
      ],
      archiveCheckedIds: [
        for (final item
            in (json['archiveCheckedIds'] as List<dynamic>? ?? const []))
          if (item != null) item.toString(),
      ],
      streakDays: _parseInt(json['streakDays']),
      lastStudyDate: json['lastStudyDate']?.toString() ?? '',
      totalReviewsCompleted: _parseInt(json['totalReviewsCompleted']),
      isLoaded: true,
      updatedAt: parsedUpdatedAt,
      clearedByUser: json['clearedByUser'] == true,
    );
  }
}

class DelveController extends ChangeNotifier {
  static final DelveController instance = DelveController();

  /// Registered by [NotificationService] at app startup so Delve stays decoupled
  /// from global app navigation imports.
  static Future<void> Function(bool enabled)? onSyncReminders;
  static Future<bool> Function()? onSendTestReminder;
  static Future<bool> Function()? onCheckNotificationPermissions;
  static Future<void> Function()? onRequestNotificationPermissions;

  static const _prefsKey = 'delve_workspace_v2';
  static const _pendingSyncKeyPrefix = 'delve_pending_sync_v1';
  static const _lastCloudUpdatedKeyPrefix = 'delve_last_cloud_ts_v1';
  static const _kSuggestions = 'delve_pref_suggestions';
  static const _kFontId = 'delve_font_id_v2';
  static const _kNotifEnabled = 'delve_notif_enabled';
  static const _kNotifTimes = 'delve_notif_times';
  static const _kSeenHowToPlay = 'delve_seen_how_to_play_v1';
  static const int maxReminderSlots = 6;

  final CloudWorkspaceStore _cloud;
  DelveState _state = _buildEmptyWorkspaceState();
  bool _autoSuggestions = true;
  String _fontId = 'inter';
  DelveReminderPrefs _reminderPrefs = const DelveReminderPrefs();
  bool _prefsLoaded = false;
  bool _hasSeenHowToPlay = false;
  int _currentTab = 0;
  int _wordFocusRequestId = 0;

  late Future<void> _loadFuture;
  StreamSubscription<String?>? _authSub;
  StreamSubscription<Map<String, dynamic>?>? _cloudSub;
  String? _activeUid;
  String? _subscribedUid;
  Future<void>? _syncInFlight;
  bool _isPushingToCloud = false;
  bool _pushAgainRequested = false;
  int _mutationSeq = 0;
  int _idCounter = 0;
  bool _disposed = false;

  DelveController({CloudWorkspaceStore? cloudStore})
      : _cloud = cloudStore ?? FirestoreWorkspaceStore() {
    _activeUid = _cloud.currentUserId;
    _loadFuture = _initialize();
    _authSub = _cloud.authUserIdChanges().listen(_onAuthUserChanged);
    if (_activeUid != null) {
      unawaited(syncWithCloud());
    }
  }

  DelveState get state => _state;
  bool get autoSuggestions => _autoSuggestions;
  String get fontId => _fontId;
  DelveFontPreset get fontPreset => DelveFonts.getPreset(_fontId);
  DelveReminderPrefs get reminderPrefs => _reminderPrefs;
  bool get hasSeenHowToPlay => _hasSeenHowToPlay;
  bool get isNewBadgeVisible => _prefsLoaded && !_hasSeenHowToPlay;
  int get currentTab => _currentTab;
  int get wordFocusRequestId => _wordFocusRequestId;
  bool get isSignedIn => _cloud.currentUserId != null;

  void setTab(int index) {
    if (_currentTab == index) return;
    _currentTab = index;
    _notify();
  }

  /// Switches to the New Slip tab and requests focus on the word input.
  void openNewSlipAndFocus() {
    _currentTab = 2;
    _wordFocusRequestId++;
    _notify();
  }

  void _setState(DelveState next) {
    _state = next;
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _authSub?.cancel();
    _cloudSub?.cancel();
    super.dispose();
  }

  static String _workspacePrefsKey(String? uid) =>
      uid == null ? _prefsKey : '${_prefsKey}_$uid';

  static String _pendingPrefsKey(String? uid) =>
      '${_pendingSyncKeyPrefix}_${uid ?? 'local'}';

  static String _lastCloudUpdatedPrefsKey(String? uid) =>
      '${_lastCloudUpdatedKeyPrefix}_${uid ?? 'local'}';

  Future<void> _initialize() async {
    await _loadPrefs();
    await _loadFromPrefs(uid: _activeUid);
    if (_reminderPrefs.enabled &&
        _reminderPrefs.activeSlots.isNotEmpty &&
        PlatformSupport.supportsNotifications) {
      unawaited(onSyncReminders?.call(true) ?? Future.value());
    }
  }

  Future<void> _loadPrefs() async {
    try {
      final p = await SharedPreferences.getInstance();
      _autoSuggestions = p.getBool(_kSuggestions) ?? true;
      _fontId = p.getString(_kFontId) ?? 'inter';
      _reminderPrefs = _readReminderPrefsSync(p);
      _hasSeenHowToPlay = p.getBool(_kSeenHowToPlay) ?? false;
    } catch (_) {
    } finally {
      _prefsLoaded = true;
      _notify();
    }
  }

  /// Returns true if Delve has not yet shown the initial "How to play" guide.
  Future<bool> shouldShowInitialHowToPlay() async {
    await _loadFuture;
    return !_hasSeenHowToPlay;
  }

  /// Marks the "How to play" guide as seen and hides the "NEW" badge.
  Future<void> markHowToPlaySeen() async {
    if (_hasSeenHowToPlay) return;
    _hasSeenHowToPlay = true;
    _notify();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kSeenHowToPlay, true);
    } catch (_) {}
  }

  static DelveReminderPrefs _readReminderPrefsSync(SharedPreferences p) {
    final enabled = p.getBool(_kNotifEnabled) ?? false;
    final rawTimes = p.getString(_kNotifTimes);
    if (rawTimes != null && rawTimes.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawTimes);
        if (decoded is List) {
          final parsed = decoded
              .whereType<Map>()
              .map((m) =>
                  DelveReminderSlot.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          if (parsed.isNotEmpty) {
            parsed.sort((a, b) =>
                a.minutesFromMidnight.compareTo(b.minutesFromMidnight));
            return DelveReminderPrefs(enabled: enabled, slots: parsed);
          }
        }
      } catch (_) {}
    }
    return DelveReminderPrefs(
      enabled: enabled,
      slots: DelveReminderPrefs.defaultSlots,
    );
  }

  static Future<DelveReminderPrefs> loadSavedReminderPrefs() async {
    final p = await SharedPreferences.getInstance();
    return _readReminderPrefsSync(p);
  }

  Future<void> setAutoSuggestions(bool value) async {
    _autoSuggestions = value;
    _notify();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kSuggestions, value);
    } catch (_) {}
  }

  Future<void> setFont(String fontId) async {
    _fontId = fontId;
    _notify();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kFontId, fontId);
    } catch (_) {}
  }

  Future<void> _saveReminderPrefs(DelveReminderPrefs next) async {
    final sortedSlots = List<DelveReminderSlot>.from(next.slots)
      ..sort((a, b) => a.minutesFromMidnight.compareTo(b.minutesFromMidnight));
    _reminderPrefs = next.copyWith(slots: sortedSlots);
    _notify();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kNotifEnabled, _reminderPrefs.enabled);
      await p.setString(
        _kNotifTimes,
        jsonEncode(_reminderPrefs.slots.map((s) => s.toJson()).toList()),
      );
    } catch (_) {}

    final shouldEnable =
        _reminderPrefs.enabled && _reminderPrefs.activeSlots.isNotEmpty;
    await onSyncReminders?.call(shouldEnable);
  }

  Future<void> setRemindersEnabled(bool enabled) async {
    await _loadFuture;
    await _saveReminderPrefs(_reminderPrefs.copyWith(enabled: enabled));
  }

  Future<void> toggleReminderSlot(int index, bool enabled) async {
    await _loadFuture;
    if (index < 0 || index >= _reminderPrefs.slots.length) return;
    final nextSlots = List<DelveReminderSlot>.from(_reminderPrefs.slots);
    nextSlots[index] = nextSlots[index].copyWith(enabled: enabled);
    await _saveReminderPrefs(_reminderPrefs.copyWith(slots: nextSlots));
  }

  Future<void> updateReminderSlotTime(int index, int hour, int minute) async {
    await _loadFuture;
    if (index < 0 || index >= _reminderPrefs.slots.length) return;
    final nextSlots = List<DelveReminderSlot>.from(_reminderPrefs.slots);
    nextSlots[index] = nextSlots[index].copyWith(
      hour: hour,
      minute: minute,
      enabled: true,
    );
    await _saveReminderPrefs(
      _reminderPrefs.copyWith(enabled: true, slots: nextSlots),
    );
  }

  Future<bool> addReminderTime(int hour, int minute) async {
    await _loadFuture;
    if (_reminderPrefs.slots.length >= maxReminderSlots) return false;
    final alreadyExists = _reminderPrefs.slots.any(
      (s) => s.hour == hour && s.minute == minute,
    );
    if (alreadyExists) {
      final idx = _reminderPrefs.slots.indexWhere(
        (s) => s.hour == hour && s.minute == minute,
      );
      await toggleReminderSlot(idx, true);
      if (!_reminderPrefs.enabled) {
        await setRemindersEnabled(true);
      }
      return true;
    }
    final nextSlots = [
      ..._reminderPrefs.slots,
      DelveReminderSlot(hour: hour, minute: minute, enabled: true),
    ];
    await _saveReminderPrefs(
      _reminderPrefs.copyWith(enabled: true, slots: nextSlots),
    );
    return true;
  }

  Future<void> removeReminderSlot(int index) async {
    await _loadFuture;
    if (index < 0 || index >= _reminderPrefs.slots.length) return;
    final nextSlots = List<DelveReminderSlot>.from(_reminderPrefs.slots)
      ..removeAt(index);
    await _saveReminderPrefs(
      _reminderPrefs.copyWith(
        enabled: nextSlots.isEmpty ? false : _reminderPrefs.enabled,
        slots: nextSlots,
      ),
    );
  }

  Future<void> applyReminderPreset(List<DelveReminderSlot> slots) async {
    await _loadFuture;
    await _saveReminderPrefs(
      DelveReminderPrefs(enabled: true, slots: slots),
    );
  }

  void _onAuthUserChanged(String? uid) {
    if (uid == null) {
      _cloudSub?.cancel();
      _cloudSub = null;
      _subscribedUid = null;
      _activeUid = null;
      _mutationSeq++;
      _setState(_buildEmptyWorkspaceState());
      return;
    }

    if (uid != _activeUid) {
      _cloudSub?.cancel();
      _cloudSub = null;
      _subscribedUid = null;
      _activeUid = uid;
      _mutationSeq++;
      _setState(_buildEmptyWorkspaceState());
      _loadFuture = _initialize();
    }
    unawaited(syncWithCloud());
  }

  void _attachCloudWatcher(String uid) {
    if (_subscribedUid == uid && _cloudSub != null) return;
    _cloudSub?.cancel();
    _subscribedUid = uid;
    _cloudSub = _cloud.watchWorkspace(uid).listen(
      (cloudRaw) {
        if (cloudRaw == null) return;
        unawaited(_handleRealtimeCloudSnapshot(uid, cloudRaw));
      },
      onError: (Object error) {
        if (_disposed) return;
        _setState(_state.copyWith(syncError: _friendlySyncError(error)));
      },
    );
  }

  static String _dateKey(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  static DateTime _dayOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  /// Finds the nearest calendar day >= desiredDay that has NO other scheduled deck.
  static DateTime _findNextFreeReviewDay(
    DateTime desiredDay,
    List<StudyPacket> packets, {
    String? excludePacketId,
  }) {
    final occupied = <String>{
      for (final p in packets)
        if (!p.isOpen && p.id != excludePacketId && p.nextReviewAt != null)
          _dateKey(p.nextReviewAt!),
    };
    var candidate = _dayOnly(desiredDay);
    while (occupied.contains(_dateKey(candidate))) {
      candidate = candidate.add(const Duration(days: 1));
    }
    return candidate;
  }

  static DelveState _buildEmptyWorkspaceState() {
    final today = _dayOnly(DateTime.now());
    return DelveState(
      slips: const [],
      packets: [
        StudyPacket(
          id: 'pkt_1',
          number: 1,
          isOpen: true,
          stage: 0,
          createdAt: today,
        ),
      ],
      achievedDates: const {},
      archiveDrawDate: _dateKey(today),
      archiveDrawSlipIds: const [],
      archiveCheckedIds: const [],
      streakDays: 0,
      lastStudyDate: '',
      totalReviewsCompleted: 0,
      isLoaded: true,
    );
  }

  /// Any scheduled deck whose review date is strictly before today resets to stage 0 (Day 2)
  /// and is placed on the nearest free calendar day >= today.
  static ({DelveState state, bool changed}) _resetMissedDecksIfNeeded(
    DelveState current,
    DateTime now,
  ) {
    final today = _dayOnly(now);
    bool changed = false;
    var updatedPackets = List<StudyPacket>.from(current.packets);

    final missedIds = <String>[];
    for (final p in updatedPackets) {
      if (!p.isOpen &&
          p.nextReviewAt != null &&
          current.slipsInPacket(p.id).isNotEmpty) {
        final dueDay = _dayOnly(p.nextReviewAt!);
        if (dueDay.isBefore(today)) {
          missedIds.add(p.id);
        }
      }
    }

    if (missedIds.isEmpty) {
      return (state: current, changed: false);
    }

    updatedPackets = [
      for (final p in updatedPackets)
        if (missedIds.contains(p.id)) p.copyWith(clearNextReviewAt: true) else p,
    ];

    for (final id in missedIds) {
      final freeDay = _findNextFreeReviewDay(
        today,
        updatedPackets,
        excludePacketId: id,
      );
      updatedPackets = [
        for (final p in updatedPackets)
          if (p.id == id)
            p.copyWith(
              stage: 0,
              nextReviewAt: freeDay,
            )
          else
            p,
      ];
      changed = true;
    }

    return (
      state: current.copyWith(packets: updatedPackets),
      changed: changed,
    );
  }

  static DelveState _ensureDailyArchiveDraw(DelveState current, DateTime now) {
    final todayKey = _dateKey(now);
    final archived = current.archivedSlips;

    if (archived.isEmpty) {
      return current.copyWith(
        archiveDrawDate: todayKey,
        archiveDrawSlipIds: const [],
        archiveCheckedIds: const [],
      );
    }

    if (current.archiveDrawDate == todayKey &&
        current.archiveDrawSlipIds.isNotEmpty) {
      return current;
    }

    final rng = math.Random(now.year * 10000 + now.month * 100 + now.day);
    final pool = List<VocabSlip>.from(archived)..shuffle(rng);
    pool.sort((a, b) {
      final aTime = a.lastReviewedAt ?? a.archivedAt ?? a.createdAt;
      final bTime = b.lastReviewedAt ?? b.archivedAt ?? b.createdAt;
      return aTime.compareTo(bTime);
    });

    final drawIds = pool.take(2).map((s) => s.id).toList();
    return current.copyWith(
      archiveDrawDate: todayKey,
      archiveDrawSlipIds: drawIds,
      archiveCheckedIds: const [],
    );
  }

  DelveState _bumpStreak(
    DelveState current,
    DateTime now,
    int reviewIncrement, {
    bool markDeckAchieved = true,
  }) {
    final todayKey = _dateKey(now);
    final yesterdayKey = _dateKey(now.subtract(const Duration(days: 1)));

    int nextStreak = current.streakDays;
    if (current.lastStudyDate == todayKey) {
      nextStreak = math.max(1, current.streakDays);
    } else if (current.lastStudyDate == yesterdayKey) {
      nextStreak = current.streakDays + 1;
    } else {
      nextStreak = 1;
    }

    final nextAchieved = markDeckAchieved
        ? {...current.achievedDates, todayKey}
        : current.achievedDates;

    return current.copyWith(
      achievedDates: nextAchieved,
      streakDays: nextStreak,
      lastStudyDate: todayKey,
      totalReviewsCompleted: current.totalReviewsCompleted + reviewIncrement,
    );
  }

  static String _friendlySyncError(Object error) {
    if (error is FirebaseException) {
      switch (error.code) {
        case 'permission-denied':
          return 'Cloud sync permission denied. Sign out and sign in again.';
        case 'unavailable':
        case 'network-request-failed':
          return 'Offline — saved locally and will sync when connected.';
        case 'unauthenticated':
          return 'Session expired. Please sign in again to sync.';
        default:
          return error.message ?? 'Cloud sync failed (${error.code}).';
      }
    }
    return error.toString();
  }

  Future<void> _loadFromPrefs({String? uid}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _workspacePrefsKey(uid);
      final pendingKey = _pendingPrefsKey(uid);
      var raw = prefs.getString(key);
      var migratedLegacy = false;

      if ((raw == null || raw.isEmpty) && uid != null) {
        final legacyRaw = prefs.getString(_prefsKey);
        if (legacyRaw != null && legacyRaw.isNotEmpty) {
          try {
            final legacyDecoded = DelveState.fromJson(
              jsonDecode(legacyRaw) as Map<String, dynamic>,
            );
            if (legacyDecoded.hasMeaningfulData) {
              raw = legacyRaw;
              migratedLegacy = true;
              await prefs.setString(key, legacyRaw);
              await prefs.setBool(pendingKey, true);
            }
          } catch (_) {}
        }
      }

      if (raw != null && raw.isNotEmpty) {
        final decoded = DelveState.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        final now = DateTime.now();
        final resetResult = _resetMissedDecksIfNeeded(decoded, now);
        final refreshed = _ensureDailyArchiveDraw(resetResult.state, now);
        final hasPending =
            (prefs.getBool(pendingKey) ?? false) ||
            migratedLegacy ||
            resetResult.changed;
        if (_disposed) return;
        _setState(
          refreshed.copyWith(
            hasPendingCloudSync: hasPending,
            updatedAt: resetResult.changed
                ? DateTime.now().toUtc()
                : refreshed.updatedAt,
          ),
        );
        if (resetResult.changed ||
            refreshed.archiveDrawDate != decoded.archiveDrawDate) {
          await _writeLocalPrefs(
            _state,
            uid: uid,
            hasPendingCloudSync: hasPending,
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _writeLocalPrefs(
    DelveState target, {
    String? uid,
    required bool hasPendingCloudSync,
    String? lastCloudUpdatedTs,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final resolvedUid = uid ?? _activeUid ?? _cloud.currentUserId;
    await prefs.setString(
      _workspacePrefsKey(resolvedUid),
      jsonEncode(target.toJson()),
    );
    await prefs.setBool(_pendingPrefsKey(resolvedUid), hasPendingCloudSync);
    if (lastCloudUpdatedTs != null) {
      await prefs.setString(
        _lastCloudUpdatedPrefsKey(resolvedUid),
        lastCloudUpdatedTs,
      );
    }
  }

  Future<void> _commitMutation(
    DelveState nextState, {
    bool clearedByUser = false,
  }) async {
    _mutationSeq++;
    final stamped = nextState.copyWith(
      updatedAt: DateTime.now().toUtc(),
      clearedByUser: clearedByUser,
      hasPendingCloudSync: true,
      clearSyncError: true,
      isLoaded: true,
    );
    _setState(stamped);
    await _saveToPrefs();
  }

  Future<void> _saveToPrefs() async {
    try {
      await _writeLocalPrefs(
        _state,
        hasPendingCloudSync: _state.hasPendingCloudSync,
      );
    } catch (_) {}
    await _pushLatestToCloudSerialized();
  }

  Future<void> _pushLatestToCloudSerialized() async {
    final uid = _cloud.currentUserId;
    if (uid == null) return;

    if (_isPushingToCloud) {
      _pushAgainRequested = true;
      return;
    }

    _isPushingToCloud = true;
    try {
      do {
        _pushAgainRequested = false;
        final pushSeq = _mutationSeq;
        final snapshotState = _state;
        final payload = snapshotState.toJson();
        await _cloud.saveWorkspace(uid, payload);

        final ts = snapshotState.updatedAt?.toUtc().toIso8601String();
        final stillLatest = _mutationSeq == pushSeq;
        await _writeLocalPrefs(
          snapshotState,
          uid: uid,
          hasPendingCloudSync: !stillLatest,
          lastCloudUpdatedTs: ts,
        );
        if (!_disposed && stillLatest) {
          _setState(
            _state.copyWith(
              hasPendingCloudSync: false,
              lastSyncedAt: DateTime.now(),
              clearSyncError: true,
            ),
          );
        }
      } while (_pushAgainRequested);
    } catch (e) {
      try {
        await _writeLocalPrefs(
          _state,
          uid: uid,
          hasPendingCloudSync: true,
        );
      } catch (_) {}
      if (!_disposed) {
        _setState(
          _state.copyWith(
            hasPendingCloudSync: true,
            syncError: _friendlySyncError(e),
          ),
        );
      }
    } finally {
      _isPushingToCloud = false;
    }
  }

  static DelveState _mergeStates({
    required DelveState local,
    required DelveState cloud,
  }) {
    final slipsById = <String, VocabSlip>{};
    final seenWordMeaning = <String>{};

    void addSlipEntry(VocabSlip slip) {
      final existing = slipsById[slip.id];
      if (existing == null) {
        final sig = '${slip.word.toLowerCase()}::${slip.meaning}';
        if (seenWordMeaning.contains(sig)) return;
        slipsById[slip.id] = slip;
        seenWordMeaning.add(sig);
        return;
      }
      final existingTime =
          existing.lastReviewedAt ?? existing.archivedAt ?? existing.createdAt;
      final incomingTime =
          slip.lastReviewedAt ?? slip.archivedAt ?? slip.createdAt;
      if (incomingTime.isAfter(existingTime)) {
        slipsById[slip.id] = slip;
      }
    }

    for (final s in cloud.slips) {
      addSlipEntry(s);
    }
    for (final s in local.slips) {
      addSlipEntry(s);
    }

    final packetsById = <String, StudyPacket>{};
    void addPacketEntry(StudyPacket packet) {
      final existing = packetsById[packet.id];
      if (existing == null) {
        packetsById[packet.id] = packet;
        return;
      }
      if (packet.stage > existing.stage ||
          (packet.lastReviewedAt != null &&
              (existing.lastReviewedAt == null ||
                  packet.lastReviewedAt!.isAfter(existing.lastReviewedAt!)))) {
        packetsById[packet.id] = packet;
      } else if (!packet.isOpen && existing.isOpen) {
        packetsById[packet.id] = packet;
      }
    }

    for (final p in cloud.packets) {
      addPacketEntry(p);
    }
    for (final p in local.packets) {
      addPacketEntry(p);
    }

    var mergedPackets = packetsById.values.toList()
      ..sort((a, b) => a.number.compareTo(b.number));
    var mergedSlips = slipsById.values.toList();

    final openPackets = mergedPackets.where((p) => p.isOpen).toList();
    if (openPackets.length > 1) {
      final primaryOpen = openPackets.first;
      final extraOpenIds = openPackets.skip(1).map((p) => p.id).toSet();
      mergedSlips = [
        for (final s in mergedSlips)
          if (!s.isArchived && extraOpenIds.contains(s.packetId))
            s.copyWith(packetId: primaryOpen.id)
          else
            s,
      ];
      mergedPackets = [
        for (final p in mergedPackets)
          if (!extraOpenIds.contains(p.id)) p,
      ];
    }

    final achieved = {...cloud.achievedDates, ...local.achievedDates};
    final streakDays = math.max(local.streakDays, cloud.streakDays);
    final totalReviews =
        math.max(local.totalReviewsCompleted, cloud.totalReviewsCompleted);
    final lastStudy = local.lastStudyDate.compareTo(cloud.lastStudyDate) >= 0
        ? local.lastStudyDate
        : cloud.lastStudyDate;

    final useLocalDraw =
        local.archiveDrawDate.compareTo(cloud.archiveDrawDate) > 0;
    final drawDate =
        useLocalDraw ? local.archiveDrawDate : cloud.archiveDrawDate;
    final drawIds = useLocalDraw
        ? local.archiveDrawSlipIds
        : (cloud.archiveDrawSlipIds.isNotEmpty
            ? cloud.archiveDrawSlipIds
            : local.archiveDrawSlipIds);
    final checkedIds = local.archiveDrawDate == cloud.archiveDrawDate
        ? {...cloud.archiveCheckedIds, ...local.archiveCheckedIds}.toList()
        : (useLocalDraw ? local.archiveCheckedIds : cloud.archiveCheckedIds);

    final merged = DelveState(
      slips: mergedSlips,
      packets: mergedPackets,
      achievedDates: achieved,
      archiveDrawDate: drawDate,
      archiveDrawSlipIds: drawIds,
      archiveCheckedIds: checkedIds,
      streakDays: streakDays,
      lastStudyDate: lastStudy,
      totalReviewsCompleted: totalReviews,
      isLoaded: true,
      updatedAt: DateTime.now().toUtc(),
      clearedByUser: false,
    );

    final now = DateTime.now();
    final reset = _resetMissedDecksIfNeeded(merged, now);
    return _ensureDailyArchiveDraw(reset.state, now);
  }

  Future<void> _adoptCloudState(DelveState cloud, String uid) async {
    final now = DateTime.now();
    final resetResult = _resetMissedDecksIfNeeded(cloud, now);
    final refreshed = _ensureDailyArchiveDraw(resetResult.state, now);
    final cloudTs = cloud.updatedAt?.toUtc().toIso8601String();
    final adopted = refreshed.copyWith(
      hasPendingCloudSync: resetResult.changed,
      isSyncing: false,
      lastSyncedAt: DateTime.now(),
      clearSyncError: true,
      updatedAt: resetResult.changed
          ? DateTime.now().toUtc()
          : (cloud.updatedAt ?? refreshed.updatedAt),
    );
    if (_disposed) return;
    _setState(adopted);
    await _writeLocalPrefs(
      adopted,
      uid: uid,
      hasPendingCloudSync: resetResult.changed,
      lastCloudUpdatedTs: cloudTs,
    );
    if (resetResult.changed) {
      await _pushLatestToCloudSerialized();
    }
  }

  Future<void> _reconcileWithCloudData(
    String uid,
    Map<String, dynamic>? cloudRaw, {
    required int startSeq,
  }) async {
    if (_disposed) return;
    if (_mutationSeq != startSeq) {
      if (cloudRaw != null) {
        final cloud = DelveState.fromJson(cloudRaw);
        if (cloud.hasMeaningfulData && !_state.clearedByUser) {
          final merged = _mergeStates(local: _state, cloud: cloud);
          _setState(merged.copyWith(hasPendingCloudSync: true));
        }
      }
      await _pushLatestToCloudSerialized();
      return;
    }

    if (cloudRaw == null) {
      if (_state.hasMeaningfulData || _state.hasPendingCloudSync) {
        await _pushLatestToCloudSerialized();
      } else if (!_disposed) {
        _setState(
          _state.copyWith(
            isSyncing: false,
            hasPendingCloudSync: false,
            lastSyncedAt: DateTime.now(),
            clearSyncError: true,
          ),
        );
      }
      return;
    }

    final cloud = DelveState.fromJson(cloudRaw);

    if (!cloud.hasMeaningfulData) {
      final cloudClearedNewer = cloud.clearedByUser &&
          !_state.hasPendingCloudSync &&
          cloud.updatedAt != null &&
          (_state.updatedAt == null ||
              cloud.updatedAt!.isAfter(_state.updatedAt!));
      if (cloudClearedNewer) {
        await _adoptCloudState(cloud, uid);
        return;
      }
      if (_state.hasMeaningfulData || _state.hasPendingCloudSync) {
        await _pushLatestToCloudSerialized();
        return;
      }
      if (!_disposed) {
        _setState(
          _state.copyWith(
            isSyncing: false,
            hasPendingCloudSync: false,
            lastSyncedAt: DateTime.now(),
            clearSyncError: true,
          ),
        );
      }
      return;
    }

    if (!_state.hasPendingCloudSync) {
      await _adoptCloudState(cloud, uid);
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final lastCloudTs = prefs.getString(_lastCloudUpdatedPrefsKey(uid));
    final cloudTs = cloud.updatedAt?.toUtc().toIso8601String();

    final onlyLocalChanged = lastCloudTs != null && cloudTs == lastCloudTs;
    final clearedMoreRecently = _state.clearedByUser &&
        (cloud.updatedAt == null ||
            (_state.updatedAt != null &&
                _state.updatedAt!.isAfter(cloud.updatedAt!)));

    if (onlyLocalChanged || clearedMoreRecently) {
      await _pushLatestToCloudSerialized();
      return;
    }

    final merged = _mergeStates(local: _state, cloud: cloud).copyWith(
      hasPendingCloudSync: true,
      isSyncing: false,
      clearSyncError: true,
    );
    _setState(merged);
    await _writeLocalPrefs(merged, uid: uid, hasPendingCloudSync: true);
    await _pushLatestToCloudSerialized();
  }

  Future<void> _handleRealtimeCloudSnapshot(
    String uid,
    Map<String, dynamic> cloudRaw,
  ) async {
    if (_syncInFlight != null) return;
    await _loadFuture;
    if (_cloud.currentUserId != uid || _disposed) return;
    if (_isPushingToCloud) return;
    await _reconcileWithCloudData(
      uid,
      cloudRaw,
      startSeq: _mutationSeq,
    );
  }

  /// Syncs local workspace state with Cloud Firestore for the signed-in user.
  Future<void> syncWithCloud() {
    final existing = _syncInFlight;
    if (existing != null) return existing;

    final future = _runSyncWithCloud();
    _syncInFlight = future;
    future.whenComplete(() {
      if (identical(_syncInFlight, future)) {
        _syncInFlight = null;
      }
    });
    return future;
  }

  Future<void> _runSyncWithCloud() async {
    await _loadFuture;
    final uid = _cloud.currentUserId;
    if (uid == null) return;

    if (!_disposed) {
      _setState(_state.copyWith(isSyncing: true, clearSyncError: true));
    }

    final startSeq = _mutationSeq;
    try {
      final cloudRaw = await _cloud.fetchWorkspace(uid);
      await _reconcileWithCloudData(uid, cloudRaw, startSeq: startSeq);
      _attachCloudWatcher(uid);
    } catch (e) {
      if (!_disposed) {
        _setState(
          _state.copyWith(
            isSyncing: false,
            syncError: _friendlySyncError(e),
          ),
        );
      }
    } finally {
      if (!_disposed && _state.isSyncing) {
        _setState(_state.copyWith(isSyncing: false));
      }
    }
  }

  ({StudyPacket openPacket, List<StudyPacket> packets}) _getOrCreateOpenPacket(
    List<StudyPacket> packets,
    DateTime now,
  ) {
    for (final p in packets) {
      if (p.isOpen) return (openPacket: p, packets: packets);
    }
    final nextNum = packets.isEmpty
        ? 1
        : packets.map((p) => p.number).reduce(math.max) + 1;
    final created = StudyPacket(
      id: 'pkt_${DateTime.now().microsecondsSinceEpoch}',
      number: nextNum,
      isOpen: true,
      stage: 0,
      createdAt: _dayOnly(now),
    );
    return (openPacket: created, packets: [...packets, created]);
  }

  DelveState _addSlipToState(
    DelveState current, {
    required String word,
    required String meaning,
    String phonetic = '',
    String partOfSpeech = 'word',
    String example = '',
    String? notes,
    String? etymology,
    String? tag,
    DateTime? nowOverride,
  }) {
    final now = nowOverride ?? DateTime.now();
    final today = _dayOnly(now);

    final ensured = _getOrCreateOpenPacket(current.packets, now);
    final targetPacket = ensured.openPacket;
    var packets = ensured.packets;

    final newSlip = VocabSlip(
      id: 's_${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}',
      word: word.trim(),
      phonetic: phonetic.trim(),
      partOfSpeech: partOfSpeech.trim(),
      meaning: meaning.trim(),
      example: example.trim(),
      notes: notes?.trim().isEmpty == true ? null : notes?.trim(),
      etymology: etymology?.trim().isEmpty == true ? null : etymology?.trim(),
      tag: tag?.trim().isEmpty == true ? null : tag?.trim(),
      packetId: targetPacket.id,
      status: SlipStatus.inPacket,
      createdAt: now,
    );

    final updatedSlips = [newSlip, ...current.slips];
    final countInOpen = updatedSlips
        .where((s) => !s.isArchived && s.packetId == targetPacket.id)
        .length;

    if (countInOpen >= kDefaultPacketCapacity) {
      final nextDay = _findNextFreeReviewDay(
        today.add(Duration(days: kPacketIntervalsDays[0])),
        packets,
        excludePacketId: targetPacket.id,
      );
      packets = [
        for (final p in packets)
          if (p.id == targetPacket.id)
            p.copyWith(
              isOpen: false,
              stage: 0,
              nextReviewAt: nextDay,
            )
          else
            p,
      ];
      final nextNum = packets.map((p) => p.number).reduce(math.max) + 1;
      packets.add(
        StudyPacket(
          id: 'pkt_${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}',
          number: nextNum,
          isOpen: true,
          stage: 0,
          createdAt: today,
        ),
      );
    }

    return current.copyWith(slips: updatedSlips, packets: packets);
  }

  Future<void> addSlip({
    required String word,
    required String meaning,
    String phonetic = '',
    String partOfSpeech = 'word',
    String example = '',
    String? notes,
    String? etymology,
    String? tag,
  }) async {
    await _loadFuture;
    final nextState = _addSlipToState(
      _state,
      word: word,
      meaning: meaning,
      phonetic: phonetic,
      partOfSpeech: partOfSpeech,
      example: example,
      notes: notes,
      etymology: etymology,
      tag: tag,
    );
    await _commitMutation(nextState);
  }

  Future<void> updateSlip(VocabSlip updated) async {
    await _loadFuture;
    await _commitMutation(
      _state.copyWith(
        slips: [
          for (final s in _state.slips)
            if (s.id == updated.id) updated else s,
        ],
      ),
    );
  }

  Future<void> restoreSlip(VocabSlip slip) async {
    await _loadFuture;
    if (_state.slips.any((s) => s.id == slip.id)) return;
    await _commitMutation(
      _ensureDailyArchiveDraw(
        _state.copyWith(slips: [slip, ..._state.slips]),
        DateTime.now(),
      ),
    );
  }

  Future<void> moveSlipToArchive(String slipId) async {
    await _loadFuture;
    final now = DateTime.now();
    await _commitMutation(
      _ensureDailyArchiveDraw(
        _state.copyWith(
          slips: [
            for (final s in _state.slips)
              if (s.id == slipId)
                s.copyWith(
                  status: SlipStatus.archived,
                  clearPacketId: true,
                  archivedAt: now,
                )
              else
                s,
          ],
        ),
        now,
      ),
    );
  }

  Future<void> renamePacket(String packetId, String newLabel) async {
    await _loadFuture;
    await _commitMutation(
      _state.copyWith(
        packets: [
          for (final p in _state.packets)
            if (p.id == packetId) p.copyWith(label: newLabel.trim()) else p,
        ],
      ),
    );
  }

  Future<void> sealOpenPacketNow(String packetId, {bool dueNow = true}) async {
    await _loadFuture;
    final now = DateTime.now();
    final today = _dayOnly(now);
    final hasSlips = _state.slipsInPacket(packetId).isNotEmpty;
    if (!hasSlips) return;

    final desired = dueNow
        ? today
        : today.add(Duration(days: kPacketIntervalsDays[0]));
    final nextDay = _findNextFreeReviewDay(
      desired,
      _state.packets,
      excludePacketId: packetId,
    );

    var packets = [
      for (final p in _state.packets)
        if (p.id == packetId)
          p.copyWith(
            isOpen: false,
            stage: 0,
            nextReviewAt: nextDay,
          )
        else
          p,
    ];

    final ensured = _getOrCreateOpenPacket(packets, now);
    packets = ensured.packets;

    await _commitMutation(_state.copyWith(packets: packets));
  }

  /// Completes a review pass on a Deck:
  /// - During Day 2 / Day 3 / Day 5: advances to next stage on a free calendar day.
  /// - After Day 9: "Got it" slips graduate to Archive; "Not yet" slips roll back to Open Deck.
  Future<({int graduatedCount, int rolledBackCount, int? nextIntervalDays})>
      completePacketReview(
    String packetId, {
    required Set<String> gotItIds,
    required Set<String> missedIds,
  }) async {
    await _loadFuture;
    final now = DateTime.now();
    final today = _dayOnly(now);
    final packet = _state.packets.firstWhere(
      (p) => p.id == packetId,
      orElse: () => StudyPacket(
        id: packetId,
        number: 1,
        isOpen: false,
        stage: 0,
        createdAt: today,
      ),
    );

    final isFinalStage = packet.stage >= kPacketIntervalsDays.length - 1;
    var packets = List<StudyPacket>.from(_state.packets);

    if (!isFinalStage) {
      final nextStage = packet.stage + 1;
      final desiredDays = kPacketIntervalsDays[nextStage];
      final nextDay = _findNextFreeReviewDay(
        today.add(Duration(days: desiredDays)),
        packets,
        excludePacketId: packetId,
      );
      final actualDays = nextDay.difference(today).inDays;

      final updatedSlips = [
        for (final s in _state.slips)
          if (s.packetId == packetId && !s.isArchived)
            s.copyWith(lastReviewedAt: now)
          else
            s,
      ];

      packets = [
        for (final p in packets)
          if (p.id == packetId)
            p.copyWith(
              stage: nextStage,
              lastReviewedAt: now,
              nextReviewAt: nextDay,
            )
          else
            p,
      ];

      var nextState = _ensureDailyArchiveDraw(
        _state.copyWith(slips: updatedSlips, packets: packets),
        now,
      );
      nextState =
          _bumpStreak(nextState, now, gotItIds.length + missedIds.length);
      await _commitMutation(nextState);

      return (
        graduatedCount: 0,
        rolledBackCount: 0,
        nextIntervalDays: actualDays,
      );
    }

    StudyPacket? openPacket;
    if (missedIds.isNotEmpty) {
      final ensured = _getOrCreateOpenPacket(packets, now);
      openPacket = ensured.openPacket;
      packets = ensured.packets;
    }

    int graduatedCount = 0;
    int rolledBackCount = 0;

    final updatedSlips = <VocabSlip>[];
    for (final slip in _state.slips) {
      if (slip.packetId == packetId && !slip.isArchived) {
        if (missedIds.contains(slip.id)) {
          rolledBackCount++;
          updatedSlips.add(
            slip.copyWith(
              packetId: openPacket!.id,
              lastReviewedAt: now,
            ),
          );
        } else {
          graduatedCount++;
          updatedSlips.add(
            slip.copyWith(
              clearPacketId: true,
              status: SlipStatus.archived,
              lastReviewedAt: now,
              archivedAt: now,
            ),
          );
        }
      } else {
        updatedSlips.add(slip);
      }
    }

    packets.removeWhere((p) => p.id == packetId);

    if (openPacket != null) {
      final openId = openPacket.id;
      final openCount = updatedSlips
          .where((s) => !s.isArchived && s.packetId == openId)
          .length;
      if (openCount >= kDefaultPacketCapacity) {
        final nextDay = _findNextFreeReviewDay(
          today.add(Duration(days: kPacketIntervalsDays[0])),
          packets,
          excludePacketId: openId,
        );
        packets = [
          for (final p in packets)
            if (p.id == openId)
              p.copyWith(
                isOpen: false,
                stage: 0,
                nextReviewAt: nextDay,
              )
            else
              p,
        ];
      }
    }

    var nextState = _ensureDailyArchiveDraw(
      _state.copyWith(slips: updatedSlips, packets: packets),
      now,
    );
    nextState =
        _bumpStreak(nextState, now, gotItIds.length + missedIds.length);
    await _commitMutation(nextState);

    return (
      graduatedCount: graduatedCount,
      rolledBackCount: rolledBackCount,
      nextIntervalDays: null,
    );
  }

  Future<void> recordArchiveDrawResult(
    String slipId, {
    required bool remembered,
  }) async {
    await _loadFuture;
    final now = DateTime.now();
    var packets = List<StudyPacket>.from(_state.packets);
    StudyPacket? openPacket;
    if (!remembered) {
      final ensured = _getOrCreateOpenPacket(packets, now);
      openPacket = ensured.openPacket;
      packets = ensured.packets;
    }

    final updatedSlips = [
      for (final s in _state.slips)
        if (s.id == slipId)
          remembered
              ? s.copyWith(lastReviewedAt: now)
              : s.copyWith(
                  status: SlipStatus.inPacket,
                  packetId: openPacket!.id,
                  clearArchivedAt: true,
                  lastReviewedAt: now,
                )
        else
          s,
    ];

    final checked = {..._state.archiveCheckedIds, slipId}.toList();
    var nextState = _state.copyWith(
      slips: updatedSlips,
      packets: packets,
      archiveCheckedIds: checked,
    );
    nextState =
        _bumpStreak(nextState, now, 1, markDeckAchieved: false);
    await _commitMutation(nextState);
  }

  Future<void> deleteSlip(String slipId) async {
    await _loadFuture;
    final updatedSlips = _state.slips.where((s) => s.id != slipId).toList();
    final updatedChecked =
        _state.archiveCheckedIds.where((id) => id != slipId).toList();
    final updatedDraw =
        _state.archiveDrawSlipIds.where((id) => id != slipId).toList();

    await _commitMutation(
      _state.copyWith(
        slips: updatedSlips,
        archiveCheckedIds: updatedChecked,
        archiveDrawSlipIds: updatedDraw,
      ),
    );
  }

  String exportJsonString() =>
      const JsonEncoder.withIndent('  ').convert(_state.toJson());

  String exportPlainTextString() {
    final lines = <String>[];
    for (final s in _state.slips) {
      final statusTag = s.isArchived ? '[Archive]' : '[Deck]';
      lines.add('${s.word}: ${s.meaning} $statusTag');
    }
    return lines.join('\n');
  }

  /// Returns true if [raw] is a Delve JSON workspace backup.
  static bool isDelveBackupJson(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{')) return false;
    try {
      final decoded = jsonDecode(trimmed);
      return decoded is Map && decoded.containsKey('slips');
    } catch (_) {
      return false;
    }
  }

  Future<int> importFromString(String raw, {bool? replaceExisting}) async {
    await _loadFuture;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 0;

    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map && decoded.containsKey('slips')) {
          final incoming = DelveState.fromJson(
            Map<String, dynamic>.from(decoded),
          );
          final shouldReplace =
              replaceExisting ?? !_state.hasMeaningfulData;

          if (shouldReplace) {
            final now = DateTime.now();
            final ensured = _getOrCreateOpenPacket(incoming.packets, now);
            final normalized = incoming.copyWith(
              packets: ensured.packets,
              isLoaded: true,
              clearedByUser: false,
            );
            await _commitMutation(
              _ensureDailyArchiveDraw(normalized, now),
            );
            return incoming.slips.length;
          } else {
            final merged = _mergeStates(local: _state, cloud: incoming);
            await _commitMutation(merged);
            return incoming.slips.length;
          }
        }
      } catch (_) {}
    }

    final lines = trimmed
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty);

    var working = _state;
    int imported = 0;
    for (final line in lines) {
      final match =
          RegExp(r'^(.+?)\s*(?:—|--|-|:|=|,|\t|\|)\s*(.+)$').firstMatch(line);
      if (match == null) continue;
      final w = match.group(1)!.trim();
      final m = match.group(2)!.trim();
      if (w.isEmpty || m.isEmpty) continue;
      working = _addSlipToState(working, word: w, meaning: m);
      imported++;
    }
    if (imported > 0) {
      await _commitMutation(working);
    }
    return imported;
  }

  Future<void> clearAllData() async {
    await _loadFuture;
    final today = _dayOnly(DateTime.now());
    await _commitMutation(
      DelveState(
        slips: const [],
        packets: [
          StudyPacket(
            id: 'pkt_${DateTime.now().microsecondsSinceEpoch}',
            number: 1,
            isOpen: true,
            stage: 0,
            createdAt: today,
          ),
        ],
        achievedDates: const {},
        archiveDrawDate: _dateKey(today),
        archiveDrawSlipIds: const [],
        archiveCheckedIds: const [],
        streakDays: 0,
        lastStudyDate: '',
        totalReviewsCompleted: 0,
        isLoaded: true,
      ),
      clearedByUser: true,
    );
  }

  /// Checks and resets any decks whose scheduled day was missed.
  Future<void> applyMissedDayResets([DateTime? now]) async {
    await _loadFuture;
    final effectiveNow = now ?? DateTime.now();
    final res = _resetMissedDecksIfNeeded(_state, effectiveNow);
    if (res.changed) {
      await _commitMutation(res.state);
    }
  }
}
