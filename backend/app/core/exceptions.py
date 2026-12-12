"""Application exceptions and centralized FastAPI error handlers."""

import logging
from enum import Enum
from typing import Any

from fastapi import FastAPI, Request, status
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

from app.core.middleware import REQUEST_ID_HEADER, get_request_id
from app.schemas.error import ErrorDetail, ErrorResponse

logger = logging.getLogger("et_smartglass.errors")


class ErrorCode(str, Enum):
    """Standardized error codes matching docs/api/ERROR_HANDLING.md."""

    INVALID_REQUEST = "INVALID_REQUEST"
    MISSING_IMAGE = "MISSING_IMAGE"
    EMPTY_QUESTION = "EMPTY_QUESTION"
    INVALID_QUESTION = "INVALID_QUESTION"
    INVALID_IMAGE_DATA = "INVALID_IMAGE_DATA"
    UNSUPPORTED_IMAGE_FORMAT = "UNSUPPORTED_IMAGE_FORMAT"
    IMAGE_TOO_LARGE = "IMAGE_TOO_LARGE"
    RATE_LIMIT_EXCEEDED = "RATE_LIMIT_EXCEEDED"
    AI_PROVIDER_UNAVAILABLE = "AI_PROVIDER_UNAVAILABLE"
    REQUEST_TIMEOUT = "REQUEST_TIMEOUT"
    INTERNAL_SERVER_ERROR = "INTERNAL_SERVER_ERROR"


class AppError(Exception):
    """Base domain exception converted cleanly into a standardized JSON error."""

    def __init__(
        self,
        *,
        status_code: int,
        code: ErrorCode,
        message: str,
        details: dict[str, Any] | list[Any] | None = None,
        headers: dict[str, str] | None = None,
    ) -> None:
        super().__init__(message)
        self.status_code = status_code
        self.code = code
        self.message = message
        self.details = details
        self.headers = headers or {}


class InvalidRequestError(AppError):
    """Raised when request parameters or fields are invalid."""

    def __init__(
        self,
        message: str = "Invalid request parameters provided.",
        details: dict[str, Any] | list[Any] | None = None,
    ) -> None:
        super().__init__(
            status_code=status.HTTP_400_BAD_REQUEST,
            code=ErrorCode.INVALID_REQUEST,
            message=message,
            details=details,
        )


class MissingImageError(AppError):
    """Raised when the required image file is missing or empty."""

    def __init__(
        self,
        message: str = "An image file is required for this request.",
        details: dict[str, Any] | None = None,
    ) -> None:
        super().__init__(
            status_code=status.HTTP_400_BAD_REQUEST,
            code=ErrorCode.MISSING_IMAGE,
            message=message,
            details=details or {"field": "image"},
        )


class EmptyQuestionError(AppError):
    """Raised when the required question field is missing or blank."""

    def __init__(
        self,
        message: str = "Please provide a question about the image.",
        details: dict[str, Any] | None = None,
    ) -> None:
        super().__init__(
            status_code=status.HTTP_400_BAD_REQUEST,
            code=ErrorCode.EMPTY_QUESTION,
            message=message,
            details=details or {"field": "question"},
        )


class InvalidQuestionError(AppError):
    """Raised when the question fails length or content validation."""

    def __init__(
        self,
        message: str = "The provided question is invalid.",
        details: dict[str, Any] | None = None,
    ) -> None:
        super().__init__(
            status_code=status.HTTP_400_BAD_REQUEST,
            code=ErrorCode.INVALID_QUESTION,
            message=message,
            details=details,
        )


class InvalidImageDataError(AppError):
    """Raised when uploaded image bytes are corrupted or unreadable."""

    def __init__(
        self,
        message: str = (
            "The uploaded image appears corrupted and could not be processed. "
            "Please capture a new photo."
        ),
        details: dict[str, Any] | None = None,
    ) -> None:
        super().__init__(
            status_code=status.HTTP_400_BAD_REQUEST,
            code=ErrorCode.INVALID_IMAGE_DATA,
            message=message,
            details=details,
        )


class UnsupportedImageFormatError(AppError):
    """Raised when image MIME type or binary signature is unsupported."""

    def __init__(
        self,
        message: str = (
            "The uploaded image format is not supported. "
            "Please use JPEG, PNG, or WEBP."
        ),
        details: dict[str, Any] | None = None,
    ) -> None:
        super().__init__(
            status_code=status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
            code=ErrorCode.UNSUPPORTED_IMAGE_FORMAT,
            message=message,
            details=details,
        )


class ImageTooLargeError(AppError):
    """Raised when uploaded image size exceeds the configured limit."""

    def __init__(
        self,
        max_size_bytes: int,
        message: str | None = None,
    ) -> None:
        max_mb = round(max_size_bytes / (1024 * 1024), 2)
        resolved_msg = message or (
            f"The uploaded image exceeds the maximum allowed size of {max_mb:g} MB."
        )
        super().__init__(
            status_code=status.HTTP_413_CONTENT_TOO_LARGE,
            code=ErrorCode.IMAGE_TOO_LARGE,
            message=resolved_msg,
            details={"max_size_bytes": max_size_bytes},
        )


class RateLimitExceededError(AppError):
    """Raised when AI rate limits or duplicate-request protections trigger."""

    def __init__(
        self,
        *,
        limit_type: str,
        retry_after_seconds: int,
        message: str = "Too many AI requests. Please wait a moment and try again.",
    ) -> None:
        retry_after = max(1, retry_after_seconds)
        super().__init__(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            code=ErrorCode.RATE_LIMIT_EXCEEDED,
            message=message,
            details={
                "limit_type": limit_type,
                "retry_after_seconds": retry_after,
            },
            headers={"Retry-After": str(retry_after)},
        )


