import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/widgets/post_login_handoff.dart';

Widget _buildHomeHarness({
  required GlobalKey targetKey,
  required ValueNotifier<bool> hideTarget,
  required bool active,
  VoidCallback? onRevealTarget,
  VoidCallback? onCompleted,
}) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFFD0BCFF),
    brightness: Brightness.dark,
  );
  return MaterialApp(
    theme: ThemeData(useMaterial3: true, colorScheme: scheme),
    home: PostLoginHandoff(
      active: active,
      targetKey: targetKey,
      onRevealTarget: onRevealTarget,
      onCompleted: onCompleted,
      child: Scaffold(
        backgroundColor: scheme.surfaceContainerLowest,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
            child: Align(
              alignment: Alignment.topLeft,
              child: ValueListenableBuilder<bool>(
                valueListenable: hideTarget,
                builder: (context, hidden, child) {
                  return Opacity(opacity: hidden ? 0.0 : 1.0, child: child);
                },
                child: Text.rich(
                  key: targetKey,
                  TextSpan(
                    text: 'utopia',
                    style: GoogleFonts.inter(
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1.2,
                      color: scheme.onSurface,
                    ),
                    children: [
                      TextSpan(
                        text: '.',
                        style: TextStyle(color: scheme.primary),
                      ),
                    ],
                  ),
                  maxLines: 1,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('PostLoginHandoff', () {
    testWidgets(
      'starts blank, types centered halfway to top, then merges onto target rect',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1.0;

        final targetKey = GlobalKey();
        final hideTarget = ValueNotifier<bool>(true);
        var revealed = false;
        var completed = false;

        await tester.pumpWidget(
          _buildHomeHarness(
            targetKey: targetKey,
            hideTarget: hideTarget,
            active: true,
            onRevealTarget: () {
              revealed = true;
              hideTarget.value = false;
            },
            onCompleted: () => completed = true,
          ),
        );

        // Initial blank frame: only the underlying hidden target exists.
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('utopia.'), findsOneWidget);
        expect(revealed, isFalse);
        expect(completed, isFalse);

        // Mid-typing (~700ms): floating typed wordmark is centered in upper half.
        await tester.pump(const Duration(milliseconds: 600));
        final wordmarksMidType = tester.widgetList<RichText>(
          find.byType(RichText),
        );
        expect(wordmarksMidType.length, greaterThanOrEqualTo(2));
        for (final rt in wordmarksMidType) {
          expect(rt.text.style?.decoration, isNot(TextDecoration.underline));
        }

        // Finish typing phase (1350ms total > 1320ms): wordmark settled upper-center.
        await tester.pump(const Duration(milliseconds: 650));
        final targetBox =
            targetKey.currentContext!.findRenderObject()! as RenderBox;
        final targetOrigin = targetBox.localToGlobal(Offset.zero);

        final floatingFinder = find.byKey(
          const ValueKey<String>('post_login_handoff_wordmark'),
        );
        final floatingStart = tester.widget<Positioned>(floatingFinder);

        // Horizontally centered and upper half (~25% of height, near y = 200).
        expect(
          floatingStart.left!,
          closeTo((400 - targetBox.size.width * 1.28) / 2, 4.0),
        );
        expect(floatingStart.top!, lessThan(260));
        expect(floatingStart.top!, greaterThan(targetOrigin.dy + 40));

        // Mid-drag (~320ms into 660ms merge): floating wordmark moved toward targetOrigin.
        await tester.pump(const Duration(milliseconds: 320));
        final midDragPositioned = tester.widget<Positioned>(floatingFinder);
        expect(midDragPositioned.left!, lessThan(floatingStart.left!));
        expect(midDragPositioned.top!, lessThan(floatingStart.top!));
        expect(midDragPositioned.left!, greaterThan(targetOrigin.dx));
        expect(midDragPositioned.top!, greaterThan(targetOrigin.dy));

        // Finish merge: target is revealed and handoff completes cleanly.
        await tester.pumpAndSettle();
        expect(revealed, isTrue);
        expect(completed, isTrue);
        expect(hideTarget.value, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('completes gracefully even if targetKey is never mounted', (
      tester,
    ) async {
      final unattachedKey = GlobalKey();
      var completed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: PostLoginHandoff(
            active: true,
            targetKey: unattachedKey,
            onCompleted: () => completed = true,
            child: const Scaffold(body: SizedBox.shrink()),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pumpAndSettle();

      expect(completed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('does not block or render overlay when inactive', (tester) async {
      final targetKey = GlobalKey();
      final hideTarget = ValueNotifier<bool>(false);

      await tester.pumpWidget(
        _buildHomeHarness(
          targetKey: targetKey,
          hideTarget: hideTarget,
          active: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('utopia.'), findsOneWidget);
      expect(hideTarget.value, isFalse);
    });
  });
}
