"""Fetch a title and artwork for a pasted URL. Failure is a link with no title, never an error."""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass, field, replace
from typing import TYPE_CHECKING, Literal
from urllib.parse import urlsplit

from crosstune.links.detect import detect_provider, normalize_url
from crosstune.links.fetch import get_json, read_page_text, sendable_text
from crosstune.links.opengraph import parse_open_graph
from crosstune.links.slippery_hill import page_details, parse_tune_page
from crosstune.vocabulary import LIMITS

if TYPE_CHECKING:
    import httpx2

log = logging.getLogger(__name__)

OEMBED_ENDPOINTS = {
    "youtube": "https://www.youtube.com/oembed",
    "spotify": "https://open.spotify.com/oembed",
    "soundcloud": "https://soundcloud.com/oembed",
}
ITUNES_LOOKUP = "https://itunes.apple.com/lookup"
ARCHIVE_METADATA = "https://archive.org/metadata/{identifier}/metadata"
ARCHIVE_ARTWORK = "https://archive.org/services/img/{identifier}"
# How many per-phase timeouts one whole resolve may take, redirects and all.
RESOLVE_DEADLINE_TIMEOUTS = 3
LINK_LIMITS = LIMITS["recording_links"]


@dataclass(frozen=True)
class ResolvedLink:
    """The outcome of resolving a pasted URL: what we could tell about it."""

    url: str
    provider: str
    provider_ref: str | None
    title: str | None
    artwork_url: str | None
    key: str | None = None
    mode: str | None = None
    tunings: dict[str, dict[str, str]] = field(default_factory=dict)
    # Each only as the service gives it apart from the other, never cut out of `title`.
    track_title: str | None = None
    performer: str | None = None
    # Whether the link's page was fetched and read as a tune page. Never sent to a client.
    page_read: bool = False


def unresolved_link(url: str) -> ResolvedLink:
    """What a URL yields with nothing fetched: canonical form, detected provider, no title."""
    provider, ref = detect_provider(url)
    return ResolvedLink(
        url=normalize_url(url, provider, ref),
        provider=provider,
        provider_ref=ref,
        title=None,
        artwork_url=None,
    )


@dataclass(frozen=True)
class MetadataRequest:
    """The one request a link's lookup sends: an endpoint, its query, and the answer's kind."""

    url: str
    params: dict[str, str]
    kind: Literal["json", "html"]


def metadata_request(link: ResolvedLink) -> MetadataRequest | None:
    """Name the request that fetches a link's title, artwork, and item ID.

    Args:
        link: The link as detection and cleanup give it.

    Returns:
        MetadataRequest | None: The request, or None when the link needs no fetch, as a
            Slippery-Hill file link, whose item ID is in its address.
    """
    if link.provider in OEMBED_ENDPOINTS:
        return MetadataRequest(
            url=OEMBED_ENDPOINTS[link.provider],
            params={"url": link.url, "format": "json"},
            kind="json",
        )
    if link.provider == "apple_music" and link.provider_ref:
        return MetadataRequest(url=ITUNES_LOOKUP, params={"id": link.provider_ref}, kind="json")
    if link.provider == "internet_archive" and link.provider_ref:
        return MetadataRequest(
            url=ARCHIVE_METADATA.format(identifier=link.provider_ref), params={}, kind="json"
        )
    if link.provider == "slippery_hill" and link.provider_ref is not None:
        return None
    return MetadataRequest(url=link.url, params={}, kind="html")


def read_metadata(link: ResolvedLink, body: object) -> ResolvedLink:
    """Read the answer to a link's `metadata_request` into the link, within the column limits.

    Args:
        link: The link as detection and cleanup give it.
        body: The parsed JSON answer to a JSON request, or the page text of a page request.

    Returns:
        ResolvedLink: The link with the title, artwork, and item ID the answer gives, and
            for a Slippery-Hill page its key and tunings.

    Raises:
        ValueError: If the answer is not the shape its service sends.
    """
    read = _read(link, body)
    title, artwork, ref = read.title, read.artwork_url, read.provider_ref
    return replace(
        read,
        title=_cut_to_title_limit(title),
        track_title=_cut_to_title_limit(read.track_title),
        performer=_cut_to_title_limit(read.performer),
        # A ref or artwork address cut short would point somewhere else, so one that
        # outgrows its column is dropped instead.
        artwork_url=artwork
        if artwork is None or len(artwork) <= LINK_LIMITS["artwork_url"]
        else None,
        provider_ref=ref if ref is None or len(ref) <= LINK_LIMITS["provider_ref"] else None,
    )


def _cut_to_title_limit(text: str | None) -> str | None:
    return text[: LINK_LIMITS["title"]] if text else text


async def resolve_link(
    url: str,
    client: httpx2.AsyncClient,
    timeout: float,  # noqa: ASYNC109 -- forwarded to httpx2's per-request timeout, not asyncio cancellation
) -> ResolvedLink:
    """Detect the provider, canonicalize the URL, and try to fetch metadata.

    `timeout` bounds each network phase, which a server can stretch forever by
    trickling bytes, so the whole fetch also runs under a deadline of a few of them.
    """
    link = unresolved_link(url)
    request = metadata_request(link)
    if request is None:
        return link
    try:
        async with asyncio.timeout(timeout * RESOLVE_DEADLINE_TIMEOUTS):
            if request.kind == "json":
                body: object = await get_json(
                    client, request.url, params=request.params or None, timeout=timeout
                )
            else:
                body = await read_page(client, request.url, timeout)
            # Up to MAX_PAGE_BYTES of pure-Python parsing, kept off the event loop.
            return await asyncio.to_thread(read_metadata, link, body)
    except Exception:  # noqa: BLE001  -- any upstream failure degrades to an untitled link
        log.warning(
            "link resolution failed",
            extra={"host": _host(link.url), "provider": link.provider},
        )
    return link


