"""In-memory AI rate limiter, duplicate-request guard, and concurrency semaphore.

Note: This limiter stores counters and semaphores in process memory and is
suitable ONLY for a single backend instance / single Uvicorn worker.
Multi-instance deployments require a distributed store (e.g., Redis).
"""

import asyncio
import hashlib
import logging
import math
import time
from collections import deque
from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager

from app.core.exceptions import AIProviderUnavailableError, RateLimitExceededError
from app.services.image_validation import ValidatedImage

logger = logging.getLogger("et_smartglass.rate_limiter")


def build_request_fingerprint(
    *,
    operation: str,
    image: ValidatedImage,
    detail_or_question: str,
    language: str,
) -> str:
    """Create a deterministic SHA-256 fingerprint for deduplicating rapid retries."""
    hasher = hashlib.sha256()
    hasher.update(operation.encode("utf-8"))
    hasher.update(b"\x00")
    hasher.update(image.content)
    hasher.update(b"\x00")
    hasher.update(detail_or_question.encode("utf-8"))
    hasher.update(b"\x00")
    hasher.update(language.encode("utf-8"))
    return hasher.hexdigest()


class InMemoryAIRateLimiter:
    """Single-instance sliding-window RPM/RPD limiter, duplicate guard, and semaphore."""

    def __init__(
        self,
        *,
        enabled: bool = True,
        per_minute: int = 5,
        per_day: int = 20,
        duplicate_window_seconds: float = 5.0,
        max_concurrent_requests: int = 2,
        concurrency_wait_seconds: float = 2.0,
        clock: Callable[[], float] | None = None,
    ) -> None:
        self._enabled = enabled
        self._per_minute = per_minute
        self._per_day = per_day
        self._duplicate_window = duplicate_window_seconds
        self._max_concurrent = max_concurrent_requests
        self._concurrency_wait = concurrency_wait_seconds
        self._clock = clock or time.monotonic

        self._lock = asyncio.Lock()
        self._semaphore = asyncio.Semaphore(max_concurrent_requests)
        self._minute_timestamps: deque[float] = deque()
        self._day_timestamps: deque[float] = deque()
        self._in_flight: set[str] = set()
        self._recent_fingerprints: dict[str, float] = {}

    def _prune(self, now: float) -> None:
        """Drop expired sliding-window timestamps and duplicate fingerprints."""
        while self._minute_timestamps and (now - self._minute_timestamps[0]) >= 60.0:
            self._minute_timestamps.popleft()
        while self._day_timestamps and (now - self._day_timestamps[0]) >= 86400.0:
            self._day_timestamps.popleft()
        if self._duplicate_window > 0:
            expired = [
                fp
                for fp, ts in self._recent_fingerprints.items()
                if (now - ts) >= self._duplicate_window
            ]
            for fp in expired:
                del self._recent_fingerprints[fp]

    @asynccontextmanager
    async def limit(self, fingerprint: str) -> AsyncIterator[None]:
        """Enforce duplicate, concurrency, per-minute, and per-day protections."""
        if not self._enabled:
            yield
            return

        # Step 1: Reject duplicate / rapid retry requests before waiting on concurrency.
        async with self._lock:
            now = self._clock()
            self._prune(now)
            if self._duplicate_window > 0:
                if fingerprint in self._in_flight:
                    raise RateLimitExceededError(
                        limit_type="duplicate_request",
                        retry_after_seconds=math.ceil(self._duplicate_window),
                        message=(
                            "An identical AI request is already being processed. "
                            "Please wait a moment."
                        ),
                    )
                last_ts = self._recent_fingerprints.get(fingerprint)
                if last_ts is not None:
                    remaining = max(1, math.ceil(self._duplicate_window - (now - last_ts)))
                    raise RateLimitExceededError(
                        limit_type="duplicate_request",
                        retry_after_seconds=remaining,
                        message=(
                            "Duplicate or rapid retry request blocked. "
                            "Please wait briefly before retrying."
                        ),
                    )
            self._in_flight.add(fingerprint)

        acquired = False
        try:
            # Step 2: Acquire bounded concurrency slot before consuming RPM/RPD quota.
            try:
                await asyncio.wait_for(
                    self._semaphore.acquire(),
                    timeout=self._concurrency_wait,
                )
                acquired = True
            except TimeoutError as exc:
                logger.warning(
                    "AI concurrency limit reached max_concurrent=%d",
                    self._max_concurrent,
                )
                raise AIProviderUnavailableError(
                    message=(
                        "The AI service is currently busy processing other requests. "
                        "Please try again shortly."
                    ),
                    details={"limit_type": "concurrency"},
                    headers={"Retry-After": "2"},
                ) from exc

            # Step 3: Check and record RPM / RPD quotas atomically.
            async with self._lock:
                now = self._clock()
                self._prune(now)

                if len(self._minute_timestamps) >= self._per_minute:
                    retry_after = max(
                        1, math.ceil(60.0 - (now - self._minute_timestamps[0]))
                    )
                    logger.warning(
                        "AI per-minute rate limit exceeded limit=%d",
                        self._per_minute,
                    )
                    raise RateLimitExceededError(
                        limit_type="per_minute",
                        retry_after_seconds=retry_after,
                    )

                if len(self._day_timestamps) >= self._per_day:
                    retry_after = max(
                        1, math.ceil(86400.0 - (now - self._day_timestamps[0]))
                    )
                    logger.warning(
                        "AI daily rate limit exceeded limit=%d",
                        self._per_day,
                    )
                    raise RateLimitExceededError(
                        limit_type="per_day",
                        retry_after_seconds=retry_after,
                        message=(
                            "Daily AI request limit reached. Please try again later."
                        ),
                    )

                self._minute_timestamps.append(now)
                self._day_timestamps.append(now)

            yield
        finally:
            if acquired:
                self._semaphore.release()
            async with self._lock:
                self._in_flight.discard(fingerprint)
                if self._duplicate_window > 0:
                    self._recent_fingerprints[fingerprint] = self._clock()
