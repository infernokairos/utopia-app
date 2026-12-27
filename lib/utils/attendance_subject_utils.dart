/// Normalizes a portal subject name for duplicate detection and grouping.
String normalizeAttendanceSubjectKey(String rawName) {
  final collapsed = rawName.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  return collapsed.isEmpty ? '__empty_subject__' : collapsed;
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
