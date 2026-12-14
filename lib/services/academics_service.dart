import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../main.dart';
import '../models/academic_resource_model.dart';
import 'academics_offline_service.dart';
import 'file_upload_service.dart';
import 'moderation_service.dart';
import 'moderator_verification_service.dart';
import 'role_service.dart';

/// Result returned when a student reports an academic resource.
class AcademicReportResult {
  final bool alreadyReported;
  final int newReportCount;
  final bool autoHidden;

  const AcademicReportResult({
    required this.alreadyReported,
    required this.newReportCount,
    required this.autoHidden,
  });
}

/// Service powering the Academics feature: uploading resources with tags,
/// streaming branch/semester resources, 5-report auto-hide moderation,
/// and Superuser visibility controls.
class AcademicsService {
  static final AcademicsService instance = AcademicsService._();
  AcademicsService._();

  static const String _resourcesCol = 'academic_resources';
  static const String _reportsCol = 'academic_reports';

  FirebaseFirestore get _firestore => FirebaseFirestore.instance;
  FirebaseAuth get _auth => FirebaseAuth.instance;
  AcademicsOfflineService get _offline => AcademicsOfflineService.instance;

  String get _effectiveUniversityId {
    final cached = U.cachedUniversityId.trim().toLowerCase();
    return cached.isNotEmpty ? cached : 'default';
  }

  /// Loads current user's profile branch, college, & persisted active semester.
  Future<
      ({
        String universityId,
        String universityName,
        String branch,
        String? profileBranch,
        int activeSemester,
      })> loadUserAcademicContext() async {
    final savedSem = await _offline.getActiveSemester();
    final savedBranch = await _offline.getSelectedBranch();
    String? profileBranch;
    String resolvedUniId = _effectiveUniversityId;
    String resolvedUniName = U.cachedUniversityName.trim();

    try {
      final user = _auth.currentUser;
      if (user != null) {
        final doc = await _firestore.collection('users').doc(user.uid).get();
        final data = doc.data();
        if (data != null) {
          final remoteUniId =
              (data['selectedUniversityId'] as String? ?? '').trim().toLowerCase();
          final remoteUniName = (data['universityName'] as String? ??
                  data['university'] as String? ??
                  '')
              .trim();
          if (remoteUniId.isNotEmpty) {
            resolvedUniId = remoteUniId;
            if (remoteUniName.isNotEmpty) {
              resolvedUniName = remoteUniName;
            }
            U.setCachedUniversity(
              remoteUniId,
              resolvedUniName.isNotEmpty ? resolvedUniName : U.cachedUniversityName,
            );
          }

          final rawBranch = (data['branch'] as String? ?? '').trim();
          if (rawBranch.isNotEmpty) {
            profileBranch = rawBranch;
          }
          final remoteSem = (data['activeSemester'] as num?)?.toInt();
          if (remoteSem != null && remoteSem >= 1 && remoteSem <= 8) {
            await _offline.setActiveSemester(remoteSem);
          }
        }
      }
    } catch (_) {
      // Offline or unavailable — rely on local persisted values gracefully.
    }

    final resolvedSem = await _offline.getActiveSemester();
    final resolvedBranch =
        savedBranch ?? profileBranch ?? AcademicResource.allBranchesValue;
    return (
      universityId: resolvedUniId,
      universityName: resolvedUniName,
      branch: resolvedBranch,
      profileBranch: profileBranch,
      activeSemester: resolvedSem > 0 ? resolvedSem : savedSem,
    );
  }

  /// Persists the user's active semester locally and best-effort to Firestore.
  Future<void> saveActiveSemester(int semester) async {
    final clamped = semester.clamp(1, 8);
    await _offline.setActiveSemester(clamped);
    try {
      final user = _auth.currentUser;
      if (user != null) {
        await _firestore.collection('users').doc(user.uid).set(
          {'activeSemester': clamped},
          SetOptions(merge: true),
        );
      }
    } catch (_) {}
  }

  /// Persists the user's selected Academics branch locally.
  Future<void> saveSelectedBranch(String branch) async {
    await _offline.setSelectedBranch(branch);
  }

