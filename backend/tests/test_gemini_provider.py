"""Mocked tests for GeminiVisionAIProvider, HTTPX lifecycle, and key redaction."""

import base64
import json
import logging
from collections.abc import Callable

import httpx
from fastapi.testclient import TestClient
from pydantic import SecretStr

from app.core.config import Settings
from app.main import create_app
from app.services.providers.gemini_provider import GeminiVisionAIProvider

_DUMMY_API_KEY = "AIzaSyTestFakeSecretKeyShouldNeverLeak999"


def _make_valid_jpeg() -> bytes:
    """Build a minimal structurally valid 1x1 JPEG byte stream."""
    sof0 = b"\xff\xc0\x00\x0b\x08\x00\x01\x00\x01\x01\x01\x11\x00"
    sos = b"\xff\xda\x00\x08\x01\x01\x00\x00\x3f\x00"
    return b"\xff\xd8\xff\xe0\x00\x04\x00\x00" + sof0 + sos + b"\x00\xff\xd9"


def _build_app_with_mock_transport(
    handler: Callable[[httpx.Request], httpx.Response],
    *,
    thinking_level: str | None = "low",
    model: str = "gemini-3.8-flash",
):
    settings = Settings(
        _env_file=None,
        ai_provider_enabled=True,
        gemini_api_key=SecretStr(_DUMMY_API_KEY),
        gemini_model=model,
        gemini_thinking_level=thinking_level,  # type: ignore[arg-type]
    )
    app = create_app(settings)
    return app, settings


def _attach_mock_transport(
    client: TestClient,
    handler: Callable[[httpx.Request], httpx.Response],
) -> None:
    """Replace app.state.http_client's transport with a mock transport after startup."""
    existing_client: httpx.AsyncClient = client.app.state.http_client  # type: ignore[union-attr]
    mock_client = httpx.AsyncClient(
        transport=httpx.MockTransport(handler),
        timeout=existing_client.timeout,
    )
    client.app.state.http_client = mock_client  # type: ignore[union-attr]


def test_gemini_describe_success_payload_and_image_transmission() -> None:
    captured: dict = {}
    jpeg_bytes = _make_valid_jpeg()

    def handler(request: httpx.Request) -> httpx.Response:
        captured["url"] = str(request.url)
        captured["headers"] = dict(request.headers)
        captured["body"] = json.loads(request.content.decode("utf-8"))
        return httpx.Response(
            200,
            json={
                "candidates": [
                    {
                        "content": {
                            "parts": [
                                {"text": "internal thought ignored", "thought": True},
                                {"text": "There is a wooden desk ahead of you."},
                            ]
                        },
                        "finishReason": "STOP",
                    }
                ]
            },
        )

    app, _ = _build_app_with_mock_transport(handler)
    with TestClient(app) as client:
        _attach_mock_transport(client, handler)
        res = client.post(
            "/api/v1/ai/describe",
            files={"image": ("scene.jpg", jpeg_bytes, "image/jpeg")},
            data={"detail_level": "concise", "language": "en"},
        )

    assert res.status_code == 200
    assert res.json()["status"] == "success"
    assert res.json()["description"] == "There is a wooden desk ahead of you."
    assert res.json()["processing_time_ms"] >= 0

    assert captured["url"] == (
        "https://generativelanguage.googleapis.com/v1beta/models/"
        "gemini-3.8-flash:generateContent"
    )
    assert _DUMMY_API_KEY not in captured["url"]
    assert captured["headers"]["x-goog-api-key"] == _DUMMY_API_KEY

    body = captured["body"]
    assert "systemInstruction" in body
    assert body["systemInstruction"]["parts"][0]["text"]
    assert body["generationConfig"]["thinkingConfig"] == {"thinkingLevel": "low"}

    user_parts = body["contents"][0]["parts"]
    assert user_parts[0]["inlineData"]["mimeType"] == "image/jpeg"
    assert base64.b64decode(user_parts[0]["inlineData"]["data"]) == jpeg_bytes
    assert "1 to 3 concise sentences" in user_parts[1]["text"]
    assert "'en'" in user_parts[1]["text"]


