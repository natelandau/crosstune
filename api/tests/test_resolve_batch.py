"""Looking up many pasted links at once."""

from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING

import httpx2
import pytest

from crosstune.ratelimit import RateLimiter
from tests.helpers import og_html

if TYPE_CHECKING:
    from collections.abc import Callable, Coroutine

pytestmark = pytest.mark.anyio

BATCH_URL = "/v1/links/resolve-batch"


def _page(name: str) -> str:
    return f"https://{name}.bandcamp.com/track/a"


def _outbound(
    handler: Callable[[httpx2.Request], Coroutine[None, None, httpx2.Response]],
) -> httpx2.AsyncClient:
    return httpx2.AsyncClient(transport=httpx2.MockTransport(handler))


async def test_batch_keeps_order_and_failures(app, client, auth_headers, engine) -> None:
    last_answered = asyncio.Event()
    connections_out: list[int] = []

    async def answer(request: httpx2.Request) -> httpx2.Response:
        connections_out.append(engine.pool.checkedout())
        host = request.url.host
        if host.startswith("broken."):
            return httpx2.Response(500)
        # The first link answers only after the last, so finishing order differs from sent order.
        if host.startswith("first."):
            await last_answered.wait()
        if host.startswith("last."):
            last_answered.set()
        return httpx2.Response(200, text=og_html(host.split(".")[0]))

    app.state.http_client = _outbound(answer)
    # The unclosed bracket is an address that no URL parser accepts.
    urls = [_page("first"), _page("broken"), "https://[::1", _page("first"), _page("last")]

    response = await client.post(BATCH_URL, json={"urls": urls}, headers=auth_headers("user_a"))

    assert response.status_code == 200
    assert [(link["url"], link["title"]) for link in response.json()["links"]] == [
        (urls[0], "first"),
        (urls[1], None),
        (urls[2], None),
        (urls[3], "first"),
        (urls[4], "last"),
    ]
    # One request for each distinct link that parses, with no connection held during any.
    assert connections_out == [0, 0, 0]


async def test_batch_charges_each_link(app, client, auth_headers, mock_http) -> None:
    app.state.link_resolve_batch_limiter = RateLimiter(limit=3, window_seconds=3600.0)
    headers = auth_headers("user_a")

    async def post(*names: str) -> httpx2.Response:
        urls = [_page(name) for name in names]
        return await client.post(BATCH_URL, json={"urls": urls}, headers=headers)

    assert (await post("a", "b")).status_code == 200
    fetched = len(mock_http.calls)
    # One hit is left, and a link sent twice costs two.
    refused = await post("c", "c")
    assert refused.status_code == 429
    assert refused.json()["limit"] == "wait"
    assert len(mock_http.calls) == fetched
    invalid = await client.post(BATCH_URL, json={"urls": [_page("d"), ""]}, headers=headers)
    assert invalid.status_code == 422
    # Neither refusal spent the one hit that is left.
    assert (await post("e")).status_code == 200
    assert (await post("f")).status_code == 429


async def test_at_most_five_at_once(app, client, auth_headers) -> None:
    # No lookup answers until five are waiting, so lookups run one by one never finish.
    five_waiting = asyncio.Barrier(5)
    running = 0
    peak = 0

    async def answer(_request: httpx2.Request) -> httpx2.Response:
        nonlocal running, peak
        running += 1
        peak = max(peak, running)
        await five_waiting.wait()
        running -= 1
        return httpx2.Response(404)

    app.state.http_client = _outbound(answer)
    urls = [_page(f"tune{number}") for number in range(10)]

    # Ends a run that would otherwise hang on the barrier.
    async with asyncio.timeout(5):
        response = await client.post(BATCH_URL, json={"urls": urls}, headers=auth_headers("user_a"))

    assert response.status_code == 200
    assert peak == 5
