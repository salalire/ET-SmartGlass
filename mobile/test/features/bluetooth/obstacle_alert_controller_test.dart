import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_controller.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_port.dart';
import 'package:et_smartglass/features/voice/models/voice_utterance.dart';
import 'package:et_smartglass/features/voice/services/speech_engine.dart';
import 'package:et_smartglass/features/voice/services/voice_feedback_service.dart';
import 'package:et_smartglass/models/obstacle_telemetry.dart';

class _ControllableTelemetrySource implements ObstacleTelemetryPort {
  final connection = StreamController<bool>.broadcast();
  final readings = StreamController<ObstacleReading>.broadcast();

  @override
  bool get isSimulated => true;

  @override
  Stream<bool> get connectionStatusStream => connection.stream;

  @override
  Stream<ObstacleReading> get obstacleReadingStream => readings.stream;

  void emit(ObstacleWarningLevel level, DateTime receivedAt) {
    readings.add(
      ObstacleReading(
        distanceMeters: null,
        level: level,
        receivedAt: receivedAt,
        isSimulated: true,
      ),
    );
  }

  Future<void> dispose() async {
    await connection.close();
    await readings.close();
  }
}

class _RecordingVoiceFeedback implements VoiceFeedbackPort {
  final List<String> spoken = <String>[];
  int stopCount = 0;
  Object? errorToThrow;
  bool throwSynchronously = false;

  @override
  Future<void> speak(String text) {
    if (errorToThrow != null) {
      if (throwSynchronously) {
        throw errorToThrow!;
      }
      return Future<void>.error(errorToThrow!);
    }
    spoken.add(text);
    return Future<void>.value();
  }

  @override
  Future<void> stop() async {
    stopCount += 1;
  }
}

