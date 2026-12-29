"""Stop calling a music service for as long as it asked us to wait."""

from __future__ import annotations

import time
from typing import TYPE_CHECKING

from crosstune.rest import DEFAULT_WAIT_SECONDS, RateLimitHold

if TYPE_CHECKING:
    from collections.abc import Callable

    import httpx2

    from crosstune.vocabulary import Provider


class Backoff:
    """The music services that rate-limited the app, each with its own hold."""

    def __init__(self, *, clock: Callable[[], float] = time.monotonic) -> None:
        self._clock = clock
        self._holds: dict[Provider, RateLimitHold] = {}

    def _hold_of(self, provider: Provider) -> RateLimitHold:
        return self._holds.setdefault(provider, RateLimitHold(clock=self._clock))

    def hold(self, provider: Provider, seconds: float) -> None:
        """Leave the service alone for the given number of seconds from now."""
        self._hold_of(provider).hold(seconds)

    def hold_if_limited(
        self,
        provider: Provider,
        error: httpx2.HTTPStatusError,
        *,
        default: float = DEFAULT_WAIT_SECONDS,
    ) -> float | None:
        """Hold the service for its Retry-After when the error is a 429.

        Args:
            provider: The service that answered.
            error: The service's answer, as an error.
            default: The seconds for a missing or unreadable header.

        Returns:
            float | None: The seconds held, or None when the error is not a rate limit.
        """
        return self._hold_of(provider).hold_if_limited(error.response, default=default)

    def held(self, provider: Provider) -> bool:
        """Whether the service is still waiting out a limit."""
        return self.seconds_left(provider) > 0

    def seconds_left(self, provider: Provider) -> float:
        """Seconds until the service may be called again, 0 when it may be now."""
        hold = self._holds.get(provider)
        return 0.0 if hold is None else hold.seconds_left
