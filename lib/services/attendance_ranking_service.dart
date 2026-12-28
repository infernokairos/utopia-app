import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Resolved classmate cohort: same university (AUS or ACET), same batch year,
/// and same branch.
@immutable
class AttendanceCohort {
  const AttendanceCohort({
    required this.college,
    required this.collegeLabel,
    required this.branchName,
    required this.branchSlug,
    required this.batchYear,
    required this.cohortKey,
  });

  /// Canonical college code: `'aus'` or `'acet'`.
  final String college;

  /// Human-friendly badge label: `'AUS'` or `'ACET'`.
  final String collegeLabel;

  /// Canonical display branch name (e.g. `'CSE'`, `'CSE (AI & ML)'`).
  final String branchName;

  /// Normalized slug for matching (e.g. `'cse'`, `'cse_ai_ml'`).
  final String branchSlug;

  /// Two-digit intake cohort year (e.g. `'25'`), adjusted for lateral entry.
  final String batchYear;

  /// Single-field Firestore query key: `'$college|$batchYear|$branchSlug'`.
  final String cohortKey;

  String get displayTag => '$collegeLabel · $branchName';
}

/// One ranked classmate inside [ClassRankingResult].
@immutable
class ClassRankEntry {
  const ClassRankEntry({
    required this.uid,
    required this.displayName,
    required this.percentage,
    required this.attended,
    required this.held,
    required this.rank,
    this.rollNumber,
    this.rollKey,
    this.photoUrl,
    this.updatedAt,
    this.hasVerifiedRoll = true,
    this.isMe = false,
  });

  final String uid;
  final String displayName;
  final double percentage;
  final int attended;
  final int held;
  final int rank;
  final String? rollNumber;
  final String? rollKey;
  final String? photoUrl;
  final DateTime? updatedAt;
  final bool hasVerifiedRoll;
  final bool isMe;

  ClassRankEntry copyWith({int? rank}) {
    return ClassRankEntry(
      uid: uid,
      displayName: displayName,
      percentage: percentage,
      attended: attended,
      held: held,
      rank: rank ?? this.rank,
      rollNumber: rollNumber,
      rollKey: rollKey,
      photoUrl: photoUrl,
      updatedAt: updatedAt,
      hasVerifiedRoll: hasVerifiedRoll,
      isMe: isMe,
    );
  }
}

/// Aggregated class ranking summary and simple insight.
@immutable
class ClassRankingResult {
  const ClassRankingResult({
    required this.cohort,
    required this.myRank,
    required this.totalStudents,
    required this.myPercentage,
    required this.classAverage,
    required this.topPercentage,
    required this.lowestPercentage,
    required this.topPercentile,
    required this.deltaFromAverage,
    required this.insight,
    required this.entries,
  });

  final AttendanceCohort cohort;
  final int myRank;
  final int totalStudents;
  final double myPercentage;
  final double classAverage;
  final double topPercentage;
  final double lowestPercentage;

  /// Top-X% bucket (e.g., `15` means "Top 15%").
  final int topPercentile;

  /// `myPercentage - classAverage`.
  final double deltaFromAverage;

  /// Short single-line insight (no heavy text).
  final String insight;

  /// Ranked list sorted from `#1` downwards.
  final List<ClassRankEntry> entries;

  bool get isSolo => totalStudents <= 1;
}

typedef RankingSyncOverride = Future<void> Function(
  AttendanceCohort cohort, {
  required String rollNumber,
  required double percentage,
  required int attended,
  required int held,
});

typedef RankingFetchOverride = Future<ClassRankingResult> Function({
  required AttendanceCohort cohort,
  required double myPercentage,
  required int myAttended,
  required int myHeld,
  String? myRollNumber,
});

class AttendanceRankingService {
  AttendanceRankingService._();

  static const String rankingEnabledPrefKey = 'attendance_ranking_enabled';

  /// Classmate records older than 10 days are automatically excluded.
  static const Duration maxAttendanceAge = Duration(days: 10);

  /// Same-data syncs within this window are skipped to avoid redundant writes.
  static const Duration _refreshInterval = Duration(days: 7);

  static final RegExp _validRollRegex = RegExp(r'^\d{2}[A-Z0-9]{4,14}$');
  static final RegExp _validRollKeyRegex = RegExp(r'^[a-f0-9]{64}$');

