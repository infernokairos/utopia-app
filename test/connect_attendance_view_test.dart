import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/screens/attendance_screen.dart';
import 'package:utopia_app/widgets/connect_attendance_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
  });

  Widget buildHarness({
    required TextEditingController rollController,
    required TextEditingController passwordController,
    required String selectedCollege,
    required ValueChanged<String> onCollegeChanged,
    required VoidCallback onSubmit,
    Color seedColor = const Color(0xFF66DBA4),
    Brightness brightness = Brightness.dark,
  }) {
    final cs = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
    );
    return MaterialApp(
      theme: ThemeData(useMaterial3: true, colorScheme: cs),
      home: Scaffold(
        body: ConnectAttendanceView(
          rollController: rollController,
          passwordController: passwordController,
          selectedCollege: selectedCollege,
          onCollegeChanged: onCollegeChanged,
          onSubmit: onSubmit,
          enableAmbientAnimations: false,
        ),
      ),
    );
  }

  testWidgets('switches campus, strips whitespace in roll, and submits', (
    tester,
  ) async {
    final rollController = TextEditingController();
    final passwordController = TextEditingController();
    String college = 'aus';
    int submitCount = 0;

    addTearDown(() {
      rollController.dispose();
      passwordController.dispose();
    });

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          return buildHarness(
            rollController: rollController,
            passwordController: passwordController,
            selectedCollege: college,
            onCollegeChanged: (next) => setState(() => college = next),
            onSubmit: () => submitCount++,
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Connect Attendance'), findsOneWidget);
    expect(find.text('Roll number (e.g. 25B11XX000)'), findsOneWidget);

    // Switch campus to ACET
    await tester.tap(find.text('ACET'));
    await tester.pumpAndSettle();
    expect(college, 'acet');
    expect(find.text('Roll number (e.g. 24P31A0500)'), findsOneWidget);

    // Enter roll number with trailing space (formatter strips whitespace)
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(2));

    await tester.tap(fields.at(0));
    await tester.pumpAndSettle();
    await tester.enterText(fields.at(0), '24P31A0501 ');
    await tester.pumpAndSettle();
    expect(rollController.text, '24P31A0501');

    // Enter password and verify CTA updates to Connect ACET
    await tester.tap(fields.at(1));
    await tester.pumpAndSettle();
    await tester.enterText(fields.at(1), 'secret123');
    await tester.pumpAndSettle();

    expect(find.text('Connect ACET'), findsOneWidget);

    // Toggle password visibility
    await tester.tap(find.byTooltip('Show password'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Hide password'), findsOneWidget);

    // Submit
    await tester.tap(find.text('Connect ACET'));
    await tester.pumpAndSettle();
    expect(submitCount, 1);

    // Clear roll number reverts CTA
    await tester.tap(find.byTooltip('Clear roll number'));
    await tester.pumpAndSettle();
    expect(rollController.text, isEmpty);
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('handles empty submission gracefully with shake and callback', (
    tester,
  ) async {
    final rollController = TextEditingController();
    final passwordController = TextEditingController();
    int submitCount = 0;

    addTearDown(() {
      rollController.dispose();
      passwordController.dispose();
    });

    await tester.pumpWidget(
      buildHarness(
        rollController: rollController,
        passwordController: passwordController,
        selectedCollege: 'aus',
        onCollegeChanged: (_) {},
        onSubmit: () => submitCount++,
        brightness: Brightness.light,
        seedColor: const Color(0xFF984061),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(submitCount, 1);
  });

  testWidgets('AttendanceScreen renders ConnectAttendanceView when disconnected', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'attendance_ui_style': 'minimal'});

    final cs = ColorScheme.fromSeed(
      seedColor: const Color(0xFF66DBA4),
      brightness: Brightness.dark,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true, colorScheme: cs),
        home: const AttendanceScreen(),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 700));

    expect(find.byType(ConnectAttendanceView), findsOneWidget);
    expect(find.textContaining('Connect Attendance'), findsOneWidget);
    expect(find.text('AUS'), findsOneWidget);
    expect(find.text('ACET'), findsOneWidget);
  });
}
