import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:et_smartglass/features/navigation/services/walking_navigation_ports.dart';
import 'package:et_smartglass/features/voice/models/voice_utterance.dart';
import 'package:et_smartglass/features/voice/services/voice_feedback_service.dart';

enum WalkingStatus {
  idle,
  acquiring,
  routing,
  guiding,
  paused,
  noRoute,
  arrived,
}

class WalkingNavigationController extends ChangeNotifier {
  static const _voiceSource = 'pedestrian-navigation';
  static const _maxAccuracyMeters = 25.0;
  static const _offRouteMeters = 45.0;
  static const _endWithinMeters = 14.0;

  final WalkingLocationSource location;
  final PedestrianRouteSource routes;
  final VoiceFeedbackService? voice;
  final Duration staleAfter;
  final DateTime Function() _clock;

  WalkingStatus status = WalkingStatus.idle;
  String message = 'Enter the destination coordinates.';
  StreamSubscription<LocationFix>? _fixes;
  Timer? _staleTimer;
  List<WalkingStep> _steps = const [];
  int _step = 0;
  int _generation = 0;
  DateTime? _lastFix;
  bool _disposed = false;

  WalkingNavigationController({
    required this.location,
    required this.routes,
    this.voice,
    this.staleAfter = const Duration(seconds: 12),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  String? get instruction =>
      status == WalkingStatus.guiding && _steps.isNotEmpty
      ? _steps[_step].instruction
      : null;

  Future<void> start(GeoPoint destination) async {
    if (_disposed) return;
    _clear();
    final generation = _generation;
    _set(WalkingStatus.acquiring, 'Getting a precise location…');
    LocationFix origin;
    try {
      origin = await location.current();
    } on Exception catch (error) {
      if (generation == _generation) {
        _set(
          WalkingStatus.paused,
          error is WalkingLocationException
              ? error.message
              : 'Phone location is unavailable.',
        );
      }
      return;
    }
    if (generation != _generation) return;
    if (!_usable(origin)) {
      _set(
        WalkingStatus.paused,
        'The location is stale or imprecise. Try again outdoors.',
      );
      return;
    }

    _set(WalkingStatus.routing, 'Requesting a walking route…');
    List<WalkingStep> steps;
    try {
      steps = await routes.route(origin.point, destination);
    } on Exception {
      if (generation == _generation) {
        _set(
          WalkingStatus.noRoute,
          'The walking route is unavailable. Check the connection and destination.',
        );
      }
      return;
    } on ArgumentError {
      if (generation == _generation) {
        _set(
          WalkingStatus.noRoute,
          'The routing service returned invalid geometry.',
        );
      }
      return;
    }
    if (generation != _generation) return;
    if (steps.isEmpty) {
      _set(
        WalkingStatus.noRoute,
        'No walking route was returned for this destination.',
      );
      return;
    }

    _steps = steps;
    _update(origin);
    try {
      final fixes = location.watch().listen(
        (fix) {
          if (generation == _generation) _update(fix);
        },
        onError: (Object _) {
          if (generation == _generation) _pause('GPS updates are unavailable.');
        },
        onDone: () {
          if (generation == _generation) {
            _pause('GPS updates ended. Start guidance again.');
          }
        },
      );
      if (generation == _generation) {
        _fixes = fixes;
      } else {
        unawaited(fixes.cancel());
      }
    } on Exception {
      if (generation == _generation) _pause('GPS updates could not start.');
    }
  }

  bool _usable(LocationFix fix) {
    final age = _clock().difference(fix.recordedAt);
    return !age.isNegative &&
        age < staleAfter &&
        fix.accuracyMeters.isFinite &&
        fix.accuracyMeters > 0 &&
        fix.accuracyMeters <= _maxAccuracyMeters;
  }

  void _update(LocationFix fix) {
    final lastFix = _lastFix;
    if (lastFix != null && fix.recordedAt.isBefore(lastFix)) return;
    if (!_usable(fix)) {
      _pause(
        'Location accuracy is too low or the fix is old. Guidance paused.',
      );
      return;
    }
    _lastFix = fix.recordedAt;
    _staleTimer?.cancel();
    _staleTimer = Timer(
      staleAfter - _clock().difference(fix.recordedAt),
      () => _pause('GPS updates stopped. Guidance paused.'),
    );

    final current = _steps[_step];
    if (current.distanceFrom(fix.point) > _offRouteMeters) {
      _pause(
        'You may be off the walking route. Return to it or request a new route.',
      );
      return;
    }
    var advanced = false;
    if (current.end.distanceTo(fix.point) <= _endWithinMeters) {
      if (_step == _steps.length - 1) {
        _clear();
        _set(WalkingStatus.arrived, 'You are near the destination.');
        _announce('You are near the destination.');
        return;
      }
      _step++;
      advanced = true;
    }
    if (advanced || status != WalkingStatus.guiding) {
      _cancelCue();
      _set(WalkingStatus.guiding, 'Walking guidance active.');
      _announce(_steps[_step].instruction);
    }
  }

  void _announce(String instruction) => unawaited(
    voice?.enqueue(
      instruction,
      priority: VoicePriority.navigation,
      sourceKey: _voiceSource,
    ),
  );

  void _cancelCue() => unawaited(
    voice?.cancelBySource(_voiceSource, priority: VoicePriority.navigation),
  );

  void _pause(String reason) {
    _staleTimer?.cancel();
    final hadGuidance = status == WalkingStatus.guiding;
    if (status != WalkingStatus.paused || message != reason) {
      _set(WalkingStatus.paused, reason);
    }
    if (hadGuidance) {
      _cancelCue();
      _announce('Walking guidance paused. Check your position.');
    }
  }

  void stop() {
    if (_disposed) return;
    _clear();
    _set(WalkingStatus.idle, 'Enter the destination coordinates.');
  }

  void _set(WalkingStatus next, String text) {
    status = next;
    message = text;
    notifyListeners();
  }

  void _clear() {
    _generation++;
    unawaited(_fixes?.cancel());
    _fixes = null;
    _staleTimer?.cancel();
    _staleTimer = null;
    _steps = const [];
    _step = 0;
    _lastFix = null;
    _cancelCue();
  }

  @override
  void dispose() {
    _disposed = true;
    _clear();
    super.dispose();
  }
}
