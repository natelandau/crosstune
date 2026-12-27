"""Keep the app's outbound search requests under each music service's own rate limit."""

from __future__ import annotations

import asyncio
import time
from typing import TYPE_CHECKING

from crosstune.rest import DEFAULT_WAIT_SECONDS
from crosstune.vocabulary import Provider

if TYPE_CHECKING:
    from collections.abc import Awaitable, Callable, Container

    from crosstune.config import Settings


class OverBudgetError(Exception):
    """The service's outbound budget has no request left, so the service is not called."""

    def __init__(self, message: str, *, retry_after_seconds: float) -> None:
        super().__init__(message)
        self.retry_after_seconds = retry_after_seconds


# How long a request may wait for its service's next token before the service answers
# unavailable. Short enough to stay well inside the search timeout, long enough to cover a
# TIDAL refill, so a quick second search still gets TIDAL results.
WAIT_SECONDS = 1.0
# The least time between two looks at a shared bucket, which others may empty meanwhile.
_RECHECK_SECONDS = 0.01


class TokenBucket:
    """Allow a burst of requests, then a steady rate, as a token bucket.

    In any window of `t` seconds it allows at most `burst + per_second * t` requests.
    """

    def __init__(
        self,
        *,
        burst: int,
        per_second: float,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self._burst = float(burst)
        self._per_second = per_second
        self._clock = clock
        self._tokens = float(burst)
        self._updated = clock()

    def take(self) -> bool:
        """Spend one token if there is one now.

        Returns:
            bool: True when the request may be sent, False when the bucket is empty.
        """
        return self.reserve(0.0) is not None

    def reserve(self, max_wait: float) -> float | None:
        """Claim the next token if it is due within `max_wait` seconds.

        The claim is made at once, so concurrent callers queue behind each other instead of
        all waking for the same token. A claimed request is sent only after the returned
        wait, so the bucket's limit still holds.

        Args:
            max_wait: The longest the caller will wait for a token, in seconds.

        Returns:
            float | None: Seconds to wait before sending, or None when no token is due in time.
        """
        wait = self.seconds_until_token()
        if wait is None or wait > max_wait:
            return None
        self._tokens -= 1
        return wait

    def seconds_until_token(self) -> float | None:
        """Check when the next token is due, without claiming it.

        Returns:
            float | None: Seconds until then, or None when the bucket never refills.
        """
        now = self._clock()
        self._tokens = min(self._burst, self._tokens + (now - self._updated) * self._per_second)
        self._updated = now
        if self._tokens >= 1:
            return 0.0
        if self._per_second <= 0:
            return None
        return (1 - self._tokens) / self._per_second

    def count(self) -> None:
        """Spend a token for a request that goes out in any case, even below zero."""
        self.seconds_until_token()
        self._tokens -= 1

    def refund(self) -> None:
        """Return a claimed token whose request was never sent, so a later caller can use it."""
        self._tokens = min(self._burst, self._tokens + 1)


class OutboundBudget:
    """One token bucket per service, shared by every user's searches in this process.

    A service limits the app's credential, not a user, so only a process-wide count keeps
    the app under that limit. The API runs as one process, so this count is the whole budget.
    A request claims its token with no await before the claim, so concurrent searches on the
    event loop cannot both spend the last token.

    `tidal_total` counts every request to TIDAL from every budget that shares it. Search only
    counts there. A budget with `waits_for_total`, for work that must not get search refused,
    sends nothing until that count has a token to spare.
    """

    def __init__(
        self,
        buckets: dict[Provider, TokenBucket],
        *,
        max_wait: float = 0.0,
        sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
        tidal_total: TokenBucket | None = None,
        waits_for_total: bool = False,
    ) -> None:
        self._buckets = buckets
        self._max_wait = max_wait
        self._sleep = sleep
        self._tidal_total = tidal_total
        self._waits_for_total = waits_for_total

    @classmethod
    def from_settings(
        cls,
        settings: Settings,
        *,
        tidal_total: TokenBucket | None = None,
        clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
    ) -> OutboundBudget:
        """Build a bucket per searchable service from the configured sizes.

        Args:
            settings: The API settings.
            tidal_total: The count of every TIDAL request the app makes.
            clock: A monotonic clock, injected by tests.
            sleep: Waits for a token that is due soon, injected by tests.

        Returns:
            OutboundBudget: The budget for every service that searches in the app.
        """
        return cls(
            buckets={
                Provider.APPLE_MUSIC: TokenBucket(
                    burst=settings.apple_music_search_burst,
                    per_second=settings.apple_music_search_requests_per_second,
                    clock=clock,
                ),
                Provider.TIDAL: TokenBucket(
                    burst=settings.tidal_search_burst,
                    per_second=settings.tidal_search_requests_per_second,
                    clock=clock,
                ),
                Provider.INTERNET_ARCHIVE: TokenBucket(
                    burst=settings.internet_archive_search_burst,
                    per_second=settings.internet_archive_search_requests_per_second,
                    clock=clock,
                ),
            },
            max_wait=WAIT_SECONDS,
            sleep=sleep,
            tidal_total=tidal_total,
        )

    @classmethod
    def from_public_settings(
        cls,
        settings: Settings,
        *,
        tidal_total: TokenBucket | None = None,
        clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
    ) -> OutboundBudget:
        """Build the smaller budget for searches from the app with no account.

        Kept apart from the accounts' budget so anonymous searches cannot spend what
        signed-in users need.

        Args:
            settings: The API settings.
            tidal_total: The count of every TIDAL request the app makes.
            clock: A monotonic clock, injected by tests.
            sleep: Waits for a token that is due soon, injected by tests.

        Returns:
            OutboundBudget: A bucket per searchable service, sized by the public settings.
        """
        return cls(
            buckets={
                Provider.APPLE_MUSIC: TokenBucket(
                    burst=settings.public_search_apple_music_burst,
                    per_second=settings.public_search_apple_music_requests_per_second,
                    clock=clock,
                ),
                Provider.TIDAL: TokenBucket(
                    burst=settings.public_search_tidal_burst,
                    per_second=settings.public_search_tidal_requests_per_second,
                    clock=clock,
                ),
                Provider.INTERNET_ARCHIVE: TokenBucket(
                    burst=settings.public_search_internet_archive_burst,
                    per_second=settings.public_search_internet_archive_requests_per_second,
                    clock=clock,
                ),
            },
            max_wait=WAIT_SECONDS,
            sleep=sleep,
            tidal_total=tidal_total,
        )

    async def spend(self, provider: Provider, *, max_wait: float | None = None) -> None:
        """Spend one request to the service before it is sent, waiting briefly for a token.

        Args:
            provider: The service about to be called.
            max_wait: A shorter wait limit, in seconds, for a caller with a nearer deadline.
                Defaults to None, the budget's own limit.

        Raises:
            OverBudgetError: If the service's next token is not due within the wait limit.
        """
        bucket = self._buckets.get(provider)
        total = self._tidal_total if provider == Provider.TIDAL else None
        if bucket is not None:
            limit = self._max_wait if max_wait is None else min(self._max_wait, max_wait)
            wait = bucket.reserve(limit)
            if wait is None:
                raise _over_budget(provider, limit=limit, bucket=bucket)
            try:
                if wait > 0:
                    await self._sleep(wait)
                if total is not None and self._waits_for_total:
                    await self._take_shared(total, provider, limit=limit, waited=wait)
                    return
            except (asyncio.CancelledError, OverBudgetError):
                # The request will not be sent, so its claimed token goes back to the bucket.
                bucket.refund()
                raise
        if total is not None:
            total.count()

    def refund(self, provider: Provider) -> None:
        """Return what `spend` took for a request that was never sent."""
        bucket = self._buckets.get(provider)
        if bucket is not None:
            bucket.refund()
        if provider == Provider.TIDAL and self._tidal_total is not None:
            self._tidal_total.refund()

    async def _take_shared(
        self, total: TokenBucket, provider: Provider, *, limit: float, waited: float
    ) -> None:
        # Taken only at the moment of sending, never claimed ahead, since search may spend the
        # token that was due.
        while not total.take():
            due = total.seconds_until_token()
            if due is None or waited + due > limit:
                raise _over_budget(provider, limit=limit, bucket=total)
            pause = max(due, _RECHECK_SECONDS)
            await self._sleep(pause)
            waited += pause

    def counting_only(self) -> OutboundBudget:
        """Return a budget that counts requests on the same total, and never waits or refuses."""
        return OutboundBudget({}, tidal_total=self._tidal_total)


def _over_budget(provider: Provider, *, limit: float, bucket: TokenBucket) -> OverBudgetError:
    due = bucket.seconds_until_token()
    msg = f"no outbound budget left for {provider.value} within {limit} s"
    return OverBudgetError(msg, retry_after_seconds=DEFAULT_WAIT_SECONDS if due is None else due)


# No bucket for any service, for an adapter called outside the app.
UNLIMITED = OutboundBudget({})


# What one search costs each service in outbound requests, before any region fallback.
# TIDAL looks up the found tracks' artists in a second request.
REQUESTS_PER_SEARCH: dict[Provider, int] = {Provider.TIDAL: 2}


def search_cost(providers: list[Provider], inline: Container[Provider]) -> int:
    """Return what a search costs its caller's limit: the outbound requests it expects.

    A search that calls no service still costs one, so a caller cannot send unlimited
    requests to the route itself.

    Args:
        providers: The requested services, possibly repeated.
        inline: The services that search in the app.

    Returns:
        int: The expected outbound requests, at least one.
    """
    called = {p for p in providers if p in inline}
    return max(1, sum(REQUESTS_PER_SEARCH.get(p, 1) for p in called))
