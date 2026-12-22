import 'dart:convert';

import 'package:et_smartglass/models/obstacle_telemetry.dart';

class GlassesDeviceHealth {
  final int? batteryPercent;
  final String? reportedStatus;

  const GlassesDeviceHealth({this.batteryPercent, this.reportedStatus});
}

class GlassesTelemetryPacket {
  final ObstacleReading reading;
  final GlassesDeviceHealth health;

  const GlassesTelemetryPacket(this.reading, this.health);
}

/// Configurable JSON fixture/bring-up codec. Hardware owns the eventual wire format.
class GlassesBleProfile {
  final String serviceUuid;
  final String characteristicUuid;
  final String warningField;
  final Map<String, ObstacleWarningLevel> levels;
  final String? distanceField;
  final double metersPerUnit;
  final String? batteryField;
  final String? healthField;

  const GlassesBleProfile._({
    required this.serviceUuid,
    required this.characteristicUuid,
    required this.warningField,
    required this.levels,
    required this.distanceField,
    required this.metersPerUnit,
    required this.batteryField,
    required this.healthField,
  });

  factory GlassesBleProfile.fromJson(String definition) {
    final config = jsonDecode(definition);
    if (config is! Map<String, dynamic>) {
      throw const FormatException('A BLE profile must be an object.');
    }
    final uuid = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false,
    );

    String requiredField(String key) {
      final value = config[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
      throw FormatException('Missing BLE profile field $key.');
    }

    final service = requiredField('service');
    final characteristic = requiredField('characteristic');
    if (!uuid.hasMatch(service) || !uuid.hasMatch(characteristic)) {
      throw const FormatException(
        'Use full 128-bit service and characteristic UUIDs.',
      );
    }
    final codes = config['warningCodes'];
    if (codes is! Map<String, dynamic>) {
      throw const FormatException('Map the expected warning codes.');
    }
    final levels = <String, ObstacleWarningLevel>{};
    for (final MapEntry(:key, :value) in codes.entries) {
      final level = ObstacleWarningLevel.values.asNameMap()[value];
      if (key.isEmpty || level == null) {
        throw const FormatException('Unknown warning code mapping.');
      }
      levels[key] = level;
    }
    if (levels.values.toSet().length != ObstacleWarningLevel.values.length) {
      throw const FormatException('Map clear, caution and danger.');
    }

    final factor = config['metersPerUnit'] ?? 1;
    if (factor is! num || !factor.isFinite || factor <= 0) {
      throw const FormatException('metersPerUnit must be positive.');
    }
    return GlassesBleProfile._(
      serviceUuid: service,
      characteristicUuid: characteristic,
      warningField: requiredField('warningField'),
      levels: Map.unmodifiable(levels),
      distanceField: config.containsKey('distanceField')
          ? requiredField('distanceField')
          : null,
      metersPerUnit: factor.toDouble(),
      batteryField: config.containsKey('batteryField')
          ? requiredField('batteryField')
          : null,
      healthField: config.containsKey('healthField')
          ? requiredField('healthField')
          : null,
    );
  }

  GlassesTelemetryPacket parse(
    List<int> bytes,
    DateTime receivedAt, {
    required bool simulated,
  }) {
    if (bytes.isEmpty || bytes.length > 4096) {
      throw const FormatException('Missing or oversized BLE telemetry.');
    }
    final payload = jsonDecode(utf8.decode(bytes));
    if (payload is! Map<String, dynamic>) {
      throw const FormatException('Expected a BLE telemetry object.');
    }
    final rawWarning = payload[warningField];
    final level = levels[rawWarning?.toString()];
    if (level == null) {
      throw const FormatException('Unrecognized obstacle warning level.');
    }

    final rawDistance = payload[distanceField];
    final distance = rawDistance is num ? rawDistance * metersPerUnit : null;
    if (rawDistance != null &&
        (distance == null || !distance.isFinite || distance < 0)) {
      throw const FormatException('Invalid distance.');
    }
    final battery = payload[batteryField];
    if (battery != null && (battery is! int || battery < 0 || battery > 100)) {
      throw const FormatException('Invalid battery percentage.');
    }
    final status = payload[healthField];
    if (status != null &&
        (status is! String || status.trim().isEmpty || status.length > 120)) {
      throw const FormatException('Invalid device status.');
    }

    return GlassesTelemetryPacket(
      ObstacleReading(
        level: level,
        distanceMeters: distance,
        receivedAt: receivedAt,
        isSimulated: simulated,
      ),
      GlassesDeviceHealth(
        batteryPercent: battery as int?,
        reportedStatus: (status as String?)?.trim(),
      ),
    );
  }
}
