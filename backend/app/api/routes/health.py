"""Health check endpoint for verifying backend availability."""

from fastapi import APIRouter, Depends

from app.core.config import Settings, get_settings
from app.schemas.health import HealthResponse

router = APIRouter(tags=["Health"])


@router.get(
    "/health",
    response_model=HealthResponse,
    summary="Health Check",
    description="Verify that the ET-SmartGlass FastAPI application is running.",
)
async def health_check(
    settings: Settings = Depends(get_settings),
) -> HealthResponse:
    """Return service health status without external dependencies."""
    return HealthResponse(
        status="healthy",
        application=settings.app_name,
        version=settings.app_version,
    )
