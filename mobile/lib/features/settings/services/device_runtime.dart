import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:et_smartglass/features/bluetooth/services/android_glasses_ble_transport.dart';
import 'package:et_smartglass/features/bluetooth/services/glasses_ble_controller.dart';
import 'package:et_smartglass/features/bluetooth/services/glasses_ble_profile.dart';
import 'package:et_smartglass/features/bluetooth/services/glasses_ble_transport.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_controller.dart';
import 'package:et_smartglass/features/camera/services/glasses_snapshot_client.dart';
import 'package:et_smartglass/features/navigation/services/phone_walking_location.dart';
import 'package:et_smartglass/features/navigation/services/valhalla_pedestrian_routes.dart';
import 'package:et_smartglass/features/navigation/services/walking_navigation_controller.dart';
import 'package:et_smartglass/features/settings/services/device_settings.dart';
import 'package:et_smartglass/features/voice/services/voice_feedback_service.dart';

class DeviceRuntime extends ChangeNotifier {
  final DeviceSettings defaults;
  final Future<String?> Function(String) read;
  final Future<void> Function(String, String) write;
  final VoiceFeedbackService? voice;
  final bool android;
  final bool supportsCamera;
  final GlassesBleTransport Function(GlassesBleProfile) makeTransport;

  DeviceSettings settings;
  GlassesSnapshotClient? camera;
  GlassesBleController? ble;
  ObstacleAlertController? obstacleAlerts;
  ValhallaPedestrianRoutes? _routes;
  Future<void> _pending = Future.value();
  bool _disposed = false;

  DeviceRuntime({
    required this.defaults,
    required this.read,
    required this.write,
    required this.android,
    required this.supportsCamera,
    this.voice,
    this.makeTransport = AndroidGlassesBleTransport.new,
  }) : settings = defaults {
    _install(defaults, first: true);
  }

  Future<void> load() async {
    try {
      final value = await read(DeviceSettings.storageKey);
      if (value != null && value != 'null' && !_disposed) {
        _install(DeviceSettings.decode(value));
      }
    } on Exception {
      // Keep each usable build default when the saved value cannot be loaded.
    }
  }

  Future<void> apply(DeviceSettings next) => _save(next, next.encode());

  Future<void> reset() => _save(defaults, 'null');

  Future<void> _save(DeviceSettings next, String encoded) {
    final result = _pending.then((_) async {
      if (_disposed) return;
      await write(DeviceSettings.storageKey, encoded);
      if (!_disposed) _install(next);
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  void _install(DeviceSettings next, {bool first = false}) {
    final old = settings;
    settings = next;
    if (first ||
        old.cameraEndpoint != next.cameraEndpoint ||
        old.cameraTimeoutSeconds != next.cameraTimeoutSeconds) {
      final endpoint = next.cameraEndpoint;
      camera = supportsCamera && endpoint != null
          ? GlassesSnapshotClient(
              endpoint,
              timeout: Duration(seconds: next.cameraTimeoutSeconds),
            )
          : null;
    }
    if (first || old.bleDefinition != next.bleDefinition) {
      obstacleAlerts?.dispose();
      ble?.dispose();
      final profile = next.bleProfile;
      final device = android && profile != null
          ? GlassesBleController(
              profile: profile,
              transport: makeTransport(profile),
              voice: voice,
            )
          : null;
      ble = device;
      final speech = voice;
      obstacleAlerts = device == null
          ? null
          : speech == null
          ? ObstacleAlertController(telemetryPort: device)
          : ObstacleAlertController.withSharedVoice(
              telemetryPort: device,
              voiceService: speech,
            );
    }
    if (first || old.walkingEndpoint != next.walkingEndpoint) {
      final endpoint = next.walkingEndpoint;
      _routes = android && endpoint != null
          ? ValhallaPedestrianRoutes(endpoint)
          : null;
    }
    if (!first) notifyListeners();
  }

  WalkingNavigationController Function()? get createNavigation {
    final routes = _routes;
    if (routes == null) return null;
    return () => WalkingNavigationController(
      location: const PhoneWalkingLocation(),
      routes: routes,
      voice: voice,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    obstacleAlerts?.dispose();
    ble?.dispose();
    super.dispose();
  }
}
