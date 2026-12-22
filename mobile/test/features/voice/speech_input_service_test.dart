import 'package:et_smartglass/features/voice/services/speech_input_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

class _FakeSpeechToText extends SpeechToText {
  _FakeSpeechToText() : super.withMethodChannel();

  bool ready = true;
  bool listening = false;
  int initializeCalls = 0;
  int listenCalls = 0;
  int stopCalls = 0;
  int cancelCalls = 0;
  bool? lastOnDevice;
  bool? lastPartialResults;
  SpeechResultListener? onResult;

  @override
  bool get isListening => listening;

  @override
  Future<bool> initialize({
    SpeechErrorListener? onError,
    SpeechStatusListener? onStatus,
    debugLogging = false,
    Duration finalTimeout = SpeechToText.defaultFinalTimeout,
    List<SpeechConfigOption>? options,
  }) async {
    initializeCalls++;
    if (initializeCalls == 1) {
      errorListener = onError;
      statusListener = onStatus;
    }
    return ready;
  }

  @override
  Future listen({
    SpeechResultListener? onResult,
    Duration? listenFor,
    Duration? pauseFor,
    String? localeId,
    SpeechSoundLevelChange? onSoundLevelChange,
    @Deprecated('Use SpeechListenOptions.cancelOnError instead')
    cancelOnError = false,
    @Deprecated('Use SpeechListenOptions.partialResults instead')
    partialResults = true,
    @Deprecated('Use SpeechListenOptions.onDevice instead') onDevice = false,
    @Deprecated('Use SpeechListenOptions.listenMode instead')
    ListenMode listenMode = ListenMode.confirmation,
    @Deprecated('Use SpeechListenOptions.sampleRate instead') sampleRate = 0,
    SpeechListenOptions? listenOptions,
  }) async {
    listenCalls++;
    listening = true;
    this.onResult = onResult;
    lastOnDevice = listenOptions?.onDevice ?? onDevice;
    lastPartialResults = listenOptions?.partialResults ?? partialResults;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    listening = false;
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
    listening = false;
  }

  void emitResult(String words, {required bool isFinal}) {
    onResult?.call(
      SpeechRecognitionResult([
        SpeechRecognitionWords(words, null, 0.9),
      ], isFinal ? ResultType.finalResult.value : ResultType.partial.value),
    );
  }
}

void main() {
  test(
    'defaults to onDevice=true and allows configuring onDevice=false',
    () async {
      final defaultSpeech = _FakeSpeechToText();
      final defaultService = SpeechInputService(speech: defaultSpeech);
      final q1 = defaultService.listenForQuestion();
      await pumpEventQueue();
      expect(defaultSpeech.lastOnDevice, isTrue);
      expect(defaultSpeech.lastPartialResults, isTrue);
      defaultSpeech.emitResult('What is ahead?', isFinal: true);
      expect(await q1, 'What is ahead?');
      expect(defaultSpeech.stopCalls, 1);

      final onlineSpeech = _FakeSpeechToText();
      final onlineService = SpeechInputService(
        speech: onlineSpeech,
        onDevice: false,
      );
      final q2 = onlineService.listenForQuestion();
      await pumpEventQueue();
      expect(onlineSpeech.lastOnDevice, isFalse);
      onlineSpeech.emitResult('Describe room', isFinal: true);
      expect(await q2, 'Describe room');
    },
  );

  test(
    'preserves partial speech when final result is empty and stops cleanly',
    () async {
      final speech = _FakeSpeechToText();
      final service = SpeechInputService(speech: speech);

      final future = service.listenForQuestion();
      await pumpEventQueue();

      speech.emitResult('what am i seeing', isFinal: false);
      speech.emitResult('   ', isFinal: true);
      // Duplicate final and done notifications should not fail or duplicate.
      speech.emitResult('', isFinal: true);
      speech.statusListener?.call(SpeechToText.doneStatus);

      expect(await future, 'what am i seeing');
      expect(speech.stopCalls, 1);
    },
  );

  test(
    'throws clear error on empty final result without prior speech',
    () async {
      final speech = _FakeSpeechToText();
      final service = SpeechInputService(speech: speech);

      final future = service.listenForQuestion();
      await pumpEventQueue();

      speech.emitResult('', isFinal: true);
      speech.statusListener?.call(SpeechToText.doneStatus);

      await expectLater(
        future,
        throwsA(
          isA<VoiceInputException>().having(
            (e) => e.message,
            'message',
            'No speech was recognized. Try again.',
          ),
        ),
      );
      expect(speech.stopCalls, 1);
    },
  );

  test(
    'rebinds status and error listeners across consecutive sessions',
    () async {
      final speech = _FakeSpeechToText();
      final service = SpeechInputService(speech: speech);

      // Session 1 succeeds.
      final first = service.listenForCommand();
      await pumpEventQueue();
      speech.emitResult('describe', isFinal: true);
      expect(await first, VoiceCommand.describe);

      // Session 2 relies on statusListener/errorListener even though initialize()
      // did not overwrite them (matching real SpeechToText plugin caching).
      final second = service.listenForQuestion();
      await pumpEventQueue();
      speech.errorListener?.call(
        SpeechRecognitionError('error_no_match', true),
      );

      await expectLater(second, throwsA(isA<VoiceInputException>()));
      expect(speech.stopCalls, 2);
    },
  );

  test(
    'cancellation returns null cleanly and does not report an error',
    () async {
      final speech = _FakeSpeechToText();
      final service = SpeechInputService(speech: speech);

      final future = service.listenForQuestion();
      await pumpEventQueue();
      await service.cancel();
      speech.statusListener?.call(SpeechToText.doneStatus);
      speech.errorListener?.call(
        SpeechRecognitionError('error_no_match', true),
      );

      expect(await future, isNull);
      expect(speech.cancelCalls, 1);
    },
  );

  test('timeout cancels silent session and stops microphone cleanly', () async {
    final speech = _FakeSpeechToText();
    final service = SpeechInputService(
      speech: speech,
      sessionTimeout: const Duration(milliseconds: 20),
    );

    final future = service.listenForQuestion();
    expect(await future, isNull);
    expect(speech.cancelCalls, 1);
  });

  test(
    'timeout preserves buffered partial transcript when available',
    () async {
      final speech = _FakeSpeechToText();
      final service = SpeechInputService(
        speech: speech,
        sessionTimeout: const Duration(milliseconds: 20),
      );

      final future = service.listenForQuestion();
      await pumpEventQueue();
      speech.emitResult('open describe', isFinal: false);

      expect(await future, 'open describe');
      expect(speech.stopCalls, 1);
    },
  );
}