def test_gemini_ask_success_and_prompt_construction() -> None:
    captured: dict = {}
    jpeg_bytes = _make_valid_jpeg()

    def handler(request: httpx.Request) -> httpx.Response:
        captured["body"] = json.loads(request.content.decode("utf-8"))
        return httpx.Response(
            200,
            json={
                "candidates": [
                    {
                        "content": {
                            "parts": [{"text": "The exit door is on your left."}]
                        }
                    }
                ]
            },
        )

    app, _ = _build_app_with_mock_transport(handler, thinking_level=None)
    with TestClient(app) as client:
        _attach_mock_transport(client, handler)
        res = client.post(
            "/api/v1/ai/ask",
            files={"image": ("hall.jpg", jpeg_bytes, "image/jpeg")},
            data={"question": "  Where is the exit door?  ", "language": "en"},
        )

    assert res.status_code == 200
    assert res.json()["status"] == "success"
    assert res.json()["answer"] == "The exit door is on your left."

    body = captured["body"]
    assert "thinkingConfig" not in body["generationConfig"]
    prompt_text = body["contents"][0]["parts"][1]["text"]
    assert "Question: Where is the exit door?" in prompt_text
    assert body["contents"][0]["parts"][0]["inlineData"]["mimeType"] == "image/jpeg"


def test_gemini_invalid_credentials_rate_limit_quota_and_server_errors() -> None:
    error_payloads = [
        (401, {"error": {"status": "UNAUTHENTICATED", "message": f"Invalid key {_DUMMY_API_KEY}"}}),
        (403, {"error": {"status": "PERMISSION_DENIED", "message": "Forbidden key details"}}),
        (429, {"error": {"status": "RESOURCE_EXHAUSTED", "message": "Rate limit 5 RPM exceeded"}}),
        (429, {"error": {"status": "RESOURCE_EXHAUSTED", "message": "Quota exceeded 20 RPD"}}),
        (500, {"error": {"status": "INTERNAL", "message": "Google backend internal trace"}}),
        (503, {"error": {"status": "UNAVAILABLE", "message": "Upstream overloaded"}}),
    ]
    jpeg_bytes = _make_valid_jpeg()

    for upstream_status, upstream_json in error_payloads:
        def handler(
            request: httpx.Request,
            s=upstream_status,
            j=upstream_json,
        ) -> httpx.Response:
            return httpx.Response(s, json=j)

        app, _ = _build_app_with_mock_transport(handler)
        with TestClient(app) as client:
            _attach_mock_transport(client, handler)
            res = client.post(
                "/api/v1/ai/describe",
                files={"image": ("scene.jpg", jpeg_bytes, "image/jpeg")},
            )

        assert res.status_code == 503
        body = res.json()
        assert body["status"] == "error"
        assert body["error"]["code"] == "AI_PROVIDER_UNAVAILABLE"
        assert _DUMMY_API_KEY not in res.text
        assert "Google" not in res.text
        assert "RPM" not in res.text
        assert "RPD" not in res.text


def test_gemini_network_failure_and_timeouts() -> None:
    jpeg_bytes = _make_valid_jpeg()

    def network_fail(request: httpx.Request) -> httpx.Response:
        raise httpx.ConnectError("DNS lookup failed", request=request)

    app_net, _ = _build_app_with_mock_transport(network_fail)
    with TestClient(app_net) as client:
        _attach_mock_transport(client, network_fail)
        res = client.post(
            "/api/v1/ai/describe",
            files={"image": ("scene.jpg", jpeg_bytes, "image/jpeg")},
        )
    assert res.status_code == 503
    assert res.json()["error"]["code"] == "AI_PROVIDER_UNAVAILABLE"

    def request_timeout(request: httpx.Request) -> httpx.Response:
        raise httpx.ReadTimeout("Timed out reading Gemini", request=request)

    app_to, _ = _build_app_with_mock_transport(request_timeout)
    with TestClient(app_to) as client:
        _attach_mock_transport(client, request_timeout)
        res_to = client.post(
            "/api/v1/ai/ask",
            files={"image": ("scene.jpg", jpeg_bytes, "image/jpeg")},
            data={"question": "What is ahead?"},
        )
    assert res_to.status_code == 504
    assert res_to.json()["error"]["code"] == "REQUEST_TIMEOUT"

    def upstream_504(request: httpx.Request) -> httpx.Response:
        return httpx.Response(504, json={"error": {"status": "DEADLINE_EXCEEDED"}})

    app_504, _ = _build_app_with_mock_transport(upstream_504)
    with TestClient(app_504) as client:
        _attach_mock_transport(client, upstream_504)
        res_504 = client.post(
            "/api/v1/ai/describe",
            files={"image": ("scene.jpg", jpeg_bytes, "image/jpeg")},
        )
    assert res_504.status_code == 504
    assert res_504.json()["error"]["code"] == "REQUEST_TIMEOUT"