void main() {
  late FakeObstacleTelemetrySource source;
  late _RecordingVoiceFeedback voice;
  late DateTime now;
  late ObstacleAlertController controller;

  setUp(() {
    source = FakeObstacleTelemetrySource();
    voice = _RecordingVoiceFeedback();
    now = DateTime(2026, 12, 14, 10, 0, 0);
    controller = ObstacleAlertController(
      telemetryPort: source,
      voiceFeedback: voice,
      staleAfter: const Duration(seconds: 3),
      alertRepeatCooldown: const Duration(seconds: 4),
      clock: () => now,
    );
  });

  tearDown(() async {
    controller.dispose();
    await source.dispose();
  });

  testWidgets(
    'reading closure invalidates a fresh reading and stays unavailable on reconnect',
    (tester) async {
      final streams = _ControllableTelemetrySource();
      final engine = FakeSpeechEngine();
      final voiceService = VoiceFeedbackService(engine: engine);
      final alerts = ObstacleAlertController.withSharedVoice(
        telemetryPort: streams,
        voiceService: voiceService,
        clock: () => now,
      );
      try {
        var notifications = 0;
        alerts.addListener(() => notifications++);
        await voiceService.enqueue(
          'Hold speech',
          priority: VoicePriority.safety,
        );
        streams.connection.add(true);
        await tester.pump();
        streams.emit(ObstacleWarningLevel.clear, now);
        await tester.pump();
        expect(alerts.state.status, ObstacleAlertStatus.clear);

        unawaited(streams.readings.close());
        await tester.pump();
        expect(alerts.state.status, ObstacleAlertStatus.unknown);
        expect(alerts.state.isConnected, isTrue);
        expect(alerts.state.latestValidReading, isNull);
        expect(
          alerts.state.unknownReason,
          ObstacleUnknownReason.readingsUnavailable,
        );
        expect(
          voiceService.pendingUtterances.single.text,
          startsWith('Obstacle telemetry unavailable.'),
        );

        final notificationsAfterClose = notifications;
        await tester.pump(const Duration(seconds: 3));
        expect(notifications, notificationsAfterClose);
        expect(voiceService.pendingCount, 1);

        streams.connection.add(false);
        await tester.pump();
        expect(
          voiceService.pendingUtterances.single.text,
          startsWith('Glasses disconnected.'),
        );
        streams.connection.add(true);
        await tester.pump();
        expect(
          alerts.state.unknownReason,
          ObstacleUnknownReason.readingsUnavailable,
        );
        expect(voiceService.pendingCount, 0);
      } finally {
        alerts.dispose();
        voiceService.dispose();
        await streams.dispose();
      }
    },
  );

  testWidgets('connection closure disconnects and ignores surviving readings', (
    tester,
  ) async {
    final streams = _ControllableTelemetrySource();
    final replacement = _ControllableTelemetrySource();
    final alerts = ObstacleAlertController(
      telemetryPort: streams,
      voiceFeedback: voice,
      clock: () => now,
    );
    final replacementAlerts = ObstacleAlertController(
      telemetryPort: replacement,
      clock: () => now,
    );
    try {
      streams.connection.add(true);
      await tester.pump();
      streams.emit(ObstacleWarningLevel.clear, now);
      await tester.pump();
      unawaited(streams.connection.close());
      await tester.pump();

      expect(alerts.state.status, ObstacleAlertStatus.disconnected);
      expect(alerts.state.isConnected, isFalse);
      streams.emit(ObstacleWarningLevel.clear, now);
      await tester.pump(const Duration(seconds: 3));
      expect(alerts.state.status, ObstacleAlertStatus.disconnected);
      expect(alerts.state.latestValidReading, isNull);
      expect(voice.spoken, [
        'Glasses disconnected. Obstacle telemetry unavailable. Simulated telemetry.',
      ]);

      replacement.connection.add(true);
      await tester.pump();
      expect(
        replacementAlerts.state.unknownReason,
        ObstacleUnknownReason.awaitingReading,
      );
      replacement.emit(ObstacleWarningLevel.caution, now);
      await tester.pump();
      expect(replacementAlerts.state.status, ObstacleAlertStatus.caution);

      alerts.dispose();
      unawaited(streams.readings.close());
      await tester.pump();
      expect(voice.spoken, hasLength(1));
    } finally {
      alerts.dispose();
      replacementAlerts.dispose();
      await streams.dispose();
      await replacement.dispose();
    }
  });

  testWidgets(
    'reading errors block delayed clear and preserve the loss warning',
    (tester) async {
      final streams = _ControllableTelemetrySource();
      final voiceService = VoiceFeedbackService(engine: FakeSpeechEngine());
      final alerts = ObstacleAlertController.withSharedVoice(
        telemetryPort: streams,
        voiceService: voiceService,
        clock: () => now,
      );
      try {
        await voiceService.enqueue(
          'Hold speech',
          priority: VoicePriority.safety,
        );
        final connectedAt = now;
        streams.connection.add(true);
        await tester.pump();
        now = connectedAt.add(const Duration(seconds: 1));
        streams.emit(ObstacleWarningLevel.danger, now);
        await tester.pump();
        expect(alerts.state.status, ObstacleAlertStatus.danger);

        now = connectedAt.add(const Duration(seconds: 2));
        final errorAt = now;
        streams.readings.addError(StateError('reading error'));
        await tester.pump();
        expect(
          alerts.state.unknownReason,
          ObstacleUnknownReason.invalidReading,
        );
        expect(alerts.state.isConnected, isTrue);
        final lossNotice = voiceService.pendingUtterances.single;
        expect(lossNotice.text, startsWith('Invalid sensor reading received.'));

        now = connectedAt.add(const Duration(milliseconds: 1400));
        streams.readings.addError(
          StateError('reading error after clock moved back'),
        );
        await tester.pump();

        now = connectedAt.add(const Duration(milliseconds: 2100));
        streams.emit(
          ObstacleWarningLevel.clear,
          connectedAt.add(const Duration(milliseconds: 1500)),
        );
        await tester.pump();
        expect(alerts.state.status, ObstacleAlertStatus.unknown);
        expect(voiceService.pendingUtterances.single, same(lossNotice));

        now = connectedAt.add(const Duration(milliseconds: 2200));
        streams.emit(ObstacleWarningLevel.clear, errorAt);
        await tester.pump();
        expect(alerts.state.status, ObstacleAlertStatus.clear);
        expect(voiceService.pendingCount, 0);

        streams.connection.add(false);
        await tester.pump();
        now = connectedAt.add(const Duration(milliseconds: 1600));
        streams.connection.add(true);
        await tester.pump();
        expect(
          alerts.state.unknownReason,
          ObstacleUnknownReason.awaitingReading,
        );
        streams.emit(ObstacleWarningLevel.clear, now);
        await tester.pump();
        expect(alerts.state.status, ObstacleAlertStatus.clear);
      } finally {
        alerts.dispose();
        voiceService.dispose();
        await streams.dispose();
      }
    },
  );

  test('starts disconnected without claiming path is clear', () {
    expect(controller.state.status, ObstacleAlertStatus.disconnected);
    expect(controller.state.isConnected, isFalse);
    expect(controller.state.latestValidReading, isNull);
    expect(controller.state.isSimulatedSource, isTrue);
    expect(
      controller.state.summaryMessage.toLowerCase(),
      isNot(contains('clear')),
    );
  });

  test(
    'fresh danger reading moves connected state to danger and speaks once',
    () async {
      source.emitConnection(true);
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.status, ObstacleAlertStatus.unknown);
      expect(
        controller.state.unknownReason,
        ObstacleUnknownReason.awaitingReading,
      );
      expect(voice.spoken, isEmpty);

      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testDangerDistanceMeters,
          level: ObstacleWarningLevel.danger,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.status, ObstacleAlertStatus.danger);
      expect(controller.state.isConnected, isTrue);
      expect(controller.state.latestValidReading?.distanceMeters, 0.6);
      expect(controller.state.isSimulatedSource, isTrue);
      expect(voice.spoken, <String>[
        'Danger: obstacle 0.6 m ahead. Simulated telemetry.',
      ]);
    },
  );

  test(
    'fresh clear reading transitions to clear only after valid packet',
    () async {
      source.emitConnection(true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.unknown);

      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
          level: ObstacleWarningLevel.clear,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.status, ObstacleAlertStatus.clear);
      expect(controller.state.latestValidReading?.distanceMeters, 3.0);
      expect(controller.state.summaryMessage, 'Sensor reading 3.0 m.');
    },
  );

  test(
    'counterexample 1: connected without readings or after staleAfter stays unknown',
    () async {
      final shortStaleController = ObstacleAlertController(
        telemetryPort: source,
        voiceFeedback: voice,
        staleAfter: const Duration(milliseconds: 60),
        clock: () => now,
      );
      addTearDown(shortStaleController.dispose);

      source.emitConnection(true);
      await Future<void>.delayed(Duration.zero);
      expect(shortStaleController.state.status, ObstacleAlertStatus.unknown);
      expect(
        shortStaleController.state.unknownReason,
        ObstacleUnknownReason.awaitingReading,
      );

      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
          level: ObstacleWarningLevel.clear,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(shortStaleController.state.status, ObstacleAlertStatus.clear);

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(shortStaleController.state.status, ObstacleAlertStatus.unknown);
      expect(
        shortStaleController.state.unknownReason,
        ObstacleUnknownReason.staleReading,
      );
      expect(shortStaleController.state.latestValidReading, isNull);
      expect(
        voice.spoken,
        contains(
          'Sensor reading expired. Path status unknown. Simulated telemetry.',
        ),
      );
    },
  );

  test(
    'rejects reading already older than staleAfter relative to clock',
    () async {
      source.emitConnection(true);
      await Future<void>.delayed(Duration.zero);

      final connectedAt = now;
      now = now.add(const Duration(seconds: 4));
      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
          level: ObstacleWarningLevel.clear,
          receivedAt: connectedAt,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.status, ObstacleAlertStatus.unknown);
      expect(
        controller.state.unknownReason,
        ObstacleUnknownReason.staleReading,
      );
      expect(controller.state.latestValidReading, isNull);
    },
  );

  test(
    'counterexample 2: disconnect and reconnect clears cached reading to unknown',
    () async {
      source.emitConnection(true);
      await Future<void>.delayed(Duration.zero);
      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testDangerDistanceMeters,
          level: ObstacleWarningLevel.danger,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.danger);
      expect(controller.state.latestValidReading, isNotNull);

      source.emitConnection(false);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.disconnected);
      expect(controller.state.isConnected, isFalse);
      expect(controller.state.latestValidReading, isNull);

      source.emitConnection(true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.unknown);
      expect(
        controller.state.unknownReason,
        ObstacleUnknownReason.awaitingReading,
      );
      expect(controller.state.latestValidReading, isNull);
    },
  );

  test('ignores obstacle readings emitted while disconnected', () async {
    source.emitReading(
      ObstacleReading(
        distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
        level: ObstacleWarningLevel.clear,
        receivedAt: now,
        isSimulated: true,
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(controller.state.status, ObstacleAlertStatus.disconnected);
    expect(controller.state.latestValidReading, isNull);
    expect(voice.spoken, isEmpty);
  });

  test(
    'counterexample 3: invalid readings transition to unknown and voice errors never crash',
    () async {
      source.emitConnection(true);
      await Future<void>.delayed(Duration.zero);

      final invalidCases = <ObstacleReading>[
        ObstacleReading(
          distanceMeters: double.nan,
          level: ObstacleWarningLevel.clear,
          receivedAt: now,
          isSimulated: true,
        ),
        ObstacleReading(
          distanceMeters: double.infinity,
          level: ObstacleWarningLevel.caution,
          receivedAt: now,
          isSimulated: true,
        ),
        ObstacleReading(
          distanceMeters: -1.0,
          level: ObstacleWarningLevel.danger,
          receivedAt: now,
          isSimulated: true,
        ),
        ObstacleReading(
          distanceMeters: 1.0,
          level: null,
          receivedAt: now,
          isSimulated: true,
        ),
      ];

      for (final invalid in invalidCases) {
        source.emitReading(invalid);
        await Future<void>.delayed(Duration.zero);
        expect(controller.state.status, ObstacleAlertStatus.unknown);
        expect(
          controller.state.unknownReason,
          ObstacleUnknownReason.invalidReading,
        );
        expect(controller.state.latestValidReading, isNull);
      }

      voice.errorToThrow = StateError('TTS engine unavailable');
      voice.throwSynchronously = true;
      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testDangerDistanceMeters,
          level: ObstacleWarningLevel.danger,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.danger);

      voice.throwSynchronously = false;
      source.emitInvalidReading(receivedAt: now);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.unknown);
      expect(
        controller.state.unknownReason,
        ObstacleUnknownReason.invalidReading,
      );
    },
  );

  test(
    'counterexample 4: repeated danger readings within cooldown do not flood TTS',
    () async {
      source.emitConnection(true);
      await Future<void>.delayed(Duration.zero);

      for (var i = 0; i < 5; i++) {
        now = now.add(const Duration(milliseconds: 200));
        source.emitReading(
          ObstacleReading(
            distanceMeters:
                FakeObstacleTelemetrySource.testDangerDistanceMeters,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await Future<void>.delayed(Duration.zero);
      }

      expect(voice.spoken.length, 1);

      now = now.add(const Duration(seconds: 5));
      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testDangerDistanceMeters,
          level: ObstacleWarningLevel.danger,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(voice.spoken.length, 2);

      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
          level: ObstacleWarningLevel.clear,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      now = now.add(const Duration(milliseconds: 500));
      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testDangerDistanceMeters,
          level: ObstacleWarningLevel.danger,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(voice.spoken.length, 3);
    },
  );

  test(
    'recovers cleanly across disconnect, reconnect, caution, and clear offline',
    () async {
      source.emitConnection(true);
      await Future<void>.delayed(Duration.zero);
      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testDangerDistanceMeters,
          level: ObstacleWarningLevel.danger,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.danger);

      source.emitConnection(false);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.disconnected);

      source.emitConnection(true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.unknown);
      expect(
        controller.state.unknownReason,
        ObstacleUnknownReason.awaitingReading,
      );

      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testCautionDistanceMeters,
          level: ObstacleWarningLevel.caution,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.caution);
      expect(controller.state.latestValidReading?.distanceMeters, 1.4);

      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
          level: ObstacleWarningLevel.clear,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.status, ObstacleAlertStatus.clear);
      expect(controller.state.latestValidReading?.distanceMeters, 3.0);
    },
  );

  test('dispose cancels subscriptions and stops notifying listeners', () async {
    var notifications = 0;
    controller.addListener(() => notifications += 1);
    controller.dispose();

    source.emitConnection(true);
    source.emitReading(
      ObstacleReading(
        distanceMeters: FakeObstacleTelemetrySource.testDangerDistanceMeters,
        level: ObstacleWarningLevel.danger,
        receivedAt: now,
        isSimulated: true,
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(notifications, 0);
    expect(voice.spoken, isEmpty);
  });

  group('timestamp, future, and session-boundary hardening', () {
    testWidgets(
      '1. delayed older clear cannot overwrite newer danger or alter expiry timer',
      (tester) async {
        final testSource = FakeObstacleTelemetrySource();
        final testVoice = _RecordingVoiceFeedback();
        var testNow = DateTime.utc(2026, 12, 16, 17, 0);
        final testController = ObstacleAlertController(
          telemetryPort: testSource,
          voiceFeedback: testVoice,
          staleAfter: const Duration(seconds: 3),
          clock: () => testNow,
        );

        try {
          testSource.emitConnection(true);
          await tester.pump();

          testNow = testNow.add(const Duration(seconds: 2));
          await tester.pump(const Duration(seconds: 2));

          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testDangerDistanceMeters,
              level: ObstacleWarningLevel.danger,
              receivedAt: testNow,
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.danger);

          // Deliver delayed clear stamped T+1s (within 3s staleAfter) while still at T+2s.
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: testNow.subtract(const Duration(seconds: 1)),
              isSimulated: true,
            ),
          );
          await tester.pump();

          // State must stay danger, and expiry must still happen at T+2s + 3s = T+5s.
          expect(testController.state.status, ObstacleAlertStatus.danger);
          expect(
            testController.state.latestValidReading?.distanceMeters,
            FakeObstacleTelemetrySource.testDangerDistanceMeters,
          );

          testNow = testNow.add(const Duration(milliseconds: 2500));
          await tester.pump(const Duration(milliseconds: 2500));
          expect(testController.state.status, ObstacleAlertStatus.danger);

          testNow = testNow.add(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          expect(testController.state.status, ObstacleAlertStatus.unknown);
          expect(
            testController.state.unknownReason,
            ObstacleUnknownReason.staleReading,
          );
        } finally {
          testController.dispose();
          await testSource.dispose();
        }
      },
    );

    testWidgets(
      '2a. future-stamped clear without prior reading stays unknown and leaves watermark unset',
      (tester) async {
        final testSource = FakeObstacleTelemetrySource();
        final testVoice = _RecordingVoiceFeedback();
        var testNow = DateTime.utc(2026, 12, 16, 17, 1);
        final testController = ObstacleAlertController(
          telemetryPort: testSource,
          voiceFeedback: testVoice,
          staleAfter: const Duration(seconds: 3),
          clock: () => testNow,
        );

        try {
          testSource.emitConnection(true);
          await tester.pump();

          // Deliver future-stamped clear (T+60s) at clock T.
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: testNow.add(const Duration(seconds: 60)),
              isSimulated: true,
            ),
          );
          await tester.pump();

          expect(testController.state.status, ObstacleAlertStatus.unknown);
          expect(
            testController.state.unknownReason,
            ObstacleUnknownReason.invalidReading,
          );
          expect(testController.state.latestValidReading, isNull);

          // Valid reading stamped T+1s arriving at T+1s must still be accepted
          // (watermark was not polluted by T+60s).
          testNow = testNow.add(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testDangerDistanceMeters,
              level: ObstacleWarningLevel.danger,
              receivedAt: testNow,
              isSimulated: true,
            ),
          );
          await tester.pump();

          expect(testController.state.status, ObstacleAlertStatus.danger);
          expect(
            testController.state.latestValidReading?.distanceMeters,
            FakeObstacleTelemetrySource.testDangerDistanceMeters,
          );
        } finally {
          testController.dispose();
          await testSource.dispose();
        }
      },
    );

    testWidgets(
      '2b. future-stamped clear during active danger neither overrides state, extends timer, nor pollutes watermark',
      (tester) async {
        final testSource = FakeObstacleTelemetrySource();
        final testVoice = _RecordingVoiceFeedback();
        var testNow = DateTime.utc(2026, 12, 16, 17, 2);
        final testController = ObstacleAlertController(
          telemetryPort: testSource,
          voiceFeedback: testVoice,
          staleAfter: const Duration(seconds: 3),
          clock: () => testNow,
        );

        try {
          testSource.emitConnection(true);
          await tester.pump();

          // Establish trustworthy danger at T+1s (timer expires at T+4s).
          testNow = testNow.add(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          final dangerAt = testNow;
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testDangerDistanceMeters,
              level: ObstacleWarningLevel.danger,
              receivedAt: dangerAt,
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.danger);

          // At T+2s deliver future-stamped clear (T+60s).
          testNow = testNow.add(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: dangerAt.add(const Duration(seconds: 59)),
              isSimulated: true,
            ),
          );
          await tester.pump();

          expect(testController.state.status, ObstacleAlertStatus.danger);

          // Valid update at T+2s arrives -> accepted because watermark remained T+1s.
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testCautionDistanceMeters,
              level: ObstacleWarningLevel.caution,
              receivedAt: testNow,
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.caution);

          // Verify a second future clear (at T+2.5s) does NOT extend the T+2s+3s timer.
          testNow = testNow.add(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: dangerAt.add(const Duration(seconds: 59)),
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.caution);

          // At T+5s (3.0s after T+2s, before T+2.5s + 3s) caution must expire.
          testNow = testNow.add(const Duration(milliseconds: 2500));
          await tester.pump(const Duration(milliseconds: 2500));
          expect(testController.state.status, ObstacleAlertStatus.unknown);
          expect(
            testController.state.unknownReason,
            ObstacleUnknownReason.staleReading,
          );
        } finally {
          testController.dispose();
          await testSource.dispose();
        }
      },
    );

    testWidgets(
      '3. prior-session young clear arriving after disconnect and reconnect is discarded',
      (tester) async {
        final testSource = FakeObstacleTelemetrySource();
        final testVoice = _RecordingVoiceFeedback();
        var testNow = DateTime.utc(2026, 12, 16, 17, 3);
        final testController = ObstacleAlertController(
          telemetryPort: testSource,
          voiceFeedback: testVoice,
          staleAfter: const Duration(seconds: 3),
          clock: () => testNow,
        );

        try {
          testSource.emitConnection(true);
          await tester.pump();

          testNow = testNow.add(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          final priorSessionStamp = testNow;
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testDangerDistanceMeters,
              level: ObstacleWarningLevel.danger,
              receivedAt: priorSessionStamp,
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.danger);

          testNow = testNow.add(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          testSource.emitConnection(false);
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.disconnected);

          testNow = testNow.add(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          testSource.emitConnection(true);
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.unknown);
          expect(
            testController.state.unknownReason,
            ObstacleUnknownReason.awaitingReading,
          );

          // Still-young clear stamped T+1s (< connectedAt T+2s, age 1s < 3s) arrives.
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: priorSessionStamp,
              isSimulated: true,
            ),
          );
          await tester.pump();

          expect(testController.state.status, ObstacleAlertStatus.unknown);
          expect(
            testController.state.unknownReason,
            ObstacleUnknownReason.awaitingReading,
          );
          expect(testController.state.latestValidReading, isNull);
        } finally {
          testController.dispose();
          await testSource.dispose();
        }
      },
    );

    testWidgets(
      '4. finding 1a: delayed clear after newer invalid reading preserves unknown and permits recovery',
      (tester) async {
        final testSource = FakeObstacleTelemetrySource();
        final testVoice = _RecordingVoiceFeedback();
        var testNow = DateTime.utc(2026, 12, 16, 18, 0);
        final testController = ObstacleAlertController(
          telemetryPort: testSource,
          voiceFeedback: testVoice,
          staleAfter: const Duration(seconds: 3),
          clock: () => testNow,
        );

        try {
          testSource.emitConnection(true);
          await tester.pump();

          testNow = testNow.add(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testDangerDistanceMeters,
              level: ObstacleWarningLevel.danger,
              receivedAt: testNow,
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.danger);

          // Invalid reading at T+2s sets unknown(invalidReading).
          testNow = testNow.add(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          testSource.emitInvalidReading(receivedAt: testNow);
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.unknown);
          expect(
            testController.state.unknownReason,
            ObstacleUnknownReason.invalidReading,
          );
          expect(testController.state.latestValidReading, isNull);

          // Delayed clear stamped T+1.5s arrives at T+2.1s -> must NOT restore clear.
          testNow = testNow.add(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: testNow.subtract(const Duration(milliseconds: 600)),
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.unknown);
          expect(
            testController.state.unknownReason,
            ObstacleUnknownReason.invalidReading,
          );
          expect(testController.state.latestValidReading, isNull);

          // Newer recovery packet stamped T+2.2s restores clear cleanly.
          testNow = testNow.add(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: testNow,
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.clear);
          expect(
            testController.state.latestValidReading?.distanceMeters,
            FakeObstacleTelemetrySource.testClearDistanceMeters,
          );
        } finally {
          testController.dispose();
          await testSource.dispose();
        }

        // Also check starting directly with an invalid first reading at T+1s.
        final secondSource = FakeObstacleTelemetrySource();
        var secondNow = DateTime.utc(2026, 12, 16, 18, 1);
        final secondController = ObstacleAlertController(
          telemetryPort: secondSource,
          voiceFeedback: _RecordingVoiceFeedback(),
          staleAfter: const Duration(seconds: 3),
          clock: () => secondNow,
        );

        try {
          secondSource.emitConnection(true);
          await tester.pump();

          secondNow = secondNow.add(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          secondSource.emitInvalidReading(receivedAt: secondNow);
          await tester.pump();
          expect(
            secondController.state.unknownReason,
            ObstacleUnknownReason.invalidReading,
          );

          secondNow = secondNow.add(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          secondSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: secondNow.subtract(const Duration(milliseconds: 600)),
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(secondController.state.status, ObstacleAlertStatus.unknown);
          expect(
            secondController.state.unknownReason,
            ObstacleUnknownReason.invalidReading,
          );
        } finally {
          secondController.dispose();
          await secondSource.dispose();
        }
      },
    );

    testWidgets(
      '5. finding 2a: expired older, pre-connection, and prior-session expired packets cannot erase fresh danger',
      (tester) async {
        final testSource = FakeObstacleTelemetrySource();
        final testVoice = _RecordingVoiceFeedback();
        var testNow = DateTime.utc(2026, 12, 16, 18, 2);
        final connectedAt = testNow;
        final testController = ObstacleAlertController(
          telemetryPort: testSource,
          voiceFeedback: testVoice,
          staleAfter: const Duration(seconds: 3),
          clock: () => testNow,
        );

        try {
          testSource.emitConnection(true);
          await tester.pump();

          // Advance to T+4s and accept fresh danger stamped T+4s (expires T+7s).
          testNow = testNow.add(const Duration(seconds: 4));
          await tester.pump(const Duration(seconds: 4));
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testDangerDistanceMeters,
              level: ObstacleWarningLevel.danger,
              receivedAt: testNow,
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.danger);
          expect(testVoice.spoken, <String>[
            'Danger: obstacle 0.6 m ahead. Simulated telemetry.',
          ]);

          // At T+4.1s deliver expired in-session clear stamped T+1s (age 3.1s >= 3s).
          testNow = testNow.add(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: connectedAt.add(const Duration(seconds: 1)),
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.danger);
          expect(testVoice.spoken.length, 1);

          // Deliver pre-connection packet stamped T-1s (age 5.1s >= 3s) as well.
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: connectedAt.subtract(const Duration(seconds: 1)),
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.danger);
          expect(testVoice.spoken.length, 1);

          // Original timer from T+4s still holds through T+6.6s and fires once at T+7s.
          testNow = testNow.add(const Duration(milliseconds: 2500));
          await tester.pump(const Duration(milliseconds: 2500));
          expect(testController.state.status, ObstacleAlertStatus.danger);

          testNow = testNow.add(const Duration(milliseconds: 400));
          await tester.pump(const Duration(milliseconds: 400));
          expect(testController.state.status, ObstacleAlertStatus.unknown);
          expect(
            testController.state.unknownReason,
            ObstacleUnknownReason.staleReading,
          );
          expect(testVoice.spoken.length, 2);

          // Prior-session expired packet cannot disturb fresh warning after reconnect.
          testNow = testNow.add(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          testSource.emitConnection(false);
          await tester.pump();
          testNow = testNow.add(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          testSource.emitConnection(true);
          await tester.pump();

          testNow = testNow.add(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testCautionDistanceMeters,
              level: ObstacleWarningLevel.caution,
              receivedAt: testNow,
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.caution);

          testNow = testNow.add(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          testSource.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: connectedAt.add(const Duration(seconds: 1)),
              isSimulated: true,
            ),
          );
          await tester.pump();
          expect(testController.state.status, ObstacleAlertStatus.caution);
        } finally {
          testController.dispose();
          await testSource.dispose();
        }
      },
    );
  });
}
