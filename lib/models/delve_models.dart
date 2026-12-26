import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Core interval ladder matching the paper-slip cadence: 2 -> 3 -> 5 -> 9 days.
const List<int> kPacketIntervalsDays = [2, 3, 5, 9];

/// Target packet size (5-6 slips per deck).
const int kDefaultPacketCapacity = 6;

enum SlipStatus {
  inPacket,
  archived;

  static SlipStatus fromString(String? value) {
    return value == 'archived' ? SlipStatus.archived : SlipStatus.inPacket;
  }
}

class VocabSlip {
  final String id;
  final String word;
  final String phonetic;
  final String partOfSpeech;
  final String meaning;
  final String example;
  final String? notes;
  final String? etymology;
  final String? tag;
  final String? packetId;
  final SlipStatus status;
  final DateTime createdAt;
  final DateTime? lastReviewedAt;
  final DateTime? archivedAt;

  const VocabSlip({
    required this.id,
    required this.word,
    this.phonetic = '',
    this.partOfSpeech = 'word',
    required this.meaning,
    this.example = '',
    this.notes,
    this.etymology,
    this.tag,
    this.packetId,
    this.status = SlipStatus.inPacket,
    required this.createdAt,
    this.lastReviewedAt,
    this.archivedAt,
  });

  bool get isArchived => status == SlipStatus.archived;

  VocabSlip copyWith({
    String? id,
    String? word,
    String? phonetic,
    String? partOfSpeech,
    String? meaning,
    String? example,
    String? notes,
    bool clearNotes = false,
    String? etymology,
    bool clearEtymology = false,
    String? tag,
    bool clearTag = false,
    String? packetId,
    bool clearPacketId = false,
    SlipStatus? status,
    DateTime? createdAt,
    DateTime? lastReviewedAt,
    DateTime? archivedAt,
    bool clearArchivedAt = false,
  }) {
    return VocabSlip(
      id: id ?? this.id,
      word: word ?? this.word,
      phonetic: phonetic ?? this.phonetic,
      partOfSpeech: partOfSpeech ?? this.partOfSpeech,
      meaning: meaning ?? this.meaning,
      example: example ?? this.example,
      notes: clearNotes ? null : (notes ?? this.notes),
      etymology: clearEtymology ? null : (etymology ?? this.etymology),
      tag: clearTag ? null : (tag ?? this.tag),
      packetId: clearPacketId ? null : (packetId ?? this.packetId),
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      lastReviewedAt: lastReviewedAt ?? this.lastReviewedAt,
      archivedAt: clearArchivedAt ? null : (archivedAt ?? this.archivedAt),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'word': word,
        'phonetic': phonetic,
        'partOfSpeech': partOfSpeech,
        'meaning': meaning,
        'example': example,
        'notes': notes,
        'etymology': etymology,
        'tag': tag,
        'packetId': packetId,
        'status': status.name,
        'createdAt': createdAt.toIso8601String(),
        'lastReviewedAt': lastReviewedAt?.toIso8601String(),
        'archivedAt': archivedAt?.toIso8601String(),
      };

  static DateTime? parseDateTime(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value.isUtc ? value.toLocal() : value;
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed == null) return null;
      return parsed.isUtc ? parsed.toLocal() : parsed;
    }
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    }
    return null;
  }

  factory VocabSlip.fromJson(Map<String, dynamic> json) {
    return VocabSlip(
      id: json['id']?.toString() ?? 's_${DateTime.now().microsecondsSinceEpoch}',
      word: (json['word']?.toString() ?? '').trim(),
      phonetic: (json['phonetic']?.toString() ?? '').trim(),
      partOfSpeech: (json['partOfSpeech']?.toString() ?? 'word').trim(),
      meaning:
          (json['meaning']?.toString() ?? json['definition']?.toString() ?? '')
              .trim(),
      example: (json['example']?.toString() ?? '').trim(),
      notes: json['notes']?.toString().trim(),
      etymology: json['etymology']?.toString().trim(),
      tag: json['tag']?.toString().trim(),
      packetId: json['packetId']?.toString(),
      status: SlipStatus.fromString(json['status']?.toString()),
      createdAt: parseDateTime(json['createdAt']) ?? DateTime.now(),
      lastReviewedAt: parseDateTime(json['lastReviewedAt']),
      archivedAt: parseDateTime(json['archivedAt']),
    );
  }
}

/// A 5-6 word study packet progressing through [2, 3, 5, 9] day intervals.
class StudyPacket {
  final String id;
  final int number;
  final String? label;

  /// `isOpen == true` while collecting slips (up to 6).
  /// Once sealed, `stage` steps 0 -> 1 -> 2 -> 3 for intervals 2d, 3d, 5d, 9d.
  final bool isOpen;
  final int stage;
  final DateTime? nextReviewAt;
  final DateTime createdAt;
  final DateTime? lastReviewedAt;

