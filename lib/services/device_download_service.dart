import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'device_download_web_stub.dart'
    if (dart.library.js_interop) 'device_download_web.dart';

class DeviceDownloadResult {
  final String fileName;
  final String displayPath;
  final String? filePath;
  final bool isWebDownload;

  const DeviceDownloadResult({
    required this.fileName,
    required this.displayPath,
    this.filePath,
    this.isWebDownload = false,
  });
}

/// Downloads files directly to `/Downloads/Utopia` on Android & Desktop,
/// or triggers a native browser file download on Web.
class DeviceDownloadService {
  DeviceDownloadService._();
  static final DeviceDownloadService instance = DeviceDownloadService._();

  static const MethodChannel _channel = MethodChannel('utopia_app/downloads');
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 120),
    ),
  );

  static String sanitizeFileName(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    return cleaned.isEmpty ? 'utopia_file' : cleaned;
  }

  static String inferMimeType(String fileName) {
    final ext = p.extension(fileName).replaceFirst('.', '').toLowerCase();
    return switch (ext) {
      'pdf' => 'application/pdf',
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'txt' || 'md' || 'csv' => 'text/plain',
      'json' => 'application/json',
      'doc' => 'application/msword',
      'docx' =>
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'ppt' => 'application/vnd.ms-powerpoint',
      'pptx' =>
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      'xls' => 'application/vnd.ms-excel',
      'xlsx' =>
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'zip' => 'application/zip',
      'mp3' => 'audio/mpeg',
      'mp4' => 'video/mp4',
      _ => 'application/octet-stream',
    };
  }

  Future<DeviceDownloadResult> downloadToUtopiaDownloads({
    required String url,
    required String fileName,
    String? localCachedPath,
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final safeName = sanitizeFileName(fileName);
    final mimeType = inferMimeType(safeName);

    if (kIsWeb) {
      onProgress?.call(0.05);
      try {
        final response = await _dio.get<List<int>>(
          url,
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.bytes,
            followRedirects: true,
            validateStatus: (s) => s != null && s < 400,
          ),
          onReceiveProgress: (received, total) {
            if (total > 0) {
              onProgress?.call((received / total).clamp(0.05, 0.99));
            }
          },
        );
        final bytes = Uint8List.fromList(response.data ?? const <int>[]);
        if (bytes.isEmpty) {
          throw Exception('Downloaded file was empty.');
        }
        await triggerWebBrowserDownload(bytes, safeName, mimeType);
        onProgress?.call(1.0);
        return DeviceDownloadResult(
          fileName: safeName,
          displayPath: 'Downloads/$safeName',
          isWebDownload: true,
        );
      } catch (e) {
        if (cancelToken?.isCancelled == true) rethrow;
        // Fallback if CORS prevents XHR byte fetch
        final uri = Uri.tryParse(url);
        if (uri != null) {
          final launched = await launchUrl(
            uri,
            mode: LaunchMode.externalApplication,
          );
          if (launched) {
            onProgress?.call(1.0);
            return DeviceDownloadResult(
              fileName: safeName,
              displayPath: 'Browser downloads',
              isWebDownload: true,
            );
          }
        }
        rethrow;
      }
    }

    if (Platform.isAndroid) {
      File? tempFile;
      String sourcePath;
      bool createdTemp = false;

      if (localCachedPath != null &&
          localCachedPath.isNotEmpty &&
          await File(localCachedPath).exists()) {
        sourcePath = localCachedPath;
        onProgress?.call(0.8);
      } else {
        final tempDir = await getTemporaryDirectory();
        tempFile = File(
          p.join(
            tempDir.path,
            'utopia_dl_${DateTime.now().millisecondsSinceEpoch}_$safeName',
          ),
        );
        createdTemp = true;
        onProgress?.call(0.05);
        await _dio.download(
          url,
          tempFile.path,
          cancelToken: cancelToken,
          deleteOnError: true,
          onReceiveProgress: (received, total) {
            if (total > 0) {
              onProgress?.call((received / total).clamp(0.05, 0.9));
            }
          },
          options: Options(
            followRedirects: true,
            validateStatus: (s) => s != null && s < 400,
          ),
        );
        sourcePath = tempFile.path;
      }

      try {
        final result = await _channel.invokeMapMethod<String, dynamic>(
          'saveToDownloads',
          <String, dynamic>{
            'sourcePath': sourcePath,
            'fileName': safeName,
            'mimeType': mimeType,
            'subFolder': 'Utopia',
          },
        );
        onProgress?.call(1.0);
        final actualName = (result?['fileName'] as String?) ?? safeName;
        final displayPath =
            (result?['displayPath'] as String?) ?? 'Downloads/Utopia/$actualName';
        final savedPath = (result?['filePath'] as String?)?.trim();
        return DeviceDownloadResult(
          fileName: actualName,
          displayPath: displayPath,
          filePath: (savedPath != null && savedPath.isNotEmpty)
              ? savedPath
              : null,
        );
      } finally {
        if (createdTemp && tempFile != null) {
          try {
            if (await tempFile.exists()) await tempFile.delete();
          } catch (_) {}
        }
      }
    }

    // Desktop (Windows / macOS / Linux) and iOS fallback
    final baseDir = await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
    final utopiaDir = Directory(p.join(baseDir.path, 'Utopia'));
    if (!await utopiaDir.exists()) {
      await utopiaDir.create(recursive: true);
    }

    final targetFile = await _uniqueTargetFile(utopiaDir.path, safeName);
    if (localCachedPath != null &&
        localCachedPath.isNotEmpty &&
        await File(localCachedPath).exists()) {
      await File(localCachedPath).copy(targetFile.path);
      onProgress?.call(1.0);
    } else {
      onProgress?.call(0.05);
      await _dio.download(
        url,
        targetFile.path,
        cancelToken: cancelToken,
        deleteOnError: true,
        onReceiveProgress: (received, total) {
          if (total > 0) {
            onProgress?.call((received / total).clamp(0.05, 1.0));
          }
        },
        options: Options(
          followRedirects: true,
          validateStatus: (s) => s != null && s < 400,
        ),
      );
      onProgress?.call(1.0);
    }

    final finalName = p.basename(targetFile.path);
    return DeviceDownloadResult(
      fileName: finalName,
      displayPath: 'Downloads/Utopia/$finalName',
      filePath: targetFile.path,
    );
  }

  Future<File> _uniqueTargetFile(String dirPath, String fileName) async {
    final ext = p.extension(fileName);
    final stem = ext.isEmpty
        ? fileName
        : fileName.substring(0, fileName.length - ext.length);
    var candidate = File(p.join(dirPath, fileName));
    var counter = 1;
    while (await candidate.exists()) {
      candidate = File(p.join(dirPath, '$stem ($counter)$ext'));
      counter++;
    }
    return candidate;
  }
}
