"""Every /v1 request logs one line that names its caller and never its content."""

from __future__ import annotations

import logging
import uuid
from typing import TYPE_CHECKING

import httpx2
import pytest

from crosstune.errors import LimitReason
from crosstune.ratelimit import RateLimiter
from crosstune.request_log import REQUEST_LOGGER

if TYPE_CHECKING:
    from fastapi import FastAPI

    from tests.conftest import MockHttp

pytestmark = pytest.mark.anyio

ARCHIVE_SEARCH = "https://archive.org/advancedsearch.php"


def _request_records(caplog: pytest.LogCaptureFixture) -> list[logging.LogRecord]:
    return [record for record in caplog.records if record.name == REQUEST_LOGGER]


async def test_signed_in_request_logs_its_account(
    client, auth_headers, caplog: pytest.LogCaptureFixture
) -> None:
    caplog.set_level(logging.INFO, logger=REQUEST_LOGGER)

    response = await client.get("/v1/me", headers=auth_headers("user_logged"))

    assert response.status_code == 200
    [record] = _request_records(caplog)
    assert record.user_id == response.json()["id"]
    assert record.route == "/v1/me"
    assert record.status == 200
    assert isinstance(record.duration_ms, float)
    assert not hasattr(record, "install_id")


async def test_anonymous_search_logs_its_install_and_no_query(
    client, mock_http: MockHttp, caplog: pytest.LogCaptureFixture
) -> None:
    mock_http.add(ARCHIVE_SEARCH, httpx2.Response(200, json={"response": {"docs": []}}))
    caplog.set_level(logging.INFO, logger=REQUEST_LOGGER)
    install_id = str(uuid.uuid4())

    await client.post(
        "/v1/public/links/search?probe=hidden-query",
        json={"q": "hidden search text", "providers": ["internet_archive"]},
        headers={
            "X-Install-ID": install_id,
            "X-Client-Platform": "ios",
            "X-Client-Version": "1.0.0",
        },
    )

    [record] = _request_records(caplog)
    assert record.install_id == install_id
    assert record.route == "/v1/public/links/search"
    logged = f"{record.getMessage()} {vars(record)}"
    assert "hidden-query" not in logged
    assert "hidden search text" not in logged


async def test_crash_logs_a_500(app: FastAPI, client, caplog: pytest.LogCaptureFixture) -> None:
    async def crash() -> None:
        raise RuntimeError

    app.add_api_route("/v1/test-crash", crash)
    caplog.set_level(logging.INFO, logger=REQUEST_LOGGER)

    with pytest.raises(RuntimeError):
        await client.get("/v1/test-crash")

    [record] = _request_records(caplog)
    assert record.status == 500


async def test_non_api_path_is_not_logged(client, caplog: pytest.LogCaptureFixture) -> None:
    caplog.set_level(logging.INFO, logger=REQUEST_LOGGER)

    await client.get("/healthz")

    assert _request_records(caplog) == []


async def test_429_logs_reason_and_caller(
    app: FastAPI, client, mock_http: MockHttp, caplog: pytest.LogCaptureFixture
) -> None:
    mock_http.add(ARCHIVE_SEARCH, httpx2.Response(200, json={"response": {"docs": []}}))
    app.state.public_search_install_limiter = RateLimiter(limit=1, window_seconds=60.0)
    caplog.set_level(logging.INFO, logger=REQUEST_LOGGER)
    install_id = str(uuid.uuid4())
    headers = {
        "X-Install-ID": install_id,
        "X-Client-Platform": "ios",
        "X-Client-Version": "1.0.0",
    }
    body = {"q": "reel", "providers": ["internet_archive"]}

    await client.post("/v1/public/links/search", json=body, headers=headers)
    refused = await client.post("/v1/public/links/search", json=body, headers=headers)

    assert refused.status_code == 429
    allowed, record = _request_records(caplog)
    assert allowed.levelno == logging.INFO
    assert record.levelno == logging.WARNING
    assert record.status == 429
    assert record.reason == LimitReason.PUBLIC_SEARCH_INSTALL
    assert record.install_id == install_id
    assert record.retry_after_seconds > 0
