import 'package:cloud_firestore/cloud_firestore.dart';

/// Supported types of student-uploaded academic resources.
enum AcademicResourceType {
  text,
  file,
  image,
  link;

  String get label => switch (this) {
        AcademicResourceType.text => 'Text Note',
        AcademicResourceType.file => 'File',
        AcademicResourceType.image => 'Image',
        AcademicResourceType.link => 'Link',
      };

  static AcademicResourceType fromString(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    return AcademicResourceType.values.firstWhere(
      (t) => t.name == normalized,
      orElse: () => AcademicResourceType.text,
    );
  }
}

/// Scope for searching academic resources.
enum AcademicSearchScope {
  currentSemester,
  allSemesters,
}

/// Curated quick tags for student academic uploads and filtering.
const List<String> kAcademicPresetTags = [
  'Notes',
  'PYQs',
  'Mid-1',
  'Mid-2',
  'Sem Exam',
  'Lab Manual',
  'Syllabus',
  'Assignment',
  'Slides',
  'Cheat Sheet',
  'Important',
  'Viva',
  'Project',
];

/// Common report reasons when flagging a resource.
const List<String> kAcademicReportReasons = [
  'Wrong semester or branch',
  'Incorrect or outdated content',
  'Broken or unreadable file',
  'Spam or irrelevant upload',
  'Inappropriate content',
];

/// Model representing a single Academic resource shared by students.
class AcademicResource {
  static const int autoHideReportThreshold = 5;
  static const String allBranchesValue = 'All Branches';

  final String id;
  final String universityId;
  final String branch;
  final int semester;
  final String title;
  final String description;
  final String subject;
  final AcademicResourceType type;
  final List<String> tags;
  final String? fileUrl;
  final String? fileName;
  final String? fileExtension;
  final int? fileSizeBytes;
  final String? externalUrl;
  final String uploaderUid;
  final String uploaderName;
  final String? uploaderPhotoUrl;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int reportCount;
  final int totalReportCount;
  final List<String> reportedByUids;
  final bool isHidden;
  final bool autoHidden;
  final String? hiddenReason;
  final DateTime? hiddenAt;
  final String? moderatedByUid;
  final DateTime? moderatedAt;
  final int downloadCount;
  final String? customIconId;

  /// Runtime / local-cache fields (not persisted to Firestore).
  final String? localFilePath;
  final bool isDownloadedLocally;
  final DateTime? downloadedAt;

  const AcademicResource({
    required this.id,
    required this.universityId,
    required this.branch,
    required this.semester,
    required this.title,
    this.description = '',
    this.subject = '',
    required this.type,
    this.tags = const [],
    this.fileUrl,
    this.fileName,
    this.fileExtension,
    this.fileSizeBytes,
    this.externalUrl,
    required this.uploaderUid,
    required this.uploaderName,
    this.uploaderPhotoUrl,
    required this.createdAt,
    required this.updatedAt,
    this.reportCount = 0,
    this.totalReportCount = 0,
    this.reportedByUids = const [],
    this.isHidden = false,
    this.autoHidden = false,
    this.hiddenReason,
    this.hiddenAt,
    this.moderatedByUid,
    this.moderatedAt,
    this.downloadCount = 0,
    this.customIconId,
    this.localFilePath,
    this.isDownloadedLocally = false,
    this.downloadedAt,
  });

  bool get hasAttachmentFile => fileUrl != null && fileUrl!.trim().isNotEmpty;

