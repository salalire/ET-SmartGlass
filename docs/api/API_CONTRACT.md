# ET-SmartGlass — REST API Contract

**Project:** ET-SmartGlass (AASTU — IETP Group 60)  
**Document Purpose:** Canonical REST API specification between the Flutter Android mobile application and the FastAPI backend.  
**API Version Prefix:** `/api/v1`  
**Contract Status:**
- **Implemented (Phase 1):** `GET /api/v1/health`
- **Proposed (Phase 2 — Contract Locked for Parallel Development):** `POST /api/v1/ai/describe`, `POST /api/v1/ai/ask`, `POST /api/v1/ai/read`

---

## 1. API Overview & Design Principles

The ET-SmartGlass FastAPI backend acts as a stateless REST gateway between the Flutter mobile application and external vision-capable AI services:

- **Provider Isolation:** External AI provider credentials, model selections, and upstream error formats remain strictly on the backend.
- **Stateless Image Handling:** Uploaded images are validated and processed transiently in memory without persistent server-side photo storage or database dependencies.
- **Voice-First Accessibility:** Responses return concise, plain, TTS-friendly text designed to be read aloud cleanly on the smartphone.
- **Transport:** `multipart/form-data` for image-upload endpoints; `application/json` for all structured responses and errors.
- **Slow Network Resilience:** Configurable upload caps, server-side image preprocessing, and clear timeout semantics support mobile networks in Ethiopia.

---

## 2. Base URL & Versioning

All endpoints use URL path versioning via the configurable `API_PREFIX` setting (default: `/api/v1`).

| Target Environment | Base URL | Notes |
|---|---|---|
| **Android Emulator** | `http://10.0.2.2:8000` | Maps emulator loopback to host machine port `8000`. |
| **Physical Android Device (Same LAN)** | `http://<HOST_LAN_IP>:8000` | Use host computer's local Wi-Fi IP with Uvicorn `--host 0.0.0.0`. |
| **Physical Android Device (USB / ADB Reverse)** | `http://127.0.0.1:8000` | Run `adb reverse tcp:8000 tcp:8000` while device is connected via USB. |
| **Staging / Production** | `https://<BACKEND_DOMAIN>` | Placeholder HTTPS origin; `/docs` and `/redoc` disabled in production. |

Example full URL for scene description on Android Emulator:
`http://10.0.2.2:8000/api/v1/ai/describe`

### Interactive OpenAPI Documentation (Development Only)
When `ENVIRONMENT=development` or `DEBUG=true`:
- Swagger UI: `<BASE_URL>/docs`
- ReDoc: `<BASE_URL>/redoc`
- OpenAPI 3.x Schema: `<BASE_URL>/openapi.json`

---

## 3. Team Ownership & Scope Boundaries

| Team Member | API & Integration Responsibilities |
|---|---|
| **Samuel Lire Bachoro** *(Backend & Core AI)* | Owns the FastAPI API architecture, contract implementation, `Describe` and `Ask` endpoints, Vision AI provider integration, image validation/preprocessing, backend security/error handling, and API tests. |
| **Kalkidan Fekadu Alemu** *(Flutter & Text Recognition)* | Owns Flutter architecture, accessible UI, Camera UI, **OCR / text-reading (`Read` mode)**, Dio API client, image upload, response parsing, and optional integration with `/api/v1/ai/read`. |
| **Abdurahman Mifta** *(Device Integration & Navigation)* | Owns BLE communication, ESP32 sensor integration, voice interaction (STT/TTS), GPS navigation, and ESP32-CAM Wi-Fi/HTTP retrieval support. |

*Shared responsibilities across all three members include architecture alignment, cross-module integration, end-to-end testing, hardware interface coordination (hardware teams own microcontroller firmware), and Git workflow.*

---

## 4. Image Upload & Validation Rules (Configurable Defaults)

All `POST /api/v1/ai/*` endpoints share the same image upload rules. Values below are **configurable initial defaults** managed via backend Pydantic Settings—not permanently fixed constants.

| Parameter | Initial Default | Configurable Via |
|---|---|---|
| Allowed MIME Types | `image/jpeg`, `image/png`, `image/webp` | Backend settings |
| Maximum Image Size | `5 MB` (`5,242,880` bytes) | Backend settings |
| Accepted Form Content-Type | `multipart/form-data` | HTTP request header |
| Accepted Field Name | `image` | Multipart form field |

