import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:et_smartglass/core/theme/app_theme.dart';
import 'package:et_smartglass/features/bluetooth/screens/bluetooth_screen.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_controller.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_port.dart';
import 'package:et_smartglass/features/bluetooth/widgets/obstacle_alert_banner.dart';
import 'package:et_smartglass/models/obstacle_telemetry.dart';

void main() {
  testWidgets(
    'const BluetoothScreen starts disconnected with simulated label and never claims clear',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.darkTheme, home: const BluetoothScreen()),
      );
      await tester.pumpAndSettle();

      expect(find.text('Device Status'), findsOneWidget);
      expect(find.text('No glasses connected'), findsOneWidget);
      expect(find.text('Disconnected'), findsOneWidget);
      expect(
        find.text('Glasses disconnected. Obstacle telemetry unavailable.'),
        findsOneWidget,
      );
      expect(
        find.text('Simulated telemetry (hardware unverified)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('The design calls for local alerts on the ESP32'),
        findsOneWidget,
      );
      expect(find.textContaining('Clear'), findsNothing);
      expect(find.text('No proximity warning'), findsNothing);
      expect(
        tester.getSemantics(find.byType(ObstacleAlertBanner)).label,
        'Glasses disconnected. Obstacle telemetry unavailable. Simulated telemetry.',
      );
    },
  );

  testWidgets(
    'renders connected unknown, danger, caution, clear, invalid, and liveRegion semantics',
    (tester) async {
      final source = FakeObstacleTelemetrySource();
      final now = DateTime(2026, 12, 14, 10, 0, 0);
      final controller = ObstacleAlertController(
        telemetryPort: source,
        clock: () => now,
      );
      addTearDown(() async {
        controller.dispose();
        await source.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: BluetoothScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      source.emitConnection(true);
      await tester.pump();
      await tester.pump();

      expect(find.text('Glasses BLE Connected'), findsOneWidget);
      expect(find.text('Awaiting Sensor Reading'), findsOneWidget);
      expect(
        find.text(
          'Connected, waiting for sensor reading. Path status unknown.',
        ),
        findsOneWidget,
      );

      final liveRegionFinder = find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.liveRegion == true,
      );
      expect(liveRegionFinder, findsOneWidget);
      expect(
        tester.getSemantics(find.byType(ObstacleAlertBanner)).label,
        'Connected, waiting for sensor reading. Path status unknown. Simulated telemetry.',
      );

      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testDangerDistanceMeters,
          level: ObstacleWarningLevel.danger,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('Danger'), findsOneWidget);
      expect(find.text('Danger: obstacle 0.6 m ahead.'), findsOneWidget);
      expect(find.text('Measured distance: 0.6 m'), findsOneWidget);
      final dangerSemantics = tester.getSemantics(
        find.byType(ObstacleAlertBanner),
      );
      expect(dangerSemantics.label, contains('Danger: obstacle 0.6 m ahead.'));
      expect(dangerSemantics.label, controller.state.semanticAnnouncement);
      expect(
        'Danger: obstacle 0.6 m ahead.'
            .allMatches(dangerSemantics.label)
            .length,
        1,
      );
      expect(dangerSemantics.label, endsWith('Simulated telemetry.'));

      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testCautionDistanceMeters,
          level: ObstacleWarningLevel.caution,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Caution'), findsOneWidget);

      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
          level: ObstacleWarningLevel.clear,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await tester.pump();
      await tester.pump();
      final warningHeading = find.text('No proximity warning');
      final simulationBadge = find.text(
        'Simulated telemetry (hardware unverified)',
      );
      expect(warningHeading, findsOneWidget);
      expect(
        tester.getTopLeft(simulationBadge).dy,
        lessThan(tester.getTopLeft(warningHeading).dy),
      );
      expect(find.text('Sensor reading 3.0 m.'), findsOneWidget);
      expect(
        tester.getSemantics(find.byType(ObstacleAlertBanner)).label,
        'Simulated telemetry. No proximity warning. Sensor reading 3.0 m.',
      );

      source.emitReading(
        ObstacleReading(
          distanceMeters: null,
          level: ObstacleWarningLevel.clear,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(warningHeading, findsOneWidget);
      expect(
        find.text('The sensor reports no proximity warning.'),
        findsOneWidget,
      );
      expect(find.textContaining('3.0 m'), findsNothing);
      expect(
        tester.getSemantics(find.byType(ObstacleAlertBanner)).label,
        'Simulated telemetry. No proximity warning.',
      );

      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Reading Expired (Unknown)'), findsOneWidget);
      expect(
        find.text('Sensor reading expired. Path status unknown.'),
        findsOneWidget,
      );
      expect(warningHeading, findsNothing);
      expect(
        tester.getSemantics(find.byType(ObstacleAlertBanner)).label,
        'Sensor reading expired. Path status unknown. Simulated telemetry.',
      );

      source.emitInvalidReading(receivedAt: now);
      await tester.pump();
      await tester.pump();
      expect(find.text('Invalid Reading (Unknown)'), findsOneWidget);
      expect(
        find.text('Invalid sensor reading received. Path status unknown.'),
        findsOneWidget,
      );
      expect(warningHeading, findsNothing);
      expect(
        tester.getSemantics(find.byType(ObstacleAlertBanner)).label,
        'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
      );

      source.emitConnection(false);
      await tester.pump();
      await tester.pump();
      expect(find.text('No glasses connected'), findsOneWidget);
      expect(find.text('Disconnected'), findsOneWidget);
    },
  );

  testWidgets(
    'renders cleanly in highContrastDarkTheme and 320x480 with 1.5x text scale',
    (tester) async {
      final source = FakeObstacleTelemetrySource();
      final now = DateTime(2026, 12, 14, 10, 0, 0);
      final controller = ObstacleAlertController(
        telemetryPort: source,
        clock: () => now,
      );
      addTearDown(() async {
        controller.dispose();
        await source.dispose();
      });

      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: MaterialApp(
            theme: AppTheme.highContrastDarkTheme,
            home: BluetoothScreen(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      source.emitConnection(true);
      await tester.pump();
      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testDangerDistanceMeters,
          level: ObstacleWarningLevel.danger,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Danger'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'non-simulated ObstacleAlertBanner excludes child duplication without simulated suffix',
    (tester) async {
      final reading = ObstacleReading(
        distanceMeters: 1.2,
        level: ObstacleWarningLevel.danger,
        receivedAt: DateTime(2026, 12, 14, 10, 0, 0),
        isSimulated: false,
      );
      final state = ObstacleAlertState.fromReading(
        reading,
        isSimulatedSource: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(body: ObstacleAlertBanner(state: state)),
        ),
      );

      final semantics = tester.getSemantics(find.byType(ObstacleAlertBanner));
      expect(semantics.label, 'Danger: obstacle 1.2 m ahead.');
      expect(semantics.label, state.semanticAnnouncement);
      expect(semantics.label, isNot(contains('Simulated')));
    },
  );
}
