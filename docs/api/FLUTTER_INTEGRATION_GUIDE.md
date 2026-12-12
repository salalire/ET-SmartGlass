# ET-SmartGlass — Flutter API Integration Guide (Dio)

**Target Audience:** Kalkidan Fekadu Alemu *(Flutter & Text Recognition)*  
**Related Documents:** [API_CONTRACT.md](file:///home/salah/IETP/ET-SmartGlass/docs/api/API_CONTRACT.md) | [ERROR_HANDLING.md](file:///home/salah/IETP/ET-SmartGlass/docs/api/ERROR_HANDLING.md)  
**Note:** All Dart snippets below are **illustrative integration references** aligned with the API contract. Do not treat them as already-created files in `mobile/`.

---

## 1. Environment Base URL Configuration

Configure the backend base URL externally (e.g., via `--dart-define=API_BASE_URL=...` or environment config class in `mobile/lib/core/constants/`) instead of hardcoding a single IP:

| Scenario | Base URL | Setup Note |
|---|---|---|
| **Android Emulator** | `http://10.0.2.2:8000` | Emulator alias for host `127.0.0.1`. |
| **Physical Android (USB + ADB Reverse)** | `http://127.0.0.1:8000` | Run `adb reverse tcp:8000 tcp:8000` on the dev machine. |
| **Physical Android (Same Wi-Fi LAN)** | `http://<HOST_LAN_IP>:8000` | Start FastAPI with `--host 0.0.0.0 --port 8000`. |
| **Staging / Production** | `https://<BACKEND_DOMAIN>` | HTTPS endpoint once deployed. |

Append the versioned prefix `/api/v1` via `baseUrl` or endpoint constants:
- Health: `/api/v1/health` *(live now in Phase 1)*
- Describe: `/api/v1/ai/describe` *(Phase 2)*
- Ask: `/api/v1/ai/ask` *(Phase 2)*
- Read (optional backend fallback): `/api/v1/ai/read` *(Phase 2)*

---

## 2. Dio Client & Timeout Recommendations

Vision AI processing over mobile connections requires longer receive timeouts than typical CRUD calls:

| Timeout | Recommended Initial Value | Rationale |
|---|---|---|
| `connectTimeout` | `10 seconds` | Fails reasonably fast when backend/network is unreachable. |
| `sendTimeout` | `20 seconds` | Accommodates uploading JPEG/PNG images (up to 5 MB) over slower mobile links. |
| `receiveTimeout` | `95 seconds` | Exceeds the backend's 90-second AI timeout so slow Vision AI responses or clean `504` errors reach Flutter without premature client aborts. |

### Illustrative Dio Client Setup

```dart
import 'package:dio/dio.dart';

class ApiClientFactory {
  static Dio create({
    required String baseUrl,
    bool enableMockMode = false,
  }) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 95),
        headers: const {
          'Accept': 'application/json',
        },
      ),
    );

    if (enableMockMode) {
      dio.interceptors.add(MockAiInterceptor());
    }

    dio.interceptors.add(
      LogInterceptor(
        requestBody: false, // Never log raw binary image bytes
        responseBody: true,
      ),
    );

    return dio;
  }
}
```

> **Note:** Do not manually set `Content-Type: multipart/form-data` without a boundary—Dio automatically generates the proper `multipart/form-data; boundary=...` header when you pass a `FormData` body.

---

## 3. Suggested Dart Data Models

All models map directly to the JSON payloads in [API_CONTRACT.md](file:///home/salah/IETP/ET-SmartGlass/docs/api/API_CONTRACT.md) and [ERROR_HANDLING.md](file:///home/salah/IETP/ET-SmartGlass/docs/api/ERROR_HANDLING.md).

```dart
class DescribeResponse {
  final String status;
  final String description;
  final int processingTimeMs;

  const DescribeResponse({
    required this.status,
    required this.description,
    required this.processingTimeMs,
  });

  factory DescribeResponse.fromJson(Map<String, dynamic> json) {
    return DescribeResponse(
      status: json['status'] as String,
      description: json['description'] as String,
      processingTimeMs: json['processing_time_ms'] as int,
    );
  }
}

class AskResponse {
  final String status;
  final String answer;
  final int processingTimeMs;

  const AskResponse({
    required this.status,
    required this.answer,
    required this.processingTimeMs,
  });

  factory AskResponse.fromJson(Map<String, dynamic> json) {
    return AskResponse(
      status: json['status'] as String,
      answer: json['answer'] as String,
      processingTimeMs: json['processing_time_ms'] as int,
    );
  }
}

class ReadResponse {
  final String status;
  final String extractedText;
  final bool hasText;
  final int processingTimeMs;

  const ReadResponse({
    required this.status,
    required this.extractedText,
    required this.hasText,
    required this.processingTimeMs,
  });

  factory ReadResponse.fromJson(Map<String, dynamic> json) {
    return ReadResponse(
      status: json['status'] as String,
      extractedText: json['extracted_text'] as String,
      hasText: json['has_text'] as bool,
      processingTimeMs: json['processing_time_ms'] as int,
    );
  }
}

class ApiErrorDetail {
  final String code;
  final String message;
  final dynamic details;

  const ApiErrorDetail({
    required this.code,
    required this.message,
    this.details,
  });

  factory ApiErrorDetail.fromJson(Map<String, dynamic> json) {
    return ApiErrorDetail(
      code: json['code'] as String,
      message: json['message'] as String,
      details: json['details'],
    );
  }
}

class ApiErrorResponse {
  final String status;
  final ApiErrorDetail error;
  final String requestId;

  const ApiErrorResponse({
    required this.status,
    required this.error,
    required this.requestId,
  });

  factory ApiErrorResponse.fromJson(Map<String, dynamic> json) {
    return ApiErrorResponse(
      status: json['status'] as String,
      error: ApiErrorDetail.fromJson(json['error'] as Map<String, dynamic>),
      requestId: json['request_id'] as String,
    );
  }
}
```

---

## 4. Multipart Image Upload & API Service Example

Before uploading:
- Ensure the captured image is non-empty and encoded as JPEG, PNG, or WebP (JPEG is recommended for ESP32-CAM and low bandwidth).
- Keep the image under the configurable default `5 MB` (`5,242,880` bytes) limit; compress/resize on-device if needed before upload.
- For **Ask**, trim `question` and reject empty or `> 500`-character strings on the client before making a network call.

```dart
import 'dart:typed_data';
import 'package:dio/dio.dart';

class SmartGlassApiService {
  final Dio _dio;

  SmartGlassApiService(this._dio);

  Future<DescribeResponse> describeScene({
    required Uint8List imageBytes,
    String filename = 'capture.jpg',
    String mimeSubtype = 'jpeg',
    String detailLevel = 'concise',
    String language = 'en',
    CancelToken? cancelToken,
  }) async {
    final formData = FormData.fromMap({
      'image': MultipartFile.fromBytes(
        imageBytes,
        filename: filename,
        contentType: DioMediaType('image', mimeSubtype),
      ),
      'detail_level': detailLevel,
      'language': language,
    });

    final response = await _dio.post<Map<String, dynamic>>(
      '/api/v1/ai/describe',
      data: formData,
      cancelToken: cancelToken,
    );
    return DescribeResponse.fromJson(response.data!);
  }

  Future<AskResponse> askAboutImage({
    required Uint8List imageBytes,
    required String question,
    String filename = 'capture.jpg',
    String mimeSubtype = 'jpeg',
    String language = 'en',
    CancelToken? cancelToken,
  }) async {
    final trimmedQuestion = question.trim();
    if (trimmedQuestion.isEmpty) {
      throw const ApiClientException(
        code: 'EMPTY_QUESTION',
        userMessage: 'Please say or enter a question about the image.',
      );
    }

    final formData = FormData.fromMap({
      'image': MultipartFile.fromBytes(
        imageBytes,
        filename: filename,
        contentType: DioMediaType('image', mimeSubtype),
      ),
      'question': trimmedQuestion,
      'language': language,
    });

    final response = await _dio.post<Map<String, dynamic>>(
      '/api/v1/ai/ask',
      data: formData,
      cancelToken: cancelToken,
    );
    return AskResponse.fromJson(response.data!);
  }

  /// Optional backend OCR fallback matching the on-device ReadResponse model.
  Future<ReadResponse> readTextViaBackend({
    required Uint8List imageBytes,
    String filename = 'text_capture.jpg',
    String mimeSubtype = 'jpeg',
    String language = 'en',
    CancelToken? cancelToken,
  }) async {
    final formData = FormData.fromMap({
      'image': MultipartFile.fromBytes(
        imageBytes,
        filename: filename,
        contentType: DioMediaType('image', mimeSubtype),
      ),
      'language': language,
    });

    final response = await _dio.post<Map<String, dynamic>>(
      '/api/v1/ai/read',
      data: formData,
      cancelToken: cancelToken,
    );
    return ReadResponse.fromJson(response.data!);
  }
}
```

---

## 5. Centralized Error Handling & Dio Interceptor Guidance

Handle errors in one shared mapper so every feature screen and TTS announcement behaves consistently:

1. **Parse `ApiErrorResponse` when `DioException.response?.data` is a `Map`.**
2. **Branch on `error.code`**, never by substring-matching `error.message`.
3. **Log `requestId`** silently in debug logs; **never** speak `requestId` or HTTP codes aloud to the user.

```dart
class ApiClientException implements Exception {
  final String code;
  final String userMessage;
  final String? requestId;

  const ApiClientException({
    required this.code,
    required this.userMessage,
    this.requestId,
  });
}

ApiClientException mapDioException(DioException err) {
  if (err.type == DioExceptionType.connectionTimeout ||
      err.type == DioExceptionType.sendTimeout ||
      err.type == DioExceptionType.receiveTimeout) {
    return const ApiClientException(
      code: 'CLIENT_TIMEOUT',
      userMessage: 'The request took too long. Please try again.',
    );
  }

  if (err.type == DioExceptionType.connectionError) {
    return const ApiClientException(
      code: 'NETWORK_UNAVAILABLE',
      userMessage:
          'Unable to reach the server. Check your internet connection.',
    );
  }

  final data = err.response?.data;
  if (data is Map<String, dynamic> && data.containsKey('error')) {
    final apiError = ApiErrorResponse.fromJson(data);
    return ApiClientException(
      code: apiError.error.code,
      userMessage: _friendlyMessageForCode(
        apiError.error.code,
        fallback: apiError.error.message,
      ),
      requestId: apiError.requestId,
    );
  }

  return const ApiClientException(
    code: 'UNKNOWN_ERROR',
    userMessage: 'Something went wrong. Please try again.',
  );
}

String _friendlyMessageForCode(String code, {required String fallback}) {
  switch (code) {
    case 'MISSING_IMAGE':
    case 'INVALID_IMAGE_DATA':
      return 'Could not read the captured photo. Please try capturing again.';
    case 'UNSUPPORTED_IMAGE_FORMAT':
    case 'IMAGE_TOO_LARGE':
      return 'The image could not be uploaded in its current size or format.';
    case 'EMPTY_QUESTION':
      return 'Please ask a question after capturing the photo.';
    case 'INVALID_QUESTION':
      return 'Your question was too long or invalid. Please ask a shorter question.';
    case 'RATE_LIMIT_EXCEEDED':
      return 'Too many AI requests right now. Please wait a moment and try again.';
    case 'AI_PROVIDER_UNAVAILABLE':
    case 'REQUEST_TIMEOUT':
      return 'The AI assistant is temporarily unavailable. Please try again shortly.';
    default:
      return fallback;
  }
}
```

### Recommended Interceptors
- **Mock Interceptor (Dev):** Enabled via a feature flag (`enableMockMode`) until Phase 2.2/2.3 AI endpoints are live.
- **Request/Error Logging Interceptor:** Logs HTTP method, path, status code, latency, and `request_id` without logging binary image bytes or secrets.
- **Cancellation Support:** Pass a Dio `CancelToken` when the user navigates away or cancels via voice command (*"Stop"* / *"Cancel"*).

---

## 6. Independent Development with Mock Responses

While Samuel implements the Phase 2 backend endpoints, Kalkidan can wire the entire Flutter UI and Dio pipeline using a Dio `Interceptor`:

```dart
class MockAiInterceptor extends Interceptor {
  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));

    if (options.path.endsWith('/ai/describe')) {
      return handler.resolve(
        Response(
          requestOptions: options,
          statusCode: 200,
          data: {
            'status': 'success',
            'description':
                'Mock scene: A clear hallway ahead with a closed door on your right.',
            'processing_time_ms': 600,
          },
        ),
      );
    }

    if (options.path.endsWith('/ai/ask')) {
      return handler.resolve(
        Response(
          requestOptions: options,
          statusCode: 200,
          data: {
            'status': 'success',
            'answer': 'Mock answer: The sign says Software Engineering Lab.',
            'processing_time_ms': 600,
          },
        ),
      );
    }

    if (options.path.endsWith('/ai/read')) {
      return handler.resolve(
        Response(
          requestOptions: options,
          statusCode: 200,
          data: {
            'status': 'success',
            'extracted_text': 'Block 52, Room 204. Exit.',
            'has_text': true,
            'processing_time_ms': 450,
          },
        ),
      );
    }

    handler.next(options);
  }
}
```

You can also test error handling by making `MockAiInterceptor` return `handler.reject(...)` with a `Response(statusCode: 503, data: ...)` using the exact error envelope from [ERROR_HANDLING.md](file:///home/salah/IETP/ET-SmartGlass/docs/api/ERROR_HANDLING.md).

---

## 7. UI States & Read-Mode Flexibility

### Loading, Success, and Failure States
- **Loading:** Immediately announce via TalkBack/TTS (e.g., *"Analyzing image..."*) and disable duplicate capture triggers until the request finishes or is cancelled.
- **Success:** Display readable high-contrast text on screen and pass the result (`description`, `answer`, or `extractedText`) to Abdurahman's centralized TTS queue.
- **Failure:** Display a clear, accessible error banner with a **Retry** action and speak the mapped friendly message.

### Supporting Both On-Device OCR and Backend `/ai/read` Fallback
Define a single `TextReaderRepository` / `TextReaderService` interface in Flutter (`features/text_reader/`) returning `Future<ReadResponse>`:
1. **Primary (On-Device OCR):** Run local Flutter OCR on the captured image, clean/order text, and construct a `ReadResponse(status: 'success', extractedText: ..., hasText: ..., processingTimeMs: ...)`. Works offline with low latency.
2. **Optional Fallback (`/api/v1/ai/read`):** When on-device OCR detects no text (`hasText == false`) on a complex/low-contrast scene—or when the user requests a deeper scan while online—call `SmartGlassApiService.readTextViaBackend(...)`, which returns the exact same `ReadResponse` type.

This keeps the Flutter UI, SQLite history, and TTS playback decoupled from whether text recognition ran locally or via the backend.
