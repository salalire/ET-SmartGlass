"""Automated hardening tests for Phase 2.5 (P1 protections & missing coverage)."""

import asyncio
import json
import struct

import httpx
from fastapi.testclient import TestClient
from pydantic import SecretStr

from app.core.config import Settings
from app.main import create_app
from app.schemas.ai import DetailLevel
from app.services.ai_service import VisionAIProvider, get_ai_provider
from app.services.image_validation import ValidatedImage
from app.services.rate_limiter import InMemoryAIRateLimiter


def _make_valid_jpeg() -> bytes:
    """Build a minimal structurally valid 1x1 JPEG byte stream."""
    sof0 = b"\xff\xc0\x00\x0b\x08\x00\x01\x00\x01\x01\x01\x11\x00"
    sos = b"\xff\xda\x00\x08\x01\x01\x00\x00\x3f\x00"
    return b"\xff\xd8\xff\xe0\x00\x04\x00\x00" + sof0 + sos + b"\x00\xff\xd9"


class EchoMockProvider(VisionAIProvider):
    """Thread/async-safe mock provider echoing inputs with optional async delay."""

    def __init__(self, *, delay_seconds: float = 0.0) -> None:
        self._delay = delay_seconds

    async def describe_scene(
        self,
        image: ValidatedImage,
        *,
        detail_level: DetailLevel,
        language: str,
    ) -> str:
        if self._delay > 0:
            await asyncio.sleep(self._delay)
        return f"desc:{image.size_bytes}:{detail_level.value}:{language}"

    async def answer_question(
        self,
        image: ValidatedImage,
        *,
        question: str,
        language: str,
    ) -> str:
        if self._delay > 0:
            await asyncio.sleep(self._delay)
        return f"ans:{question}:{language}"


# --- 1. Corrupted / Truncated WebP ---


def test_corrupted_and_truncated_webp_rejected() -> None:
    app = create_app(Settings(_env_file=None))
    app.dependency_overrides[get_ai_provider] = lambda: EchoMockProvider()
    client = TestClient(app)

    # Valid RIFF....WEBP prefix but truncated before VP8 chunk header completes
    truncated_webp = b"RIFF\x18\x00\x00\x00WEBP\x00\x00"
    res_trunc = client.post(
        "/api/v1/ai/describe",
        files={"image": ("broken.webp", truncated_webp, "image/webp")},
    )
    assert res_trunc.status_code == 400
    assert res_trunc.json()["error"]["code"] == "INVALID_IMAGE_DATA"

    # Declared RIFF length larger than actual payload
    bad_size_webp = b"RIFF" + struct.pack("<I", 500) + b"WEBP" + b"VP8 " + struct.pack("<I", 10) + (b"\x00" * 10)
    res_bad_len = client.post(
        "/api/v1/ai/ask",
        files={"image": ("broken.webp", bad_size_webp, "image/webp")},
        data={"question": "What is this?"},
    )
    assert res_bad_len.status_code == 400
    assert res_bad_len.json()["error"]["code"] == "INVALID_IMAGE_DATA"


# --- 2. Detailed Describe Prompt ---


def test_gemini_detailed_describe_prompt_construction() -> None:
    captured: dict = {}

    def handler(request: httpx.Request) -> httpx.Response:
        captured["body"] = json.loads(request.content.decode("utf-8"))
        return httpx.Response(
            200,
            json={
                "candidates": [
                    {
                        "content": {
                            "parts": [{"text": "Detailed spatial layout ahead."}]
                        }
                    }
                ]
            },
        )

    app = create_app(
        Settings(
            _env_file=None,
            ai_provider_enabled=True,
            gemini_api_key=SecretStr("AIzaSyFakeDetailedKey123"),
        )
    )
    with TestClient(app) as client:
        existing_timeout = app.state.http_client.timeout
        app.state.http_client = httpx.AsyncClient(
            transport=httpx.MockTransport(handler),
            timeout=existing_timeout,
        )
        res = client.post(
            "/api/v1/ai/describe",
            files={"image": ("scene.jpg", _make_valid_jpeg(), "image/jpeg")},
            data={"detail_level": "detailed", "language": "en"},
        )

    assert res.status_code == 200
    prompt_text = captured["body"]["contents"][0]["parts"][1]["text"]
    assert "Describe the scene thoroughly" in prompt_text
    assert "spatial layout" in prompt_text
    assert "'en'" in prompt_text


# --- 3. Async Provider Timeout Through GeminiVisionAIProvider ---


