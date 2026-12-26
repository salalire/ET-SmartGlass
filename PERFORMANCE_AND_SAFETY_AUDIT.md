# ET-SmartGlass — Performance and Safety Audit

**Repository audited:** `/home/salah/IETP/ET-SmartGlass-latest-main` (HEAD `649265d` + local backend audit improvements)  
**Original working repository:** `/home/salah/IETP/ET-SmartGlass` (untouched on `feat/flutter-backend-integration`)  
**Date:** 2026-12-22

---

## 1. Executive Summary

An end-to-end performance, safety, and follow-up engineering review was conducted across the Flutter mobile client (`mobile/`) and the FastAPI + Gemini Vision backend (`backend/`).

### Key Findings & Follow-Up Corrections

- **Primary latency bottleneck:** External Gemini Vision generation dominates end-to-end response time (~4.7 s for Describe and ~7.2 s for Ask in prior live Postman measurements against Render, compared with 6–84 ms of local FastAPI upload, validation, and JSON serialization overhead).
- **OpenAPI compatibility & parameter normalization (Fixed):**
  - Replaced raw `str` form binding on `POST /api/v1/ai/describe` with `NormalizedDetailLevel = Annotated[DetailLevel, BeforeValidator(_normalize_detail_level), Form(...)]`, preserving `"$ref": "#/components/schemas/DetailLevel"` (`enum: ["concise", "detailed"]`) in `/openapi.json` while trimming whitespace/casing (`" concise "`, `" DETAILED\t"`) and keeping the exact `400 INVALID_REQUEST` envelope.
- **Strict JSON serialization (Fixed):**
  - Added `allow_nan=False` to `GeminiVisionAIProvider._encode_payload_bytes` alongside compact `separators=(",", ":")` and `ensure_ascii=False`, matching `httpx` JSON NaN/Infinity rejection while preserving exact structural parity with `_build_request_payload`.
- **Empirical thread-offload thresholds (`1 MB = 1024 * 1024` bytes):**
  - Benchmarking `64 KB` through `4.5 MB` proved JPEG structural validation runs in **0.008–0.039 ms** across all sizes (`<= 4.5 MB`), so offloading JPEG/WebP only adds ~0.12–0.15 ms overhead. Only PNG CRC32 chunk scanning (`ImageValidator`, `>= 1 MB`), SHA-256 fingerprinting (`VisionAIService`, `>= 1 MB`, GIL-free), and Gemini compact JSON/Base64 encoding (`GeminiVisionAIProvider`, `>= 1 MB`, break-even crossover `11.45 ms` thread vs `12.14 ms` sync) are offloaded via `asyncio.to_thread`.
