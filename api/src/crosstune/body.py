"""Request body limits: who may send one, how large, and how slowly.

FastAPI reads and parses a route's whole body before any dependency runs, so the
bearer token dependency alone would let an anonymous caller make the API buffer a
body of any size. This middleware checks the token and the size first.
"""

from __future__ import annotations

import asyncio
from dataclasses import dataclass
from typing import TYPE_CHECKING

from starlette.exceptions import HTTPException
from starlette.requests import Request

from crosstune.auth.deps import CLAIMS_STATE_KEY, verify_bearer
from crosstune.errors import AppError, problem_response

if TYPE_CHECKING:
    from starlette.types import ASGIApp, Message, Receive, Scope, Send

WEBHOOK_MAX_BODY_BYTES = 65_536
# A public body holds a search or one link, at most 26 KB with every character escaped.
PUBLIC_MAX_BODY_BYTES = 65_536
# How long a body may take to arrive on a route that does not verify its caller first.
UNVERIFIED_BODY_TIMEOUT_SECONDS = 30.0
WEBHOOK_PREFIX = "/v1/webhooks/"
# A photo of 5 MiB is 7 MB in base64. The rest covers JSON encoders that escape every slash.
IMPORT_READ_MAX_BODY_BYTES = 8 * 1024 * 1024
IMPORT_READ_PATHS = frozenset({"/v1/import/read", "/v1/public/import/read"})
PUBLIC_PREFIX = "/v1/public/"
API_PREFIX = "/v1/"
ACCOUNT_STATUS_PATH = "/v1/account-status"
TOO_LARGE_DETAIL = "Request body is too large"
TOO_SLOW_DETAIL = "Request body took too long to arrive"


class BodyTooLargeError(AppError):
    """The request body is over the limit for its route."""

    def __init__(self) -> None:
        super().__init__(413, "Content Too Large", TOO_LARGE_DETAIL)


class RequestBodyLimit:
    """Refuse a body from an unverified caller, and any body over its route's limit.

    A route that skips the bearer check limits how long its body may take to arrive, and a
    public one also has a small size limit.
    """

    def __init__(self, app: ASGIApp) -> None:
        self._app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        """Pass the request on, or answer it with a problem before its body is read."""
        if scope["type"] != "http":
            await self._app(scope, receive, send)
            return
        request = Request(scope)
        declared = _declared_length(request)
        if not declared and "transfer-encoding" not in request.headers:
            # No body is coming, so there is nothing to guard; the route's own
            # dependencies authenticate it.
            await self._app(scope, receive, send)
            return
        path: str = scope["path"]
        rule = _body_rule(path, default_max_bytes=request.app.state.settings.max_request_body_bytes)
        try:
            if declared > rule.max_bytes:
                raise BodyTooLargeError
            if rule.needs_bearer:
                scope.setdefault("state", {})[CLAIMS_STATE_KEY] = await verify_bearer(request)
        except AppError as exc:
            await problem_response(exc)(scope, receive, send)
            return
        limited = _capped(receive, rule.max_bytes)
        if rule.timeout_seconds is not None:
            limited = _timed(limited, rule.timeout_seconds)
        await self._app(scope, limited, send)


@dataclass(frozen=True)
class _BodyRule:
    """What a route asks of a request that carries a body."""

    max_bytes: int
    needs_bearer: bool
    timeout_seconds: float | None = None


def _body_rule(path: str, *, default_max_bytes: int) -> _BodyRule:
    """The rule for a path. Every route that skips the bearer check limits its body's time."""
    if path.startswith(WEBHOOK_PREFIX):
        return _BodyRule(
            max_bytes=WEBHOOK_MAX_BODY_BYTES,
            needs_bearer=False,
            timeout_seconds=UNVERIFIED_BODY_TIMEOUT_SECONDS,
        )
    if path in IMPORT_READ_PATHS:
        # The route limits the time itself, since a photo needs longer.
        return _BodyRule(
            max_bytes=min(IMPORT_READ_MAX_BODY_BYTES, default_max_bytes),
            needs_bearer=not path.startswith(PUBLIC_PREFIX),
        )
    if path.startswith(PUBLIC_PREFIX):
        return _BodyRule(
            max_bytes=min(PUBLIC_MAX_BODY_BYTES, default_max_bytes),
            needs_bearer=False,
            timeout_seconds=UNVERIFIED_BODY_TIMEOUT_SECONDS,
        )
    if path == ACCOUNT_STATUS_PATH:
        # It reads no body and accepts an expired token, which it verifies itself.
        return _BodyRule(
            max_bytes=default_max_bytes,
            needs_bearer=False,
            timeout_seconds=UNVERIFIED_BODY_TIMEOUT_SECONDS,
        )
    return _BodyRule(max_bytes=default_max_bytes, needs_bearer=path.startswith(API_PREFIX))


def _declared_length(request: Request) -> int:
    try:
        return int(request.headers.get("content-length", "0"))
    except ValueError:
        return 0


def _capped(receive: Receive, limit: int) -> Receive:
    """Wrap `receive` so a body without a truthful length still stops at the limit."""
    received = 0

    async def capped() -> Message:
        nonlocal received
        message = await receive()
        if message["type"] == "http.request":
            received += len(message.get("body", b""))
            if received > limit:
                # FastAPI re-raises an HTTPException from a body read and wraps anything
                # else as a 400, so this is the type that reaches the handler as a 413.
                raise HTTPException(413, TOO_LARGE_DETAIL)
        return message

    return capped


def _timed(receive: Receive, seconds: float) -> Receive:
    """Wrap `receive` so the whole body must arrive within `seconds`, however it is split."""
    deadline: float | None = asyncio.get_running_loop().time() + seconds

    async def timed() -> Message:
        nonlocal deadline
        try:
            async with asyncio.timeout_at(deadline):
                message = await receive()
        except TimeoutError:
            # An HTTPException for the reason `_capped` raises one.
            raise HTTPException(408, TOO_SLOW_DETAIL, headers={"Connection": "close"}) from None
        if not message.get("more_body", False):
            # After the body, a route waits here for the caller to disconnect.
            deadline = None
        return message

    return timed
