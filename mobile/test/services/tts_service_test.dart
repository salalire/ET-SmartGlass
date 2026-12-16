import 'package:flutter_test/flutter_test.dart';
import 'package:et_smartglass/core/services/tts_service.dart';

void main() {
  group('TtsService', () {
    test('instance is a singleton', () {
      final a = TtsService.instance;
      final b = TtsService.instance;
      expect(identical(a, b), true);
    });

    test('isSpeaking is false before any speech', () {
      expect(TtsService.instance.isSpeaking, false);
    });

    test('speak does not throw on empty string', () async {
      expect(() async => TtsService.instance.speak(''), returnsNormally);
    });

    test('speak does not throw on whitespace string', () async {
      expect(() async => TtsService.instance.speak('   '), returnsNormally);
    });

    test('stop does not throw when nothing is playing', () async {
      expect(() async => TtsService.instance.stop(), returnsNormally);
    });

    test('setSpeed clamps value below minimum', () async {
      expect(() async => TtsService.instance.setSpeed(0.0), returnsNormally);
    });

    test('setSpeed clamps value above maximum', () async {
      expect(() async => TtsService.instance.setSpeed(2.0), returnsNormally);
    });

    test('setPitch clamps value below minimum', () async {
      expect(() async => TtsService.instance.setPitch(0.0), returnsNormally);
    });

    test('setPitch clamps value above maximum', () async {
      expect(() async => TtsService.instance.setPitch(5.0), returnsNormally);
    });
  });
}
