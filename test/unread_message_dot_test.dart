import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/services/appearance_prefs.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';
import 'package:utopia_app/widgets/home_explore_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  Finder findCircularDotWithColor(Color color) {
    return find.byWidgetPredicate((widget) {
      if (widget is! Container) return false;
      final decoration = widget.decoration;
      if (decoration is! BoxDecoration) return false;
      return decoration.shape == BoxShape.circle && decoration.color == color;
    });
  }

  group('Unread message red dot indicator', () {
    testWidgets(
      'HomeExploreCard renders fixed red dot across all styles in dark and light themes',
      (tester) async {
        for (final brightness in [Brightness.light, Brightness.dark]) {
          final colorScheme = ColorScheme.fromSeed(
            seedColor: Colors.teal,
            brightness: brightness,
          );
          for (final style in HomeExploreCardStyle.values) {
            for (final isDesktop in [false, true]) {
              await tester.pumpWidget(
                MaterialApp(
                  theme: ThemeData(colorScheme: colorScheme, useMaterial3: true),
                  home: Scaffold(
                    body: SizedBox(
                      width: 240,
                      height: 180,
                      child: HomeExploreCard(
                        title: 'Campus Chat',
                        subtitle: 'New messages',
                        icon: Icons.forum_outlined,
                        indexCode: '01',
                        style: style,
                        isDesktop: isDesktop,
                        showBadge: true,
                        badgeColor: kUnreadMessageDotColor,
                        onTap: () {},
                      ),
                    ),
                  ),
                ),
              );

              expect(
                findCircularDotWithColor(kUnreadMessageDotColor),
                findsOneWidget,
                reason:
                    'Expected red dot for style=$style, isDesktop=$isDesktop, brightness=$brightness',
              );
              expect(
                findCircularDotWithColor(colorScheme.primary),
                findsNothing,
                reason:
                    'Should not use accent primary color for message dot ($style, $brightness)',
              );
            }
          }
        }
      },
    );

    testWidgets(
      'HomeExploreCard keeps accent color dot when badgeColor is omitted',
      (tester) async {
        final colorScheme = ColorScheme.fromSeed(
          seedColor: Colors.indigo,
          brightness: Brightness.dark,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(colorScheme: colorScheme, useMaterial3: true),
            home: Scaffold(
              body: SizedBox(
                width: 220,
                height: 180,
                child: HomeExploreCard(
                  title: 'Delve',
                  subtitle: '1 due today',
                  icon: Icons.style_outlined,
                  indexCode: '04',
                  style: HomeExploreCardStyle.tonal,
                  showBadge: true,
                  onTap: () {},
                ),
              ),
            ),
          ),
        );

        expect(findCircularDotWithColor(colorScheme.primary), findsOneWidget);
        expect(
          findCircularDotWithColor(kUnreadMessageDotColor),
          findsNothing,
        );
      },
    );
  });
}