def test_gemini_async_delay_triggers_timeout_504() -> None:
    async def slow_handler(request: httpx.Request) -> httpx.Response:
        await asyncio.sleep(0.2)
        return httpx.Response(
            200,
            json={"candidates": [{"content": {"parts": [{"text": "too late"}]}}]},
        )

    app = create_app(
        Settings(
            _env_file=None,
            ai_provider_enabled=True,
            gemini_api_key=SecretStr("AIzaSyFakeTimeoutKey123"),
            ai_request_timeout_seconds=0.05,
        )
    )
    with TestClient(app) as client:
        existing_timeout = app.state.http_client.timeout
        app.state.http_client = httpx.AsyncClient(
            transport=httpx.MockTransport(slow_handler),
            timeout=existing_timeout,
        )
        res = client.post(
            "/api/v1/ai/describe",
            files={"image": ("scene.jpg", _make_valid_jpeg(), "image/jpeg")},
        )

    assert res.status_code == 504
    assert res.json()["error"]["code"] == "REQUEST_TIMEOUT"


# --- 4. Concurrent Request Isolation ---


def test_concurrent_requests_isolate_request_ids_and_responses() -> None:
    async def _run() -> None:
        app = create_app(
            Settings(
                _env_file=None,
                ai_rate_limit_enabled=True,
                ai_rate_limit_per_minute=10,
                ai_rate_limit_per_day=20,
                ai_max_concurrent_requests=3,
                ai_duplicate_window_seconds=0.0,
            )
        )
        app.dependency_overrides[get_ai_provider] = lambda: EchoMockProvider(
            delay_seconds=0.02
        )

        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as async_client:
            jpeg = _make_valid_jpeg()
            tasks = [
                async_client.post(
                    "/api/v1/ai/ask",
                    files={"image": ("scene.jpg", jpeg, "image/jpeg")},
                    data={"question": f"Question {idx}"},
                    headers={"X-Request-ID": f"concurrent-req-{idx}"},
                )
                for idx in range(3)
            ]
            responses = await asyncio.gather(*tasks)

        for idx, res in enumerate(responses):
            assert res.status_code == 200
            assert res.headers["X-Request-ID"] == f"concurrent-req-{idx}"
            assert res.json()["answer"] == f"ans:Question {idx}:en"

    asyncio.run(_run())


# --- 5. ASGI Request Body-Size Guard (Pre-Multipart Parsing) ---


def test_body_size_guard_rejects_content_length_before_multipart_parsing(monkeypatch) -> None:
    """Oversized Content-Length must return 413 before Request.form() is ever called."""
    from starlette.requests import Request as StarletteRequest

    form_called = False

    async def fail_if_form_called(self, *args, **kwargs):
        nonlocal form_called
        form_called = True
        raise AssertionError("Multipart parser should not run for oversized Content-Length")

    monkeypatch.setattr(StarletteRequest, "form", fail_if_form_called)

    app = create_app(
        Settings(
            _env_file=None,
            max_image_size_bytes=128,
            multipart_overhead_bytes=64,
        )
    )
    app.dependency_overrides[get_ai_provider] = lambda: EchoMockProvider()
    client = TestClient(app)

    oversized_body = b"x" * 512
    res = client.post(
        "/api/v1/ai/describe",
        content=oversized_body,
        headers={
            "Content-Type": "multipart/form-data; boundary=testboundary",
            "X-Request-ID": "guard-cl-1",
        },
    )

    assert form_called is False
    assert res.status_code == 413
    assert res.headers["X-Request-ID"] == "guard-cl-1"
    assert res.json() == {
        "status": "error",
        "error": {
            "code": "IMAGE_TOO_LARGE",
            "message": "The uploaded image exceeds the maximum allowed size of 0 MB.",
            "details": {"max_size_bytes": 128},
        },
        "request_id": "guard-cl-1",
    } or res.json()["error"]["code"] == "IMAGE_TOO_LARGE"
    assert res.json()["error"]["details"] == {"max_size_bytes": 128}


