import 'package:flutter/material.dart';

/// Curated vivid jewel-tone subject palette (high contrast in both dark & light modes).
const List<int> kTimetableSubjectPalette = [
  0xFF3B82F6, // Electric Blue
  0xFF10B981, // Vivid Emerald
  0xFFF43F5E, // Coral Rose
  0xFF8B5CF6, // Royal Violet
  0xFFF59E0B, // Warm Amber
  0xFF06B6D4, // Bright Cyan
  0xFFF97316, // Sunset Orange
  0xFFEC4899, // Hot Pink
  0xFF6366F1, // Deep Indigo
  0xFF14B8A6, // Ocean Teal
  0xFF84CC16, // Fresh Lime
  0xFFA855F7, // Neon Purple
];

/// Parses strings like "09:30 AM", "9.30p", "09:30:00", or "14:20" into minutes from midnight.
int? parseTimetableMinutes(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final match = RegExp(
    r'^(\d{1,2})[:.](\d{2})(?::\d{2})?\s*(A\.?M\.?|P\.?M\.?|A|P)?$',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (match == null) return null;
  var hour = int.tryParse(match.group(1) ?? '');
  final minute = int.tryParse(match.group(2) ?? '');
  if (hour == null || minute == null || minute < 0 || minute >= 60) {
    return null;
  }
  final suffixRaw = (match.group(3) ?? '').replaceAll('.', '').toUpperCase();
  if (suffixRaw == 'PM' || suffixRaw == 'P') {
    if (hour < 12) hour += 12;
  } else if (suffixRaw == 'AM' || suffixRaw == 'A') {
    if (hour == 12) hour = 0;
  }
  if (hour < 0 || hour > 23) return null;
  return hour * 60 + minute;
}

bool _hasExplicitMeridiem(String raw) {
  return RegExp(
    r'(A\.?M\.?|P\.?M\.?|A|P)\s*$',
    caseSensitive: false,
  ).hasMatch(raw.trim());
}

/// Resolves [periods] sequentially into chronological (startMin, endMin) pairs.
/// Handles college portal strings that omit AM/PM (e.g. "01:00" after "12:00" -> 1:00 PM).
List<(int, int)> resolveSchedulePeriods(List<TimetablePeriod> periods) {
  final resolved = <(int, int)>[];
  var cursor = 9 * 60 + 30;

  for (int i = 0; i < periods.length; i++) {
    final p = periods[i];
    var start = parseTimetableMinutes(p.start);
    if (start != null) {
      if (!_hasExplicitMeridiem(p.start) && start <= 11 * 60 + 59) {
        final hour = start ~/ 60;
        final shifted = start + 12 * 60;
        // Daytime schedule heuristic: 1:00..7:59 without AM/PM or earlier than previous period -> PM
        if ((hour >= 1 && hour <= 7) ||
            (resolved.isNotEmpty && start < cursor && shifted >= cursor)) {
          start = shifted;
        }
      }
    } else {
      start = cursor;
    }

    var end = parseTimetableMinutes(p.end);
    if (end != null) {
      if (!_hasExplicitMeridiem(p.end) && end <= 11 * 60 + 59) {
        final hour = end ~/ 60;
        final shifted = end + 12 * 60;
        if ((hour >= 1 && hour <= 7) || (end <= start && shifted > start)) {
          end = shifted;
        }
      }
      if (end <= start) {
        end = start + 50;
      }
    } else {
      end = start + 50;
    }

    resolved.add((start, end.clamp(start + 15, 23 * 60 + 59)));
    cursor = resolved.last.$2;
  }
  return resolved;
}

/// Formats minutes from midnight as a compact clock string (e.g. "9:30 AM" or "2:15 PM").
String formatMinutesAsClock(int totalMinutes, {bool compact = false}) {
  final clamped = totalMinutes.clamp(0, 23 * 60 + 59);
  final h24 = clamped ~/ 60;
  final m = clamped % 60;
  final isPm = h24 >= 12;
  final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
  final mStr = m.toString().padLeft(2, '0');
  if (compact) {
    final suffix = isPm ? 'p' : 'a';
    return m == 0 ? '$h12$suffix' : '$h12:$mStr$suffix';
  }
  return '$h12:$mStr ${isPm ? 'PM' : 'AM'}';
}

/// Formats minutes from midnight with explicit minutes (e.g. "10:20a", "12:00p").
String formatMinutesPreciseCompact(int totalMinutes) {
  final clamped = totalMinutes.clamp(0, 23 * 60 + 59);
  final h24 = clamped ~/ 60;
  final m = clamped % 60;
  final isPm = h24 >= 12;
  final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
  final mStr = m.toString().padLeft(2, '0');
  return '$h12:$mStr${isPm ? 'p' : 'a'}';
}

/// Formats a duration in minutes cleanly (e.g. "50m", "1h 40m", "2h").
String formatDurationCompact(int minutes) {
  if (minutes <= 0) return '';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '${m}m';
  if (m == 0) return '${h}h';
  return '${h}h ${m}m';
}

/// Returns a deterministic, tasteful color for [subjectName] or [overrideColorValue].
Color resolveTimetableSubjectColor(
  String subjectName, {
  int? overrideColorValue,
}) {
  if (overrideColorValue != null && overrideColorValue != 0) {
    return Color(overrideColorValue);
  }
  final normalized = subjectName.trim().toLowerCase();
  if (normalized.isEmpty) {
    return const Color(0xFF5B7FFF);
  }
  var hash = 0;
  for (final code in normalized.codeUnits) {
    hash = ((hash * 31) + code) & 0x7FFFFFFF;
  }
  return Color(kTimetableSubjectPalette[hash % kTimetableSubjectPalette.length]);
}

/// Curated tree-shake-safe subject icon registry shared across Timetable & Attendance.
const Map<String, IconData> kTimetableSubjectIcons = {
  'code': Icons.code_rounded,
  'terminal': Icons.terminal_rounded,
  'cpu': Icons.memory_rounded,
  'bolt': Icons.electrical_services_rounded,
  'math': Icons.calculate_rounded,
  'science': Icons.science_rounded,
  'ai': Icons.auto_awesome_rounded,
  'brain': Icons.psychology_rounded,
  'db': Icons.storage_rounded,
  'cloud': Icons.cloud_outlined,
  'network': Icons.hub_rounded,
  'shield': Icons.shield_outlined,
  'chart': Icons.analytics_outlined,
  'eco': Icons.eco_rounded,
  'arch': Icons.architecture_rounded,
  'book': Icons.menu_book_rounded,
  'lang': Icons.translate_rounded,
  'globe': Icons.public_rounded,
  'rocket': Icons.rocket_launch_outlined,
  'design': Icons.brush_rounded,
  'idea': Icons.lightbulb_outline_rounded,
  'build': Icons.precision_manufacturing_outlined,
  'law': Icons.balance_rounded,
  'music': Icons.music_note_rounded,
};

/// Normalizes any Google Material Symbol name (e.g. "biotech", "code_rounded",
/// or "material-symbols:code-rounded") into a valid Iconify/Google Symbols ID.
String? normalizeGoogleIconId(String? raw) {
  final cleaned = (raw ?? '')
      .trim()
      .toLowerCase()
      .replaceAll('_', '-')
      .replaceAll(' ', '-');
  if (cleaned.isEmpty) return null;
  if (cleaned.contains(':')) return cleaned;
  final hasStyleSuffix = cleaned.endsWith('-rounded') ||
      cleaned.endsWith('-outlined') ||
      cleaned.endsWith('-outline') ||
      cleaned.endsWith('-sharp');
  final symbolName = hasStyleSuffix ? cleaned : '$cleaned-rounded';
  return 'material-symbols:$symbolName';
}

IconData? resolveTimetableSubjectIcon(String? iconKey) {
  if (iconKey == null || iconKey.trim().isEmpty) return null;
  return kTimetableSubjectIcons[iconKey.trim()];
}

String _normalizeSubjectToken(String raw) =>
    raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Returns true when two period slots represent the same logical class for merging.
bool areTimetableSubjectsEquivalent(
  String a,
  String b, {
  TimetableSubjectMeta? metaA,
  TimetableSubjectMeta? metaB,
}) {
  final na = _normalizeSubjectToken(a);
  final nb = _normalizeSubjectToken(b);
  if (na.isEmpty || nb.isEmpty) return false;
  if (na == nb) return true;
  final nickA = _normalizeSubjectToken(metaA?.nickname ?? '');
  final nickB = _normalizeSubjectToken(metaB?.nickname ?? '');
  if (nickA.isNotEmpty && nickA == nickB) return true;
  final attA = _normalizeSubjectToken(metaA?.attendanceTitle ?? '');
  final attB = _normalizeSubjectToken(metaB?.attendanceTitle ?? '');
  if (attA.isNotEmpty && attA == attB) return true;
  return false;
}

/// Optional per-subject display nickname, color, icon, and attendance link metadata.
class TimetableSubjectMeta {
  final String nickname;
  final int? colorValue;
  final String? iconKey;
  final String? googleIconId;
  final String? attendanceTitle;

  const TimetableSubjectMeta({
    this.nickname = '',
    this.colorValue,
    this.iconKey,
    this.googleIconId,
    this.attendanceTitle,
  });

  bool get hasNickname => nickname.trim().isNotEmpty;

  String? get resolvedGoogleIconId => normalizeGoogleIconId(googleIconId);

  bool get hasAnyIcon =>
      (resolvedGoogleIconId != null && resolvedGoogleIconId!.isNotEmpty) ||
      resolveTimetableSubjectIcon(iconKey) != null;

  String displayName(String canonicalName) {
    final nick = nickname.trim();
    return nick.isNotEmpty ? nick : canonicalName;
  }

  TimetableSubjectMeta copyWith({
    String? nickname,
    int? colorValue,
    bool clearColor = false,
    String? iconKey,
    bool clearIcon = false,
    String? googleIconId,
    bool clearGoogleIcon = false,
    String? attendanceTitle,
    bool clearAttendanceTitle = false,
  }) {
    return TimetableSubjectMeta(
      nickname: nickname ?? this.nickname,
      colorValue: clearColor ? null : (colorValue ?? this.colorValue),
      iconKey: clearIcon ? null : (iconKey ?? this.iconKey),
      googleIconId:
          clearGoogleIcon ? null : (googleIconId ?? this.googleIconId),
      attendanceTitle: clearAttendanceTitle
          ? null
          : (attendanceTitle ?? this.attendanceTitle),
    );
  }

  factory TimetableSubjectMeta.fromJson(Map<String, dynamic> json) {
    return TimetableSubjectMeta(
      nickname: (json['nickname'] as String? ?? '').trim(),
      colorValue: (json['colorValue'] as num?)?.toInt(),
      iconKey: (json['iconKey'] as String?)?.trim(),
      googleIconId: normalizeGoogleIconId(json['googleIconId'] as String?),
      attendanceTitle: (json['attendanceTitle'] as String?)?.trim(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (nickname.trim().isNotEmpty) 'nickname': nickname.trim(),
      if (colorValue != null) 'colorValue': colorValue,
      if (iconKey != null && iconKey!.trim().isNotEmpty)
        'iconKey': iconKey!.trim(),
      if (googleIconId != null && googleIconId!.trim().isNotEmpty)
        'googleIconId': googleIconId!.trim(),
      if (attendanceTitle != null && attendanceTitle!.trim().isNotEmpty)
        'attendanceTitle': attendanceTitle!.trim(),
    };
  }
}

class UserTimetable {
  final List<TimetablePeriod> periods;
  final List<TimetableDay> week;
  final Map<String, TimetableSubjectMeta> subjectMeta;
  final String title;
  final String? localId;
  final String? publicId;
  final bool isPublic;
  final String? forkedFromId;
  final String? forkedFromTitle;
  final String? forkedFromAuthor;
  final bool mergeSamePeriods;
  final bool userConfirmed;

  const UserTimetable({
    required this.periods,
    required this.week,
    this.subjectMeta = const {},
    this.title = '',
    this.localId,
    this.publicId,
    this.isPublic = false,
    this.forkedFromId,
    this.forkedFromTitle,
    this.forkedFromAuthor,
    this.mergeSamePeriods = true,
    this.userConfirmed = false,
  });

  bool get hasAnyClasses => week.any(
        (d) => d.slots.any(
          (s) => s.trim().isNotEmpty && s.trim().toLowerCase() != 'free',
        ),
      );

  UserTimetable copyWith({
    List<TimetablePeriod>? periods,
    List<TimetableDay>? week,
    Map<String, TimetableSubjectMeta>? subjectMeta,
    String? title,
    String? localId,
    bool clearLocalId = false,
    String? publicId,
    bool clearPublicId = false,
    bool? isPublic,
    String? forkedFromId,
    String? forkedFromTitle,
    String? forkedFromAuthor,
    bool? mergeSamePeriods,
    bool? userConfirmed,
  }) {
    return UserTimetable(
      periods: periods ?? this.periods,
      week: week ?? this.week,
      subjectMeta: subjectMeta ?? this.subjectMeta,
      title: title ?? this.title,
      localId: clearLocalId ? null : (localId ?? this.localId),
      publicId: clearPublicId ? null : (publicId ?? this.publicId),
      isPublic: isPublic ?? this.isPublic,
      forkedFromId: forkedFromId ?? this.forkedFromId,
      forkedFromTitle: forkedFromTitle ?? this.forkedFromTitle,
      forkedFromAuthor: forkedFromAuthor ?? this.forkedFromAuthor,
      mergeSamePeriods: mergeSamePeriods ?? this.mergeSamePeriods,
      userConfirmed: userConfirmed ?? this.userConfirmed,
    );
  }

  /// Resolves nickname for a slot subject name.
  String displaySubjectName(String slotName) {
    final trimmed = slotName.trim();
    if (trimmed.isEmpty) return '';
    final meta = metaForSubject(trimmed);
    return meta?.displayName(trimmed) ?? trimmed;
  }

  /// Finds metadata by exact key or case-insensitive key / nickname match.
  TimetableSubjectMeta? metaForSubject(String subjectName) {
    final trimmed = subjectName.trim();
    if (trimmed.isEmpty) return null;
    if (subjectMeta.containsKey(trimmed)) {
      return subjectMeta[trimmed];
    }
    final lower = trimmed.toLowerCase();
    for (final entry in subjectMeta.entries) {
      if (entry.key.trim().toLowerCase() == lower) {
        return entry.value;
      }
    }
    return null;
  }

  /// Resolves the color for a slot subject name.
  Color colorForSubject(String subjectName) {
    final meta = metaForSubject(subjectName);
    return resolveTimetableSubjectColor(
      subjectName,
      overrideColorValue: meta?.colorValue,
    );
  }

  /// Resolves a user-selected icon for a timetable subject name, if set.
  IconData? iconForSubject(String subjectName) {
    return resolveTimetableSubjectIcon(metaForSubject(subjectName)?.iconKey);
  }

  /// Resolves a user-selected online Google Icon ID for a timetable subject name.
  String? googleIconIdForSubject(String subjectName) {
    return metaForSubject(subjectName)?.resolvedGoogleIconId;
  }

  /// Resolves a user-selected icon for an attendance subject title.
  IconData? iconForAttendanceSubject(String portalSubject) {
    final direct = iconForSubject(portalSubject);
    if (direct != null) return direct;

    for (final entry in subjectMeta.entries) {
      final icon = resolveTimetableSubjectIcon(entry.value.iconKey);
      if (icon == null) continue;
      if (matchesAttendanceSubject(portalSubject, entry.key)) {
        return icon;
      }
    }
    return null;
  }

  /// Resolves a user-selected online Google Icon ID for an attendance subject title.
  String? googleIconIdForAttendanceSubject(String portalSubject) {
    final direct = googleIconIdForSubject(portalSubject);
    if (direct != null) return direct;

    for (final entry in subjectMeta.entries) {
      final id = entry.value.resolvedGoogleIconId;
      if (id == null) continue;
      if (matchesAttendanceSubject(portalSubject, entry.key)) {
        return id;
      }
    }
    return null;
  }

  /// Resolves a user-configured nickname for an attendance subject title, if set.
  String? nicknameForAttendanceSubject(String portalSubject) {
    final direct = metaForSubject(portalSubject)?.nickname.trim() ?? '';
    if (direct.isNotEmpty) return direct;

    for (final entry in subjectMeta.entries) {
      final nick = entry.value.nickname.trim();
      if (nick.isEmpty) continue;
      if (matchesAttendanceSubject(portalSubject, entry.key)) {
        return nick;
      }
    }
    return null;
  }

  /// Returns all unique non-empty subject names across the week in insertion order.
  List<String> get uniqueSubjects {
    final seen = <String>{};
    final result = <String>[];
    for (final day in week) {
      for (final raw in day.slots) {
        final s = raw.trim();
        if (s.isEmpty || s.toLowerCase() == 'free') continue;
        if (seen.add(s)) {
          result.add(s);
        }
      }
    }
    return result;
  }

  /// Checks whether a timetable [slot] corresponds to an attendance [portalSubject].
  /// Supports exact matches, acronyms, substrings, custom nicknames, and explicit links.
  bool matchesAttendanceSubject(String portalSubject, String slot) {
    final p = portalSubject.trim().toLowerCase();
    final t = slot.trim().toLowerCase();
    if (p.isEmpty || t.isEmpty || t == 'free') return false;

    if (basicSubjectMatch(portalSubject, slot)) return true;

    final slotMeta = metaForSubject(slot);
    if (slotMeta != null) {
      final linked = slotMeta.attendanceTitle?.trim() ?? '';
      if (linked.isNotEmpty && basicSubjectMatch(portalSubject, linked)) {
        return true;
      }
      final nick = slotMeta.nickname.trim();
      if (nick.isNotEmpty && basicSubjectMatch(portalSubject, nick)) {
        return true;
      }
    }

    final portalMeta = metaForSubject(portalSubject);
    if (portalMeta != null) {
      final nick = portalMeta.nickname.trim();
      if (nick.isNotEmpty && basicSubjectMatch(nick, slot)) {
        return true;
      }
    }

    // Reverse check: if any subjectMeta links to portalSubject and its key/nickname matches slot
    for (final entry in subjectMeta.entries) {
      final meta = entry.value;
      final linked = meta.attendanceTitle?.trim() ?? '';
      if (linked.isNotEmpty && basicSubjectMatch(portalSubject, linked)) {
        if (basicSubjectMatch(entry.key, slot) ||
            (meta.nickname.trim().isNotEmpty &&
                basicSubjectMatch(meta.nickname, slot))) {
          return true;
        }
      }
    }

    return false;
  }

  static bool basicSubjectMatch(String portalSubject, String timetableSlot) {
    final p = portalSubject.trim().toLowerCase();
    final t = timetableSlot.trim().toLowerCase();
    if (p.isEmpty || t.isEmpty) return false;

    if (p == t) return true;

    final pWords = p.split(RegExp(r'[\s\-_]+')).where((w) => w.isNotEmpty).toList();
    if (pWords.length > 1) {
      final acronym = pWords.map((w) => w[0]).join();
      if (acronym == t) return true;
      const skipWords = {'of', 'and', 'in', 'the', 'for', 'to', 'using', 'with', '&'};
      final compactAcronym = pWords
          .where((w) => !skipWords.contains(w))
          .map((w) => w[0])
          .join();
      if (compactAcronym.length >= 2 && compactAcronym == t) return true;
    }

    final tWords = t.split(RegExp(r'[\s\-_]+')).where((w) => w.isNotEmpty).toList();
    if (tWords.length > 1) {
      final tAcronym = tWords.map((w) => w[0]).join();
      if (tAcronym == p) return true;
    }

    if (t.length >= 2 && p.contains(t)) return true;
    if (p.length >= 2 && t.contains(p)) return true;

    return false;
  }

  factory UserTimetable.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['subjectMeta'];
    final parsedMeta = <String, TimetableSubjectMeta>{};
    if (rawMeta is Map) {
      for (final entry in rawMeta.entries) {
        final key = entry.key.toString().trim();
        if (key.isEmpty || entry.value is! Map) continue;
        parsedMeta[key] = TimetableSubjectMeta.fromJson(
          Map<String, dynamic>.from(entry.value as Map),
        );
      }
    }

    return UserTimetable(
      periods: (json['periods'] as List? ?? [])
          .map((e) => TimetablePeriod.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      week: (json['week'] as List? ?? [])
          .map((e) => TimetableDay.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      subjectMeta: parsedMeta,
      title: (json['title'] as String? ?? '').trim(),
      localId: (json['localId'] as String?)?.trim(),
      publicId: (json['publicId'] as String?)?.trim(),
      isPublic: json['isPublic'] == true,
      forkedFromId: (json['forkedFromId'] as String?)?.trim(),
      forkedFromTitle: (json['forkedFromTitle'] as String?)?.trim(),
      forkedFromAuthor: (json['forkedFromAuthor'] as String?)?.trim(),
      mergeSamePeriods: json['mergeSamePeriods'] != false,
      userConfirmed: json['userConfirmed'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'periods': periods.map((e) => e.toJson()).toList(),
      'week': week.map((e) => e.toJson()).toList(),
      if (subjectMeta.isNotEmpty)
        'subjectMeta': subjectMeta.map((k, v) => MapEntry(k, v.toJson())),
      if (title.trim().isNotEmpty) 'title': title.trim(),
      if (localId != null && localId!.trim().isNotEmpty)
        'localId': localId!.trim(),
      if (publicId != null && publicId!.trim().isNotEmpty)
        'publicId': publicId!.trim(),
      'isPublic': isPublic,
      if (forkedFromId != null && forkedFromId!.trim().isNotEmpty)
        'forkedFromId': forkedFromId!.trim(),
      if (forkedFromTitle != null && forkedFromTitle!.trim().isNotEmpty)
        'forkedFromTitle': forkedFromTitle!.trim(),
      if (forkedFromAuthor != null && forkedFromAuthor!.trim().isNotEmpty)
        'forkedFromAuthor': forkedFromAuthor!.trim(),
      if (!mergeSamePeriods) 'mergeSamePeriods': false,
      if (userConfirmed) 'userConfirmed': true,
    };
  }
}

class TimetablePeriod {
  final int period;
  final String start;
  final String end;

  const TimetablePeriod({
    required this.period,
    required this.start,
    required this.end,
  });

  factory TimetablePeriod.fromJson(Map<String, dynamic> json) {
    return TimetablePeriod(
      period: json['period'] as int? ?? 0,
      start: json['start'] as String? ?? '',
      end: json['end'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'period': period,
      'start': start,
      'end': end,
    };
  }
}

class TimetableDay {
  final String day;
  final List<String> slots;

  const TimetableDay({
    required this.day,
    required this.slots,
  });

  factory TimetableDay.fromJson(Map<String, dynamic> json) {
    return TimetableDay(
      day: json['day'] as String? ?? '',
      slots: (json['slots'] as List? ?? []).map((e) => e.toString()).toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'day': day,
      'slots': slots,
    };
  }
}

/// A timetable published publicly by a student for others to preview & adopt.
class PublicTimetable {
  final String id;
  final String title;
  final String sectionTag;
  final String authorUid;
  final String authorName;
  final String universityId;
  final String universityName;
  final UserTimetable timetable;
  final int useCount;
  final DateTime updatedAt;

  const PublicTimetable({
    required this.id,
    required this.title,
    this.sectionTag = '',
    required this.authorUid,
    required this.authorName,
    this.universityId = '',
    this.universityName = '',
    required this.timetable,
    this.useCount = 0,
    required this.updatedAt,
  });

  factory PublicTimetable.fromJson(String id, Map<String, dynamic> json) {
    DateTime updated = DateTime.now();
    final rawUpdated = json['updatedAt'];
    if (rawUpdated is int) {
      updated = DateTime.fromMillisecondsSinceEpoch(rawUpdated);
    } else if (rawUpdated is String) {
      updated = DateTime.tryParse(rawUpdated) ?? DateTime.now();
    } else if (rawUpdated != null) {
      // Support Firestore Timestamp via dynamic .toDate() without hard dependency
      try {
        final dynamic ts = rawUpdated;
        final dt = ts.toDate();
        if (dt is DateTime) updated = dt;
      } catch (_) {}
    }

    final rawTimetable = json['timetable'];
    final ttMap = rawTimetable is Map
        ? Map<String, dynamic>.from(rawTimetable)
        : <String, dynamic>{};

    return PublicTimetable(
      id: id,
      title: (json['title'] as String? ?? 'Class Timetable').trim(),
      sectionTag: (json['sectionTag'] as String? ?? '').trim(),
      authorUid: (json['authorUid'] as String? ?? '').trim(),
      authorName: (json['authorName'] as String? ?? 'Student').trim(),
      universityId: (json['universityId'] as String? ?? '').trim(),
      universityName: (json['universityName'] as String? ?? '').trim(),
      timetable: UserTimetable.fromJson(ttMap),
      useCount: (json['useCount'] as num?)?.toInt() ?? 0,
      updatedAt: updated,
    );
  }

  Map<String, dynamic> toJson({bool includeServerTimestamp = false}) {
    return {
      'title': title.trim(),
      'sectionTag': sectionTag.trim(),
      'authorUid': authorUid,
      'authorName': authorName,
      'universityId': universityId,
      'universityName': universityName,
      'timetable': timetable.toJson(),
      'useCount': useCount,
      if (!includeServerTimestamp) 'updatedAt': updatedAt.millisecondsSinceEpoch,
    };
  }
}

/// A saved timetable in the user's personal switcher library.
class SavedTimetableEntry {
  final String id;
  final String title;
  final String source; // 'custom' | 'public' | 'ai' | 'portal' | 'previous'
  final DateTime updatedAt;
  final UserTimetable timetable;

  const SavedTimetableEntry({
    required this.id,
    required this.title,
    this.source = 'custom',
    required this.updatedAt,
    required this.timetable,
  });

  String get displayTitle {
    final t = title.trim().isNotEmpty ? title.trim() : timetable.title.trim();
    return t.isNotEmpty ? t : 'My Timetable';
  }

  factory SavedTimetableEntry.fromJson(Map<String, dynamic> json) {
    final rawTt = json['timetable'];
    final ttMap =
        rawTt is Map ? Map<String, dynamic>.from(rawTt) : <String, dynamic>{};
    final updatedMs = (json['updatedAt'] as num?)?.toInt();
    return SavedTimetableEntry(
      id: (json['id'] as String? ?? '').trim(),
      title: (json['title'] as String? ?? '').trim(),
      source: (json['source'] as String? ?? 'custom').trim(),
      updatedAt: updatedMs != null
          ? DateTime.fromMillisecondsSinceEpoch(updatedMs)
          : DateTime.now(),
      timetable: UserTimetable.fromJson(ttMap),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'source': source,
      'updatedAt': updatedAt.millisecondsSinceEpoch,
      'timetable': timetable.toJson(),
    };
  }
}
