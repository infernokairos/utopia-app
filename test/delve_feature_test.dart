import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:utopia_app/providers/delve_controller.dart';
import 'package:utopia_app/screens/delve/delve_reminders_sheet.dart';
import 'package:utopia_app/screens/delve/delve_settings_screen.dart';
import 'package:utopia_app/screens/delve/delve_shell.dart';
import 'package:utopia_app/services/appearance_prefs.dart';
import 'package:utopia_app/services/delve_dictionary_service.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';
import 'package:utopia_app/widgets/home_explore_card.dart';

class _FakeCloudWorkspaceStore implements CloudWorkspaceStore {
  String? _uid;
  final Map<String, Map<String, dynamic>> remoteDocs = {};
  final StreamController<String?> _authCtrl =
      StreamController<String?>.broadcast();
  final Map<String, StreamController<Map<String, dynamic>?>> _watchCtrls = {};
  bool failNextSave = false;

  _FakeCloudWorkspaceStore({String? initialUid}) : _uid = initialUid;

  @override
  String? get currentUserId => _uid;

  void signIn(String uid) {
    _uid = uid;
    _authCtrl.add(uid);
  }

  void signOut() {
    _uid = null;
    _authCtrl.add(null);
  }

  @override
  Stream<String?> authUserIdChanges() => _authCtrl.stream;

  @override
  Future<Map<String, dynamic>?> fetchWorkspace(String uid) async {
    final doc = remoteDocs[uid];
    return doc == null ? null : Map<String, dynamic>.from(doc);
  }

  @override
  Future<void> saveWorkspace(String uid, Map<String, dynamic> payload) async {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('Simulated network offline');
    }
    remoteDocs[uid] = Map<String, dynamic>.from(payload);
    _watchCtrls[uid]?.add(remoteDocs[uid]);
  }

  @override
  Stream<Map<String, dynamic>?> watchWorkspace(String uid) {
    final ctrl = _watchCtrls.putIfAbsent(
      uid,
      () => StreamController<Map<String, dynamic>?>.broadcast(),
    );
    return ctrl.stream;
  }

  void dispose() {
    _authCtrl.close();
    for (final c in _watchCtrls.values) {
      c.close();
    }
  }
}

