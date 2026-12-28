import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/services/account_deletion_service.dart';
import 'package:utopia_app/services/appearance_prefs.dart';
import 'package:utopia_app/widgets/delete_account_dialog.dart';
import 'package:utopia_app/widgets/home_attendance_cards.dart';

Widget _wrapTestApp(Widget child) {
  final cs = ColorScheme.fromSeed(
    seedColor: const Color(0xFFD0BCFF),
    brightness: Brightness.dark,
  );
  return MaterialApp(
    theme: ThemeData(useMaterial3: true, colorScheme: cs),
    home: Scaffold(body: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('AccountDeletionService helpers', () {
    test('extractRocketStoragePaths parses Supabase rockets bucket URLs cleanly', () {
      final paths = AccountDeletionService.extractRocketStoragePaths([
        'assets/voices/sample_1.wav',
        'https://xyz.supabase.co/storage/v1/object/public/rockets/uid123/chunk_0.mp3',
        'https://xyz.supabase.co/storage/v1/object/public/rockets/uid123/my%20audio.wav?download=1',
        '',
        null,
        'https://res.cloudinary.com/demo/raw/upload/test.mp3',
      ]);

      expect(paths, [
        'uid123/chunk_0.mp3',
        'uid123/my audio.wav',
      ]);
    });

    test('HomeAttendancePrefs.reset restores defaults and clears snapshot', () async {
      SharedPreferences.setMockInitialValues({
        HomeAttendancePrefs.variantKey: HomeAttendanceVariant.editorialSplit.storageKey,
        HomeAttendancePrefs.colorByPctKey: false,
        HomeAttendancePrefs.cachedSnapshotKey: '{"isConnected":true,"overallPercentage":82.5}',
      });

      await HomeAttendancePrefs.load(force: true);
      expect(HomeAttendancePrefs.variantNotifier.value, HomeAttendanceVariant.editorialSplit);
      expect(HomeAttendancePrefs.colorByPercentageNotifier.value, isFalse);
      expect(HomeAttendancePrefs.cachedSnapshot, isNotNull);

      await HomeAttendancePrefs.reset();
      expect(HomeAttendancePrefs.variantNotifier.value, HomeAttendanceVariant.gyroShip);
      expect(HomeAttendancePrefs.colorByPercentageNotifier.value, isTrue);
      expect(HomeAttendancePrefs.cachedSnapshot, isNull);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(HomeAttendancePrefs.variantKey), isNull);
      expect(prefs.getBool(HomeAttendancePrefs.colorByPctKey), isNull);
      expect(prefs.getString(HomeAttendancePrefs.cachedSnapshotKey), isNull);
    });

    test('AppearancePrefs.resetAll restores default typography & styles', () async {
      SharedPreferences.setMockInitialValues({
        'appearance_font_style': 'technical',
        'appearance_wordmark_style': 'minimalDot',
      });

      await AppearancePrefs.load(force: true);
      expect(AppearancePrefs.fontStyleNotifier.value, UtopiaFontStyle.technical);

      await AppearancePrefs.resetAll();
      expect(AppearancePrefs.fontStyleNotifier.value, UtopiaFontStyle.geometric);
      expect(AppearancePrefs.wordmarkStyleNotifier.value, HomeWordmarkStyle.classicLeaf);
    });

    test('debugDeleteAccountOverride intercepts deleteCurrentAccount', () async {
      var called = false;
      AccountDeletionService.debugDeleteAccountOverride = () async {
        called = true;
      };
      addTearDown(() => AccountDeletionService.debugDeleteAccountOverride = null);

      await AccountDeletionService.instance.deleteCurrentAccount();
      expect(called, isTrue);
    });
  });

  group('DeleteAccountDialog widget behavior', () {
    testWidgets('requires typing DELETE before enabling confirmation button', (tester) async {
      var deleted = false;
      bool? dialogResult;

      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                dialogResult = await DeleteAccountDialog.show(
                  context,
                  onConfirmDelete: () async {
                    deleted = true;
                  },
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Delete Account?'), findsOneWidget);
      expect(find.text('Type DELETE to confirm'), findsOneWidget);

      final deleteButton = find.widgetWithText(FilledButton, 'Delete all');
      expect(tester.widget<FilledButton>(deleteButton).onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'del');
      await tester.pump();
      expect(tester.widget<FilledButton>(deleteButton).onPressed, isNull);
      expect(deleted, isFalse);

      await tester.enterText(find.byType(TextField), 'delete');
      await tester.pump();
      expect(tester.widget<FilledButton>(deleteButton).onPressed, isNotNull);

      await tester.tap(deleteButton);
      await tester.pumpAndSettle();

      expect(deleted, isTrue);
      expect(dialogResult, isTrue);
    });

    testWidgets('displays error inline and allows retry if deletion fails', (tester) async {
      var attempts = 0;

      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                DeleteAccountDialog.show(
                  context,
                  onConfirmDelete: () async {
                    attempts++;
                    if (attempts == 1) {
                      throw const AccountDeletionException('Network unavailable.');
                    }
                  },
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'DELETE');
      await tester.pump();

      await tester.tap(find.widgetWithText(FilledButton, 'Delete all'));
      await tester.pumpAndSettle();

      expect(find.text('Network unavailable.'), findsOneWidget);
      expect(find.text('Delete Account?'), findsOneWidget);
      expect(attempts, 1);

      await tester.tap(find.widgetWithText(FilledButton, 'Delete all'));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(find.text('Delete Account?'), findsNothing);
    });

    testWidgets('locks dialog while deletion is in progress', (tester) async {
      final completer = Completer<void>();

      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                DeleteAccountDialog.show(
                  context,
                  onConfirmDelete: () => completer.future,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'DELETE');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete all'));
      await tester.pump();

      final cancelButton = find.widgetWithText(OutlinedButton, 'Cancel');
      expect(tester.widget<OutlinedButton>(cancelButton).onPressed, isNull);

      completer.complete();
      await tester.pumpAndSettle();
      expect(find.text('Delete Account?'), findsNothing);
    });
  });
}
