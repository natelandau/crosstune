"""Fill the key and tunings of saved Slippery-Hill links from their pages, one page at a time."""

from __future__ import annotations

import asyncio
import logging
from datetime import timedelta
from typing import TYPE_CHECKING
from urllib.parse import urlsplit

import httpx2
from sqlalchemy import func, select

from crosstune.db.base import bump_server_seq
from crosstune.db.locks import lock_user
from crosstune.jobs.schedule import claim_run, next_run
from crosstune.links.detect import (
    SLIPPERY_HILL_FILES,
    SLIPPERY_HILL_ORIGIN,
    slippery_hill_page_url,
)
from crosstune.links.resolve import (
    RESOLVE_DEADLINE_TIMEOUTS,
    read_page,
    unresolved_link,
)
from crosstune.links.slippery_hill import (
    PageDetails,
    fill_empty_details,
    page_details,
    parse_tune_page,
)
from crosstune.models import RecordingLink
from crosstune.vocabulary import Provider

if TYPE_CHECKING:
    import uuid
    from collections.abc import Awaitable, Callable
    from datetime import datetime

    from sqlalchemy import ColumnElement
    from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

log = logging.getLogger(__name__)

LINK_PAGE_FILL_RUN = "link_page_fill"
# The most often the site is asked for a page.
READ_EVERY = timedelta(seconds=20)
# How long one claim of the run lasts, far longer than a page read takes with its redirects
# and the waits before them.
LEASE = timedelta(minutes=5)
# How long one call may spend marking addresses with no page to fetch before it ends, short
# enough that a page read after it still ends within the lease.
MARK_FOR = timedelta(minutes=1)
MAX_REDIRECTS = 2
RETRY_AFTER = timedelta(days=1)

# A page that is gone, or an address with no page to read, gives a link nothing.
_NO_DETAILS = PageDetails(key=None, mode=None, tunings={})
_GONE_STATUSES = frozenset({404, 410})


async def next_link_page_fill_run(session: AsyncSession) -> datetime | None:
    """When the link page fill is next due, or None when it has never run."""
    return await next_run(session, LINK_PAGE_FILL_RUN)


async def claim_link_page_fill_run(
    sessionmaker: async_sessionmaker[AsyncSession], now: datetime
) -> bool:
    """Claim the link page fill when it is due at `now`, so only one process reads a page.

    Returns:
        bool: True when this caller claimed the run and should read a page.
    """
    return await claim_run(sessionmaker, LINK_PAGE_FILL_RUN, now, LEASE)


async def fill_next_page(
    sessionmaker: async_sessionmaker[AsyncSession],
    client: httpx2.AsyncClient,
    timeout: float,  # noqa: ASYNC109 -- forwarded to httpx2's per-request timeout and the deadline
    *,
    clock: Callable[[], datetime],
    sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
) -> timedelta:
    """Read the page of one unread link and fill every unread link that has its address.

    The address is picked at random, so a page that always fails never holds back the rest.
    An address with no page to fetch is marked read, and another is picked.

    Args:
        sessionmaker: Opens the sessions; none is open while the page is fetched.
        client: The outbound client, which enforces the address policy.
        timeout: Seconds any single network phase may take.
        clock: Gives the time the page counts as read.
        sleep: Waits the given seconds before a redirect's target is requested.

    Returns:
        timedelta: How long to wait before the next call.
    """
    loop = asyncio.get_running_loop()
    stop_at = loop.time() + MARK_FOR.total_seconds()
    while loop.time() < stop_at:
        async with sessionmaker() as session:
            url = await session.scalar(
                select(RecordingLink.url)
                .where(*_unread())
                .group_by(RecordingLink.url)
                .order_by(func.random())
                .limit(1)
            )
        if url is None:
            return RETRY_AFTER
        # The address decides what to fetch: a client names a link's provider, and a page
        # link's ref is the page's audio file.
        link = unresolved_link(url)
        if link.provider != Provider.SLIPPERY_HILL or urlsplit(link.url).path.startswith(
            SLIPPERY_HILL_FILES
        ):
            await _fill_links(sessionmaker, url, _NO_DETAILS, clock=clock)
            continue
        details = await _fetch_details(
            client, slippery_hill_page_url(link.url), timeout, sleep=sleep
        )
        if details is None:
            return RETRY_AFTER
        await _fill_links(sessionmaker, url, details, clock=clock)
        return READ_EVERY
    return timedelta(0)


def _unread() -> tuple[ColumnElement[bool], ...]:
    return (
        RecordingLink.provider == Provider.SLIPPERY_HILL,
        RecordingLink.page_read_at.is_(None),
        RecordingLink.deleted_at.is_(None),
    )


def _is_site_url(url: str) -> bool:
    """Report whether `url` is on the site's own https host, the only one the pass requests."""
    parts = urlsplit(url)
    return f"{parts.scheme}://{parts.netloc}" == SLIPPERY_HILL_ORIGIN


async def _fetch_details(
    client: httpx2.AsyncClient,
    url: str,
    timeout: float,  # noqa: ASYNC109 -- forwarded to httpx2's per-request timeout and the deadline
    *,
    sleep: Callable[[float], Awaitable[None]],
) -> PageDetails | None:
    """Fetch and parse a tune page, giving None when no page of the site could be read.

    A redirect within the site is a request like any other, so it waits its turn too.
    """
    redirects = 0
    while True:
        try:
            async with asyncio.timeout(timeout * RESOLVE_DEADLINE_TIMEOUTS):
                html = await read_page(client, url, timeout, follow_redirects=False)
                # Up to MAX_PAGE_BYTES of pure-Python parsing, kept off the event loop.
                page = await asyncio.to_thread(parse_tune_page, html)
        except httpx2.HTTPStatusError as error:
            status = error.response.status_code
            if status in _GONE_STATUSES:
                return _NO_DETAILS
            target = error.response.next_request
            if target is not None and redirects < MAX_REDIRECTS and _is_site_url(str(target.url)):
                redirects += 1
                url = str(target.url)
                await sleep(READ_EVERY.total_seconds())
                continue
            failure = f"status {status}"
        except Exception as error:  # noqa: BLE001 -- any upstream failure waits for another day
            failure = type(error).__name__
        else:
            if page.is_site_page:
                return page_details(page)
            failure = "not a tune page"
        log.warning(
            "link page read failed",
            extra={"host": urlsplit(url).hostname, "failure": failure},
        )
        return None


async def _fill_links(
    sessionmaker: async_sessionmaker[AsyncSession],
    url: str,
    details: PageDetails,
    *,
    clock: Callable[[], datetime],
) -> None:
    """Fill the unread links with this address, one account and one transaction at a time."""
    matching = (*_unread(), RecordingLink.url == url)
    async with sessionmaker() as session:
        user_ids: list[uuid.UUID] = list(
            await session.scalars(
                select(RecordingLink.added_by_user_id).where(*matching).distinct()
            )
        )
    for user_id in user_ids:
        async with sessionmaker() as session, session.begin():
            await lock_user(session, user_id)
            # Read under the lock, so a push that changed a link is never overwritten.
            links = await session.scalars(
                select(RecordingLink).where(*matching, RecordingLink.added_by_user_id == user_id)
            )
            for link in links:
                if fill_empty_details(link, details):
                    bump_server_seq(link)
                link.page_read_at = clock()
