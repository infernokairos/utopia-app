import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/academic_resource_model.dart';

/// Manages local SQLite/file persistence and user preferences for Academics.
///
/// Supports full offline viewing of downloaded text notes, images, and files
/// across Android, iOS, desktop, and web (metadata-only fallback on web).
class AcademicsOfflineService {
  static final AcademicsOfflineService instance = AcademicsOfflineService._();
  AcademicsOfflineService._();

  static const String _prefActiveSemester = 'academics_active_semester';
  static const String _prefSelectedBranch = 'academics_selected_branch';
  static const String _prefOfflinePairs = 'academics_offline_sem_pairs';
  static const String _prefWebCacheKey = 'academics_web_downloaded_resources';
  static const String _prefManualOfflineMode = 'academics_manual_offline_mode';

  final Dio _dio = Dio();
  Database? _db;

  Future<Database> get _database async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    final fullPath = p.join(dbPath, 'academics_offline.db');
    _db = await openDatabase(
      fullPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE downloaded_resources (
            id TEXT PRIMARY KEY,
            university_id TEXT NOT NULL,
            branch TEXT NOT NULL,
            semester INTEGER NOT NULL,
            payload_json TEXT NOT NULL,
            local_file_path TEXT,
            file_size_bytes INTEGER NOT NULL DEFAULT 0,
            downloaded_at INTEGER NOT NULL
          )
        ''');
      },
    );
    return _db!;
  }

  Future<String> _offlineFilesDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'academics_offline'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  // ── User Preferences (Semester, Branch, Offline Switches) ─────────────

  Future<int> getActiveSemester() async {
    final prefs = await SharedPreferences.getInstance();
    final sem = prefs.getInt(_prefActiveSemester) ?? 1;
    return sem.clamp(1, 8);
  }

  Future<void> setActiveSemester(int semester) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefActiveSemester, semester.clamp(1, 8));
  }

  Future<String?> getSelectedBranch() async {
    final prefs = await SharedPreferences.getInstance();
    final val = prefs.getString(_prefSelectedBranch);
    if (val == null || val.trim().isEmpty) return null;
    return val.trim();
  }

  Future<void> setSelectedBranch(String branch) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefSelectedBranch, branch.trim());
  }

  Future<bool> getManualOfflineMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefManualOfflineMode) ?? false;
  }

  Future<void> setManualOfflineMode(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefManualOfflineMode, enabled);
  }

  static String offlinePairKey(
    String universityId,
    String branch,
    int semester,
  ) {
    final uni = universityId.trim().isEmpty
        ? 'default'
        : universityId.trim().toLowerCase();
    return '$uni::${branch.trim().toLowerCase()}::$semester';
  }

  Future<Set<String>> getOfflineEnabledPairs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_prefOfflinePairs) ?? const [];
    return raw.toSet();
  }

  Future<bool> isPairOfflineEnabled(
    String universityId,
    String branch,
    int semester,
  ) async {
    final set = await getOfflineEnabledPairs();
    return set.contains(offlinePairKey(universityId, branch, semester));
  }

  Future<void> setPairOfflineEnabled(
    String universityId,
    String branch,
    int semester,
    bool enabled,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final set = (prefs.getStringList(_prefOfflinePairs) ?? const []).toSet();
    final key = offlinePairKey(universityId, branch, semester);
    if (enabled) {
      set.add(key);
    } else {
      set.remove(key);
    }
    await prefs.setStringList(_prefOfflinePairs, set.toList());
  }

  // ── Local Resource Persistence & File Download ────────────────────────

  String _sanitizeFilename(AcademicResource resource) {
    final rawName = (resource.fileName?.trim().isNotEmpty == true)
        ? resource.fileName!.trim()
        : '${resource.title.trim()}.${resource.resolvedExtension.toLowerCase()}';
    final safe = rawName.replaceAll(RegExp(r'[^\w.\-]'), '_');
    return '${resource.id}_$safe';
  }

  Future<bool> _verifyLocalFileExists(String? path) async {
    if (kIsWeb || path == null || path.trim().isEmpty) return false;
    try {
      return await File(path).exists();
    } catch (_) {
      return false;
    }
  }

  /// Downloads and stores [resource] (both metadata/text and any attached file/image)
  /// so it is fully usable when offline.
  Future<AcademicResource> downloadResourceLocally(
    AcademicResource resource, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    String? savedPath = resource.localFilePath;
    int storedBytes = resource.fileSizeBytes ?? 0;

    if (resource.hasAttachmentFile && !kIsWeb) {
      final dir = await _offlineFilesDir();
      final targetPath = p.join(dir, _sanitizeFilename(resource));
      final existing = File(targetPath);

      if (await existing.exists() && await existing.length() > 0) {
        savedPath = existing.path;
        storedBytes = await existing.length();
        onProgress?.call(1.0);
      } else {
        await _dio.download(
          resource.fileUrl!,
          targetPath,
          cancelToken: cancelToken,
          deleteOnError: true,
          onReceiveProgress: (received, total) {
            if (total > 0) {
              onProgress?.call((received / total).clamp(0.0, 1.0));
            }
          },
          options: Options(
            followRedirects: true,
            validateStatus: (status) => status != null && status < 400,
          ),
        );
        final downloaded = File(targetPath);
        if (await downloaded.exists()) {
          savedPath = downloaded.path;
          storedBytes = await downloaded.length();
        }
        onProgress?.call(1.0);
      }
    } else {
      onProgress?.call(1.0);
    }

    final now = DateTime.now();
    final localResource = resource.copyWith(
      localFilePath: savedPath,
      fileSizeBytes: storedBytes > 0 ? storedBytes : resource.fileSizeBytes,
      isDownloadedLocally: true,
      downloadedAt: now,
    );

    await _upsertLocalRecord(localResource, storedBytes);
    return localResource;
  }

  /// Refreshes cached metadata (title, notes, tags, course, etc.) for a resource
  /// that is already saved offline without discarding its local attachment path.
  Future<void> refreshCachedMetadata(AcademicResource updated) async {
    final downloaded = await getDownloadedResources();
    final existing = downloaded.where((d) => d.id == updated.id).firstOrNull;
    if (existing == null) return;
    final merged = updated.copyWith(
      localFilePath: existing.localFilePath,
      isDownloadedLocally: true,
      downloadedAt: existing.downloadedAt,
    );
    await _upsertLocalRecord(merged, merged.fileSizeBytes ?? 0);
  }

  Future<void> _upsertLocalRecord(
    AcademicResource resource,
    int storedBytes,
  ) async {
    final jsonStr = jsonEncode(resource.toJsonMap());
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      final map = _decodeWebMap(prefs.getString(_prefWebCacheKey));
      map[resource.id] = jsonStr;
      await prefs.setString(_prefWebCacheKey, jsonEncode(map));
      return;
    }

    final db = await _database;
    await db.insert(
      'downloaded_resources',
      {
        'id': resource.id,
        'university_id': resource.universityId,
        'branch': resource.branch,
        'semester': resource.semester,
        'payload_json': jsonStr,
        'local_file_path': resource.localFilePath,
        'file_size_bytes': storedBytes,
        'downloaded_at': (resource.downloadedAt ?? DateTime.now())
            .millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Map<String, dynamic> _decodeWebMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  /// Returns all locally downloaded resources whose files (when applicable) still exist on disk.
  Future<List<AcademicResource>> getDownloadedResources({
    String? universityId,
    String? branch,
    int? semester,
  }) async {
    final List<AcademicResource> items = [];

    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      final map = _decodeWebMap(prefs.getString(_prefWebCacheKey));
      for (final rawJson in map.values) {
        try {
          final res = AcademicResource.fromMap(
            Map<String, dynamic>.from(jsonDecode(rawJson.toString()) as Map),
          );
          items.add(res.copyWith(isDownloadedLocally: true));
        } catch (_) {}
      }
    } else {
      final db = await _database;
      final rows = await db.query(
        'downloaded_resources',
        orderBy: 'downloaded_at DESC',
      );
      for (final row in rows) {
        try {
          final payload = Map<String, dynamic>.from(
            jsonDecode(row['payload_json'] as String) as Map,
          );
          final res = AcademicResource.fromMap(payload);
          final localPath =
              (row['local_file_path'] as String?) ?? res.localFilePath;

          // If the resource has an external binary attachment, ensure it still exists on disk.
          if (res.hasAttachmentFile) {
            final exists = await _verifyLocalFileExists(localPath);
            if (!exists) continue;
          }

          items.add(
            res.copyWith(
              localFilePath: localPath,
              isDownloadedLocally: true,
              downloadedAt: DateTime.fromMillisecondsSinceEpoch(
                (row['downloaded_at'] as num?)?.toInt() ??
                    DateTime.now().millisecondsSinceEpoch,
              ),
            ),
          );
        } catch (_) {}
      }
    }

    return items.where((item) {
      if (universityId != null && universityId.trim().isNotEmpty) {
        final targetUni = universityId.trim().toLowerCase();
        final itemUni = item.universityId.trim().toLowerCase();
        if (itemUni != targetUni) {
          return false;
        }
      }
      if (branch != null &&
          branch.trim().isNotEmpty &&
          branch != AcademicResource.allBranchesValue &&
          item.branch != AcademicResource.allBranchesValue &&
          item.branch.toLowerCase() != branch.trim().toLowerCase()) {
        return false;
      }
      if (semester != null && item.semester != semester) {
        return false;
      }
      return !item.isHidden;
    }).toList();
  }

  /// Merges local download metadata onto a list of online resources.
  Future<List<AcademicResource>> annotateWithLocalState(
    List<AcademicResource> onlineResources,
  ) async {
    final downloaded = await getDownloadedResources();
    final byId = {for (final d in downloaded) d.id: d};

    return onlineResources.map((r) {
      final local = byId[r.id];
      if (local == null) return r;
      return r.copyWith(
        localFilePath: local.localFilePath,
        isDownloadedLocally: true,
        downloadedAt: local.downloadedAt,
      );
    }).toList();
  }

  /// Removes a single resource from local offline storage.
  Future<void> removeDownloadedResource(String resourceId) async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      final map = _decodeWebMap(prefs.getString(_prefWebCacheKey));
      map.remove(resourceId);
      await prefs.setString(_prefWebCacheKey, jsonEncode(map));
      return;
    }

    final db = await _database;
    final rows = await db.query(
      'downloaded_resources',
      where: 'id = ?',
      whereArgs: [resourceId],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final path = rows.first['local_file_path'] as String?;
      if (path != null && path.isNotEmpty) {
        try {
          final f = File(path);
          if (await f.exists()) {
            await f.delete();
          }
        } catch (_) {}
      }
    }
    await db.delete(
      'downloaded_resources',
      where: 'id = ?',
      whereArgs: [resourceId],
    );
  }

  /// Removes all downloaded resources for a specific university + branch + semester.
  Future<void> clearForBranchSemester(
    String universityId,
    String branch,
    int semester,
  ) async {
    final items = await getDownloadedResources(
      universityId: universityId,
      branch: branch,
      semester: semester,
    );
    for (final item in items) {
      await removeDownloadedResource(item.id);
    }
    await setPairOfflineEnabled(universityId, branch, semester, false);
  }

  /// Removes all downloaded resources on device.
  Future<void> clearAllDownloads() async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefWebCacheKey);
      await prefs.remove(_prefOfflinePairs);
      return;
    }

    final db = await _database;
    await db.delete('downloaded_resources');

    try {
      final dir = Directory(await _offlineFilesDir());
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefOfflinePairs);
  }

  /// Computes total bytes occupied by locally cached Academic files.
  Future<int> getTotalDownloadedBytes() async {
    final items = await getDownloadedResources();
    int total = 0;
    for (final item in items) {
      if (!kIsWeb &&
          item.localFilePath != null &&
          item.localFilePath!.isNotEmpty) {
        try {
          final f = File(item.localFilePath!);
          if (await f.exists()) {
            total += await f.length();
            continue;
          }
        } catch (_) {}
      }
      total += item.fileSizeBytes ?? 512;
    }
    return total;
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
