import 'dart:async';

import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/models/obstacle_telemetry.dart';

/// Offline/BLE telemetry port extending [HardwareStatusPort] with obstacle
/// readings and simulation metadata.
abstract interface class ObstacleTelemetryPort implements HardwareStatusPort {
  Stream<ObstacleReading> get obstacleReadingStream;
  bool get isSimulated;
}

/// Isolated fake telemetry source for offline tests and hardware-free UI trials.
/// Never performs network I/O or BLE transport calls.
class FakeObstacleTelemetrySource implements ObstacleTelemetryPort {
  /// Test-only distance values — NOT production hardware thresholds.
  static const double testDangerDistanceMeters = 0.6;

  /// Test-only distance values — NOT production hardware thresholds.
  static const double testCautionDistanceMeters = 1.4;

  /// Test-only distance values — NOT production hardware thresholds.
  static const double testClearDistanceMeters = 3.0;

  final StreamController<bool> _connectionController =
      StreamController<bool>.broadcast();
  final StreamController<ObstacleReading> _readingController =
      StreamController<ObstacleReading>.broadcast();

  bool _disposed = false;

  @override
  bool get isSimulated => true;

  @override
  Stream<bool> get connectionStatusStream => _connectionController.stream;

  @override
  Stream<ObstacleReading> get obstacleReadingStream =>
      _readingController.stream;

  /// Emits a simulated connection state change.
  void emitConnection(bool connected) {
    if (_disposed) return;
    _connectionController.add(connected);
  }

  /// Emits a simulated [ObstacleReading].
  void emitReading(ObstacleReading reading) {
    if (_disposed) return;
    _readingController.add(reading);
  }

  /// Emits an explicitly malformed reading for invalid-input testing.
  void emitInvalidReading({DateTime? receivedAt}) {
    emitReading(
      ObstacleReading(
        distanceMeters: double.nan,
        level: null,
        receivedAt: receivedAt ?? DateTime.now(),
        isSimulated: true,
      ),
    );
  }

  /// Closes underlying broadcast stream controllers.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _connectionController.close();
    await _readingController.close();
  }
}
