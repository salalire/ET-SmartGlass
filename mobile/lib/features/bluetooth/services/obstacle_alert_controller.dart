import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/features/bluetooth/services/obstacle_alert_port.dart';
import 'package:et_smartglass/features/voice/services/safety_voice_feedback_adapter.dart';
import 'package:et_smartglass/features/voice/services/voice_feedback_service.dart';
import 'package:et_smartglass/models/obstacle_telemetry.dart';

/// Manages obstacle telemetry state transitions, staleness detection,
/// and throttled accessible voice feedback without relying on network access.
class ObstacleAlertController extends ChangeNotifier {
  final ObstacleTelemetryPort _telemetryPort;

  /// Optional accessible voice hook for obstacle state transitions.
  final VoiceFeedbackPort? voiceFeedback;

  /// Provisional staleness window until hardware BLE cadence is confirmed.
  final Duration staleAfter;

  /// Cooldown suppressing repeated TTS alerts for identical warning states.
  final Duration alertRepeatCooldown;

  final DateTime Function() _clock;

  ObstacleAlertState _state;
  StreamSubscription<bool>? _connectionSub;
  StreamSubscription<ObstacleReading>? _readingSub;
  Timer? _staleTimer;

  ObstacleAlertStatus? _lastSpokenStatus;
  DateTime? _lastSpokenAt;
  DateTime? _connectedAt;
  DateTime? _receivedAtLowerBound;
  bool _readingStreamClosed = false;
  bool _disposed = false;

  ObstacleAlertController({
    required ObstacleTelemetryPort telemetryPort,
    this.voiceFeedback,
    this.staleAfter = const Duration(seconds: 3),
    this.alertRepeatCooldown = const Duration(seconds: 4),
    DateTime Function()? clock,
  }) : _telemetryPort = telemetryPort,
       _clock = clock ?? DateTime.now,
       _state = ObstacleAlertState.disconnected(
         isSimulatedSource: telemetryPort.isSimulated,
       ) {
    _connectionSub = _telemetryPort.connectionStatusStream.listen(
      _handleConnectionChanged,
      onError: (Object error) {
        debugPrint('ObstacleAlertController connection stream error: $error');
        _handleConnectionChanged(false);
      },
      onDone: () => _handleConnectionChanged(false),
    );
    _readingSub = _telemetryPort.obstacleReadingStream.listen(
      _handleReadingReceived,
      onError: _handleReadingError,
      onDone: _handleReadingStreamClosed,
    );
  }

  /// Composes [ObstacleAlertController] with a shared [VoiceFeedbackService]
  /// via [SafetyVoiceFeedbackAdapter].
  ///
  /// Safety transitions (`danger`, `caution`, `lostFreshTelemetry`, and
  /// `disconnected`) are routed explicitly at `VoicePriority.safety` so they
  /// preempt lower-priority speech, while `clear` remains silent and
  /// [alertRepeatCooldown] is preserved. Does not take disposal ownership of
  /// [voiceService].
  factory ObstacleAlertController.withSharedVoice({
    required ObstacleTelemetryPort telemetryPort,
    required VoiceFeedbackService voiceService,
    String safetySourceKey = SafetyVoiceFeedbackAdapter.defaultSourceKey,
    Duration staleAfter = const Duration(seconds: 3),
    Duration alertRepeatCooldown = const Duration(seconds: 4),
    DateTime Function()? clock,
  }) {
    return ObstacleAlertController(
      telemetryPort: telemetryPort,
      voiceFeedback: SafetyVoiceFeedbackAdapter(
        service: voiceService,
        sourceKey: safetySourceKey,
      ),
      staleAfter: staleAfter,
      alertRepeatCooldown: alertRepeatCooldown,
      clock: clock,
    );
  }

  ObstacleAlertState get state => _state;