  @visibleForTesting
  static RankingSyncOverride? debugSyncOverride;

  @visibleForTesting
  static RankingFetchOverride? debugFetchOverride;

  @visibleForTesting
  static String? debugProfileBranchOverride;

  static String? _lastSyncSignature;

  /// Returns true when attendance data reports an impossible total (> 100%),
  /// e.g. after semester completion or a portal glitch.
  static bool isInvalidOver100(Map<String, dynamic>? data) {
    if (data == null) return false;
    final overall = (data['overallPercentage'] as num?)?.toDouble();
    if (overall != null && overall > 100.0) {
      return true;
    }
    final held = (data['totalClasses'] as num?)?.toInt() ?? 0;
    final attended = (data['totalAttended'] as num?)?.toInt() ?? 0;
    if (held > 0 && (attended > held || (attended / held) * 100.0 > 100.0)) {
      return true;
    }
    return false;
  }

  /// Normalizes a portal roll number to uppercase alphanumeric form.
  static String normalizeRollNumber(String? rollNumber) {
    return (rollNumber ?? '')
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[^0-9A-Z]'), '');
  }

  /// Returns true when [rollNumber] resembles a real portal roll number
  /// (2-digit intake year + alphanumeric code, at least 6 chars, with letters).
  static bool isValidRollNumber(String? rollNumber) {
    final clean = normalizeRollNumber(rollNumber);
    if (clean.isEmpty) return false;
    if (!_validRollRegex.hasMatch(clean)) return false;
    if (!RegExp(r'[A-Z]').hasMatch(clean)) return false;
    return true;
  }

  /// Computes a deterministic, non-reversible roll key for deduplication
  /// across accounts without storing or exposing raw roll numbers in Firestore.
  static String rollDedupeKey(String? rollNumber) {
    final clean = normalizeRollNumber(rollNumber);
    if (!isValidRollNumber(clean)) return '';
    return sha256.convert(utf8.encode('utopia_rank_roll_v1:$clean')).toString();
  }

  static bool _isValidRollKey(String? rawKey) {
    final clean = (rawKey ?? '').trim().toLowerCase();
    return _validRollKeyRegex.hasMatch(clean);
  }

  /// Validates whether a classmate's synced attendance entry is eligible for
  /// ranking (valid roll if provided, within 10 days old, and <= 100%).
  static bool isEligibleRankingEntry({
    required double? percentage,
    required int held,
    int attended = 0,
    String? rollNumber,
    DateTime? updatedAt,
    DateTime? now,
  }) {
    if (rollNumber != null && !isValidRollNumber(rollNumber)) return false;
    if (held <= 0 || attended < 0 || percentage == null) return false;
    if (percentage < 0.0 || percentage > 100.0) return false;
    if (attended > held || (attended / held) * 100.0 > 100.0) return false;
    if (updatedAt == null) return false;
    final refNow = now ?? DateTime.now();
    if (refNow.difference(updatedAt) > maxAttendanceAge) return false;
    return true;
  }

  static DateTime? _parseUpdatedAt(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    if (raw is String) return DateTime.tryParse(raw);
    return null;
  }

  static bool get _firebaseReady => Firebase.apps.isNotEmpty;

  static FirebaseFirestore? get _firestore =>
      _firebaseReady ? FirebaseFirestore.instance : null;

  static FirebaseAuth? get _auth =>
      _firebaseReady ? FirebaseAuth.instance : null;

  /// Normalizes college identifier to `'aus'` or `'acet'`.
  /// Returns `null` for unsupported portals.
  static String? normalizeCollege(String? college) {
    final c = (college ?? '').trim().toLowerCase();
    if (c == 'aus') return 'aus';
    if (c == 'acet' || c == 'aec') return 'acet';
    return null;
  }

  static String collegeLabel(String college) =>
      college == 'acet' ? 'ACET' : 'AUS';

  /// Reads the ranking opt-in preference (defaults to `true`).
  static Future<bool> isRankingEnabled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(rankingEnabledPrefKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Persists the ranking preference and clears cloud ranking data if disabled.
  static Future<void> setRankingEnabled(bool enabled) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(rankingEnabledPrefKey, enabled);
    } catch (_) {}

