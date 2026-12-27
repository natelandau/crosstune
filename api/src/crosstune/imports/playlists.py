"""Read the tracks of an Apple Music or TIDAL playlist, one part at a time.

The address of every request is built from the parsed link, so a client's own address is never
opened. No error or log line here may hold a link, an ID, a position, or a name.
"""

from __future__ import annotations

import asyncio
import logging
import re
import time
from contextlib import contextmanager
from dataclasses import dataclass
from typing import TYPE_CHECKING
from urllib.parse import quote, urlsplit

import httpx2

from crosstune.errors import (
    LimitReason,
    NotFoundError,
    PlaylistReadError,
    ServiceUnavailableError,
    TooManyRequestsError,
)
from crosstune.http import BlockedAddressError
from crosstune.imports.schemas import FoundTune, PlaylistResponse
from crosstune.links.detect import detect_provider
from crosstune.links.fetch import get_json
from crosstune.links.search import tidal
from crosstune.links.search.budget import OutboundBudget, OverBudgetError, TokenBucket
from crosstune.links.search.tokens import AppleMusicToken
from crosstune.links.search.types import (
    FALLBACK_COUNTRY,
    SearchAuthError,
    auth_errors,
    build_hit,
    field,
    items,
    text,
)
from crosstune.rest import wait_seconds
from crosstune.vocabulary import LIMITS, PLAYLIST_POSITION_PATTERN, Provider

if TYPE_CHECKING:
    from collections.abc import Awaitable, Callable, Generator, Mapping

    from crosstune.links.search.backoff import Backoff
    from crosstune.links.search.registry import SearchTokens
    from crosstune.links.search.tokens import TidalToken

log = logging.getLogger(__name__)

APPLE_PLAYLIST_URL = "https://api.music.apple.com/v1/catalog/{storefront}/playlists/{id}"
TIDAL_PLAYLIST_URL = "https://openapi.tidal.com/v2/playlists/{id}"
DEFAULT_STOREFRONT = "us"
# The most tracks Apple gives in one answer. TIDAL's page has a fixed size.
_APPLE_PAGE_SIZE = 300
# One Apple track is about 1 KB, so 300 are over the usual cap. Six times that leaves room for
# long names and previews.
MAX_PLAYLIST_BYTES = 2_000_000
# A first part asks TIDAL for the name and the tracks, and sometimes for a token before them. The
# smallest budget has one request at once and the next 2 seconds later, so a search's shorter
# wait would refuse every first part.
PLAYLIST_WAIT_SECONDS = 5.0
# How long to wait when a service says that it is busy but not for how long.
_BUSY_WAIT_SECONDS = 5.0

_APPLE_PATH = re.compile(
    r"/(?:(?P<storefront>[A-Za-z]{2})/)?playlist/(?:[^/]+/)?(?P<id>pl\.[A-Za-z0-9-]+)/?"
)
_TIDAL_REF = re.compile(r"playlist:(?P<id>[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12})")
_APPLE_POSITION = re.compile(r"[0-9]{1,9}")
_APPLE_NEXT = re.compile(r"[?&]offset=(?P<offset>[0-9]{1,9})(?:&|$)")

_NOT_FOUND = "The playlist does not exist or is private"


@dataclass(frozen=True)
class PlaylistRef:
    """The playlist a link names. The storefront is Apple Music's country, unused for TIDAL."""

    provider: Provider
    playlist_id: str
    storefront: str = DEFAULT_STOREFRONT


def parse_playlist(url: str) -> PlaylistRef | None:
    """Find the playlist a pasted link names.

    Args:
        url: The link as the person pasted it.

    Returns:
        PlaylistRef | None: The playlist, or None for a link to anything but an Apple Music or
            TIDAL playlist.
    """
    provider, ref = detect_provider(url)
    if provider == Provider.APPLE_MUSIC:
        # The path is matched as written, so an escaped separator never fits.
        if (parsed := _APPLE_PATH.fullmatch(urlsplit(url).path)) is None:
            return None
        storefront = parsed["storefront"] or DEFAULT_STOREFRONT
        return PlaylistRef(Provider.APPLE_MUSIC, parsed["id"], storefront.lower())
    if provider == Provider.TIDAL and (parsed := _TIDAL_REF.fullmatch(ref or "")):
        return PlaylistRef(Provider.TIDAL, parsed["id"])
    return None


def playlist_budget(
    *,
    burst: int,
    per_second: float,
    clock: Callable[[], float] = time.monotonic,
    sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
) -> OutboundBudget:
    """Build a budget for playlist reads, so they never spend what search needs.

    Only TIDAL has a bucket: its limit is low, and a long playlist takes many requests.

    Args:
        burst: How many TIDAL requests may go out at once.
        per_second: How many TIDAL requests may go out each second after that.
        clock: A monotonic clock, injected by tests.
        sleep: Waits for a request that is due soon, injected by tests.

    Returns:
        OutboundBudget: The budget.
    """
    bucket = TokenBucket(burst=burst, per_second=per_second, clock=clock)
    return OutboundBudget({Provider.TIDAL: bucket}, max_wait=PLAYLIST_WAIT_SECONDS, sleep=sleep)


