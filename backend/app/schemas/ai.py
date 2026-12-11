"""Pydantic schemas for AI Vision endpoints."""

from enum import Enum
from typing import Any, Literal

from pydantic import BaseModel, Field

from app.schemas.error import ErrorResponse


class DetailLevel(str, Enum):
    """Supported detail levels for scene description responses."""

    CONCISE = "concise"
    DETAILED = "detailed"


class DescribeResponse(BaseModel):
    """Success response schema for POST /api/v1/ai/describe."""

    status: Literal["success"] = "success"
    description: str
    processing_time_ms: int = Field(ge=0)


class AskResponse(BaseModel):
    """Success response schema for POST /api/v1/ai/ask."""

    status: Literal["success"] = "success"
    answer: str
    processing_time_ms: int = Field(ge=0)


AI_ERROR_RESPONSES: dict[int | str, dict[str, Any]] = {
    400: {"model": ErrorResponse, "description": "Invalid request, image, or question."},
    413: {"model": ErrorResponse, "description": "Uploaded image exceeds size limit."},
    415: {"model": ErrorResponse, "description": "Unsupported image media type."},
    500: {"model": ErrorResponse, "description": "Unexpected internal server error."},
    503: {"model": ErrorResponse, "description": "Vision AI provider unavailable."},
    504: {"model": ErrorResponse, "description": "Vision AI request timed out."},
}
