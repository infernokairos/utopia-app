import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/models/academic_resource_model.dart';
import 'package:utopia_app/screens/academics_screen.dart';
import 'package:utopia_app/services/do_you_know_service.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';
import 'package:utopia_app/widgets/do_you_know_box.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    DoYouKnowService.instance.resetForTesting();
  });

  ThemeData buildTestTheme() {
    final cs = M3ThemeFactory.createColorScheme(
      seedColor: M3ThemeFactory.monochromeSeed,
      isDark: true,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      scaffoldBackgroundColor: cs.surfaceContainerLowest,
    );
  }

  group('DoYouKnowBox', () {
    testWidgets('renders tips, cycles through tips, and triggers quick action',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await DoYouKnowService.instance.load();

      var actionTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: Scaffold(
            body: DoYouKnowBox(
              sectionId: 'attendance',
              tips: [
                DoYouKnowTip(
                  title: 'Simulate skips with What-If',
                  description: 'Preview percentage changes before skipping.',
                  actionLabel: 'Try What-If',
                  onAction: () => actionTapped = true,
                ),
                const DoYouKnowTip(
                  title: 'Switch UI anytime',
                  description: 'Choose Minimal or Classic from the menu.',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DO YOU KNOW · 1/2'), findsOneWidget);
      expect(find.text('Simulate skips with What-If'), findsOneWidget);
      expect(find.text('Try What-If'), findsOneWidget);

      await tester.tap(find.text('Try What-If'));
      await tester.pump();
      expect(actionTapped, isTrue);

      await tester.tap(find.text('Next →'));
      await tester.pumpAndSettle();

      expect(find.text('Switch UI anytime'), findsOneWidget);
    });

    testWidgets(
        'close button hides only that section for the session, leaving others visible',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await DoYouKnowService.instance.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: Scaffold(
            body: Column(
              children: const [
                DoYouKnowBox(
                  sectionId: 'people',
                  tips: [
                    DoYouKnowTip(
                      title: 'People tip',
                      description: 'Long-press to peek.',
                    ),
                  ],
                ),
                DoYouKnowBox(
                  sectionId: 'academics',
                  tips: [
                    DoYouKnowTip(
                      title: 'Academics tip',
                      description: 'Toggle All Sem in search.',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('People tip'), findsOneWidget);
      expect(find.text('Academics tip'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close_rounded).first);
      await tester.pumpAndSettle();

      expect(find.text('People tip'), findsNothing);
      expect(find.text('Academics tip'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getBool(DoYouKnowService.permanentlyDisabledPrefKey),
        isNot(true),
      );
    });

    testWidgets(
        'choosing Don\'t show again permanently disables the feature across all screens and restarts',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await DoYouKnowService.instance.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: Scaffold(
            body: Column(
              children: const [
                DoYouKnowBox(
                  sectionId: 'attendance',
                  tips: [
                    DoYouKnowTip(
                      title: 'Attendance tip',
                      description: 'Use What-If.',
                    ),
                  ],
                ),
                DoYouKnowBox(
                  sectionId: 'academics',
                  tips: [
                    DoYouKnowTip(
                      title: 'Academics tip',
                      description: 'Download offline.',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text("Don't show again"), findsNWidgets(2));

      await tester.tap(find.text("Don't show again").first);
      await tester.pumpAndSettle();

      expect(find.text('DO YOU KNOW'), findsNothing);
      expect(find.text('Attendance tip'), findsNothing);
      expect(find.text('Academics tip'), findsNothing);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getBool(DoYouKnowService.permanentlyDisabledPrefKey),
        isTrue,
      );

      // Simulate cold app restart reading persisted SharedPreferences.
      DoYouKnowService.instance.resetForTesting();
      await DoYouKnowService.instance.load();
      expect(DoYouKnowService.instance.isPermanentlyDisabled, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: const Scaffold(
            body: DoYouKnowBox(
              sectionId: 'people',
              tips: [
                DoYouKnowTip(
                  title: 'Should stay hidden forever',
                  description: 'Never shown again.',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DO YOU KNOW'), findsNothing);
      expect(find.text('Should stay hidden forever'), findsNothing);
    });

    testWidgets(
        'renders inside AcademicsScreen with interactive tip and hides permanently on Don\'t show again',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await DoYouKnowService.instance.load();

      final now = DateTime(2026, 12, 24);
      final resources = [
        AcademicResource(
          id: 'res_1',
          universityId: 'default',
          branch: 'CSE',
          semester: 1,
          title: 'OS Notes',
          description: '',
          subject: 'OS',
          type: AcademicResourceType.text,
          tags: const ['Notes'],
          uploaderUid: 'u1',
          uploaderName: 'Alice',
          createdAt: now,
          updatedAt: now,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: AcademicsScreen(
            initialOfflineOverride: false,
            initialBranchOverride: 'CSE',
            initialSemesterOverride: 1,
            initialResourcesOverride: resources,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DO YOU KNOW · 1/4'), findsOneWidget);
      expect(find.text('Search all semesters at once'), findsOneWidget);

      await tester.tap(find.text('All Sem'));
      await tester.pumpAndSettle();
      expect(find.text('All Sem'), findsWidgets);

      await tester.tap(find.text("Don't show again"));
      await tester.pumpAndSettle();
      expect(find.text('DO YOU KNOW · 1/4'), findsNothing);
    });

    testWidgets('resetForSelf restores visibility and clears persisted opt-out',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        DoYouKnowService.permanentlyDisabledPrefKey: true,
      });
      await DoYouKnowService.instance.load();
      expect(DoYouKnowService.instance.isPermanentlyDisabled, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: const Scaffold(
            body: DoYouKnowBox(
              sectionId: 'home',
              tips: [
                DoYouKnowTip(
                  title: 'Restored tip',
                  description: 'Visible again for superuser self-testing.',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Restored tip'), findsNothing);

      await DoYouKnowService.instance.resetForSelf();
      await tester.pumpAndSettle();

      expect(DoYouKnowService.instance.isPermanentlyDisabled, isFalse);
      expect(find.text('DO YOU KNOW'), findsOneWidget);
      expect(find.text('Restored tip'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getBool(DoYouKnowService.permanentlyDisabledPrefKey),
        isNull,
      );
    });
  });
}
