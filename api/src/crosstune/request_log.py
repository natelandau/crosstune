"""One log line per API request, naming its caller, so abuse can be traced to an account, install, or IP."""

from __future__ import annotations

import logging
import time
from dataclasses import asdict, dataclass
from typing import TYPE_CHECKING

from starlette.requests import Request

from crosstune.body import API_PREFIX
from crosstune.client_version import client_version
from crosstune.client_versions import CLIENT_VERSION_USER_STATE_KEY
from crosstune.error_reports import RAILWAY_REQUEST_ID_HEADER, TRACE_ID_HEADER, trace_id_headers
from crosstune.errors import TooManyRequestsError, problem_response
from crosstune.geo import client_ip, request_country

if TYPE_CHECKING:
    from fastapi import FastAPI
    from starlette.responses import Response
    from starlette.types import ASGIApp, Message, Receive, Scope, Send

REQUEST_LOGGER = "crosstune.request"
INSTALL_ID_STATE_KEY = "install_id"
# Set by the 429 handler, so the request line names the limit that refused the request.
_REFUSAL_STATE_KEY = "limit_refusal"
_SERVER_ERROR = 500

logger = logging.getLogger(REQUEST_LOGGER)


@dataclass(frozen=True)
class CallerFields:
    """Who made a request, as far as the request shows."""

    user_id: str | None
    install_id: str | None
    client_ip: str | None
    country: str | None

    def as_log_extra(self) -> dict[str, str]:
        """Return the known fields, for a log record's `extra`.

        Returns:
            dict[str, str]: Each field with a value, by name.
        """
        return {name: value for name, value in asdict(self).items() if value is not None}


def caller_fields(request: Request) -> CallerFields:
    """Name the caller of a request, for any log line about it.

    Args:
        request: The request, after its route has run, so the account or install is known.

    Returns:
        CallerFields: The account or install, the client IP, and the country.
    """
    state: dict = request.scope.get("state", {})
    user_id = state.get(CLIENT_VERSION_USER_STATE_KEY)
    install_id = state.get(INSTALL_ID_STATE_KEY)
    return CallerFields(
        user_id=str(user_id) if user_id is not None else None,
        install_id=install_id,
        client_ip=client_ip(request),
        country=request_country(request),
    )


class RequestLog:
    """Log each `/v1/` request once its response ends, with its route, status, and caller.

    Plain ASGI rather than `BaseHTTPMiddleware`, which would buffer streamed bodies. Logs only
    the route's path template, never the query string or body, which can hold search text.
    """

    def __init__(self, app: ASGIApp) -> None:
        self._app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        """Pass the request on, then log it, also when the app raised."""
        if scope["type"] != "http" or not scope["path"].startswith(API_PREFIX):
            await self._app(scope, receive, send)
            return
        # Shared with the app below, so the route's account and install reach this middleware.
        scope.setdefault("state", {})
        status = _SERVER_ERROR
        started = time.perf_counter()

        async def send_with_status(message: Message) -> None:
            nonlocal status
            if message["type"] == "http.response.start":
                status = message["status"]
            await send(message)

        try:
            await self._app(scope, receive, send_with_status)
        finally:
            _log(scope, status=status, duration_ms=(time.perf_counter() - started) * 1000)


def _log(scope: Scope, *, status: int, duration_ms: float) -> None:
    request = Request(scope)
    route = scope.get("route")
    extra: dict[str, object] = {
        "method": request.method,
        "route": getattr(route, "path", "unmatched"),
        "status": status,
        "duration_ms": round(duration_ms, 1),
        **caller_fields(request).as_log_extra(),
    }
    client = client_version(request.headers)
    if client is not None:
        extra["platform"] = client.platform
        extra["client_version"] = client.text
    trace_id = trace_id_headers().get(TRACE_ID_HEADER)
    if trace_id is not None:
        extra["trace_id"] = trace_id
    railway_request_id = request.headers.get(RAILWAY_REQUEST_ID_HEADER)
    if railway_request_id:
        extra["railway_request_id"] = railway_request_id
    refusal = scope.get("state", {}).get(_REFUSAL_STATE_KEY)
    if refusal is not None:
        extra.update(refusal)
    # A refusal is a warning, so a search for warnings finds every caller that hit a limit.
    level = logging.WARNING if refusal is not None else logging.INFO
    # The message repeats the main fields for the plain local format, which drops `extra`.
    logger.log(level, "%s %s %s", extra["method"], extra["route"], status, extra=extra)


def install_limit_logging(app: FastAPI) -> None:
    """Name the limit that refused a request on its request line, whatever route raised it.

    Kept out of `errors.install_error_handlers`, since `errors` cannot import this module.
    """

    @app.exception_handler(TooManyRequestsError)
    async def _too_many_requests(request: Request, exc: TooManyRequestsError) -> Response:
        setattr(
            request.state,
            _REFUSAL_STATE_KEY,
            {"reason": exc.reason, "retry_after_seconds": exc.retry_after_seconds},
        )
        return problem_response(exc)
