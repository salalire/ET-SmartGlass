import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/features/voice/models/voice_utterance.dart';
import 'package:et_smartglass/features/voice/services/speech_engine.dart';
import 'package:et_smartglass/features/voice/services/voice_feedback_service.dart';

class _ControlledStopEngine extends FakeSpeechEngine {
  final _stops = <Completer<void>>[];
  int _synchronousFailures = 0;
  Object? synchronousStopError;

  @override
  int get stopCount => _stops.length + _synchronousFailures;

  @override
  Future<void> stop() {
    final error = synchronousStopError;
    if (error != null) {
      synchronousStopError = null;
      _synchronousFailures++;
      throw error;
    }
    final stop = Completer<void>();
    _stops.add(stop);
    return stop.future;
  }

  Future<void> completeStop(int index) async {
    await super.stop();
    _stops[index].complete();
  }

  void failStop(int index, Object error) {
    _stops[index].completeError(error);
  }
}

void main() {
  group('VoiceUtterance & VoicePriority', () {
    test('enforces priority order safety > navigation > scene', () {
      expect(VoicePriority.safety.outranks(VoicePriority.navigation), isTrue);
      expect(VoicePriority.safety.outranks(VoicePriority.scene), isTrue);
      expect(VoicePriority.navigation.outranks(VoicePriority.scene), isTrue);

      expect(VoicePriority.navigation.outranks(VoicePriority.safety), isFalse);
      expect(VoicePriority.scene.outranks(VoicePriority.navigation), isFalse);
      expect(VoicePriority.safety.outranks(VoicePriority.safety), isFalse);
    });

    test('trims text and id and rejects blank values', () {
      final now = DateTime.utc(2026, 12, 15, 17, 0);
      final utterance = VoiceUtterance(
        id: ' utt-1 ',
        text: '  Obstacle ahead  ',
        priority: VoicePriority.safety,
        enqueuedAt: now,
      );

      expect(utterance.id, 'utt-1');
      expect(utterance.text, 'Obstacle ahead');
      expect(utterance.priority, VoicePriority.safety);
      expect(utterance.enqueuedAt, now);

      expect(
        () => VoiceUtterance(
          id: '   ',
          text: 'Valid',
          priority: VoicePriority.scene,
          enqueuedAt: now,
        ),
        throwsArgumentError,
      );
      expect(
        () => VoiceUtterance(
          id: 'utt-2',
          text: ' \n\t ',
          priority: VoicePriority.scene,
          enqueuedAt: now,
        ),
        throwsArgumentError,
      );
    });
  });

  group('VoiceFeedbackService', () {
    test('validates maxQueueLength and satisfies VoiceFeedbackPort', () async {
      final engine = FakeSpeechEngine();
      expect(engine.isSimulated, isTrue);

      expect(
        () => VoiceFeedbackService(engine: engine, maxQueueLength: 0),
        throwsArgumentError,
      );

      final service = VoiceFeedbackService(
        engine: engine,
        clock: () => DateTime.utc(2026, 12, 15, 17, 5),
      );
      final VoiceFeedbackPort port = service;

      await port.speak('First scene');
      expect(service.isSpeaking, isTrue);
      expect(service.activeUtterance?.priority, VoicePriority.scene);
      expect(service.activeUtterance?.text, 'First scene');
      expect(engine.spokenTexts, ['First scene']);

      await port.stop();
      expect(service.isSpeaking, isFalse);
      expect(service.pendingCount, 0);
      expect(engine.stopCount, 1);

      service.dispose();
    });

    test(
      'plays equal-priority utterances sequentially without overlap',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine);

        await service.speak('Scene 1');
        await service.speak('Scene 2');
        await service.speak('Scene 3');

        expect(engine.spokenTexts, ['Scene 1']);
        expect(service.activeUtterance?.text, 'Scene 1');
        expect(service.pendingCount, 2);

        engine.completeCall(0);
        await pumpEventQueue();
        expect(engine.spokenTexts, ['Scene 1', 'Scene 2']);
        expect(service.activeUtterance?.text, 'Scene 2');
        expect(service.pendingCount, 1);

        engine.completeCall(1);
        await pumpEventQueue();
        expect(engine.spokenTexts, ['Scene 1', 'Scene 2', 'Scene 3']);
        expect(service.activeUtterance?.text, 'Scene 3');
        expect(service.pendingCount, 0);

        engine.completeCall(2);
        await pumpEventQueue();
        expect(service.isSpeaking, isFalse);
        expect(service.activeUtterance, isNull);

        service.dispose();
      },
    );

    test(
      'overlapping stops cancel queued work without releasing playback early',
      () async {
        final engine = _ControlledStopEngine();
        final service = VoiceFeedbackService(engine: engine);
        addTearDown(service.dispose);
        await service.speak('A');

        final firstStop = service.stop();
        await service.speak('B');
        expect(engine.attemptedTexts, ['A']);
        expect(service.pendingUtterances.single.text, 'B');

        final secondStop = service.stop();
        await service.speak('C');
        expect(engine.stopCount, 1);
        expect(engine.attemptedTexts, ['A']);
        expect(service.pendingUtterances.single.text, 'C');

        await engine.completeStop(0);
        await Future.wait([firstStop, secondStop]);
        expect(engine.attemptedTexts, ['A', 'C']);
        engine.completeCall(0);
        await pumpEventQueue();
        expect(service.activeUtterance?.text, 'C');
      },
    );

    test(
      'a listener can stop an active selection before it reaches the engine',
      () async {
        final engine = _ControlledStopEngine();
        final service = VoiceFeedbackService(engine: engine);
        addTearDown(service.dispose);
        Future<void>? stop;
        service.addListener(() {
          if (service.activeUtterance?.text == 'A') {
            stop = service.stop();
          }
        });

        await service.speak('A');
        expect(engine.attemptedTexts, isEmpty);
        expect(engine.stopCount, 1);

        await service.speak('B');
        expect(engine.attemptedTexts, isEmpty);
        await engine.completeStop(0);
        await stop!;
        expect(engine.attemptedTexts, ['B']);
      },
    );

    test(
      'a listener can preempt an active selection before it reaches the engine',
      () async {
        final engine = _ControlledStopEngine();
        final service = VoiceFeedbackService(engine: engine);
        addTearDown(service.dispose);
        Future<void>? preemption;
        service.addListener(() {
          if (service.activeUtterance?.text == 'A') {
            preemption = service.enqueue(
              'Warning',
              priority: VoicePriority.safety,
            );
          }
        });

        await service.speak('A');
        expect(engine.attemptedTexts, isEmpty);
        expect(engine.stopCount, 1);
        await engine.completeStop(0);
        await preemption!;
        expect(engine.attemptedTexts, ['Warning']);
      },
    );

    test(
      'dispose coalesces with preemption and blocks queued work after stop',
      () async {
        final engine = _ControlledStopEngine();
        final service = VoiceFeedbackService(engine: engine);
        await service.speak('A');
        final preemption = service.enqueue(
          'Warning',
          priority: VoicePriority.safety,
        );
        service.dispose();

        expect(engine.stopCount, 1);
        await engine.completeStop(0);
        await preemption;
        engine.completeCall(0);
        await pumpEventQueue();
        expect(engine.attemptedTexts, ['A']);
        expect(service.pendingCount, 0);
        expect(service.activeUtterance, isNull);
      },
    );

    for (final synchronous in [false, true]) {
      test(
        'keeps a warning queued after stop fails (synchronous: $synchronous)',
        () async {
          final engine = _ControlledStopEngine();
          final service = VoiceFeedbackService(engine: engine);
          addTearDown(service.dispose);
          final failure = StateError('playback continues');
          Object? observedError;
          service.addListener(() => observedError = service.lastError);
          await service.speak('Scene');
          if (synchronous) engine.synchronousStopError = failure;

          final preemption = service.enqueue(
            'Warning',
            priority: VoicePriority.safety,
          );
          if (!synchronous) engine.failStop(0, failure);
          await preemption;

          expect(observedError, same(failure));
          expect(engine.activeText, 'Scene');
          expect(service.activeUtterance?.text, 'Scene');
          expect(service.pendingUtterances.single.text, 'Warning');
          expect(engine.attemptedTexts, ['Scene']);

          engine.completeCall(0);
          await pumpEventQueue();
          expect(engine.attemptedTexts, ['Scene', 'Warning']);
          expect(service.activeUtterance?.text, 'Warning');
        },
      );
    }

    test(
      'a higher-priority request retries an unsuccessful explicit stop',
      () async {
        final engine = _ControlledStopEngine();
        final service = VoiceFeedbackService(engine: engine);
        addTearDown(service.dispose);
        await service.speak('Scene');

        final stop = service.stop();
        engine.failStop(0, StateError('playback continues'));
        await stop;
        await service.speak('Other scene');
        expect(engine.attemptedTexts, ['Scene']);

        final preemption = service.enqueue(
          'Warning',
          priority: VoicePriority.safety,
        );
        expect(engine.stopCount, 2);
        expect(engine.attemptedTexts, ['Scene']);
        await engine.completeStop(1);
        await preemption;
        expect(engine.attemptedTexts, ['Scene', 'Warning']);

        engine.completeCall(0);
        await pumpEventQueue();
        expect(service.activeUtterance?.text, 'Warning');
      },
    );

    test(
      'disposing after a failed interruption drops the pending warning',
      () async {
        final engine = _ControlledStopEngine();
        final service = VoiceFeedbackService(engine: engine);
        await service.speak('Scene');
        final preemption = service.enqueue(
          'Warning',
          priority: VoicePriority.safety,
        );
        engine.failStop(0, StateError('playback continues'));
        await preemption;

        service.dispose();
        engine.failStop(1, StateError('playback still continues'));
        engine.completeCall(0);
        await pumpEventQueue();
        expect(service.pendingCount, 0);
        expect(service.isSpeaking, isFalse);
        expect(engine.attemptedTexts, ['Scene']);
      },
    );

    test(
      'counterexample 1: safety preempts mid-speech scene and drops stale scene items',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine);

        await service.enqueue('Scene 1', priority: VoicePriority.scene);
        await service.enqueue('Scene 2', priority: VoicePriority.scene);
        await service.enqueue('Scene 3', priority: VoicePriority.scene);
        expect(service.pendingCount, 2);
        expect(engine.spokenTexts, ['Scene 1']);

        await service.enqueue(
          'Danger: stop immediately',
          priority: VoicePriority.safety,
        );

        expect(engine.stopCount, 1);
        expect(service.pendingCount, 0);
        expect(service.activeUtterance?.priority, VoicePriority.safety);
        expect(service.activeUtterance?.text, 'Danger: stop immediately');
        expect(engine.activeText, 'Danger: stop immediately');
        expect(engine.spokenTexts, ['Scene 1', 'Danger: stop immediately']);

        engine.completeCall(1);
        await pumpEventQueue();
        expect(service.isSpeaking, isFalse);
        expect(engine.spokenTexts, ['Scene 1', 'Danger: stop immediately']);

        service.dispose();
      },
    );

    test(
      'navigation preempts scene, safety preempts navigation, and lower never preempts higher',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine);

        await service.enqueue('Scene active', priority: VoicePriority.scene);
        await service.enqueue('Scene stale', priority: VoicePriority.scene);
        await service.enqueue('Turn left', priority: VoicePriority.navigation);

        expect(engine.stopCount, 1);
        expect(service.pendingCount, 0);
        expect(service.activeUtterance?.text, 'Turn left');

        // Lower-priority scene waits and does not preempt navigation.
        await service.enqueue('Scene after nav', priority: VoicePriority.scene);
        expect(engine.stopCount, 1);
        expect(service.activeUtterance?.text, 'Turn left');
        expect(service.pendingCount, 1);

        // Safety preempts active navigation and clears queued scene.
        await service.enqueue('Drop-off ahead', priority: VoicePriority.safety);
        expect(engine.stopCount, 2);
        expect(service.pendingCount, 0);
        expect(service.activeUtterance?.text, 'Drop-off ahead');

        // Lower/equal arrivals never preempt active safety; higher queued tier evicts lower queued tier.
        await service.enqueue('Scene low', priority: VoicePriority.scene);
        await service.enqueue('Nav mid', priority: VoicePriority.navigation);
        expect(service.pendingUtterances.map((u) => u.text).toList(), [
          'Nav mid',
        ]);

        await service.enqueue('Safety second', priority: VoicePriority.safety);
        await service.enqueue(
          'Nav after safety',
          priority: VoicePriority.navigation,
        );
        expect(engine.stopCount, 2);
        expect(service.activeUtterance?.text, 'Drop-off ahead');
        expect(service.pendingUtterances.map((u) => u.text).toList(), [
          'Safety second',
          'Nav after safety',
        ]);

        service.dispose();
      },
    );

    test(
      'counterexample 2: stale completion or error after preemption never disturbs active safety',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine);

        await service.enqueue('Old scene', priority: VoicePriority.scene);
        await service.enqueue('Safety alert', priority: VoicePriority.safety);
        expect(service.activeUtterance?.text, 'Safety alert');
        expect(engine.isCallCompleted(0), isFalse);

        // Old scene completer resolves late while safety is active.
        engine.completeCall(0);
        await pumpEventQueue();
        expect(service.isSpeaking, isTrue);
        expect(service.activeUtterance?.text, 'Safety alert');
        expect(engine.stopCount, 1);

        // Completing safety finishes normally.
        engine.completeCall(1);
        await pumpEventQueue();
        expect(service.isSpeaking, isFalse);

        // Repeat verifying stale late async error also leaves active safety intact.
        await service.enqueue('Old scene 2', priority: VoicePriority.scene);
        await service.enqueue('Second safety', priority: VoicePriority.safety);
        expect(service.activeUtterance?.text, 'Second safety');

        engine.failCall(2, StateError('stale driver failure'));
        await pumpEventQueue();
        expect(service.isSpeaking, isTrue);
        expect(service.activeUtterance?.text, 'Second safety');

        engine.completeCall(3);
        await pumpEventQueue();
        expect(service.isSpeaking, isFalse);

        service.dispose();
      },
    );

    test(
      'counterexample 3: blank input never preempts active safety or calls engine.speak',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine);

        await service.enqueue('  \n\t ');
        expect(engine.attemptedTexts, isEmpty);
        expect(engine.stopCount, 0);
        expect(service.isSpeaking, isFalse);

        await service.enqueue('Safety active', priority: VoicePriority.safety);
        await service.enqueue('  \n\t ', priority: VoicePriority.safety);

        expect(engine.stopCount, 0);
        expect(engine.attemptedTexts, ['Safety active']);
        expect(service.activeUtterance?.text, 'Safety active');
        expect(service.pendingCount, 0);

        service.dispose();
      },
    );

    test(
      'counterexample 4: recovers from sync/async engine errors and enforces bounded queue',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine, maxQueueLength: 3);

        // Sync error on utterance #1 cleanly advances to #2.
        await service.enqueue('Gate opener', priority: VoicePriority.scene);
        engine.failNextSpeak(
          StateError('sync driver unavailable'),
          synchronous: true,
        );
        await service.enqueue('Bad sync 1', priority: VoicePriority.scene);
        await service.enqueue('Good 2', priority: VoicePriority.scene);

        engine.completeCall(0);
        await pumpEventQueue();
        expect(service.lastError, isA<StateError>());
        expect(service.activeUtterance?.text, 'Good 2');
        expect(engine.attemptedTexts, ['Gate opener', 'Bad sync 1', 'Good 2']);
        expect(engine.spokenTexts, ['Gate opener', 'Good 2']);

        // Async error on next queued item also advances cleanly.
        engine.failNextSpeak(
          Exception('async audio focus lost'),
          synchronous: false,
        );
        await service.enqueue('Bad async 3', priority: VoicePriority.scene);
        await service.enqueue('Good 4', priority: VoicePriority.scene);

        engine.completeCall(1);
        await pumpEventQueue();
        expect(service.lastError, isA<Exception>());
        expect(service.activeUtterance?.text, 'Good 4');

        // Flooding 15 scene items keeps pending <= 3 (freshest 3) and lets safety preempt.
        for (var i = 1; i <= 15; i++) {
          await service.enqueue('Flood $i', priority: VoicePriority.scene);
        }
        expect(service.pendingCount, 3);
        expect(service.pendingUtterances.map((u) => u.text).toList(), [
          'Flood 13',
          'Flood 14',
          'Flood 15',
        ]);

        await service.enqueue(
          'Emergency preempt',
          priority: VoicePriority.safety,
        );
        expect(service.pendingCount, 0);
        expect(service.activeUtterance?.text, 'Emergency preempt');
        expect(engine.activeText, 'Emergency preempt');

        service.dispose();
      },
    );

    test(
      'does not let lower-priority spam evict queued higher-priority items',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine, maxQueueLength: 2);

        await service.enqueue('Safety hold', priority: VoicePriority.safety);
        await service.enqueue('Nav 1', priority: VoicePriority.navigation);
        await service.enqueue('Nav 2', priority: VoicePriority.navigation);
        await service.enqueue('Scene dropped', priority: VoicePriority.scene);

        expect(service.pendingCount, 2);
        expect(service.pendingUtterances.map((u) => u.text).toList(), [
          'Nav 1',
          'Nav 2',
        ]);

        service.dispose();
      },
    );

    test(
      'stop and dispose remain safe when engine.stop throws and ignore post-dispose calls',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine);

        await service.enqueue('Active', priority: VoicePriority.scene);
        engine.failNextStop(StateError('stop failure'), synchronous: false);
        await service.stop();
        expect(service.lastError, isA<StateError>());
        expect(service.isSpeaking, isFalse);

        await service.enqueue('Active 2', priority: VoicePriority.scene);
        engine.failNextStop(
          StateError('dispose stop failure'),
          synchronous: true,
        );
        service.dispose();
        expect(service.isDisposed, isTrue);
        expect(service.isSpeaking, isFalse);
        expect(service.lastError, isA<StateError>());

        // Post-dispose calls are safely ignored.
        await service.speak('Ignored after dispose');
        await service.enqueue('Ignored safety', priority: VoicePriority.safety);
        await service.stop();
        service.dispose();

        expect(engine.spokenTexts, ['Active', 'Active 2']);
      },
    );

    test(
      'reports accepted queue changes, including replacements at capacity',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine, maxQueueLength: 1);
        addTearDown(service.dispose);
        final pendingSnapshots = <List<String>>[];
        service.addListener(() {
          pendingSnapshots.add(
            service.pendingUtterances.map((u) => u.text).toList(),
          );
        });

        await service.enqueue('A', priority: VoicePriority.safety);
        expect(pendingSnapshots, [<String>[]]);
        await service.enqueue('B', priority: VoicePriority.safety);
        expect(pendingSnapshots, [
          [],
          ['B'],
        ]);
        await service.enqueue(
          'C',
          priority: VoicePriority.safety,
          sourceKey: 'obstacle',
        );
        expect(pendingSnapshots, [
          [],
          ['B'],
          ['C'],
        ]);
        await service.enqueue(
          'Updated C',
          priority: VoicePriority.safety,
          sourceKey: 'obstacle',
        );
        expect(pendingSnapshots, [
          [],
          ['B'],
          ['C'],
          ['Updated C'],
        ]);

        await service.speak('Rejected lower priority');
        await service.speak('  ');
        expect(pendingSnapshots, [
          [],
          ['B'],
          ['C'],
          ['Updated C'],
        ]);
        expect(engine.attemptedTexts, ['A']);
      },
    );

    for (final cancel in [false, true]) {
      test(
        'listener can act on a newly pending utterance (cancel: $cancel)',
        () async {
          final engine = _ControlledStopEngine();
          final service = VoiceFeedbackService(engine: engine);
          addTearDown(service.dispose);
          Future<void>? interruption;
          service.addListener(() {
            if (service.pendingUtterances.any((u) => u.text == 'B')) {
              interruption = cancel
                  ? service.stop()
                  : service.enqueue('Warning', priority: VoicePriority.safety);
            }
          });

          await service.speak('A');
          await service.speak('B');
          expect(engine.stopCount, 1);
          expect(engine.attemptedTexts, ['A']);
          await engine.completeStop(0);
          await interruption!;
          expect(engine.attemptedTexts, cancel ? ['A'] : ['A', 'Warning']);
          expect(service.pendingCount, 0);
        },
      );
    }

    test(
      'cancelPendingBySource enforces source, priority, notification, and dispose guards',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine);
        var notifications = 0;
        service.addListener(() => notifications++);

        await service.enqueue(
          'Active hold',
          priority: VoicePriority.safety,
          sourceKey: 'active_source',
        );
        await service.enqueue(
          'First safety',
          priority: VoicePriority.safety,
          sourceKey: 'first_safety',
        );
        await service.enqueue(
          'Obstacle alert',
          priority: VoicePriority.safety,
          sourceKey: 'obstacle_alert',
        );
        await service.enqueue(
          'Other safety',
          priority: VoicePriority.safety,
          sourceKey: 'other_safety',
        );
        final baselineNotifications = notifications;

        expect(service.cancelPendingBySource('   '), isFalse);
        expect(service.cancelPendingBySource('missing'), isFalse);
        expect(
          service.cancelPendingBySource(
            'obstacle_alert',
            priority: VoicePriority.navigation,
          ),
          isFalse,
        );
        expect(notifications, baselineNotifications);

        expect(
          service.cancelPendingBySource(
            '  obstacle_alert  ',
            priority: VoicePriority.safety,
          ),
          isTrue,
        );
        expect(notifications, baselineNotifications + 1);
        expect(service.activeUtterance?.text, 'Active hold');
        expect(service.pendingUtterances.map((u) => u.text).toList(), [
          'First safety',
          'Other safety',
        ]);

        // Unrelated active item stays uninterrupted; repeating cancel returns false.
        expect(service.cancelPendingBySource('active_source'), isFalse);
        expect(engine.stopCount, 0);

        service.dispose();
        expect(service.cancelPendingBySource('other_safety'), isFalse);
      },
    );

    test(
      'updatePendingBySource updates matching pending item in-place without redundant notifications',
      () async {
        final engine = FakeSpeechEngine();
        final service = VoiceFeedbackService(engine: engine);
        var notifications = 0;
        service.addListener(() => notifications++);

        await service.enqueue(
          'Active safety',
          priority: VoicePriority.safety,
          sourceKey: 'active_source',
        );
        await service.enqueue(
          'Leading other',
          priority: VoicePriority.safety,
          sourceKey: 'other_a',
        );
        await service.enqueue(
          'Obstacle 0.8 m',
          priority: VoicePriority.safety,
          sourceKey: 'obstacle_alert',
        );
        await service.enqueue(
          'Trailing other',
          priority: VoicePriority.safety,
          sourceKey: 'other_b',
        );
        final baselineNotifications = notifications;

        expect(service.updatePendingBySource('   ', 'New text'), isFalse);
        expect(service.updatePendingBySource('obstacle_alert', '   '), isFalse);
        expect(service.updatePendingBySource('missing', 'New text'), isFalse);
        expect(
          service.updatePendingBySource(
            'obstacle_alert',
            'Wrong priority',
            priority: VoicePriority.navigation,
          ),
          isFalse,
        );
        expect(notifications, baselineNotifications);

        // No-op update with identical trimmed text skips spurious notifyListeners.
        expect(
          service.updatePendingBySource(
            'obstacle_alert',
            '  Obstacle 0.8 m  ',
            priority: VoicePriority.safety,
          ),
          isTrue,
        );
        expect(notifications, baselineNotifications);

        // Changed text updates in-place preserving FIFO position cleanly.
        expect(
          service.updatePendingBySource(
            '  obstacle_alert  ',
            '  Obstacle 0.3 m  ',
            priority: VoicePriority.safety,
          ),
          isTrue,
        );
        expect(notifications, baselineNotifications + 1);
        expect(service.pendingUtterances.map((u) => u.text).toList(), [
          'Leading other',
          'Obstacle 0.3 m',
          'Trailing other',
        ]);

        // Unmatched active source is not queued or altered.
        expect(
          service.updatePendingBySource('active_source', 'Should not enqueue'),
          isFalse,
        );
        expect(service.pendingCount, 3);

        service.dispose();
        expect(
          service.updatePendingBySource('other_a', 'After dispose'),
          isFalse,
        );
      },
    );
  });
}
