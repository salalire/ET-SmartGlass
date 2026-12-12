"""Tests for the Phase 1 health check, configuration, and OpenAPI docs endpoints."""

from pathlib import Path

from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import app, create_app


def test_default_app_health_endpoint_is_reachable() -> None:
    """Default app instance should respond HTTP 200 with expected health schema."""
    client = TestClient(app)
    response = client.get("/api/v1/health")

    assert response.status_code == 200
    payload = response.json()
    assert payload["status"] == "healthy"
    assert isinstance(payload["application"], str) and payload["application"]
    assert isinstance(payload["version"], str) and payload["version"]


def test_health_check_returns_expected_defaults() -> None:
    """GET /api/v1/health should return expected default metadata isolated from .env."""
    default_settings = Settings(_env_file=None)
    client = TestClient(create_app(default_settings))

    response = client.get("/api/v1/health")

    assert response.status_code == 200
    assert response.json() == {
        "status": "healthy",
        "application": "ET-SmartGlass Backend",
        "version": "1.0.0",
    }


def test_health_check_uses_configured_settings() -> None:
    """create_app(settings) should propagate custom settings to Depends(get_settings)."""
    custom_settings = Settings(
        _env_file=None,
        app_name="Custom SmartGlass Service",
        app_version="2.1.0",
        api_prefix="/api/v2",
        environment="development",
        debug=True,
    )
    custom_client = TestClient(create_app(custom_settings))

    response = custom_client.get("/api/v2/health")

    assert response.status_code == 200
    assert response.json() == {
        "status": "healthy",
        "application": "Custom SmartGlass Service",
        "version": "2.1.0",
    }


def test_api_documentation_available_in_development() -> None:
    """Swagger UI, ReDoc, and OpenAPI schema should be accessible in development."""
    dev_settings = Settings(_env_file=None, environment="development", debug=True)
    dev_client = TestClient(create_app(dev_settings))

    docs_response = dev_client.get("/docs")
    redoc_response = dev_client.get("/redoc")
    openapi_response = dev_client.get("/openapi.json")

    assert docs_response.status_code == 200
    assert redoc_response.status_code == 200
    assert openapi_response.status_code == 200

    schema = openapi_response.json()
    assert schema["info"]["title"] == "ET-SmartGlass"
    assert (
        schema["info"]["description"]
        == "Backend API for the ET-SmartGlass assistive smart glasses system."
    )
    assert schema["info"]["version"] == "1.0.0"


def test_api_documentation_disabled_in_production() -> None:
    """Interactive docs should be disabled when environment is production and debug is False."""
    prod_settings = Settings(_env_file=None, environment="production", debug=False)
    prod_client = TestClient(create_app(prod_settings))

    assert prod_client.get("/docs").status_code == 404
    assert prod_client.get("/redoc").status_code == 404
    assert prod_client.get("/openapi.json").status_code == 404


def test_debug_defaults_false_and_docs_disabled_in_production_even_when_debug_true() -> None:
    """DEBUG defaults to False and production always disables docs and debug mode."""
    default_settings = Settings(_env_file=None)
    assert default_settings.debug is False
    assert default_settings.docs_enabled is True  # development environment

    prod_with_debug = Settings(_env_file=None, environment="production", debug=True)
    assert prod_with_debug.is_production is True
    assert prod_with_debug.effective_debug is False
    assert prod_with_debug.docs_enabled is False

    prod_app = create_app(prod_with_debug)
    assert prod_app.debug is False
    prod_client = TestClient(prod_app)
    assert prod_client.get("/docs").status_code == 404
    assert prod_client.get("/redoc").status_code == 404
    assert prod_client.get("/openapi.json").status_code == 404


def test_settings_loads_from_env_file(tmp_path: Path) -> None:
    """Settings should load configuration values cleanly from a .env file."""
    env_file = tmp_path / ".env"
    env_file.write_text(
        "\n".join(
            [
                "PROJECT_NAME=ET-SmartGlass Staging",
                "APP_NAME=ET-SmartGlass Staging API",
                "APP_VERSION=1.2.3",
                "ENVIRONMENT=staging",
                "API_PREFIX=/api/v1",
                "DEBUG=false",
            ]
        ),
        encoding="utf-8",
    )

    loaded = Settings(_env_file=env_file)

    assert loaded.project_name == "ET-SmartGlass Staging"
    assert loaded.app_name == "ET-SmartGlass Staging API"
    assert loaded.app_version == "1.2.3"
    assert loaded.environment == "staging"
    assert loaded.debug is False
    assert loaded.docs_enabled is False
