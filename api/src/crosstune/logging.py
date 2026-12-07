"""Process logging. JSON lines in production so Railway's log drain can index fields."""

from __future__ import annotations

import logging
import re
import sys
from types import TracebackType
from typing import TYPE_CHECKING

import httpx2
from pythonjsonlogger.json import JsonFormatter

if TYPE_CHECKING:
    from collections.abc import Callable

_HANDLER_NAME = "crosstune"
# Uvicorn installs plain handlers on these and stops propagation, which would keep its
# startup, error, and access lines out of the structured stream.
_UVICORN_LOGGERS = ("uvicorn", "uvicorn.error", "uvicorn.access")
_REQUEST_ARGS = 5
# Uvicorn's access record is (client, method, path, http_version, status); httpx2's
# outbound one is (method, url, http_version, status, reason).
_ACCESS_URL_INDEX = 2
_OUTBOUND_URL_INDEX = 1
# asyncpg quotes the start of a value it could not encode between the argument number and
# the reason: `invalid input for query argument $3: 'text...' (expected str, got int)`.
_DRIVER_VALUE = re.compile(
    r"(invalid input for query argument \$\d+[^:\n]*): .*?( \([^()\n]*\))?$", re.MULTILINE
)
# Pydantic prints the repr of the rejected input before the input's type:
# `[type=string_type, input_value='text...', input_type=int]`. The match runs to the last
# input_type before the next error's input_value, so a repr that spans lines or contains
# that text is still covered.
_VALIDATION_INPUT = re.compile(
    r"(input_value=)(?:(?!input_value=).)*(, input_type=\w+\])", re.DOTALL
)
# FastAPI's validation errors print each error as a dict on its own line, input last but
# for an optional ctx: `{'type': 'int_parsing', 'loc': (...), 'msg': '...', 'input': 'text'}`.
# The error's repr puts the same dicts in one list: `RequestValidationError([{...}, {...}])`.
_ERROR_DICT_INPUT = re.compile(r"('input': ).*(\}(?:\]\))?)$", re.MULTILINE)


_ExcInfo = tuple[type[BaseException], BaseException, TracebackType | None] | tuple[None, None, None]


def redact_error_values(text: str) -> str:
    """Replace each input value that a database driver, pydantic, or FastAPI quoted in an error.

    Args:
        text: An error message or a formatted traceback.

    Returns:
        str: The text with the user's content gone and the argument, type, and reason kept.
    """
    text = _DRIVER_VALUE.sub(r"\1: <value redacted>\2", text)
    text = _VALIDATION_INPUT.sub(r"\1<value redacted>\2", text)
    return _ERROR_DICT_INPUT.sub(r"\1<value redacted>\2", text)


class _RedactingFormatter(logging.Formatter):
    """A plain formatter whose tracebacks carry no quoted input value."""

    def formatException(self, ei: _ExcInfo) -> str:  # noqa: N802 -- overrides logging's name
        """Format the traceback, then redact it."""
        return redact_error_values(super().formatException(ei))


class _RedactingJsonFormatter(JsonFormatter):
    """A JSON formatter whose tracebacks carry no quoted input value."""

    def formatException(self, ei: _ExcInfo) -> str | list[str]:  # noqa: N802 -- overrides logging's name
        """Format the traceback, then redact it."""
        formatted = super().formatException(ei)
        if isinstance(formatted, str):
            return redact_error_values(formatted)
        return [redact_error_values(line) for line in formatted]


def _without_query(url: str) -> str:
    """Cut the query string, which can carry search text and coordinates."""
    return url.split("?", 1)[0]


def _origin(url: str) -> str:
    """Keep the scheme, host, and port, since the path of a pasted link can act as a secret."""
    parsed = httpx2.URL(url)
    return f"{parsed.scheme}://{parsed.netloc.decode('ascii')}"


class RequestUrlFilter(logging.Filter):
    """Shorten the URL in request lines so a log line carries no private part of it."""

    def __init__(self, url_index: int, shorten: Callable[[str], str]) -> None:
        """Rewrite the argument at `url_index` of a five-argument request record with `shorten`.

        Args:
            url_index: The position of the URL among the record's five arguments.
            shorten: Returns the part of the URL a log line may carry.
        """
        super().__init__()
        self.url_index = url_index
        self.shorten = shorten

    def filter(self, record: logging.LogRecord) -> bool:
        """Rewrite the URL argument in place and keep the record."""
        args = record.args
        i = self.url_index
        if isinstance(args, tuple) and len(args) == _REQUEST_ARGS:
            url = args[i]
            if isinstance(url, str | httpx2.URL):
                record.args = (*args[:i], self.shorten(str(url)), *args[i + 1 :])
        return True


def configure_logging(*, debug: bool) -> None:
    """Install the process-wide log handler once; later calls in the same process are no-ops.

    `create_app` runs per test, and reinstalling the handler each time would
    stomp on other loggers' configuration for the rest of the process.
    """
    root = logging.getLogger()
    if any(handler.name == _HANDLER_NAME for handler in root.handlers):
        return

    handler = logging.StreamHandler(sys.stdout)
    handler.name = _HANDLER_NAME
    if debug:
        handler.setFormatter(_RedactingFormatter("%(levelname)s %(name)s: %(message)s"))
    else:
        handler.setFormatter(
            _RedactingJsonFormatter("%(asctime)s %(levelname)s %(name)s %(message)s")
        )
    root.handlers[:] = [handler]
    root.setLevel(logging.DEBUG if debug else logging.INFO)
    # asyncio's DEBUG records are event loop internals, and a loop made outside any request,
    # such as at test worker shutdown, would print them to stdout.
    logging.getLogger("asyncio").setLevel(logging.INFO)
    for name in _UVICORN_LOGGERS:
        logger = logging.getLogger(name)
        logger.handlers.clear()
        logger.propagate = True
        # An earlier fileConfig or dictConfig in the process, an in-process alembic run
        # among them, leaves loggers it does not name disabled.
        logger.disabled = False
        # Unset, so these follow the root level rather than uvicorn's own.
        logger.setLevel(logging.NOTSET)
    # The API's own paths name no secret and help trace a request, so access lines keep them.
    logging.getLogger("uvicorn.access").addFilter(
        RequestUrlFilter(url_index=_ACCESS_URL_INDEX, shorten=_without_query)
    )
    logging.getLogger("httpx2").addFilter(
        RequestUrlFilter(url_index=_OUTBOUND_URL_INDEX, shorten=_origin)
    )
