import 'package:cloud_firestore/cloud_firestore.dart';

class SavedFileItem {
  final String id;
  final String name;
  final String kind; // 'file', 'note', or 'folder'
  final String? parentId; // null = root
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
    this.parentId,
    this.fileUrl,
    this.fileExtension,
    this.sizeBytes,
    this.textContent = '',
    this.sourceDevice = '',
    required this.createdAt,
  });

  bool get isFolder => kind == 'folder';
  bool get isNote => kind == 'note';
  bool get hasFile =>
      !isNote && !isFolder && fileUrl != null && fileUrl!.trim().isNotEmpty;

  String get resolvedExtension {
    if (isFolder) return 'FOLDER';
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

  SavedFileItem copyWith({
    String? id,
    String? name,
    String? kind,
    String? parentId,
    bool clearParentId = false,
    String? fileUrl,
    String? fileExtension,
    int? sizeBytes,
    String? textContent,
    String? sourceDevice,
    DateTime? createdAt,
  }) {
    return SavedFileItem(
      id: id ?? this.id,
      name: name ?? this.name,
      kind: kind ?? this.kind,
      parentId: clearParentId ? null : (parentId ?? this.parentId),
      fileUrl: fileUrl ?? this.fileUrl,
      fileExtension: fileExtension ?? this.fileExtension,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      textContent: textContent ?? this.textContent,
      sourceDevice: sourceDevice ?? this.sourceDevice,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  factory SavedFileItem.fromMap(Map<String, dynamic> map, {required String id}) {
    final ts = map['createdAt'];
    final dt = ts is Timestamp
        ? ts.toDate()
        : (ts is int
            ? DateTime.fromMillisecondsSinceEpoch(ts)
            : (ts is String
                ? (DateTime.tryParse(ts) ?? DateTime.now())
                : DateTime.now()));
    final rawParent = map['parentId']?.toString().trim();
    return SavedFileItem(
      id: id,
      name: (map['name'] ?? 'Untitled').toString(),
      kind: (map['kind'] ?? 'file').toString(),
      parentId: (rawParent == null || rawParent.isEmpty) ? null : rawParent,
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
      if (parentId != null && parentId!.trim().isNotEmpty) 'parentId': parentId,
      'fileUrl': fileUrl,
      'fileExtension': fileExtension,
      'sizeBytes': sizeBytes,
      'textContent': textContent,
      'sourceDevice': sourceDevice,
      'createdAt': Timestamp.fromDate(createdAt),
    };
  }
}
