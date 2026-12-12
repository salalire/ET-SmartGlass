"""Centralized application settings loaded from environment variables."""

from functools import lru_cache
from pathlib import Path
from typing import Literal

from pydantic import Field, SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict

BACKEND_DIR = Path(__file__).resolve().parents[2]


class Settings(BaseSettings):
    """Application configuration backed by environment variables and `.env`."""

    project_name: str = "ET-SmartGlass"
    app_name: str = "ET-SmartGlass Backend"
    app_description: str = (
        "Backend API for the ET-SmartGlass assistive smart glasses system."
    )
    app_version: str = "1.0.0"
    environment: str = "development"
    api_prefix: str = "/api/v1"
    debug: bool = False

    # Upload and request validation defaults
    max_image_size_bytes: int = Field(default=5 * 1024 * 1024, gt=0)
    multipart_overhead_bytes: int = Field(default=256 * 1024, ge=0)
    image_read_chunk_size_bytes: int = Field(default=64 * 1024, gt=0)
    allowed_image_types: list[str] = Field(
        default_factory=lambda: ["image/jpeg", "image/png", "image/webp"]
    )
    max_question_length: int = Field(default=500, gt=0)

    # Vision AI provider configuration (Google Gemini Developer API)
    ai_provider_enabled: bool = False
    ai_request_timeout_seconds: float = Field(default=90.0, gt=0)
    gemini_api_key: SecretStr | None = None
    gemini_model: str = "gemini-3.8-flash"
    gemini_api_base_url: str = "https://generativelanguage.googleapis.com/v1beta"
    gemini_thinking_level: Literal["low", "medium", "high"] | None = "low"
    gemini_max_output_tokens: int = Field(default=1024, gt=0)
    gemini_temperature: float = Field(default=0.3, ge=0.0, le=2.0)

    # In-memory single-instance rate limiting & concurrency protection (Free Tier aligned)
    ai_rate_limit_enabled: bool = True
    ai_rate_limit_per_minute: int = Field(default=5, gt=0)
    ai_rate_limit_per_day: int = Field(default=20, gt=0)
    ai_duplicate_window_seconds: float = Field(default=5.0, ge=0.0)
    ai_max_concurrent_requests: int = Field(default=2, gt=0)
    ai_concurrency_wait_seconds: float = Field(default=2.0, ge=0.0)

    model_config = SettingsConfigDict(
        env_file=BACKEND_DIR / ".env",
        env_file_encoding="utf-8",
        case_sensitive=False,
        extra="ignore",
    )

    @property
    def is_production(self) -> bool:
        """Return True when running in the production environment."""
        return self.environment.strip().lower() == "production"

    @property
    def effective_debug(self) -> bool:
        """Disable FastAPI debug mode in production regardless of DEBUG setting."""
        return False if self.is_production else self.debug

    @property
    def docs_enabled(self) -> bool:
        """Enable API docs only outside production in development or debug mode."""
        if self.is_production:
            return False
        return self.debug or self.environment.strip().lower() == "development"

    @property
    def max_request_body_bytes(self) -> int:
        """Maximum HTTP body size allowed for AI multipart uploads."""
        return self.max_image_size_bytes + self.multipart_overhead_bytes

    @property
    def has_gemini_credentials(self) -> bool:
        """Return True when a non-empty Gemini API key is configured."""
        if self.gemini_api_key is None:
            return False
        return bool(self.gemini_api_key.get_secret_value().strip())


@lru_cache
def get_settings() -> Settings:
    """Return a cached Settings instance."""
    return Settings()