  /// Streams visible (non-hidden) academic resources for the current university.
  Stream<List<AcademicResource>> streamResources({String? universityId}) {
    final uniId = (universityId != null && universityId.trim().isNotEmpty)
        ? universityId.trim().toLowerCase()
        : _effectiveUniversityId;

    return _firestore
        .collection(_resourcesCol)
        .where('universityId', isEqualTo: uniId)
        .snapshots()
        .asyncMap((snap) async {
      final list = snap.docs
          .map((d) => AcademicResource.fromMap(d.data(), id: d.id))
          .where((r) => !r.isHidden)
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      return _offline.annotateWithLocalState(list);
    });
  }

  /// One-shot fetch of visible resources (used by the Offline Download Screen).
  Future<List<AcademicResource>> fetchVisibleResources({
    String? universityId,
    String? branch,
    int? semester,
  }) async {
    final uniId = (universityId != null && universityId.trim().isNotEmpty)
        ? universityId.trim().toLowerCase()
        : _effectiveUniversityId;

    final snap = await _firestore
        .collection(_resourcesCol)
        .where('universityId', isEqualTo: uniId)
        .get();

    final list = snap.docs
        .map((d) => AcademicResource.fromMap(d.data(), id: d.id))
        .where((r) {
      if (r.isHidden) return false;
      if (branch != null &&
          branch != AcademicResource.allBranchesValue &&
          r.branch != AcademicResource.allBranchesValue &&
          r.branch.toLowerCase() != branch.toLowerCase()) {
        return false;
      }
      if (semester != null && r.semester != semester) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    return _offline.annotateWithLocalState(list);
  }

  /// Uploads an academic resource (text note, image, any file, or link) with tags.
  Future<AcademicResource> uploadResource({
    required String title,
    required String branch,
    required int semester,
    required AcademicResourceType type,
    required List<String> tags,
    String description = '',
    String subject = '',
    File? attachmentFile,
    Uint8List? attachmentBytes,
    String? attachmentFileName,
    int? attachmentSizeBytes,
    String? externalUrl,
    String? universityId,
    String? customIconId,
    void Function(String status, double progress)? onProgress,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('Please sign in to upload resources.');
    }

    final modState = await ModerationService.instance
        .fetchCurrentUserModeration(forceServer: true);
    if (modState.isAccountBlocked) {
      throw Exception('Your account is currently suspended from UTOPIA.');
    }
    if (modState.isAcademicsUploadRestricted) {
      final until = modState.academicsUploadBannedUntil;
      final expiry = until != null
          ? ' (${ModerationService.formatExpiry(until)})'
          : '';
      final reason = modState.academicsUploadBanReason.isNotEmpty
          ? ' Reason: ${modState.academicsUploadBanReason}'
          : '';
      throw Exception(
        'Your Academics upload access has been restricted$expiry.$reason',
      );
    }
    if (!modState.canUploadAcademics) {
      throw Exception(
        'Moderator verification is required to upload Academics resources.',
      );
    }

    final uniId = (universityId != null && universityId.trim().isNotEmpty)
        ? universityId.trim().toLowerCase()
        : _effectiveUniversityId;

    final uploaded = await _uploadAttachmentIfNeeded(
      attachmentFile: attachmentFile,
      attachmentBytes: attachmentBytes,
      attachmentFileName: attachmentFileName,
      universityId: uniId,
      onProgress: onProgress,
    );

    onProgress?.call('Saving resource...', 0.88);

    // Fetch display name cleanly from Firestore users doc if available.
    String uploaderName = UtopiaApp.sanitizeDisplayName(user.displayName);
    String? uploaderPhoto = user.photoURL;
    try {
      final userDoc = await _firestore.collection('users').doc(user.uid).get();
      final data = userDoc.data();
      if (data != null) {
        uploaderName = UtopiaApp.sanitizeDisplayName(
          (data['displayName'] as String?) ?? user.displayName,
        );
        final pUrl = (data['photoUrl'] as String?)?.trim();
        if (pUrl != null && pUrl.isNotEmpty) {
          uploaderPhoto = pUrl;
        }
      }
    } catch (_) {}

    final now = DateTime.now();
    final docRef = _firestore.collection(_resourcesCol).doc();
    final cleanedTags = _cleanTags(tags);

    final resource = AcademicResource(
      id: docRef.id,
      universityId: uniId,
      branch: branch.trim().isEmpty
          ? AcademicResource.allBranchesValue
          : branch.trim(),
      semester: semester.clamp(1, 8),
      title: title.trim(),
      description: description.trim(),
      subject: subject.trim(),
      type: type,
      tags: cleanedTags,
      fileUrl: uploaded.fileUrl,
      fileName: attachmentFileName?.trim(),
      fileExtension: uploaded.fileExtension,
      fileSizeBytes: attachmentSizeBytes,
      externalUrl:
          externalUrl != null && externalUrl.trim().isNotEmpty
              ? externalUrl.trim()
              : null,
      uploaderUid: user.uid,
      uploaderName: uploaderName,
      uploaderPhotoUrl: uploaderPhoto,
      createdAt: now,
      updatedAt: now,
      customIconId: customIconId != null && customIconId.trim().isNotEmpty
          ? customIconId.trim()
          : null,
    );

    await docRef.set(resource.toFirestore());
    if (modState.role == AppUserRole.moderator) {
      await _refreshModeratorClockAfterActivity(resource.id);
    }
    onProgress?.call('Published!', 1.0);
    return resource;
  }

  Future<void> _refreshModeratorClockAfterActivity(String resourceId) async {
    try {
      await ModeratorVerificationService.instance.refreshModeratorActivity(
        resourceId: resourceId,
      );
    } catch (_) {
      // Firestore trigger onAcademicResourceCreated/Updated also resets the clock.
    }
    try {
      await ModerationService.instance.fetchCurrentUserModeration(
        forceServer: true,
      );
    } catch (_) {}
  }

  /// Updates an existing academic resource uploaded by the current user.
  Future<AcademicResource> updateResource({
    required AcademicResource existing,
    required String title,
    required String branch,
    required int semester,
    required AcademicResourceType type,
    required List<String> tags,
    String description = '',
    String subject = '',
    File? newAttachmentFile,
    Uint8List? newAttachmentBytes,
    String? newAttachmentFileName,
    int? newAttachmentSizeBytes,
    bool removeExistingAttachment = false,
    String? externalUrl,
    String? customIconId,
    bool clearCustomIcon = false,
    void Function(String status, double progress)? onProgress,
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('Please sign in to edit resources.');
    }
    if (user.uid != existing.uploaderUid) {
      throw Exception('You can only edit resources you uploaded.');
    }

    final supportsAttachment =
        type == AcademicResourceType.file || type == AcademicResourceType.image;
    final bool clearAttachment = !supportsAttachment || removeExistingAttachment;

    String? resolvedUrl = clearAttachment ? null : existing.fileUrl;
    String? resolvedName = clearAttachment ? null : existing.fileName;
    String? resolvedExt = clearAttachment ? null : existing.fileExtension;
    int? resolvedSize = clearAttachment ? null : existing.fileSizeBytes;
    bool attachmentChanged = clearAttachment && existing.hasAttachmentFile;

    if (supportsAttachment &&
        (newAttachmentFile != null || newAttachmentBytes != null)) {
      final uploaded = await _uploadAttachmentIfNeeded(
        attachmentFile: newAttachmentFile,
        attachmentBytes: newAttachmentBytes,
        attachmentFileName: newAttachmentFileName,
        universityId: existing.universityId,
        onProgress: onProgress,
      );
      resolvedUrl = uploaded.fileUrl;
      final fallbackName = (!kIsWeb && newAttachmentFile != null)
          ? newAttachmentFile.path.split(Platform.pathSeparator).last
          : 'attachment';
      resolvedName = newAttachmentFileName?.trim() ?? fallbackName;
      resolvedExt = uploaded.fileExtension;
      resolvedSize = newAttachmentSizeBytes;
      attachmentChanged = true;
    }

    onProgress?.call('Saving changes...', 0.88);

    final now = DateTime.now();
    final cleanedTags = _cleanTags(tags);
    final normalizedBranch = branch.trim().isEmpty
        ? AcademicResource.allBranchesValue
        : branch.trim();
    final normalizedSemester = semester.clamp(1, 8);
    final resolvedExternalUrl = type == AcademicResourceType.link &&
            externalUrl != null &&
            externalUrl.trim().isNotEmpty
        ? externalUrl.trim()
        : null;

    final resolvedCustomIcon = clearCustomIcon
        ? null
        : (customIconId != null && customIconId.trim().isNotEmpty
            ? customIconId.trim()
            : existing.customIconId);

    await _firestore.collection(_resourcesCol).doc(existing.id).update({
      'branch': normalizedBranch,
      'semester': normalizedSemester,
      'title': title.trim(),
      'description': description.trim(),
      'subject': subject.trim(),
      'type': type.name,
      'tags': cleanedTags,
      'fileUrl': resolvedUrl,
      'fileName': resolvedName,
      'fileExtension': resolvedExt,
      'fileSizeBytes': resolvedSize,
      'externalUrl': resolvedExternalUrl,
      'customIconId': resolvedCustomIcon,
      'updatedAt': Timestamp.fromDate(now),
    });

    final updated = AcademicResource(
      id: existing.id,
      universityId: existing.universityId,
      branch: normalizedBranch,
      semester: normalizedSemester,
      title: title.trim(),
      description: description.trim(),
      subject: subject.trim(),
      type: type,
      tags: cleanedTags,
      fileUrl: resolvedUrl,
      fileName: resolvedName,
      fileExtension: resolvedExt,
      fileSizeBytes: resolvedSize,
      externalUrl: resolvedExternalUrl,
      uploaderUid: existing.uploaderUid,
      uploaderName: existing.uploaderName,
      uploaderPhotoUrl: existing.uploaderPhotoUrl,
      createdAt: existing.createdAt,
      updatedAt: now,
      reportCount: existing.reportCount,
      totalReportCount: existing.totalReportCount,
      reportedByUids: existing.reportedByUids,
      isHidden: existing.isHidden,
      autoHidden: existing.autoHidden,
      hiddenReason: existing.hiddenReason,
      hiddenAt: existing.hiddenAt,
      moderatedByUid: existing.moderatedByUid,
      moderatedAt: existing.moderatedAt,
      downloadCount: existing.downloadCount,
      customIconId: resolvedCustomIcon,
      localFilePath: attachmentChanged ? null : existing.localFilePath,
      isDownloadedLocally:
          attachmentChanged ? false : existing.isDownloadedLocally,
      downloadedAt: attachmentChanged ? null : existing.downloadedAt,
    );

    if (attachmentChanged) {
      await _offline.removeDownloadedResource(existing.id);
    } else if (existing.isDownloadedLocally) {
      await _offline.refreshCachedMetadata(updated);
    }

    if (ModerationService.instance.currentCachedState.role ==
        AppUserRole.moderator) {
      await _refreshModeratorClockAfterActivity(existing.id);
    }

    onProgress?.call('Saved!', 1.0);
    return updated;
  }

  /// Updates only the custom Google Icon ID for an uploaded resource.
  Future<void> updateResourceCustomIcon(
    String resourceId,
    String? customIconId,
  ) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('Please sign in to update resource icons.');
    }
    await _firestore.collection(_resourcesCol).doc(resourceId).update({
      'customIconId': customIconId != null && customIconId.trim().isNotEmpty
          ? customIconId.trim()
          : null,
      'updatedAt': Timestamp.now(),
    });
  }