- **Concurrent upload buffering & `/health` responsiveness:**
  - Streaming `Content-Length`-declared uploads directly through `RequestBodySizeLimitMiddleware`'s `guarded_receive` (instead of retaining a ~5 MB `deque` copy) and clearing `ImageValidator` chunk lists immediately reduced `/api/v1/health` latency during **two simultaneous 4.5 MB uploads** from **9.75 ms mean / 102.97 ms max** down to **3.64 ms mean (-62.7%) / 19.47 ms max (-81.1%)**.
  - Spoofed `Content-Length` streams exceeding limits still abort mid-stream with HTTP `413 IMAGE_TOO_LARGE` (suppressing Starlette `MultiPartParser`'s caught `400` via `tracked_send`).
- **Safety preemption architecture (Software verified, hardware unverified):**
  - `DeviceRuntime` wires `GlassesBleController` → `ObstacleAlertController.withSharedVoice` → `SafetyVoiceFeedbackAdapter` → `VoiceFeedbackService` using strict `VoicePriority.safety > navigation > scene` (`0.311 ms` stop dispatch / `0.448 ms` safety speak dispatch on injected engine).
  - **Crucial boundary:** Offline obstacle detection works without internet in software, **but physical ESP32 BLE GATT telemetry, ESP32-CAM snapshots, and physical Android `TextToSpeech` hardware latency cannot be verified without hardware.**

---

## 2. Current Architecture and Request Flow

### A. AI Vision Request Flow (Mobile → Backend → Gemini)

```text
Flutter UI (DescribeScreen / AskScreen)
  ├── Phone Camera/Gallery (ImageUtils.pickFromCamera / pickFromGallery: maxWidth=1280, imageQuality=85)
  ├── OR Glasses Snapshot (GlassesSnapshotClient: HTTP/HTTPS local IPv4, 8s timeout, NO client resize)
  ├── ImageUtils.validateImageFile (async check + sync 16-byte header read + <= 5 MB check)
  ├── Cooldown guard (5s client-side cooldown; Ask checks question trim & <= 500 chars)
  └── Dio HTTP Client (connectTimeout=10s, sendTimeout=20s, receiveTimeout=95s, MultipartFile.fromFile)
          │
          ▼  POST /api/v1/ai/describe  or  POST /api/v1/ai/ask
FastAPI Backend (app/main.py)
  ├── RequestContextMiddleware (BaseHTTPMiddleware: X-Request-ID + total request timing)
  ├── RequestBodySizeLimitMiddleware (Streaming byte cap on Content-Length without deque copy;
  │     pre-multipart deque cap on chunked requests; suppresses 400 on mid-stream 413 abort)
  ├── Route validation (NormalizedDetailLevel BeforeValidator / _validate_language / _validate_question)
  ├── ImageValidator.validate (64 KB chunk read, immediate chunks.clear(), PNG-only offload >= 1 MB)
  ├── VisionAIService._run_guarded
  │     ├── _compute_fingerprint (SHA-256 offloaded via asyncio.to_thread >= 1 MB)
  │     ├── InMemoryAIRateLimiter (5/min, 20/day, 5s duplicate window, semaphore=2, wait=2s)
  │     └── asyncio.wait_for(..., timeout=90.0s)
  └── GeminiVisionAIProvider._generate_content
        ├── Compact UTF-8 JSON + Base64 encoding (allow_nan=False; offloaded >= 1 MB)
        └── Shared httpx.AsyncClient POST (connect/pool=10s, read/write=90s, x-goog-api-key header)
```

### B. Safety & Voice Preemption Flow (Hardware Port → Audio Output)

```text
GlassesBleController (GlassesBleProfile UTF-8 JSON parser, max 4096B packet, up to 4 retries @ 2s*retry)
  │  ObstacleTelemetryPort (connectionStatusStream, obstacleReadingStream)
  ▼
ObstacleAlertController.withSharedVoice (staleAfter=3s, alertRepeatCooldown=4s, no network dependency)
  │  SafetyVoiceFeedbackAdapter (VoicePriority.safety, sourceKey='obstacle_safety_alerts')
  ▼
VoiceFeedbackService (non-overlapping single-utterance queue, maxQueueLength=10, generation counter)
  ├── Preemption: safety.outranks(active.priority) -> stop(), flush pending lower-priority, speak urgent
  ▼
AndroidSpeechEngine (MethodChannel 'et_smartglass/android_speech' -> native Android TextToSpeech)
```

---

## 3. Measured Performance Results

All local metrics below were measured directly in `/home/salah/IETP/ET-SmartGlass-latest-main`. External hardware and physical phone audio timings are separated explicitly.

### A. Sync vs. `asyncio.to_thread` Threshold Benchmarks (`64 KB – 4.5 MB`, 7 runs/case)

| Payload Size | JPEG Validate (`sync` / `to_thread`) | PNG CRC32 (`sync` / `to_thread` + max lag) | Compact JSON + B64 (`sync` / `to_thread` + max lag) | SHA-256 Fingerprint (`sync` / `to_thread` + max lag) |
|---|---:|---:|---:|---:|
| **64 KB** | 0.008 ms / 0.138 ms | 0.030 ms / 0.133 ms (lag 0.98 ms) | 0.615 ms / 0.844 ms (lag 0.63 ms) | 0.161 ms / 0.315 ms (lag 1.15 ms) |
| **128 KB** | 0.006 ms / 0.159 ms | 0.058 ms / 0.150 ms (lag 0.03 ms) | 1.309 ms / 1.789 ms (lag 1.23 ms) | 0.378 ms / 0.559 ms (lag 0.64 ms) |
| **256 KB** | 0.013 ms / 0.132 ms | 0.194 ms / 0.389 ms (lag 0.50 ms) | 2.697 ms / 2.946 ms (lag 2.37 ms) | 0.622 ms / 0.852 ms (lag 1.02 ms) |
| **512 KB** | 0.009 ms / 0.179 ms | 0.187 ms / 0.360 ms (lag 0.54 ms) | 5.494 ms / 6.823 ms (lag 6.80 ms) | 1.483 ms / 1.534 ms (lag 0.76 ms) |
| **1 MB** | 0.013 ms / 0.122 ms | 0.412 ms / 0.942 ms (lag 0.39 ms) | **12.136 ms / 11.447 ms** (lag 10.78 ms) | **5.759 ms / 3.197 ms** (lag 0.98 ms) |
| **4.5 MB** | 0.039 ms / 0.195 ms | 1.944 ms / 2.176 ms (lag 1.06 ms) | 49.135 ms / 51.155 ms (lag 51.07 ms*) | **11.645 ms / 11.846 ms** (lag 0.89 ms) |

*\*Note: Under CPython's standard GIL, `binascii`/`json.dumps` retains the GIL during serialization of 4.5 MB strings, whereas `zlib.crc32` (PNG) and `hashlib.sha256` release the GIL cleanly (holding loop lag at ~0.89–1.06 ms). Selection of the `1 MB` (`1024 * 1024`) threshold eliminates unnecessary thread handoffs on 64–512 KB phone photos while offloading expensive multi-MB work.*

### B. Backend ASGITransport Latency Comparison (5 runs/case, Mocked Gemini)

| Payload Case | Metric | Original Baseline (`649265d`) | Initial 64 KB Offload | Final (`1 MB` Threshold + Streaming Guard) |
|---|---|---:|---:|---:|
| **100 KB JPEG** | Client mean / p95 | 6.12 ms / 7.03 ms | 6.25 ms / 7.35 ms | **6.02 ms / 6.57 ms** |
| **100 KB JPEG** | Max event-loop lag | 1.33 ms | 1.51 ms | 1.82 ms |
| **1 MB JPEG** | Client mean / p95 | 16.91 ms / 17.50 ms | 18.91 ms / 20.25 ms | **17.21 ms / 18.03 ms** |
| **1 MB JPEG** | Max event-loop lag | 13.33 ms | 8.98 ms | 13.42 ms |
| **4.5 MB JPEG** | Client mean / p95 | 84.37 ms / 99.31 ms | 84.40 ms / 89.07 ms | 84.30 ms / 93.98 ms |
| **4.5 MB JPEG** | Max event-loop lag | **71.90 ms** | 44.42 ms | **36.31 ms** (**-49.5%** vs baseline) |
| **4.5 MB PNG** | Client mean / p95 | 80.37 ms / 86.10 ms | 82.21 ms / 83.57 ms | 82.76 ms / 83.85 ms |
| **4.5 MB PNG** | Max event-loop lag | **66.71 ms** | 34.39 ms | **45.27 ms** (**-32.1%** vs baseline) |

### C. Concurrent Upload Resource Consumption & `/health` Stress Check

- **Health responsiveness during 2 simultaneous 4.5 MB uploads (`mock_gemini=50 ms`, 15 `/api/v1/health` polls):**
  - Before final optimization (`deque` middleware buffering + sync SHA-256): **mean 9.75 ms, max 102.97 ms**.
  - After final optimization (streaming `guarded_receive` + `1 MB` SHA-256 offload + `chunks.clear()`): **mean 3.64 ms (-62.7%), max 19.47 ms (-81.1%)**.
- **Traced Peak Memory (`tracemalloc` across 2 concurrent 4.28 MB JPEG uploads):**
  - Measured `traced_peak_mb = 28.74 MB` total (~`14.4 MB` peak per concurrent upload for `ValidatedImage` + Base64 `str` + compact UTF-8 JSON `bytes`), eliminating the prior `~5 MB` duplicate middleware `deque` copy on `Content-Length` requests.
- **Concurrency Saturation (`ai_max_concurrent_requests=2`, `ai_concurrency_wait_seconds=0.3 s`, 600 ms upstream mock):**
  - Requests 1 & 2 succeed (`200 OK` in `622.13 ms` / `620.92 ms`); Request 3 fails cleanly (`503 AI_PROVIDER_UNAVAILABLE` in `319.57 ms`).

### D. Flutter Measured Benchmarks & Prior Live Observations

| Operation / Scenario | Measurement | Observed Result |
|---|---|---|
| `ImageUtils.validateImageFile` — **100 KB / 1 MB / 4.5 MB JPEG** (10 runs) | Mean latency | **0.515 ms / 0.070 ms / 0.074 ms** |
| `ObstacleAlertController` → `VoiceFeedbackService` → `SpeechEngine` (Idle `danger`) | Event-to-`speak()` dispatch | **4.072 ms** (`4,072 us`) |
| `ObstacleAlertController` preemption over active `VoicePriority.scene` speech | Stop dispatch / Safety speak | **0.311 ms / 0.448 ms** |
| Live Render Postman baseline (`https://et-smartglass-api.onrender.com`) | Describe / Ask round-trip | **~4.7 s / ~7.2 s** |

- **Cannot be measured without physical hardware in this session:** Physical Android Camera / ESP32-CAM snapshot capture latency, physical ESP32 BLE GATT radio transport latency, and physical Android `TextToSpeech` audio-focus interruption timing.

---

## 4. Memory, Concurrency & Safety Findings

1. **Middleware & Pre-Limiter Buffering Trade-Off:**
   - For standard `Content-Length` requests (e.g., Flutter `Dio`), `RequestBodySizeLimitMiddleware` no longer retains an extra ~5 MB `deque` copy in RAM while still guaranteeing HTTP `413` on spoofed excess chunks.
   - However, **unauthenticated or burst concurrent requests still enter `RequestBodySizeLimitMiddleware`, `python-multipart` (`SpooledTemporaryFile`), and `ImageValidator.validate()` before hitting `InMemoryAIRateLimiter`**, so an extreme burst (e.g., 20 simultaneous invalid 4.9 MB uploads) will still allocate multipart/validation buffers before `429`/`503` rejection unless bounded at a reverse proxy/API gateway in production.
2. **GIL Limitation on Large Base64/JSON Payloads:**
   - Offloading Base64 + `json.dumps` (`>= 1 MB`) keeps C-free work and event-loop scheduling cleaner under concurrency, but standard CPython's GIL prevents `base64`/`json` from scaling linearly across multiple CPU threads during simultaneous 4.5 MB encodes (`36–45 ms` max loop lag remains at 4.5 MB). Resizing camera/ESP32 snapshots on the client (`<= 1280px` JPEG, ~100–350 KB) remains the most effective optimization.
3. **Safety & Mobile Integration Gaps (Unchanged From Initial Audit):**
   - `GlassesSnapshotClient` does not downscale ESP32-CAM snapshots before upload.
   - `AndroidSpeechEngine.speak()` still performs two uncached SQLite preference queries before calling Android `TextToSpeech`, adding I/O before urgent `VoicePriority.safety` warnings.
   - Physical ESP32 BLE cadence vs. `ObstacleAlertController.staleAfter = 3s` remains unverified without hardware.

---

## 5. Changes Implemented and Files Modified

All changes remain strictly confined to Samuel's backend & core AI boundary inside `/home/salah/IETP/ET-SmartGlass-latest-main`. Zero Flutter, BLE, voice, navigation, or original workspace files were altered.

| File | Summary of Change |
|---|---|
| `backend/app/api/routes/ai.py` | Restored `DetailLevel` in `/openapi.json` via `NormalizedDetailLevel = Annotated[DetailLevel, BeforeValidator(_normalize_detail_level), Form(...)]` while normalizing whitespace/case and keeping exact `400 INVALID_REQUEST` responses. |
| `backend/app/core/middleware.py` | Streamed `Content-Length` requests directly via `guarded_receive` + `tracked_send` (eliminating ~5 MB `deque` copy in memory while still returning `413 IMAGE_TOO_LARGE` on spoofed streams exceeding the limit). |
| `backend/app/services/image_validation.py` | Cleared `chunks` immediately after join (`chunks[0]` shortcut for single-chunk reads) and restricted `asyncio.to_thread` structural offloading strictly to `image/png` uploads `>= 1 MB` (`1024 * 1024`). |
| `backend/app/services/ai_service.py` | Added `_compute_fingerprint` offloading GIL-free SHA-256 hashing for uploads `>= 1 MB` and added safe INFO completion timing logs (`image_bytes`, `processing_time_ms`). |
| `backend/app/services/providers/gemini_provider.py` | Added `_encode_payload_bytes(..., allow_nan=False)` with compact UTF-8 JSON offloaded at `>= 1 MB`, `content=payload_bytes` POST, and safe `encode_ms`/`upstream_ms`/`payload_bytes` logs. |
| `backend/tests/test_error_handling.py` | Added OpenAPI schema assertions verifying `$ref: #/components/schemas/DetailLevel` and `enum: ["concise", "detailed"]`. |
| `backend/tests/test_ai_endpoints.py` | Verified whitespace/case normalization exact 400 error details and `> 1 MB` PNG offloaded structural validation. |
| `backend/tests/test_gemini_provider.py` | Verified `> 1 MB` compact offloaded JSON serialization, timing logs without key leaks, and `allow_nan=False` rejection of `nan`/`inf` temperatures. |
| `backend/tests/test_hardening.py` | Added spoofed `Content-Length` mid-stream `413` guard test and concurrent `> 1 MB` upload + `/health` responsiveness test. |

---

## 6. Regression Test Results

| Check | Scope | Result | Comparison vs Baseline (`649265d`) |
|---|---|---|---|
| **Backend `pytest`** | All files in `backend/tests/` | **49 passed, 1 warning (2.11 s)** | Baseline `43 passed` + 6 new regression/stress/OpenAPI/concurrency tests (`0` failures, `0` skipped; same Starlette/httpx deprecation warning). |
| **Dependency Check (`pip check`)** | Active backend virtualenv | **Passed (`No broken requirements found.`)** | Unchanged. |
| **Flutter Static & Unit Suites** | `mobile/` (`flutter analyze` & `flutter test`) | **0 issues; 139/139 passed** *(verified prior to final backend-only test additions; no Flutter files modified)* | Unchanged. |

---

## 7. Remaining Risks & Staging Deployment Readiness

### Remaining Risks
1. **Single-Instance Limiter State:** `InMemoryAIRateLimiter` enforces quotas (5 RPM / 20 RPD) and concurrency (`max_concurrent_requests=2`) in process memory only; multi-worker Uvicorn or horizontal replicas require Redis or proxy-level rate limiting.
2. **Untested Live Gemini + Uvicorn Staging Telemetry:** `encode_ms` and `upstream_ms` logs have been verified with mocked `httpx` transports, not yet observed over live Gemini network traffic on Render.
3. **Client/Hardware Dependencies:** ESP32-CAM snapshot sizing, uncached TTS SQLite reads in `AndroidSpeechEngine`, and Render fork synchronization (`origin/main` vs Abdurahman's fork) remain open outside the backend code itself.

### Readiness Verdict

- **Staging Deployment:** **READY FOR STAGING DEPLOYMENT.** All 49 backend automated tests, OpenAPI schema compatibility checks, strict JSON serialization checks, spoofed-stream 413 checks, and concurrent large-upload + `/health` responsiveness benchmarks pass with zero regressions and substantially reduced tail latency/memory overhead.
- **Public Production Deployment:** **NOT YET RECOMMENDED WITHOUT FURTHER INFRASTRUCTURE & HARDWARE VALIDATION** (requires multi-instance/edge rate limiting, live Render telemetry confirmation, and physical ESP32/Android end-to-end validation).
