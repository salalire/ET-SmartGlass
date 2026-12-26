"""Request correlation ID context and ASGI body-size guard middleware."""

import logging
import re
import time
import uuid
from collections import deque
from contextvars import ContextVar

from fastapi import Request
from fastapi.responses import JSONResponse
from starlette.middleware.base import BaseHTTPMiddleware, RequestResponseEndpoint
from starlette.responses import Response
from starlette.types import ASGIApp, Message, Receive, Scope, Send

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


class _StreamLimitExceededError(Exception):
    """Internal signal raised when a streamed body exceeds max allowed bytes."""


class RequestBodySizeLimitMiddleware:
    """Pure ASGI guard rejecting oversized AI uploads before multipart parsing."""

    def __init__(
        self,
        app: ASGIApp,
        *,
        max_image_size_bytes: int,
        multipart_overhead_bytes: int,
        protected_path_prefix: str,
    ) -> None:
        self.app = app
        self._max_image_size_bytes = max_image_size_bytes
        self._max_body_bytes = max_image_size_bytes + multipart_overhead_bytes
        prefix = protected_path_prefix.rstrip("/")
        self._ai_prefix = f"{prefix}/ai/"

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope.get("type") != "http":
            await self.app(scope, receive, send)
            return

        method = str(scope.get("method", "")).upper()
        path = str(scope.get("path", ""))
        if method != "POST" or not path.startswith(self._ai_prefix):
            await self.app(scope, receive, send)
            return

        content_length = self._parse_content_length(scope)
        if content_length == -1:
            await self._send_error(
                scope,
                receive,
                send,
                status_code=400,
                code="INVALID_REQUEST",
                message="Invalid Content-Length header.",
                details={"header": "Content-Length"},
            )
            return

        if content_length is not None:
            if content_length > self._max_body_bytes:
                logger.warning(
                    "Rejected oversized request via Content-Length=%d limit=%d request_id=%s",
                    content_length,
                    self._max_body_bytes,
                    get_request_id(),
                )
                await self._send_too_large(scope, receive, send)
                return

            # Stream Content-Length requests directly without retaining an extra
            # multi-MB deque buffer while still enforcing byte limits on receive.
            bytes_received = 0
            response_started = False
            limit_exceeded = False

            async def tracked_send(message: Message) -> None:
                nonlocal response_started
                if limit_exceeded:
                    return
                if message.get("type") == "http.response.start":
                    response_started = True
                await send(message)

            async def guarded_receive() -> Message:
                nonlocal bytes_received, limit_exceeded
                message = await receive()
                if message.get("type") == "http.request":
                    bytes_received += len(message.get("body", b""))
                    if bytes_received > self._max_body_bytes:
                        limit_exceeded = True
                        logger.warning(
                            "Rejected oversized request exceeding declared Content-Length bytes=%d limit=%d request_id=%s",
                            bytes_received,
                            self._max_body_bytes,
                            get_request_id(),
                        )
                        raise _StreamLimitExceededError()
                return message

            try:
                await self.app(scope, guarded_receive, tracked_send)
            except _StreamLimitExceededError:
                pass
            if limit_exceeded and not response_started:
                await self._send_too_large(scope, receive, send)
            return

        buffered_messages: deque[Message] = deque()
        bytes_received = 0

        while True:
            message = await receive()
            msg_type = message.get("type")
            if msg_type == "http.request":
                bytes_received += len(message.get("body", b""))
                if bytes_received > self._max_body_bytes:
                    logger.warning(
                        "Rejected oversized streamed request bytes=%d limit=%d request_id=%s",
                        bytes_received,
                        self._max_body_bytes,
                        get_request_id(),
                    )
                    await self._send_too_large(scope, receive, send)
                    return
                buffered_messages.append(message)
                if not message.get("more_body", False):
                    break
            else:
                buffered_messages.append(message)
                if msg_type == "http.disconnect":
                    break

        async def replay_receive() -> Message:
            if buffered_messages:
                return buffered_messages.popleft()
            return await receive()

        await self.app(scope, replay_receive, send)

    @staticmethod
    def _parse_content_length(scope: Scope) -> int | None:
        """Return parsed non-negative Content-Length, None if absent, or -1 if invalid."""
        for key, val in scope.get("headers", ()):
            if key.lower() == b"content-length":
                try:
                    parsed = int(val.decode("ascii").strip())
                except (UnicodeDecodeError, ValueError):
                    return -1
                return parsed if parsed >= 0 else -1
        return None

    async def _send_too_large(
        self, scope: Scope, receive: Receive, send: Send
    ) -> None:
        max_mb = round(self._max_image_size_bytes / (1024 * 1024), 2)
        await self._send_error(
            scope,
            receive,
            send,
            status_code=413,
            code="IMAGE_TOO_LARGE",
            message=(
                f"The uploaded image exceeds the maximum allowed size of {max_mb:g} MB."
            ),
            details={"max_size_bytes": self._max_image_size_bytes},
        )

    @staticmethod
    async def _send_error(
        scope: Scope,
        receive: Receive,
        send: Send,
        *,
        status_code: int,
        code: str,
        message: str,
        details: dict | None,
    ) -> None:
        req_id = get_request_id()
        response = JSONResponse(
            status_code=status_code,
            content=ErrorResponse(
                error=ErrorDetail(code=code, message=message, details=details),
                request_id=req_id,
            ).model_dump(),
            headers={REQUEST_ID_HEADER: req_id},
        )
        await response(scope, receive, send)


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