  void _handleConnectionChanged(bool connected) {
    if (_disposed) return;

    if (connected) {
      if (_state.isConnected) return;
      _cancelStaleTimer();
      _connectedAt = _clock();
      _receivedAtLowerBound = null;
      _setState(
        ObstacleAlertState.unknown(
          reason: _readingStreamClosed
              ? ObstacleUnknownReason.readingsUnavailable
              : ObstacleUnknownReason.awaitingReading,
          isSimulatedSource: _telemetryPort.isSimulated,
        ),
      );
      return;
    }

    if (!_state.isConnected &&
        _state.status == ObstacleAlertStatus.disconnected) {
      return;
    }

    _cancelStaleTimer();
    _connectedAt = null;
    _receivedAtLowerBound = null;
    _setState(
      ObstacleAlertState.disconnected(
        isSimulatedSource: _telemetryPort.isSimulated,
      ),
    );
  }

  /// Processes an incoming telemetry reading against [ObstacleReading.receivedAt].
  ///
  /// Assumes `receivedAt` is a phone-side receipt timestamp rather than a
  /// firmware capture time or transport sequence number. Because receipt time
  /// cannot reorder packets stamped only after BLE transport delay, true
  /// source ordering remains a future hardware/protocol contract.
  void _handleReadingReceived(ObstacleReading reading) {
    if (_disposed || !_state.isConnected) return;

    final now = _clock();
    final simulated = _telemetryPort.isSimulated || reading.isSimulated;
    final age = now.difference(reading.receivedAt);

    // 1. Future-timestamp guard: never create `clear`, never replace an active
    // valid alert, never advance `_receivedAtLowerBound`, and never extend timers.
    if (age.isNegative) {
      if (_receivedAtLowerBound == null ||
          (!reading.isValid && _state.latestValidReading == null)) {
        _setUnknownState(
          ObstacleUnknownReason.invalidReading,
          isSimulatedSource: simulated,
        );
      }
      return;
    }

    // 2. Prior-session guard: discard telemetry stamped before current connect.
    if (_connectedAt != null && reading.receivedAt.isBefore(_connectedAt!)) {
      return;
    }

    // 3. Discard packets older than the latest accepted receipt or observed
    // stream error in this session (equal timestamps remain allowed).
    if (_receivedAtLowerBound != null &&
        reading.receivedAt.isBefore(_receivedAtLowerBound!)) {
      return;
    }

    // Advance the bound for every eligible reading so delayed packets cannot
    // undo a newer invalid or stale state.
    _receivedAtLowerBound = reading.receivedAt;

    // 4. Invalid payload guard.
    if (!reading.isValid) {
      _setUnknownState(
        ObstacleUnknownReason.invalidReading,
        isSimulatedSource: simulated,
      );
      return;
    }

    // 5. Eligible packet expiry (`age >= staleAfter`).
    if (age >= staleAfter) {
      _setUnknownState(
        ObstacleUnknownReason.staleReading,
        isSimulatedSource: simulated,
      );
      return;
    }

    // 6. Eligible fresh valid reading.
    final remaining = staleAfter - age;
    _restartStaleTimer(remaining);
    _setState(
      ObstacleAlertState.fromReading(reading, isSimulatedSource: simulated),
    );
  }

  void _setUnknownState(
    ObstacleUnknownReason reason, {
    required bool isSimulatedSource,
  }) {
    _cancelStaleTimer();
    _setState(
      ObstacleAlertState.unknown(
        reason: reason,
        isSimulatedSource: isSimulatedSource,
      ),
    );
  }

  void _handleReadingError(Object error) {
    if (_disposed || !_state.isConnected) return;
    debugPrint('ObstacleAlertController reading stream error: $error');

    final observedAt = _clock();
    final lowerBound = _receivedAtLowerBound;
    if (lowerBound == null || observedAt.isAfter(lowerBound)) {
      _receivedAtLowerBound = observedAt;
    }
    _setUnknownState(
      ObstacleUnknownReason.invalidReading,
      isSimulatedSource: _telemetryPort.isSimulated,
    );
  }

  void _handleReadingStreamClosed() {
    if (_disposed) return;
    _readingStreamClosed = true;
    if (!_state.isConnected) return;

    _setUnknownState(
      ObstacleUnknownReason.readingsUnavailable,
      isSimulatedSource: _telemetryPort.isSimulated,
    );
  }

