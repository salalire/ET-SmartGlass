"""Tests for standardized error handling, request IDs, and OpenAPI schemas."""

import logging

from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import create_app
from app.schemas.ai import DetailLevel
from app.services.ai_service import VisionAIProvider, get_ai_provider
from app.services.image_validation import ValidatedImage


class ExplodingProvider(VisionAIProvider):
    """Mock provider that raises an unexpected internal exception."""

    async def describe_scene(
        self,
        image: ValidatedImage,
        *,
        detail_level: DetailLevel,
        language: str,
    ) -> str:
        raise RuntimeError("SECRET_INTERNAL_STACK_DETAIL_12345")

    async def answer_question(
        self,
        image: ValidatedImage,
        *,
        question: str,
        language: str,
    ) -> str:
        raise RuntimeError("SECRET_INTERNAL_STACK_DETAIL_12345")


def test_error_envelope_structure_and_request_id_propagation(caplog) -> None:
    """Error responses should follow ErrorResponse schema and echo/log request_id."""
    test_app = create_app(Settings(_env_file=None))
    client = TestClient(test_app)

    with caplog.at_level(logging.INFO):
        res = client.post(
            "/api/v1/ai/describe",
            headers={"X-Request-ID": "mobile-trace-123"},
        )

    assert res.status_code == 400
    assert res.headers["X-Request-ID"] == "mobile-trace-123"
    assert res.json() == {
        "status": "error",
        "error": {
            "code": "MISSING_IMAGE",
            "message": "An image file is required for this request.",
            "details": {"field": "image"},
        },
        "request_id": "mobile-trace-123",
    }
    assert any("mobile-trace-123" in rec.message for rec in caplog.records)


def test_unsafe_request_id_header_is_replaced_with_generated_id() -> None:
    """Unsafe or malformed X-Request-ID headers must not be reflected."""
    client = TestClient(create_app(Settings(_env_file=None)))

    res = client.get(
        "/api/v1/health",
        headers={"X-Request-ID": "bad\nheader value!!"},
    )

    assert res.status_code == 200
    generated_id = res.headers["X-Request-ID"]
    assert generated_id.startswith("req-")


def test_provider_unexpected_exception_maps_to_safe_503_without_leaking_internals() -> None:
    """Provider crashes must return safe AI_PROVIDER_UNAVAILABLE without secrets."""
    test_app = create_app(Settings(_env_file=None, debug=True))
    test_app.dependency_overrides[get_ai_provider] = lambda: ExplodingProvider()
    client = TestClient(test_app)

    jpeg = b"\xff\xd8\xff\xe0\x00\x04\x00\x00\xff\xc0\x00\x0b\x08\x00\x01\x00\x01\x01\x01\x11\x00\xff\xda\x00\x08\x01\x01\x00\x00\x3f\x00\x00\xff\xd9"
    res = client.post(
        "/api/v1/ai/describe",
        files={"image": ("test.jpg", jpeg, "image/jpeg")},
    )

    assert res.status_code == 503
    payload = res.json()
    assert payload["status"] == "error"
    assert payload["error"]["code"] == "AI_PROVIDER_UNAVAILABLE"
    assert "SECRET_INTERNAL_STACK_DETAIL_12345" not in res.text
    assert payload["request_id"].startswith("req-")


def test_unhandled_route_exception_returns_standardized_500_even_in_debug() -> None:
    """Unhandled application errors must return standardized 500 JSON without tracebacks."""
    test_app = create_app(Settings(_env_file=None, debug=True))

    @test_app.get("/api/v1/_test_crash")
    async def crash_route() -> None:
        raise ValueError("SENSITIVE_DB_OR_KEY_INFO")

    client = TestClient(test_app, raise_server_exceptions=False)
    res = client.get("/api/v1/_test_crash", headers={"X-Request-ID": "crash-req-1"})

    assert res.status_code == 500
    assert res.headers["X-Request-ID"] == "crash-req-1"
    assert res.json() == {
        "status": "error",
        "error": {
            "code": "INTERNAL_SERVER_ERROR",
            "message": "An unexpected server error occurred. Please try again later.",
            "details": None,
        },
        "request_id": "crash-req-1",
    }
    assert "SENSITIVE_DB_OR_KEY_INFO" not in res.text


def test_openapi_schema_includes_describe_ask_and_error_responses() -> None:
    """OpenAPI schema should register Describe, Ask, Health, and ErrorResponse."""
    client = TestClient(create_app(Settings(_env_file=None, debug=True)))
    res = client.get("/openapi.json")

    assert res.status_code == 200
    schema = res.json()
    paths = schema["paths"]
    assert "/api/v1/health" in paths
    assert "/api/v1/ai/describe" in paths
    assert "/api/v1/ai/ask" in paths
    assert "/api/v1/ai/read" not in paths

    schemas = schema["components"]["schemas"]
    assert "DescribeResponse" in schemas
    assert "AskResponse" in schemas
    assert "ErrorResponse" in schemas
    assert schemas["DetailLevel"]["enum"] == ["concise", "detailed"]

    describe_body_ref = schema["paths"]["/api/v1/ai/describe"]["post"]["requestBody"][
        "content"
    ]["multipart/form-data"]["schema"]["$ref"]
    describe_body_name = describe_body_ref.rsplit("/", 1)[-1]
    detail_prop = schemas[describe_body_name]["properties"]["detail_level"]
    assert detail_prop["$ref"] == "#/components/schemas/DetailLevel"
    assert detail_prop["default"] == "concise"
