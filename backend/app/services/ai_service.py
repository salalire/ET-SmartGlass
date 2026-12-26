"""Provider-independent Vision AI service abstraction."""

import asyncio
import logging
import time
from abc import ABC, abstractmethod

import httpx
from fastapi import Depends, Request

from app.core.config import Settings, get_settings
from app.core.exceptions import (
    AIProviderUnavailableError,
    AIRequestTimeoutError,
    AppError,
)
from app.schemas.ai import AskResponse, DescribeResponse, DetailLevel
from app.services.image_validation import ValidatedImage
from app.services.rate_limiter import (
    InMemoryAIRateLimiter,
    build_request_fingerprint,
)

logger = logging.getLogger("et_smartglass.ai")
_FINGERPRINT_OFFLOAD_MIN_BYTES = 1024 * 1024


class VisionAIProvider(ABC):
    """Abstract interface decoupling API business logic from specific AI providers."""

    @abstractmethod
    async def describe_scene(
        self,
        image: ValidatedImage,
        *,
        detail_level: DetailLevel,
        language: str,
    ) -> str:
        """Return a concise description of the scene shown in the image."""

    @abstractmethod
    async def answer_question(
        self,
        image: ValidatedImage,
        *,
        question: str,
        language: str,
    ) -> str:
        """Return an answer to the user's question grounded in the image."""


class UnconfiguredVisionAIProvider(VisionAIProvider):
    """Default provider used until an external Vision AI provider is configured."""

    async def describe_scene(
        self,
        image: ValidatedImage,
        *,
        detail_level: DetailLevel,
        language: str,
    ) -> str:
        raise AIProviderUnavailableError()

    async def answer_question(
        self,
        image: ValidatedImage,
        *,
        question: str,
        language: str,
    ) -> str:
        raise AIProviderUnavailableError()


class VisionAIService:
    """Orchestrates Vision AI calls with rate limits, timeouts, timing, and error safety."""

    def __init__(
        self,
        *,
        provider: VisionAIProvider,
        timeout_seconds: float,
        rate_limiter: InMemoryAIRateLimiter | None = None,
    ) -> None:
        self._provider = provider
        self._timeout_seconds = timeout_seconds
        self._rate_limiter = rate_limiter

    async def _compute_fingerprint(
        self,
        *,
        operation: str,
        image: ValidatedImage,
        detail_or_question: str,
        language: str,
    ) -> str:
        """Compute request SHA-256 fingerprint, offloading large buffers (GIL-free)."""
        if image.size_bytes >= _FINGERPRINT_OFFLOAD_MIN_BYTES:
            return await asyncio.to_thread(
                build_request_fingerprint,
                operation=operation,
                image=image,
                detail_or_question=detail_or_question,
                language=language,
            )
        return build_request_fingerprint(
            operation=operation,
            image=image,
            detail_or_question=detail_or_question,
            language=language,
        )

    async def describe_scene(
        self,
        image: ValidatedImage,
        *,
        detail_level: DetailLevel,
        language: str,
    ) -> DescribeResponse:
        """Generate a scene description via the configured Vision AI provider."""
        fingerprint = await self._compute_fingerprint(
            operation="describe",
            image=image,
            detail_or_question=detail_level.value,
            language=language,
        )
        started = time.perf_counter()
        text = await self._run_guarded(
            fingerprint=fingerprint,
            coro_factory=lambda: self._provider.describe_scene(
                image,
                detail_level=detail_level,
                language=language,
            ),
        )
        elapsed_ms = int((time.perf_counter() - started) * 1000)
        logger.info(
            "AI describe completed image_bytes=%d processing_time_ms=%d",
            image.size_bytes,
            elapsed_ms,
        )
        return DescribeResponse(
            description=text,
            processing_time_ms=elapsed_ms,
        )

    async def answer_question(
        self,
        image: ValidatedImage,
        *,
        question: str,
        language: str,
    ) -> AskResponse:
        """Answer an image-based question via the configured Vision AI provider."""
        fingerprint = await self._compute_fingerprint(
            operation="ask",
            image=image,
            detail_or_question=question,
            language=language,
        )
        started = time.perf_counter()
        text = await self._run_guarded(
            fingerprint=fingerprint,
            coro_factory=lambda: self._provider.answer_question(
                image,
                question=question,
                language=language,
            ),
        )
        elapsed_ms = int((time.perf_counter() - started) * 1000)
        logger.info(
            "AI ask completed image_bytes=%d processing_time_ms=%d",
            image.size_bytes,
            elapsed_ms,
        )
        return AskResponse(
            answer=text,
            processing_time_ms=elapsed_ms,
        )

    async def _run_guarded(self, *, fingerprint: str, coro_factory) -> str:
        """Apply rate/concurrency guards when configured and run provider call."""
        if self._rate_limiter is None:
            return await self._execute_with_timeout(coro_factory())

        async with self._rate_limiter.limit(fingerprint):
            return await self._execute_with_timeout(coro_factory())

    async def _execute_with_timeout(self, coro) -> str:
        """Execute a provider coroutine with timeout and safe error normalization."""
        try:
            raw_text = await asyncio.wait_for(coro, timeout=self._timeout_seconds)
        except TimeoutError as exc:
            logger.warning(
                "Vision AI provider request timed out after %.1fs",
                self._timeout_seconds,
            )
            raise AIRequestTimeoutError() from exc
        except AppError:
            raise
        except Exception as exc:
            # Never expose raw provider exceptions or internals to clients.
            logger.exception("Vision AI provider call failed: %s", type(exc).__name__)
            raise AIProviderUnavailableError() from exc

        cleaned = raw_text.strip() if isinstance(raw_text, str) else ""
        if not cleaned:
            logger.warning("Vision AI provider returned an empty response")
            raise AIProviderUnavailableError()
        return cleaned


