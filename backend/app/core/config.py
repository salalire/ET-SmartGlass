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
    debug: bool = True

    # Upload and request validation defaults
    max_image_size_bytes: int = Field(default=5 * 1024 * 1024, gt=0)
    image_read_chunk_size_bytes: int = Field(default=64 * 1024, gt=0)
    allowed_image_types: list[str] = Field(
        default_factory=lambda: ["image/jpeg", "image/png", "image/webp"]
    )
    max_question_length: int = Field(default=500, gt=0)

    # Vision AI provider configuration (Google Gemini Developer API)
    ai_provider_enabled: bool = False
    ai_request_timeout_seconds: float = Field(default=30.0, gt=0)
    gemini_api_key: SecretStr | None = None
    gemini_model: str = "gemini-3.8-flash"
    gemini_api_base_url: str = "https://generativelanguage.googleapis.com/v1beta"
    gemini_thinking_level: Literal["low", "medium", "high"] | None = "low"
    gemini_max_output_tokens: int = Field(default=1024, gt=0)
    gemini_temperature: float = Field(default=0.3, ge=0.0, le=2.0)

    model_config = SettingsConfigDict(
        env_file=BACKEND_DIR / ".env",
        env_file_encoding="utf-8",
        case_sensitive=False,
        extra="ignore",
    )

    @property
    def docs_enabled(self) -> bool:
        """Enable interactive API docs in development or when debug mode is active."""
        return self.debug or self.environment.lower() == "development"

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
