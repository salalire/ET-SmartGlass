import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:et_smartglass/core/constants/app_constants.dart';
import 'package:et_smartglass/core/services/api_exception.dart';
import 'package:et_smartglass/core/services/mock_ai_interceptor.dart';
import 'package:et_smartglass/core/utils/image_utils.dart';
import 'package:et_smartglass/models/ai_responses.dart';
import 'package:et_smartglass/models/health_response.dart';

/// Result wrapper returned by API service calls.
class ApiResult<T> {
  final T? data;
  final String? error;
  final String? errorCode;
  final int? retryAfterSeconds;
  final String? requestId;

  bool get isSuccess => error == null && data != null;

  const ApiResult.success(this.data)
    : error = null,
      errorCode = null,
      retryAfterSeconds = null,
      requestId = null;

  const ApiResult.failure(
    this.error, {
    this.errorCode,
    this.retryAfterSeconds,
    this.requestId,
  }) : data = null;

  factory ApiResult.fromClientException(ApiClientException exc) {
    return ApiResult.failure(
      exc.userMessage,
      errorCode: exc.code,
      retryAfterSeconds: exc.retryAfterSeconds,
      requestId: exc.requestId,
    );
  }
}

/// HTTP client service communicating with the ET-SmartGlass FastAPI backend.
class ApiService {
  final Dio dio;

  ApiService({
    Dio? dio,
    String baseUrl = AppConstants.backendBaseUrl,
    bool enableMockAi = AppConstants.useMockAi,
  }) : dio =
           dio ??
           _createDefaultDio(baseUrl: baseUrl, enableMockAi: enableMockAi);

  static final ApiService instance = ApiService();

  static Dio _createDefaultDio({
    required String baseUrl,
    required bool enableMockAi,
  }) {
    final client = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(
          milliseconds: AppConstants.connectTimeoutMs,
        ),
        sendTimeout: const Duration(milliseconds: AppConstants.sendTimeoutMs),
        receiveTimeout: const Duration(
          milliseconds: AppConstants.receiveTimeoutMs,
        ),
        headers: const {'Accept': 'application/json'},
      ),
    );
    if (enableMockAi) {
      client.interceptors.add(MockAiInterceptor());
    }
    client.interceptors.add(_SafeLoggingInterceptor());
    return client;
  }

  // ── Health ────────────────────────────────────────────────────────────────

  Future<ApiResult<HealthResponse>> checkHealth({
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await dio.get<dynamic>(
        AppConstants.healthEndpoint,
        cancelToken: cancelToken,
      );
      final data = response.data;
      if (data is! Map<String, dynamic>) {
        return const ApiResult.failure(
          'Unexpected response format from health endpoint.',
          errorCode: 'INVALID_RESPONSE',
        );
      }
      return ApiResult.success(HealthResponse.fromJson(data));
    } on DioException catch (e) {
      return ApiResult.fromClientException(mapDioException(e));
    } on FormatException {
      return const ApiResult.failure(
        'Unexpected health response from server.',
        errorCode: 'INVALID_RESPONSE',
      );
    } catch (e) {
      debugPrint('[API] checkHealth unexpected error: $e');
      return const ApiResult.failure(
        'Unexpected error checking backend status.',
        errorCode: 'UNKNOWN_ERROR',
      );
    }
  }

  // ── Describe ──────────────────────────────────────────────────────────────

  Future<ApiResult<DescribeResponse>> describe({
    required ValidatedImageFile image,
    DescribeDetailLevel detailLevel = DescribeDetailLevel.concise,
    String language = AppConstants.defaultLanguage,
    CancelToken? cancelToken,
  }) async {
    try {
      final formData = FormData.fromMap({
        'image': await MultipartFile.fromFile(
          image.file.path,
          filename: image.filename,
          contentType: DioMediaType.parse(image.mimeType),
        ),
        'detail_level': detailLevel.apiValue,
        'language': language,
      });

      final response = await dio.post<dynamic>(
        AppConstants.describeEndpoint,
        data: formData,
        cancelToken: cancelToken,
      );

      final data = response.data;
      if (data is! Map<String, dynamic>) {
        return const ApiResult.failure(
          'Unexpected response format from Describe endpoint.',
          errorCode: 'INVALID_RESPONSE',
        );
      }
      return ApiResult.success(DescribeResponse.fromJson(data));
    } on DioException catch (e) {
      return ApiResult.fromClientException(mapDioException(e));
    } on FormatException {
      return const ApiResult.failure(
        'Could not parse scene description response.',
        errorCode: 'INVALID_RESPONSE',
      );
    } catch (e) {
      debugPrint('[API] describe unexpected error: $e');
      return const ApiResult.failure(
        'Unexpected error describing the image.',
        errorCode: 'UNKNOWN_ERROR',
      );
    }
  }

  // ── Ask ───────────────────────────────────────────────────────────────────

  Future<ApiResult<AskResponse>> ask({
    required ValidatedImageFile image,
    required String question,
    String language = AppConstants.defaultLanguage,
    CancelToken? cancelToken,
  }) async {
    final trimmedQuestion = question.trim();
    if (trimmedQuestion.isEmpty) {
      return const ApiResult.failure(
        'Please enter a question about the image.',
        errorCode: 'EMPTY_QUESTION',
      );
    }
    if (trimmedQuestion.length > AppConstants.maxQuestionLength) {
      return const ApiClientException(
        code: 'INVALID_QUESTION',
        userMessage: 'Your question exceeds the 500-character limit.',
      ).toFailureResult();
    }

    try {
      final formData = FormData.fromMap({
        'image': await MultipartFile.fromFile(
          image.file.path,
          filename: image.filename,
          contentType: DioMediaType.parse(image.mimeType),
        ),
        'question': trimmedQuestion,
        'language': language,
      });

      final response = await dio.post<dynamic>(
        AppConstants.askEndpoint,
        data: formData,
        cancelToken: cancelToken,
      );

      final data = response.data;
      if (data is! Map<String, dynamic>) {
        return const ApiResult.failure(
          'Unexpected response format from Ask endpoint.',
          errorCode: 'INVALID_RESPONSE',
        );
      }
      return ApiResult.success(AskResponse.fromJson(data));
    } on DioException catch (e) {
      return ApiResult.fromClientException(mapDioException(e));
    } on FormatException {
      return const ApiResult.failure(
        'Could not parse answer response.',
        errorCode: 'INVALID_RESPONSE',
      );
    } catch (e) {
      debugPrint('[API] ask unexpected error: $e');
      return const ApiResult.failure(
        'Unexpected error answering the question.',
        errorCode: 'UNKNOWN_ERROR',
      );
    }
  }
}

extension on ApiClientException {
  ApiResult<T> toFailureResult<T>() => ApiResult.fromClientException(this);
}

class _SafeLoggingInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    // Log method and path only — never log raw image bytes, headers, or credentials.
    debugPrint('[API] -> ${options.method} ${options.path}');
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final reqId = response.headers.value('x-request-id');
    debugPrint(
      '[API] <- ${response.statusCode} ${response.requestOptions.path}'
      '${reqId != null ? " request_id=$reqId" : ""}',
    );
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final reqId = err.response?.headers.value('x-request-id');
    debugPrint(
      '[API] !! ${err.type.name} ${err.response?.statusCode ?? ""} '
      '${err.requestOptions.path}'
      '${reqId != null ? " request_id=$reqId" : ""}',
    );
    handler.next(err);
  }
}