def get_ai_provider(
    request: Request,
    settings: Settings = Depends(get_settings),
) -> VisionAIProvider:
    """Resolve the active VisionAIProvider based on backend settings."""
    if not settings.ai_provider_enabled:
        return UnconfiguredVisionAIProvider()

    if not settings.has_gemini_credentials or settings.gemini_api_key is None:
        logger.warning(
            "AI provider is enabled but GEMINI_API_KEY is missing or empty."
        )
        return UnconfiguredVisionAIProvider()

    http_client = getattr(request.app.state, "http_client", None)
    if not isinstance(http_client, httpx.AsyncClient):
        logger.error("Shared HTTPX client is not initialized on app.state.")
        return UnconfiguredVisionAIProvider()

    from app.services.providers.gemini_provider import GeminiVisionAIProvider

    return GeminiVisionAIProvider(
        http_client=http_client,
        api_key=settings.gemini_api_key,
        model=settings.gemini_model,
        base_url=settings.gemini_api_base_url,
        thinking_level=settings.gemini_thinking_level,
        max_output_tokens=settings.gemini_max_output_tokens,
        temperature=settings.gemini_temperature,
    )


def get_ai_rate_limiter(
    request: Request,
    settings: Settings = Depends(get_settings),
) -> InMemoryAIRateLimiter:
    """Return the app-scoped in-memory AI rate limiter."""
    limiter = getattr(request.app.state, "ai_rate_limiter", None)
    if isinstance(limiter, InMemoryAIRateLimiter):
        return limiter
    limiter = InMemoryAIRateLimiter(
        enabled=settings.ai_rate_limit_enabled,
        per_minute=settings.ai_rate_limit_per_minute,
        per_day=settings.ai_rate_limit_per_day,
        duplicate_window_seconds=settings.ai_duplicate_window_seconds,
        max_concurrent_requests=settings.ai_max_concurrent_requests,
        concurrency_wait_seconds=settings.ai_concurrency_wait_seconds,
    )
    request.app.state.ai_rate_limiter = limiter
    return limiter


def get_ai_service(
    settings: Settings = Depends(get_settings),
    provider: VisionAIProvider = Depends(get_ai_provider),
    rate_limiter: InMemoryAIRateLimiter = Depends(get_ai_rate_limiter),
) -> VisionAIService:
    """Build VisionAIService for dependency injection in FastAPI routes."""
    return VisionAIService(
        provider=provider,
        timeout_seconds=settings.ai_request_timeout_seconds,
        rate_limiter=rate_limiter,
    )
