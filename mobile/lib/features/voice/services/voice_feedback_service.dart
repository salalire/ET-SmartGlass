import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/features/voice/models/voice_utterance.dart';
import 'package:et_smartglass/features/voice/services/speech_engine.dart';

class _PendingEntry {
  final VoiceUtterance utterance;
  final String? sourceKey;

  const _PendingEntry({required this.utterance, this.sourceKey});
}

/// Centralized, offline-capable voice feedback queue implementing [VoiceFeedbackPort].
///
/// Enforces single-utterance non-overlapping playback, strict priority
/// preemption (`safety > navigation > scene`), stale-completion protection,
/// bounded queueing, and clean cancellation on [stop] / [dispose].
class VoiceFeedbackService extends ChangeNotifier implements VoiceFeedbackPort {
  final SpeechEngine _engine;

  /// Maximum number of queued utterances waiting behind active speech.
  final int maxQueueLength;

  final DateTime Function() _clock;
  final List<_PendingEntry> _pending = <_PendingEntry>[];

  _PendingEntry? _activeEntry;
  _PendingEntry? _playingEntry;
  int _generation = 0;
  int _nextId = 0;
  Future<void>? _stopInProgress;
  bool _disposed = false;
  Object? _lastError;

  VoiceFeedbackService({
    required this._engine,
    this.maxQueueLength = 10,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (maxQueueLength < 1) {
      throw ArgumentError.value(
        maxQueueLength,
        'maxQueueLength',
        'maxQueueLength must be at least 1.',
      );
    }
  }

  /// Utterance currently playing on [_engine], or `null` when idle.
  VoiceUtterance? get activeUtterance => _currentEntry?.utterance;

  _PendingEntry? get _currentEntry =>
      _activeEntry ??
      (_disposed || _stopInProgress != null ? null : _playingEntry);

  /// Snapshot of waiting utterances ordered by priority then FIFO arrival.
  List<VoiceUtterance> get pendingUtterances =>
      List<VoiceUtterance>.unmodifiable(
        _pending.map((entry) => entry.utterance),
      );

  /// Number of utterances currently waiting behind active playback.
  int get pendingCount => _pending.length;

  /// Whether an utterance is currently active on [_engine].
  bool get isSpeaking => activeUtterance != null;

  /// Whether this service has been permanently disposed.
  bool get isDisposed => _disposed;

  /// Most recent error caught from [SpeechEngine.speak] or [SpeechEngine.stop].
  Object? get lastError => _lastError;

  @override
  Future<void> speak(String text) =>
      enqueue(text, priority: VoicePriority.scene);

  /// Queues trimmed [text] at [priority], preempting lower-priority active
  /// playback and dropping stale lower-priority queued items immediately.
  ///
  /// When a non-blank [sourceKey] is supplied, an existing pending item with
  /// the same [sourceKey] and [priority] is replaced in-place so stale
  /// distance or status readings do not replay after newer updates arrive.
  Future<void> enqueue(
    String text, {
    VoicePriority priority = VoicePriority.scene,
    String? sourceKey,
  }) async {
    if (_disposed) return;

    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final normalizedSourceKey = _normalizeSourceKey(sourceKey);

    final utterance = VoiceUtterance(
      id: 'utt-${++_nextId}',
      text: trimmed,
      priority: priority,
      enqueuedAt: _clock(),
    );

    final active = activeUtterance;
    // After a failed interruption, let a newly urgent request retry once it
    // outranks both the continuing playback and any already waiting warning.
    final shouldPreempt =
        active != null &&
        priority.outranks(active.priority) &&
        (_activeEntry != null ||
            _pending.isEmpty ||
            priority.outranks(_pending.first.utterance.priority));

    if (!_enqueuePrioritized(utterance, normalizedSourceKey)) return;

    if (shouldPreempt) {
      _generation++;
      _activeEntry = null;
      final stop = _beginStop();
      notifyListeners();
      await stop;
      return;
    }

    if (!_pump()) notifyListeners();
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;

    final changed = activeUtterance != null || _pending.isNotEmpty;
    _pending.clear();
    _generation++;
    _activeEntry = null;
    final stop = _beginStop();
    if (changed) {
      notifyListeners();
    }
    await stop;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pending.clear();
    _generation++;
    _activeEntry = null;
    unawaited(_beginStop());
    super.dispose();
  }

  /// Cancels queued utterances matching [sourceKey] (and [priority], when
  /// provided) without interrupting active playback or unrelated queued items.
  bool cancelPendingBySource(String sourceKey, {VoicePriority? priority}) {
    if (_disposed) return false;
    final normalizedKey = _normalizeSourceKey(sourceKey);
    if (normalizedKey == null) return false;

    if (!_removePending(normalizedKey, priority)) return false;
    notifyListeners();
    return true;
  }

  /// Cancels waiting and active speech from one source without stopping other
  /// sources. A matching active utterance uses the shared engine stop barrier.
  Future<void> cancelBySource(
    String sourceKey, {
    VoicePriority? priority,
  }) async {
    if (_disposed) return;
    final normalizedKey = _normalizeSourceKey(sourceKey);
    if (normalizedKey == null) return;
    final removed = _removePending(normalizedKey, priority);
    final current = _currentEntry;
    if (current != null && _matchesSource(current, normalizedKey, priority)) {
      _generation++;
      _activeEntry = null;
      final stop = _beginStop();
      notifyListeners();
      await stop;
    } else if (removed) {
      notifyListeners();
    }
  }

  bool _removePending(String sourceKey, VoicePriority? priority) {
    final initialLength = _pending.length;
    _pending.removeWhere((item) => _matchesSource(item, sourceKey, priority));
    return _pending.length != initialLength;
  }

  /// Refreshes the first pending utterance matching [sourceKey] (and
  /// [priority], when provided) in-place with trimmed [text], keeping FIFO order.
  bool updatePendingBySource(
    String sourceKey,
    String text, {
    VoicePriority? priority,
  }) {
    if (_disposed) return false;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    final normalizedKey = _normalizeSourceKey(sourceKey);
    if (normalizedKey == null) return false;

    final index = _pending.indexWhere(
      (item) => _matchesSource(item, normalizedKey, priority),
    );
    if (index == -1) return false;

    final existing = _pending[index];
    if (existing.utterance.text == trimmed) {
      return true;
    }

    _pending[index] = _PendingEntry(
      utterance: VoiceUtterance(
        id: 'utt-${++_nextId}',
        text: trimmed,
        priority: existing.utterance.priority,
        enqueuedAt: _clock(),
      ),
      sourceKey: existing.sourceKey,
    );
    notifyListeners();
    return true;
  }

  String? _normalizeSourceKey(String? sourceKey) {
    final trimmed = sourceKey?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  bool _matchesSource(
    _PendingEntry entry,
    String normalizedSourceKey,
    VoicePriority? priority,
  ) =>
      entry.sourceKey == normalizedSourceKey &&
      (priority == null || entry.utterance.priority == priority);

  bool _enqueuePrioritized(VoiceUtterance utterance, String? sourceKey) {
    _pending.removeWhere(
      (item) => utterance.priority.outranks(item.utterance.priority),
    );

    if (sourceKey != null) {
      final existingIndex = _pending.indexWhere(
        (item) => _matchesSource(item, sourceKey, utterance.priority),
      );
      if (existingIndex != -1) {
        _pending[existingIndex] = _PendingEntry(
          utterance: utterance,
          sourceKey: sourceKey,
        );
        return true;
      }
    }

    while (_pending.length >= maxQueueLength) {
      final lowestPriority = _pending.last.utterance.priority;
      if (lowestPriority.outranks(utterance.priority)) {
        return false;
      }
      final oldestLowestIndex = _pending.indexWhere(
        (item) => item.utterance.priority == lowestPriority,
      );
      _pending.removeAt(oldestLowestIndex);
    }

    final entry = _PendingEntry(utterance: utterance, sourceKey: sourceKey);
    final insertIndex = _pending.indexWhere(
      (item) => utterance.priority.outranks(item.utterance.priority),
    );
    if (insertIndex == -1) {
      _pending.add(entry);
    } else {
      _pending.insert(insertIndex, entry);
    }
    return true;
  }

  bool _pump() {
    if (_disposed ||
        _stopInProgress != null ||
        _activeEntry != null ||
        _playingEntry != null ||
        _pending.isEmpty) {
      return false;
    }

    final next = _pending.removeAt(0);
    final gen = ++_generation;
    _activeEntry = next;
    notifyListeners();
    if (!_disposed && gen == _generation && identical(_activeEntry, next)) {
      unawaited(_runUtterance(next, gen));
    }
    return true;
  }

  Future<void> _runUtterance(_PendingEntry entry, int gen) async {
    _playingEntry = entry;
    try {
      await _engine.speak(entry.utterance.text);
    } catch (error) {
      _lastError = error;
      debugPrint('VoiceFeedbackService speech error: $error');
    } finally {
      if (identical(_playingEntry, entry)) {
        _playingEntry = null;
        if (!_disposed && _stopInProgress == null) {
          if (gen == _generation) _activeEntry = null;
          notifyListeners();
          _pump();
        }
      }
    }
  }

  Future<void> _beginStop() {
    final inProgress = _stopInProgress;
    if (inProgress != null) return inProgress;

    final completion = Completer<void>();
    _stopInProgress = completion.future;
    unawaited(_runStop(completion));
    return completion.future;
  }

  Future<void> _runStop(Completer<void> completion) async {
    var failed = false;
    try {
      await Future<void>.sync(_engine.stop);
      _playingEntry = null;
    } catch (error) {
      failed = true;
      _lastError = error;
      debugPrint('VoiceFeedbackService stop error: $error');
    } finally {
      _stopInProgress = null;
      completion.complete();
      if (!_disposed && failed) notifyListeners();
      // A driver that neither stops successfully nor settles its playback
      // future can leave speech queued until a later stop succeeds.
      _pump();
    }
  }
}
