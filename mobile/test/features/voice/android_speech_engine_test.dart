import 'dart:async';

import 'package:et_smartglass/core/constants/app_constants.dart';
import 'package:et_smartglass/features/voice/services/android_speech_engine.dart';
import 'package:et_smartglass/features/voice/services/speech_input_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('et_smartglass/android_speech');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    calls.clear();
  });

  test(
    'applies preferences and waits for each native completion before continuing',
    () async {
      final firstPlayback = Completer<void>();
      final engine = AndroidSpeechEngine(
        readPreference: (key) async {
          return key == AppConstants.prefTtsSpeed ? '0.7' : '1.5';
        },
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (calls.length == 1) await firstPlayback.future;
        return null;
      });

      final speech = engine.speak('${'word ' * 900}last words');
      await pumpEventQueue();
      expect(calls.map((call) => call.method), ['speak']);
      expect(calls.first.arguments['rate'], 1.4);
      expect(calls.first.arguments['pitch'], 1.5);
      expect(
        (calls.first.arguments['text'] as String).length,
        lessThanOrEqualTo(4000),
      );
      firstPlayback.complete();
      await speech;
      expect(calls.map((call) => call.method), ['speak', 'speak']);
      expect(calls.last.arguments['text'], endsWith('last words'));
    },
  );

  test(
    'stop prevents pending preference loading from dispatching old speech',
    () async {
      final preferences = Completer<String?>();
      final engine = AndroidSpeechEngine(
        readPreference: (_) => preferences.future,
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });

      final speech = engine.speak('Cancelled scene');
      await engine.stop();
      preferences.complete(null);
      await speech;
      expect(calls.map((call) => call.method), ['stop']);
    },
  );

  test('rejects phrases containing commands without executing them', () {
    expect(VoiceCommand.parse(' Describe! '), VoiceCommand.describe);
    expect(VoiceCommand.parse('describe scene'), VoiceCommand.describe);
    expect(VoiceCommand.parse('describe surroundings'), VoiceCommand.describe);
    expect(VoiceCommand.parse('describe image'), VoiceCommand.describe);
    expect(VoiceCommand.parse('describe this'), VoiceCommand.describe);
    expect(VoiceCommand.parse('open describe'), VoiceCommand.describe);
    expect(VoiceCommand.parse('the scribe'), VoiceCommand.describe);
    expect(VoiceCommand.parse('ASK.'), VoiceCommand.ask);
    expect(VoiceCommand.parse('ask question'), VoiceCommand.ask);
    expect(VoiceCommand.parse('please ask a question'), VoiceCommand.ask);
    expect(VoiceCommand.parse('Read'), VoiceCommand.read);
    expect(VoiceCommand.parse('read text'), VoiceCommand.read);
    expect(VoiceCommand.parse('scan text'), VoiceCommand.read);
    expect(VoiceCommand.parse('go to read'), VoiceCommand.read);
    expect(VoiceCommand.parse('navigate'), VoiceCommand.navigate);
    expect(VoiceCommand.parse('navigation'), VoiceCommand.navigate);
    expect(VoiceCommand.parse('get directions'), VoiceCommand.navigate);
    expect(VoiceCommand.parse('STOP  SPEECH!'), VoiceCommand.stop);
    expect(VoiceCommand.parse('stop'), VoiceCommand.stop);
    expect(VoiceCommand.parse('stop speaking'), VoiceCommand.stop);
    expect(VoiceCommand.parse('please stop speech'), VoiceCommand.stop);
    expect(VoiceCommand.parse('read me a story'), isNull);
    expect(VoiceCommand.parse('do not stop speech'), isNull);
    expect(VoiceCommand.parse('please do not stop speech'), isNull);
    expect(VoiceCommand.parse("don't describe"), isNull);
    expect(VoiceCommand.parse('no navigate'), isNull);
    expect(VoiceCommand.parse('open stop'), isNull);
    expect(VoiceCommand.parse('   '), isNull);
  });
}