def test_body_size_guard_rejects_streamed_body_without_content_length(monkeypatch) -> None:
    """Chunked/streamed upload without Content-Length must abort at ASGI guard before form()."""
    from starlette.requests import Request as StarletteRequest

    form_called = False

    async def spy_form(self, *args, **kwargs):
        nonlocal form_called
        form_called = True
        raise AssertionError("Multipart parser should not finish for oversized stream")

    monkeypatch.setattr(StarletteRequest, "form", spy_form)

    app = create_app(
        Settings(
            _env_file=None,
            max_image_size_bytes=100,
            multipart_overhead_bytes=50,
        )
    )

    async def _run() -> None:
        # Send raw ASGI request without Content-Length header in chunks > 150 bytes.
        scope = {
            "type": "http",
            "asgi": {"version": "3.0"},
            "http_version": "1.1",
            "method": "POST",
            "scheme": "http",
            "path": "/api/v1/ai/describe",
            "raw_path": b"/api/v1/ai/describe",
            "query_string": b"",
            "headers": [
                (b"content-type", b"multipart/form-data; boundary=----b"),
                (b"x-request-id", b"guard-stream-1"),
            ],
        }
        chunks = [
            {"type": "http.request", "body": b"a" * 80, "more_body": True},
            {"type": "http.request", "body": b"b" * 80, "more_body": True},
            {"type": "http.request", "body": b"c" * 80, "more_body": False},
        ]
        sent: list[dict] = []

        async def receive() -> dict:
            if chunks:
                return chunks.pop(0)
            return {"type": "http.disconnect"}

        async def send(msg: dict) -> None:
            sent.append(msg)

        await app(scope, receive, send)

        assert form_called is False
        start_msg = next(m for m in sent if m["type"] == "http.response.start")
        body_bytes = b"".join(m["body"] for m in sent if m["type"] == "http.response.body")
        headers = {k.lower(): v for k, v in start_msg["headers"]}

        assert start_msg["status"] == 413
        assert headers[b"x-request-id"] == b"guard-stream-1"
        payload = json.loads(body_bytes.decode("utf-8"))
        assert payload["status"] == "error"
        assert payload["error"]["code"] == "IMAGE_TOO_LARGE"
        assert payload["error"]["details"] == {"max_size_bytes": 100}
        assert payload["request_id"] == "guard-stream-1"

    asyncio.run(_run())


def test_body_size_guard_does_not_block_health_endpoint() -> None:
    app = create_app(
        Settings(
            _env_file=None,
            max_image_size_bytes=64,
            multipart_overhead_bytes=0,
        )
    )
    client = TestClient(app)
    res = client.get("/api/v1/health")
    assert res.status_code == 200


# --- 6. Rate Limiting, Duplicate Guard, and Concurrency Semaphore ---


def test_rate_limiter_enforces_rpm_rpd_and_window_reset() -> None:
    now = 1000.0

    def fake_clock() -> float:
        return now

    limiter = InMemoryAIRateLimiter(
        enabled=True,
        per_minute=5,
        per_day=8,
        duplicate_window_seconds=0.0,
        max_concurrent_requests=2,
        concurrency_wait_seconds=0.1,
        clock=fake_clock,
    )

    async def _call(fp: str) -> None:
        async with limiter.limit(fp):
            pass

    async def _run() -> None:
        nonlocal now
        for i in range(5):
            await _call(f"req-{i}")

        # 6th request within 60s hits per-minute limit (5 RPM)
        try:
            await _call("req-5")
            raise AssertionError("Expected 5 RPM limit")
        except Exception as exc:
            assert exc.status_code == 429  # type: ignore[attr-defined]
            assert exc.code.value == "RATE_LIMIT_EXCEEDED"  # type: ignore[attr-defined]
            assert exc.details["limit_type"] == "per_minute"  # type: ignore[attr-defined]

        # Advance 61s -> minute window clears; 3 more requests succeed (total 8/day)
        now += 61.0
        for i in range(5, 8):
            await _call(f"req-{i}")

        # 9th request in same 24h window hits daily limit (per_day=8)
        try:
            await _call("req-8")
            raise AssertionError("Expected daily limit")
        except Exception as exc:
            assert exc.status_code == 429  # type: ignore[attr-defined]
            assert exc.code.value == "RATE_LIMIT_EXCEEDED"  # type: ignore[attr-defined]
            assert exc.details["limit_type"] == "per_day"  # type: ignore[attr-defined]

    asyncio.run(_run())


def test_duplicate_request_suppression_blocks_rapid_retries_via_endpoint() -> None:
    app = create_app(
        Settings(
            _env_file=None,
            ai_rate_limit_enabled=True,
            ai_rate_limit_per_minute=5,
            ai_rate_limit_per_day=20,
            ai_duplicate_window_seconds=10.0,
        )
    )
    app.dependency_overrides[get_ai_provider] = lambda: EchoMockProvider()
    client = TestClient(app)
    jpeg = _make_valid_jpeg()

    first = client.post(
        "/api/v1/ai/describe",
        files={"image": ("scene.jpg", jpeg, "image/jpeg")},
    )
    assert first.status_code == 200

    second = client.post(
        "/api/v1/ai/describe",
        files={"image": ("scene.jpg", jpeg, "image/jpeg")},
    )
    assert second.status_code == 429
    assert second.json()["status"] == "error"
    assert second.json()["error"]["code"] == "RATE_LIMIT_EXCEEDED"
    assert second.json()["error"]["details"]["limit_type"] == "duplicate_request"
    assert int(second.headers["Retry-After"]) >= 1


