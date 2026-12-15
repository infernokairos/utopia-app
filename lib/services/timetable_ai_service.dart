import 'dart:convert';

import '../models/user_timetable.dart';

class TimetableAiService {
  TimetableAiService._();

  /// Builds a ready-to-send prompt for any vision-capable AI along with the user's timetable image.
  static String buildPrompt({List<String> attendanceSubjects = const []}) {
    final buffer = StringBuffer();
    buffer.writeln(
      'Extract my class timetable from the attached image and output ONLY the final JSON in the exact schema below.',
    );
    buffer.writeln();

    if (attendanceSubjects.isNotEmpty) {
      buffer.writeln('MY ENROLLED COURSES (from attendance records):');
      for (final course in attendanceSubjects) {
        buffer.writeln('- $course');
      }
      buffer.writeln(
        'When a slot in the image corresponds to one of my enrolled courses above, use that EXACT enrolled course name in "week" and "subjects" (put the short form in "nickname").',
      );
      buffer.writeln();
    }

    buffer.writeln('IMPORTANT RULES:');
    buffer.writeln(
      '1. BATCH SPLITS (ASK FIRST!): Some periods/labs in the image may list 2 different courses at the same time for Batch 1 and Batch 2 (e.g. B1 / B2, Batch-1 / Batch-2, Group A / B, or elective choices). If ANY slot has multiple batches or course options, DO NOT output JSON yet! First ask me clearly whether I am Batch 1 or Batch 2 and confirm which course I want for each split slot.',
    );
    buffer.writeln(
      '2. MERGE SAME PERIODS (ASK FIRST!): If the image has 2 or more consecutive periods of the same subject in a row (e.g. double labs or back-to-back lectures), DO NOT output JSON yet! Ask me whether I want to merge consecutive identical periods into one combined block ("mergeSamePeriods": true) or keep each period separate ("mergeSamePeriods": false). When keeping consecutive slots of the same class/lab in "slots", ALWAYS use the exact same course name string (never append "(Part 1)" or "(Cont.)"). You can ask this together with the Batch 1/2 question in one reply, wait for my answer, then output ONLY the final JSON.',
    );
    buffer.writeln(
      '3. EXACT TIMES: Use exact clean 12-hour times like "09:30 AM", "12:00 PM", "01:00 PM" (never off-by-one times like "11:59 AM" or "12:59 PM").',
    );
    buffer.writeln(
      '4. GOOGLE ICONS: For each subject, choose any fitting Google Material Symbols icon name in kebab-case (e.g. "code", "memory", "biotech", "calculate", "terminal", "hub", "science", "psychology", "cloud", "eco", "database", "electrical-services", "auto-stories", "analytics", "rocket-launch", etc.).',
    );
    buffer.writeln(
      '5. NICKNAMES & COLORS: Give each subject a short nickname (2-6 chars, e.g. "DM", "OS", "DBMS") and a vivid hex color (e.g. "#3B82F6", "#10B981", "#F43F5E", "#8B5CF6", "#F59E0B", "#06B6D4", "#F97316", "#EC4899").',
    );
    buffer.writeln(
      '6. DAYS & FREE SLOTS: Use days "Mon", "Tue", "Wed", "Thu", "Fri", "Sat". Use "" for free/lunch/break slots. Every day\'s "slots" array must match the "periods" length.',
    );
    buffer.writeln(
      '7. OUTPUT ONLY JSON: Once all batch and merge choices are resolved (or if there are none), return ONLY valid JSON inside one ```json code block — no extra commentary.',
    );
    buffer.writeln();
    buffer.writeln('JSON SCHEMA:');
    buffer.writeln('''```json
{
  "title": "Class / Section name",
  "mergeSamePeriods": true,
  "periods": [
    {"period": 1, "start": "09:30 AM", "end": "10:20 AM"}
  ],
  "week": [
    {"day": "Mon", "slots": ["Exact Course Name", ""]}
  ],
  "subjects": {
    "Exact Course Name": {
      "nickname": "SHORT",
      "color": "#3B82F6",
      "icon": "code"
    }
  }
}
```''');

    return buffer.toString().trim();
  }

