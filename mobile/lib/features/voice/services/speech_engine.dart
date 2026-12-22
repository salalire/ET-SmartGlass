import 'dart:async';
import 'dart:collection';

/// Platform abstraction for low-level Text-to-Speech synthesis playback.
abstract interface class SpeechEngine {
  /// Starts speaking [text] and resolves once playback finishes or is stopped.
  Future<void> speak(String text);

  /// Immediately stops any active speech playback.
  Future<void> stop();

  /// Whether this driver is a simulated/offline test double rather than
  /// real platform TTS hardware output.
  bool get isSimulated;
}

class _ScheduledSpeakError {
  final Object error;
  final bool synchronous;

  const _ScheduledSpeakError({required this.error, required this.synchronous});
}

class _ScheduledStopError {
  final Object error;
  final bool synchronous;

  const _ScheduledStopError({required this.error, required this.synchronous});
}

/// Deterministic in-memory [SpeechEngine] for offline testing without real-time sleeps.
class FakeSpeechEngine implements SpeechEngine {
  final List<String> _attemptedTexts = <String>[];
  final List<String> _spokenTexts = <String>[];
  final List<Completer<void>> _completers = <Completer<void>>[];
  final List<String> _callTexts = <String>[];
  final Queue<_ScheduledSpeakError> _speakErrors =
      Queue<_ScheduledSpeakError>();
  final Queue<_ScheduledStopError> _stopErrors = Queue<_ScheduledStopError>();

  int _stopCount = 0;
  String? _activeText;

  @override
  bool get isSimulated => true;

  /// Every text passed to [speak], including invocations that fail.
  List<String> get attemptedTexts => List<String>.unmodifiable(_attemptedTexts);

  /// Texts accepted into playback (excludes synchronous [speak] throws).
  List<String> get spokenTexts => List<String>.unmodifiable(_spokenTexts);

  /// Number of times [stop] has been invoked.
  int get stopCount => _stopCount;

  /// Currently speaking text, or `null` when idle or stopped.
  String? get activeText => _activeText;

  /// Total number of playback calls tracked with manual [Completer] controls.
  int get trackedCallCount => _completers.length;

  /// Schedules the next [speak] invocation to fail either synchronously or
  /// asynchronously with [error].
  void failNextSpeak(Object error, {bool synchronous = false}) {
    _speakErrors.add(
      _ScheduledSpeakError(error: error, synchronous: synchronous),
    );
  }

  /// Schedules the next [stop] invocation to fail either synchronously or
  /// asynchronously with [error].
  void failNextStop(Object error, {bool synchronous = false}) {
    _stopErrors.add(
      _ScheduledStopError(error: error, synchronous: synchronous),
    );
  }

  /// Completes tracked call [index] cleanly.
  void completeCall(int index) {
    final completer = _completers[index];
    if (completer.isCompleted) return;
    if (_activeText == _callTexts[index]) {
      _activeText = null;
    }
    completer.complete();
  }

  /// Completes tracked call [index] with an asynchronous [error].
  void failCall(int index, Object error) {
    final completer = _completers[index];
    if (completer.isCompleted) return;
    if (_activeText == _callTexts[index]) {
      _activeText = null;
    }
    completer.completeError(error);
  }

  /// Whether tracked call [index] has already resolved or failed.
  bool isCallCompleted(int index) => _completers[index].isCompleted;

  @override
  Future<void> speak(String text) {
    _attemptedTexts.add(text);

    if (_speakErrors.isNotEmpty) {
      final scheduled = _speakErrors.removeFirst();
      if (scheduled.synchronous) {
        throw scheduled.error;
      }
      _spokenTexts.add(text);
      final failed = Completer<void>()..completeError(scheduled.error);
      _completers.add(failed);
      _callTexts.add(text);
      return failed.future;
    }

    _spokenTexts.add(text);
    _activeText = text;
    final completer = Completer<void>();
    _completers.add(completer);
    _callTexts.add(text);
    return completer.future;
  }

  @override
  Future<void> stop() {
    _stopCount++;
    final active = _activeText;
    _activeText = null;

    if (_stopErrors.isNotEmpty) {
      // This fake silences playback even when its stop call reports an error.
      if (active != null) completeCall(_callTexts.lastIndexOf(active));
      final scheduled = _stopErrors.removeFirst();
      if (scheduled.synchronous) {
        throw scheduled.error;
      }
      return Future<void>.error(scheduled.error);
    }

    return Future<void>.value();
  }
}