def test_gemini_malformed_blocked_and_empty_responses() -> None:
    jpeg_bytes = _make_valid_jpeg()
    bad_responses = [
        httpx.Response(200, content=b"{not-valid-json"),
        httpx.Response(200, json=["unexpected", "list"]),
        httpx.Response(200, json={"promptFeedback": {"blockReason": "SAFETY"}}),
        httpx.Response(200, json={"candidates": [{"content": {"parts": []}}]}),
        httpx.Response(
            200,
            json={"candidates": [{"content": {"parts": [{"text": "only thought", "thought": True}]}}]},
        ),
    ]

    for fake_resp in bad_responses:
        def handler(request: httpx.Request, r=fake_resp) -> httpx.Response:
            return r

        app, _ = _build_app_with_mock_transport(handler)
        with TestClient(app) as client:
            _attach_mock_transport(client, handler)
            res = client.post(
                "/api/v1/ai/describe",
                files={"image": ("scene.jpg", jpeg_bytes, "image/jpeg")},
            )
        assert res.status_code == 503
        assert res.json()["error"]["code"] == "AI_PROVIDER_UNAVAILABLE"


def test_api_key_redacted_in_repr_and_logs(caplog) -> None:
    settings = Settings(
        _env_file=None,
        ai_provider_enabled=True,
        gemini_api_key=SecretStr(_DUMMY_API_KEY),
    )
    assert _DUMMY_API_KEY not in repr(settings)

    async_client = httpx.AsyncClient(
        transport=httpx.MockTransport(lambda req: httpx.Response(200))
    )
    provider = GeminiVisionAIProvider(
        http_client=async_client,
        api_key=SecretStr(_DUMMY_API_KEY),
    )
    assert _DUMMY_API_KEY not in repr(provider)
    import asyncio

    asyncio.run(async_client.aclose())

    def fail_401(request: httpx.Request) -> httpx.Response:
        return httpx.Response(
            401,
            json={"error": {"status": "UNAUTHENTICATED", "message": _DUMMY_API_KEY}},
        )

    app = create_app(settings)
    with caplog.at_level(logging.DEBUG):
        with TestClient(app) as client:
            _attach_mock_transport(client, fail_401)
            res = client.post(
                "/api/v1/ai/describe",
                files={"image": ("scene.jpg", _make_valid_jpeg(), "image/jpeg")},
            )

    assert res.status_code == 503
    assert _DUMMY_API_KEY not in res.text
    for record in caplog.records:
        assert _DUMMY_API_KEY not in record.getMessage()


def test_http_client_lifecycle_reuse_and_shutdown() -> None:
    app = create_app(
        Settings(
            _env_file=None,
            ai_provider_enabled=True,
            gemini_api_key=SecretStr(_DUMMY_API_KEY),
        )
    )
    assert not hasattr(app.state, "http_client")

    with TestClient(app) as client:
        http_client = app.state.http_client
        assert isinstance(http_client, httpx.AsyncClient)
        assert http_client.is_closed is False

        client.get("/api/v1/health")
        client.get("/api/v1/health")
        assert app.state.http_client is http_client

    assert http_client.is_closed is True


def test_missing_gemini_key_when_enabled_fails_safely() -> None:
    app = create_app(
        Settings(
            _env_file=None,
            ai_provider_enabled=True,
            gemini_api_key=None,
        )
    )
    with TestClient(app) as client:
        res = client.post(
            "/api/v1/ai/describe",
            files={"image": ("scene.jpg", _make_valid_jpeg(), "image/jpeg")},
        )

    assert res.status_code == 503
    assert res.json()["error"]["code"] == "AI_PROVIDER_UNAVAILABLE"


