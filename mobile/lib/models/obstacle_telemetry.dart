/// Software placeholder warning levels until Electrical/Electromechanical
/// finalize the hardware BLE protocol in `docs/bluetooth/`.
enum ObstacleWarningLevel { clear, caution, danger }

/// Reason why obstacle alert telemetry is currently unknown while connected.
enum ObstacleUnknownReason {
  awaitingReading,
  staleReading,
  invalidReading,
  readingsUnavailable,
}

/// Overall UI/audio state for mobile obstacle alert telemetry.
enum ObstacleAlertStatus { disconnected, unknown, clear, caution, danger }

/// Immutable obstacle sensor reading received from hardware or simulation.
class ObstacleReading {
  final double? distanceMeters;
  final ObstacleWarningLevel? level;
  final DateTime receivedAt;
  final bool isSimulated;

  const ObstacleReading({
    required this.distanceMeters,
    required this.level,
    required this.receivedAt,
    required this.isSimulated,
  });

  /// Returns true only when [level] is present and any [distanceMeters]
  /// value is a finite non-negative number.
  bool get isValid {
    if (level == null) return false;
    final distance = distanceMeters;
    if (distance != null && (!distance.isFinite || distance < 0)) {
      return false;
    }
    return true;
  }
}

/// Immutable state exposed by [ObstacleAlertController].
class ObstacleAlertState {
  final ObstacleAlertStatus status;
  final bool isConnected;
  final ObstacleReading? latestValidReading;
  final ObstacleUnknownReason? unknownReason;
  final bool isSimulatedSource;

  const ObstacleAlertState({
    required this.status,
    required this.isConnected,
    required this.latestValidReading,
    required this.unknownReason,
    required this.isSimulatedSource,
  });

  /// Disconnected state — clears any previous reading.
  const ObstacleAlertState.disconnected({required bool isSimulatedSource})
    : this(
        status: ObstacleAlertStatus.disconnected,
        isConnected: false,
        latestValidReading: null,
        unknownReason: null,
        isSimulatedSource: isSimulatedSource,
      );

  /// Connected but obstacle status cannot be verified.
  const ObstacleAlertState.unknown({
    required ObstacleUnknownReason reason,
    required bool isSimulatedSource,
  }) : this(
         status: ObstacleAlertStatus.unknown,
         isConnected: true,
         latestValidReading: null,
         unknownReason: reason,
         isSimulatedSource: isSimulatedSource,
       );

  /// State derived from a validated, fresh reading while connected.
  factory ObstacleAlertState.fromReading(
    ObstacleReading reading, {
    required bool isSimulatedSource,
  }) {
    final level = reading.level;
    if (level == null || !reading.isValid) {
      return ObstacleAlertState.unknown(
        reason: ObstacleUnknownReason.invalidReading,
        isSimulatedSource: isSimulatedSource || reading.isSimulated,
      );
    }

    final status = switch (level) {
      ObstacleWarningLevel.clear => ObstacleAlertStatus.clear,
      ObstacleWarningLevel.caution => ObstacleAlertStatus.caution,
      ObstacleWarningLevel.danger => ObstacleAlertStatus.danger,
    };

    return ObstacleAlertState(
      status: status,
      isConnected: true,
      latestValidReading: reading,
      unknownReason: null,
      isSimulatedSource: isSimulatedSource || reading.isSimulated,
    );
  }

  /// Human-readable status text for screen display.
  /// Reports the observed sensor status within its detection range.
  String get summaryMessage {
    final distanceText = _formattedDistance();
    switch (status) {
      case ObstacleAlertStatus.disconnected:
        return 'Glasses disconnected. Obstacle telemetry unavailable.';
      case ObstacleAlertStatus.unknown:
        return switch (unknownReason) {
          ObstacleUnknownReason.awaitingReading =>
            'Connected, waiting for sensor reading. Path status unknown.',
          ObstacleUnknownReason.staleReading =>
            'Sensor reading expired. Path status unknown.',
          ObstacleUnknownReason.invalidReading =>
            'Invalid sensor reading received. Path status unknown.',
          ObstacleUnknownReason.readingsUnavailable =>
            'Obstacle telemetry unavailable. Path status unknown.',
          null => 'Obstacle sensor status unknown.',
        };
      case ObstacleAlertStatus.clear:
        return distanceText != null
            ? 'Sensor reading $distanceText.'
            : 'The sensor reports no proximity warning.';
      case ObstacleAlertStatus.caution:
        return distanceText != null
            ? 'Caution: obstacle detected $distanceText ahead.'
            : 'Caution: obstacle detected ahead.';
      case ObstacleAlertStatus.danger:
        return distanceText != null
            ? 'Danger: obstacle $distanceText ahead.'
            : 'Danger: obstacle nearby ahead.';
    }
  }

  /// Concise announcement for TalkBack live regions and [VoiceFeedbackPort].
  String get semanticAnnouncement {
    if (status == ObstacleAlertStatus.clear) {
      final prefix = isSimulatedSource ? 'Simulated telemetry. ' : '';
      final distanceText = _formattedDistance();
      return distanceText == null
          ? '${prefix}No proximity warning.'
          : '${prefix}No proximity warning. Sensor reading $distanceText.';
    }
    return isSimulatedSource
        ? '$summaryMessage Simulated telemetry.'
        : summaryMessage;
  }

  String? _formattedDistance() {
    final distance = latestValidReading?.distanceMeters;
    if (distance == null || !distance.isFinite || distance < 0) return null;
    return '${distance.toStringAsFixed(1)} m';
  }
}
