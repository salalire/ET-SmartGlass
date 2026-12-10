"""Health check response schema."""

from pydantic import BaseModel


class HealthResponse(BaseModel):
    """Standardized response payload for the health check endpoint."""

    status: str
    application: str
    version: str