def test_default_ai_request_timeout_and_http_client_timeout_propagation() -> None:
    """Default timeout should be 90s and shared HTTPX client should match Settings."""
    default_settings = Settings(_env_file=None)
    assert default_settings.ai_request_timeout_seconds == 90.0

    default_app = create_app(default_settings)
    with TestClient(default_app):
        default_timeout = default_app.state.http_client.timeout
        assert default_timeout.connect == 10.0
        assert default_timeout.read == 90.0
        assert default_timeout.write == 90.0
        assert default_timeout.pool == 10.0

    short_app = create_app(Settings(_env_file=None, ai_request_timeout_seconds=5.0))
    with TestClient(short_app):
        short_timeout = short_app.state.http_client.timeout
        assert short_timeout.connect == 5.0
        assert short_timeout.read == 5.0
        assert short_timeout.write == 5.0
        assert short_timeout.pool == 5.0


def test_gemini_large_payload_uses_compact_offloaded_json_and_logs_stage_timings(
    caplog,
) -> None:
    import base64
    import json
    import struct

    header = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"
    sof0 = b"\xff\xc0\x00\x0b\x08\x00\x10\x00\x10\x01\x01\x11\x00"
    sos = b"\xff\xda\x00\x08\x01\x01\x00\x00\x3f\x00"
    eoi = b"\xff\xd9"
    # Build > 1 MB valid JPEG so GeminiVisionAIProvider exercises offloaded JSON encoding.
    comment = b"\xff\xfe" + struct.pack(">H", 65002) + (b"B" * 65000)
    large_jpeg = header + sof0 + (comment * 17) + sos + b"\x00" + eoi
    assert len(large_jpeg) > 1024 * 1024

    seen: dict[str, object] = {}

    def handler(request: httpx.Request) -> httpx.Response:
        seen["raw_len"] = len(request.content)
        seen["payload"] = json.loads(request.content)
        return httpx.Response(
            200,
            json={
                "candidates": [
                    {
                        "content": {"parts": [{"text": "Open hallway ahead."}]},
                        "finishReason": "STOP",
                    }
                ]
            },
        )

    app, _ = _build_app_with_mock_transport(handler)
    with caplog.at_level(logging.INFO):
        with TestClient(app) as client:
            _attach_mock_transport(client, handler)
            res = client.post(
                "/api/v1/ai/describe",
                files={"image": ("large.jpg", large_jpeg, "image/jpeg")},
                data={"detail_level": " concise ", "language": "en"},
            )

    assert res.status_code == 200
    assert res.json()["description"] == "Open hallway ahead."
    payload = seen["payload"]
    assert isinstance(payload, dict)
    inline = payload["contents"][0]["parts"][0]["inlineData"]
    assert inline["mimeType"] == "image/jpeg"
    assert base64.b64decode(inline["data"]) == large_jpeg

    messages = "\n".join(r.getMessage() for r in caplog.records)
    assert "encode_ms=" in messages
    assert "upstream_ms=" in messages
    assert _DUMMY_API_KEY not in messages


def test_gemini_rejects_non_finite_temperature_json() -> None:
    import asyncio

    import pytest

    from app.services.image_validation import ValidatedImage

    async_client = httpx.AsyncClient(
        transport=httpx.MockTransport(lambda req: httpx.Response(200))
    )
    try:
        for bad_temp in (float("nan"), float("inf")):
            provider = GeminiVisionAIProvider(
                http_client=async_client,
                api_key=SecretStr(_DUMMY_API_KEY),
                temperature=bad_temp,
            )
            image = ValidatedImage(
                content=_make_valid_jpeg(),
                content_type="image/jpeg",
                size_bytes=len(_make_valid_jpeg()),
                filename="scene.jpg",
            )
            with pytest.raises(ValueError):
                provider._encode_payload_bytes(image=image, prompt="Describe scene.")
    finally:
        asyncio.run(async_client.aclose())