  void _handleReadingExpired() {
    if (_disposed || !_state.isConnected) return;
    _staleTimer = null;
    _setState(
      ObstacleAlertState.unknown(
        reason: ObstacleUnknownReason.staleReading,
        isSimulatedSource: _telemetryPort.isSimulated,
      ),
    );
  }

  void _restartStaleTimer(Duration duration) {
    _cancelStaleTimer();
    _staleTimer = Timer(duration, _handleReadingExpired);
  }

  void _cancelStaleTimer() {
    _staleTimer?.cancel();
    _staleTimer = null;
  }

  void _setState(ObstacleAlertState nextState) {
    final previous = _state;
    _state = nextState;
    notifyListeners();
    _maybeSpeak(previous, nextState);
  }

  /// Safety speech policy: speaks `danger`, `caution`, `lostFreshTelemetry`
  /// (fresh status degraded to `unknown` via expiry or malformed reading), and
  /// `disconnected` transitions; clears obsolete pending notices on `clear` and
  /// reconnects while preserving/refreshing ongoing `unknown`
  /// notices in place and enforcing [alertRepeatCooldown].
  void _maybeSpeak(ObstacleAlertState previous, ObstacleAlertState next) {
    final voice = voiceFeedback;
    if (voice == null) return;
    if (!_shouldSpeakTransition(previous, next)) {
      if (_shouldClearPendingOnSilentTransition(previous, next)) {
        _clearPendingSafetyVoice();
      } else if (next.status == ObstacleAlertStatus.unknown) {
        _refreshPendingSafetyVoice(next.semanticAnnouncement);
      }
      return;
    }

    final isAlert =
        next.status == ObstacleAlertStatus.danger ||
        next.status == ObstacleAlertStatus.caution;
    final now = _clock();
    if (isAlert &&
        previous.status == next.status &&
        _lastSpokenStatus == next.status &&
        _lastSpokenAt != null &&
        now.difference(_lastSpokenAt!) < alertRepeatCooldown) {
      _refreshPendingSafetyVoice(next.semanticAnnouncement);
      return;
    }

    _lastSpokenStatus = next.status;
    _lastSpokenAt = now;
    unawaited(_speakSafely(next.semanticAnnouncement));
  }

  bool _shouldClearPendingOnSilentTransition(
    ObstacleAlertState previous,
    ObstacleAlertState next,
  ) =>
      next.status == ObstacleAlertStatus.clear ||
      (next.status == ObstacleAlertStatus.unknown && !previous.isConnected);

  void _clearPendingSafetyVoice() {
    final voice = voiceFeedback;
    if (voice is SafetyVoiceFeedbackAdapter) {
      voice.clearPending();
    }
  }

  void _refreshPendingSafetyVoice(String text) {
    final voice = voiceFeedback;
    if (voice is SafetyVoiceFeedbackAdapter) {
      voice.refreshPending(text);
    }
  }

  bool _shouldSpeakTransition(
    ObstacleAlertState previous,
    ObstacleAlertState next,
  ) {
    final isAlert =
        next.status == ObstacleAlertStatus.danger ||
        next.status == ObstacleAlertStatus.caution;
    final becameDisconnected =
        next.status == ObstacleAlertStatus.disconnected &&
        previous.status != ObstacleAlertStatus.disconnected;
    final lostFreshTelemetry =
        next.status == ObstacleAlertStatus.unknown &&
        (previous.status == ObstacleAlertStatus.clear ||
            previous.status == ObstacleAlertStatus.caution ||
            previous.status == ObstacleAlertStatus.danger);
    return isAlert || becameDisconnected || lostFreshTelemetry;
  }

  Future<void> _speakSafely(String text) async {
    final voice = voiceFeedback;
    if (voice == null || _disposed) return;
    try {
      await voice.speak(text);
    } catch (e) {
      debugPrint('ObstacleAlertController voice feedback error: $e');
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelStaleTimer();
    unawaited(_connectionSub?.cancel());
    unawaited(_readingSub?.cancel());
    _connectionSub = null;
    _readingSub = null;
    _connectedAt = null;
    _receivedAtLowerBound = null;
    _clearPendingSafetyVoice();
    super.dispose();
  }
}