async def read_playlist(
    ref: PlaylistRef,
    start_position: str | None,
    *,
    tokens: SearchTokens,
    client: httpx2.AsyncClient,
    budget: OutboundBudget,
    backoff: Backoff,
    timeout: float,  # noqa: ASYNC109 -- bounds each request, not the waits for the budget
) -> PlaylistResponse:
    """Read one part of a playlist, in the playlist's order.

    Args:
        ref: The playlist.
        start_position: The `next_position` of the part before, or None for the first part,
            which also gives the playlist's name.
        tokens: The services' credentials.
        client: The outbound HTTP client.
        budget: The budget for playlist reads.
        backoff: The holds that search set. A playlist read honors them and never sets one.
        timeout: Seconds each request may take.

    Returns:
        PlaylistResponse: The tracks, and where the next part starts.

    Raises:
        NotFoundError: The playlist is missing or private, or the position is not one of its own.
        TooManyRequestsError: The budget is empty, or the service asked for a wait.
        PlaylistReadError: The service gave no usable answer.
        ServiceUnavailableError: The API has no credentials for the service.
    """
    token = tokens.apple_music if ref.provider == Provider.APPLE_MUSIC else tokens.tidal
    if token is None:
        msg = f"Reading {ref.provider.value} playlists is not available"
        raise ServiceUnavailableError(msg)
    held_seconds = backoff.seconds_left(ref.provider)
    if held_seconds > 0:
        raise TooManyRequestsError(held_seconds, reason=LimitReason.IMPORT_PLAYLIST)
    service = _Service(
        provider=ref.provider, token=token, client=client, budget=budget, timeout=timeout
    )
    if ref.provider == Provider.APPLE_MUSIC:
        return await _read_apple_music(ref, start_position, service=service)
    return await _read_tidal(ref, start_position, service=service)


async def _read_apple_music(
    ref: PlaylistRef, start_position: str | None, *, service: _Service
) -> PlaylistResponse:
    if start_position is not None and not _APPLE_POSITION.fullmatch(start_position):
        raise NotFoundError(_NOT_FOUND)
    url = APPLE_PLAYLIST_URL.format(storefront=ref.storefront, id=ref.playlist_id)
    name = None
    if start_position is None:
        body = await service.get(url, {})
        name = text(
            field(field(next(iter(items(field(body, "data"))), None), "attributes"), "name")
        )
    page_position = {} if start_position is None else {"offset": start_position}
    body = await service.get(f"{url}/tracks", {"limit": str(_APPLE_PAGE_SIZE), **page_position})
    tracks = [
        _found_tune(
            field(data, "url"),
            provider=ref.provider,
            title=field(data, "name"),
            performer=field(data, "artistName"),
        )
        for playlist_entry in _entries(body, provider=ref.provider)
        # "songs" is Apple's name for the catalog type, not ours.
        if field(playlist_entry, "type") == "songs"
        for data in [field(playlist_entry, "attributes")]
    ]
    return PlaylistResponse(
        name=name,
        tracks=[track for track in tracks if track is not None],
        next_position=_next_offset(body, start_position),
    )


def _next_offset(body: object, start_position: str | None) -> str | None:
    next_position = field(body, "next")
    if next_position is None:
        return None
    parsed = _APPLE_NEXT.search(next_position) if isinstance(next_position, str) else None
    # A place that does not move on would send the client round the same part for ever.
    if parsed is None or int(parsed["offset"]) <= int(start_position or 0):
        raise _unreadable(Provider.APPLE_MUSIC)
    return parsed["offset"]


async def _read_tidal(
    ref: PlaylistRef, start_position: str | None, *, service: _Service
) -> PlaylistResponse:
    url = TIDAL_PLAYLIST_URL.format(id=ref.playlist_id)
    country = {"countryCode": FALLBACK_COUNTRY}
    name = None
    if start_position is None:
        body = await service.get(url, country)
        name = text(field(field(field(body, "data"), "attributes"), "name"))
    page_position = {} if start_position is None else {"page[cursor]": start_position}
    body = await service.get(
        f"{url}/relationships/items", {**country, "include": "items.artists", **page_position}
    )
    included = items(field(body, "included"))
    included_tracks = {
        text(field(resource, "id")): resource
        for resource in included
        if field(resource, "type") == "tracks"
    }
    artists = tidal.credited_artists(list(included_tracks.values()), included)
    tracks = [
        _found_tune(
            tidal.TRACK_URL.format(id=quote(track_id, safe="")),
            provider=ref.provider,
            title=tidal.track_title(field(included_tracks.get(track_id), "attributes")),
            performer=artists.get(track_id),
        )
        for playlist_entry in _entries(body, provider=ref.provider)
        if field(playlist_entry, "type") == "tracks"
        and (track_id := text(field(playlist_entry, "id")))
    ]
    return PlaylistResponse(
        name=name,
        tracks=[track for track in tracks if track is not None],
        next_position=_next_cursor(field(body, "links"), start_position),
    )


