"""Standardized API error response schemas."""

from typing import Any, Literal

from pydantic import BaseModel


class ErrorDetail(BaseModel):
    """Machine-readable error detail payload."""

    code: str
    message: str
    details: dict[str, Any] | list[Any] | None = None


class ErrorResponse(BaseModel):
    """Uniform error envelope returned by all 4xx and 5xx API responses."""

    status: Literal["error"] = "error"
    error: ErrorDetail
    request_id: str