class AIProviderUnavailableError(AppError):
    """Raised when no Vision AI provider is configured or upstream is unavailable."""

    def __init__(
        self,
        message: str = (
            "The AI service is temporarily unavailable. Please try again shortly."
        ),
        details: dict[str, Any] | None = None,
        headers: dict[str, str] | None = None,
    ) -> None:
        super().__init__(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            code=ErrorCode.AI_PROVIDER_UNAVAILABLE,
            message=message,
            details=details,
            headers=headers,
        )


class AIRequestTimeoutError(AppError):
    """Raised when Vision AI processing exceeds the configured timeout."""

    def __init__(
        self,
        message: str = (
            "The request timed out while processing your image. Please try again."
        ),
        details: dict[str, Any] | None = None,
    ) -> None:
        super().__init__(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            code=ErrorCode.REQUEST_TIMEOUT,
            message=message,
            details=details,
        )


def build_error_response(
    *,
    request: Request,
    status_code: int,
    code: ErrorCode,
    message: str,
    details: dict[str, Any] | list[Any] | None = None,
    extra_headers: dict[str, str] | None = None,
) -> JSONResponse:
    """Build a standardized JSON error response with X-Request-ID header."""
    request_id = get_request_id(request)
    body = ErrorResponse(
        error=ErrorDetail(code=code.value, message=message, details=details),
        request_id=request_id,
    )
    headers = {REQUEST_ID_HEADER: request_id}
    if extra_headers:
        headers.update(extra_headers)
    return JSONResponse(
        status_code=status_code,
        content=body.model_dump(),
        headers=headers,
    )


def _classify_validation_error(
    exc: RequestValidationError,
) -> tuple[ErrorCode, str, dict[str, Any] | None]:
    """Map FastAPI/Pydantic validation errors to standardized ErrorCode values."""
    errors = exc.errors()
    if not errors:
        return ErrorCode.INVALID_REQUEST, "Invalid request parameters provided.", None

    first = errors[0]
    loc = [str(part) for part in first.get("loc", ())]
    err_type = str(first.get("type", ""))
    field = loc[-1] if loc else None

    if "image" in loc and err_type == "missing":
        return (
            ErrorCode.MISSING_IMAGE,
            "An image file is required for this request.",
            {"field": "image"},
        )

    if "question" in loc:
        if err_type == "missing":
            return (
                ErrorCode.EMPTY_QUESTION,
                "Please provide a question about the image.",
                {"field": "question"},
            )
        return (
            ErrorCode.INVALID_QUESTION,
            "The provided question is invalid.",
            {"field": "question"},
        )

    safe_details: dict[str, Any] | None = None
    if field and field != "body":
        safe_details = {"field": field, "reason": str(first.get("msg", "Invalid value"))}
    return ErrorCode.INVALID_REQUEST, "Invalid request parameters provided.", safe_details


def register_exception_handlers(app: FastAPI) -> None:
    """Register uniform exception handlers across the FastAPI application."""

    @app.exception_handler(AppError)
    async def handle_app_error(request: Request, exc: AppError) -> JSONResponse:
        req_id = get_request_id(request)
        logger.warning(
            "API error code=%s status=%d request_id=%s message=%s",
            exc.code.value,
            exc.status_code,
            req_id,
            exc.message,
        )
        return build_error_response(
            request=request,
            status_code=exc.status_code,
            code=exc.code,
            message=exc.message,
            details=exc.details,
            extra_headers=exc.headers,
        )

    @app.exception_handler(RequestValidationError)
    async def handle_validation_error(
        request: Request, exc: RequestValidationError
    ) -> JSONResponse:
        req_id = get_request_id(request)
        code, message, details = _classify_validation_error(exc)
        logger.warning(
            "Validation error code=%s request_id=%s details=%s",
            code.value,
            req_id,
            details,
        )
        return build_error_response(
            request=request,
            status_code=status.HTTP_400_BAD_REQUEST,
            code=code,
            message=message,
            details=details,
        )

    @app.exception_handler(StarletteHTTPException)
    async def handle_http_exception(
        request: Request, exc: StarletteHTTPException
    ) -> JSONResponse:
        req_id = get_request_id(request)
        code = (
            ErrorCode.INTERNAL_SERVER_ERROR
            if exc.status_code >= 500
            else ErrorCode.INVALID_REQUEST
        )
        message = (
            "An unexpected server error occurred. Please try again later."
            if exc.status_code >= 500
            else str(exc.detail)
        )
        logger.warning(
            "HTTP exception status=%d code=%s request_id=%s",
            exc.status_code,
            code.value,
            req_id,
        )
        return build_error_response(
            request=request,
            status_code=exc.status_code,
            code=code,
            message=message,
            details=None,
        )

    @app.exception_handler(Exception)
    async def handle_unexpected_exception(
        request: Request, exc: Exception
    ) -> JSONResponse:
        req_id = get_request_id(request)
        logger.exception(
            "Unhandled server exception request_id=%s error=%s",
            req_id,
            type(exc).__name__,
        )
        return build_error_response(
            request=request,
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            code=ErrorCode.INTERNAL_SERVER_ERROR,
            message="An unexpected server error occurred. Please try again later.",
            details=None,
        )