  List<String> _cleanTags(List<String> tags) => tags
      .map((t) => t.trim())
      .where((t) => t.isNotEmpty)
      .toSet()
      .toList();

  Future<({String? fileUrl, String? fileExtension})> _uploadAttachmentIfNeeded({
    required File? attachmentFile,
    Uint8List? attachmentBytes,
    required String? attachmentFileName,
    required String universityId,
    void Function(String status, double progress)? onProgress,
  }) async {
    if (attachmentFile == null && attachmentBytes == null) {
      return (fileUrl: null, fileExtension: null);
    }
    final fallbackName = (!kIsWeb && attachmentFile != null)
        ? attachmentFile.path.split(Platform.pathSeparator).last
        : 'attachment';
    final originalName = (attachmentFileName?.trim().isNotEmpty == true)
        ? attachmentFileName!.trim()
        : fallbackName;
    String? resolvedExt;
    if (originalName.contains('.')) {
      resolvedExt = originalName.split('.').last.toLowerCase();
    }
    onProgress?.call('Uploading $originalName...', 0.2);
    final uploadedUrl = await FileUploadService().uploadFile(
      file: attachmentFile,
      bytes: attachmentBytes,
      originalFilename: originalName,
      universityId: universityId,
      onProgress: (p) => onProgress?.call(
        'Uploading $originalName...',
        0.2 + (p * 0.6),
      ),
    );
    return (fileUrl: uploadedUrl, fileExtension: resolvedExt);
  }