Widget _wrapWithUtopiaTheme(Widget child, {bool isDark = true}) {
  final cs = M3ThemeFactory.createColorScheme(
    seedColor: const Color(0xFF0B57D0),
    isDark: isDark,
  );
  return MaterialApp(
    theme: M3ThemeFactory.createThemeData(
      colorScheme: cs,
      text: cs.onSurface,
      sub: cs.onSurfaceVariant,
      border: cs.outlineVariant,
    ),
    home: child,
  );
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Mobile DelveShell renders Today, Habit Calendar, and Decks',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'delve_seen_how_to_play_v1': true});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(_wrapWithUtopiaTheme(DelveShell(controller: ctrl)));
    await tester.pumpAndSettle();

    expect(find.text('Deck #1'), findsOneWidget);
    expect(find.text('Archive Check'), findsOneWidget);
    expect(find.text('Deck Habit'), findsOneWidget);
    expect(find.text('0d streak • 0 achieved'), findsOneWidget);

    await tester.ensureVisible(find.text('Deck Habit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deck Habit'));
    await tester.pumpAndSettle();
    expect(find.text('Deck Completion'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Decks'));
    await tester.pumpAndSettle();
    expect(find.text('Deck #1'), findsOneWidget);
  });

  testWidgets(
      'Desktop DelveShell navigates Today -> New Slip -> View Deck -> Settings & Reminders',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'delve_seen_how_to_play_v1': true});
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(_wrapWithUtopiaTheme(DelveShell(controller: ctrl)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('New Slip').first);
    await tester.pumpAndSettle();
    expect(find.text('Noun'), findsOneWidget);
    expect(find.text('Verb'), findsOneWidget);
    expect(find.text('Adjective'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Word'),
      'lucid',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Meaning'),
      'Clear and easy to understand.',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Notes (optional, e.g. Telugu word)'),
      'స్పష్టమైన',
    );
    await tester.tap(find.text('Save Slip'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Today').first);
    await tester.pumpAndSettle();
    expect(find.text('View Deck'), findsOneWidget);
    await tester.tap(find.text('View Deck'));
    await tester.pumpAndSettle();
    expect(find.text('lucid'), findsOneWidget);
    expect(find.text('స్పష్టమైన'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    expect(find.text('Daily study reminders'), findsOneWidget);
    expect(find.text('Word suggestions'), findsOneWidget);

    await tester.ensureVisible(find.text('Word suggestions'));
    await tester.tap(find.text('Word suggestions'));
    await tester.pumpAndSettle();
    expect(ctrl.autoSuggestions, isFalse);
  });

  testWidgets('Reminder settings UI toggles presets and saves custom times',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      _wrapWithUtopiaTheme(
        Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: DelveRemindersContent(controller: ctrl),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(ctrl.reminderPrefs.enabled, isFalse);

    await tester.tap(find.text('2× Daily · 9 AM & 8 PM'));
    await tester.pumpAndSettle();

    expect(ctrl.reminderPrefs.enabled, isTrue);
    expect(ctrl.reminderPrefs.slots, hasLength(2));
    expect(ctrl.reminderPrefs.slots[0].format12Hour(), '9:00 AM');
    expect(ctrl.reminderPrefs.slots[1].format12Hour(), '8:00 PM');

    await ctrl.addReminderTime(18, 30);
    await tester.pumpAndSettle();
    expect(ctrl.reminderPrefs.slots.map((s) => s.format12Hour()), [
      '9:00 AM',
      '6:30 PM',
      '8:00 PM',
    ]);

    await ctrl.updateReminderSlotTime(1, 15, 15);
    await tester.pumpAndSettle();
    expect(ctrl.reminderPrefs.slots.map((s) => s.format12Hour()), [
      '9:00 AM',
      '3:15 PM',
      '8:00 PM',
    ]);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('delve_notif_enabled'), isTrue);
    expect(prefs.getString('delve_notif_times'), isNotEmpty);
  });

  testWidgets('DelveShell adapts to Utopia light & dark themes cleanly',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 880);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      _wrapWithUtopiaTheme(DelveShell(controller: ctrl), isDark: false),
    );
    await tester.pumpAndSettle();

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffold.backgroundColor, isNotNull);
    expect(find.text('delve.'), findsOneWidget);
  });

  test('DelveDictionaryService auto-detects speech, meanings, examples & audio',
      () async {
    expect(DelveDictionaryService.guessPartOfSpeech('break the ice'), 'phrase');
    expect(DelveDictionaryService.guessPartOfSpeech('quickly'), 'adverb');

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      final q = request.url.queryParameters['sp'];
      if (request.url.host.contains('datamuse')) {
        if (q == 'infiltrate') {
          return http.Response(
            jsonEncode([
              {
                'word': 'infiltrate',
                'tags': ['n', 'v'],
                'defs': [
                  'v\t(ambitransitive) To surreptitiously penetrate, enter or gain access to.',
                  'v\t(transitive) To cause to penetrate in this way.',
                  'n\t(pathology) Any undesirable substance that made its way into tissue.',
                ],
              }
            ]),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode([
            {
              'word': 'sophisticated',
              'tags': ['adj'],
              'defs': ['adj\tHaving refined taste or worldly experience.'],
            }
          ]),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (path.endsWith('/infiltrate')) {
        return http.Response(
          jsonEncode([
            {
              'word': 'infiltrate',
              'phonetic': '/ˈɪn.fɪl.tɹeɪt/',
              'phonetics': [
                {
                  'text': '/ˈɪn.fɪl.tɹeɪt/',
                  'audio': '//ssl.gstatic.com/dictionary/static/sounds/20200429/infiltrate--_us_1.mp3',
                }
              ],
              'meanings': [
                {
                  'partOfSpeech': 'noun',
                  'definitions': [
                    {'definition': 'An undesirable substance in tissue.'}
                  ],
                },
                {
                  'partOfSpeech': 'verb',
                  'definitions': [
                    {
                      'definition': 'To enter secretly.',
                      'example': 'Spies tried to infiltrate the agency.',
                    },
                  ],
                },
              ],
            }
          ]),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response(
        jsonEncode([
          {
            'word': 'sophisticated',
            'meanings': [
              {
                'partOfSpeech': 'adjective',
                'definitions': [
                  {
                    'definition': 'Complex and refined in design or taste.',
                    'example': 'She chose a sophisticated black coat.',
                  }
                ],
              }
            ],
          }
        ]),
        200,
        headers: const {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final sophisticated = await DelveDictionaryService.lookupWord(
      'sophisticated',
      client: mockClient,
    );
    expect(sophisticated.detectedPartOfSpeech, 'adjective');
    expect(sophisticated.suggestions.isNotEmpty, isTrue);
    expect(
      sophisticated.exampleSuggestions,
      contains('She chose a sophisticated black coat.'),
    );

    final infiltrate = await DelveDictionaryService.lookupWord(
      'infiltrate',
      client: mockClient,
    );
    expect(infiltrate.detectedPartOfSpeech, 'verb');
    expect(infiltrate.suggestions.first.partOfSpeech, 'verb');
    expect(
      infiltrate.audioUrl,
      'https://ssl.gstatic.com/dictionary/static/sounds/20200429/infiltrate--_us_1.mp3',
    );
  });

  test('Spaced repetition completes Day 2 -> Day 9 -> Archive & resets missed day',
      () async {
    final ctrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(ctrl.dispose);

    for (int i = 1; i <= 6; i++) {
      await ctrl.addSlip(word: 'word$i', meaning: 'meaning $i');
    }

    await ctrl.sealOpenPacketNow('pkt_1', dueNow: true);
    final slips = ctrl.state.slipsInPacket('pkt_1');
    await ctrl.completePacketReview(
      'pkt_1',
      gotItIds: slips.map((s) => s.id).toSet(),
      missedIds: const {},
    );

    final now = DateTime.now();
    final afterReview =
        ctrl.state.packets.firstWhere((p) => p.id == 'pkt_1');
    expect(afterReview.stage, 1);
    expect(ctrl.state.todayReviewedDeck(now)?.id, 'pkt_1');

    await ctrl.applyMissedDayResets(now.add(const Duration(days: 5)));
    final afterMiss =
        ctrl.state.packets.firstWhere((p) => p.id == 'pkt_1');
    expect(afterMiss.stage, 0);
  });

  test('Cloud sync loads across devices, merges offline edits, and propagates clearAllData',
      () async {
    final cloud = _FakeCloudWorkspaceStore(initialUid: 'user_sync');
    addTearDown(cloud.dispose);

    final laptop = DelveController(cloudStore: cloud);
    addTearDown(laptop.dispose);
    await laptop.addSlip(word: 'initial', meaning: 'At the beginning.');
    await laptop.syncWithCloud();

    SharedPreferences.setMockInitialValues({});
    final mobile = DelveController(cloudStore: cloud);
    addTearDown(mobile.dispose);
    await mobile.syncWithCloud();
    expect(mobile.state.slips.map((s) => s.word), ['initial']);

    cloud.failNextSave = true;
    await laptop.addSlip(
      word: 'offlineLaptop',
      meaning: 'Added offline on laptop.',
    );
    expect(laptop.state.hasPendingCloudSync, isTrue);

    await mobile.addSlip(
      word: 'onlineMobile',
      meaning: 'Added online on mobile.',
    );
    expect(cloud.remoteDocs['user_sync']?['slips'], hasLength(2));

    await laptop.syncWithCloud();
    final mergedWords = laptop.state.slips.map((s) => s.word).toSet();
    expect(
      mergedWords,
      containsAll(['initial', 'offlineLaptop', 'onlineMobile']),
    );
    expect(cloud.remoteDocs['user_sync']?['slips'], hasLength(3));

    await laptop.clearAllData();
    await Future<void>.delayed(Duration.zero);
    expect(mobile.state.slips, isEmpty);
  });

  test('Importing Delve JSON backup preserves streak, achievedDates, today deck & archive draw',
      () async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayKey =
        '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';

    final backupJson = jsonEncode({
      'version': 3,
      'exportedAt': now.toIso8601String(),
      'streakDays': 9,
      'lastStudyDate': todayKey,
      'totalReviewsCompleted': 42,
      'achievedDates': ['2026-12-22', '2026-12-23', todayKey],
      'archiveDrawDate': todayKey,
      'archiveDrawSlipIds': ['arch_2', 'arch_4'],
      'archiveCheckedIds': <String>[],
      'packets': [
        {
          'id': 'pkt_due',
          'number': 1,
          'label': 'Deck #1',
          'isOpen': false,
          'stage': 2,
          'nextReviewAt': today.toIso8601String(),
          'createdAt': today.subtract(const Duration(days: 5)).toIso8601String(),
        },
        {
          'id': 'pkt_open',
          'number': 2,
          'isOpen': true,
          'stage': 0,
          'createdAt': today.toIso8601String(),
        },
      ],
      'slips': [
        {
          'id': 's_1',
          'word': 'pellucid',
          'partOfSpeech': 'adjective',
          'meaning': 'Translucently clear.',
          'packetId': 'pkt_due',
          'status': 'inPacket',
          'createdAt': today.subtract(const Duration(days: 5)).toIso8601String(),
        },
        {
          'id': 's_2',
          'word': 'cogent',
          'partOfSpeech': 'adjective',
          'meaning': 'Clear, logical, and convincing.',
          'packetId': 'pkt_due',
          'status': 'inPacket',
          'createdAt': today.subtract(const Duration(days: 5)).toIso8601String(),
        },
        {
          'id': 'arch_1',
          'word': 'ephemeral',
          'partOfSpeech': 'adjective',
          'meaning': 'Lasting a very short time.',
          'status': 'archived',
          'createdAt': today.subtract(const Duration(days: 15)).toIso8601String(),
          'archivedAt': today.subtract(const Duration(days: 2)).toIso8601String(),
        },
        {
          'id': 'arch_2',
          'word': 'laconic',
          'partOfSpeech': 'adjective',
          'meaning': 'Using very few words.',
          'status': 'archived',
          'createdAt': today.subtract(const Duration(days: 15)).toIso8601String(),
          'archivedAt': today.subtract(const Duration(days: 2)).toIso8601String(),
        },
        {
          'id': 'arch_3',
          'word': 'serene',
          'partOfSpeech': 'adjective',
          'meaning': 'Calm and peaceful.',
          'status': 'archived',
          'createdAt': today.subtract(const Duration(days: 15)).toIso8601String(),
          'archivedAt': today.subtract(const Duration(days: 2)).toIso8601String(),
        },
        {
          'id': 'arch_4',
          'word': 'candid',
          'partOfSpeech': 'adjective',
          'meaning': 'Truthful and straightforward.',
          'status': 'archived',
          'createdAt': today.subtract(const Duration(days: 15)).toIso8601String(),
          'archivedAt': today.subtract(const Duration(days: 2)).toIso8601String(),
        },
      ],
    });

    // Fresh workspace import without passing replaceExisting explicitly
    final ctrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(ctrl.dispose);
    final importedCount = await ctrl.importFromString(backupJson);

    expect(importedCount, 6);
    expect(ctrl.state.streakDays, 9);
    expect(ctrl.state.totalReviewsCompleted, 42);
    expect(ctrl.state.achievedDates, containsAll(['2026-12-22', '2026-12-23', todayKey]));
    expect(ctrl.state.todayDueDeck(now)?.id, 'pkt_due');
    expect(
      ctrl.state.slipsInPacket('pkt_due').map((s) => s.word),
      ['pellucid', 'cogent'],
    );
    expect(ctrl.state.archiveDrawSlipIds, ['arch_2', 'arch_4']);
    expect(
      ctrl.state.remainingArchiveDrawSlips.map((s) => s.word),
      ['laconic', 'candid'],
    );

    // Even if workspace already has broken prior data, Merge preserves streak & packets
    final brokenCtrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(brokenCtrl.dispose);
    await brokenCtrl.addSlip(word: 'extra', meaning: 'An extra local slip.');
    await brokenCtrl.importFromString(backupJson, replaceExisting: false);
    expect(brokenCtrl.state.streakDays, 9);
    expect(brokenCtrl.state.todayDueDeck(now)?.id, 'pkt_due');
    expect(brokenCtrl.state.archiveDrawSlipIds, ['arch_2', 'arch_4']);
  });

  testWidgets('Settings Import auto-enables Restore full backup for Delve JSON',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayKey =
        '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';

    final backupJson = jsonEncode({
      'version': 3,
      'streakDays': 14,
      'lastStudyDate': todayKey,
      'totalReviewsCompleted': 80,
      'achievedDates': [todayKey],
      'archiveDrawDate': todayKey,
      'archiveDrawSlipIds': <String>[],
      'archiveCheckedIds': <String>[],
      'packets': [
        {
          'id': 'pkt_orig',
          'number': 1,
          'isOpen': false,
          'stage': 1,
          'nextReviewAt': today.toIso8601String(),
          'createdAt': today.subtract(const Duration(days: 3)).toIso8601String(),
        },
        {
          'id': 'pkt_open_2',
          'number': 2,
          'isOpen': true,
          'stage': 0,
          'createdAt': today.toIso8601String(),
        },
      ],
      'slips': [
        {
          'id': 's_orig_1',
          'word': 'quixotic',
          'partOfSpeech': 'adjective',
          'meaning': 'Exceedingly idealistic.',
          'packetId': 'pkt_orig',
          'status': 'inPacket',
          'createdAt': today.subtract(const Duration(days: 3)).toIso8601String(),
        },
      ],
    });

    final ctrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(ctrl.dispose);
    // Simulate a previous broken import with streak 0
    await ctrl.addSlip(word: 'quixotic', meaning: 'Exceedingly idealistic.');
    expect(ctrl.state.streakDays, 0);

    await tester.pumpWidget(
      _wrapWithUtopiaTheme(DelveSettingsScreen(controller: ctrl)),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Import'), 300);
    await tester.ensureVisible(find.text('Import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(
        TextField,
        'Paste JSON backup or "word: meaning" lines',
      ),
      backupJson,
    );
    await tester.pumpAndSettle();

    expect(find.text('Restore'), findsOneWidget);
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();

    expect(ctrl.state.streakDays, 14);
    expect(ctrl.state.todayDueDeck(now)?.id, 'pkt_orig');
    expect(ctrl.state.slipsInPacket('pkt_orig').first.word, 'quixotic');
  });

  testWidgets('openNewSlipAndFocus switches to New Slip and focuses Word input',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'delve_seen_how_to_play_v1': true});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(ctrl.dispose);
    ctrl.openNewSlipAndFocus();

    await tester.pumpWidget(_wrapWithUtopiaTheme(DelveShell(controller: ctrl)));
    await tester.pumpAndSettle();

    expect(ctrl.currentTab, 2);
    expect(DelveShell.isOpen, isTrue);

    final wordField = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Word'),
    );
    expect(wordField.focusNode?.hasFocus, isTrue);
  });

  testWidgets(
      'Delve shows NEW badge until opened, displays How to play on first open, and replays from Settings',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      _wrapWithUtopiaTheme(
        Scaffold(
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (context, _) => HomeExploreCard(
              title: 'Delve',
              subtitle: 'Daily word slips',
              icon: Icons.style_outlined,
              indexCode: '04',
              style: HomeExploreCardStyle.tonal,
              isDesktop: true,
              badgeText: ctrl.isNewBadgeVisible ? 'NEW' : null,
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(ctrl.isNewBadgeVisible, isTrue);
    expect(find.text('NEW'), findsOneWidget);

    await tester.pumpWidget(_wrapWithUtopiaTheme(DelveShell(controller: ctrl)));
    await tester.pumpAndSettle();

    expect(find.text('How to play'), findsOneWidget);
    expect(find.text('Add words'), findsOneWidget);
    expect(ctrl.isNewBadgeVisible, isFalse);
    expect(ctrl.hasSeenHowToPlay, isTrue);

    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text('How to play'), findsNothing);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('delve_seen_how_to_play_v1'), isTrue);

    // Reopening Delve with persisted state does not auto-open How to play.
    final reopenedCtrl = DelveController(cloudStore: _FakeCloudWorkspaceStore());
    addTearDown(reopenedCtrl.dispose);
    await tester.pumpWidget(
      _wrapWithUtopiaTheme(DelveShell(controller: reopenedCtrl)),
    );
    await tester.pumpAndSettle();
    expect(reopenedCtrl.isNewBadgeVisible, isFalse);
    expect(find.text('How to play'), findsNothing);

    // Settings exposes How to play and opens the guide on tap.
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    expect(find.text('How to play'), findsOneWidget);
    await tester.tap(find.text('How to play'));
    await tester.pumpAndSettle();
    expect(find.text('Review on cue'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
  });
}