  bool get isImageAttachment {
    if (type == AcademicResourceType.image) return true;
    final ext = (fileExtension ?? '').toLowerCase();
    return const ['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'bmp']
        .contains(ext);
  }

  bool get isPdfAttachment {
    final ext = (fileExtension ?? '').trim().toLowerCase();
    if (ext == 'pdf') return true;
    final name = (fileName ?? '').trim().toLowerCase();
    if (name.endsWith('.pdf')) return true;
    final url = (fileUrl ?? '').trim().toLowerCase().split('?').first;
    return url.endsWith('.pdf');
  }

  String get formattedSize {
    final bytes = fileSizeBytes;
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String get resolvedExtension {
    if (fileExtension != null && fileExtension!.trim().isNotEmpty) {
      return fileExtension!.trim().toUpperCase();
    }
    if (fileName != null && fileName!.contains('.')) {
      return fileName!.split('.').last.trim().toUpperCase();
    }
    return switch (type) {
      AcademicResourceType.text => 'NOTE',
      AcademicResourceType.image => 'IMG',
      AcademicResourceType.link => 'LINK',
      AcademicResourceType.file => 'FILE',
    };
  }

  AcademicResource copyWith({
    String? id,
    String? universityId,
    String? branch,
    int? semester,
    String? title,
    String? description,
    String? subject,
    AcademicResourceType? type,
    List<String>? tags,
    String? fileUrl,
    String? fileName,
    String? fileExtension,
    int? fileSizeBytes,
    String? externalUrl,
    String? uploaderUid,
    String? uploaderName,
    String? uploaderPhotoUrl,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? reportCount,
    int? totalReportCount,
    List<String>? reportedByUids,
    bool? isHidden,
    bool? autoHidden,
    String? hiddenReason,
    DateTime? hiddenAt,
    String? moderatedByUid,
    DateTime? moderatedAt,
    int? downloadCount,
    String? customIconId,
    bool clearCustomIcon = false,
    String? localFilePath,
    bool? isDownloadedLocally,
    DateTime? downloadedAt,
  }) {
    return AcademicResource(
      id: id ?? this.id,
      universityId: universityId ?? this.universityId,
      branch: branch ?? this.branch,
      semester: (semester ?? this.semester).clamp(1, 8),
      title: title ?? this.title,
      description: description ?? this.description,
      subject: subject ?? this.subject,
      type: type ?? this.type,
      tags: tags ?? this.tags,
      fileUrl: fileUrl ?? this.fileUrl,
      fileName: fileName ?? this.fileName,
      fileExtension: fileExtension ?? this.fileExtension,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      externalUrl: externalUrl ?? this.externalUrl,
      uploaderUid: uploaderUid ?? this.uploaderUid,
      uploaderName: uploaderName ?? this.uploaderName,
      uploaderPhotoUrl: uploaderPhotoUrl ?? this.uploaderPhotoUrl,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      reportCount: reportCount ?? this.reportCount,
      totalReportCount: totalReportCount ?? this.totalReportCount,
      reportedByUids: reportedByUids ?? this.reportedByUids,
      isHidden: isHidden ?? this.isHidden,
      autoHidden: autoHidden ?? this.autoHidden,
      hiddenReason: hiddenReason ?? this.hiddenReason,
      hiddenAt: hiddenAt ?? this.hiddenAt,
      moderatedByUid: moderatedByUid ?? this.moderatedByUid,
      moderatedAt: moderatedAt ?? this.moderatedAt,
      downloadCount: downloadCount ?? this.downloadCount,
      customIconId: clearCustomIcon ? null : (customIconId ?? this.customIconId),
      localFilePath: localFilePath ?? this.localFilePath,
      isDownloadedLocally: isDownloadedLocally ?? this.isDownloadedLocally,
      downloadedAt: downloadedAt ?? this.downloadedAt,
    );
  }

  /// Applies a report from [reporterUid], returning the updated model.
  /// Automatically hides the resource once [autoHideReportThreshold] (5) reports are reached.
  AcademicResource applyReport(String reporterUid) {
    if (reportedByUids.contains(reporterUid)) {
      return this;
    }
    final nextReporters = [...reportedByUids, reporterUid];
    final nextReports = reportCount + 1;
    final nextTotal = totalReportCount + 1;
    final shouldAutoHide = nextReports >= autoHideReportThreshold;

    return copyWith(
      reportCount: nextReports,
      totalReportCount: nextTotal,
      reportedByUids: nextReporters,
      isHidden: shouldAutoHide ? true : isHidden,
      autoHidden: shouldAutoHide ? true : autoHidden,
      hiddenReason: shouldAutoHide
          ? 'Auto-hidden after reaching $autoHideReportThreshold student reports'
          : hiddenReason,
      hiddenAt: shouldAutoHide ? (hiddenAt ?? DateTime.now()) : hiddenAt,
    );
  }

  /// Applies superuser visibility toggle.
  AcademicResource applyModerationToggle({
    required bool hide,
    required String moderatorUid,
  }) {
    final now = DateTime.now();
    return AcademicResource(
      id: id,
      universityId: universityId,
      branch: branch,
      semester: semester,
      title: title,
      description: description,
      subject: subject,
      type: type,
      tags: tags,
      fileUrl: fileUrl,
      fileName: fileName,
      fileExtension: fileExtension,
      fileSizeBytes: fileSizeBytes,
      externalUrl: externalUrl,
      uploaderUid: uploaderUid,
      uploaderName: uploaderName,
      uploaderPhotoUrl: uploaderPhotoUrl,
      createdAt: createdAt,
      updatedAt: now,
      reportCount: hide ? reportCount : 0,
      totalReportCount: totalReportCount,
      reportedByUids: hide ? reportedByUids : const [],
      isHidden: hide,
      autoHidden: hide ? autoHidden : false,
      hiddenReason: hide ? (hiddenReason ?? 'Hidden by moderator') : null,
      hiddenAt: hide ? (hiddenAt ?? now) : null,
      moderatedByUid: moderatorUid,
      moderatedAt: now,
      downloadCount: downloadCount,
      localFilePath: localFilePath,
      isDownloadedLocally: isDownloadedLocally,
      downloadedAt: downloadedAt,
    );
  }

  static const String generalSubjectLabel = 'General';

  /// Extracts a resource document ID from a raw pasted ID, `ID: <id>`, or `utopia://academic/<id>` URI.
  static String? extractPastedResourceId(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // Strip optional explicit ID label prefixes like "ID: abc123" or "id=abc123"
    final prefixMatch = RegExp(r'^(?:file\s*)?id\s*[:=]\s*(.+)$', caseSensitive: false)
        .firstMatch(trimmed);
    if (prefixMatch != null) {
      trimmed = prefixMatch.group(1)!.trim();
    }

    if (trimmed.isEmpty || trimmed.contains(RegExp(r'\s'))) return null;

    final lower = trimmed.toLowerCase();
    const prefix = 'utopia://academic/';
    if (lower.startsWith(prefix)) {
      final rest = trimmed.substring(prefix.length).split('?').first.split('/').first.trim();
      return rest.isEmpty ? null : rest;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        uri.hasScheme &&
        uri.pathSegments.length >= 2 &&
        uri.pathSegments[uri.pathSegments.length - 2].toLowerCase() == 'academic') {
      final candidate = uri.pathSegments.last.trim();
      if (RegExp(r'^[A-Za-z0-9_-]{6,64}$').hasMatch(candidate)) {
        return candidate;
      }
    }

    if (RegExp(r'^[A-Za-z0-9_-]{6,64}$').hasMatch(trimmed)) {
      return trimmed;
    }
    return null;
  }

  /// Returns a clean display/grouping course name, falling back to [generalSubjectLabel].
  String get normalizedSubject =>
      subject.trim().isNotEmpty ? subject.trim() : generalSubjectLabel;

  /// Checks whether this resource matches search query, semester scope, branch, course, type, and tag filters.
  bool matchesFilters({
    required String query,
    required int activeSemester,
    required AcademicSearchScope searchScope,
    required String selectedBranch,
    AcademicResourceType? typeFilter,
    String? tagFilter,
    String? subjectFilter,
  }) {
    if (isHidden) return false;

    if (searchScope == AcademicSearchScope.currentSemester &&
        semester != activeSemester) {
      return false;
    }

    if (selectedBranch != allBranchesValue &&
        branch != allBranchesValue &&
        branch.toLowerCase() != selectedBranch.toLowerCase()) {
      return false;
    }

    if (subjectFilter != null && subjectFilter.trim().isNotEmpty) {
      final needle = subjectFilter.trim().toLowerCase();
      if (normalizedSubject.toLowerCase() != needle) {
        return false;
      }
    }

    if (typeFilter != null && type != typeFilter) {
      return false;
    }

    if (tagFilter != null && tagFilter.trim().isNotEmpty) {
      final needle = tagFilter.trim().toLowerCase();
      final hasTag = tags.any((t) => t.toLowerCase() == needle);
      if (!hasTag) return false;
    }

    final cleanQuery = query.trim().toLowerCase();
    if (cleanQuery.isNotEmpty) {
      final extractedId = extractPastedResourceId(query)?.toLowerCase();
      if (extractedId != null && id.toLowerCase() == extractedId) {
        return true;
      }
      final haystack = [
        id,
        title,
        description,
        subject,
        branch,
        'sem $semester',
        'semester $semester',
        fileName ?? '',
        uploaderName,
        ...tags,
      ].join(' ').toLowerCase();
      if (!haystack.contains(cleanQuery)) {
        return false;
      }
    }

    return true;
  }

  static DateTime _parseDate(dynamic value, [DateTime? fallback]) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is String && value.isNotEmpty) {
      return DateTime.tryParse(value) ?? (fallback ?? DateTime.now());
    }
    return fallback ?? DateTime.now();
  }

