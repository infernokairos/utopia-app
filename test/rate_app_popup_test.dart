import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/services/rate_app_service.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    RateAppService.instance.resetForTesting();
  });

  Widget buildHarness({
    required void Function(BuildContext) onContextReady,
  }) {
    final cs = M3ThemeFactory.createColorScheme(
      seedColor: M3ThemeFactory.monochromeSeed,
      isDark: true,
    );
    return MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: cs,
        scaffoldBackgroundColor: cs.surfaceContainerLowest,
      ),
      home: Builder(
        builder: (context) {
          onContextReady(context);
          return const Scaffold(body: SizedBox.shrink());
        },
      ),
    );
  }

  testWidgets('shows rate pop-up on 3rd open and handles Already rated', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    late BuildContext ctx;
    await tester.pumpWidget(buildHarness(onContextReady: (c) => ctx = c));

    // Open 1 & 2: below threshold
    expect(await RateAppService.instance.maybeShowRateDialog(ctx), isFalse);
    RateAppService.instance.resetForTesting(
      loaded: true,
      openCount: 1,
    );
    expect(await RateAppService.instance.maybeShowRateDialog(ctx), isFalse);

    // Open 3: threshold reached
    RateAppService.instance.resetForTesting(
      loaded: true,
      openCount: 2,
    );
    var shown = false;
    final future = RateAppService.instance
        .maybeShowRateDialog(ctx)
        .then((v) => shown = v);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Rate on Play Store'), findsOneWidget);
    expect(find.text('Already rated'), findsOneWidget);
    expect(find.text('Later'), findsOneWidget);
    expect(find.text("Don't show this again"), findsOneWidget);

    await tester.tap(find.text('Already rated'));
    await tester.pumpAndSettle();
    await future;

    expect(shown, isTrue);
    expect(RateAppService.instance.status, RateAppStatus.rated);
    expect(
      find.text(
        "Thanks for already rating UTOPIA! We really appreciate it.",
      ),
      findsOneWidget,
    );

    // Persisted reload should not show again
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(RateAppService.statusPrefKey), 'rated');
    RateAppService.instance.resetForTesting();
    expect(await RateAppService.instance.maybeShowRateDialog(ctx), isFalse);
  });

  testWidgets('Later button snoozes with greeting and reprompts after cooldown', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      RateAppService.openCountPrefKey: 3,
    });
    var fakeNow = DateTime(2026, 12, 27, 12, 0);
    RateAppService.instance.nowProvider = () => fakeNow;

    late BuildContext ctx;
    await tester.pumpWidget(buildHarness(onContextReady: (c) => ctx = c));

    final showFuture = RateAppService.instance.showRateDialog(ctx);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    final action = await showFuture;

    expect(action, RateAppAction.later);
    expect(RateAppService.instance.status, RateAppStatus.snoozed);
    expect(
      find.text("No worries — we'll catch up with you later!"),
      findsOneWidget,
    );

    // Simulate next launch 2 days later (still within 5-day cooldown)
    fakeNow = fakeNow.add(const Duration(days: 2));
    RateAppService.instance.resetForTesting();
    RateAppService.instance.nowProvider = () => fakeNow;
    expect(await RateAppService.instance.maybeShowRateDialog(ctx), isFalse);

    // Simulate launch 6 days later (past cooldown)
    fakeNow = fakeNow.add(const Duration(days: 4));
    RateAppService.instance.resetForTesting();
    RateAppService.instance.nowProvider = () => fakeNow;
    var reprompted = false;
    final repromptFuture = RateAppService.instance
        .maybeShowRateDialog(ctx)
        .then((v) => reprompted = v);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Rate on Play Store'), findsOneWidget);
    await tester.tap(find.text("Don't show this again"));
    await tester.pumpAndSettle();
    await repromptFuture;

    expect(reprompted, isTrue);
    expect(
      RateAppService.instance.status,
      RateAppStatus.permanentlyDismissed,
    );
  });

  testWidgets(
      'Rate on Play Store uses native In-App Review when available and greets thanks', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    var fallbackCalled = false;
    RateAppService.instance.inAppReviewOverride = () async => true;
    RateAppService.instance.storeLauncherOverride = () async {
      fallbackCalled = true;
      return true;
    };

    late BuildContext ctx;
    await tester.pumpWidget(buildHarness(onContextReady: (c) => ctx = c));

    final showFuture = RateAppService.instance.showRateDialog(ctx);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Rate on Play Store'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(fallbackCalled, isFalse);
    expect(RateAppService.instance.status, RateAppStatus.rated);
    expect(RateAppService.instance.pendingThanks, isFalse);
    expect(find.text('Back to UTOPIA'), findsOneWidget);

    await tester.tap(find.text('Back to UTOPIA'));
    await tester.pumpAndSettle();

    final action = await showFuture;
    expect(action, RateAppAction.rateNowInApp);
  });

  testWidgets(
      'Rate on Play Store greets thanks when returning from background', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    RateAppService.instance.inAppReviewOverride = () async => false;
    RateAppService.instance.storeLauncherOverride = () async => true;

    late BuildContext ctx;
    await tester.pumpWidget(buildHarness(onContextReady: (c) => ctx = c));

    final showFuture = RateAppService.instance.showRateDialog(ctx);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Rate on Play Store'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final action = await showFuture;

    expect(action, RateAppAction.rateNow);
    expect(RateAppService.instance.status, RateAppStatus.rated);
    expect(RateAppService.instance.pendingThanks, isTrue);

    // Simulate app going to background (Play Store opened) and resuming
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 2));
    // While in background, thanks dialog must wait
    expect(find.text('Back to UTOPIA'), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Back to UTOPIA'), findsOneWidget);
    expect(
      find.text(
        'Thanks for rating UTOPIA on Google Play! Your support helps more students find us.',
      ),
      findsOneWidget,
    );
    expect(RateAppService.instance.pendingThanks, isFalse);

    await tester.tap(find.text('Back to UTOPIA'));
    await tester.pumpAndSettle();
    expect(find.text('Back to UTOPIA'), findsNothing);
  });

  testWidgets(
      'Rate on Play Store greets thanks via fallback when app does not pause', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    RateAppService.instance.storeLauncherOverride = () async => true;
    RateAppService.instance.fallbackThanksDelay = const Duration(
      milliseconds: 100,
    );

    late BuildContext ctx;
    await tester.pumpWidget(buildHarness(onContextReady: (c) => ctx = c));

    final showFuture = RateAppService.instance.showRateDialog(ctx);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Rate on Play Store'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await showFuture;

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Back to UTOPIA'), findsOneWidget);
    await tester.tap(find.text('Back to UTOPIA'));
    await tester.pumpAndSettle();
  });

  testWidgets('resetForSelf clears permanent dismissal and arms next launch', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      RateAppService.statusPrefKey: 'dismissed',
      RateAppService.openCountPrefKey: 12,
    });
    late BuildContext ctx;
    await tester.pumpWidget(buildHarness(onContextReady: (c) => ctx = c));

    await RateAppService.instance.load();
    expect(
      RateAppService.instance.status,
      RateAppStatus.permanentlyDismissed,
    );
    expect(await RateAppService.instance.maybeShowRateDialog(ctx), isFalse);

    await RateAppService.instance.resetForSelf();
    expect(RateAppService.instance.status, RateAppStatus.eligible);
    expect(RateAppService.instance.forceNextPrompt, isTrue);

    var shown = false;
    final future = RateAppService.instance
        .maybeShowRateDialog(ctx)
        .then((v) => shown = v);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Rate on Play Store'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    await future;

    expect(shown, isTrue);
  });
}
