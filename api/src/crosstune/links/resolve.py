"""Fetch a title and artwork for a pasted URL. Failure is a link with no title, never an error."""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass, replace
from typing import TYPE_CHECKING, Literal
from urllib.parse import urlsplit

from crosstune.links.detect import detect_provider, normalize_url
from crosstune.links.fetch import get_json, read_page_text
from crosstune.links.opengraph import parse_open_graph
from crosstune.links.slippery_hill import parse_tune_page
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
        ResolvedLink: The link with the title, artwork, and item ID the answer gives.

    Raises:
        ValueError: If the answer is not the shape its service sends.
    """
    title, artwork, ref = _read(link, body)
    return replace(
        link,
        title=title[: LINK_LIMITS["title"]] if title else title,
        # A ref or artwork address cut short would point somewhere else, so one that
        # outgrows its column is dropped instead.
        artwork_url=artwork
        if artwork is None or len(artwork) <= LINK_LIMITS["artwork_url"]
        else None,
        provider_ref=ref if ref is None or len(ref) <= LINK_LIMITS["provider_ref"] else None,
    )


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
                body = await _read_page(client, request.url, timeout)
            # Up to MAX_PAGE_BYTES of pure-Python parsing, kept off the event loop.
            return await asyncio.to_thread(read_metadata, link, body)
    except Exception:  # noqa: BLE001  -- any upstream failure degrades to an untitled link
        log.warning(
            "link resolution failed",
            extra={"host": urlsplit(link.url).hostname, "provider": link.provider},
        )
    return link


def _read(link: ResolvedLink, body: object) -> tuple[str | None, str | None, str | None]:
    """The title, artwork, and item ID that `body` gives for `link`'s service."""
    if link.provider in OEMBED_ENDPOINTS:
        answer = _json_object(body)
        return _text(answer.get("title")), _text(answer.get("thumbnail_url")), link.provider_ref
    if link.provider == "apple_music" and link.provider_ref:
        return (*_itunes(_json_object(body)), link.provider_ref)
    if link.provider == "internet_archive" and link.provider_ref:
        return (*_internet_archive(_json_object(body), link.provider_ref), link.provider_ref)
    html = _page_text(body)
    if link.provider == "slippery_hill":
        tune = parse_tune_page(html)
        return tune.title, None, tune.ref
    page = parse_open_graph(html)
    ref = page.bandcamp_ref if link.provider == "bandcamp" else link.provider_ref
    return page.title, page.image, ref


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


def _text(value: object) -> str | None:
    return value if isinstance(value, str) and value else None


def _itunes(answer: dict[str, object]) -> tuple[str | None, str | None]:
    results = answer.get("results")
    if not isinstance(results, list) or not results or not isinstance(results[0], dict):
        return None, None
    item = results[0]
    name = _text(item.get("trackName")) or _text(item.get("collectionName"))
    artist = _text(item.get("artistName"))
    title = f"{name} - {artist}" if name and artist else name or artist
    return title, _text(item.get("artworkUrl100"))


def _first_text(value: object) -> str | None:
    if isinstance(value, list):
        value = value[0] if value else None
    return _text(value)


def _internet_archive(answer: dict[str, object], identifier: str) -> tuple[str | None, str | None]:
    # The item page's og:title carries a site suffix; the metadata API has clean fields.
    meta = answer.get("result")
    # An unknown identifier still answers 200, with an error message and no result.
    if not isinstance(meta, dict) or not meta:
        return None, None
    name = _first_text(meta.get("title"))
    creator = _first_text(meta.get("creator"))
    title = f"{name} - {creator}" if name and creator else name or creator
    return title, ARCHIVE_ARTWORK.format(identifier=identifier)


async def _read_page(
    client: httpx2.AsyncClient,
    url: str,
    timeout: float,  # noqa: ASYNC109 -- forwarded to httpx2's per-request timeout, not asyncio cancellation
) -> str:
    async with client.stream(
        "GET", url, timeout=timeout, headers={"Accept": "text/html"}
    ) as response:
        response.raise_for_status()
        return await read_page_text(response)