  static DateTime? _parseNullableDate(dynamic value) {
    if (value == null) return null;
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is String && value.isNotEmpty) return DateTime.tryParse(value);
    return null;
  }

  factory AcademicResource.fromMap(Map<String, dynamic> map, {String? id}) {
    final rawSem = (map['semester'] as num?)?.toInt() ?? 1;
    final rawTags = (map['tags'] as List<dynamic>? ?? [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final rawReporters = (map['reportedByUids'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList();

    final created = _parseDate(map['createdAt']);
    return AcademicResource(
      id: id ?? (map['id'] ?? '').toString(),
      universityId: (map['universityId'] ?? '').toString(),
      branch: (map['branch'] ?? allBranchesValue).toString(),
      semester: rawSem.clamp(1, 8),
      title: (map['title'] ?? 'Untitled Resource').toString(),
      description: (map['description'] ?? '').toString(),
      subject: (map['subject'] ?? '').toString(),
      type: AcademicResourceType.fromString(map['type']?.toString()),
      tags: rawTags,
      fileUrl: map['fileUrl']?.toString(),
      fileName: map['fileName']?.toString(),
      fileExtension: map['fileExtension']?.toString(),
      fileSizeBytes: (map['fileSizeBytes'] as num?)?.toInt(),
      externalUrl: map['externalUrl']?.toString(),
      uploaderUid: (map['uploaderUid'] ?? '').toString(),
      uploaderName: (map['uploaderName'] ?? 'Student').toString(),
      uploaderPhotoUrl: map['uploaderPhotoUrl']?.toString(),
      createdAt: created,
      updatedAt: _parseDate(map['updatedAt'], created),
      reportCount: (map['reportCount'] as num?)?.toInt() ?? 0,
      totalReportCount: (map['totalReportCount'] as num?)?.toInt() ??
          (map['reportCount'] as num?)?.toInt() ??
          0,
      reportedByUids: rawReporters,
      isHidden: map['isHidden'] == true,
      autoHidden: map['autoHidden'] == true,
      hiddenReason: map['hiddenReason']?.toString(),
      hiddenAt: _parseNullableDate(map['hiddenAt']),
      moderatedByUid: map['moderatedByUid']?.toString(),
      moderatedAt: _parseNullableDate(map['moderatedAt']),
      downloadCount: (map['downloadCount'] as num?)?.toInt() ?? 0,
      customIconId: map['customIconId']?.toString(),
      localFilePath: map['localFilePath']?.toString(),
      isDownloadedLocally: map['isDownloadedLocally'] == true,
      downloadedAt: _parseNullableDate(map['downloadedAt']),
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'universityId': universityId,
      'branch': branch,
      'semester': semester,
      'title': title,
      'description': description,
      'subject': subject,
      'type': type.name,
      'tags': tags,
      'fileUrl': fileUrl,
      'fileName': fileName,
      'fileExtension': fileExtension,
      'fileSizeBytes': fileSizeBytes,
      'externalUrl': externalUrl,
      'uploaderUid': uploaderUid,
      'uploaderName': uploaderName,
      'uploaderPhotoUrl': uploaderPhotoUrl,
      'createdAt': Timestamp.fromDate(createdAt),
      'updatedAt': Timestamp.fromDate(updatedAt),
      'reportCount': reportCount,
      'totalReportCount': totalReportCount,
      'reportedByUids': reportedByUids,
      'isHidden': isHidden,
      'autoHidden': autoHidden,
      'hiddenReason': hiddenReason,
      'hiddenAt': hiddenAt != null ? Timestamp.fromDate(hiddenAt!) : null,
      'moderatedByUid': moderatedByUid,
      'moderatedAt':
          moderatedAt != null ? Timestamp.fromDate(moderatedAt!) : null,
      'downloadCount': downloadCount,
      if (customIconId != null && customIconId!.isNotEmpty)
        'customIconId': customIconId,
    };
  }

  Map<String, dynamic> toJsonMap() {
    return {
      'id': id,
      'universityId': universityId,
      'branch': branch,
      'semester': semester,
      'title': title,
      'description': description,
      'subject': subject,
      'type': type.name,
      'tags': tags,
      'fileUrl': fileUrl,
      'fileName': fileName,
      'fileExtension': fileExtension,
      'fileSizeBytes': fileSizeBytes,
      'externalUrl': externalUrl,
      'uploaderUid': uploaderUid,
      'uploaderName': uploaderName,
      'uploaderPhotoUrl': uploaderPhotoUrl,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'reportCount': reportCount,
      'totalReportCount': totalReportCount,
      'reportedByUids': reportedByUids,
      'isHidden': isHidden,
      'autoHidden': autoHidden,
      'hiddenReason': hiddenReason,
      'hiddenAt': hiddenAt?.toIso8601String(),
      'moderatedByUid': moderatedByUid,
      'moderatedAt': moderatedAt?.toIso8601String(),
      'downloadCount': downloadCount,
      'customIconId': customIconId,
      'localFilePath': localFilePath,
      'isDownloadedLocally': isDownloadedLocally,
      'downloadedAt': downloadedAt?.toIso8601String(),
    };
  }
}

/// Model representing an individual community report against an academic resource.
class AcademicReport {
  final String id;
  final String resourceId;
  final String resourceTitle;
  final String universityId;
  final String branch;
  final int semester;
  final String reporterUid;
  final String reporterName;
  final String reason;
  final String details;
  final DateTime createdAt;

  const AcademicReport({
    required this.id,
    required this.resourceId,
    required this.resourceTitle,
    required this.universityId,
    required this.branch,
    required this.semester,
    required this.reporterUid,
    required this.reporterName,
    required this.reason,
    this.details = '',
    required this.createdAt,
  });

  factory AcademicReport.fromMap(Map<String, dynamic> map, {String? id}) {
    return AcademicReport(
      id: id ?? (map['id'] ?? '').toString(),
      resourceId: (map['resourceId'] ?? '').toString(),
      resourceTitle: (map['resourceTitle'] ?? '').toString(),
      universityId: (map['universityId'] ?? '').toString(),
      branch: (map['branch'] ?? '').toString(),
      semester: (map['semester'] as num?)?.toInt() ?? 1,
      reporterUid: (map['reporterUid'] ?? '').toString(),
      reporterName: (map['reporterName'] ?? 'Student').toString(),
      reason: (map['reason'] ?? '').toString(),
      details: (map['details'] ?? '').toString(),
      createdAt: AcademicResource._parseDate(map['createdAt']),
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'resourceId': resourceId,
      'resourceTitle': resourceTitle,
      'universityId': universityId,
      'branch': branch,
      'semester': semester,
      'reporterUid': reporterUid,
      'reporterName': reporterName,
      'reason': reason,
      'details': details,
      'createdAt': Timestamp.fromDate(createdAt),
    };
  }
}