  /// Parses pasted AI output (with or without markdown fences) into an editable [UserTimetable].
  static UserTimetable parseAiOutput(
    String rawInput, {
    List<String> attendanceSubjects = const [],
  }) {
    final jsonText = _extractJsonObject(rawInput);
    final dynamic decoded;
    try {
      decoded = jsonDecode(jsonText);
    } catch (e) {
      throw const FormatException(
        'Could not parse JSON. Make sure you pasted the final JSON output from AI.',
      );
    }
    if (decoded is! Map) {
      throw const FormatException('Expected a JSON object for the timetable.');
    }

    final root = Map<String, dynamic>.from(decoded);
    final rawPeriods = root['periods'];
    if (rawPeriods is! List || rawPeriods.isEmpty) {
      throw const FormatException('Missing or empty "periods" list in JSON.');
    }

    final rawPeriodModels = <TimetablePeriod>[];
    for (int i = 0; i < rawPeriods.length; i++) {
      final item = rawPeriods[i];
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      rawPeriodModels.add(
        TimetablePeriod(
          period: (map['period'] as num?)?.toInt() ?? (i + 1),
          start: (map['start'] ?? '').toString().trim(),
          end: (map['end'] ?? '').toString().trim(),
        ),
      );
    }
    if (rawPeriodModels.isEmpty) {
      throw const FormatException('No valid periods found in JSON.');
    }

    // Normalize times using sequential PM inference & format cleanly.
    final resolvedTimes = resolveSchedulePeriods(rawPeriodModels);
    final normalizedPeriods = <TimetablePeriod>[];
    for (int i = 0; i < rawPeriodModels.length; i++) {
      final (sMin, eMin) = resolvedTimes[i];
      normalizedPeriods.add(
        TimetablePeriod(
          period: i + 1,
          start: _padClock(sMin),
          end: _padClock(eMin),
        ),
      );
    }

    const dayOrder = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    final rawWeek = root['week'] as List? ?? const [];
    final daySlotsMap = <String, List<String>>{
      for (final d in dayOrder) d: List.filled(normalizedPeriods.length, ''),
    };

    for (final entry in rawWeek) {
      if (entry is! Map) continue;
      final map = Map<String, dynamic>.from(entry);
      final dayKey = _normalizeDayKey((map['day'] ?? '').toString());
      if (dayKey == null) continue;
      final rawSlots = map['slots'] as List? ?? const [];
      final slots = List.filled(normalizedPeriods.length, '');
      for (int i = 0; i < normalizedPeriods.length && i < rawSlots.length; i++) {
        final val = (rawSlots[i] ?? '').toString().trim();
        slots[i] = val.toLowerCase() == 'free' ? '' : val;
      }
      daySlotsMap[dayKey] = slots;
    }

    final week = [
      for (final d in dayOrder) TimetableDay(day: d, slots: daySlotsMap[d]!),
    ];

    final rawSubjects = root['subjects'] ?? root['subjectMeta'];
    final parsedMeta = <String, TimetableSubjectMeta>{};
    if (rawSubjects is Map) {
      for (final entry in rawSubjects.entries) {
        final key = entry.key.toString().trim();
        if (key.isEmpty || entry.value is! Map) continue;
        final m = Map<String, dynamic>.from(entry.value as Map);
        final nick = (m['nickname'] ?? '').toString().trim();
        final colorVal = _parseColorValue(m['color'] ?? m['colorValue']);
        final iconId = normalizeGoogleIconId(
          (m['googleIconId'] ?? m['icon'] ?? '').toString(),
        );
        final explicitAtt = (m['attendanceTitle'] ?? '').toString().trim();
        final autoAtt = explicitAtt.isNotEmpty
            ? explicitAtt
            : _matchAttendanceTitle(key, attendanceSubjects);

        parsedMeta[key] = TimetableSubjectMeta(
          nickname: nick,
          colorValue: colorVal,
          googleIconId: iconId,
          attendanceTitle: autoAtt,
        );
      }
    }

    // Also link any subjects appearing in week slots without explicit subjects map entry.
    for (final day in week) {
      for (final s in day.slots) {
        final clean = s.trim();
        if (clean.isEmpty) continue;
        if (!parsedMeta.containsKey(clean)) {
          final autoAtt = _matchAttendanceTitle(clean, attendanceSubjects);
          if (autoAtt != null) {
            parsedMeta[clean] = TimetableSubjectMeta(attendanceTitle: autoAtt);
          }
        }
      }
    }

    final rawMerge =
        root['mergeSamePeriods'] ??
        root['mergeConsecutive'] ??
        root['merge_same_periods'];
    final bool mergeSamePeriods;
    if (rawMerge is bool) {
      mergeSamePeriods = rawMerge;
    } else if (rawMerge is String) {
      mergeSamePeriods = rawMerge.trim().toLowerCase() != 'false';
    } else {
      mergeSamePeriods = true;
    }

    return UserTimetable(
      title: (root['title'] ?? '').toString().trim(),
      periods: normalizedPeriods,
      week: week,
      subjectMeta: parsedMeta,
      mergeSamePeriods: mergeSamePeriods,
    );
  }

  static String _padClock(int totalMinutes) {
    final clamped = totalMinutes.clamp(0, 23 * 60 + 59);
    final h24 = clamped ~/ 60;
    final m = clamped % 60;
    final isPm = h24 >= 12;
    final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
    return '${h12.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} ${isPm ? 'PM' : 'AM'}';
  }

  static String _extractJsonObject(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Paste the JSON output from AI first.');
    }
    final fenceMatch = RegExp(
      r'```(?:json)?\s*([\s\S]*?)```',
      caseSensitive: false,
    ).firstMatch(trimmed);
    final candidate = (fenceMatch?.group(1) ?? trimmed).trim();
    final start = candidate.indexOf('{');
    final end = candidate.lastIndexOf('}');
    if (start == -1 || end == -1 || end <= start) {
      throw const FormatException(
        'No JSON timetable found. If AI asked about Batch 1/2, reply to AI first, then paste its final JSON.',
      );
    }
    return candidate.substring(start, end + 1);
  }

  static String? _normalizeDayKey(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower.startsWith('mon')) return 'Mon';
    if (lower.startsWith('tue')) return 'Tue';
    if (lower.startsWith('wed')) return 'Wed';
    if (lower.startsWith('thu')) return 'Thu';
    if (lower.startsWith('fri')) return 'Fri';
    if (lower.startsWith('sat')) return 'Sat';
    return null;
  }

  static int? _parseColorValue(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toInt();
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    var hex = s.toUpperCase();
    if (hex.startsWith('#')) hex = hex.substring(1);
    if (hex.startsWith('0X')) hex = hex.substring(2);
    if (hex.length == 6) hex = 'FF$hex';
    if (hex.length != 8) return null;
    return int.tryParse(hex, radix: 16);
  }

  static String? _matchAttendanceTitle(
    String subject,
    List<String> attendanceSubjects,
  ) {
    if (attendanceSubjects.isEmpty) return null;
    for (final att in attendanceSubjects) {
      if (att.trim().toLowerCase() == subject.trim().toLowerCase()) {
        return att;
      }
    }
    for (final att in attendanceSubjects) {
      if (UserTimetable.basicSubjectMatch(att, subject)) {
        return att;
      }
    }
    return null;
  }
}
