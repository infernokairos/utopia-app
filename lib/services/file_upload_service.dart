import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

/// Maximum file size allowed for upload (9 MB).
const int kMaxUploadBytes = 9 * 1024 * 1024;

/// Hard limit — reject files above 15 MB outright.
const int kHardLimitBytes = 15 * 1024 * 1024;

/// Picked file payload supporting both native [File] paths and Web byte buffers.
class PickedFileData {
  final File? file;
  final Uint8List? bytes;
  final String fileName;
  final int sizeBytes;

  const PickedFileData({
    this.file,
    this.bytes,
    required this.fileName,
    required this.sizeBytes,
  });
}

/// Result of picking one or more files, separating valid payloads from errors.
class MultiPickResult {
  final List<PickedFileData> files;
  final List<String> errors;

  const MultiPickResult({
    this.files = const [],
    this.errors = const [],
  });
}

/// Service for uploading files to Cloudinary using signed uploads.
class FileUploadService {
  static final FileUploadService _instance = FileUploadService._internal();
  factory FileUploadService() => _instance;
  FileUploadService._internal();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 60),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );

  String? _cachedCloudName;
  String? _cachedPublicBaseUrl;
  String? _cachedRemoteCloudName;
  String? _cachedApiKey;
  String? _cachedApiSecret;

  /// Fetch Cloudinary public configuration from Firestore.
  Future<(String?, String?)> _getStorageConfig() async {
    if (_cachedCloudName != null && _cachedPublicBaseUrl != null) {
      return (_cachedCloudName, _cachedPublicBaseUrl);
    }
    try {
      final doc = await FirebaseFirestore.instance
          .collection('app_config')
          .doc('storage_config')
          .get()
          .timeout(const Duration(seconds: 8));
      if (!doc.exists) return (null, null);
      final cloudName = doc.data()?['cloud_name'] as String?;
      final publicBaseUrl = doc.data()?['public_base_url'] as String?;
      if (cloudName != null && cloudName.isNotEmpty) {
        _cachedCloudName = cloudName;
      }
      if (publicBaseUrl != null && publicBaseUrl.isNotEmpty) {
        _cachedPublicBaseUrl = publicBaseUrl;
      }
      return (cloudName, publicBaseUrl);
    } catch (e) {
      debugPrint('FileUploadService: Failed to fetch storage config: $e');
      return (null, null);
    }
  }

  /// Fetch Cloudinary signed-upload credentials from Remote Config.
  Future<(String?, String?, String?)> _getCloudinarySecrets() async {
    if (_cachedApiKey != null &&
        _cachedApiSecret != null &&
        _cachedRemoteCloudName != null) {
      return (_cachedApiKey, _cachedApiSecret, _cachedRemoteCloudName);
    }

    try {
      final remoteConfig = FirebaseRemoteConfig.instance;
      var apiKey = remoteConfig.getString('cloudinary_api_key');
      var apiSecret = remoteConfig.getString('cloudinary_api_secret');
      var remoteCloudName = remoteConfig.getString('cloudinary_cloud_name');

      if (apiKey.isEmpty || apiSecret.isEmpty) {
        await remoteConfig.fetchAndActivate().timeout(
              const Duration(seconds: 8),
            );
        apiKey = remoteConfig.getString('cloudinary_api_key');
        apiSecret = remoteConfig.getString('cloudinary_api_secret');
        remoteCloudName = remoteConfig.getString('cloudinary_cloud_name');
      }

      _cachedApiKey = apiKey.isNotEmpty ? apiKey : null;
      _cachedApiSecret = apiSecret.isNotEmpty ? apiSecret : null;
      _cachedRemoteCloudName =
          remoteCloudName.isNotEmpty ? remoteCloudName : null;

      return (_cachedApiKey, _cachedApiSecret, _cachedRemoteCloudName);
    } catch (e) {
      debugPrint('FileUploadService: Failed to fetch remote config: $e');
      return (_cachedApiKey, _cachedApiSecret, _cachedRemoteCloudName);
    }
  }

  Future<PickedFileData?> _convertPlatformFile(PlatformFile picked) async {
    File? file;
    final Uint8List? bytes = picked.bytes;
    final int size;

    if (kIsWeb) {
      if (bytes == null) {
        throw FileUploadException('Could not read "${picked.name}".');
      }
      size = bytes.length;
    } else {
      final path = picked.path;
      if (path != null && path.isNotEmpty) {
        file = File(path);
        size = await file.length();
      } else if (bytes != null) {
        size = bytes.length;
      } else {
        return null;
      }
    }

    if (size > kHardLimitBytes) {
      throw FileUploadException(
        '"${picked.name}" is too large (${(size / 1024 / 1024).toStringAsFixed(1)} MB). '
        'Maximum allowed is 15 MB.',
      );
    }
    if (size > kMaxUploadBytes) {
      throw FileUploadException(
        '"${picked.name}" exceeds recommended size of 9 MB '
        '(${(size / 1024 / 1024).toStringAsFixed(1)} MB). '
        'Please use a smaller file.',
      );
    }

    return PickedFileData(
      file: file,
      bytes: bytes,
      fileName: picked.name,
      sizeBytes: size,
    );
  }

  /// Let the user pick a file across native and Web platforms.
  /// Returns null if cancelled, or throws [FileUploadException] if oversized.
  Future<PickedFileData?> pickFileData() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      allowMultiple: false,
      withData: kIsWeb,
      withReadStream: false,
    );
    if (result == null || result.files.isEmpty) return null;
    return _convertPlatformFile(result.files.first);
  }

  /// Let the user pick one or more files across native and Web platforms.
  /// Valid files are returned in [MultiPickResult.files]; unreadable or
  /// oversized files are recorded in [MultiPickResult.errors].
  Future<MultiPickResult> pickMultipleFilesData() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      allowMultiple: true,
      withData: kIsWeb,
      withReadStream: false,
    );
    if (result == null || result.files.isEmpty) {
      return const MultiPickResult();
    }

    final files = <PickedFileData>[];
    final errors = <String>[];
    for (final picked in result.files) {
      try {
        final converted = await _convertPlatformFile(picked);
        if (converted != null) {
          files.add(converted);
        }
      } on FileUploadException catch (e) {
        errors.add(e.message);
      }
    }

    if (files.isEmpty && errors.isNotEmpty) {
      throw FileUploadException(errors.first);
    }
    return MultiPickResult(files: files, errors: errors);
  }

  /// Let the user pick a file. Returns null if cancelled or file too large.
  /// Returns a tuple of (File, original filename).
  Future<(File, String)?> pickFile() async {
    final data = await pickFileData();
    if (data == null || data.file == null) return null;
    return (data.file!, data.fileName);
  }

  /// Upload a file to Cloudinary and return the permanent download URL.
  ///
  /// Provide either [file] (native) or [bytes] (Web / in-memory).
  /// [originalFilename] — original name of the file.
  /// [universityId] — the university folder name for path scoping.
  /// [onProgress] — optional progress callback (0.0 to 1.0).
  Future<String> uploadFile({
    File? file,
    Uint8List? bytes,
    required String originalFilename,
    required String universityId,
    void Function(double progress)? onProgress,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw FileUploadException('Not signed in.');

    final configResults = await Future.wait([
      _getStorageConfig(),
      _getCloudinarySecrets(),
    ]);
    final (firestoreCloudName, publicBaseUrl) =
        configResults[0] as (String?, String?);
    final (apiKey, apiSecret, remoteCloudName) =
        configResults[1] as (String?, String?, String?);

    final cloudName = (firestoreCloudName != null && firestoreCloudName.isNotEmpty)
        ? firestoreCloudName
        : remoteCloudName;

    final effectivePublicBaseUrl = (publicBaseUrl != null && publicBaseUrl.isNotEmpty)
        ? publicBaseUrl
        : (cloudName != null && cloudName.isNotEmpty ? 'https://res.cloudinary.com/$cloudName' : null);

    if (cloudName == null || cloudName.isEmpty || effectivePublicBaseUrl == null || effectivePublicBaseUrl.isEmpty) {
      throw FileUploadException(
        'Storage is not configured yet. Contact the admin.',
      );
    }
    if (apiKey == null || apiKey.isEmpty || apiSecret == null || apiSecret.isEmpty) {
      throw FileUploadException('Upload service credentials are missing.');
    }

    // Build a unique path inside Cloudinary.
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final safeName = originalFilename.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final publicId = 'uploads/$universityId/${user.uid}/${timestamp}_$safeName';
    final unixTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    final signedParams = <String, String>{
      'public_id': publicId,
      'timestamp': unixTs.toString(),
    };
    final sortedKeys = signedParams.keys.toList()..sort();
    final signaturePayload = [
      for (final key in sortedKeys) '$key=${signedParams[key]}',
    ].join('&') + apiSecret;
    final signature = sha1.convert(utf8.encode(signaturePayload)).toString();

    onProgress?.call(0.02);

    // Determine Cloudinary resource type (image vs raw) based on file extension
    final ext = originalFilename.split('.').last.toLowerCase();
    final isImage = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'heif'].contains(ext);
    final resourceType = isImage ? 'image' : 'raw';

    final MultipartFile multipartFile;
    if (bytes != null) {
      multipartFile = MultipartFile.fromBytes(
        bytes,
        filename: originalFilename,
      );
    } else if (!kIsWeb && file != null) {
      multipartFile = await MultipartFile.fromFile(
        file.path,
        filename: originalFilename,
      );
    } else {
      throw FileUploadException('No file selected for upload.');
    }

    final url = 'https://api.cloudinary.com/v1_1/$cloudName/$resourceType/upload';
    final formData = FormData.fromMap({
      'api_key': apiKey,
      'timestamp': unixTs.toString(),
      'signature': signature,
      'public_id': publicId,
      'file': multipartFile,
    });

    try {
      final response = await _dio.post<dynamic>(
        url,
        data: formData,
        onSendProgress: (sent, total) {
          if (total > 0) {
            onProgress?.call((sent / total).clamp(0.02, 0.99));
          }
        },
      );

      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) {
        debugPrint(
          'FileUploadService: Cloudinary upload failed ($status): ${response.data}',
        );
        throw FileUploadException('Failed to upload file. Please try again.');
      }

      onProgress?.call(1.0);

      final rawBody = response.data;
      final Map<String, dynamic>? responseData = rawBody is Map<String, dynamic>
          ? rawBody
          : (rawBody is Map
              ? Map<String, dynamic>.from(rawBody)
              : (rawBody is String
                  ? jsonDecode(rawBody) as Map<String, dynamic>?
                  : null));
      final secureUrl = responseData?['secure_url'] as String?;
      if (secureUrl != null && secureUrl.isNotEmpty) {
        return secureUrl;
      }
    } on DioException catch (e) {
      debugPrint(
        'FileUploadService: Dio upload failed (${e.type}): ${e.response?.statusCode} ${e.message}',
      );
      if (e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        throw FileUploadException('Upload timed out. Check your connection.');
      }
      throw FileUploadException('Failed to upload file. Please try again.');
    } catch (e) {
      if (e is FileUploadException) rethrow;
      debugPrint('FileUploadService: Failed to parse response: $e');
    }

    return '${effectivePublicBaseUrl.replaceFirst(RegExp(r'/+$'), '')}/$publicId';
  }

  /// Upload a user profile avatar image to Cloudinary and return the download URL.
  Future<String> uploadProfilePhoto({
    required File file,
    String? universityId,
    void Function(double progress)? onProgress,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw FileUploadException('Not signed in.');

    final ext = file.path.split('.').last.toLowerCase();
    final filename = 'avatar_${DateTime.now().millisecondsSinceEpoch}.$ext';
    final targetUni = (universityId != null && universityId.isNotEmpty)
        ? universityId
        : 'profiles';

    return uploadFile(
      file: file,
      originalFilename: filename,
      universityId: targetUni,
      onProgress: onProgress,
    );
  }

  /// Invalidate cached config values.
  void clearCache() {
    _cachedCloudName = null;
    _cachedPublicBaseUrl = null;
    _cachedRemoteCloudName = null;
    _cachedApiKey = null;
    _cachedApiSecret = null;
  }
}

class FileUploadException implements Exception {
  final String message;
  FileUploadException(this.message);
  @override
  String toString() => message;
}
