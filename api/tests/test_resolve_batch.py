"""Looking up many pasted links at once."""

from __future__ import annotations

import asyncio
import itertools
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


class _HeldLookups:
    """An outbound client whose lookups wait until `release` is set, and count how many run."""

    def __init__(self) -> None:
        self.running = 0
        self.peak = 0
        self.release = asyncio.Event()
        self._started = asyncio.Condition()
        self.client = _outbound(self._answer)

    async def _answer(self, _request: httpx2.Request) -> httpx2.Response:
        self.running += 1
        self.peak = max(self.peak, self.running)
        try:
            async with self._started:
                self._started.notify_all()
            await self.release.wait()
        finally:
            self.running -= 1
        return httpx2.Response(404)

    async def until_running(self, count: int) -> None:
        """Wait until `count` lookups run, then give any that should not run time to start."""
        async with asyncio.timeout(5), self._started:
            await self._started.wait_for(lambda: self.running >= count)
        await asyncio.sleep(0.05)


@pytest.fixture
def held_lookups(app) -> _HeldLookups:
    held = _HeldLookups()
    app.state.http_client = held.client
    return held


@pytest.fixture
def start_batch(client, auth_headers):
    """Start a batch of ten links that no other batch holds."""
    batches = itertools.count()

    def _start(user: str) -> asyncio.Task[httpx2.Response]:
        batch = next(batches)
        urls = [_page(f"tune{batch}-{number}") for number in range(10)]
        return asyncio.create_task(
            client.post(BATCH_URL, json={"urls": urls}, headers=auth_headers(user))
        )

    return _start


async def test_lookups_at_once_are_limited_for_one_batch_and_for_all(
    held_lookups, start_batch
) -> None:
    batches = [start_batch("user_a")]
    await held_lookups.until_running(5)
    assert held_lookups.peak == 5

    batches += [start_batch("user_b"), start_batch("user_c")]
    await held_lookups.until_running(10)
    assert held_lookups.peak == 10

    held_lookups.release.set()
    # The third batch waited for the others and was not refused.
    assert [response.status_code for response in await asyncio.gather(*batches)] == [200] * 3
    assert held_lookups.peak == 10


async def test_an_account_runs_two_batches_at_once_and_a_cancelled_one_frees_its_place(
    app, held_lookups, start_batch
) -> None:
    app.state.link_resolve_batch_limiter = RateLimiter(limit=30, window_seconds=3600.0)
    batches = [start_batch("user_a"), start_batch("user_a")]
    await held_lookups.until_running(10)

    refused = await start_batch("user_a")
    assert (refused.status_code, refused.json()["limit"]) == (429, "wait")

    batches[0].cancel()
    with pytest.raises(asyncio.CancelledError):
        await batches[0]
    # The hourly limit has room for this batch only because the refused one was not charged.
    batches.append(start_batch("user_a"))
    await held_lookups.until_running(10)

    held_lookups.release.set()
    assert [(await batch).status_code for batch in batches[1:]] == [200, 200]