def _next_cursor(links: object, start_position: str | None) -> str | None:
    if field(links, "next") is None:
        return None
    next_position = text(field(field(links, "meta"), "nextCursor"))
    # The client sends the position back, and the request takes only this form.
    if (
        next_position is None
        or next_position == start_position
        or not re.fullmatch(PLAYLIST_POSITION_PATTERN, next_position)
    ):
        raise _unreadable(Provider.TIDAL)
    return next_position


def _entries(body: object, *, provider: Provider) -> list[object]:
    data = field(body, "data")
    if not isinstance(data, list):
        raise _unreadable(provider)
    return data


def _found_tune(
    url: object, *, provider: Provider, title: object, performer: object
) -> FoundTune | None:
    """Build the tune of one track, or None for a track with no usable title."""
    title, performer = text(title), text(performer)
    if title is None:
        return None
    hit = build_hit(url, provider=provider.value, title=title)
    return FoundTune(
        title=title[: LIMITS["tunes"]["title"]],
        key=None,
        modes=[],
        tuning=None,
        status=None,
        genre=None,
        tune_type=None,
        learned_from_names=[],
        performer=performer[: LIMITS["recordings"]["players"]] if performer else None,
        # An address cut short would point somewhere else.
        url=hit.url if hit and len(hit.url) <= LIMITS["recording_links"]["url"] else None,
        hard_to_read=False,
        position=None,
        not_imported=[],
    )


@dataclass(frozen=True)
class _Service:
    """One music service, as one playlist read calls it."""

    provider: Provider
    token: AppleMusicToken | TidalToken
    client: httpx2.AsyncClient
    budget: OutboundBudget
    timeout: float

    async def get(self, url: str, params: Mapping[str, str]) -> object:
        """Fetch one JSON answer about the playlist, within the budget.

        Raises:
            NotFoundError: The service has no such playlist for the public.
            TooManyRequestsError: The budget is empty, or the service asked for a wait.
            PlaylistReadError: The service gave no usable answer.
        """
        with _service_errors(self.provider), auth_errors(self.token):
            headers = await self._headers()
            await self.budget.spend(self.provider)
            # The request's own timeout bounds each phase, which slow bytes can stretch.
            async with asyncio.timeout(self.timeout):
                try:
                    return await get_json(
                        self.client,
                        url,
                        params=params,
                        headers=headers,
                        timeout=self.timeout,
                        max_bytes=MAX_PLAYLIST_BYTES,
                    )
                except httpx2.HTTPStatusError as error:
                    self._raise_if_not_found(error.response.status_code)
                    raise

    async def _headers(self) -> dict[str, str]:
        if isinstance(self.token, AppleMusicToken):
            return {"Authorization": f"Bearer {self.token.get()}"}
        access_token = await self.token.get(self.client, self.timeout, self.budget)
        return {"Authorization": f"Bearer {access_token}", "Accept": tidal.JSON_API}

    def _raise_if_not_found(self, status: int) -> None:
        if status == httpx2.codes.NOT_FOUND:
            raise NotFoundError(_NOT_FOUND) from None
        # Every part of the address but the ID, the storefront, and the position is fixed, so a
        # 400 refuses one of these. TIDAL answers 403 for a playlist that is not public. Logged,
        # since either could also be a fault of the API's own.
        if status == httpx2.codes.BAD_REQUEST or (
            status == httpx2.codes.FORBIDDEN and self.provider == Provider.TIDAL
        ):
            log.warning(
                "playlist refused", extra={"provider": self.provider.value, "status": status}
            )
            raise NotFoundError(_NOT_FOUND) from None


@contextmanager
def _service_errors(provider: Provider) -> Generator[None]:
    """Turn every failure of a request to the service into the API's own error for it.

    Each is raised with no cause, since the cause names the playlist's address.
    """
    try:
        yield
    except OverBudgetError as error:
        raise TooManyRequestsError(
            error.retry_after_seconds, reason=LimitReason.IMPORT_PLAYLIST
        ) from None
    except SearchAuthError as error:
        # ERROR because no user retry can fix the API's own credentials.
        log.error(  # noqa: TRY400
            "playlist credentials refused",
            extra={"provider": provider.value, "reason": str(error)},
        )
        raise PlaylistReadError from None
    except httpx2.HTTPStatusError as error:
        status = error.response.status_code
        log.warning("playlist read failed", extra={"provider": provider.value, "status": status})
        if status == httpx2.codes.TOO_MANY_REQUESTS:
            raise TooManyRequestsError(
                wait_seconds(error.response.headers.get("Retry-After"), default=_BUSY_WAIT_SECONDS),
                reason=LimitReason.IMPORT_PLAYLIST,
            ) from None
        raise PlaylistReadError from None
    # KeyError and TypeError: an answer to the token request with no token in it.
    except (
        TimeoutError,
        httpx2.HTTPError,
        BlockedAddressError,
        ValueError,
        KeyError,
        TypeError,
    ) as error:
        log.warning(
            "playlist read failed",
            extra={"provider": provider.value, "error_type": type(error).__name__},
        )
        raise PlaylistReadError from None


def _unreadable(provider: Provider) -> PlaylistReadError:
    log.warning("playlist answer has another shape", extra={"provider": provider.value})
    return PlaylistReadError()
