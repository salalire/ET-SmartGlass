import 'package:dio/dio.dart';
import 'package:et_smartglass/models/api_error_response.dart';

/// Normalized API client exception carrying stable code, user message, and tracing ID.
class ApiClientException implements Exception {
  final String code;
  final String userMessage;
  final int? statusCode;
  final String? requestId;
  final int? retryAfterSeconds;

  const ApiClientException({
    required this.code,
    required this.userMessage,
    this.statusCode,
    this.requestId,
    this.retryAfterSeconds,
  });
}

/// Maps Dio failures and FastAPI ErrorResponse envelopes to user-safe exceptions.
ApiClientException mapDioException(DioException err) {
  switch (err.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.transformTimeout:
      return const ApiClientException(
        code: 'CLIENT_TIMEOUT',
        userMessage: 'The request took too long. Please try again.',
      );
    case DioExceptionType.connectionError:
      return const ApiClientException(
        code: 'NETWORK_UNAVAILABLE',
        userMessage:
            'Cannot reach the backend server. Check your connection and server URL.',
      );
    case DioExceptionType.cancel:
      return const ApiClientException(
        code: 'REQUEST_CANCELLED',
        userMessage: 'Request was cancelled.',
      );
    case DioExceptionType.badResponse:
      return _mapBadResponse(err.response);
    case DioExceptionType.badCertificate:
    case DioExceptionType.unknown:
      return const ApiClientException(
        code: 'NETWORK_ERROR',
        userMessage: 'Unable to communicate with the server. Please try again.',
      );
  }
}

ApiClientException _mapBadResponse(Response<dynamic>? response) {
  final statusCode = response?.statusCode;
  final retryAfterHeader = _parseRetryAfterHeader(response?.headers);
  final data = response?.data;

  if (data is Map<String, dynamic> && data.containsKey('error')) {
    try {
      final parsed = ApiErrorResponse.fromJson(data);
      final retryAfter =
          retryAfterHeader ??
          _extractRetryAfterFromDetails(parsed.error.details);
      return ApiClientException(
        code: parsed.error.code,
        userMessage: _friendlyMessageForCode(
          parsed.error.code,
          retryAfterSeconds: retryAfter,
          fallback: parsed.error.message,
        ),
        statusCode: statusCode,
        requestId: parsed.requestId,
        retryAfterSeconds: retryAfter,
      );
    } on FormatException {
      // Fall through to status-based mapping if error JSON is malformed.
    }
  }

  return _mapByStatusCode(statusCode, retryAfterHeader: retryAfterHeader);
}

int? _parseRetryAfterHeader(Headers? headers) {
  final raw = headers?.value('retry-after')?.trim();
  if (raw == null || raw.isEmpty) return null;
  final parsed = int.tryParse(raw);
  return (parsed != null && parsed > 0) ? parsed : null;
}

int? _extractRetryAfterFromDetails(dynamic details) {
  if (details is Map<String, dynamic>) {
    final val = details['retry_after_seconds'];
    if (val is int && val > 0) return val;
  }
  return null;
}

String _friendlyMessageForCode(
  String code, {
  int? retryAfterSeconds,
  required String fallback,
}) {
  switch (code) {
    case 'MISSING_IMAGE':
    case 'INVALID_IMAGE_DATA':
      return 'Could not read the captured photo. Please capture a new image.';
    case 'UNSUPPORTED_IMAGE_FORMAT':
      return 'Unsupported image format. Please use JPEG, PNG, or WebP.';
    case 'IMAGE_TOO_LARGE':
      return 'Image is too large (maximum 5 MB). Please choose a smaller image.';
    case 'EMPTY_QUESTION':
      return 'Please enter a question about the image.';
    case 'INVALID_QUESTION':
      return 'Your question is invalid or exceeds 500 characters.';
    case 'INVALID_REQUEST':
      return 'The request parameters were invalid. Please try again.';
    case 'RATE_LIMIT_EXCEEDED':
      if (retryAfterSeconds != null) {
        return 'Too many AI requests. Please wait ${retryAfterSeconds}s and try again.';
      }
      return 'Too many AI requests. Please wait a moment and try again.';
    case 'AI_PROVIDER_UNAVAILABLE':
      return 'The AI assistant is temporarily unavailable. Please try again shortly.';
    case 'REQUEST_TIMEOUT':
      return 'The AI service timed out processing your image. Please try again.';
    case 'INTERNAL_SERVER_ERROR':
      return 'A server error occurred. Please try again later.';
    default:
      return fallback.isNotEmpty
          ? fallback
          : 'Something went wrong. Please try again.';
  }
}

ApiClientException _mapByStatusCode(int? statusCode, {int? retryAfterHeader}) {
  switch (statusCode) {
    case 400:
      return const ApiClientException(
        code: 'INVALID_REQUEST',
        userMessage: 'The request was invalid. Please check your input.',
        statusCode: 400,
      );
    case 413:
      return const ApiClientException(
        code: 'IMAGE_TOO_LARGE',
        userMessage:
            'Image is too large (maximum 5 MB). Please choose a smaller image.',
        statusCode: 413,
      );
    case 415:
      return const ApiClientException(
        code: 'UNSUPPORTED_IMAGE_FORMAT',
        userMessage: 'Unsupported image format. Please use JPEG, PNG, or WebP.',
        statusCode: 415,
      );
    case 429:
      final waitMsg = retryAfterHeader != null
          ? 'Too many AI requests. Please wait ${retryAfterHeader}s and try again.'
          : 'Too many AI requests. Please wait a moment and try again.';
      return ApiClientException(
        code: 'RATE_LIMIT_EXCEEDED',
        userMessage: waitMsg,
        statusCode: 429,
        retryAfterSeconds: retryAfterHeader,
      );
    case 503:
      return const ApiClientException(
        code: 'AI_PROVIDER_UNAVAILABLE',
        userMessage:
            'The AI assistant is temporarily unavailable. Please try again shortly.',
        statusCode: 503,
      );
    case 504:
      return const ApiClientException(
        code: 'REQUEST_TIMEOUT',
        userMessage:
            'The AI service timed out processing your image. Please try again.',
        statusCode: 504,
      );
    default:
      if (statusCode != null && statusCode >= 500) {
        return ApiClientException(
          code: 'INTERNAL_SERVER_ERROR',
          userMessage: 'A server error occurred. Please try again later.',
          statusCode: statusCode,
        );
      }
      return ApiClientException(
        code: 'HTTP_ERROR',
        userMessage: 'Request failed (status ${statusCode ?? "unknown"}).',
        statusCode: statusCode,
      );
  }
}
