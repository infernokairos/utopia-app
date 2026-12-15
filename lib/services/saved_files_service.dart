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

  Stream<List<SavedFileItem>> streamSavedFiles() {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) return Stream.value(const []);
    return _collectionFor(uid)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map(
          (snap) => snap.docs
              .map((doc) => SavedFileItem.fromMap(doc.data(), id: doc.id))
              .toList(),
        );
  }

  Future<PickedFileData?> pickFile() {
    return FileUploadService().pickFileData();
  }

  Future<SavedFileItem> uploadPickedFile(
    PickedFileData picked, {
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
    final docRef = _collectionFor(user.uid).doc();
    final item = SavedFileItem(
      id: docRef.id,
      name: picked.fileName,
      kind: 'file',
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

    final docRef = _collectionFor(user.uid).doc();
    final now = DateTime.now();
    final item = SavedFileItem(
      id: docRef.id,
      name: resolvedTitle,
      kind: 'note',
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

  Future<void> deleteItem(String id) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) return;
    await _collectionFor(uid).doc(id).delete();
  }
}
