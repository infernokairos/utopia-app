import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/screens/login_screen.dart';

Widget _buildTestApp({
  required Widget child,
  Brightness brightness = Brightness.dark,
}) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFFD0BCFF),
    brightness: brightness,
  );
  return MaterialApp(
    theme: ThemeData(useMaterial3: true, colorScheme: scheme),
    home: child,
  );
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('LoginScreen', () {
    testWidgets('renders minimal branded header and CTA', (tester) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: const LoginScreen(
            supportsGoogleSignInOverride: true,
            enableAmbientAnimations: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('utopia.'), findsOneWidget);
      expect(find.text('The student companion'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('INFERNO'), findsOneWidget);
    });

    testWidgets('shows loading morph and dismissible error banner', (tester) async {
      final completer = Completer<void>();

      await tester.pumpWidget(
        _buildTestApp(
          child: LoginScreen(
            supportsGoogleSignInOverride: true,
            enableAmbientAnimations: false,
            onGoogleSignInOverride: () => completer.future,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Continue with Google'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.text('Signing in...'), findsOneWidget);

      completer.completeError(Exception('Network offline'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Network offline'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);

      await tester.tap(find.byTooltip('Dismiss error'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Network offline'), findsNothing);
    });

    testWidgets('shows desktop notice when Google sign-in is unsupported', (tester) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: const LoginScreen(
            supportsGoogleSignInOverride: false,
            enableAmbientAnimations: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Google sign-in unavailable'), findsOneWidget);
      expect(
        find.text('Google sign-in is available on Android, iOS, and Web.'),
        findsOneWidget,
      );
    });

    testWidgets('opens admin login sheet after 5 taps and validates input', (tester) async {
      String? submittedEmail;
      String? submittedPassword;

      await tester.pumpWidget(
        _buildTestApp(
          child: LoginScreen(
            supportsGoogleSignInOverride: true,
            enableAmbientAnimations: false,
            onAdminSignInOverride: (email, password) async {
              submittedEmail = email;
              submittedPassword = password;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final brandFinder = find.text('utopia.');
      for (int i = 0; i < 5; i++) {
        await tester.tap(brandFinder);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pumpAndSettle();

      expect(find.text('Admin login'), findsOneWidget);

      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Email and password cannot be empty.'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Admin email'),
        'admin@utopia.edu',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Password'),
        'secret123',
      );

      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      expect(find.byTooltip('Hide password'), findsOneWidget);

      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();

      expect(submittedEmail, 'admin@utopia.edu');
      expect(submittedPassword, 'secret123');
      expect(find.text('Admin login'), findsNothing);
    });

    testWidgets('renders without overflow across compact, default, light, and desktop sizes', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final size in const [
        Size(340, 560),
        Size(390, 844),
        Size(800, 600),
        Size(1280, 800),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          _buildTestApp(
            brightness: size.width > 1000 ? Brightness.light : Brightness.dark,
            child: const LoginScreen(
              supportsGoogleSignInOverride: true,
              enableAmbientAnimations: true,
            ),
          ),
        );

        await tester.pump(const Duration(milliseconds: 800));
        expect(tester.takeException(), isNull);
        expect(find.text('Continue with Google'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    });
  });
}
