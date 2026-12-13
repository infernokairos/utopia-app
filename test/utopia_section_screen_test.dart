import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/screens/utopia_section_screen.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets(
    'UtopiaSectionScreen excludes moderation, super, and admin controls',
    (tester) async {
      final cs = M3ThemeFactory.createColorScheme(
        seedColor: M3ThemeFactory.monochromeSeed,
        isDark: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: cs,
            scaffoldBackgroundColor: cs.surfaceContainerLowest,
          ),
          home: const UtopiaSectionScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Check for updates'), findsOneWidget);
      expect(find.text('Report bugs & suggestions'), findsOneWidget);
      expect(find.text('Legal & policies'), findsOneWidget);

      expect(find.text('Become moderator'), findsNothing);
      expect(find.text('Super controls'), findsNothing);
      expect(find.text('Admin controls'), findsNothing);
    },
  );
}
