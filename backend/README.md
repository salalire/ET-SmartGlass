# ET-SmartGlass Backend

FastAPI backend service for **ET-SmartGlass** (AASTU — IETP Group 60). This backend establishes the modular FastAPI application structure, environment-based Pydantic configuration, health check endpoint, standardized error handling, streaming image upload validation, provider-independent AI service abstraction, and automated tests.

---

## 1. Backend Overview

The backend acts as the REST API layer between the Flutter mobile application and external vision-capable AI services (to be integrated in later phases). Keeping AI orchestration on the backend protects provider API keys and standardizes image validation, preprocessing, and error responses.

---

## 2. Technology Stack

| Component | Technology |
|---|---|
| Language | Python 3.14 |
| Web Framework | FastAPI |
| ASGI Server | Uvicorn |
| Data Validation & Settings | Pydantic & Pydantic Settings |
| Environment Loading | python-dotenv |
| Testing | pytest & FastAPI TestClient (`httpx`) |

---

## 3. Prerequisites (Ubuntu Linux)

Ensure Python 3 and virtual environment support are installed:

```bash
sudo apt update
sudo apt install -y python3 python3-venv python3-pip
```

---

## 4. Virtual Environment Setup

Run all commands from the `backend/` directory:

```bash
cd backend
python3 -m venv .venv
source .venv/bin/activate
```

---

## 5. Dependency Installation

With the virtual environment activated:

```bash
pip install --upgrade pip
pip install -r requirements.txt
```

---

## 6. Environment Configuration

Create your local `.env` file from `.env.example`:

```bash
cp .env.example .env
```

Available configuration variables:

| Variable | Default | Description |
|---|---|---|
| `PROJECT_NAME` | `ET-SmartGlass` | OpenAPI documentation title |
| `APP_NAME` | `ET-SmartGlass Backend` | Application name returned by `/health` |
| `APP_DESCRIPTION` | `Backend API for the ET-SmartGlass assistive smart glasses system.` | OpenAPI description |
| `APP_VERSION` | `1.0.0` | API and application version |
| `ENVIRONMENT` | `development` | Runtime environment (`development`, `staging`, `production`) |
| `API_PREFIX` | `/api/v1` | URL prefix for versioned API routes |
| `DEBUG` | `false` *(code)* / `true` *(`.env.example`)* | Enables debug mode outside production (always disabled when `ENVIRONMENT=production`) |
| `MAX_IMAGE_SIZE_BYTES` | `5242880` | Maximum uploaded image size in bytes (5 MB default) |
| `MULTIPART_OVERHEAD_BYTES` | `262144` | Extra multipart form overhead allowed above `MAX_IMAGE_SIZE_BYTES` by the ASGI body guard |
| `IMAGE_READ_CHUNK_SIZE_BYTES` | `65536` | Chunk size in bytes for streaming upload size checks |
| `ALLOWED_IMAGE_TYPES` | `["image/jpeg","image/png","image/webp"]` | Allowed uploaded image MIME types |
| `MAX_QUESTION_LENGTH` | `500` | Maximum trimmed character length for `/ai/ask` questions |
| `AI_PROVIDER_ENABLED` | `false` | Enables Google Gemini Vision AI integration (`true` when `GEMINI_API_KEY` is set) |
| `AI_REQUEST_TIMEOUT_SECONDS` | `90.0` | Timeout in seconds for Vision AI requests |
| `GEMINI_API_KEY` | *(empty)* | Google AI Studio API key (`SecretStr`, sent via `x-goog-api-key` header) |
| `GEMINI_MODEL` | `gemini-3.8-flash` | Gemini Developer API model identifier |
| `GEMINI_API_BASE_URL` | `https://generativelanguage.googleapis.com/v1beta` | Gemini Developer API base URL |
| `GEMINI_THINKING_LEVEL` | `low` | Thinking level (`low`, `medium`, `high`, or unset) |
| `GEMINI_MAX_OUTPUT_TOKENS` | `1024` | Max combined output tokens for Gemini responses |
| `GEMINI_TEMPERATURE` | `0.3` | Sampling temperature (`0.0`–`2.0`) |
| `AI_RATE_LIMIT_ENABLED` | `true` | Enables in-memory AI rate limiting and concurrency guards (single-instance only) |
| `AI_RATE_LIMIT_PER_MINUTE` | `5` | Max AI requests per minute aligned with Gemini Free Tier |
| `AI_RATE_LIMIT_PER_DAY` | `20` | Max AI requests per 24-hour window aligned with Gemini Free Tier |
| `AI_DUPLICATE_WINDOW_SECONDS` | `5.0` | Window in seconds blocking identical rapid retries / double-taps |
| `AI_MAX_CONCURRENT_REQUESTS` | `2` | Max simultaneous Gemini API calls via asyncio semaphore |
| `AI_CONCURRENCY_WAIT_SECONDS` | `2.0` | Max wait in seconds for a concurrency slot before returning `503` |

> **Single-Instance Limiter Note:** The built-in rate limiter and semaphore store state in memory and protect a **single backend instance** (run Uvicorn with 1 worker). Multi-instance deployments require a shared store such as Redis.

> **Security & Privacy Note:** Never commit `.env` files or real API keys to version control. Under Google AI Studio's **Free Tier**, prompts and uploaded images may be used by Google to improve its products; do not upload identifiable or sensitive real-user images during initial testing.

---

## 7. Running the Development Server

From inside `backend/` with `.venv` activated:

```bash
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

Interactive documentation is available in development mode at:
- Swagger UI: `http://127.0.0.1:8000/docs`
- ReDoc: `http://127.0.0.1:8000/redoc`
- OpenAPI Schema: `http://127.0.0.1:8000/openapi.json`

---

## 8. Testing Instructions

Run the automated test suite from inside `backend/` with `.venv` activated:

```bash
pytest -v
```

Tests run locally using FastAPI's `TestClient` and do not require an external AI API or smart glasses hardware.

---

## 9. Available Endpoints

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/v1/health` | Verifies the FastAPI application is running and returns service metadata |
| `POST` | `/api/v1/ai/describe` | Accepts multipart image upload and returns a Gemini scene description (`503` if unconfigured) |
| `POST` | `/api/v1/ai/ask` | Accepts multipart image and question, returning a Gemini answer (`503` if unconfigured) |
| `GET` | `/docs` | Swagger UI (enabled in development/debug mode) |
| `GET` | `/redoc` | ReDoc documentation (enabled in development/debug mode) |
| `GET` | `/openapi.json` | OpenAPI JSON schema (enabled in development/debug mode) |