  /// Reports an academic resource. On the 5th unique report, the resource is
  /// automatically hidden from student feeds and routed to the Superuser Panel.
  Future<AcademicReportResult> reportResource({
    required AcademicResource resource,
    required String reason,
    String details = '',
  }) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('Please sign in to report a resource.');
    }

    final resourceRef = _firestore.collection(_resourcesCol).doc(resource.id);
    late AcademicReportResult result;

    await _firestore.runTransaction((tx) async {
      final snap = await tx.get(resourceRef);
      if (!snap.exists || snap.data() == null) {
        throw Exception('This resource is no longer available.');
      }
      final current = AcademicResource.fromMap(snap.data()!, id: snap.id);
      if (current.reportedByUids.contains(user.uid)) {
        result = AcademicReportResult(
          alreadyReported: true,
          newReportCount: current.reportCount,
          autoHidden: current.isHidden,
        );
        return;
      }

      final updated = current.applyReport(user.uid);
      tx.update(resourceRef, {
        'reportCount': updated.reportCount,
        'totalReportCount': updated.totalReportCount,
        'reportedByUids': updated.reportedByUids,
        'isHidden': updated.isHidden,
        'autoHidden': updated.autoHidden,
        'hiddenReason': updated.hiddenReason,
        'hiddenAt': updated.hiddenAt != null
            ? Timestamp.fromDate(updated.hiddenAt!)
            : null,
        'updatedAt': Timestamp.now(),
      });

      result = AcademicReportResult(
        alreadyReported: false,
        newReportCount: updated.reportCount,
        autoHidden: updated.reportCount >= AcademicResource.autoHideReportThreshold &&
            updated.isHidden,
      );
    });

    if (!result.alreadyReported) {
      final reportRef = _firestore.collection(_reportsCol).doc();
      final report = AcademicReport(
        id: reportRef.id,
        resourceId: resource.id,
        resourceTitle: resource.title,
        universityId: resource.universityId,
        branch: resource.branch,
        semester: resource.semester,
        reporterUid: user.uid,
        reporterName: UtopiaApp.sanitizeDisplayName(user.displayName),
        reason: reason,
        details: details.trim(),
        createdAt: DateTime.now(),
      );
      await reportRef.set(report.toFirestore());
    }

    return result;
  }

  /// Streams all hidden or reported resources for the Superuser Moderation Panel.
  Stream<List<AcademicResource>> streamModerationQueue() {
    return _firestore.collection(_resourcesCol).snapshots().map((snap) {
      final items = snap.docs
          .map((d) => AcademicResource.fromMap(d.data(), id: d.id))
          .where((r) =>
              r.isHidden ||
              r.autoHidden ||
              r.reportCount > 0 ||
              r.totalReportCount > 0 ||
              r.moderatedByUid != null)
          .toList()
        ..sort((a, b) {
          if (a.isHidden != b.isHidden) return a.isHidden ? -1 : 1;
          final aDate = a.hiddenAt ?? a.updatedAt;
          final bDate = b.hiddenAt ?? b.updatedAt;
          return bDate.compareTo(aDate);
        });
      return items;
    });
  }

  /// Streams the live count of hidden academic resources for the Superuser Panel badge.
  Stream<int> streamHiddenCount() {
    return _firestore
        .collection(_resourcesCol)
        .where('isHidden', isEqualTo: true)
        .snapshots()
        .map((snap) => snap.docs.length);
  }

  /// Toggles visibility of a resource from the Superuser Panel.
  Future<void> setResourceVisibility({
    required AcademicResource resource,
    required bool hide,
  }) async {
    final user = _auth.currentUser;
    if (user == null) throw Exception('Not signed in.');

    final updated = resource.applyModerationToggle(
      hide: hide,
      moderatorUid: user.uid,
    );

    await _firestore.collection(_resourcesCol).doc(resource.id).update({
      'isHidden': updated.isHidden,
      'autoHidden': updated.autoHidden,
      'reportCount': updated.reportCount,
      'reportedByUids': updated.reportedByUids,
      'hiddenReason': updated.hiddenReason,
      'hiddenAt': updated.hiddenAt != null
          ? Timestamp.fromDate(updated.hiddenAt!)
          : null,
      'moderatedByUid': updated.moderatedByUid,
      'moderatedAt': updated.moderatedAt != null
          ? Timestamp.fromDate(updated.moderatedAt!)
          : null,
      'updatedAt': Timestamp.now(),
    });
  }

  /// Fetches report breakdown records for a specific resource (Superuser view).
  Future<List<AcademicReport>> fetchReportsForResource(String resourceId) async {
    try {
      final snap = await _firestore
          .collection(_reportsCol)
          .where('resourceId', isEqualTo: resourceId)
          .get();
      final reports = snap.docs
          .map((d) => AcademicReport.fromMap(d.data(), id: d.id))
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return reports;
    } catch (e) {
      debugPrint('AcademicsService: failed to fetch reports: $e');
      return [];
    }
  }

  /// Permanently deletes a resource (uploader or superuser).
  Future<void> deleteResource(String resourceId) async {
    await _firestore.collection(_resourcesCol).doc(resourceId).delete();
    await _offline.removeDownloadedResource(resourceId);
  }

  /// Fetches a single visible academic resource by [resourceId] for deep links.
  Future<AcademicResource?> getResourceById(String resourceId) async {
    final cleanId = resourceId.trim();
    if (cleanId.isEmpty) return null;
    final doc = await _firestore.collection(_resourcesCol).doc(cleanId).get();
    if (!doc.exists || doc.data() == null) return null;
    final resource = AcademicResource.fromMap(doc.data()!, id: doc.id);
    if (resource.isHidden) return null;
    final annotated = await _offline.annotateWithLocalState([resource]);
    return annotated.isNotEmpty ? annotated.first : resource;
  }

  /// Shares an in-app UTOPIA resource link directly to the campus chat.
  Future<void> shareToCampusChat(AcademicResource resource) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw Exception('Please sign in to share in Campus Chat.');
    }

    String senderName = UtopiaApp.sanitizeDisplayName(user.displayName);
    String? senderPhoto = user.photoURL;
    try {
      final userDoc = await _firestore.collection('users').doc(user.uid).get();
      final data = userDoc.data();
      if (data != null) {
        senderName = UtopiaApp.sanitizeDisplayName(
          (data['displayName'] as String?) ?? user.displayName,
        );
        final pUrl = (data['photoUrl'] as String?)?.trim();
        if (pUrl != null && pUrl.isNotEmpty) {
          senderPhoto = pUrl;
        }
      }
    } catch (_) {}

    final rawUniId = resource.universityId.trim().toLowerCase();
    final targetUniId =
        (rawUniId.isEmpty || rawUniId == 'default') ? 'support' : rawUniId;
    final subjectPart =
        resource.subject.isNotEmpty ? ' • ${resource.subject}' : '';

    await _firestore
        .collection('uni_chats')
        .doc(targetUniId)
        .collection('messages')
        .add({
      'senderId': user.uid,
      'senderName': senderName,
      'senderEmail': user.email ?? '',
      'senderPhotoUrl': senderPhoto,
      'text': '📚 Shared: ${resource.title} (Sem ${resource.semester} • ${resource.branch}$subjectPart)',
      'mediaType': 'text',
      'timestamp': FieldValue.serverTimestamp(),
      'type': 'academic_resource',
      'academicResourceId': resource.id,
      'academicResource': {
        'resourceId': resource.id,
        'title': resource.title,
        'resourceType': resource.type.name,
        'branch': resource.branch,
        'semester': resource.semester,
        'subject': resource.subject,
        'uploaderName': resource.uploaderName,
      },
      'views': [user.uid],
    });
  }

  /// Best-effort download counter increment.
  Future<void> incrementDownloadCount(String resourceId) async {
    try {
      await _firestore.collection(_resourcesCol).doc(resourceId).update({
        'downloadCount': FieldValue.increment(1),
      });
    } catch (_) {}
  }
}
