"""Request correlation ID context and middleware."""

import logging
import re
import time
import uuid
from contextvars import ContextVar

from fastapi import Request
from fastapi.responses import JSONResponse
from starlette.middleware.base import BaseHTTPMiddleware, RequestResponseEndpoint
from starlette.responses import Response

from app.schemas.error import ErrorDetail, ErrorResponse

logger = logging.getLogger("et_smartglass.http")

REQUEST_ID_HEADER = "X-Request-ID"
_SAFE_REQUEST_ID_RE = re.compile(r"^[A-Za-z0-9._-]{1,64}$")

request_id_ctx: ContextVar[str] = ContextVar("request_id", default="")


def generate_request_id() -> str:
    """Create a unique correlation identifier for an HTTP request."""
    return f"req-{uuid.uuid4()}"


def sanitize_request_id(raw_value: str | None) -> str:
    """Use caller's request ID if safe, otherwise generate a fresh identifier."""
    if raw_value:
        candidate = raw_value.strip()
        if _SAFE_REQUEST_ID_RE.match(candidate):
            return candidate
    return generate_request_id()


def get_request_id(request: Request | None = None) -> str:
    """Return the active request ID from request state, context, or generate one."""
    if request is not None:
        state_id = getattr(request.state, "request_id", None)
        if isinstance(state_id, str) and state_id:
            return state_id
    ctx_id = request_id_ctx.get()
    if ctx_id:
        return ctx_id
    return generate_request_id()


class RequestContextMiddleware(BaseHTTPMiddleware):
    """Attach a unique request ID to every request, log entry/exit, and echo header."""

    async def dispatch(
        self, request: Request, call_next: RequestResponseEndpoint
    ) -> Response:
        req_id = sanitize_request_id(request.headers.get(REQUEST_ID_HEADER))
        request.state.request_id = req_id
        token = request_id_ctx.set(req_id)
        started = time.perf_counter()

        try:
            response = await call_next(request)
        except Exception as exc:
            elapsed_ms = int((time.perf_counter() - started) * 1000)
            logger.exception(
                "Unhandled error during %s %s request_id=%s duration_ms=%d error=%s",
                request.method,
                request.url.path,
                req_id,
                elapsed_ms,
                type(exc).__name__,
            )
            body = ErrorResponse(
                error=ErrorDetail(
                    code="INTERNAL_SERVER_ERROR",
                    message="An unexpected server error occurred. Please try again later.",
                    details=None,
                ),
                request_id=req_id,
            )
            return JSONResponse(
                status_code=500,
                content=body.model_dump(),
                headers={REQUEST_ID_HEADER: req_id},
            )
        else:
            elapsed_ms = int((time.perf_counter() - started) * 1000)
            response.headers[REQUEST_ID_HEADER] = req_id
            logger.info(
                "%s %s status=%d request_id=%s duration_ms=%d",
                request.method,
                request.url.path,
                response.status_code,
                req_id,
                elapsed_ms,
            )
            return response
        finally:
            request_id_ctx.reset(token)