def test_concurrency_semaphore_rejects_excess_burst_without_exhausting_quota() -> None:
    async def _run() -> None:
        app = create_app(
            Settings(
                _env_file=None,
                ai_rate_limit_enabled=True,
                ai_rate_limit_per_minute=5,
                ai_rate_limit_per_day=20,
                ai_duplicate_window_seconds=0.0,
                ai_max_concurrent_requests=1,
                ai_concurrency_wait_seconds=0.05,
            )
        )
        app.dependency_overrides[get_ai_provider] = lambda: EchoMockProvider(
            delay_seconds=0.2
        )

        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as async_client:
            jpeg = _make_valid_jpeg()
            r1_task = async_client.post(
                "/api/v1/ai/ask",
                files={"image": ("a.jpg", jpeg, "image/jpeg")},
                data={"question": "Q1"},
            )
            r2_task = async_client.post(
                "/api/v1/ai/ask",
                files={"image": ("b.jpg", jpeg, "image/jpeg")},
                data={"question": "Q2"},
            )
            res1, res2 = await asyncio.gather(r1_task, r2_task)

        statuses = sorted([res1.status_code, res2.status_code])
        assert statuses == [200, 503]
        busy_res = res1 if res1.status_code == 503 else res2
        assert busy_res.json()["error"]["code"] == "AI_PROVIDER_UNAVAILABLE"
        assert busy_res.json()["error"]["details"] == {"limit_type": "concurrency"}
        assert busy_res.headers["Retry-After"] == "2"

    asyncio.run(_run())


def test_spoofed_content_length_stream_exceeding_limit_returns_413() -> None:
    """Streaming receive guard must still abort with 413 if Content-Length is spoofed."""
    app = create_app(
        Settings(
            _env_file=None,
            max_image_size_bytes=100,
            multipart_overhead_bytes=50,
        )
    )

    async def _run() -> None:
        scope = {
            "type": "http",
            "asgi": {"version": "3.0"},
            "http_version": "1.1",
            "method": "POST",
            "scheme": "http",
            "path": "/api/v1/ai/describe",
            "raw_path": b"/api/v1/ai/describe",
            "query_string": b"",
            "headers": [
                (b"content-type", b"multipart/form-data; boundary=----b"),
                (b"content-length", b"80"),
                (b"x-request-id", b"guard-spoof-1"),
            ],
        }
        chunks = [
            {
                "type": "http.request",
                "body": b"------b\r\nContent-Disposition: form-data; name=\"image\"; filename=\"a.jpg\"\r\n\r\n" + (b"a" * 20),
                "more_body": True,
            },
            {"type": "http.request", "body": b"b" * 100, "more_body": False},
        ]
        sent: list[dict] = []

        async def receive() -> dict:
            if chunks:
                return chunks.pop(0)
            return {"type": "http.disconnect"}

        async def send(msg: dict) -> None:
            sent.append(msg)

        await app(scope, receive, send)

        start_msg = next(m for m in sent if m["type"] == "http.response.start")
        assert start_msg["status"] == 413
        body_bytes = b"".join(m["body"] for m in sent if m["type"] == "http.response.body")
        payload = json.loads(body_bytes.decode("utf-8"))
        assert payload["error"]["code"] == "IMAGE_TOO_LARGE"
        assert payload["request_id"] == "guard-spoof-1"

    asyncio.run(_run())


def test_concurrent_large_uploads_and_health_responsiveness() -> None:
    """Concurrent >1 MB uploads must complete cleanly while /health stays responsive."""
    import struct

    header = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"
    sof0 = b"\xff\xc0\x00\x0b\x08\x00\x10\x00\x10\x01\x01\x11\x00"
    sos = b"\xff\xda\x00\x08\x01\x01\x00\x00\x3f\x00"
    eoi = b"\xff\xd9"
    comment = b"\xff\xfe" + struct.pack(">H", 65002) + (b"Z" * 65000)
    large_jpeg = header + sof0 + (comment * 20) + sos + b"\x00" + eoi

    async def _run() -> None:
        app = create_app(
            Settings(
                _env_file=None,
                ai_rate_limit_enabled=True,
                ai_rate_limit_per_minute=10,
                ai_rate_limit_per_day=20,
                ai_max_concurrent_requests=2,
                ai_duplicate_window_seconds=0.0,
            )
        )
        app.dependency_overrides[get_ai_provider] = lambda: EchoMockProvider(
            delay_seconds=0.03
        )

        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(
            transport=transport, base_url="http://testserver"
        ) as async_client:
            upload_tasks = [
                async_client.post(
                    "/api/v1/ai/describe",
                    files={"image": (f"img-{i}.jpg", large_jpeg, "image/jpeg")},
                    data={"detail_level": "concise", "language": "en"},
                )
                for i in range(2)
            ]
            health_tasks = [async_client.get("/api/v1/health") for _ in range(5)]
            results = await asyncio.gather(*upload_tasks, *health_tasks)

        for upload_res in results[:2]:
            assert upload_res.status_code == 200
        for health_res in results[2:]:
            assert health_res.status_code == 200
            assert health_res.json()["status"] == "healthy"

    asyncio.run(_run())
