"""FastAPI application entrypoint, HTTP client lifecycle, and factory."""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

import httpx
from fastapi import FastAPI

from app.api.routes import api_router
from app.core.config import Settings, get_settings
from app.core.exceptions import register_exception_handlers
from app.core.middleware import RequestBodySizeLimitMiddleware, RequestContextMiddleware
from app.services.rate_limiter import InMemoryAIRateLimiter


@asynccontextmanager
async def lifespan(application: FastAPI) -> AsyncIterator[None]:
    """Initialize and cleanly close the shared async HTTPX client."""
    app_settings: Settings = application.state.settings
    timeout = httpx.Timeout(
        connect=min(10.0, app_settings.ai_request_timeout_seconds),
        read=app_settings.ai_request_timeout_seconds,
        write=app_settings.ai_request_timeout_seconds,
        pool=min(10.0, app_settings.ai_request_timeout_seconds),
    )
    async with httpx.AsyncClient(timeout=timeout) as http_client:
        application.state.http_client = http_client
        yield


def create_app(settings: Settings | None = None) -> FastAPI:
    """Create and configure the FastAPI application instance."""
    app_settings = settings or get_settings()
    docs_enabled = app_settings.docs_enabled

    application = FastAPI(
        title=app_settings.project_name,
        description=app_settings.app_description,
        version=app_settings.app_version,
        debug=app_settings.effective_debug,
        docs_url="/docs" if docs_enabled else None,
        redoc_url="/redoc" if docs_enabled else None,
        openapi_url="/openapi.json" if docs_enabled else None,
        lifespan=lifespan,
    )
    application.state.settings = app_settings
    application.state.ai_rate_limiter = InMemoryAIRateLimiter(
        enabled=app_settings.ai_rate_limit_enabled,
        per_minute=app_settings.ai_rate_limit_per_minute,
        per_day=app_settings.ai_rate_limit_per_day,
        duplicate_window_seconds=app_settings.ai_duplicate_window_seconds,
        max_concurrent_requests=app_settings.ai_max_concurrent_requests,
        concurrency_wait_seconds=app_settings.ai_concurrency_wait_seconds,
    )

    # Inner middleware runs after RequestContextMiddleware and before multipart parsing.
    application.add_middleware(
        RequestBodySizeLimitMiddleware,
        max_image_size_bytes=app_settings.max_image_size_bytes,
        multipart_overhead_bytes=app_settings.multipart_overhead_bytes,
        protected_path_prefix=app_settings.api_prefix,
    )
    application.add_middleware(RequestContextMiddleware)
    register_exception_handlers(application)
    application.include_router(api_router, prefix=app_settings.api_prefix)
    if settings is not None:
        application.dependency_overrides[get_settings] = lambda: app_settings
    return application


app = create_app()