  const StudyPacket({
    required this.id,
    required this.number,
    this.label,
    this.isOpen = true,
    this.stage = 0,
    this.nextReviewAt,
    required this.createdAt,
    this.lastReviewedAt,
  });

  String get displayTitle =>
      (label != null && label!.trim().isNotEmpty) ? label! : 'Deck #$number';

  int get currentIntervalDays =>
      kPacketIntervalsDays[stage.clamp(0, kPacketIntervalsDays.length - 1)];

  String get stageBadge {
    if (isOpen) return 'Filling';
    return 'Day $currentIntervalDays';
  }

  bool isDueOn(DateTime now) {
    if (isOpen) return false;
    if (nextReviewAt == null) return true;
    final today = DateTime(now.year, now.month, now.day);
    final dueDay = DateTime(
      nextReviewAt!.year,
      nextReviewAt!.month,
      nextReviewAt!.day,
    );
    return !dueDay.isAfter(today);
  }

  int daysUntilDue(DateTime now) {
    if (nextReviewAt == null) return 0;
    final today = DateTime(now.year, now.month, now.day);
    final dueDay = DateTime(
      nextReviewAt!.year,
      nextReviewAt!.month,
      nextReviewAt!.day,
    );
    return dueDay.difference(today).inDays;
  }

  String scheduleLabel(DateTime now) {
    if (isOpen) return 'Open';
    final diff = daysUntilDue(now);
    if (diff <= 0) return 'Due today';
    if (diff == 1) return 'Tomorrow';
    return 'In ${diff}d';
  }

  StudyPacket copyWith({
    String? id,
    int? number,
    String? label,
    bool? isOpen,
    int? stage,
    DateTime? nextReviewAt,
    bool clearNextReviewAt = false,
    DateTime? createdAt,
    DateTime? lastReviewedAt,
  }) {
    return StudyPacket(
      id: id ?? this.id,
      number: number ?? this.number,
      label: label ?? this.label,
      isOpen: isOpen ?? this.isOpen,
      stage: stage ?? this.stage,
      nextReviewAt:
          clearNextReviewAt ? null : (nextReviewAt ?? this.nextReviewAt),
      createdAt: createdAt ?? this.createdAt,
      lastReviewedAt: lastReviewedAt ?? this.lastReviewedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'number': number,
        'label': label,
        'isOpen': isOpen,
        'stage': stage,
        'nextReviewAt': nextReviewAt?.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
        'lastReviewedAt': lastReviewedAt?.toIso8601String(),
      };

  factory StudyPacket.fromJson(Map<String, dynamic> json) {
    return StudyPacket(
      id: json['id']?.toString() ?? 'p_${DateTime.now().microsecondsSinceEpoch}',
      number: (json['number'] as num?)?.toInt() ?? 1,
      label: json['label']?.toString(),
      isOpen: json['isOpen'] is bool ? json['isOpen'] as bool : true,
      stage: (json['stage'] as num?)?.toInt() ?? 0,
      nextReviewAt: VocabSlip.parseDateTime(json['nextReviewAt']),
      createdAt: VocabSlip.parseDateTime(json['createdAt']) ?? DateTime.now(),
      lastReviewedAt: VocabSlip.parseDateTime(json['lastReviewedAt']),
    );
  }
}

/// Active study session target in the Study screen.
enum StudySessionKind {
  archiveDraw,
  packet,
}

class ActiveStudySession {
  final StudySessionKind kind;
  final String? packetId;
  final String title;
  final List<String> slipIds;

  const ActiveStudySession({
    required this.kind,
    this.packetId,
    required this.title,
    required this.slipIds,
  });

  static String dateKey(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }
}

/// A configurable daily reminder time slot for Delve vocabulary study.
class DelveReminderSlot {
  final int hour;
  final int minute;
  final bool enabled;

  const DelveReminderSlot({
    required this.hour,
    required this.minute,
    this.enabled = true,
  });

  TimeOfDay get timeOfDay => TimeOfDay(hour: hour, minute: minute);

  int get minutesFromMidnight => hour * 60 + minute;

  String get periodLabel {
    if (hour >= 5 && hour < 12) return 'Morning';
    if (hour >= 12 && hour < 17) return 'Afternoon';
    if (hour >= 17 && hour < 21) return 'Evening';
    return 'Night';
  }

  String format12Hour() {
    final period = hour >= 12 ? 'PM' : 'AM';
    final h12 = hour % 12 == 0 ? 12 : hour % 12;
    final mStr = minute.toString().padLeft(2, '0');
    return '$h12:$mStr $period';
  }

