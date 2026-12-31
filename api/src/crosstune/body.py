"""Request body limits: who may send one, how large, and how slowly.

FastAPI reads and parses a route's whole body before any dependency runs, so the
bearer token dependency alone would let an anonymous caller make the API buffer a
body of any size. This middleware checks the token and the size first.
"""

from __future__ import annotations

import asyncio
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
PUBLIC_BODY_TIMEOUT_SECONDS = 30.0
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

    A public route has no caller to verify, so its body has a small size limit and a time
    limit instead. The import read holds larger bodies and sets its own time limit. The
    account-status route skips the bearer check too, since it accepts an expired token
    and verifies the caller itself; the size limit still applies.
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
        limit = _body_limit(path, default=request.app.state.settings.max_request_body_bytes)
        try:
            if declared > limit:
                raise BodyTooLargeError
            # The deleted-account check reads no body and accepts an expired token, which the
            # route verifies itself.
            if (
                path.startswith(API_PREFIX)
                and not path.startswith((WEBHOOK_PREFIX, PUBLIC_PREFIX))
                and path != ACCOUNT_STATUS_PATH
            ):
                scope.setdefault("state", {})[CLAIMS_STATE_KEY] = await verify_bearer(request)
        except AppError as exc:
            await problem_response(exc)(scope, receive, send)
            return
        capped = _capped(receive, limit)
        if path.startswith(PUBLIC_PREFIX) and path not in IMPORT_READ_PATHS:
            capped = _timed(capped, PUBLIC_BODY_TIMEOUT_SECONDS)
        await self._app(scope, capped, send)


def _body_limit(path: str, *, default: int) -> int:
    if path.startswith(WEBHOOK_PREFIX):
        return WEBHOOK_MAX_BODY_BYTES
    if path in IMPORT_READ_PATHS:
        return min(IMPORT_READ_MAX_BODY_BYTES, default)
    if path.startswith(PUBLIC_PREFIX):
        return min(PUBLIC_MAX_BODY_BYTES, default)
    return default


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
    deadline = asyncio.get_running_loop().time() + seconds
    is_whole = False

    async def timed() -> Message:
        nonlocal is_whole
        # After the body, a route waits here for the caller to disconnect.
        if is_whole:
            return await receive()
        try:
            async with asyncio.timeout_at(deadline):
                message = await receive()
        except TimeoutError:
            # An HTTPException for the reason `_capped` raises one.
            raise HTTPException(408, TOO_SLOW_DETAIL, headers={"Connection": "close"}) from None
        is_whole = not message.get("more_body", False)
        return message

    return timed
