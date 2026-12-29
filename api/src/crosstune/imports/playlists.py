"""Read the tracks of an Apple Music or TIDAL playlist, one part at a time.

The address of every request is built from the parsed link, so a client's own address is never
opened. No error or log line here may hold a link, an ID, a position, or a name.
"""

from __future__ import annotations

import asyncio
import logging
import re
from contextlib import contextmanager
from dataclasses import dataclass
from typing import TYPE_CHECKING
from urllib.parse import quote

import httpx2

from crosstune.errors import (
    AppError,
    LimitReason,
    NotFoundError,
    PlaylistReadError,
    PlaylistTimeoutError,
    ServiceUnavailableError,
    TooManyRequestsError,
)
from crosstune.http import BlockedAddressError
from crosstune.imports.schemas import FoundTune, PlaylistResponse
from crosstune.links.fetch import get_json
from crosstune.links.search import tidal
from crosstune.links.search.budget import OutboundBudget, OverBudgetError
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
from crosstune.names import WHITESPACE
from crosstune.vocabulary import LIMITS, PLAYLIST_POSITION_PATTERN, Provider

if TYPE_CHECKING:
    from collections.abc import Awaitable, Callable, Generator, Mapping

    from crosstune.links.search.backoff import Backoff
    from crosstune.links.search.budget import TokenBucket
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
# A first part asks TIDAL for the tracks, then the name. The smallest budget has one request at
# once and the next 2 seconds later, so a search's shorter wait would never leave time for the
# name. The rest covers a few callers at once.
PLAYLIST_WAIT_SECONDS = 5.0
# How long to wait when a service says that it is busy but not for how long.
_BUSY_WAIT_SECONDS = 5.0

# Matched against the link as written. A URL parser drops tabs, line breaks, and leading control
# characters, so it would accept links that the clients refuse. ASCII, since a few other letters
# match an ASCII one when case is ignored.
_APPLE_LINK = re.compile(
    r"(?i:https?://(?:www\.|m\.)?music\.apple\.com)"
    r"/(?:(?P<storefront>[A-Za-z]{2})/)?playlist/(?:[^/?#]+/)?(?P<id>pl\.[A-Za-z0-9-]+)/?"
    r"(?:[?#].*)?",
    re.ASCII | re.DOTALL,
)
_TIDAL_LINK = re.compile(
    r"(?i:https?://(?:www\.|m\.)?(?:listen\.)?tidal\.com)"
    r"(?:/browse)?/playlist/(?P<id>[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12})/?"
    r"(?:[?#].*)?",
    re.ASCII | re.DOTALL,
)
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
    link = url.strip(WHITESPACE)
    if parsed := _APPLE_LINK.fullmatch(link):
        storefront = parsed["storefront"] or DEFAULT_STOREFRONT
        return PlaylistRef(Provider.APPLE_MUSIC, parsed["id"], storefront.lower())
    if parsed := _TIDAL_LINK.fullmatch(link):
        return PlaylistRef(Provider.TIDAL, parsed["id"])
    return None


def playlist_budget(
    buckets: dict[Provider, TokenBucket],
    *,
    tidal_total: TokenBucket | None = None,
    sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
) -> OutboundBudget:
    """Build a budget for playlist reads, so they never spend what search needs.

    Args:
        buckets: The requests that playlist reads may send to each service.
        tidal_total: The count of every TIDAL request the app makes, which each read waits for.
        sleep: Waits for a request that is due soon, injected by tests.

    Returns:
        OutboundBudget: The budget.
    """
    return OutboundBudget(
        buckets,
        max_wait=PLAYLIST_WAIT_SECONDS,
        sleep=sleep,
        tidal_total=tidal_total,
        waits_for_total=True,
    )


