import 'dart:async';

import 'package:dio/dio.dart';
import 'package:et_smartglass/features/navigation/services/valhalla_pedestrian_routes.dart';
import 'package:et_smartglass/features/navigation/services/walking_navigation_controller.dart';
import 'package:et_smartglass/features/navigation/services/walking_navigation_ports.dart';
import 'package:et_smartglass/features/voice/models/voice_utterance.dart';
import 'package:et_smartglass/features/voice/services/speech_engine.dart';
import 'package:et_smartglass/features/voice/services/voice_feedback_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _Location implements WalkingLocationSource {
  final StreamController<LocationFix> updates = StreamController.broadcast(
    sync: true,
  );
  final Future<LocationFix> Function() origin;

  _Location(this.origin);

  @override
  Future<LocationFix> current() => origin();

  @override
  Stream<LocationFix> watch() => updates.stream;
}

class _Routes implements PedestrianRouteSource {
  final Future<List<WalkingStep>> Function() response;

  _Routes(this.response);

  @override
  Future<List<WalkingStep>> route(GeoPoint origin, GeoPoint destination) =>
      response();
}

void main() {
  final origin = GeoPoint(9.01, 38.74);
  final turn = GeoPoint(9.011, 38.74);
  final end = GeoPoint(9.011, 38.741);
  final steps = [
    WalkingStep('Continue north.', [origin, turn]),
    WalkingStep('Turn right and continue east.', [turn, end]),
  ];

  testWidgets(
    'advances cues, suppresses stale/inaccurate/off-route guidance and resumes from a reliable fix',
    (tester) async {
      var now = DateTime.utc(2026, 11, 20);
      final location = _Location(() async => LocationFix(origin, 5, now));
      final voice = VoiceFeedbackService(engine: FakeSpeechEngine());
      final guidance = WalkingNavigationController(
        location: location,
        routes: _Routes(() async => steps),
        voice: voice,
        clock: () => now,
      );
      void update(GeoPoint point, {double accuracy = 5}) {
        now = now.add(const Duration(milliseconds: 100));
        location.updates.add(LocationFix(point, accuracy, now));
      }

      try {
        await voice.enqueue('Warning first', priority: VoicePriority.safety);
        await guidance.start(end);
        expect(guidance.instruction, 'Continue north.');
        expect(voice.pendingUtterances.single.text, guidance.instruction);

        update(turn, accuracy: 60);
        expect(guidance.status, WalkingStatus.paused);
        expect(guidance.instruction, isNull);
        expect(
          voice.pendingUtterances.single.text,
          startsWith('Walking guidance paused.'),
        );
        update(turn);
        expect(guidance.instruction, 'Turn right and continue east.');
        expect(voice.pendingUtterances.single.text, guidance.instruction);

        now = now.add(const Duration(seconds: 13));
        await tester.pump(const Duration(seconds: 13));
        expect(guidance.status, WalkingStatus.paused);
        expect(
          voice.pendingUtterances.single.text,
          startsWith('Walking guidance paused.'),
        );
        location.updates.add(
          LocationFix(end, 5, now.subtract(const Duration(seconds: 20))),
        );
        expect(guidance.status, WalkingStatus.paused);

        update(GeoPoint(9.020, 38.740));
        expect(guidance.message, contains('off the walking route'));
        update(GeoPoint(9.011, 38.7405));
        expect(guidance.status, WalkingStatus.guiding);
        update(end);
        expect(guidance.status, WalkingStatus.arrived);
        expect(
          voice.pendingUtterances.single.text,
          'You are near the destination.',
        );
        guidance.stop();
        expect(voice.pendingCount, 0);
      } finally {
        guidance.dispose();
        voice.dispose();
        await location.updates.close();
      }
    },
  );

  testWidgets('GPS loss stops the active cue without stopping safety speech', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 20);
    final engine = FakeSpeechEngine();
    final voice = VoiceFeedbackService(engine: engine);
    final location = _Location(() async => LocationFix(origin, 5, now));
    final guidance = WalkingNavigationController(
      location: location,
      routes: _Routes(() async => steps),
      voice: voice,
      clock: () => now,
    );
    try {
      await guidance.start(end);
      expect(engine.activeText, 'Continue north.');
      now = now.add(const Duration(milliseconds: 100));
      location.updates.add(LocationFix(origin, 60, now));
      await tester.pump();
      expect(engine.stopCount, 1);
      expect(engine.activeText, startsWith('Walking guidance paused.'));
      now = now.add(const Duration(milliseconds: 100));
      location.updates.add(LocationFix(origin, 70, now));
      await tester.pump();
      expect(engine.stopCount, 1);

      await voice.enqueue('Warning', priority: VoicePriority.safety);
      expect(engine.stopCount, 2);
      guidance.stop();
      await tester.pump();
      expect(engine.stopCount, 2);
      expect(engine.activeText, 'Warning');
    } finally {
      guidance.dispose();
      voice.dispose();
      await location.updates.close();
    }
  });

  test(
    'reports permission and network failures and ignores a stopped request',
    () async {
      var permission = false;
      var requests = 0;
      final pendingRoute = Completer<List<WalkingStep>>();
      final now = DateTime.utc(2026, 11, 20);
      final location = _Location(() async {
        if (!permission) {
          throw const WalkingLocationException(
            'Location permission is required.',
          );
        }
        return LocationFix(origin, 5, now);
      });
      final guidance = WalkingNavigationController(
        location: location,
        routes: _Routes(() {
          if (requests++ == 0) return Future.error(Exception('network lost'));
          return pendingRoute.future;
        }),
        clock: () => now,
      );
      addTearDown(() async {
        guidance.dispose();
        await location.updates.close();
      });

      await guidance.start(end);
      expect(guidance.message, contains('permission'));
      expect(requests, 0);
      permission = true;
      await guidance.start(end);
      expect(guidance.status, WalkingStatus.noRoute);

      final start = guidance.start(end);
      await pumpEventQueue();
      expect(guidance.status, WalkingStatus.routing);
      guidance.stop();
      pendingRoute.complete(steps);
      await start;
      expect(guidance.status, WalkingStatus.idle);
      expect(guidance.instruction, isNull);
    },
  );

  test('requests pedestrian costing and validates maneuver geometry', () async {
    final dio = Dio();
    addTearDown(dio.close);
    final payload = {
      'trip': {
        'status': 0,
        'legs': [
          {
            'shape': '??o}@?',
            'maneuvers': [
              {
                'instruction': 'Continue north.',
                'begin_shape_index': 0,
                'end_shape_index': 1,
              },
              {
                'instruction': 'Arrive.',
                'begin_shape_index': 1,
                'end_shape_index': 1,
              },
            ],
          },
        ],
      },
    };
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          expect(request.method, 'POST');
          expect(request.data['costing'], 'pedestrian');
          expect(request.data['locations'][0], {'lat': 9.01, 'lon': 38.74});
          expect(request.data['locations'][1], {'lat': 9.011, 'lon': 38.741});
          handler.resolve(
            Response(requestOptions: request, statusCode: 200, data: payload),
          );
        },
      ),
    );
    final provider = ValhallaPedestrianRoutes(
      Uri.parse('https://route.example/route'),
      dio: dio,
    );
    final route = await provider.route(origin, end);
    expect(route.single.instruction, 'Continue north.');
    expect(route.single.geometry, hasLength(2));
    expect(route.single.end.latitude, 0.001);
    expect(
      () => ValhallaPedestrianRoutes.parseSteps({
        'trip': {'status': 2},
      }),
      throwsFormatException,
    );
  });
}
