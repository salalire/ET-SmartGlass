"""FastAPI application entrypoint and factory."""

from fastapi import FastAPI

from app.api.routes import api_router
from app.core.config import Settings, get_settings
from app.core.exceptions import register_exception_handlers
from app.core.middleware import RequestContextMiddleware


def create_app(settings: Settings | None = None) -> FastAPI:
    """Create and configure the FastAPI application instance."""
    app_settings = settings or get_settings()
    docs_enabled = app_settings.docs_enabled

    application = FastAPI(
        title=app_settings.project_name,
        description=app_settings.app_description,
        version=app_settings.app_version,
        debug=app_settings.debug,
        docs_url="/docs" if docs_enabled else None,
        redoc_url="/redoc" if docs_enabled else None,
        openapi_url="/openapi.json" if docs_enabled else None,
    )

    application.add_middleware(RequestContextMiddleware)
    register_exception_handlers(application)
    application.include_router(api_router, prefix=app_settings.api_prefix)
    if settings is not None:
        application.dependency_overrides[get_settings] = lambda: app_settings
    return application


app = create_app()
