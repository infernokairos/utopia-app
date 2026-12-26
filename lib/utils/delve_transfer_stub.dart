import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Saves and shares [content] on mobile/desktop, with clipboard fallback.
/// Returns true if a file was created/shared, false if copied to clipboard only.
Future<bool> downloadTextFile({
  required String filename,
  required String content,
  String mimeType = 'application/json',
}) async {
  await Clipboard.setData(ClipboardData(text: content));
  try {
    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, filename));
    await file.writeAsString(content, encoding: utf8);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: mimeType)],
        subject: filename,
      ),
    );
    return true;
  } catch (_) {
    return false;
  }
}

/// Picks a JSON/TXT/CSV file on mobile/desktop and returns its UTF-8 contents.
Future<String?> pickTextFile({String accept = '.json,.txt,.csv'}) async {
  try {
    final extensions = accept
        .split(',')
        .map((e) => e.trim().replaceFirst('.', ''))
        .where((e) => e.isNotEmpty)
        .toList();
    final result = await FilePicker.platform.pickFiles(
      type: extensions.isNotEmpty ? FileType.custom : FileType.any,
      allowedExtensions: extensions.isNotEmpty ? extensions : null,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final picked = result.files.first;
    if (picked.bytes != null) {
      return utf8.decode(picked.bytes!, allowMalformed: true);
    }
    if (picked.path != null) {
      return await File(picked.path!).readAsString();
    }
    return null;
  } catch (_) {
    return null;
  }
}
