import 'dart:convert';

import 'package:et_smartglass/features/bluetooth/services/glasses_ble_profile.dart';
import 'package:et_smartglass/features/camera/services/glasses_snapshot_client.dart';

/// Device configuration saved together as one preference value.
class DeviceSettings {
  static const storageKey = 'device_integration_v1';
  static const defaultTimeoutSeconds = 8;

  final Uri? cameraEndpoint;
  final int cameraTimeoutSeconds;
  final String bleDefinition;
  final GlassesBleProfile? bleProfile;
  final Uri? walkingEndpoint;

  const DeviceSettings._(
    this.cameraEndpoint,
    this.cameraTimeoutSeconds,
    this.bleDefinition,
    this.bleProfile,
    this.walkingEndpoint,
  );

  factory DeviceSettings.validate({
    String camera = '',
    String timeout = '8',
    String ble = '',
    String walking = '',
  }) {
    final seconds = int.tryParse(timeout.trim());
    if (seconds == null || seconds < 1 || seconds > 60) {
      throw const FormatException('Camera timeout must be 1 to 60 seconds.');
    }
    final definition = ble.trim();
    return DeviceSettings._(
      _camera(camera),
      seconds,
      definition,
      _ble(definition),
      _walking(walking),
    );
  }

  factory DeviceSettings.buildDefaults({
    String camera = const String.fromEnvironment('GLASSES_SNAPSHOT_URL'),
    String timeout = const String.fromEnvironment(
      'GLASSES_SNAPSHOT_TIMEOUT_SECONDS',
      defaultValue: '8',
    ),
    String ble = const String.fromEnvironment('GLASSES_BLE_PROFILE'),
    String walking = const String.fromEnvironment('PEDESTRIAN_ROUTE_URL'),
  }) {
    T? valid<T>(T? Function() read) {
      try {
        return read();
      } on FormatException {
        return null;
      }
    }

    final seconds = int.tryParse(timeout.trim());
    final profile = valid(() => _ble(ble.trim()));
    return DeviceSettings._(
      valid(() => _camera(camera)),
      seconds != null && seconds >= 1 && seconds <= 60
          ? seconds
          : defaultTimeoutSeconds,
      profile == null ? '' : ble.trim(),
      profile,
      valid(() => _walking(walking)),
    );
  }

  static Uri? _camera(String text) {
    final endpoint = _endpoint(text);
    if (endpoint != null &&
        !GlassesSnapshotClient.isAllowedEndpoint(endpoint)) {
      throw const FormatException(
        'Use a local IPv4 HTTP or HTTPS snapshot URL.',
      );
    }
    return endpoint;
  }

  static Uri? _walking(String text) {
    final endpoint = _endpoint(text);
    if (endpoint != null &&
        (endpoint.scheme != 'https' ||
            endpoint.host.isEmpty ||
            !endpoint.hasAbsolutePath)) {
      throw const FormatException('Use the HTTPS Valhalla route endpoint.');
    }
    return endpoint;
  }

  static Uri? _endpoint(String text) {
    final value = text.trim();
    if (value.isEmpty) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.userInfo.isNotEmpty ||
        uri.port < 1 ||
        uri.port > 65535 ||
        uri.hasFragment ||
        uri.hasQuery) {
      throw const FormatException(
        'Use a valid URL port without credentials, queries or fragments.',
      );
    }
    return uri;
  }

  static GlassesBleProfile? _ble(String definition) {
    if (definition.isEmpty) return null;
    if (definition.length > 16384) {
      throw const FormatException('The BLE profile is too large.');
    }
    try {
      return GlassesBleProfile.fromJson(definition);
    } on FormatException {
      throw const FormatException(
        'Check the BLE profile JSON, UUIDs and warning mapping.',
      );
    }
  }

  static DeviceSettings decode(String text) {
    return switch (jsonDecode(text)) {
      {
        'camera': final String camera,
        'timeout': final int seconds,
        'ble': final String ble,
        'walking': final String walking,
      } =>
        DeviceSettings.validate(
          camera: camera,
          timeout: '$seconds',
          ble: ble,
          walking: walking,
        ),
      _ => throw const FormatException('Invalid device settings.'),
    };
  }

  DeviceSettings withCamera(Uri endpoint) => DeviceSettings.validate(
    camera: endpoint.toString(),
    timeout: '$cameraTimeoutSeconds',
    ble: bleDefinition,
    walking: walkingEndpoint?.toString() ?? '',
  );

  String encode() => jsonEncode({
    'camera': cameraEndpoint?.toString() ?? '',
    'timeout': cameraTimeoutSeconds,
    'ble': bleDefinition,
    'walking': walkingEndpoint?.toString() ?? '',
  });
}
