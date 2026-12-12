# ET-SmartGlass — API Error Handling Specification

**Project:** ET-SmartGlass (AASTU — IETP Group 60)  
**Document Purpose:** Standardized backend error envelope, error code catalog, HTTP status mappings, and Flutter client error-handling rules.  
**Related Contract:** [API_CONTRACT.md](file:///home/salah/IETP/ET-SmartGlass/docs/api/API_CONTRACT.md)

---

## 1. Standard Error Response Structure

Every error returned by the ET-SmartGlass FastAPI backend—including FastAPI/Pydantic request validation errors—**must** conform to this exact JSON structure:

```json
{
  "status": "error",
  "error": {
    "code": "UNSUPPORTED_IMAGE_FORMAT",
    "message": "The uploaded image format is not supported. Please use JPEG, PNG, or WEBP.",
    "details": null
  },
  "request_id": "unique-request-id"
}
```

### Field Definitions

| Field | Type | Required | Description |
|---|---|---|---|
| `status` | `string` | Yes | Always `"error"` for failed requests. |
| `error.code` | `string` | Yes | Stable, machine-readable uppercase identifier (e.g., `"IMAGE_TOO_LARGE"`). Flutter logic branches on this field. |
| `error.message` | `string` | Yes | Clear, non-technical summary suitable for logging or user-friendly display/TTS fallback. |
| `error.details` | `object \| array \| null` | Yes | Optional structured context for debugging validation issues (e.g., `{"field": "question", "max_length": 500}`), or `null`. Never contains stack traces or provider internals. |
| `request_id` | `string` | Yes | Unique correlation ID generated per request for tracing client errors against backend logs. |

---

## 2. Error Handling Principles

1. **Normalization of FastAPI Validation Errors:** By default, FastAPI emits `422 Unprocessable Entity` with `{"detail": [...]}` on missing/invalid form fields. When Phase 2 endpoints are implemented, custom FastAPI exception handlers (`RequestValidationError`, `HTTPException`, and unhandled `Exception`) will normalize all errors into the standard envelope above with HTTP `400` (or the mapped status code).
2. **Request Tracing (`request_id`):** Each incoming HTTP request receives a unique `request_id` (also returned in the `X-Request-ID` response header when middleware is enabled). The backend **must** include `request_id` in all error and warning logs so Samuel and Kalkidan can correlate mobile failures with server logs during testing.
3. **Strict Information Hiding:** Upstream AI provider error payloads, provider names/URLs, API keys, environment settings, file system paths, and Python stack traces **must never** appear in `error.message` or `error.details`.
4. **Code-Based Client Handling:** Flutter **must** inspect `error.code` (not `error.message`) to decide retry behavior, user prompts, and spoken TTS feedback. Error message wording may be refined over time without breaking clients.

---

## 3. Error Code & HTTP Status Catalog

| Error Code | HTTP Status | Trigger Condition |
|---|---:|---|
| `INVALID_REQUEST` | `400` | Malformed multipart request, invalid optional parameter (e.g., unsupported `detail_level`), or general request validation error. |
| `MISSING_IMAGE` | `400` | The required `image` form field is missing or an empty (`0`-byte) file was uploaded. |
| `EMPTY_QUESTION` | `400` | On `/api/v1/ai/ask`, the `question` field is missing, empty, or contains only whitespace. |
| `INVALID_QUESTION` | `400` | On `/api/v1/ai/ask`, the trimmed `question` exceeds the configured max length (default `500` chars) or violates input rules. |
| `INVALID_IMAGE_DATA` | `400` | The uploaded file declares a valid MIME type and size, but its bytes are truncated, corrupted, or cannot be decoded as a valid image. |
| `UNSUPPORTED_IMAGE_FORMAT` | `415` | Declared MIME type or actual image file signature is not one of the configured formats (`image/jpeg`, `image/png`, `image/webp`). |
| `IMAGE_TOO_LARGE` | `413` | Uploaded image exceeds the configured size limit (default `5 MB` / `5,242,880` bytes), rejected before/during streaming the upload. |
| `RATE_LIMIT_EXCEEDED` | `429` | Per-minute (`5` RPM), daily (`20` RPD), or short duplicate-request guard triggered (`Retry-After` header included). |
| `AI_PROVIDER_UNAVAILABLE` | `503` | The upstream vision-capable AI service is unreachable, unconfigured, rate-limited, or concurrency-saturated. |
| `REQUEST_TIMEOUT` | `504` | Processing or waiting for the upstream Vision AI service exceeded the configured backend timeout. |
| `INTERNAL_SERVER_ERROR` | `500` | Unexpected unhandled server failure; safe generic message returned while full traceback is logged server-side with `request_id`. |

---

## 4. Example Error Responses

### 4.1 Missing Image (`400 Bad Request`)
```json
{
  "status": "error",
  "error": {
    "code": "MISSING_IMAGE",
    "message": "An image file is required for this request.",
    "details": {
      "field": "image"
    }
  },
  "request_id": "req-1029a8f1-0c2b-4d4a-8c32-1190ab450002"
}
```

### 4.2 Empty Question (`400 Bad Request`)
```json
{
  "status": "error",
  "error": {
    "code": "EMPTY_QUESTION",
    "message": "Please provide a question about the image.",
    "details": {
      "field": "question"
    }
  },
  "request_id": "req-2045b9c3-8812-4f10-a011-2233cd670003"
}
```

### 4.3 Invalid Question (`400 Bad Request`)
```json
{
  "status": "error",
  "error": {
    "code": "INVALID_QUESTION",
    "message": "The question exceeds the maximum allowed length of 500 characters.",
    "details": {
      "field": "question",
      "max_length": 500,
      "actual_length": 612
    }
  },
  "request_id": "req-3099c4d1-9120-4001-b9a2-3344ef890004"
}
```

### 4.4 Invalid Request Parameter (`400 Bad Request`)
```json
{
  "status": "error",
  "error": {
    "code": "INVALID_REQUEST",
    "message": "Invalid request parameters provided.",
    "details": {
      "field": "detail_level",
      "allowed_values": ["concise", "detailed"]
    }
  },
  "request_id": "req-4100d5e2-7721-4e22-9c31-4455aa110005"
}
```

### 4.5 Invalid / Corrupted Image Data (`400 Bad Request`)
```json
{
  "status": "error",
  "error": {
    "code": "INVALID_IMAGE_DATA",
    "message": "The uploaded image appears corrupted and could not be processed. Please capture a new photo.",
    "details": null
  },
  "request_id": "req-5122e6f3-1234-4a55-8b44-5566bb220006"
}
```

### 4.6 Image Too Large (`413 Content Too Large`)
```json
{
  "status": "error",
  "error": {
    "code": "IMAGE_TOO_LARGE",
    "message": "The uploaded image exceeds the maximum allowed size of 5 MB.",
    "details": {
      "max_size_bytes": 5242880
    }
  },
  "request_id": "req-6188f7a4-2345-4b66-9c55-6677cc330007"
}
```

### 4.7 Unsupported Image Format (`415 Unsupported Media Type`)
```json
{
  "status": "error",
  "error": {
    "code": "UNSUPPORTED_IMAGE_FORMAT",
    "message": "The uploaded image format is not supported. Please use JPEG, PNG, or WEBP.",
    "details": {
      "allowed_mime_types": ["image/jpeg", "image/png", "image/webp"]
    }
  },
  "request_id": "req-7200a8b5-3456-4c77-8d66-7788dd440008"
}
```

### 4.8 AI Provider Unavailable (`503 Service Unavailable`)
```json
{
  "status": "error",
  "error": {
    "code": "AI_PROVIDER_UNAVAILABLE",
    "message": "The AI service is temporarily unavailable. Please try again shortly.",
    "details": null
  },
  "request_id": "req-8244b9c6-4567-4d88-9e77-8899ee550009"
}
```

### 4.9 Request Timeout (`504 Gateway Timeout`)
```json
{
  "status": "error",
  "error": {
    "code": "REQUEST_TIMEOUT",
    "message": "The request timed out while processing your image. Please try again.",
    "details": null
  },
  "request_id": "req-9288c0d7-5678-4e99-af88-9900ff660010"
}
```

### 4.10 Internal Server Error (`500 Internal Server Error`)
```json
{
  "status": "error",
  "error": {
    "code": "INTERNAL_SERVER_ERROR",
    "message": "An unexpected server error occurred. Please try again later.",
    "details": null
  },
  "request_id": "req-a311d1e8-6789-4f00-ba99-0011aa770011"
}
```

### 4.11 Rate Limit Exceeded (`429 Too Many Requests`)
Returned with a `Retry-After` HTTP header (in seconds):
```json
{
  "status": "error",
  "error": {
    "code": "RATE_LIMIT_EXCEEDED",
    "message": "Too many AI requests. Please wait a moment and try again.",
    "details": {
      "limit_type": "per_minute",
      "retry_after_seconds": 42
    }
  },
  "request_id": "req-b422e2f9-7890-4a11-bb00-1122bb880012"
}
```

---

## 5. Flutter Client Error-Handling Expectations

Because ET-SmartGlass targets users with visual impairments, **every API error must translate into clear, calm, actionable audio (TTS) and accessible UI feedback**:

| Scenario / `error.code` | Recommended Client Action & Spoken Feedback Guidance |
|---|---|
| `MISSING_IMAGE` / `INVALID_IMAGE_DATA` | Re-prompt image capture (*"Could not read the photo. Please try capturing again."*). |
| `UNSUPPORTED_IMAGE_FORMAT` / `IMAGE_TOO_LARGE` | Log diagnostic info; compress/re-encode image locally before retrying or notify user to recapture. |
| `EMPTY_QUESTION` / `INVALID_QUESTION` | Prompt user to re-speak or shorten their question before sending. |
| `INVALID_REQUEST` | Surface safe fallback message and log `request_id` for developer debugging. |
| `RATE_LIMIT_EXCEEDED` | Respect `Retry-After` / `details.retry_after_seconds` and inform user (*"Too many requests right now. Please wait a moment and try again."*). |
| `AI_PROVIDER_UNAVAILABLE` / `REQUEST_TIMEOUT` | Inform user gracefully (*"The AI service is taking too long or is unavailable right now. Please try again."*). Do **not** auto-retry indefinitely. |
| `INTERNAL_SERVER_ERROR` | Inform user safely and log `request_id` locally for bug reports. |
| **Client-side Dio Network / Timeout Errors** | Map `DioExceptionType.connectionTimeout`, `receiveTimeout`, and `connectionError` (no internet / server unreachable) to local offline notices—e.g., *"No internet connection. Obstacle alerts are still active on your glasses."* |

> **Important Accessibility Rule:** Never read raw HTTP status codes (`"Error 415"`), JSON keys, or `request_id` UUIDs aloud via TTS to the user. Keep spoken messages natural and concise while logging `request_id` silently for debugging.
