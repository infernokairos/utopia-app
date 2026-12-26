import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/widgets/home_attendance_cards.dart';

void _installBasicSensorMocks() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final channelName in const [
    'dev.fluttercommunity.plus/sensors/method',
    'dev.fluttercommunity.plus/sensors/accelerometer',
    'dev.fluttercommunity.plus/sensors/gyroscope',
  ]) {
    messenger.setMockMethodCallHandler(
      MethodChannel(channelName),
      (call) async => null,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    _installBasicSensorMocks();
  });

  testWidgets('gyroShip water stretches seamlessly to side edges and clips cleanly', (
    tester,
  ) async {
    await runZonedGuarded(
      () async {
        const double cardWidth = 353.0; // Deliberately not divisible by 3
        final boundaryKey = GlobalKey();
        const bgColor = Color(0xFF141418);
        const cardSurface = Color(0xFF202026);
        const primaryColor = Color(0xFF34D399);

        final theme = ThemeData(
          useMaterial3: true,
          colorScheme: const ColorScheme.dark(
            primary: primaryColor,
            surface: bgColor,
            surfaceContainer: cardSurface,
            surfaceContainerLowest: Color(0xFF101014),
            onSurface: Colors.white,
            onSurfaceVariant: Color(0xFFB0B0BA),
          ),
        );

        final snapshot = HomeAttendanceSnapshot(
          hasSelectedUniversity: true,
          isConnected: true,
          overallPercentage: 84.2,
          totalAttended: 155,
          totalClasses: 184,
          targetRatio: 0.75,
          lastFetched: DateTime(2026, 12, 24),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              backgroundColor: bgColor,
              body: Center(
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: SizedBox(
                    width: cardWidth,
                    child: HomeAttendanceCardHost(
                      variant: HomeAttendanceVariant.gyroShip,
                      snapshot: snapshot,
                      colorByPercentage: true,
                      onTap: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        // Advance animation slightly to stimulate wave & sailboat physics
        await tester.pump(const Duration(milliseconds: 400));

        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final byteData = await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1.0);
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          image.dispose();
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return data;
        });
        expect(byteData, isNotNull);

        final pixels = byteData!.buffer.asUint8List();
        final w = boundary.size.width.round();
        final h = boundary.size.height.round();
        expect(w, cardWidth.round());

        Color pixelAt(int x, int y) {
          final offset = (y * w + x) * 4;
          return Color.fromARGB(
            pixels[offset + 3],
            pixels[offset],
            pixels[offset + 1],
            pixels[offset + 2],
          );
        }

        // Mid-height along the left and right edges (clear of the 24px corner radius
        // and clear of the foreground padding/progress bar) should contain the
        // water-tinted color rather than plain cardSurface.
        final sampleY = (h * 0.65).round();
        final leftEdge = pixelAt(1, sampleY);
        final rightEdge = pixelAt(w - 2, sampleY);
        final centerWater = pixelAt(w ~/ 2, sampleY);

        // With 84.2% fill, the water covers sampleY and blends green primary onto cardSurface.
        expect(
          (leftEdge.g * 255).round(),
          greaterThan((cardSurface.g * 255).round()),
        );
        expect(
          (rightEdge.g * 255).round(),
          greaterThan((cardSurface.g * 255).round()),
        );
        expect(
          ((rightEdge.g - leftEdge.g) * 255).abs(),
          lessThan(20),
          reason:
              'Left and right side edges should both be filled seamlessly with water',
        );
        expect(
          ((rightEdge.g - centerWater.g) * 255).abs(),
          lessThan(25),
          reason:
              'Right edge water should match interior water without a cut-off gap',
        );

        // Corner outside the 24px rounded rect must remain transparent (not bled over)
        final topLeftOutside = pixelAt(1, 1);
        expect((topLeftOutside.a * 255).round(), 0);
      },
      (error, stack) {
        if (error.toString().contains(
          'GoogleFonts.config.allowRuntimeFetching',
        )) {
          return;
        }
        Error.throwWithStackTrace(error, stack);
      },
    );
  });

  testWidgets(
    'gyro sensors re-subscribe after app background/resume and TickerMode changes',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      await runZonedGuarded(
        () async {
          addTearDown(_installBasicSensorMocks);

          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          const accelChannel = 'dev.fluttercommunity.plus/sensors/accelerometer';
          const gyroChannel = 'dev.fluttercommunity.plus/sensors/gyroscope';

          var accelListens = 0;
          var accelCancels = 0;
          var gyroListens = 0;
          var gyroCancels = 0;

          messenger.setMockMethodCallHandler(
            const MethodChannel(accelChannel),
            (call) async {
              if (call.method == 'listen') accelListens++;
              if (call.method == 'cancel') accelCancels++;
              return null;
            },
          );
          messenger.setMockMethodCallHandler(
            const MethodChannel(gyroChannel),
            (call) async {
              if (call.method == 'listen') gyroListens++;
              if (call.method == 'cancel') gyroCancels++;
              return null;
            },
          );

          void emitAccel(double x, double y, double z) {
            const codec = StandardMethodCodec();
            final payload = codec.encodeSuccessEnvelope(<double>[
              x,
              y,
              z,
              DateTime.now().microsecondsSinceEpoch.toDouble(),
            ]);
            messenger.handlePlatformMessage(accelChannel, payload, (_) {});
          }

          final boundaryKey = GlobalKey();
          final tickerEnabled = ValueNotifier<bool>(true);
          addTearDown(tickerEnabled.dispose);

          const cardSurface = Color(0xFF202026);
          final theme = ThemeData(
            useMaterial3: true,
            colorScheme: const ColorScheme.dark(
              primary: Color(0xFF34D399),
              surface: Color(0xFF141418),
              surfaceContainer: cardSurface,
              surfaceContainerLowest: Color(0xFF101014),
              onSurface: Colors.white,
              onSurfaceVariant: Color(0xFFB0B0BA),
            ),
          );

          final snapshot = HomeAttendanceSnapshot(
            hasSelectedUniversity: true,
            isConnected: true,
            overallPercentage: 55.0,
            totalAttended: 55,
            totalClasses: 100,
            targetRatio: 0.75,
            lastFetched: DateTime(2026, 12, 24),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: ValueListenableBuilder<bool>(
                valueListenable: tickerEnabled,
                builder: (context, enabled, child) => TickerMode(
                  enabled: enabled,
                  child: child!,
                ),
                child: Scaffold(
                  body: Center(
                    child: RepaintBoundary(
                      key: boundaryKey,
                      child: SizedBox(
                        width: 340,
                        child: HomeAttendanceCardHost(
                          variant: HomeAttendanceVariant.gyroShip,
                          snapshot: snapshot,
                          colorByPercentage: true,
                          onTap: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(accelListens, 1);
          expect(gyroListens, 1);

          // Simulate full Android/iOS background -> foreground transitions twice
          // (previously leaked StreamSubscription.pause() ref count and died).
          for (int i = 0; i < 2; i++) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.paused,
            );
            await tester.pump();

            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
          }

          expect(accelCancels, greaterThanOrEqualTo(2));
          expect(accelListens, greaterThanOrEqualTo(3));
          expect(gyroCancels, greaterThanOrEqualTo(2));
          expect(gyroListens, greaterThanOrEqualTo(3));

          final listensAfterResume = accelListens;

          // Simulate navigating away to a deep screen / another tab and back.
          tickerEnabled.value = false;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(accelCancels, greaterThanOrEqualTo(listensAfterResume));

          tickerEnabled.value = true;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(accelListens, greaterThan(listensAfterResume));

          // Emit a strong lateral tilt after returning and verify water tilts.
          emitAccel(9.8, 1.5, 0.0);
          for (int i = 0; i < 20; i++) {
            await tester.pump(const Duration(milliseconds: 30));
          }

          final boundary =
              boundaryKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final byteData = await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 1.0);
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            image.dispose();
            return data;
          });
          expect(byteData, isNotNull);

          final pixels = byteData!.buffer.asUint8List();
          final w = boundary.size.width.round();
          final h = boundary.size.height.round();

          int greenChannelAt(int x, int y) => pixels[(y * w + x) * 4 + 1];

          // At 55% fill with negative tiltAngle (-0.18 rad),
          // water rises on the left and drops on the right around the 45% horizon.
          final sampleY = (h * 0.45).round();
          final leftG = greenChannelAt(12, sampleY);
          final rightG = greenChannelAt(w - 12, sampleY);
          expect(
            leftG,
            isNot(equals(rightG)),
            reason: 'Water surface should respond to tilt after lifecycle & route recovery',
          );
        },
        (error, stack) {
          if (error.toString().contains(
            'GoogleFonts.config.allowRuntimeFetching',
          )) {
            return;
          }
          Error.throwWithStackTrace(error, stack);
        },
      );
    },
  );
}
