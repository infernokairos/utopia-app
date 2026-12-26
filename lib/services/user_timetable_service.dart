import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../models/user_timetable.dart';
import 'attendance_cache_service.dart';
import 'secure_storage_service.dart';

class UserTimetableService {
  static final ValueNotifier<int> timetableRevision = ValueNotifier<int>(0);
  static Future<void>? _cloudSyncFuture;

  static String _localCacheKey(String uid) => 'user_timetable_cache_v1_$uid';
  static String _localDirtyKey(String uid) => 'user_timetable_dirty_v1_$uid';
  static String _savedListKey(String key) =>
      key == _guestCacheKey
          ? 'user_saved_timetables_v1_local'
          : 'user_saved_timetables_v1_$key';
  static String _confirmedKey(String key) =>
      key == _guestCacheKey
          ? 'timetable_selection_confirmed_v1_local'
          : 'timetable_selection_confirmed_v1_$key';
  static const String _guestCacheKey = 'user_timetable_cache_v1_local';

  static String _generateLocalId() =>
      'tt_${DateTime.now().microsecondsSinceEpoch}';

  static String? get _currentUid {
    try {
      return FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  static DocumentReference<Map<String, dynamic>> _docRef() {
    final uid = _currentUid;
    if (uid == null) {
      throw Exception('User not logged in');
    }
    return FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('settings')
        .doc('timetable');
  }

  static CollectionReference<Map<String, dynamic>> get _publicCollection =>
      FirebaseFirestore.instance.collection('public_timetables');

  /// Instant 0ms local timetable read (no network, no aggressive loading).
  static Future<UserTimetable?> getCachedTimetable() async {
    final uid = _currentUid;
    return _readLocalCache(uid ?? _guestCacheKey);
  }

  /// Returns true when the user has explicitly created, chosen, or fetched a timetable.
  static Future<bool> isSelectionConfirmed([UserTimetable? timetable]) async {
    if (timetable?.userConfirmed == true) return true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _currentUid ?? _guestCacheKey;
      if (prefs.getBool(_confirmedKey(key)) == true) {
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<void> _setSelectionConfirmed(bool confirmed) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _currentUid ?? _guestCacheKey;
      if (confirmed) {
        await prefs.setBool(_confirmedKey(key), true);
      } else {
        await prefs.remove(_confirmedKey(key));
      }
    } catch (_) {}
  }

  /// Returns all saved timetables in the user's personal switcher library.
  static Future<List<SavedTimetableEntry>> getSavedTimetables() async {
    final key = _currentUid ?? _guestCacheKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_savedListKey(key));
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final list = <SavedTimetableEntry>[];
      for (final item in decoded) {
        if (item is Map) {
          final entry = SavedTimetableEntry.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (entry.id.isNotEmpty && entry.timetable.hasAnyClasses) {
            list.add(entry);
          }
        }
      }
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _writeSavedTimetables(
    List<SavedTimetableEntry> list,
  ) async {
    final key = _currentUid ?? _guestCacheKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _savedListKey(key),
        jsonEncode(list.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// Inserts or updates [timetable] in the saved timetables library.
  static Future<SavedTimetableEntry> upsertSavedTimetable(
    UserTimetable timetable, {
    String source = 'custom',
  }) async {
    final existing = await getSavedTimetables();
    final id = (timetable.localId?.trim().isNotEmpty ?? false)
        ? timetable.localId!.trim()
        : _generateLocalId();
    final normalized = timetable.copyWith(localId: id);
    final title = normalized.title.trim().isNotEmpty
        ? normalized.title.trim()
        : (source == 'previous' ? 'Previous Timetable' : 'My Timetable');
    final entry = SavedTimetableEntry(
      id: id,
      title: title,
      source: source,
      updatedAt: DateTime.now(),
      timetable: normalized,
    );

    final updated = <SavedTimetableEntry>[
      entry,
      ...existing.where((e) => e.id != id),
    ];
    await _writeSavedTimetables(updated);
    return entry;
  }

  /// Resolves the timetable state for [TimetableScreen], preventing legacy or
  /// unconfirmed schedules from being auto-selected on first open.
  static Future<({
    UserTimetable? active,
    List<SavedTimetableEntry> saved,
  })> resolveInitialState({bool forceCloud = false}) async {
    final raw = await getTimetable(forceCloud: forceCloud);
    var saved = await getSavedTimetables();

    if (raw == null || !raw.hasAnyClasses) {
      return (active: null, saved: saved);
    }

    final confirmed = await isSelectionConfirmed(raw);
    if (!confirmed) {
      // Preserve legacy/unconfirmed timetable in Saved so user can choose it or create new.
      final alreadySaved = saved.any(
        (e) =>
            (raw.localId != null && e.id == raw.localId) ||
            jsonEncode(e.timetable.week.map((d) => d.toJson()).toList()) ==
                jsonEncode(raw.week.map((d) => d.toJson()).toList()),
      );
      if (!alreadySaved) {
        await upsertSavedTimetable(raw, source: 'previous');
        saved = await getSavedTimetables();
      }
      return (active: null, saved: saved);
    }

    final ensuredId = (raw.localId?.trim().isNotEmpty ?? false)
        ? raw.localId!.trim()
        : _generateLocalId();
    final active = raw.copyWith(localId: ensuredId, userConfirmed: true);
    if (!saved.any((e) => e.id == ensuredId)) {
      await upsertSavedTimetable(active);
      saved = await getSavedTimetables();
    }
    return (active: active, saved: saved);
  }

  /// Activates a saved timetable entry as the current active timetable.
  static Future<UserTimetable> selectSavedTimetable(
    SavedTimetableEntry entry,
  ) async {
    final selected = entry.timetable.copyWith(
      localId: entry.id,
      title: entry.timetable.title.trim().isNotEmpty
          ? entry.timetable.title.trim()
          : entry.displayTitle,
      userConfirmed: true,
    );
    await saveTimetable(
      selected,
      source: entry.source,
      syncInBackground: true,
    );
    return selected;
  }

  /// Deletes a saved timetable entry from the library (and clears active if selected).
  static Future<void> deleteSavedTimetable(String entryId) async {
    final existing = await getSavedTimetables();
    final updated = existing.where((e) => e.id != entryId).toList();
    await _writeSavedTimetables(updated);
    final active = await getCachedTimetable();
    if (active?.localId?.trim() == entryId) {
      await deleteTimetable();
    } else {
      timetableRevision.value++;
    }
  }

  /// Clears the currently active selection so the user can pick/create another,
  /// while keeping their saved timetables intact.
  static Future<void> clearActiveSelection() async {
    await deleteTimetable();
  }

  /// Auto-saves timetable locally immediately (0ms) and marks pending cloud sync.
  static Future<void> saveLocalTimetable(UserTimetable timetable) async {
    final key = _currentUid ?? _guestCacheKey;
    await _writeLocalCache(key, timetable);
    if (_currentUid != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_localDirtyKey(_currentUid!), true);
      } catch (_) {}
    }
    timetableRevision.value++;
  }

  /// Cache-first load: returns local immediately if available; fetches cloud only when uncached
  /// or silently syncs in the background without blocking UI.
  static Future<UserTimetable?> getTimetable({bool forceCloud = false}) async {
    final uid = _currentUid;
    final local = await _readLocalCache(uid ?? _guestCacheKey);

    if (local != null && !forceCloud) {
      // Trigger non-blocking background sync without flashing/blocking the UI.
      if (uid != null) {
        unawaited(_syncCloudInBackground(uid, local));
      }
      return local;
    }

    if (uid == null) return local;

    try {
      final prefs = await SharedPreferences.getInstance();
      final isDirty = prefs.getBool(_localDirtyKey(uid)) ?? false;
      if (isDirty && local != null) {
        unawaited(_pushLocalToCloud(uid));
        return local;
      }

      final revAtStart = timetableRevision.value;
      final doc = await _docRef().get();
      if (timetableRevision.value != revAtStart) {
        return await _readLocalCache(uid) ?? local;
      }
      if (doc.exists && doc.data() != null) {
        final tt = UserTimetable.fromJson(doc.data()!);
        await _writeLocalCache(uid, tt);
        return tt;
      }
      return local;
    } catch (_) {
      return local;
    }
  }

  static Future<void> _pushLocalToCloud(String uid) {
    final prev = _cloudSyncFuture ?? Future<void>.value();
    late final Future<void> next;
    next = prev.catchError((_) {}).then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final isDirty = prefs.getBool(_localDirtyKey(uid)) ?? false;
        if (!isDirty) return;
        final revAtStart = timetableRevision.value;
        final latest = await _readLocalCache(uid);
        if (latest == null) return;
        await _docRef().set(latest.toJson());
        if (timetableRevision.value == revAtStart) {
          await prefs.setBool(_localDirtyKey(uid), false);
        }
      } catch (_) {
        // Keep dirty flag so background sync retries later
      } finally {
        if (identical(_cloudSyncFuture, next)) {
          _cloudSyncFuture = null;
        }
      }
    });
    _cloudSyncFuture = next;
    return next;
  }

  static Future<void> _syncCloudInBackground(
    String uid,
    UserTimetable local,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final isDirty = prefs.getBool(_localDirtyKey(uid)) ?? false;
      if (isDirty) {
        await _pushLocalToCloud(uid);
        return;
      }
      if (_cloudSyncFuture != null) return;

      final revAtStart = timetableRevision.value;
      final doc = await _docRef().get();
      if (timetableRevision.value != revAtStart) return;
      if (doc.exists && doc.data() != null) {
        final cloud = UserTimetable.fromJson(doc.data()!);
        final cloudJson = jsonEncode(cloud.toJson());
        final localJson = jsonEncode(local.toJson());
        if (cloudJson != localJson) {
          await _writeLocalCache(uid, cloud);
          timetableRevision.value++;
        }
      }
    } catch (_) {}
  }

  static Future<void> saveTimetable(
    UserTimetable timetable, {
    String source = 'custom',
    bool syncInBackground = false,
  }) async {
    final uid = _currentUid;
    final ensuredId = (timetable.localId?.trim().isNotEmpty ?? false)
        ? timetable.localId!.trim()
        : _generateLocalId();
    final confirmedTimetable = timetable.copyWith(
      localId: ensuredId,
      userConfirmed: true,
    );

    await _writeLocalCache(uid ?? _guestCacheKey, confirmedTimetable);
    await _setSelectionConfirmed(true);
    if (confirmedTimetable.hasAnyClasses) {
      await upsertSavedTimetable(confirmedTimetable, source: source);
    }
    if (uid != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_localDirtyKey(uid), true);
      } catch (_) {}
    }
    timetableRevision.value++;
    if (uid == null) return;

    if (syncInBackground) {
      unawaited(_pushLocalToCloud(uid));
      return;
    }

    await _pushLocalToCloud(uid);
  }

  static Future<void> deleteTimetable() async {
    final uid = _currentUid;
    await _clearLocalCache(uid ?? _guestCacheKey);
    await _setSelectionConfirmed(false);
    timetableRevision.value++;
    if (uid == null) return;
    try {
      await _docRef().delete();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_localDirtyKey(uid));
    } catch (_) {}
  }

  static Future<void> _writeLocalCache(
    String key,
    UserTimetable timetable,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storageKey =
          key == _guestCacheKey ? _guestCacheKey : _localCacheKey(key);
      await prefs.setString(storageKey, jsonEncode(timetable.toJson()));
    } catch (_) {}
  }

  static Future<UserTimetable?> _readLocalCache(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storageKey =
          key == _guestCacheKey ? _guestCacheKey : _localCacheKey(key);
      final raw = prefs.getString(storageKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return UserTimetable.fromJson(decoded);
      }
    } catch (_) {}
    return null;
  }

  static Future<void> _clearLocalCache(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storageKey =
          key == _guestCacheKey ? _guestCacheKey : _localCacheKey(key);
      await prefs.remove(storageKey);
    } catch (_) {}
  }

  /// Extracts unique subject titles from the user's fetched attendance cache.
  static Future<List<String>> fetchAttendanceSubjectNames() async {
    final seen = <String>{};
    final subjects = <String>[];

    void addSubject(dynamic raw) {
      final name = (raw ?? '').toString().trim();
      if (name.isEmpty) return;
      if (seen.add(name.toLowerCase())) {
        subjects.add(name);
      }
    }

    void extractFromMap(Map<String, dynamic>? data) {
      if (data == null) return;
      final list = data['subjects'] as List<dynamic>? ?? const [];
      for (final item in list) {
        if (item is Map) {
          addSubject(item['subject'] ?? item['name'] ?? item['title']);
        }
      }
    }

    try {
      final creds = await SecureStorageService.getCredentials();
      final roll = creds?['rollNumber']?.trim();
      if (roll != null && roll.isNotEmpty) {
        final cached = await AttendanceCacheService.load(roll);
        extractFromMap(cached?.data);
      }
    } catch (_) {}

    if (subjects.isEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        for (final key in prefs.getKeys()) {
          if (key.startsWith('attendance_cache_local_') ||
              key.startsWith('attendance_history_curr_')) {
            final raw = prefs.getString(key);
            if (raw == null || raw.isEmpty) continue;
            final decoded = jsonDecode(raw);
            if (decoded is Map<String, dynamic>) {
              if (decoded['data'] is Map) {
                extractFromMap(Map<String, dynamic>.from(decoded['data'] as Map));
              } else {
                extractFromMap(decoded);
              }
            }
          }
        }
      } catch (_) {}
    }

    if (subjects.isEmpty) {
      try {
        final uid = _currentUid;
        if (uid != null) {
          final snap = await FirebaseFirestore.instance
              .collection('attendance_cache')
              .doc(uid)
              .collection('records')
              .limit(3)
              .get();
          for (final doc in snap.docs) {
            final rawJson = doc.data()['subjectsJson'] as String?;
            if (rawJson != null && rawJson.isNotEmpty) {
              final list = jsonDecode(rawJson) as List<dynamic>;
              for (final item in list) {
                if (item is Map) {
                  addSubject(item['subject'] ?? item['name']);
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    return subjects;
  }

  /// Streams public timetables ordered by most recently updated.
  static Stream<List<PublicTimetable>> streamPublicTimetables() {
    return _publicCollection
        .orderBy('updatedAt', descending: true)
        .limit(80)
        .snapshots()
        .map((snap) {
      return snap.docs
          .map((doc) => PublicTimetable.fromJson(doc.id, doc.data()))
          .toList();
    });
  }

  /// Streams every public timetable published by the currently signed-in user.
  static Stream<List<PublicTimetable>> streamMyPublicTimetables() {
    final uid = _currentUid;
    if (uid == null) {
      return Stream.value(const <PublicTimetable>[]);
    }
    return _publicCollection
        .where('authorUid', isEqualTo: uid)
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((doc) => PublicTimetable.fromJson(doc.id, doc.data()))
          .toList();
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    });
  }

  /// Updates an existing published timetable authored by the current user without
  /// overwriting a different active local timetable.
  static Future<void> updatePublicTimetable({
    required String publicId,
    required UserTimetable timetable,
    String? title,
    String? sectionTag,
  }) async {
    final cleanId = publicId.trim();
    if (cleanId.isEmpty) {
      throw Exception('Missing public timetable ID');
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw Exception('Sign in required to update');
    }

    final docRef = _publicCollection.doc(cleanId);
    final existingSnap = await docRef.get();
    if (!existingSnap.exists) {
      throw Exception('Published timetable no longer exists');
    }
    final existingData = existingSnap.data() ?? const <String, dynamic>{};
    if (existingData['authorUid'] != user.uid) {
      throw Exception('Only the author can edit this public timetable');
    }

    final existingTitle = (existingData['title'] as String? ?? '').trim();
    final cleanTitle = (title ?? timetable.title).trim().isNotEmpty
        ? (title ?? timetable.title).trim()
        : (existingTitle.isNotEmpty ? existingTitle : 'My Timetable');
    final cleanSection = sectionTag != null
        ? sectionTag.trim()
        : (existingData['sectionTag'] as String? ?? '').trim();
    final existingUseCount =
        (existingData['useCount'] as num?)?.toInt() ?? 0;

    String authorName = UtopiaApp.sanitizeDisplayName(user.displayName);
    String universityId =
        (existingData['universityId'] as String? ?? U.cachedUniversityId).trim();
    String universityName =
        (existingData['universityName'] as String? ?? U.cachedUniversityName)
            .trim();
    try {
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      final uData = userDoc.data();
      if (uData != null) {
        final dn = (uData['displayName'] as String? ?? '').trim();
        if (dn.isNotEmpty) {
          authorName = UtopiaApp.sanitizeDisplayName(dn);
        }
        final uidUni = (uData['selectedUniversityId'] as String? ?? '').trim();
        if (uidUni.isNotEmpty) universityId = uidUni;
        final uName = (uData['universityName'] as String? ??
                uData['university'] as String? ??
                '')
            .trim();
        if (uName.isNotEmpty) universityName = uName;
      }
    } catch (_) {}

    final updatedPublic = timetable.copyWith(
      title: cleanTitle,
      publicId: cleanId,
      isPublic: true,
    );

    await docRef.set({
      'title': cleanTitle,
      'sectionTag': cleanSection,
      'authorUid': user.uid,
      'authorName': authorName,
      'universityId': universityId,
      'universityName': universityName,
      'timetable': updatedPublic.toJson(),
      'useCount': existingUseCount,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    // Keep local personal timetable synced only if it points to this same publicId.
    final cached = await getCachedTimetable();
    if (cached?.publicId?.trim() == cleanId) {
      await saveTimetable(updatedPublic);
    }
  }

  /// Deletes a specific published timetable by ID and clears local link if active.
  static Future<void> deletePublicTimetable(String publicId) async {
    final cleanId = publicId.trim();
    if (cleanId.isEmpty) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw Exception('Sign in required to delete');
    }

    await _publicCollection.doc(cleanId).delete();

    final cached = await getCachedTimetable();
    if (cached != null && cached.publicId?.trim() == cleanId) {
      await saveTimetable(
        cached.copyWith(isPublic: false, clearPublicId: true),
      );
    }
  }

  /// Publishes (or updates) the current user's timetable to the public gallery.
  static Future<String> publishTimetable({
    required UserTimetable timetable,
    required String title,
    String sectionTag = '',
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw Exception('Sign in required to publish');
    }

    String authorName = UtopiaApp.sanitizeDisplayName(user.displayName);
    String universityId = U.cachedUniversityId;
    String universityName = U.cachedUniversityName;

    try {
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      final data = userDoc.data();
      if (data != null) {
        final dn = (data['displayName'] as String? ?? '').trim();
        if (dn.isNotEmpty) {
          authorName = UtopiaApp.sanitizeDisplayName(dn);
        }
        final uidUni = (data['selectedUniversityId'] as String? ?? '').trim();
        if (uidUni.isNotEmpty) universityId = uidUni;
        final uName = (data['universityName'] as String? ??
                data['university'] as String? ??
                '')
            .trim();
        if (uName.isNotEmpty) universityName = uName;
      }
    } catch (_) {}

    final existingId = timetable.publicId?.trim();
    DocumentReference<Map<String, dynamic>> docRef;
    bool isUpdate = false;
    int existingUseCount = 0;

    if (existingId != null && existingId.isNotEmpty) {
      final existingSnap = await _publicCollection.doc(existingId).get();
      if (existingSnap.exists &&
          existingSnap.data()?['authorUid'] == user.uid) {
        docRef = _publicCollection.doc(existingId);
        isUpdate = true;
        existingUseCount =
            (existingSnap.data()?['useCount'] as num?)?.toInt() ?? 0;
      } else {
        docRef = _publicCollection.doc();
      }
    } else {
      docRef = _publicCollection.doc();
    }

    final cleanTitle = title.trim().isEmpty ? 'My Timetable' : title.trim();
    final updatedPersonal = timetable.copyWith(
      title: cleanTitle,
      publicId: docRef.id,
      isPublic: true,
    );

    final payload = {
      'title': cleanTitle,
      'sectionTag': sectionTag.trim(),
      'authorUid': user.uid,
      'authorName': authorName,
      'universityId': universityId,
      'universityName': universityName,
      'timetable': updatedPersonal.copyWith(
        publicId: docRef.id,
        isPublic: true,
      ).toJson(),
      'useCount': isUpdate ? existingUseCount : 0,
      'updatedAt': FieldValue.serverTimestamp(),
    };

    await docRef.set(payload, SetOptions(merge: isUpdate));
    await saveTimetable(updatedPersonal);
    return docRef.id;
  }

  /// Removes a published timetable from the public gallery (author only).
  static Future<void> unpublishTimetable(UserTimetable timetable) async {
    final publicId = timetable.publicId?.trim();
    if (publicId != null && publicId.isNotEmpty) {
      try {
        await _publicCollection.doc(publicId).delete();
      } catch (e) {
        debugPrint('UserTimetableService.unpublishTimetable error: $e');
      }
    }
    await saveTimetable(
      timetable.copyWith(isPublic: false, clearPublicId: true),
    );
  }

  /// Builds an independent, editable local copy of a public timetable for forking.
  static UserTimetable buildForkedCopy(PublicTimetable item) {
    return item.timetable.copyWith(
      title: item.title,
      clearLocalId: true,
      clearPublicId: true,
      isPublic: false,
      forkedFromId: item.id,
      forkedFromTitle: item.title,
      forkedFromAuthor: item.authorName,
      userConfirmed: true,
    );
  }

  /// Best-effort increment of adoption/fork count on a public timetable.
  static Future<void> incrementPublicUseCount(String publicId) async {
    final cleanId = publicId.trim();
    if (cleanId.isEmpty) return;
    try {
      await _publicCollection.doc(cleanId).update({
        'useCount': FieldValue.increment(1),
      });
    } catch (_) {}
  }

  /// Adopts a public timetable as the current user's personal timetable.
  static Future<UserTimetable> adoptPublicTimetable(PublicTimetable item) async {
    final adopted = buildForkedCopy(item).copyWith(
      localId: _generateLocalId(),
      userConfirmed: true,
    );
    await saveTimetable(adopted, source: 'public', syncInBackground: true);
    unawaited(incrementPublicUseCount(item.id));
    return adopted;
  }
}
