import 'package:flutter_test/flutter_test.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_controller.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_port.dart';
import 'package:et_smartglass/features/voice/models/voice_utterance.dart';
import 'package:et_smartglass/features/voice/services/safety_voice_feedback_adapter.dart';
import 'package:et_smartglass/features/voice/services/speech_engine.dart';
import 'package:et_smartglass/features/voice/services/voice_feedback_service.dart';
import 'package:et_smartglass/models/obstacle_telemetry.dart';

void main() {
  group('ObstacleAlertController + VoiceFeedbackService safety integration', () {
    test(
      '1. danger interrupts active scene speech and resists late scene completion',
      () async {
        final now = DateTime.utc(2026, 12, 16, 1, 0);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          clock: () => now,
        );

        await voiceService.speak('A wooden table is ahead.');
        expect(voiceService.activeUtterance?.priority, VoicePriority.scene);
        expect(engine.activeText, 'A wooden table is ahead.');

        source.emitConnection(true);
        await pumpEventQueue();
        source.emitReading(
          ObstacleReading(
            distanceMeters:
                FakeObstacleTelemetrySource.testDangerDistanceMeters,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        expect(engine.stopCount, 1);
        expect(voiceService.activeUtterance?.priority, VoicePriority.safety);
        expect(
          voiceService.activeUtterance?.text,
          'Danger: obstacle 0.6 m ahead. Simulated telemetry.',
        );
        expect(
          engine.activeText,
          'Danger: obstacle 0.6 m ahead. Simulated telemetry.',
        );

        // Late completion of interrupted scene utterance must not disturb active danger.
        engine.completeCall(0);
        await pumpEventQueue();
        expect(voiceService.isSpeaking, isTrue);
        expect(
          voiceService.activeUtterance?.text,
          'Danger: obstacle 0.6 m ahead. Simulated telemetry.',
        );

        controller.dispose();
        await source.dispose();
        voiceService.dispose();
      },
    );

    test('2. danger interrupts active navigation speech immediately', () async {
      final now = DateTime.utc(2026, 12, 16, 1, 1);
      final engine = FakeSpeechEngine();
      final voiceService = VoiceFeedbackService(
        engine: engine,
        clock: () => now,
      );
      final source = FakeObstacleTelemetrySource();
      final controller = ObstacleAlertController.withSharedVoice(
        telemetryPort: source,
        voiceService: voiceService,
        clock: () => now,
      );

      await voiceService.enqueue(
        'Turn right in 15 meters.',
        priority: VoicePriority.navigation,
      );
      expect(engine.activeText, 'Turn right in 15 meters.');

      source.emitConnection(true);
      await pumpEventQueue();
      source.emitReading(
        ObstacleReading(
          distanceMeters: FakeObstacleTelemetrySource.testDangerDistanceMeters,
          level: ObstacleWarningLevel.danger,
          receivedAt: now,
          isSimulated: true,
        ),
      );
      await pumpEventQueue();

      expect(engine.stopCount, 1);
      expect(
        voiceService.activeUtterance?.text,
        'Danger: obstacle 0.6 m ahead. Simulated telemetry.',
      );
      expect(
        engine.activeText,
        'Danger: obstacle 0.6 m ahead. Simulated telemetry.',
      );

      controller.dispose();
      await source.dispose();
      voiceService.dispose();
    });

    testWidgets(
      '3. caution, lostFreshTelemetry (expired and malformed), and disconnected interrupt scene speech',
      (tester) async {
        var now = DateTime.utc(2026, 12, 16, 1, 2);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          staleAfter: const Duration(seconds: 3),
          clock: () => now,
        );

        try {
          source.emitConnection(true);
          await tester.pump();
          await tester.pump();

          // Caution interrupts active scene speech.
          await voiceService.speak('Scene before caution');
          await tester.pump();
          source.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testCautionDistanceMeters,
              level: ObstacleWarningLevel.caution,
              receivedAt: now,
              isSimulated: true,
            ),
          );
          await tester.pump();
          await tester.pump();
          expect(engine.stopCount, 1);
          expect(
            engine.activeText,
            'Caution: obstacle detected 1.4 m ahead. Simulated telemetry.',
          );
          engine.completeCall(1);
          await tester.pump();
          await tester.pump();

          // Old/expired pre-connection packet must NOT erase caution or interrupt scene.
          await voiceService.speak('Scene before stale reading');
          await tester.pump();
          source.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: now.subtract(const Duration(seconds: 4)),
              isSimulated: true,
            ),
          );
          await tester.pump();
          await tester.pump();
          expect(controller.state.status, ObstacleAlertStatus.caution);
          expect(engine.stopCount, 1);
          expect(engine.activeText, 'Scene before stale reading');

          // Actual caution timer expiry (from caution -> stale unknown) interrupts active scene speech.
          now = now.add(const Duration(seconds: 3));
          await tester.pump(const Duration(seconds: 3));
          await tester.pump();
          expect(engine.stopCount, 2);
          expect(
            engine.activeText,
            'Sensor reading expired. Path status unknown. Simulated telemetry.',
          );
          engine.completeCall(3);
          await tester.pump();
          await tester.pump();

          // Establish fresh clear silently, then emit malformed reading while scene is active.
          source.emitReading(
            ObstacleReading(
              distanceMeters:
                  FakeObstacleTelemetrySource.testClearDistanceMeters,
              level: ObstacleWarningLevel.clear,
              receivedAt: now,
              isSimulated: true,
            ),
          );
          await tester.pump();
          await tester.pump();
          expect(voiceService.isSpeaking, isFalse);

          await voiceService.speak('Scene before invalid reading');
          await tester.pump();
          source.emitInvalidReading(receivedAt: now);
          await tester.pump();
          await tester.pump();
          expect(engine.stopCount, 3);
          expect(
            engine.activeText,
            'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
          );
          engine.completeCall(5);
          await tester.pump();
          await tester.pump();

          // Disconnected while connected interrupts active scene speech.
          await voiceService.speak('Scene before disconnect');
          await tester.pump();
          source.emitConnection(false);
          await tester.pump();
          await tester.pump();
          expect(engine.stopCount, 4);
          expect(
            engine.activeText,
            'Glasses disconnected. Obstacle telemetry unavailable. Simulated telemetry.',
          );
        } finally {
          controller.dispose();
          await source.dispose();
          voiceService.dispose();
        }
      },
    );

    test(
      '4. preserves repeat alert cooldown, silent clear status, and scene FIFO ordering',
      () async {
        var now = DateTime.utc(2026, 12, 16, 1, 3);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          alertRepeatCooldown: const Duration(seconds: 4),
          clock: () => now,
        );

        source.emitConnection(true);
        await pumpEventQueue();

        // Connecting + fresh clear remains completely silent.
        source.emitReading(
          ObstacleReading(
            distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
            level: ObstacleWarningLevel.clear,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(engine.spokenTexts, isEmpty);

        // First danger speaks; repeat danger within cooldown is suppressed.
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.6,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(engine.spokenTexts, [
          'Danger: obstacle 0.6 m ahead. Simulated telemetry.',
        ]);

        engine.completeCall(0);
        await pumpEventQueue();

        now = now.add(const Duration(seconds: 2));
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.5,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(engine.spokenTexts.length, 1);

        // After cooldown, danger speaks again cleanly.
        now = now.add(const Duration(seconds: 3));
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.4,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(engine.spokenTexts, [
          'Danger: obstacle 0.6 m ahead. Simulated telemetry.',
          'Danger: obstacle 0.4 m ahead. Simulated telemetry.',
        ]);
        engine.completeCall(1);
        await pumpEventQueue();

        // Standard VoiceFeedbackService.speak stays at scene priority with FIFO ordering.
        await voiceService.speak('Scene one');
        await voiceService.speak('Scene two');
        expect(voiceService.activeUtterance?.priority, VoicePriority.scene);
        expect(voiceService.pendingUtterances.map((u) => u.text), [
          'Scene two',
        ]);
        engine.completeCall(2);
        await pumpEventQueue();
        expect(voiceService.activeUtterance?.text, 'Scene two');

        controller.dispose();
        await source.dispose();
        voiceService.dispose();
      },
    );

    test(
      '5. replaces obsolete queued obstacle warning in-place without disturbing unrelated queued safety speech',
      () async {
        var now = DateTime.utc(2026, 12, 16, 1, 4);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          alertRepeatCooldown: const Duration(seconds: 4),
          clock: () => now,
        );

        source.emitConnection(true);
        await pumpEventQueue();

        // Hold initial caution warning active on FakeSpeechEngine.
        source.emitReading(
          ObstacleReading(
            distanceMeters: 1.5,
            level: ObstacleWarningLevel.caution,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(
          engine.activeText,
          'Caution: obstacle detected 1.5 m ahead. Simulated telemetry.',
        );

        // Queue an unrelated untagged safety notice, then two obstacle updates while active speech plays.
        await voiceService.enqueue(
          'Unrelated emergency instruction',
          priority: VoicePriority.safety,
        );

        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.8,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        now = now.add(const Duration(seconds: 5));
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.3,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Unrelated emergency instruction',
          'Danger: obstacle 0.3 m ahead. Simulated telemetry.',
        ]);

        // Obsolete 0.8 m distance must never be spoken when active alert drains.
        engine.completeCall(0);
        await pumpEventQueue();
        expect(engine.activeText, 'Unrelated emergency instruction');

        engine.completeCall(1);
        await pumpEventQueue();
        expect(
          engine.activeText,
          'Danger: obstacle 0.3 m ahead. Simulated telemetry.',
        );
        expect(engine.spokenTexts, [
          'Caution: obstacle detected 1.5 m ahead. Simulated telemetry.',
          'Unrelated emergency instruction',
          'Danger: obstacle 0.3 m ahead. Simulated telemetry.',
        ]);

        controller.dispose();
        await source.dispose();
        voiceService.dispose();
      },
    );

    test(
      '6. SafetyVoiceFeedbackAdapter.stop and controller.dispose leave shared VoiceFeedbackService alive',
      () async {
        final now = DateTime.utc(2026, 12, 16, 1, 5);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final adapter = SafetyVoiceFeedbackAdapter(service: voiceService);

        await adapter.speak('Adapter safety check');
        expect(engine.activeText, 'Adapter safety check');

        await adapter.stop();
        expect(engine.stopCount, 1);
        expect(voiceService.isSpeaking, isFalse);
        expect(voiceService.isDisposed, isFalse);

        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          clock: () => now,
        );

        controller.dispose();
        await source.dispose();

        expect(voiceService.isDisposed, isFalse);
        await voiceService.speak('Shared service still operational');
        expect(engine.activeText, 'Shared service still operational');

        voiceService.dispose();
      },
    );

    test(
      '7. finding 1a: fresh clear cancels pending danger warning before playback without interrupting active safety speech',
      () async {
        final now = DateTime.utc(2026, 12, 16, 10, 0);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          clock: () => now,
        );

        await voiceService.enqueue(
          'Active safety notice',
          priority: VoicePriority.safety,
        );
        expect(engine.activeText, 'Active safety notice');

        source.emitConnection(true);
        await pumpEventQueue();
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.8,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Danger: obstacle 0.8 m ahead. Simulated telemetry.',
        ]);

        // Fresh clear supersedes the queued 0.8 m danger before active call finishes.
        source.emitReading(
          ObstacleReading(
            distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
            level: ObstacleWarningLevel.clear,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        expect(voiceService.pendingUtterances, isEmpty);
        expect(engine.stopCount, 0);

        engine.completeCall(0);
        await pumpEventQueue();
        expect(engine.spokenTexts, ['Active safety notice']);
        expect(voiceService.isSpeaking, isFalse);

        controller.dispose();
        await source.dispose();
        voiceService.dispose();
      },
    );

    test(
      '8. finding 1b: reconnect cancels pending disconnected notice before playback',
      () async {
        final now = DateTime.utc(2026, 12, 16, 10, 1);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          clock: () => now,
        );

        source.emitConnection(true);
        await pumpEventQueue();

        await voiceService.enqueue(
          'Active safety notice',
          priority: VoicePriority.safety,
        );
        source.emitConnection(false);
        await pumpEventQueue();
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Glasses disconnected. Obstacle telemetry unavailable. Simulated telemetry.',
        ]);

        // Reconnect before the disconnect announcement starts speaking.
        source.emitConnection(true);
        await pumpEventQueue();
        expect(voiceService.pendingUtterances, isEmpty);
        expect(engine.stopCount, 0);

        engine.completeCall(0);
        await pumpEventQueue();
        expect(engine.spokenTexts, ['Active safety notice']);
        expect(voiceService.isSpeaking, isFalse);

        controller.dispose();
        await source.dispose();
        voiceService.dispose();
      },
    );

    test(
      '9. finding 1c: controller.dispose cancels pending obstacle warning while preserving unrelated active and queued safety speech',
      () async {
        final now = DateTime.utc(2026, 12, 16, 10, 2);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          clock: () => now,
        );

        await voiceService.enqueue(
          'Active safety notice',
          priority: VoicePriority.safety,
        );

        source.emitConnection(true);
        await pumpEventQueue();
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.8,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        await voiceService.enqueue(
          'Unrelated queued safety notice',
          priority: VoicePriority.safety,
        );

        controller.dispose();
        await source.dispose();

        expect(voiceService.isDisposed, isFalse);
        expect(engine.stopCount, 0);
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Unrelated queued safety notice',
        ]);

        engine.completeCall(0);
        await pumpEventQueue();
        expect(engine.activeText, 'Unrelated queued safety notice');

        engine.completeCall(1);
        await pumpEventQueue();
        expect(engine.spokenTexts, [
          'Active safety notice',
          'Unrelated queued safety notice',
        ]);

        await voiceService.speak('Post-dispose speech still works');
        expect(engine.activeText, 'Post-dispose speech still works');

        voiceService.dispose();
      },
    );

    test(
      '10. finding 2: refreshes pending danger distance in-place during cooldown without breaking FIFO or resetting cooldown',
      () async {
        var now = DateTime.utc(2026, 12, 16, 10, 3);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          alertRepeatCooldown: const Duration(seconds: 4),
          clock: () => now,
        );

        await voiceService.enqueue(
          'Active safety notice',
          priority: VoicePriority.safety,
        );

        source.emitConnection(true);
        await pumpEventQueue();

        // Queue initial 0.8 m danger at T, followed by unrelated safety speech.
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.8,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        await voiceService.enqueue(
          'Trailing safety notice',
          priority: VoicePriority.safety,
        );

        // 500 ms later (inside 4s cooldown), 0.3 m arrives -> refreshes pending entry in-place.
        now = now.add(const Duration(milliseconds: 500));
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.3,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        expect(engine.stopCount, 0);
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Danger: obstacle 0.3 m ahead. Simulated telemetry.',
          'Trailing safety notice',
        ]);

        // Release active notice -> 0.3 m speaks in original FIFO slot, then trailing notice.
        engine.completeCall(0);
        await pumpEventQueue();
        expect(
          engine.activeText,
          'Danger: obstacle 0.3 m ahead. Simulated telemetry.',
        );

        engine.completeCall(1);
        await pumpEventQueue();
        expect(engine.activeText, 'Trailing safety notice');

        engine.completeCall(2);
        await pumpEventQueue();
        expect(voiceService.isSpeaking, isFalse);

        // Still inside original 4s cooldown from T (at T + 2s, while nothing pending) -> suppressed.
        now = now.add(const Duration(milliseconds: 1500));
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.2,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(engine.spokenTexts, [
          'Active safety notice',
          'Danger: obstacle 0.3 m ahead. Simulated telemetry.',
          'Trailing safety notice',
        ]);

        // Past original 4s cooldown (T + 4.1s) -> allowed to speak again.
        now = now.add(const Duration(milliseconds: 2100));
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.2,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(
          engine.activeText,
          'Danger: obstacle 0.2 m ahead. Simulated telemetry.',
        );

        controller.dispose();
        await source.dispose();
        voiceService.dispose();
      },
    );

    test(
      '11. rev3: repeated invalid readings preserve pending loss notice while unknown',
      () async {
        var now = DateTime.utc(2026, 12, 16, 16, 0);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          clock: () => now,
        );

        await voiceService.enqueue(
          'Active safety notice',
          priority: VoicePriority.safety,
        );
        expect(engine.activeText, 'Active safety notice');

        source.emitConnection(true);
        await pumpEventQueue();
        source.emitReading(
          ObstacleReading(
            distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
            level: ObstacleWarningLevel.clear,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(controller.state.status, ObstacleAlertStatus.clear);
        expect(voiceService.pendingUtterances, isEmpty);

        // First invalid reading (clear -> unknown) queues telemetry loss notice.
        source.emitInvalidReading(receivedAt: now);
        await pumpEventQueue();
        expect(controller.state.status, ObstacleAlertStatus.unknown);
        expect(
          controller.state.unknownReason,
          ObstacleUnknownReason.invalidReading,
        );
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        ]);
        expect(engine.stopCount, 0);

        // Second invalid reading (unknown -> unknown) must preserve the pending loss notice.
        now = now.add(const Duration(milliseconds: 200));
        source.emitInvalidReading(receivedAt: now);
        await pumpEventQueue();
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        ]);
        expect(engine.stopCount, 0);

        // Release active call -> plays exactly 1 unknown-status message.
        engine.completeCall(0);
        await pumpEventQueue();
        expect(
          engine.activeText,
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        );

        engine.completeCall(1);
        await pumpEventQueue();
        expect(voiceService.isSpeaking, isFalse);
        expect(engine.spokenTexts, [
          'Active safety notice',
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        ]);

        // Another invalid reading after playback completes must not re-announce.
        now = now.add(const Duration(milliseconds: 200));
        source.emitInvalidReading(receivedAt: now);
        await pumpEventQueue();
        expect(voiceService.pendingUtterances, isEmpty);
        expect(voiceService.isSpeaking, isFalse);
        expect(engine.spokenTexts, [
          'Active safety notice',
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        ]);

        controller.dispose();
        await source.dispose();
        voiceService.dispose();
      },
    );

    test(
      '12. rev3: stale expiry followed by invalid reading preserves and refreshes pending loss notice in place',
      () async {
        final now = DateTime.utc(2026, 12, 16, 16, 1);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          staleAfter: const Duration(milliseconds: 20),
          clock: () => now,
        );

        await voiceService.enqueue(
          'Active safety notice',
          priority: VoicePriority.safety,
        );
        source.emitConnection(true);
        await pumpEventQueue();
        source.emitReading(
          ObstacleReading(
            distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
            level: ObstacleWarningLevel.clear,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        // Let fresh clear expire naturally into staleReading while safety speech stays active.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await pumpEventQueue();
        expect(controller.state.status, ObstacleAlertStatus.unknown);
        expect(
          controller.state.unknownReason,
          ObstacleUnknownReason.staleReading,
        );
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Sensor reading expired. Path status unknown. Simulated telemetry.',
        ]);

        // Invalid reading during stale state must refresh in place without cancelling or duplicating.
        source.emitInvalidReading(
          receivedAt: now.add(const Duration(milliseconds: 50)),
        );
        await pumpEventQueue();
        expect(
          controller.state.unknownReason,
          ObstacleUnknownReason.invalidReading,
        );
        expect(engine.stopCount, 0);
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        ]);

        // Release held speech -> speaks exactly 1 refreshed unknown-status message.
        engine.completeCall(0);
        await pumpEventQueue();
        expect(
          engine.activeText,
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        );
        engine.completeCall(1);
        await pumpEventQueue();
        expect(voiceService.isSpeaking, isFalse);
        expect(engine.spokenTexts, [
          'Active safety notice',
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        ]);

        controller.dispose();
        await source.dispose();
        voiceService.dispose();
      },
    );

    test(
      '13. rev3: fresh clear before playback still cancels preserved pending loss notice',
      () async {
        var now = DateTime.utc(2026, 12, 16, 16, 2);
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          clock: () => now,
        );

        await voiceService.enqueue(
          'Active safety notice',
          priority: VoicePriority.safety,
        );
        source.emitConnection(true);
        await pumpEventQueue();
        source.emitReading(
          ObstacleReading(
            distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
            level: ObstacleWarningLevel.clear,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        source.emitInvalidReading(receivedAt: now);
        await pumpEventQueue();
        now = now.add(const Duration(milliseconds: 100));
        source.emitInvalidReading(receivedAt: now);
        await pumpEventQueue();
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        ]);

        // Fresh recovery before playback must discard the pending loss notice silently.
        now = now.add(const Duration(milliseconds: 100));
        source.emitReading(
          ObstacleReading(
            distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
            level: ObstacleWarningLevel.clear,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        expect(controller.state.status, ObstacleAlertStatus.clear);
        expect(voiceService.pendingUtterances, isEmpty);
        expect(engine.stopCount, 0);

        engine.completeCall(0);
        await pumpEventQueue();
        expect(engine.spokenTexts, ['Active safety notice']);
        expect(voiceService.isSpeaking, isFalse);

        controller.dispose();
        await source.dispose();
        voiceService.dispose();
      },
    );

    test(
      '14. rev2: delayed clear preserves queued loss notice after invalid reading and expired older packet never interrupts for stale loss',
      () async {
        var now = DateTime.utc(2026, 12, 16, 18, 5);
        final sessionStart = now;
        final engine = FakeSpeechEngine();
        final voiceService = VoiceFeedbackService(
          engine: engine,
          clock: () => now,
        );
        final source = FakeObstacleTelemetrySource();
        final controller = ObstacleAlertController.withSharedVoice(
          telemetryPort: source,
          voiceService: voiceService,
          staleAfter: const Duration(seconds: 3),
          clock: () => now,
        );

        await voiceService.enqueue(
          'Active safety notice',
          priority: VoicePriority.safety,
        );
        source.emitConnection(true);
        await pumpEventQueue();

        // T+1s: queue danger, then T+2s: newer invalid reading replaces it with loss notice.
        now = now.add(const Duration(seconds: 1));
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.8,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        now = now.add(const Duration(seconds: 1));
        source.emitInvalidReading(receivedAt: now);
        await pumpEventQueue();
        expect(controller.state.status, ObstacleAlertStatus.unknown);
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        ]);

        // T+2.1s: delayed clear stamped T+1.5s must NOT restore clear or cancel loss notice.
        now = now.add(const Duration(milliseconds: 100));
        source.emitReading(
          ObstacleReading(
            distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
            level: ObstacleWarningLevel.clear,
            receivedAt: now.subtract(const Duration(milliseconds: 600)),
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(controller.state.status, ObstacleAlertStatus.unknown);
        expect(voiceService.pendingUtterances.map((u) => u.text).toList(), [
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        ]);

        // Release active safety notice -> queued telemetry-loss notice plays.
        engine.completeCall(0);
        await pumpEventQueue();
        expect(
          engine.activeText,
          'Invalid sensor reading received. Path status unknown. Simulated telemetry.',
        );
        engine.completeCall(1);
        await pumpEventQueue();

        // T+4s: fresh danger plays; starting scene speech + injecting expired older clear
        // (T+1s) must neither erase danger nor interrupt scene speech.
        now = sessionStart.add(const Duration(seconds: 4));
        source.emitReading(
          ObstacleReading(
            distanceMeters: 0.7,
            level: ObstacleWarningLevel.danger,
            receivedAt: now,
            isSimulated: true,
          ),
        );
        await pumpEventQueue();
        expect(
          engine.activeText,
          'Danger: obstacle 0.7 m ahead. Simulated telemetry.',
        );
        engine.completeCall(2);
        await pumpEventQueue();

        final stopsBeforeOldPacket = engine.stopCount;
        await voiceService.speak('Scene description in progress');
        now = now.add(const Duration(milliseconds: 100));
        source.emitReading(
          ObstacleReading(
            distanceMeters: FakeObstacleTelemetrySource.testClearDistanceMeters,
            level: ObstacleWarningLevel.clear,
            receivedAt: sessionStart.add(const Duration(seconds: 1)),
            isSimulated: true,
          ),
        );
        await pumpEventQueue();

        expect(controller.state.status, ObstacleAlertStatus.danger);
        expect(engine.stopCount, stopsBeforeOldPacket);
        expect(engine.activeText, 'Scene description in progress');

        controller.dispose();
        await source.dispose();
        voiceService.dispose();
      },
    );
  });
}
