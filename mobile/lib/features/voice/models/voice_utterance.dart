import 'package:flutter/foundation.dart';

/// Priority levels for centralized smart-glasses voice feedback.
///
/// Ordered strictly from lowest (`scene`) to highest (`safety`).
enum VoicePriority {
  scene,
  navigation,
  safety;

  /// Returns whether this priority strictly outranks [other].
  bool outranks(VoicePriority other) => index > other.index;
}

/// Immutable queued speech request for [VoiceFeedbackService].
@immutable
class VoiceUtterance {
  final String id;
  final String text;
  final VoicePriority priority;
  final DateTime enqueuedAt;

  /// Creates an utterance with trimmed non-empty [id] and [text].
  factory VoiceUtterance({
    required String id,
    required String text,
    required VoicePriority priority,
    required DateTime enqueuedAt,
  }) {
    final trimmedId = id.trim();
    if (trimmedId.isEmpty) {
      throw ArgumentError.value(
        id,
        'id',
        'VoiceUtterance id must not be blank.',
      );
    }
    final trimmedText = text.trim();
    if (trimmedText.isEmpty) {
      throw ArgumentError.value(
        text,
        'text',
        'VoiceUtterance text must not be blank.',
      );
    }
    return VoiceUtterance._(
      id: trimmedId,
      text: trimmedText,
      priority: priority,
      enqueuedAt: enqueuedAt,
    );
  }

  const VoiceUtterance._({
    required this.id,
    required this.text,
    required this.priority,
    required this.enqueuedAt,
  });

  @override
  bool operator ==(Object other) {
    return other is VoiceUtterance &&
        other.id == id &&
        other.text == text &&
        other.priority == priority &&
        other.enqueuedAt == enqueuedAt;
  }

  @override
  int get hashCode => Object.hash(id, text, priority, enqueuedAt);

  @override
  String toString() {
    return 'VoiceUtterance(id: $id, priority: ${priority.name}, '
        'text: "$text", enqueuedAt: $enqueuedAt)';
  }
}
