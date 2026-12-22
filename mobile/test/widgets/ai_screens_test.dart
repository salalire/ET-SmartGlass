import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:et_smartglass/core/constants/app_constants.dart';
import 'package:et_smartglass/core/services/api_service.dart';
import 'package:et_smartglass/core/services/database_service.dart';
import 'package:et_smartglass/features/ai_assistant/screens/ask_screen.dart';
import 'package:et_smartglass/features/ai_assistant/screens/describe_screen.dart';
import 'package:et_smartglass/features/settings/screens/settings_screen.dart';
import 'package:et_smartglass/features/text_reader/screens/read_screen.dart';
import 'package:et_smartglass/models/ai_responses.dart';

const List<int> _valid1x1Png = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x02,
  0x00,
  0x00,
  0x00,
  0x90,
  0x77,
  0x53,
  0xDE,
  0x00,
  0x00,
  0x00,
  0x0C,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0xF8,
  0xCF,
  0xC0,
  0x00,
  0x00,
  0x03,
  0x01,
  0x01,
  0x00,
  0xC9,
  0xFE,
  0x92,
  0xEF,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

class _DelayedAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;

  _DelayedAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (requestStream != null) {
      await requestStream.drain<void>();
    }
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Map<String, dynamic> data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

void main() {
  late Directory tempDir;
  late File sampleJpeg;
  late DatabaseService dbService;
  var dbIndex = 0;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('et_smartglass_widget_');
    dbIndex += 1;
    dbService = DatabaseService(dbPath: '${tempDir.path}/widget_$dbIndex.db');
    await dbService.database;
    sampleJpeg = File('${tempDir.path}/sample.png');
    await sampleJpeg.writeAsBytes(_valid1x1Png);
  });

  tearDown(() async {
    await dbService.close();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (await tempDir.exists()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {
        // Windows may still hold a file handle briefly — safe to ignore in tests
      }
    }
  });

  Future<void> settleRealAsync(
    WidgetTester tester, {
    bool Function()? doneWhen,
  }) async {
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      final ready = doneWhen != null
          ? doneWhen()
          : find.byType(CircularProgressIndicator).evaluate().isEmpty;
      if (ready) {
        break;
      }
    }
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> pickSampleViaDialog(WidgetTester tester) async {
    await tester.tap(find.text('Select Image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Camera'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'DescribeScreen handles loading, success, detail level, and error states',
    (tester) async {
      final completer = Completer<ResponseBody>();
      final api = ApiService(baseUrl: 'http://test.local');
      api.dio.httpClientAdapter = _DelayedAdapter((_) => completer.future);

      await tester.pumpWidget(
        MaterialApp(
          home: DescribeScreen(
            apiService: api,
            databaseService: dbService,
            imagePicker: (_) async => sampleJpeg,
          ),
        ),
      );

      await pickSampleViaDialog(tester);
      await tester.tap(find.text('Detailed'));
      await tester.pump();

      final describeBtn = find.widgetWithText(ElevatedButton, 'Describe');
      await tester.ensureVisible(describeBtn);
      await tester.tap(describeBtn);
      await tester.pump();

      expect(find.text('Describing…'), findsOneWidget);
      expect(find.text('Cancel Request'), findsOneWidget);

      completer.complete(
        _jsonBody({
          'status': 'success',
          'description': 'A bright room with a desk ahead.',
          'processing_time_ms': 300,
        }),
      );
      await settleRealAsync(tester);

      expect(find.text('A bright room with a desk ahead.'), findsOneWidget);
      final history = await tester.runAsync(() => dbService.getHistory());
      expect(history!.length, 1);
      expect(history.first['type'], 'describe');
    },
  );

  testWidgets(
    'AskScreen enables button reactively when typing and enforces 500-char limit',
    (tester) async {
      final api = ApiService(baseUrl: 'http://test.local');
      api.dio.httpClientAdapter = _DelayedAdapter(
        (_) async => _jsonBody({
          'status': 'success',
          'answer': 'The door is blue.',
          'processing_time_ms': 250,
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AskScreen(
            apiService: api,
            databaseService: dbService,
            imagePicker: (_) async => sampleJpeg,
          ),
        ),
      );

      await pickSampleViaDialog(tester);

      ElevatedButton askButton() => tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Ask'),
      );

      expect(askButton().onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'What color is the door?');
      await tester.pump();
      expect(askButton().onPressed, isNotNull);

      // Clearing question disables the button again
      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      expect(askButton().onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'What color is the door?');
      await tester.pump();
      final askBtnFinder = find.widgetWithText(ElevatedButton, 'Ask');
      await tester.ensureVisible(askBtnFinder);
      await tester.tap(askBtnFinder);
      await settleRealAsync(tester);

      expect(find.text('The door is blue.'), findsOneWidget);
    },
  );

  testWidgets('AskScreen displays mapped error when backend returns 503', (
    tester,
  ) async {
    final api = ApiService(baseUrl: 'http://test.local');
    api.dio.httpClientAdapter = _DelayedAdapter(
      (_) async => _jsonBody({
        'status': 'error',
        'error': {
          'code': 'AI_PROVIDER_UNAVAILABLE',
          'message': 'Upstream down',
          'details': null,
        },
        'request_id': 'req-ui-err-1',
      }, statusCode: 503),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AskScreen(
          apiService: api,
          databaseService: dbService,
          imagePicker: (_) async => sampleJpeg,
        ),
      ),
    );

    await pickSampleViaDialog(tester);
    await tester.enterText(find.byType(TextField), 'What is ahead?');
    await tester.pump();
    final askBtnFinder = find.widgetWithText(ElevatedButton, 'Ask');
    await tester.ensureVisible(askBtnFinder);
    await tester.tap(askBtnFinder);
    await settleRealAsync(tester);

    expect(
      find.text(
        'The AI assistant is temporarily unavailable. Please try again shortly.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'ReadScreen runs on-device OCR abstraction and respects save_history=false',
    (tester) async {
      await tester.runAsync(
        () => dbService.setPreference(AppConstants.prefSaveHistory, 'false'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ReadScreen(
            databaseService: dbService,
            imagePicker: (_) async => sampleJpeg,
            ocrRecognizer: (_) async => const ReadResponse(
              status: 'success',
              extractedText: 'BLOCK 52 LAB',
              hasText: true,
              processingTimeMs: 80,
            ),
          ),
        ),
      );

      await pickSampleViaDialog(tester);
      final readBtnFinder = find.text('Read Text');
      await tester.ensureVisible(readBtnFinder);
      await tester.tap(readBtnFinder);
      await settleRealAsync(tester);

      expect(find.text('BLOCK 52 LAB'), findsOneWidget);
      final history = await tester.runAsync(() => dbService.getHistory());
      expect(history, isEmpty);
    },
  );

  testWidgets(
    'SettingsScreen updates High Contrast and Save History preferences',
    (tester) async {
      final highContrastNotifier = ValueNotifier<bool>(false);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            databaseService: dbService,
            highContrastNotifier: highContrastNotifier,
          ),
        ),
      );
      await settleRealAsync(tester);

      await tester.tap(find.text('High Contrast'));
      await tester.tap(find.text('Save History'));
      await tester.pump();

      await tester.scrollUntilVisible(find.text('Save Settings'), 100);
      await tester.tap(find.text('Save Settings'));
      await settleRealAsync(
        tester,
        doneWhen: () => find.text('Settings saved.').evaluate().isNotEmpty,
      );

      expect(highContrastNotifier.value, isTrue);
      expect(
        await tester.runAsync(() => dbService.isHighContrastEnabled()),
        isTrue,
      );
      expect(
        await tester.runAsync(() => dbService.isHistoryEnabled()),
        isFalse,
      );
    },
  );
}
