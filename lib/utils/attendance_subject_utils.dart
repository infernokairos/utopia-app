/// Normalizes a portal subject name for duplicate detection and grouping.
String normalizeAttendanceSubjectKey(String rawName) {
  final collapsed = rawName.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  return collapsed.isEmpty ? '__empty_subject__' : collapsed;
}

/// Parsed representation of a raw portal subject string separating any leading
/// or trailing course code from the human-readable subject title.
class ParsedAttendanceSubjectName {
  const ParsedAttendanceSubjectName({
    required this.raw,
    required this.displayName,
    this.courseCode,
  });

  final String raw;
  final String displayName;
  final String? courseCode;
}

const Set<String> _titleCaseLowerWords = {
  'and',
  'of',
  'for',
  'the',
  'in',
  'on',
  'to',
  'with',
  'using',
  'a',
  'an',
  'at',
  'by',
  'from',
};

const Set<String> _titleCaseKeepUpperWords = {
  'I',
  'II',
  'III',
  'IV',
  'V',
  'VI',
  'AI',
  'ML',
  'DL',
  'DS',
  'OS',
  'DBMS',
  'IOT',
  'CAD',
  'CAM',
  'CAE',
  'CNC',
  'VLSI',
  'DSP',
  'SQL',
  'OOP',
  'OOPS',
  'UI',
  'UX',
  'IT',
  'CS',
  'ECE',
  'EEE',
  'ME',
  'CE',
  'C',
  'C++',
  'HTML',
  'CSS',
  'JS',
  'API',
  'HTTP',
  'TCP',
  'IP',
  'PC',
  'AC',
  'DC',
};

String _toReadableSubjectTitle(String title) {
  final trimmed = title.trim();
  if (trimmed.isEmpty) return trimmed;
  final isAllCaps = trimmed.contains(' ') &&
      trimmed.length > 7 &&
      trimmed == trimmed.toUpperCase() &&
      trimmed != trimmed.toLowerCase();
  if (!isAllCaps) return trimmed;

  final words = trimmed.split(RegExp(r'\s+'));
  final formatted = <String>[];
  for (var i = 0; i < words.length; i++) {
    final word = words[i];
    if (word.isEmpty) continue;
    final upper = word.toUpperCase();
    if (_titleCaseKeepUpperWords.contains(upper)) {
      formatted.add(upper);
      continue;
    }
    final lower = word.toLowerCase();
    if (i > 0 && _titleCaseLowerWords.contains(lower)) {
      formatted.add(lower);
      continue;
    }
    formatted.add('${upper[0]}${lower.substring(1)}');
  }
  return formatted.join(' ');
}

/// Splits portal course codes (e.g. `2501ME14-Computer Aided...` or
/// `CS101 - Discrete Math`) from the readable subject title.
ParsedAttendanceSubjectName parseAttendanceSubjectName(String rawName) {
  final collapsed = rawName.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (collapsed.isEmpty) {
    return ParsedAttendanceSubjectName(raw: rawName, displayName: 'Subject');
  }

  String? courseCode;
  var title = collapsed;

  final sepMatch =
      RegExp(r'^([A-Za-z0-9._/]{3,16})\s*[-–:]\s*(.+)$').firstMatch(collapsed);
  if (sepMatch != null) {
    final candidateCode = sepMatch.group(1)!;
    final remainder = sepMatch.group(2)!.trim();
    if (RegExp(r'\d').hasMatch(candidateCode) && remainder.isNotEmpty) {
      courseCode = candidateCode;
      title = remainder;
    }
  } else {
    final spaceMatch =
        RegExp(r'^(\d+[A-Za-z0-9._/-]{3,15})\s+(.+)$').firstMatch(collapsed);
    if (spaceMatch != null) {
      final candidateCode = spaceMatch.group(1)!;
      final remainder = spaceMatch.group(2)!.trim();
      final digitCount = RegExp(r'\d').allMatches(candidateCode).length;
      if (digitCount >= 2 &&
          RegExp(r'[A-Za-z]').hasMatch(candidateCode) &&
          remainder.isNotEmpty) {
        courseCode = candidateCode;
        title = remainder;
      }
    }
  }

  // Strip trailing parenthetical course code like "Data Structures (2501CS01)".
  final trailingCodeMatch =
      RegExp(r'^(.*?)\s*\(([A-Za-z0-9._/-]{5,16})\)\s*$').firstMatch(title);
  if (trailingCodeMatch != null) {
    final inner = trailingCodeMatch.group(2)!;
    final baseTitle = trailingCodeMatch.group(1)!.trim();
    if (RegExp(r'\d').allMatches(inner).length >= 2 && baseTitle.isNotEmpty) {
      courseCode ??= inner;
      title = baseTitle;
    }
  }

  return ParsedAttendanceSubjectName(
    raw: rawName,
    displayName: _toReadableSubjectTitle(title),
    courseCode: courseCode,
  );
}

