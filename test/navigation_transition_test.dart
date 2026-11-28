import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';
import 'package:utopia_app/widgets/app_motion.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Intuitive forward & back route transitions', () {
    test('buildForwardRoute returns a MaterialPageRoute', () {
      final route = buildForwardRoute<void>(const SizedBox());
      expect(route, isA<MaterialPageRoute<void>>());
    });

    test('M3ThemeFactory configures directional & predictive back transitions', () {
      final cs = M3ThemeFactory.createColorScheme(
        seedColor: M3ThemeFactory.monochromeSeed,
        isDark: true,
      );
      final transitions = M3ThemeFactory.createPageTransitionsTheme(cs);
      final builders = transitions.builders;

      expect(
        builders[TargetPlatform.android],
        isA<PredictiveBackPageTransitionsBuilder>(),
      );
      expect(
        builders[TargetPlatform.iOS],
        isA<CupertinoPageTransitionsBuilder>(),
      );
      expect(
        builders[TargetPlatform.macOS],
        isA<CupertinoPageTransitionsBuilder>(),
      );
      expect(
        builders[TargetPlatform.windows],
        isA<FadeForwardsPageTransitionsBuilder>(),
      );
      expect(
        builders[TargetPlatform.linux],
        isA<FadeForwardsPageTransitionsBuilder>(),
      );
    });

    testWidgets('pushing and popping buildForwardRoute cleanly returns to home',
        (tester) async {
      final cs = M3ThemeFactory.createColorScheme(
        seedColor: M3ThemeFactory.monochromeSeed,
        isDark: true,
      );
      final theme = ThemeData(
        useMaterial3: true,
        colorScheme: cs,
        scaffoldBackgroundColor: cs.surfaceContainerLowest,
        pageTransitionsTheme: M3ThemeFactory.createPageTransitionsTheme(cs),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      buildForwardRoute<void>(
                        Scaffold(
                          appBar: AppBar(title: const Text('Academics')),
                          body: const Center(child: Text('Academics Body')),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open Academics'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Academics'));
      await tester.pumpAndSettle();
      expect(find.text('Academics Body'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Open Academics'), findsOneWidget);
      expect(find.text('Academics Body'), findsNothing);
    });
  });
}