def _host(url: str) -> str | None:
    """Name the URL's host for a log line, or None for an address that cannot be parsed."""
    try:
        return urlsplit(url).hostname
    except ValueError:
        return None


def _read(link: ResolvedLink, body: object) -> ResolvedLink:
    """Read into the link what `body` gives, before any column limit applies."""
    if link.provider == "slippery_hill":
        tune_page = parse_tune_page(_page_text(body))
        details = page_details(tune_page)
        return replace(
            link,
            title=tune_page.title,
            track_title=tune_page.tune,
            performer=tune_page.artist,
            provider_ref=tune_page.ref,
            key=details.key,
            mode=details.mode,
            tunings=details.tunings,
            page_read=tune_page.is_site_page,
        )
    if link.provider in OEMBED_ENDPOINTS:
        answer = _json_object(body)
        title = sendable_text(answer.get("title"))
        # Only Spotify names a track alone. YouTube gives a video's title and SoundCloud
        # joins the uploader into its title.
        is_spotify_track = link.provider == "spotify" and (link.provider_ref or "").startswith(
            "track:"
        )
        return replace(
            link,
            title=title,
            track_title=title if is_spotify_track else None,
            artwork_url=sendable_text(answer.get("thumbnail_url")),
        )
    if link.provider == "apple_music" and link.provider_ref:
        track, album, artist, artwork = _itunes(_json_object(body))
        # An album has no track to name or to have performed.
        return replace(
            link,
            title=_joined(track or album, artist),
            track_title=track,
            performer=artist if track else None,
            artwork_url=artwork,
        )
    if link.provider == "internet_archive" and link.provider_ref:
        # An item can be a whole concert, and its creator a collector or uploader, so neither
        # is taken for a track's name or performer.
        title, artwork = _internet_archive(_json_object(body), link.provider_ref)
        return replace(link, title=title, artwork_url=artwork)
    page = parse_open_graph(_page_text(body))
    ref = page.bandcamp_ref if link.provider == "bandcamp" else link.provider_ref
    return replace(link, title=page.title, artwork_url=page.image, provider_ref=ref)


def _json_object(body: object) -> dict[str, object]:
    if not isinstance(body, dict):
        msg = f"expected a JSON object, got {type(body).__name__}"
        raise ValueError(msg)  # noqa: TRY004  -- every unreadable answer raises one error type
    return body


def _page_text(body: object) -> str:
    if not isinstance(body, str):
        msg = f"expected page text, got {type(body).__name__}"
        raise ValueError(msg)  # noqa: TRY004  -- every unreadable answer raises one error type
    return body


def _joined(name: str | None, by: str | None) -> str | None:
    return f"{name} - {by}" if name and by else name or by


def _itunes(
    answer: dict[str, object],
) -> tuple[str | None, str | None, str | None, str | None]:
    results = answer.get("results")
    if not isinstance(results, list) or not results or not isinstance(results[0], dict):
        return None, None, None, None
    item = results[0]
    return (
        sendable_text(item.get("trackName")),
        sendable_text(item.get("collectionName")),
        sendable_text(item.get("artistName")),
        sendable_text(item.get("artworkUrl100")),
    )


def _first_text(value: object) -> str | None:
    if isinstance(value, list):
        value = value[0] if value else None
    return sendable_text(value)


def _internet_archive(answer: dict[str, object], identifier: str) -> tuple[str | None, str | None]:
    # The item page's og:title carries a site suffix; the metadata API has clean fields.
    meta = answer.get("result")
    # An unknown identifier still answers 200, with an error message and no result.
    if not isinstance(meta, dict) or not meta:
        return None, None
    name = _first_text(meta.get("title"))
    creator = _first_text(meta.get("creator"))
    return _joined(name, creator), ARCHIVE_ARTWORK.format(identifier=identifier)


async def read_page(
    client: httpx2.AsyncClient,
    url: str,
    timeout: float,  # noqa: ASYNC109 -- forwarded to httpx2's per-request timeout, not asyncio cancellation
    *,
    follow_redirects: bool = True,
) -> str:
    """Fetch a page as text, reading no more of it than a link lookup needs.

    Args:
        client: The outbound client, which enforces the address policy.
        url: The page's address.
        timeout: The per-request timeout in seconds.
        follow_redirects: Whether to request a redirect's target at once. When False, a
            redirect raises, and its response's `next_request` names the target.

    Returns:
        str: The start of the page, decoded.

    Raises:
        httpx2.HTTPStatusError: If the answer is not a success.
    """
    async with client.stream(
        "GET",
        url,
        timeout=timeout,
        headers={"Accept": "text/html"},
        follow_redirects=follow_redirects,
    ) as response:
        response.raise_for_status()
        return await read_page_text(response)
