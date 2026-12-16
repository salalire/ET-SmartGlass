# Mobile API Contract — ET-SmartGlass Flutter ↔ FastAPI

**Owner:** Kalkidan Fekadu Alemu  
**Backend Owner:** Samuel Lire Bachoro  
**Last Updated:** Phase 3 / Phase 4

---

## Base URL

| Environment | URL |
|---|---|
| Android Emulator | `http://10.0.2.2:8000` |
| ADB Reverse (USB) | `http://127.0.0.1:8000` |
| LAN (real device) | `http://<HOST_LAN_IP>:8000` |

Configure via `--dart-define=API_BASE_URL=http://<ip>:8000` when running.

---

## Endpoints

### GET `/api/v1/health`
Check backend availability.

**Response 200:**
```json
{
  "status": "ok",
  "version": "1.0.0"
}
```

---

### POST `/api/v1/ai/describe`
AI scene description from an uploaded image.

**Request:** `multipart/form-data`

| Field | Type | Required | Notes |
|---|---|---|---|
| `image` | file | ✅ | JPEG, PNG, or WebP. Max 5 MB |
| `detail_level` | string | ❌ | `"concise"` (default) or `"detailed"` |
| `language` | string | ❌ | Language code e.g. `"en"` (default) |

**Response 200:**
```json
{
  "status": "success",
  "description": "A busy street with people walking on the pavement.",
  "processing_time_ms": 1240
}
```

**Error responses:** 400, 413, 415, 500, 503, 504

---

### POST `/api/v1/ai/ask`
Image-based question answering.

**Request:** `multipart/form-data`

| Field | Type | Required | Notes |
|---|---|---|---|
| `image` | file | ✅ | JPEG, PNG, or WebP. Max 5 MB |
| `question` | string | ✅ | Max 500 characters |
| `language` | string | ❌ | Language code e.g. `"en"` (default) |

**Response 200:**
```json
{
  "status": "success",
  "answer": "The sign is red and says STOP.",
  "processing_time_ms": 980
}
```

**Error responses:** 400, 413, 415, 500, 503, 504

---

## Error Response Format

All errors follow this structure:

```json
{
  "error": {
    "code": "IMAGE_TOO_LARGE",
    "message": "Uploaded image exceeds the 5 MB size limit.",
    "request_id": "abc123"
  }
}
```

| HTTP Status | Code | Meaning |
|---|---|---|
| 400 | `INVALID_REQUEST` | Bad image or question |
| 413 | `IMAGE_TOO_LARGE` | Image exceeds 5 MB |
| 415 | `UNSUPPORTED_MEDIA_TYPE` | Not JPEG/PNG/WebP |
| 429 | `RATE_LIMITED` | Too many requests |
| 500 | `INTERNAL_ERROR` | Server error |
| 503 | `AI_UNAVAILABLE` | Gemini API down |
| 504 | `AI_TIMEOUT` | Gemini API timed out |

---

## Rate Limits (Free Tier)

| Limit | Value |
|---|---|
| Requests per minute | 5 |
| Requests per day | 20 |
| Duplicate cooldown | 5 seconds |

---

## Flutter Implementation

- HTTP client: `lib/core/services/api_service.dart`
- Models: `lib/models/ai_responses.dart`, `lib/models/health_response.dart`
- Error handling: `lib/core/services/api_exception.dart`
- Constants: `lib/core/constants/app_constants.dart`
