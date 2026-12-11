"""Centralized application settings loaded from environment variables."""

from functools import lru_cache
from pathlib import Path

from pydantic import Field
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

    # AI provider abstraction settings (no external provider enabled in Phase 2.2)
    ai_provider_enabled: bool = False
    ai_request_timeout_seconds: float = Field(default=30.0, gt=0)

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


@lru_cache
def get_settings() -> Settings:
    """Return a cached Settings instance."""
    return Settings()
