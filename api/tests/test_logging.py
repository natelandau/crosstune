"""Every logger in the process reaches the one structured handler."""

from __future__ import annotations

import io
import json
import logging
import uuid
from typing import TYPE_CHECKING, cast

import httpx2
import pytest

from crosstune.jobs.attempt import retry_or_drop
from crosstune.logging import configure_logging
from crosstune.models import Job

if TYPE_CHECKING:
    from sqlalchemy.ext.asyncio import AsyncSession


@pytest.fixture
def fresh_logging():
    """Undo the process-wide logging configuration the test installs."""
    root = logging.getLogger()
    access = logging.getLogger("uvicorn.access")
    outbound = logging.getLogger("httpx2")
    saved = (root.handlers[:], root.level, access.handlers[:], access.propagate, access.level)
    saved_filters = (access.filters[:], outbound.filters[:])
    root.handlers[:] = []
    yield root, access
    root.handlers[:], root.level, access.handlers[:], access.propagate, access.level = saved
    access.filters[:], outbound.filters[:] = saved_filters


def test_uvicorn_access_logs_reach_the_json_handler(fresh_logging) -> None:
    root, access = fresh_logging
    configure_logging(debug=False)

    assert access.propagate is True
    assert access.handlers == []

    stream = io.StringIO()
    root.handlers[0].stream = stream
    access.info('GET /v1/me HTTP/1.1" 200')

    assert json.loads(stream.getvalue())["message"] == 'GET /v1/me HTTP/1.1" 200'


def test_access_logs_drop_the_query_string(fresh_logging) -> None:
    root, access = fresh_logging
    configure_logging(debug=False)
    stream = io.StringIO()
    root.handlers[0].stream = stream
    access.info(
        '%s - "%s %s HTTP/%s" %d',
        "1.2.3.4:5",
        "GET",
        "/v1/links/search?q=silver+spear",
        "1.1",
        200,
    )
    message = json.loads(stream.getvalue())["message"]
    assert "silver" not in message
    assert '"GET /v1/links/search HTTP/1.1" 200' in message


def test_access_logs_with_another_shape_pass_through(fresh_logging) -> None:
    root, access = fresh_logging
    configure_logging(debug=False)
    stream = io.StringIO()
    root.handlers[0].stream = stream
    access.info("plain %s?x", "text")
    assert json.loads(stream.getvalue())["message"] == "plain text?x"


def test_outbound_request_logs_keep_only_the_host(fresh_logging) -> None:
    root, _ = fresh_logging
    configure_logging(debug=False)
    stream = io.StringIO()
    root.handlers[0].stream = stream
    logging.getLogger("httpx2").info(
        'HTTP Request: %s %s "%s %d %s"',
        "GET",
        httpx2.URL(
            "https://user:pw@www.dropbox.com:8443/s/abc123token/reel.mp3?dl=0"  # betterleaks:allow -- fixture
        ),
        "HTTP/1.1",
        200,
        "OK",
    )
    message = json.loads(stream.getvalue())["message"]
    for private in ("abc123token", "reel", "dl=0", "pw"):
        assert private not in message
    assert 'GET https://www.dropbox.com:8443 "HTTP/1.1 200 OK"' in message


_DRIVER_ERROR = (
    "invalid input for query argument $3: 'Learned in Joe (the barn)...' (expected str, got int)"
)


_VALIDATION_ERROR = (
    "1 validation error for SearchResult\ntitle\n  Input should be a valid string "
    "[type=string_type, input_value={'note': 'Learned in Joe (the barn)'}, input_type=dict]"
)
_MULTILINE_INPUT_ERROR = (
    "1 validation error for int\n  Input should be a valid integer "
    "[type=int_type, input_value=Note(\n  'Learned from Joe'\n), input_type=Note]"
)
_RESPONSE_VALIDATION_ERROR = (
    "1 validation error:\n  {'type': 'string_type', 'loc': ('response', 'title'), "
    "'msg': 'Input should be a valid string', 'input': {'note': 'Learned from Joe'}}"
)


@pytest.mark.parametrize("debug", [False, True])
@pytest.mark.parametrize(
    ("error", "kept"),
    [
        (
            _DRIVER_ERROR,
            "invalid input for query argument $3: <value redacted> (expected str, got int)",
        ),
        (_VALIDATION_ERROR, "[type=string_type, input_value=<value redacted>, input_type=dict]"),
        (_MULTILINE_INPUT_ERROR, "[type=int_type, input_value=<value redacted>, input_type=Note]"),
        (
            _RESPONSE_VALIDATION_ERROR,
            "'msg': 'Input should be a valid string', 'input': <value redacted>}",
        ),
    ],
)
def test_logged_tracebacks_drop_the_quoted_input(
    fresh_logging, *, debug: bool, error: str, kept: str
) -> None:
    root, _ = fresh_logging
    configure_logging(debug=debug)
    stream = io.StringIO()
    root.handlers[0].stream = stream

    def write() -> None:
        raise ValueError(error)

    try:
        write()
    except ValueError:
        logging.getLogger("crosstune.test").exception("write failed")

    logged = stream.getvalue()
    assert "Joe" not in logged
    assert kept in logged


@pytest.mark.anyio
async def test_a_failed_job_keeps_no_value_a_driver_quoted(
    caplog: pytest.LogCaptureFixture,
) -> None:
    job = Job(recording_id=uuid.uuid4(), user_id=uuid.uuid4(), kind="peaks", attempts=1)

    with caplog.at_level(logging.WARNING, logger="crosstune.jobs.attempt"):
        dropped = await retry_or_drop(cast("AsyncSession", None), job, ValueError(_DRIVER_ERROR))

    assert dropped is False
    assert job.last_error is not None
    assert "Joe" not in job.last_error
    [failed] = [r for r in caplog.records if r.getMessage() == "job failed"]
    assert "Joe" not in failed.error