async def read_playlist(  # noqa: PLR0913 -- every option after the position is keyword-only
    ref: PlaylistRef,
    start_position: str | None,
    *,
    tokens: SearchTokens,
    client: httpx2.AsyncClient,
    budget: OutboundBudget,
    search_backoff: Backoff,
    playlist_backoff: Backoff,
    timeout: float,  # noqa: ASYNC109 -- bounds each request, not the waits for the budget
) -> PlaylistResponse:
    """Read one part of a playlist, in the playlist's order.

    Args:
        ref: The playlist.
        start_position: The `next_position` of the part before, or None for the first part,
            which also gives the playlist's name when the service gives it.
        tokens: The services' credentials.
        client: The outbound HTTP client.
        budget: The budget for playlist reads.
        search_backoff: The holds that search set. A playlist read honors them and never sets
            one, so an import cannot stop search.
        playlist_backoff: The holds that playlist reads set and honor.
        timeout: Seconds each request may take.

    Returns:
        PlaylistResponse: The tracks, and where the next part starts.

    Raises:
        NotFoundError: The playlist is missing or private, or the position is not one of its own.
        TooManyRequestsError: The budget is empty, or the service asked for a wait.
        PlaylistReadError: The service gave no usable answer about the tracks.
        PlaylistTimeoutError: The service did not answer in time about the tracks.
        ServiceUnavailableError: The API has no credentials for the service.
    """
    token = tokens.apple_music if ref.provider == Provider.APPLE_MUSIC else tokens.tidal
    if token is None:
        msg = f"Reading {ref.provider.value} playlists is not available"
        raise ServiceUnavailableError(msg)
    service = _Service(
        provider=ref.provider,
        token=token,
        client=client,
        budget=budget,
        search_backoff=search_backoff,
        playlist_backoff=playlist_backoff,
        timeout=timeout,
    )
    service.refuse_if_held()
    if ref.provider == Provider.APPLE_MUSIC:
        return await _read_apple_music(ref, start_position, service=service)
    return await _read_tidal(ref, start_position, service=service)


async def _read_apple_music(
    ref: PlaylistRef, start_position: str | None, *, service: _Service
) -> PlaylistResponse:
    if start_position is not None and not _APPLE_POSITION.fullmatch(start_position):
        raise NotFoundError(_NOT_FOUND)
    url = APPLE_PLAYLIST_URL.format(storefront=ref.storefront, id=ref.playlist_id)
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
    has_details = any(
        field(playlist_entry, "attributes") for playlist_entry in items(field(body, "data"))
    )
    tracks = _tracks_with_a_title(
        tracks,
        body,
        provider=ref.provider,
        video_type="music-videos",
        has_details=has_details,
    )
    next_position = _next_offset(body, start_position)
    name = None
    if start_position is None:
        body = await service.get_details(url, {})
        name = _playlist_name(next(iter(items(field(body, "data"))), None))
    return PlaylistResponse(name=name, tracks=tracks, next_position=next_position)


def _next_offset(body: object, start_position: str | None) -> str | None:
    next_position = field(body, "next")
    if next_position is None:
        return None
    parsed = _APPLE_NEXT.search(next_position) if isinstance(next_position, str) else None
    # A place that does not move on would send the client round the same part for ever.
    # An empty part could do so as well, with a place that always moves.
    if (
        parsed is None
        or int(parsed["offset"]) <= int(start_position or 0)
        or not field(body, "data")
    ):
        raise _unreadable(Provider.APPLE_MUSIC)
    return parsed["offset"]


async def _read_tidal(
    ref: PlaylistRef, start_position: str | None, *, service: _Service
) -> PlaylistResponse:
    url = TIDAL_PLAYLIST_URL.format(id=ref.playlist_id)
    country = {"countryCode": FALLBACK_COUNTRY}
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
    # By ID alone, so details under a new type still count as details.
    has_details = any(
        field(resource, "attributes") and field(resource, "id") == field(playlist_entry, "id")
        for playlist_entry in items(field(body, "data"))
        for resource in included
    )
    tracks = _tracks_with_a_title(
        tracks, body, provider=ref.provider, video_type="videos", has_details=has_details
    )
    next_position = _next_cursor(body, start_position)
    name = None
    if start_position is None:
        body = await service.get_details(url, country)
        name = _playlist_name(field(body, "data"))
    return PlaylistResponse(name=name, tracks=tracks, next_position=next_position)


def _next_cursor(body: object, start_position: str | None) -> str | None:
    if field(field(body, "links"), "next") is None:
        return None
    next_position = text(field(field(field(body, "links"), "meta"), "nextCursor"))
    # The client sends the position back, and the request takes only this form. A cursor's order
    # is not known, so an empty part is what shows a playlist that never ends.
    if (
        next_position is None
        or next_position == start_position
        or not re.fullmatch(PLAYLIST_POSITION_PATTERN, next_position)
        or not field(body, "data")
    ):
        raise _unreadable(Provider.TIDAL)
    return next_position


