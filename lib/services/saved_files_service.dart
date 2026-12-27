import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/saved_file_model.dart';
import 'file_upload_service.dart';

class SavedFilesService {
  SavedFilesService._();
  static final SavedFilesService instance = SavedFilesService._();

  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  String get _currentDeviceLabel {
    if (kIsWeb) return 'Web';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isIOS) return 'iOS';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isLinux) return 'Linux';
    return 'Device';
  }

  CollectionReference<Map<String, dynamic>> _collectionFor(String uid) {
    return _firestore.collection('users').doc(uid).collection('saved_files');
  }

  /// Returns all descendant item IDs nested under [folderId].
  static Set<String> collectDescendantIds(
    List<SavedFileItem> items,
    String folderId,
  ) {
    final childrenByParent = <String, List<String>>{};
    for (final item in items) {
      final pid = item.parentId;
      if (pid != null && pid.isNotEmpty) {
        childrenByParent.putIfAbsent(pid, () => <String>[]).add(item.id);
      }
    }

    final result = <String>{};
    final queue = <String>[folderId];
    final visited = <String>{folderId};

    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      final children = childrenByParent[current];
      if (children == null) continue;
      for (final childId in children) {
        if (visited.add(childId)) {
          result.add(childId);
          queue.add(childId);
        }
      }
    }
    return result;
  }

  /// Guards against no-op moves and moving a folder into itself/its descendants.
  static bool canMoveItem({
    required SavedFileItem item,
    required String? targetFolderId,
    required List<SavedFileItem> allItems,
  }) {
    final normalizedTarget =
        (targetFolderId == null || targetFolderId.trim().isEmpty)
            ? null
            : targetFolderId.trim();
    final normalizedParent =
        (item.parentId == null || item.parentId!.trim().isEmpty)
            ? null
            : item.parentId!.trim();

    if (normalizedParent == normalizedTarget) return false;
    if (normalizedTarget == item.id) return false;

    if (item.isFolder && normalizedTarget != null) {
      final descendants = collectDescendantIds(allItems, item.id);
      if (descendants.contains(normalizedTarget)) return false;
    }
    return true;
  }

  /// Sorts Drive-style: folders A-Z first, then files/notes newest first.
  static List<SavedFileItem> sortDriveItems(List<SavedFileItem> items) {
    final sorted = [...items];
    sorted.sort((a, b) {
      if (a.isFolder != b.isFolder) {
        return a.isFolder ? -1 : 1;
      }
      if (a.isFolder && b.isFolder) {
        final cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        if (cmp != 0) return cmp;
      }
      return b.createdAt.compareTo(a.createdAt);
    });
    return sorted;
  }

  /// Builds the ordered ancestor trail from top-most folder down to [folderId].
  static List<SavedFileItem> breadcrumbsFor(
    String? folderId,
    List<SavedFileItem> allItems,
  ) {
    if (folderId == null || folderId.trim().isEmpty) return const [];
    final byId = <String, SavedFileItem>{
      for (final item in allItems)
        if (item.isFolder) item.id: item,
    };

    final trail = <SavedFileItem>[];
    final visited = <String>{};
    String? cursor = folderId.trim();

    while (cursor != null && cursor.isNotEmpty && visited.add(cursor)) {
      final folder = byId[cursor];
      if (folder == null) break;
      trail.add(folder);
      cursor = folder.parentId;
    }
    return trail.reversed.toList();
  }

  List<SavedFileItem> _parseAndSort(QuerySnapshot<Map<String, dynamic>> snap) {
    final items = snap.docs
        .map((doc) => SavedFileItem.fromMap(doc.data(), id: doc.id))
        .toList();
    return sortDriveItems(items);
  }

  Stream<List<SavedFileItem>> streamSavedFiles() {
    late final StreamController<List<SavedFileItem>> controller;
    StreamSubscription<User?>? authSub;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? snapSub;
    String? activeUid;

    void listenToUid(String? uid) {
      if (uid == activeUid && snapSub != null) return;
      activeUid = uid;
      snapSub?.cancel();
      snapSub = null;

      if (uid == null || uid.isEmpty) {
        if (!controller.isClosed) controller.add(const []);
        return;
      }

      // Listen without a Firestore orderBy so documents with pending/missing
      // server timestamps are never silently filtered out, then sort in Dart.
      snapSub = _collectionFor(uid).snapshots().listen(
        (snap) {
          if (!controller.isClosed) {
            controller.add(_parseAndSort(snap));
          }
        },
        onError: (Object error, StackTrace st) {
          if (!controller.isClosed) {
            controller.addError(error, st);
          }
        },
      );
    }

    controller = StreamController<List<SavedFileItem>>(
      onListen: () {
        listenToUid(_auth.currentUser?.uid);
        authSub = _auth.authStateChanges().listen(
          (user) => listenToUid(user?.uid),
          onError: (Object error, StackTrace st) {
            if (!controller.isClosed) {
              controller.addError(error, st);
            }
          },
        );
      },
      onCancel: () async {
        await snapSub?.cancel();
        await authSub?.cancel();
      },
    );

    return controller.stream;
  }

  /// Forces a fresh read from Firestore server (bypassing stale local cache)
  /// so cross-device uploads from PC/Web appear immediately on mobile.
  Future<List<SavedFileItem>> fetchSavedFiles({bool forceServer = true}) async {
    final user = _auth.currentUser;
    if (user == null || user.uid.isEmpty) return const [];

    final options = forceServer ? const GetOptions(source: Source.server) : null;
    try {
      final snap = await _collectionFor(user.uid)
          .get(options)
          .timeout(const Duration(seconds: 12));
      return _parseAndSort(snap);
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied' || e.code == 'unauthenticated') {
        await user.getIdToken(true);
        final snap = await _collectionFor(user.uid)
            .get(options)
            .timeout(const Duration(seconds: 12));
        return _parseAndSort(snap);
      }
      rethrow;
    }
  }

  Future<PickedFileData?> pickFile() {
    return FileUploadService().pickFileData();
  }

  Future<MultiPickResult> pickFiles() {
    return FileUploadService().pickMultipleFilesData();
  }

  Future<SavedFileItem> uploadPickedFile(
    PickedFileData picked, {
    String? parentId,
    void Function(double progress)? onProgress,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw FileUploadException('Please sign in first.');
    }

    final url = await FileUploadService().uploadFile(
      file: picked.file,
      bytes: picked.bytes,
      originalFilename: picked.fileName,
      universityId: 'saved_files',
      onProgress: onProgress,
    );

    final ext = p.extension(picked.fileName).replaceFirst('.', '').toLowerCase();
    final now = DateTime.now();
    final cleanParent =
        (parentId != null && parentId.trim().isNotEmpty) ? parentId.trim() : null;
    final docRef = _collectionFor(user.uid).doc();
    final item = SavedFileItem(
      id: docRef.id,
      name: picked.fileName,
      kind: 'file',
      parentId: cleanParent,
      fileUrl: url,
      fileExtension: ext.isNotEmpty ? ext : null,
      sizeBytes: picked.sizeBytes,
      sourceDevice: _currentDeviceLabel,
      createdAt: now,
    );

    await docRef.set({
      ...item.toMap(),
      'createdAt': FieldValue.serverTimestamp(),
    });
    return item;
  }

  Future<SavedFileItem> saveQuickNote({
    required String text,
    String? title,
    String? parentId,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('Please sign in first.');
    }
    final cleanText = text.trim();
    if (cleanText.isEmpty) {
      throw Exception('Note text cannot be empty.');
    }
    final resolvedTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : (cleanText.split('\n').first.length > 48
            ? '${cleanText.split('\n').first.substring(0, 48)}...'
            : cleanText.split('\n').first);

    final cleanParent =
        (parentId != null && parentId.trim().isNotEmpty) ? parentId.trim() : null;
    final docRef = _collectionFor(user.uid).doc();
    final now = DateTime.now();
    final item = SavedFileItem(
      id: docRef.id,
      name: resolvedTitle,
      kind: 'note',
      parentId: cleanParent,
      textContent: cleanText,
      sourceDevice: _currentDeviceLabel,
      createdAt: now,
    );
    await docRef.set({
      ...item.toMap(),
      'createdAt': FieldValue.serverTimestamp(),
    });
    return item;
  }

  Future<SavedFileItem> createFolder({
    required String name,
    String? parentId,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('Please sign in first.');
    }
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw Exception('Folder name cannot be empty.');
    }
    final cleanParent =
        (parentId != null && parentId.trim().isNotEmpty) ? parentId.trim() : null;
    final docRef = _collectionFor(user.uid).doc();
    final now = DateTime.now();
    final folder = SavedFileItem(
      id: docRef.id,
      name: cleanName,
      kind: 'folder',
      parentId: cleanParent,
      sourceDevice: _currentDeviceLabel,
      createdAt: now,
    );
    await docRef.set({
      ...folder.toMap(),
      'createdAt': FieldValue.serverTimestamp(),
    });
    return folder;
  }

  Future<void> renameItem({
    required String id,
    required String newName,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      throw Exception('Please sign in first.');
    }
    final cleanName = newName.trim();
    if (cleanName.isEmpty) {
      throw Exception('Name cannot be empty.');
    }
    await _collectionFor(uid).doc(id).update({'name': cleanName});
  }

  Future<void> moveItem({
    required String id,
    String? targetFolderId,
    List<SavedFileItem>? knownItems,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      throw Exception('Please sign in first.');
    }

    final cleanTarget =
        (targetFolderId != null && targetFolderId.trim().isNotEmpty)
            ? targetFolderId.trim()
            : null;

    if (cleanTarget == id) {
      throw Exception('Cannot move a folder into itself.');
    }

    final allItems = knownItems ?? await fetchSavedFiles(forceServer: false);
    final moving = allItems.where((e) => e.id == id).firstOrNull;
    if (moving != null &&
        !canMoveItem(
          item: moving,
          targetFolderId: cleanTarget,
          allItems: allItems,
        )) {
      throw Exception('Cannot move folder into its own subfolder.');
    }

    await _collectionFor(uid).doc(id).update({
      'parentId': cleanTarget ?? FieldValue.delete(),
    });
  }

  Future<void> deleteItem(
    String id, {
    List<SavedFileItem>? knownItems,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) return;

    final allItems = knownItems ?? await fetchSavedFiles(forceServer: false);
    final target = allItems.where((e) => e.id == id).firstOrNull;

    if (target == null || !target.isFolder) {
      await _collectionFor(uid).doc(id).delete();
      return;
    }

    final idsToDelete = <String>{
      id,
      ...collectDescendantIds(allItems, id),
    }.toList();

    for (var i = 0; i < idsToDelete.length; i += 450) {
      final chunk = idsToDelete.sublist(
        i,
        i + 450 > idsToDelete.length ? idsToDelete.length : i + 450,
      );
      final batch = _firestore.batch();
      for (final docId in chunk) {
        batch.delete(_collectionFor(uid).doc(docId));
      }
      await batch.commit();
    }
  }
}