/// Represents either a normal unique subject or a group of duplicate portal
/// subject rows sharing the same name (marked as error data).
class GroupedAttendanceSubject {
  const GroupedAttendanceSubject({
    required this.key,
    required this.name,
    required this.totalClasses,
    required this.attendedClasses,
    required this.percentage,
    required this.entries,
    required this.isErrorData,
  });

  final String key;
  final String name;
  final int totalClasses;
  final int attendedClasses;
  final double percentage;
  final List<Map<String, dynamic>> entries;
  final bool isErrorData;

  /// True when no classes have been held yet and recorded attendance is zero.
  bool get hasNoClassesHeld =>
      totalClasses <= 0 && attendedClasses <= 0 && percentage <= 0;

  int get duplicateCount => entries.length;

  /// True when every duplicate row in [entries] carries identical counts/percentage.
  bool get hasUniformValues {
    if (entries.length <= 1) return true;
    final firstHeld = totalClasses;
    final firstAttended = attendedClasses;
    final firstPct = percentage;
    for (var i = 1; i < entries.length; i++) {
      final entry = entries[i];
      final held = (entry['totalClasses'] as num?)?.toInt() ??
          (entry['held'] as num?)?.toInt() ??
          0;
      final attended = (entry['attendedClasses'] as num?)?.toInt() ??
          (entry['attended'] as num?)?.toInt() ??
          0;
      final pct = (entry['percentage'] as num?)?.toDouble() ??
          (held > 0 ? (attended / held) * 100.0 : 0.0);
      if (held != firstHeld ||
          attended != firstAttended ||
          (pct - firstPct).abs() > 0.05) {
        return false;
      }
    }
    return true;
  }

  Map<String, dynamic> toMap() => {
        'subject': name,
        'totalClasses': totalClasses,
        'attendedClasses': attendedClasses,
        'percentage': percentage,
        'isErrorData': isErrorData,
        'duplicateCount': duplicateCount,
      };
}

/// Groups raw portal subject rows by normalized subject name while preserving
/// first-seen order. Any subject name appearing more than once is grouped into
/// a single entry with [GroupedAttendanceSubject.isErrorData] set to true.
List<GroupedAttendanceSubject> groupAttendanceSubjects(
  List<dynamic> rawSubjects,
) {
  final grouped = <String, List<Map<String, dynamic>>>{};

  for (final raw in rawSubjects) {
    if (raw is! Map) continue;
    final map = Map<String, dynamic>.from(raw);
    final rawName = (map['subject'] ?? map['name'] ?? '').toString().trim();
    final key = normalizeAttendanceSubjectKey(rawName);
    grouped.putIfAbsent(key, () => <Map<String, dynamic>>[]).add(map);
  }

  final result = <GroupedAttendanceSubject>[];
  for (final entry in grouped.entries) {
    final rows = entry.value;
    final first = rows.first;
    final rawName = (first['subject'] ?? first['name'] ?? '').toString().trim();
    final displayName = rawName.isEmpty ? 'Subject' : rawName;
    final held = (first['totalClasses'] as num?)?.toInt() ??
        (first['held'] as num?)?.toInt() ??
        0;
    final attended = (first['attendedClasses'] as num?)?.toInt() ??
        (first['attended'] as num?)?.toInt() ??
        0;
    final pct = (first['percentage'] as num?)?.toDouble() ??
        (held > 0 ? (attended / held) * 100.0 : 0.0);

    result.add(
      GroupedAttendanceSubject(
        key: entry.key,
        name: displayName,
        totalClasses: held,
        attendedClasses: attended,
        percentage: pct,
        entries: List<Map<String, dynamic>>.unmodifiable(rows),
        isErrorData: rows.length > 1,
      ),
    );
  }

  return result;
}