### Validation Requirements
1. **Required File Presence:** The `image` multipart field must be present and non-empty (`> 0` bytes). Missing or zero-byte uploads fail with `MISSING_IMAGE` (`400`).
2. **Streaming Size Enforcement:** The backend **must enforce the maximum file size while reading the uploaded stream in chunks** (aborting immediately once bytes read exceed the configured limit), rather than buffering an unbounded upload into memory first. Exceeding the limit returns `IMAGE_TOO_LARGE` (`413`).
3. **Declared MIME Type Check:** The multipart `Content-Type` header for `image` must be one of `image/jpeg`, `image/png`, or `image/webp`. Unsupported types return `UNSUPPORTED_IMAGE_FORMAT` (`415`).
4. **Content & Signature Verification:** Beyond the declared MIME header, the backend inspects actual file magic bytes and verifies image integrity (decodable image data). Mismatched/spoofed formats return `UNSUPPORTED_IMAGE_FORMAT` (`415`), and truncated or corrupted image bytes return `INVALID_IMAGE_DATA` (`400`).

---

## 5. Standard Error Envelope Summary

Every `4xx` and `5xx` error—including FastAPI/Pydantic request validation failures—is normalized into one JSON envelope (full specification in [ERROR_HANDLING.md](file:///home/salah/IETP/ET-SmartGlass/docs/api/ERROR_HANDLING.md)):

```json
{
  "status": "error",
  "error": {
    "code": "UNSUPPORTED_IMAGE_FORMAT",
    "message": "The uploaded image format is not supported. Please use JPEG, PNG, or WEBP.",
    "details": null
  },
  "request_id": "req-7f3a9c12-4b10-4c9e-9a21-8b4d5e210001"
}
```

- `request_id` uniquely identifies the request for backend logs and client error reporting (also echoed in the `X-Request-ID` response header when implemented).
- Internal AI provider errors, stack traces, and API keys are **never** exposed to Flutter.

---

## 6. Endpoint Specifications

### 6.1 Health Check *(Implemented — Phase 1)*

Verifies that the FastAPI backend is running. Independent of external AI services or hardware.

- **Method & Path:** `GET /api/v1/health`
- **Authentication:** None
- **Request Body:** None

#### Success Response — `200 OK` (`application/json`)

| Field | Type | Required | Description |
|---|---|---|---|
| `status` | `string` | Yes | Service state (`"healthy"`). |
| `application` | `string` | Yes | Configured application name. |
| `version` | `string` | Yes | Configured API/application version. |

**Example Request:**
```http
GET /api/v1/health HTTP/1.1
Host: 10.0.2.2:8000
Accept: application/json
```

**Example Response (`200 OK`):**
```json
{
  "status": "healthy",
  "application": "ET-SmartGlass Backend",
  "version": "1.0.0"
}
```

---

### 6.2 AI Scene Description *(Proposed — Phase 2)*

Accepts a captured environmental image and returns a concise, accessibility-oriented description of the surrounding scene suitable for Text-to-Speech playback.

- **Method & Path:** `POST /api/v1/ai/describe`
- **Request Content-Type:** `multipart/form-data`
- **Response Content-Type:** `application/json`

#### Request Fields (`multipart/form-data`)

| Field | Type | Required | Default | Constraints / Description |
|---|---|---|---|---|
| `image` | `file` (binary) | **Yes** | — | Captured image (`image/jpeg`, `image/png`, `image/webp`; default max 5 MB). |
| `detail_level` | `string` | No | `"concise"` | Allowed values: `"concise"` (default, TTS-optimized) or `"detailed"`. |
| `language` | `string` | No | `"en"` | Preferred response language code (e.g., `"en"`). Support for additional languages depends on future configuration. |

#### Success Response — `200 OK` (`DescribeResponse`)

| Field | Type | Required | Description |
|---|---|---|---|
| `status` | `string` | Yes | Always `"success"` on HTTP 200. |
| `description` | `string` | Yes | Plain, TTS-ready description of the scene (no markdown formatting). |
| `processing_time_ms` | `integer` | Yes | Server-side processing duration in milliseconds (`>= 0`). |

**Example Request:**
```http
POST /api/v1/ai/describe HTTP/1.1
Host: 10.0.2.2:8000
Content-Type: multipart/form-data; boundary=----ETSmartGlassBoundary

------ETSmartGlassBoundary
Content-Disposition: form-data; name="image"; filename="capture.jpg"
Content-Type: image/jpeg

<binary JPEG bytes>
------ETSmartGlassBoundary
Content-Disposition: form-data; name="detail_level"

concise
------ETSmartGlassBoundary
Content-Disposition: form-data; name="language"

en
------ETSmartGlassBoundary--
```

**Example Response (`200 OK`):**
```json
{
  "status": "success",
  "description": "There is a wooden table directly in front of you with a laptop and a glass of water on the right side. A doorway is visible ahead to the left.",
  "processing_time_ms": 1420
}
```

#### Possible HTTP Status Codes
- `200 OK` — Scene description generated.
- `400 Bad Request` — `MISSING_IMAGE`, `INVALID_IMAGE_DATA`, or `INVALID_REQUEST` (e.g., invalid `detail_level`).
- `413 Content Too Large` — `IMAGE_TOO_LARGE`.
- `415 Unsupported Media Type` — `UNSUPPORTED_IMAGE_FORMAT`.
- `429 Too Many Requests` — `RATE_LIMIT_EXCEEDED` (includes `Retry-After` header).
- `500 Internal Server Error` — `INTERNAL_SERVER_ERROR`.
- `503 Service Unavailable` — `AI_PROVIDER_UNAVAILABLE`.
- `504 Gateway Timeout` — `REQUEST_TIMEOUT`.

---

### 6.3 Image-Based Question Answering *(Proposed — Phase 2)*

Accepts a captured image and a user's question (typically captured via Speech-to-Text) and returns a direct, image-grounded answer.

- **Method & Path:** `POST /api/v1/ai/ask`
- **Request Content-Type:** `multipart/form-data`
- **Response Content-Type:** `application/json`

#### Request Fields (`multipart/form-data`)

| Field | Type | Required | Default | Constraints / Description |
|---|---|---|---|---|
| `image` | `file` (binary) | **Yes** | — | Captured image (`image/jpeg`, `image/png`, `image/webp`; default max 5 MB). |
| `question` | `string` | **Yes** | — | User's question. Leading/trailing whitespace is trimmed; must be non-empty (`>= 1` char after trim) and `<= 500` characters (configurable initial default). |
| `language` | `string` | No | `"en"` | Preferred response language code (default `"en"`). |

#### Success Response — `200 OK` (`AskResponse`)

| Field | Type | Required | Description |
|---|---|---|---|
| `status` | `string` | Yes | Always `"success"` on HTTP 200. |
| `answer` | `string` | Yes | Direct, concise, TTS-friendly answer grounded in the uploaded image. |
| `processing_time_ms` | `integer` | Yes | Server-side processing duration in milliseconds (`>= 0`). |

**Example Request:**
```http
POST /api/v1/ai/ask HTTP/1.1
Host: 10.0.2.2:8000
Content-Type: multipart/form-data; boundary=----ETSmartGlassBoundary

------ETSmartGlassBoundary
Content-Disposition: form-data; name="image"; filename="medicine.jpg"
Content-Type: image/jpeg

<binary JPEG bytes>
------ETSmartGlassBoundary
Content-Disposition: form-data; name="question"

What is the dosage written on this bottle?
------ETSmartGlassBoundary
Content-Disposition: form-data; name="language"

en
------ETSmartGlassBoundary--
```

**Example Response (`200 OK`):**
```json
{
  "status": "success",
  "answer": "The label says take one tablet twice daily after meals.",
  "processing_time_ms": 1680
}
```

#### Possible HTTP Status Codes
- `200 OK` — Question answered.
- `400 Bad Request` — `MISSING_IMAGE`, `EMPTY_QUESTION`, `INVALID_QUESTION`, `INVALID_IMAGE_DATA`, or `INVALID_REQUEST`.
- `413 Content Too Large` — `IMAGE_TOO_LARGE`.
- `415 Unsupported Media Type` — `UNSUPPORTED_IMAGE_FORMAT`.
- `429 Too Many Requests` — `RATE_LIMIT_EXCEEDED` (includes `Retry-After` header).
- `500 Internal Server Error` — `INTERNAL_SERVER_ERROR`.
- `503 Service Unavailable` — `AI_PROVIDER_UNAVAILABLE`.
- `504 Gateway Timeout` — `REQUEST_TIMEOUT`.

---

### 6.4 Text Recognition / OCR Fallback *(Proposed — Phase 2, Optional Backend Fallback)*

Accepts an image and returns extracted readable text.

> **Ownership & Architecture Boundary (`Read` Mode):**  
> - **Kalkidan Fekadu Alemu** owns the OCR / text-reading (`Read`) functionality in the Flutter application (`mobile/lib/features/text_reader/`).  
> - OCR may execute **directly on the Flutter device** (e.g., for fast or offline reading).  
> - `POST /api/v1/ai/read` is an **optional backend fallback**—for example, when on-device OCR cannot read complex scenes, handwritten/stylized signage, or when the Flutter app delegates OCR to the backend.  
> - **Both approaches should produce compatible `ReadResponse` data** (`status`, `extracted_text`, `has_text`, `processing_time_ms`) so Flutter UI and TTS output work identically regardless of whether text came from on-device OCR or the backend.  
> - This contract intentionally does **not** lock the team into a specific OCR engine or AI provider.

- **Method & Path:** `POST /api/v1/ai/read`
- **Request Content-Type:** `multipart/form-data`
- **Response Content-Type:** `application/json`

#### Request Fields (`multipart/form-data`)

| Field | Type | Required | Default | Constraints / Description |
|---|---|---|---|---|
| `image` | `file` (binary) | **Yes** | — | Captured image (`image/jpeg`, `image/png`, `image/webp`; default max 5 MB). |
| `language` | `string` | No | `"en"` | Optional language hint for OCR/text extraction (default `"en"`). |

#### Success Response — `200 OK` (`ReadResponse`)

| Field | Type | Required | Description |
|---|---|---|---|
| `status` | `string` | Yes | Always `"success"` on HTTP 200. |
| `extracted_text` | `string` | Yes | Ordered readable text extracted from the image; empty string `""` when no text is detected. |
| `has_text` | `boolean` | Yes | `true` if readable text was found; `false` if the image contained no readable text. |
| `processing_time_ms` | `integer` | Yes | Processing duration in milliseconds (`>= 0`). |

**Example Request:**
```http
POST /api/v1/ai/read HTTP/1.1
Host: 10.0.2.2:8000
Content-Type: multipart/form-data; boundary=----ETSmartGlassBoundary

------ETSmartGlassBoundary
Content-Disposition: form-data; name="image"; filename="sign.jpg"
Content-Type: image/jpeg

<binary JPEG bytes>
------ETSmartGlassBoundary
Content-Disposition: form-data; name="language"

en
------ETSmartGlassBoundary--
```

**Example Response (`200 OK` — Text Found):**
```json
{
  "status": "success",
  "extracted_text": "Addis Ababa Science and Technology University. Block 52, Software Engineering Lab.",
  "has_text": true,
  "processing_time_ms": 1150
}
```

**Example Response (`200 OK` — No Text Detected):**
```json
{
  "status": "success",
  "extracted_text": "",
  "has_text": false,
  "processing_time_ms": 840
}
```

*Note:* Absence of visible text in a valid image is a normal `200 OK` outcome (`has_text: false`, `extracted_text: ""`), **not** an HTTP error, so Flutter can speak a friendly prompt such as *"No readable text was found."*

#### Possible HTTP Status Codes
- `200 OK` — OCR check completed (with or without detected text).
- `400 Bad Request` — `MISSING_IMAGE`, `INVALID_IMAGE_DATA`, or `INVALID_REQUEST`.
- `413 Content Too Large` — `IMAGE_TOO_LARGE`.
- `415 Unsupported Media Type` — `UNSUPPORTED_IMAGE_FORMAT`.
- `429 Too Many Requests` — `RATE_LIMIT_EXCEEDED` (includes `Retry-After` header).
- `500 Internal Server Error` — `INTERNAL_SERVER_ERROR`.
- `503 Service Unavailable` — `AI_PROVIDER_UNAVAILABLE`.
- `504 Gateway Timeout` — `REQUEST_TIMEOUT`.

---

## 7. OpenAPI & Pydantic Schema Compatibility Notes

When Phase 2 endpoints are implemented in FastAPI:
- Multipart uploads map cleanly to `image: UploadFile = File(...)` and form parameters (`question: str = Form(...)`, `detail_level: DescribeDetailLevel = Form(DescribeDetailLevel.CONCISE)`, `language: str = Form("en")`).
- Success responses map directly to Pydantic models (`DescribeResponse`, `AskResponse`, `ReadResponse`) in `backend/app/schemas/`.
- Error responses map to a shared `ErrorResponse` Pydantic model registered in route `responses={400: ..., 413: ..., 415: ..., 500: ..., 503: ..., 504: ...}` metadata so `/docs` and `/openapi.json` document both success and failure schemas accurately.
