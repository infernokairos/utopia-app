import 'package:cloud_firestore/cloud_firestore.dart';

class SavedFileItem {
  final String id;
  final String name;
  final String kind; // 'file' or 'note'
  final String? fileUrl;
  final String? fileExtension;
  final int? sizeBytes;
  final String textContent;
  final String sourceDevice;
  final DateTime createdAt;

  const SavedFileItem({
    required this.id,
    required this.name,
    this.kind = 'file',
    this.fileUrl,
    this.fileExtension,
    this.sizeBytes,
    this.textContent = '',
    this.sourceDevice = '',
    required this.createdAt,
  });

  bool get isNote => kind == 'note';
  bool get hasFile => !isNote && fileUrl != null && fileUrl!.trim().isNotEmpty;

  String get resolvedExtension {
    if (isNote) return 'NOTE';
    if (fileExtension != null && fileExtension!.trim().isNotEmpty) {
      return fileExtension!.trim().toUpperCase();
    }
    if (name.contains('.')) {
      return name.split('.').last.trim().toUpperCase();
    }
    return 'FILE';
  }

  bool get isImage {
    final ext = resolvedExtension.toLowerCase();
    return const ['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'bmp']
        .contains(ext);
  }

  bool get isPdf => resolvedExtension.toLowerCase() == 'pdf';

  String get formattedSize {
    final bytes = sizeBytes;
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  factory SavedFileItem.fromMap(Map<String, dynamic> map, {required String id}) {
    final ts = map['createdAt'];
    final dt = ts is Timestamp
        ? ts.toDate()
        : (ts is int
            ? DateTime.fromMillisecondsSinceEpoch(ts)
            : DateTime.now());
    return SavedFileItem(
      id: id,
      name: (map['name'] ?? 'Untitled').toString(),
      kind: (map['kind'] ?? 'file').toString(),
      fileUrl: map['fileUrl'] as String?,
      fileExtension: map['fileExtension'] as String?,
      sizeBytes: (map['sizeBytes'] as num?)?.toInt(),
      textContent: (map['textContent'] ?? '').toString(),
      sourceDevice: (map['sourceDevice'] ?? '').toString(),
      createdAt: dt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'name': name,
      'kind': kind,
      'fileUrl': fileUrl,
      'fileExtension': fileExtension,
      'sizeBytes': sizeBytes,
      'textContent': textContent,
      'sourceDevice': sourceDevice,
      'createdAt': Timestamp.fromDate(createdAt),
    };
  }
}
