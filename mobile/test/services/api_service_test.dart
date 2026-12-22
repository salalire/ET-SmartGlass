import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:et_smartglass/core/constants/app_constants.dart';
import 'package:et_smartglass/core/services/api_service.dart';
import 'package:et_smartglass/core/utils/image_utils.dart';
import 'package:et_smartglass/models/ai_responses.dart';

typedef _MockResponder =
    FutureOr<ResponseBody> Function(RequestOptions options, String bodyText);

class _FakeHttpClientAdapter implements HttpClientAdapter {
  final _MockResponder responder;

  _FakeHttpClientAdapter(this.responder);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
        if (options.cancelToken?.isCancelled ?? false) {
          throw DioException.requestCancelled(
            requestOptions: options,
            reason: 'Cancelled',
          );
        }
      }
    }
    final bodyText = utf8.decode(bytes, allowMalformed: true);
    return responder(options, bodyText);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(
  Map<String, dynamic> payload, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromString(
    jsonEncode(payload),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
      ...?headers,
    },
  );
}

Future<ValidatedImageFile> _createTempImage(
  Directory dir,
  String name,
  List<int> headerBytes,
) async {
  final file = File('${dir.path}/$name');
  await file.writeAsBytes([...headerBytes, 0x00, 0x01, 0x02]);
  final validation = await ImageUtils.validateImageFile(file);
  expect(validation.isValid, isTrue, reason: validation.error);
  return validation.image!;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('et_smartglass_api_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ApiResult', () {
    test('success result has data and no error', () {
      const result = ApiResult.success('A busy street.');
      expect(result.isSuccess, true);
      expect(result.data, 'A busy street.');
      expect(result.error, isNull);
    });

    test('failure result has error and no data', () {
      const result = ApiResult<String>.failure('Connection timed out.');
      expect(result.isSuccess, false);
      expect(result.error, 'Connection timed out.');
      expect(result.data, isNull);
    });

    test('success with null data is not success', () {
      const result = ApiResult<String>.success(null);
      expect(result.isSuccess, false);
    });

    test('failure with empty string error is failure', () {
      const result = ApiResult<String>.failure('');
      expect(result.isSuccess, false);
    });

    test('success works with bool type', () {
      const result = ApiResult.success(true);
      expect(result.isSuccess, true);
      expect(result.data, true);
    });
  });

  group('ApiConfig & Dio timeouts', () {
    test('configures contract endpoint paths and timeouts', () {
      expect(AppConstants.healthEndpoint, '/api/v1/health');
      expect(AppConstants.describeEndpoint, '/api/v1/ai/describe');
      expect(AppConstants.askEndpoint, '/api/v1/ai/ask');
      expect(AppConstants.maxQuestionLength, 500);
      expect(AppConstants.maxImageSizeBytes, 5 * 1024 * 1024);

      final service = ApiService(baseUrl: 'http://127.0.0.1:8000');
      expect(service.dio.options.baseUrl, 'http://127.0.0.1:8000');
      expect(service.dio.options.connectTimeout, const Duration(seconds: 10));
      expect(service.dio.options.sendTimeout, const Duration(seconds: 20));
      expect(service.dio.options.receiveTimeout, const Duration(seconds: 95));
    });
  });

  group('ApiService HTTP integration (mocked Dio)', () {
    ApiService buildMockService(_MockResponder responder) {
      final service = ApiService(baseUrl: 'http://test.local');
      service.dio.httpClientAdapter = _FakeHttpClientAdapter(responder);
      return service;
    }

    test('checkHealth parses valid HealthResponse', () async {
      late RequestOptions captured;
      final service = buildMockService((options, _) {
        captured = options;
        return _jsonBody({
          'status': 'healthy',
          'application': 'ET-SmartGlass Backend',
          'version': '1.0.0',
        });
      });

      final res = await service.checkHealth();
      expect(captured.method, 'GET');
      expect(captured.path, '/api/v1/health');
      expect(res.isSuccess, isTrue);
      expect(res.data!.isHealthy, isTrue);
      expect(res.data!.application, 'ET-SmartGlass Backend');
      expect(res.data!.version, '1.0.0');
    });

    test('checkHealth handles malformed JSON response', () async {
      final service = buildMockService((_, _) => _jsonBody({'status': 123}));
      final res = await service.checkHealth();
      expect(res.isSuccess, isFalse);
      expect(res.errorCode, 'INVALID_RESPONSE');
    });

    test(
      'describe uploads JPEG, PNG, and WebP with correct MIME types',
      () async {
        final jpeg = await _createTempImage(tempDir, 'a.jpg', [
          0xFF,
          0xD8,
          0xFF,
          0xE0,
        ]);
        final png = await _createTempImage(tempDir, 'b.png', [
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
          0x1A,
          0x0A,
        ]);
        final webp = await _createTempImage(tempDir, 'c.webp', [
          0x52,
          0x49,
          0x46,
          0x46,
          0x10,
          0x00,
          0x00,
          0x00,
          0x57,
          0x45,
          0x42,
          0x50,
        ]);

        for (final item in [
          (img: jpeg, expectedMime: 'image/jpeg', expectedName: 'a.jpg'),
          (img: png, expectedMime: 'image/png', expectedName: 'b.png'),
          (img: webp, expectedMime: 'image/webp', expectedName: 'c.webp'),
        ]) {
          late RequestOptions captured;
          late String capturedBody;
          final service = buildMockService((options, bodyText) {
            captured = options;
            capturedBody = bodyText;
            return _jsonBody({
              'status': 'success',
              'description': 'A desk ahead.',
              'processing_time_ms': 420,
            });
          });

          final res = await service.describe(
            image: item.img,
            detailLevel: DescribeDetailLevel.detailed,
            language: 'en',
          );

          expect(res.isSuccess, isTrue);
          expect(res.data!.description, 'A desk ahead.');
          expect(res.data!.processingTimeMs, 420);
          expect(captured.method, 'POST');
          expect(captured.path, '/api/v1/ai/describe');
          expect(capturedBody, contains('filename="${item.expectedName}"'));
          expect(
            capturedBody.toLowerCase(),
            contains('content-type: ${item.expectedMime}'),
          );
          expect(capturedBody, contains('name="detail_level"'));
          expect(capturedBody, contains('detailed'));
          expect(capturedBody, contains('name="language"'));
        }
      },
    );

    test('ask sends trimmed question and parses AskResponse', () async {
      final jpeg = await _createTempImage(tempDir, 'sign.jpg', [
        0xFF,
        0xD8,
        0xFF,
        0xE0,
      ]);
      late RequestOptions captured;
      late String capturedBody;

      final service = buildMockService((options, bodyText) {
        captured = options;
        capturedBody = bodyText;
        return _jsonBody({
          'status': 'success',
          'answer': 'Room 204.',
          'processing_time_ms': 510,
        });
      });

      final res = await service.ask(
        image: jpeg,
        question: '   What room is on the sign?   ',
      );

      expect(res.isSuccess, isTrue);
      expect(res.data!.answer, 'Room 204.');
      expect(captured.path, '/api/v1/ai/ask');
      expect(capturedBody, contains('name="question"'));
      expect(capturedBody, contains('What room is on the sign?'));
    });

    test('ask rejects empty or over-500-char questions locally', () async {
      final jpeg = await _createTempImage(tempDir, 'q.jpg', [
        0xFF,
        0xD8,
        0xFF,
        0xE0,
      ]);
      var called = false;
      final service = buildMockService((_, _) {
        called = true;
        return _jsonBody({});
      });

      final emptyRes = await service.ask(image: jpeg, question: '   ');
      expect(emptyRes.isSuccess, isFalse);
      expect(emptyRes.errorCode, 'EMPTY_QUESTION');

      final longRes = await service.ask(image: jpeg, question: 'a' * 501);
      expect(longRes.isSuccess, isFalse);
      expect(longRes.errorCode, 'INVALID_QUESTION');
      expect(called, isFalse);
    });

    test(
      'maps 400, 413, 415, 429+Retry-After, 500, 503, and 504 errors',
      () async {
        final jpeg = await _createTempImage(tempDir, 'err.jpg', [
          0xFF,
          0xD8,
          0xFF,
          0xE0,
        ]);

        final cases = [
          (
            status: 400,
            code: 'INVALID_IMAGE_DATA',
            msg: 'Corrupted',
            headers: null,
            expectedRetry: null,
          ),
          (
            status: 413,
            code: 'IMAGE_TOO_LARGE',
            msg: 'Too big',
            headers: null,
            expectedRetry: null,
          ),
          (
            status: 415,
            code: 'UNSUPPORTED_IMAGE_FORMAT',
            msg: 'Bad mime',
            headers: null,
            expectedRetry: null,
          ),
          (
            status: 429,
            code: 'RATE_LIMIT_EXCEEDED',
            msg: 'Slow down',
            headers: {
              'retry-after': ['42'],
            },
            expectedRetry: 42,
          ),
          (
            status: 500,
            code: 'INTERNAL_SERVER_ERROR',
            msg: 'Internal error',
            headers: null,
            expectedRetry: null,
          ),
          (
            status: 503,
            code: 'AI_PROVIDER_UNAVAILABLE',
            msg: 'Unavailable',
            headers: null,
            expectedRetry: null,
          ),
          (
            status: 504,
            code: 'REQUEST_TIMEOUT',
            msg: 'Timeout',
            headers: null,
            expectedRetry: null,
          ),
        ];

        for (final c in cases) {
          final service = buildMockService((_, _) {
            return _jsonBody(
              {
                'status': 'error',
                'error': {'code': c.code, 'message': c.msg, 'details': null},
                'request_id': 'req-test-123',
              },
              statusCode: c.status,
              headers: c.headers,
            );
          });

          final res = await service.describe(image: jpeg);
          expect(res.isSuccess, isFalse);
          expect(res.errorCode, c.code);
          expect(res.requestId, 'req-test-123');
          expect(res.retryAfterSeconds, c.expectedRetry);
          expect(res.error, isNot(contains('req-test-123')));
        }
      },
    );

    test(
      'handles malformed response and request cancellation cleanly',
      () async {
        final jpeg = await _createTempImage(tempDir, 'cancel.jpg', [
          0xFF,
          0xD8,
          0xFF,
          0xE0,
        ]);

        final malformedService = buildMockService(
          (_, _) => _jsonBody({'unexpected': 'shape'}),
        );
        final badRes = await malformedService.describe(image: jpeg);
        expect(badRes.isSuccess, isFalse);
        expect(badRes.errorCode, 'INVALID_RESPONSE');

        final token = CancelToken();
        final cancelService = buildMockService((options, _) {
          token.cancel('User cancelled');
          throw DioException.requestCancelled(
            requestOptions: options,
            reason: 'User cancelled',
          );
        });
        final cancelRes = await cancelService.describe(
          image: jpeg,
          cancelToken: token,
        );
        expect(cancelRes.isSuccess, isFalse);
        expect(cancelRes.errorCode, 'REQUEST_CANCELLED');
      },
    );

    test(
      'MockAiInterceptor serves health, describe, and ask offline',
      () async {
        final jpeg = await _createTempImage(tempDir, 'mock.jpg', [
          0xFF,
          0xD8,
          0xFF,
          0xE0,
        ]);
        final service = ApiService(
          baseUrl: 'http://10.0.2.2:8000',
          enableMockAi: true,
        );

        final health = await service.checkHealth();
        expect(health.isSuccess, isTrue);
        expect(health.data!.application, 'ET-SmartGlass Backend');

        final desc = await service.describe(
          image: jpeg,
          detailLevel: DescribeDetailLevel.detailed,
        );
        expect(desc.isSuccess, isTrue);
        expect(desc.data!.description, contains('Mock detailed scene'));

        final ask = await service.ask(
          image: jpeg,
          question: 'What is on the sign?',
        );
        expect(ask.isSuccess, isTrue);
        expect(ask.data!.answer, contains('Room 204'));
      },
    );
  });
}
