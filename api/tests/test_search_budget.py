"""Each music service gets a burst of requests, then a steady rate, shared by every user."""

from __future__ import annotations

import asyncio

import pytest

from crosstune.links.search.budget import OutboundBudget, OverBudgetError, TokenBucket, search_cost
from crosstune.vocabulary import Provider
from tests.helpers import Clock


def test_a_burst_up_to_the_bucket_size_is_allowed_then_refused() -> None:
    bucket = TokenBucket(burst=4, per_second=1.5, clock=Clock())

    assert [bucket.take() for _ in range(5)] == [True, True, True, True, False]


def test_tokens_refill_at_the_rate_up_to_the_burst() -> None:
    clock = Clock()
    bucket = TokenBucket(burst=4, per_second=2.0, clock=clock)
    for _ in range(4):
        bucket.take()

    clock.now += 0.4
    assert not bucket.take()
    clock.now += 0.1
    assert bucket.take()
    assert not bucket.take()
    # A long idle spell refills to the burst and no further.
    clock.now += 60
    assert [bucket.take() for _ in range(5)] == [True, True, True, True, False]


@pytest.mark.parametrize(
    ("per_second", "waits"),
    [
        # The next token is due in 2/3 s, inside the limit; the one after is not.
        (1.5, [pytest.approx(2 / 3)]),
        (0.0, []),
    ],
)
@pytest.mark.anyio
async def test_a_request_waits_for_a_token_due_within_the_limit(
    per_second: float, waits: list[float]
) -> None:
    waited: list[float] = []

    async def sleep(seconds: float) -> None:
        waited.append(seconds)

    bucket = TokenBucket(burst=1, per_second=per_second, clock=Clock())
    budget = OutboundBudget(buckets={Provider.TIDAL: bucket}, max_wait=1.0, sleep=sleep)
    for _ in range(1 + len(waits)):
        await budget.spend(Provider.TIDAL)

    with pytest.raises(OverBudgetError):
        await budget.spend(Provider.TIDAL)
    assert waited == waits


@pytest.mark.anyio
async def test_a_cancelled_wait_returns_its_token() -> None:
    async def cancelled(_seconds: float) -> None:
        raise asyncio.CancelledError

    bucket = TokenBucket(burst=1, per_second=1.5, clock=Clock())
    budget = OutboundBudget(buckets={Provider.TIDAL: bucket}, max_wait=1.0, sleep=cancelled)
    await budget.spend(Provider.TIDAL)
    with pytest.raises(asyncio.CancelledError):
        await budget.spend(Provider.TIDAL)

    # The returned token is due again within the limit, so this request waits, not refused.
    with pytest.raises(asyncio.CancelledError):
        await budget.spend(Provider.TIDAL)


INLINE = {Provider.APPLE_MUSIC, Provider.TIDAL, Provider.INTERNET_ARCHIVE}


@pytest.mark.parametrize(
    ("providers", "inline", "cost"),
    [
        ([Provider.APPLE_MUSIC], INLINE, 1),
        ([Provider.TIDAL], INLINE, 2),
        ([Provider.TIDAL, Provider.TIDAL], INLINE, 2),
        ([Provider.APPLE_MUSIC, Provider.TIDAL, Provider.INTERNET_ARCHIVE], INLINE, 4),
        ([Provider.SPOTIFY, Provider.YOUTUBE], INLINE, 1),
        # A service with no credentials is never called, so it costs nothing.
        ([Provider.TIDAL, Provider.INTERNET_ARCHIVE], {Provider.INTERNET_ARCHIVE}, 1),
    ],
)
def test_a_search_costs_the_outbound_requests_it_expects(
    providers: list[Provider], inline: set[Provider], cost: int
) -> None:
    assert search_cost(providers, inline) == cost