  DelveReminderSlot copyWith({
    int? hour,
    int? minute,
    bool? enabled,
  }) {
    return DelveReminderSlot(
      hour: hour ?? this.hour,
      minute: minute ?? this.minute,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'hour': hour,
        'minute': minute,
        'enabled': enabled,
      };

  factory DelveReminderSlot.fromJson(Map<String, dynamic> json) {
    return DelveReminderSlot(
      hour: ((json['hour'] as num?)?.toInt() ?? 9).clamp(0, 23),
      minute: ((json['minute'] as num?)?.toInt() ?? 0).clamp(0, 59),
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
    );
  }
}

class DelveReminderPrefs {
  static const List<DelveReminderSlot> defaultSlots = [
    DelveReminderSlot(hour: 9, minute: 0, enabled: true),
    DelveReminderSlot(hour: 14, minute: 0, enabled: true),
    DelveReminderSlot(hour: 20, minute: 0, enabled: true),
  ];

  final bool enabled;
  final List<DelveReminderSlot> slots;

  const DelveReminderPrefs({
    this.enabled = false,
    this.slots = defaultSlots,
  });

  List<DelveReminderSlot> get activeSlots =>
      slots.where((s) => s.enabled).toList();

  String summaryText() {
    if (!enabled) return 'Off';
    final active = activeSlots;
    if (active.isEmpty) return 'Enabled (no times active)';
    final times = active.map((s) => s.format12Hour()).join(', ');
    return '${active.length} ${active.length == 1 ? 'reminder' : 'reminders'} · $times';
  }

  DelveReminderPrefs copyWith({
    bool? enabled,
    List<DelveReminderSlot>? slots,
  }) {
    return DelveReminderPrefs(
      enabled: enabled ?? this.enabled,
      slots: slots ?? this.slots,
    );
  }
}

/// Typography presets for word slips and meanings, tuned for crisp legibility.
class DelveFontPreset {
  final String id;
  final String name;
  final String subtitle;

  const DelveFontPreset({
    required this.id,
    required this.name,
    required this.subtitle,
  });

  TextStyle displayWordStyle({
    double fontSize = 48,
    Color? color,
    FontWeight fontWeight = FontWeight.w600,
    FontStyle fontStyle = FontStyle.normal,
  }) {
    final tracking = fontSize >= 36 ? -0.6 : -0.2;

    switch (id) {
      case 'editorial_serif':
        return GoogleFonts.newsreader(
          fontSize: fontSize,
          color: color,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          letterSpacing: fontSize >= 36 ? -0.3 : 0.0,
          height: 1.15,
        );
      case 'jakarta':
        return GoogleFonts.plusJakartaSans(
          fontSize: fontSize,
          color: color,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          letterSpacing: tracking,
          height: 1.15,
        );
      case 'mono_studio':
        return GoogleFonts.jetBrainsMono(
          fontSize: fontSize * 0.88,
          color: color,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          letterSpacing: -0.2,
          height: 1.18,
        );
      case 'inter':
      default:
        return GoogleFonts.inter(
          fontSize: fontSize,
          color: color,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          letterSpacing: tracking,
          height: 1.15,
        );
    }
  }

  TextStyle bodyStyle({
    double fontSize = 16,
    Color? color,
    FontWeight fontWeight = FontWeight.w400,
    FontStyle fontStyle = FontStyle.normal,
    double height = 1.55,
  }) {
    if (id == 'jakarta') {
      return GoogleFonts.plusJakartaSans(
        fontSize: fontSize,
        color: color,
        fontWeight: fontWeight,
        fontStyle: fontStyle,
        height: height,
      );
    }
    return GoogleFonts.inter(
      fontSize: fontSize,
      color: color,
      fontWeight: fontWeight,
      fontStyle: fontStyle,
      height: height,
    );
  }
}

class DelveFonts {
  DelveFonts._();

  static const List<DelveFontPreset> presets = [
    DelveFontPreset(
      id: 'inter',
      name: 'Inter',
      subtitle: 'Crisp, open modern sans — maximum legibility',
    ),
    DelveFontPreset(
      id: 'jakarta',
      name: 'Plus Jakarta',
      subtitle: 'Warm geometric sans — smooth and clean',
    ),
    DelveFontPreset(
      id: 'editorial_serif',
      name: 'Editorial Serif',
      subtitle: 'Newsreader & Inter — dictionary poster feel',
    ),
    DelveFontPreset(
      id: 'mono_studio',
      name: 'Studio Mono',
      subtitle: 'JetBrains Mono & Inter — technical precision',
    ),
  ];

  static DelveFontPreset getPreset(String id) {
    return presets.firstWhere(
      (p) => p.id == id,
      orElse: () => presets.first,
    );
  }
}

/// Curated tints and tones derived from Utopia's active ColorScheme.
extension DelveThemeTones on ColorScheme {
  Color delveToneSurface([double primaryMix = 0.07]) =>
      Color.lerp(surfaceContainer, primary, primaryMix)!;

  Color delveToneContainer([double containerMix = 0.42]) =>
      Color.lerp(surfaceContainer, primaryContainer, containerMix)!;

  Color delveToneSecondary([double mix = 0.28]) =>
      Color.lerp(surfaceContainerLow, secondaryContainer, mix)!;

  Color delveToneTertiary([double mix = 0.26]) =>
      Color.lerp(surfaceContainer, tertiaryContainer, mix)!;
}
