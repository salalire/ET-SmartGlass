import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/features/voice/models/voice_utterance.dart';
import 'package:et_smartglass/features/voice/services/voice_feedback_service.dart';

/// Adapts a shared [VoiceFeedbackService] to [VoiceFeedbackPort] for
/// safety-critical obstacle and hardware-loss warnings.
///
/// Routes all [speak] calls explicitly at [VoicePriority.safety] with a shared
/// [sourceKey] so obsolete queued obstacle warnings from this adapter are
/// replaced in-place by newer alerts rather than replaying stale distances.
///
/// Ownership: [stop] cancels active playback on [_service], and this adapter
/// never owns or calls [_service.dispose].
class SafetyVoiceFeedbackAdapter implements VoiceFeedbackPort {
  /// Default source key shared by obstacle safety alerts.
  static const String defaultSourceKey = 'obstacle_safety_alerts';

  final VoiceFeedbackService _service;

  /// Source tag used to replace stale queued obstacle alerts in-place.
  final String sourceKey;

  SafetyVoiceFeedbackAdapter({
    required this._service,
    String sourceKey = defaultSourceKey,
  }) : sourceKey = _validateSourceKey(sourceKey);

  static String _validateSourceKey(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(
        value,
        'sourceKey',
        'SafetyVoiceFeedbackAdapter sourceKey must not be blank.',
      );
    }
    return trimmed;
  }

  @override
  Future<void> speak(String text) => _service.enqueue(
    text,
    priority: VoicePriority.safety,
    sourceKey: sourceKey,
  );

  /// Cancels any queued obstacle safety utterance for [sourceKey] without
  /// interrupting active playback or unrelated queued items.
  bool clearPending() =>
      _service.cancelPendingBySource(sourceKey, priority: VoicePriority.safety);

  /// Refreshes an already-queued safety utterance for [sourceKey] in-place,
  /// preserving FIFO order without bypassing cooldown or adding duplicates.
  bool refreshPending(String text) => _service.updatePendingBySource(
    sourceKey,
    text,
    priority: VoicePriority.safety,
  );

  @override
  Future<void> stop() => _service.stop();
}