    if (!enabled) {
      _lastSyncSignature = null;
      await clearUserRankingData(disable: true);
    }
  }

  /// Fetches the current user's profile branch from Firestore if signed in.
  static Future<String?> fetchProfileBranch() async {
    if (debugProfileBranchOverride != null) {
      return debugProfileBranchOverride;
    }
    final uid = _auth?.currentUser?.uid;
    final db = _firestore;
    if (uid == null || db == null) return null;
    try {
      final doc = await db.collection('users').doc(uid).get();
      final branch = (doc.data()?['branch'] ?? '').toString().trim();
      return branch.isEmpty ? null : branch;
    } catch (_) {
      return null;
    }
  }

  /// Saves the user's chosen branch on their profile document.
  static Future<void> saveProfileBranch(String branch) async {
    final clean = branch.trim();
    if (clean.isEmpty) return;
    final uid = _auth?.currentUser?.uid;
    final db = _firestore;
    if (uid == null || db == null) return;
    try {
      await db.collection('users').doc(uid).set(
        {
          'branch': clean,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      _lastSyncSignature = null;
    } catch (e) {
      debugPrint('[AttendanceRanking] saveProfileBranch failed: $e');
    }
  }

  /// Extracts the intake cohort year from an AUS or ACET roll number.
  /// Handles lateral-entry roll numbers (e.g. `25B15CS012` joins `24` cohort).
  static String extractBatchYear(String? rollNumber) {
    final clean = (rollNumber ?? '')
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[^0-9A-Z]'), '');
    if (clean.length < 2) return '';

    final fullMatch = RegExp(r'^(\d{2})[A-Z0-9]{2}(\d)').firstMatch(clean);
    if (fullMatch != null) {
      final year = int.tryParse(fullMatch.group(1)!);
      final entryDigit = fullMatch.group(2);
      if (year != null) {
        final adjusted = entryDigit == '5' ? math.max(0, year - 1) : year;
        return adjusted.toString().padLeft(2, '0');
      }
    }

    final prefixMatch = RegExp(r'^(\d{2})').firstMatch(clean);
    return prefixMatch?.group(1) ?? '';
  }

  /// Infers canonical branch name from standard AUS / ACET roll numbers.
  static String? inferBranchFromRoll(String? rollNumber) {
    final clean = (rollNumber ?? '')
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[^0-9A-Z]'), '');
    if (clean.isEmpty) return null;

    // AUS-style alphanumeric branch code: e.g. 25B11CS042, 25B15AI010
    final ausMatch =
        RegExp(r'^\d{2}[A-Z0-9]{2}[15]([A-Z]{2})\d+$').firstMatch(clean);
    if (ausMatch != null) {
      final code = ausMatch.group(1)!;
      return normalizeBranchName(code);
    }

    // JNTUK / ACET numeric branch code: e.g. 24P31A0590, 24A91A4212
    final jntukMatch =
        RegExp(r'^\d{2}[A-Z0-9]{2}[15][A-Z](\d{2})[A-Z0-9]+$').firstMatch(clean);
    if (jntukMatch != null) {
      final code = jntukMatch.group(1)!;
      return normalizeBranchName(code);
    }

    return null;
  }

  /// Maps raw branch names, portal abbreviations, or roll branch codes to a
  /// canonical branch display name.
  static String? normalizeBranchName(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;

    final upper = trimmed.toUpperCase().replaceAll(RegExp(r'\s+'), ' ');

    // Preserve specialized track names from kBTechBranches verbatim.
    const exactMap = <String, String>{
      'AGRI ENGG': 'Agri Engg',
      'AGRI': 'Agri Engg',
      'AG': 'Agri Engg',
      '35': 'Agri Engg',
      'AGRICULTURAL ENGINEERING': 'Agri Engg',
      'CSE (AI & ML)': 'CSE (AI & ML)',
      'CSE (AI&ML)': 'CSE (AI & ML)',
      'CSE(AI&ML)': 'CSE (AI & ML)',
      'CSE (AIML)': 'CSE (AI & ML)',
      'CSM': 'CSE (AI & ML)',
      'AIML': 'CSE (AI & ML)',
      'AI & ML': 'CSE (AI & ML)',
      'AI&ML': 'CSE (AI & ML)',
      'AI': 'CSE (AI & ML)',
      '42': 'CSE (AI & ML)',
      '45': 'CSE (AI & ML)',
      '61': 'CSE (AI & ML)',
      '66': 'CSE (AI & ML)',
      'ARTIFICIAL INTELLIGENCE AND MACHINE LEARNING': 'CSE (AI & ML)',
      'CSE (AI & ML - MICROSOFT)': 'CSE (AI & ML - Microsoft)',
      'CSE (AI & ML - GOOGLE)': 'CSE (AI & ML - Google)',
      'CIVIL ENGG': 'Civil Engg',
      'CIVIL': 'Civil Engg',
      'CIVIL ENGINEERING': 'Civil Engg',
      'CE': 'Civil Engg',
      '01': 'Civil Engg',
      'CSE': 'CSE',
      'CS': 'CSE',
      '05': 'CSE',
      'COMPUTER SCIENCE': 'CSE',
      'COMPUTER SCIENCE AND ENGINEERING': 'CSE',
      'COMPUTER SCIENCE & ENGINEERING': 'CSE',
      'CSE (DATA SCIENCE)': 'CSE (Data Science)',
      'CSD': 'CSE (Data Science)',
      'DS': 'CSE (Data Science)',
      'DATA SCIENCE': 'CSE (Data Science)',
      '44': 'CSE (Data Science)',
      '67': 'CSE (Data Science)',
      'CSE (DATA SCIENCE - GOOGLE)': 'CSE (Data Science - Google)',
      'CSE (GOOGLE CLOUD)': 'CSE (Google Cloud)',
      'CSE (SAP)': 'CSE (SAP)',
      'CSE (CYBER SECURITY)': 'CSE (Cyber Security)',
      'CSC': 'CSE (Cyber Security)',
      '46': 'CSE (Cyber Security)',
      'EEE': 'EEE',
      'EE': 'EEE',
      '02': 'EEE',
      'ELECTRICAL AND ELECTRONICS ENGINEERING': 'EEE',
      'ELECTRICAL & ELECTRONICS ENGINEERING': 'EEE',
      'ECE': 'ECE',
      'EC': 'ECE',
      '04': 'ECE',
      'ELECTRONICS AND COMMUNICATION ENGINEERING': 'ECE',
      'ELECTRONICS & COMMUNICATION ENGINEERING': 'ECE',
      'MECHANICAL ENGG': 'Mechanical Engg',
      'MECH': 'Mechanical Engg',
      'ME': 'Mechanical Engg',
      '03': 'Mechanical Engg',
      'MECHANICAL ENGINEERING': 'Mechanical Engg',
      'MINING ENGG': 'Mining Engg',
      'MINING': 'Mining Engg',
      'MN': 'Mining Engg',
      '24': 'Mining Engg',
      '26': 'Mining Engg',
      'MINING ENGINEERING': 'Mining Engg',
      'PETROLEUM TECH': 'Petroleum Tech',
      'PETROLEUM': 'Petroleum Tech',
      'PT': 'Petroleum Tech',
      '27': 'Petroleum Tech',
      'PETROLEUM TECHNOLOGY': 'Petroleum Tech',
      'IT': 'IT',
      '12': 'IT',
      'INFORMATION TECHNOLOGY': 'IT',
    };

    if (exactMap.containsKey(upper)) {
      return exactMap[upper];
    }

    if (upper.contains('AI') && upper.contains('ML')) {
      if (upper.contains('MICROSOFT')) return 'CSE (AI & ML - Microsoft)';
      if (upper.contains('GOOGLE')) return 'CSE (AI & ML - Google)';
      return 'CSE (AI & ML)';
    }
    if (upper.contains('DATA SCIENCE')) {
      if (upper.contains('GOOGLE')) return 'CSE (Data Science - Google)';
      return 'CSE (Data Science)';
    }
    if (upper.contains('CYBER')) return 'CSE (Cyber Security)';
    if (upper.contains('GOOGLE CLOUD')) return 'CSE (Google Cloud)';
    if (upper.contains('SAP')) return 'CSE (SAP)';
    if (upper.contains('COMPUTER SCIENCE')) return 'CSE';
    if (upper.contains('ELECTRONICS') && upper.contains('COMM')) return 'ECE';
    if (upper.contains('ELECTRICAL')) return 'EEE';
    if (upper.contains('MECHANICAL')) return 'Mechanical Engg';
    if (upper.contains('CIVIL')) return 'Civil Engg';
    if (upper.contains('AGRI')) return 'Agri Engg';
    if (upper.contains('MINING')) return 'Mining Engg';
    if (upper.contains('PETROLEUM')) return 'Petroleum Tech';
    if (upper.contains('INFORMATION TECH')) return 'IT';

    return trimmed;
  }

  static String _branchSlug(String branchName) {
    return branchName
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  /// Resolves the student's classmate cohort from university (`aus`/`acet`),
  /// roll number, profile branch, and portal branch.
  static AttendanceCohort? resolveCohort({
    required String? college,
    required String? rollNumber,
    String? profileBranch,
    String? portalBranch,
  }) {
    final normalizedCollege = normalizeCollege(college);
    if (normalizedCollege == null) return null;

    final resolvedBranch = normalizeBranchName(profileBranch) ??
        normalizeBranchName(portalBranch) ??
        inferBranchFromRoll(rollNumber);
    if (resolvedBranch == null || resolvedBranch.isEmpty) return null;

    final batchYear = extractBatchYear(rollNumber);
    final slug = _branchSlug(resolvedBranch);
    if (slug.isEmpty) return null;

    final cohortKey = batchYear.isNotEmpty
        ? '$normalizedCollege|$batchYear|$slug'
        : '$normalizedCollege|all|$slug';

    return AttendanceCohort(
      college: normalizedCollege,
      collegeLabel: collegeLabel(normalizedCollege),
      branchName: resolvedBranch,
      branchSlug: slug,
      batchYear: batchYear,
      cohortKey: cohortKey,
    );
  }

  /// Syncs the current user's overall attendance into their `users/{uid}` doc
  /// keyed by normalized [rollNumber] when ranking is enabled.
  /// Skips cached data, invalid/fake rolls or stats, and unchanged values.
  static Future<void> syncCurrentUserAttendance({
    required AttendanceCohort cohort,
    required String rollNumber,
    required double percentage,
    required int attended,
    required int held,
    bool isFromCache = false,
  }) async {
    final cleanRoll = normalizeRollNumber(rollNumber);
    final rollKey = rollDedupeKey(cleanRoll);
    if (rollKey.isEmpty ||
        held <= 0 ||
        attended < 0 ||
        percentage < 0.0 ||
        percentage > 100.0 ||
        attended > held ||
        (attended / held) * 100.0 > 100.0) {
      await clearUserRankingData();
      return;
    }
    if (isFromCache) return;

    final clampedPct = double.parse(percentage.toStringAsFixed(1));

    if (debugSyncOverride != null) {
      await debugSyncOverride!(
        cohort,
        rollNumber: cleanRoll,
        percentage: clampedPct,
        attended: attended,
        held: held,
      );
      return;
    }

    final uid = _auth?.currentUser?.uid;
    final db = _firestore;
    if (uid == null || db == null) return;

    final sig = '$uid|${cohort.cohortKey}|$rollKey|$clampedPct|$attended|$held';
    if (_lastSyncSignature == sig) return;

    try {
      final now = DateTime.now();
      final existingSnap = await db
          .collection('users')
          .where('attendanceRollKey', isEqualTo: rollKey)
          .get();

      bool hasMyDoc = false;
      bool myDocMatchesFresh = false;
      bool otherDocMatchesFresh = false;

      for (final doc in existingSnap.docs) {
        final d = doc.data();
        final samePayload =
            d['attendanceRankingEnabled'] != false &&
            d['attendanceCohortKey'] == cohort.cohortKey &&
            d['attendanceUniversity'] == cohort.college &&
            (d['attendancePercentage'] as num?)?.toDouble() == clampedPct &&
            (d['attendanceAttended'] as num?)?.toInt() == attended &&
            (d['attendanceHeld'] as num?)?.toInt() == held;
        final updatedAt = _parseUpdatedAt(d['attendanceUpdatedAt']);
        final isFresh =
            updatedAt != null && now.difference(updatedAt) < _refreshInterval;

        if (doc.id == uid) {
          hasMyDoc = true;
          if (samePayload && isFresh) {
            myDocMatchesFresh = true;
          }
        } else if (samePayload && isFresh) {
          otherDocMatchesFresh = true;
        }
      }

      if (otherDocMatchesFresh) {
        if (hasMyDoc) {
          await clearUserRankingData();
        }
        _lastSyncSignature = sig;
        return;
      }

      if (myDocMatchesFresh) {
        _lastSyncSignature = sig;
        return;
      }

      await db.collection('users').doc(uid).set(
        {
          'attendanceRankingEnabled': true,
          'attendanceRollKey': rollKey,
          'attendanceRollNumber': FieldValue.delete(),
          'attendanceCohortKey': cohort.cohortKey,
          'attendanceUniversity': cohort.college,
          'attendanceBranch': cohort.branchName,
          'attendanceBatch': cohort.batchYear,
          'attendancePercentage': clampedPct,
          'attendanceAttended': attended,
          'attendanceHeld': held,
          'attendanceUpdatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      _lastSyncSignature = sig;
    } catch (e) {
      debugPrint('[AttendanceRanking] sync failed: $e');
    }
  }

  /// Removes the user's ranking cohort & stats from Firestore.
  static Future<void> clearUserRankingData({bool disable = false}) async {
    _lastSyncSignature = null;
    final uid = _auth?.currentUser?.uid;
    final db = _firestore;
    if (uid == null || db == null) return;
    try {
      await db.collection('users').doc(uid).set(
        {
          if (disable) 'attendanceRankingEnabled': false,
          'attendanceRollKey': FieldValue.delete(),
          'attendanceRollNumber': FieldValue.delete(),
          'attendanceCohortKey': FieldValue.delete(),
          'attendanceUniversity': FieldValue.delete(),
          'attendanceBranch': FieldValue.delete(),
          'attendanceBatch': FieldValue.delete(),
          'attendancePercentage': FieldValue.delete(),
          'attendanceAttended': FieldValue.delete(),
          'attendanceHeld': FieldValue.delete(),
          'attendanceUpdatedAt': FieldValue.delete(),
        },
        SetOptions(merge: true),
      );
    } catch (e) {
      debugPrint('[AttendanceRanking] clear failed: $e');
    }
  }

  /// Fetches classmates in [cohort] who have ranking enabled and computes the
  /// user's class rank and simple insight. Deduplicates by normalized roll.
  static Future<ClassRankingResult> fetchClassRanking({
    required AttendanceCohort cohort,
    required double myPercentage,
    required int myAttended,
    required int myHeld,
    String? myRollNumber,
    String? myDisplayName,
  }) async {
    final clampedMyPct =
        double.parse(myPercentage.clamp(0.0, 100.0).toStringAsFixed(1));
    final normalizedMyRoll = normalizeRollNumber(myRollNumber);
    final myRollKey = rollDedupeKey(normalizedMyRoll);

    if (debugFetchOverride != null) {
      return debugFetchOverride!(
        cohort: cohort,
        myPercentage: clampedMyPct,
        myAttended: myAttended,
        myHeld: myHeld,
        myRollNumber: normalizedMyRoll.isEmpty ? null : normalizedMyRoll,
      );
    }

    final currentUser = _auth?.currentUser;
    final uid = currentUser?.uid ?? 'local_me';
    final fallbackName = (myDisplayName ?? currentUser?.displayName ?? 'You')
        .trim();
    final db = _firestore;
    final now = DateTime.now();

    final rawEntries = <ClassRankEntry>[];

    if (db != null && currentUser != null) {
      final snap = await db
          .collection('users')
          .where('attendanceCohortKey', isEqualTo: cohort.cohortKey)
          .get();

      for (final doc in snap.docs) {
        final d = doc.data();
        if (d['attendanceRankingEnabled'] == false) continue;
        if (d['attendanceUniversity'] != cohort.college) continue;
        if (cohort.batchYear.isNotEmpty &&
            (d['attendanceBatch'] ?? '').toString().trim() !=
                cohort.batchYear) {
          continue;
        }

        final isMe = doc.id == uid;
        if (isMe) continue;

        final docRollKey = (d['attendanceRollKey'] ?? '').toString().trim().toLowerCase();
        if (!_isValidRollKey(docRollKey)) continue;

        if (myRollKey.isNotEmpty && docRollKey == myRollKey) {
          continue;
        }

        final rawPct = (d['attendancePercentage'] as num?)?.toDouble();
        final held = (d['attendanceHeld'] as num?)?.toInt() ?? 0;
        final att = (d['attendanceAttended'] as num?)?.toInt() ?? 0;
        final updatedAt = _parseUpdatedAt(d['attendanceUpdatedAt']);

        if (!isEligibleRankingEntry(
          percentage: rawPct,
          held: held,
          attended: att,
          updatedAt: updatedAt,
          now: now,
        )) {
          continue;
        }

        final name = (d['displayName'] ?? d['studentName'] ?? 'Classmate')
            .toString()
            .trim();
        final photo = (d['photoUrl'] ?? '').toString().trim();

        rawEntries.add(
          ClassRankEntry(
            uid: doc.id,
            rollKey: docRollKey,
            displayName: name.isEmpty ? 'Classmate' : name,
            percentage: double.parse(rawPct!.toStringAsFixed(1)),
            attended: att,
            held: held,
            rank: 0,
            photoUrl: photo.isEmpty ? null : photo,
            updatedAt: updatedAt,
            hasVerifiedRoll: true,
            isMe: false,
          ),
        );
      }
    }

    // Add current user with fresh live stats (if valid <= 100%).
    if (myHeld > 0 &&
        myAttended >= 0 &&
        myPercentage >= 0.0 &&
        myPercentage <= 100.0 &&
        myAttended <= myHeld &&
        (normalizedMyRoll.isEmpty || isValidRollNumber(normalizedMyRoll))) {
      rawEntries.add(
        ClassRankEntry(
          uid: uid,
          rollNumber: normalizedMyRoll.isEmpty ? null : normalizedMyRoll,
          rollKey: myRollKey.isEmpty ? null : myRollKey,
          displayName: fallbackName.isEmpty ? 'You' : fallbackName,
          percentage: clampedMyPct,
          attended: myAttended,
          held: myHeld,
          rank: 0,
          photoUrl: currentUser?.photoURL,
          updatedAt: now,
          hasVerifiedRoll: true,
          isMe: true,
        ),
      );
    }

    return buildRankingResult(
      cohort: cohort,
      rawEntries: rawEntries,
      myPercentage: clampedMyPct,
    );
  }

  /// Deduplicates entries by hashed roll key / normalized roll (or `uid` when absent).
  /// Rules:
  /// - `isMe` always represents the current student's roll.
  /// - Verified roll entries take precedence over unverified ones.
  /// - Same stats (`percentage`, `attended`, `held`) do not overwrite existing.
  /// - New data (different stats with strictly newer `updatedAt`) updates.
  static List<ClassRankEntry> deduplicateEntries(
    List<ClassRankEntry> rawEntries,
  ) {
    final byKey = <String, ClassRankEntry>{};
    for (final entry in rawEntries) {
      String dedupeKey = '';
      final explicitKey = (entry.rollKey ?? '').trim().toLowerCase();
      if (explicitKey.isNotEmpty) {
        if (!_isValidRollKey(explicitKey)) continue;
        dedupeKey = 'roll:$explicitKey';
      } else if (entry.rollNumber != null &&
          entry.rollNumber!.trim().isNotEmpty) {
        final computedKey = rollDedupeKey(entry.rollNumber);
        if (computedKey.isEmpty) continue;
        dedupeKey = 'roll:$computedKey';
      } else {
        dedupeKey = 'uid:${entry.uid}';
      }
      final existing = byKey[dedupeKey];
      if (existing == null) {
        byKey[dedupeKey] = entry;
        continue;
      }
      if (_shouldReplaceEntry(existing, entry)) {
        byKey[dedupeKey] = entry;
      }
    }
    return byKey.values.toList();
  }

  static bool _shouldReplaceEntry(
    ClassRankEntry existing,
    ClassRankEntry candidate,
  ) {
    if (candidate.isMe != existing.isMe) {
      return candidate.isMe;
    }
    if (candidate.hasVerifiedRoll != existing.hasVerifiedRoll) {
      return candidate.hasVerifiedRoll;
    }
    final sameStats =
        candidate.percentage == existing.percentage &&
        candidate.attended == existing.attended &&
        candidate.held == existing.held;
    if (sameStats) {
      return false;
    }
    final existingTs = existing.updatedAt;
    final candidateTs = candidate.updatedAt;
    if (candidateTs != null && existingTs == null) {
      return true;
    }
    if (candidateTs != null && existingTs != null) {
      return candidateTs.isAfter(existingTs);
    }
    return false;
  }

  /// Pure computation helper (also used in tests) that deduplicates & ranks
  /// [rawEntries] and generates simple class stats and a crisp 1-line insight.
  static ClassRankingResult buildRankingResult({
    required AttendanceCohort cohort,
    required List<ClassRankEntry> rawEntries,
    required double myPercentage,
  }) {
    final deduplicated = deduplicateEntries(rawEntries);
    final sorted = List<ClassRankEntry>.from(deduplicated)
      ..sort((a, b) {
        final pctCmp = b.percentage.compareTo(a.percentage);
        if (pctCmp != 0) return pctCmp;
        final ratioA = a.held > 0 ? a.attended / a.held : 0.0;
        final ratioB = b.held > 0 ? b.attended / b.held : 0.0;
        final ratioCmp = ratioB.compareTo(ratioA);
        if (ratioCmp != 0) return ratioCmp;
        final attCmp = b.attended.compareTo(a.attended);
        if (attCmp != 0) return attCmp;
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      });

    final ranked = <ClassRankEntry>[];
    var currentRank = 1;
    for (var i = 0; i < sorted.length; i++) {
      if (i > 0 && sorted[i].percentage < sorted[i - 1].percentage) {
        currentRank = i + 1;
      }
      ranked.add(sorted[i].copyWith(rank: currentRank));
    }

    final total = ranked.length;
    if (total == 0) {
      return ClassRankingResult(
        cohort: cohort,
        myRank: 1,
        totalStudents: 0,
        myPercentage: myPercentage,
        classAverage: 0.0,
        topPercentage: 0.0,
        lowestPercentage: 0.0,
        topPercentile: 100,
        deltaFromAverage: 0.0,
        insight: 'Classmates appear here as they sync',
        entries: const [],
      );
    }
    final me = ranked.firstWhere(
      (e) => e.isMe,
      orElse: () => ranked.first,
    );

    final sum = ranked.fold<double>(0.0, (acc, e) => acc + e.percentage);
    final avg = total > 0 ? sum / total : myPercentage;
    final top = total > 0 ? ranked.first.percentage : myPercentage;
    final low = total > 0 ? ranked.last.percentage : myPercentage;
    final delta = me.percentage - avg;
    final percentile = total <= 1
        ? 100
        : ((me.rank / total) * 100).ceil().clamp(1, 100);

    final insight = _buildSimpleInsight(
      myRank: me.rank,
      total: total,
      myPercentage: me.percentage,
      classAverage: avg,
      topPercentage: top,
      secondPercentage: ranked.length > 1 ? ranked[1].percentage : null,
    );

    return ClassRankingResult(
      cohort: cohort,
      myRank: me.rank,
      totalStudents: total,
      myPercentage: me.percentage,
      classAverage: double.parse(avg.toStringAsFixed(1)),
      topPercentage: double.parse(top.toStringAsFixed(1)),
      lowestPercentage: double.parse(low.toStringAsFixed(1)),
      topPercentile: percentile,
      deltaFromAverage: double.parse(delta.toStringAsFixed(1)),
      insight: insight,
      entries: ranked,
    );
  }

  static String _buildSimpleInsight({
    required int myRank,
    required int total,
    required double myPercentage,
    required double classAverage,
    required double topPercentage,
    double? secondPercentage,
  }) {
    if (total <= 1) {
      return 'Classmates appear here as they sync';
    }
    if (myRank == 1) {
      if (secondPercentage != null && myPercentage > secondPercentage) {
        final lead = (myPercentage - secondPercentage).toStringAsFixed(1);
        return 'Leading the class by $lead%';
      }
      return 'Tied for #1 in your class';
    }
    final diff = myPercentage - classAverage;
    if (diff >= 5.0) {
      return '${diff.toStringAsFixed(1)}% ahead of class average';
    }
    if (diff >= 0.5) {
      return '${diff.toStringAsFixed(1)}% above class average';
    }
    if (diff > -0.5) {
      return 'Right at class average';
    }
    return '${diff.abs().toStringAsFixed(1)}% behind class average';
  }
}
