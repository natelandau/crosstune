"""Name each API response's Sentry trace, so a client's error report can link to the API's."""

from __future__ import annotations

from typing import TYPE_CHECKING

from starlette.datastructures import MutableHeaders

from crosstune.body import API_PREFIX
from crosstune.error_reports import trace_id_headers

if TYPE_CHECKING:
    from starlette.types import ASGIApp, Message, Receive, Scope, Send


class TraceIDHeader:
    """Add `X-Trace-ID` to every `/v1/` response.

    Plain ASGI rather than `BaseHTTPMiddleware`, which would buffer streamed bodies. The 500
    that `ServerErrorMiddleware` sends never passes through here, so that handler sets the
    header itself.
    """

    def __init__(self, app: ASGIApp) -> None:
        self._app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        """Add the header to the response start of an API request."""
        if scope["type"] != "http" or not scope["path"].startswith(API_PREFIX):
            await self._app(scope, receive, send)
            return

        async def send_with_header(message: Message) -> None:
            if message["type"] == "http.response.start":
                headers = MutableHeaders(scope=message)
                for name, value in trace_id_headers().items():
                    headers[name] = value
            await send(message)

        await self._app(scope, receive, send_with_header)
