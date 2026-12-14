import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/services/google_icon_service.dart';
import 'package:utopia_app/widgets/google_icon_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  const sampleSvg =
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path fill="currentColor" d="M12 2L2 22h20z"/></svg>';

  MockClient buildMockClient() {
    return MockClient((request) async {
      final path = request.url.path;
      if (path == '/collection') {
        return http.Response(
          jsonEncode({
            'prefix': 'material-symbols',
            'categories': {
              'Actions': [
                'rocket-launch-outline-rounded',
                'rocket-launch-rounded',
                'rocket-launch',
                'science-outline-rounded',
              ],
              'Social': [
                'school-outline-rounded',
                'school-rounded',
              ],
            },
          }),
          200,
        );
      }
      if (path == '/search') {
        return http.Response(
          jsonEncode({
            'icons': [
              'material-symbols:rocket-launch',
              'material-symbols:rocket-launch-outline',
              'material-symbols:rocket-launch-outline-rounded',
              'material-symbols:rocket-launch-rounded',
              'material-symbols:rocket-outline-sharp',
              'material-symbols:biotech-rounded',
            ],
          }),
          200,
        );
      }
      if (path.endsWith('.svg')) {
        return http.Response(sampleSvg, 200);
      }
      return http.Response('Not found', 404);
    });
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('GoogleIconService searches online, deduplicates styles, and fetches/caches SVG', () async {
    final service = GoogleIconService.testable(client: buildMockClient());

    final roundedResults = await service.searchIcons(
      'rocket',
      style: GoogleIconStyle.rounded,
    );
    expect(roundedResults.length, 3);
    expect(
      roundedResults.map((e) => e.iconId),
      contains('material-symbols:rocket-launch-outline-rounded'),
    );

    final filledResults = await service.searchIcons(
      'rocket',
      style: GoogleIconStyle.filled,
    );
    expect(
      filledResults.map((e) => e.iconId),
      contains('material-symbols:rocket-launch'),
    );

    final svg = await service.getOrFetchSvg('material-symbols:biotech-rounded');
    expect(svg, contains('<svg'));
    expect(
      service.getCachedSvgSync('material-symbols:biotech-rounded'),
      contains('<svg'),
    );
  });

  testWidgets('GoogleIconPickerSheet browses online categories, searches, picks icon, and OnlineGoogleIcon renders SVG', (tester) async {
    await tester.binding.setSurfaceSize(const Size(760, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final service = GoogleIconService.testable(client: buildMockClient());
    String? pickedResult;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async {
                  pickedResult = await showGoogleIconPicker(
                    context,
                    itemKey: GoogleIconService.keyExploreAcademics,
                    itemLabel: 'Academics',
                    service: service,
                  );
                },
                child: const Text('Pick Icon'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Pick Icon'));
    await tester.pumpAndSettle();

    expect(find.text('Google Icons'), findsOneWidget);
    expect(find.text('Actions'), findsOneWidget);
    expect(find.text('Social'), findsOneWidget);
    expect(find.text('science'), findsOneWidget);

    // Search online
    await tester.enterText(
      find.widgetWithText(
        TextField,
        'Search any Google icon (e.g. atom, flask, robot)...',
      ),
      'rocket',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(find.text('biotech'), findsOneWidget);
    expect(find.byType(SvgPicture), findsWidgets);

    // Pick biotech
    await tester.tap(find.text('biotech'));
    await tester.pumpAndSettle();

    expect(pickedResult, 'material-symbols:biotech-rounded');
    expect(
      service.customIconsNotifier.value[GoogleIconService.keyExploreAcademics],
      'material-symbols:biotech-rounded',
    );

    // Verify OnlineGoogleIcon renders the SVG directly
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OnlineGoogleIcon(
            iconId: pickedResult,
            fallbackIcon: Icons.menu_book_rounded,
            service: service,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SvgPicture), findsOneWidget);
  });
}
