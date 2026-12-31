"""No request body is read before its caller is known, and none past the size limit."""

from __future__ import annotations

import asyncio
import json
from typing import TYPE_CHECKING

import pytest
from pydantic import BaseModel

from crosstune import body as request_body
from crosstune.body import PUBLIC_MAX_BODY_BYTES, WEBHOOK_MAX_BODY_BYTES
from crosstune.vocabulary import LIMITS
from tests.helpers import install_headers

if TYPE_CHECKING:
    from collections.abc import AsyncIterator

    from fastapi import FastAPI

pytestmark = pytest.mark.anyio


async def _chunks(total: int) -> AsyncIterator[bytes]:
    for sent in range(0, total, 1024):
        yield b" " * min(1024, total - sent)


async def test_a_body_without_a_token_is_refused_before_it_is_read(client) -> None:
    response = await client.post(
        "/v1/sync/push", content=b"{not json", headers={"Content-Type": "application/json"}
    )
    assert response.status_code == 401
    assert response.headers["content-type"] == "application/problem+json"


async def test_a_body_with_an_invalid_token_is_refused_before_it_is_read(client) -> None:
    response = await client.post(
        "/v1/sync/push",
        content=b"{not json",
        headers={"Content-Type": "application/json", "Authorization": "Bearer nope"},
    )
    assert response.status_code == 401


async def test_a_declared_body_over_the_limit_is_refused(client, app, auth_headers) -> None:
    app.state.settings.max_request_body_bytes = 1000
    response = await client.post(
        "/v1/sync/push",
        content=b" " * 1001,
        headers={"Content-Type": "application/json", **auth_headers("user_a")},
    )
    assert response.status_code == 413
    assert response.headers["content-type"] == "application/problem+json"


async def test_a_streamed_body_over_the_limit_is_refused(client, app, auth_headers) -> None:
    app.state.settings.max_request_body_bytes = 1000
    response = await client.post(
        "/v1/sync/push",
        content=_chunks(5000),
        headers={"Content-Type": "application/json", **auth_headers("user_a")},
    )
    assert response.status_code == 413


async def test_a_body_at_the_limit_is_accepted(client, app, auth_headers) -> None:
    body = b'{"changes": []}'
    app.state.settings.max_request_body_bytes = len(body)
    response = await client.post(
        "/v1/sync/push",
        content=body,
        headers={"Content-Type": "application/json", **auth_headers("user_a")},
    )
    assert response.status_code == 200, response.text


async def test_the_webhook_refuses_a_body_over_its_own_limit(client) -> None:
    response = await client.post("/v1/webhooks/clerk", content=_chunks(WEBHOOK_MAX_BODY_BYTES + 1))
    assert response.status_code == 413


NEW_PUBLIC_URL = "/v1/public/new-route"


class _AnyBody(BaseModel):
    text: str = ""


@pytest.fixture
def new_public_route(app: FastAPI) -> None:
    """Add a public route that sets no limits of its own."""

    @app.post(NEW_PUBLIC_URL)
    async def new_route(body: _AnyBody) -> int:
        return len(body.text)


async def _slow_chunks() -> AsyncIterator[bytes]:
    while True:
        yield b" "
        await asyncio.sleep(0.01)


@pytest.mark.usefixtures("new_public_route")
async def test_a_public_route_refuses_a_body_over_the_public_limit(client) -> None:
    response = await client.post(
        NEW_PUBLIC_URL,
        content=_chunks(PUBLIC_MAX_BODY_BYTES + 1),
        headers={"Content-Type": "application/json"},
    )
    assert response.status_code == 413
    assert response.headers["content-type"] == "application/problem+json"


@pytest.mark.parametrize("url", [NEW_PUBLIC_URL, "/v1/webhooks/clerk"])
@pytest.mark.usefixtures("new_public_route")
async def test_a_route_with_no_verified_caller_refuses_a_body_that_arrives_too_slowly(
    client, monkeypatch, url: str
) -> None:
    monkeypatch.setattr(request_body, "UNVERIFIED_BODY_TIMEOUT_SECONDS", 0.1)
    async with asyncio.timeout(5):
        response = await client.post(
            url, content=_slow_chunks(), headers={"Content-Type": "application/json"}
        )
    assert response.status_code == 408
    assert response.headers["content-type"] == "application/problem+json"


async def test_the_largest_valid_public_body_is_under_the_public_limit(client) -> None:
    # JSON can write each character outside the basic plane as two six-byte escapes.
    body = json.dumps(
        {"url": "\U0001f3bb" * LIMITS["recording_links"]["url"], "position": "x" * 1000}
    )
    response = await client.post(
        "/v1/public/import/playlist",
        content=body,
        headers={"Content-Type": "application/json", **install_headers()},
    )
    # The route itself answers: the link names no playlist.
    assert response.status_code == 404, response.text
    assert "playlist" in response.json()["detail"]