def _playlist_name(data: object) -> str | None:
    name = text(field(field(data, "attributes"), "name"))
    return name[: LIMITS["lists"]["name"]] if name else None


def _entries(body: object, *, provider: Provider) -> list[object]:
    data = field(body, "data")
    if not isinstance(data, list):
        raise _unreadable(provider)
    return data


def _tracks_with_a_title(
    tracks: list[FoundTune | None],
    body: object,
    *,
    provider: Provider,
    video_type: str,
    has_details: bool,
) -> list[FoundTune]:
    """Keep the tracks that have a title.

    `has_details` is whether the service describes any entry. A track that it removed stays in
    the playlist with no details.

    Raises:
        PlaylistReadError: The service describes entries, but none is a track with a title or a
            video, so it changed its format. An empty answer would hide that.
    """
    has_video = any(
        field(playlist_entry, "type") == video_type for playlist_entry in items(field(body, "data"))
    )
    if has_details and not any(tracks) and not has_video:
        raise _unreadable(provider)
    return [track for track in tracks if track is not None]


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
    search_backoff: Backoff
    playlist_backoff: Backoff
    timeout: float

    def refuse_if_held(self) -> None:
        """Refuse while the service has asked for a wait.

        Raises:
            TooManyRequestsError: A 429 to a search or a playlist read still holds the service.
        """
        held_seconds = max(
            self.search_backoff.seconds_left(self.provider),
            self.playlist_backoff.seconds_left(self.provider),
        )
        if held_seconds > 0:
            raise TooManyRequestsError(held_seconds, reason=LimitReason.IMPORT_PLAYLIST_HOLD)

    async def get(self, url: str, params: Mapping[str, str]) -> object:
        """Fetch one JSON answer about the playlist, within the budget.

        Raises:
            NotFoundError: The service has no such playlist for the public.
            TooManyRequestsError: The budget is empty, or the service asked for a wait.
            PlaylistReadError: The service gave no usable answer.
            PlaylistTimeoutError: The service did not answer in time.
        """
        with _service_errors(self.provider, backoff=self.playlist_backoff), auth_errors(self.token):
            # Before the token is asked for, since a search waits while another request gets it.
            await self.budget.spend(self.provider)
            # Another request may have got a 429 during that wait.
            try:
                self.refuse_if_held()
            except TooManyRequestsError:
                self.budget.refund(self.provider)
                raise
            # The request's own timeout bounds each phase, which slow bytes can stretch.
            async with asyncio.timeout(self.timeout):
                headers = await self._headers()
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

    async def get_details(self, url: str, params: Mapping[str, str]) -> object:
        """Fetch what the service says of the playlist itself, or None when it does not say.

        The tracks are read by then, and are worth more than the name.
        """
        try:
            return await self.get(url, params)
        except AppError as error:
            log.info(
                "playlist read without its name",
                extra={"provider": self.provider.value, "status": error.status},
            )
            return None

    async def _headers(self) -> dict[str, str]:
        if isinstance(self.token, AppleMusicToken):
            return {"Authorization": f"Bearer {self.token.get()}"}
        access_token = await self.token.get(self.client, self.timeout, self.budget.counting_only())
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
def _service_errors(provider: Provider, *, backoff: Backoff) -> Generator[None]:
    """Turn every failure of a request to the service into the API's own error for it.

    A 429 also holds the service in `backoff`. Each is raised with no cause, since the cause
    names the playlist's address.
    """
    try:
        yield
    except OverBudgetError as error:
        raise TooManyRequestsError(
            error.retry_after_seconds, reason=LimitReason.IMPORT_PLAYLIST_BUDGET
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
        seconds = backoff.hold_if_limited(provider, error, default=_BUSY_WAIT_SECONDS)
        if seconds is not None:
            raise TooManyRequestsError(seconds, reason=LimitReason.IMPORT_PLAYLIST_HOLD) from None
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
        if isinstance(error, TimeoutError | httpx2.TimeoutException):
            raise PlaylistTimeoutError from None
        raise PlaylistReadError from None


def _unreadable(provider: Provider) -> PlaylistReadError:
    log.warning("playlist answer has another shape", extra={"provider": provider.value})
    return PlaylistReadError()
