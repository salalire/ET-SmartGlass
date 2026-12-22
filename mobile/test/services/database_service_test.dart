import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:et_smartglass/core/constants/app_constants.dart';
import 'package:et_smartglass/core/services/database_service.dart';

void main() {
  late Directory tempDir;
  late DatabaseService dbService;
  var dbIndex = 0;

  setUpAll(() {
    // Use isolated temp SQLite files for tests (no Android required)
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('et_smartglass_db_test_');
    dbIndex += 1;
    dbService = DatabaseService(dbPath: '${tempDir.path}/test_$dbIndex.db');
  });

  tearDown(() async {
    await dbService.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('DatabaseService — history', () {
    test('inserts and retrieves a history record', () async {
      await dbService.insertHistory(
        type: 'describe',
        result: 'A road with trees on both sides.',
      );
      final history = await dbService.getHistory();
      expect(history.length, 1);
      expect(history.first['type'], 'describe');
      expect(history.first['result'], 'A road with trees on both sides.');
    });

    test('inserts ask record with question input', () async {
      await dbService.insertHistory(
        type: 'ask',
        input: 'What colour is the sign?',
        result: 'The sign is red.',
      );
      final history = await dbService.getHistory();
      expect(history.first['input'], 'What colour is the sign?');
      expect(history.first['result'], 'The sign is red.');
    });

    test('clears all history records', () async {
      await dbService.insertHistory(type: 'read', result: 'STOP');
      await dbService.insertHistory(type: 'read', result: 'EXIT');
      await dbService.clearHistory();
      final history = await dbService.getHistory();
      expect(history.isEmpty, true);
    });

    test('returns records newest first', () async {
      await dbService.insertHistory(type: 'read', result: 'First');
      await Future.delayed(const Duration(milliseconds: 10));
      await dbService.insertHistory(type: 'read', result: 'Second');
      final history = await dbService.getHistory();
      expect(history.first['result'], 'Second');
    });

    test(
      'insertHistoryIfEnabled skips saving when save_history is false and keeps existing rows',
      () async {
        await dbService.insertHistoryIfEnabled(
          type: 'describe',
          result: 'Existing saved entry',
        );
        await dbService.setPreference(AppConstants.prefSaveHistory, 'false');

        final skippedId = await dbService.insertHistoryIfEnabled(
          type: 'ask',
          input: 'Should not save',
          result: 'Ignored answer',
        );

        expect(skippedId, isNull);
        final history = await dbService.getHistory();
        expect(history.length, 1);
        expect(history.first['result'], 'Existing saved entry');
        expect(history.first['image_path'], isNull);
      },
    );
  });

  group('DatabaseService — preferences', () {
    test('reads default tts_speed and high_contrast preferences', () async {
      final speed = await dbService.getPreference('tts_speed');
      expect(speed, '0.5');
      expect(await dbService.isHighContrastEnabled(), isFalse);
    });

    test(
      'updates and reads back preferences including high_contrast',
      () async {
        await dbService.setPreference('tts_speed', '0.8');
        await dbService.setPreference(AppConstants.prefHighContrast, 'true');
        final speed = await dbService.getPreference('tts_speed');
        expect(speed, '0.8');
        expect(await dbService.isHighContrastEnabled(), isTrue);
      },
    );

    test('returns null for unknown preference key', () async {
      final val = await dbService.getPreference('nonexistent_key');
      expect(val, isNull);
    });
  });
}
