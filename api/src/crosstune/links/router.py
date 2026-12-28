"""Resolve a pasted URL before the client saves it."""

from __future__ import annotations

import asyncio
import dataclasses
import uuid  # noqa: TC003 -- FastAPI resolves this annotation at route registration
from typing import TYPE_CHECKING, Annotated

from fastapi import APIRouter, Depends, Header, Request
from pydantic import BaseModel, Field, StringConstraints, field_validator

from crosstune.auth.deps import (
    CurrentUser,  # noqa: TC001 -- FastAPI resolves this annotation at route registration
)
from crosstune.client_version import require_apple_platform
from crosstune.db.session import (
    DbSession,  # noqa: TC001 -- FastAPI resolves this annotation at route registration
)
from crosstune.errors import (
    LimitReason,
    TooManyRequestsError,
    problem_responses,
)
from crosstune.links.resolve import resolve_link
from crosstune.links.search import service
from crosstune.links.search.budget import search_cost
from crosstune.ratelimit import concurrency_slot
from crosstune.request_log import INSTALL_ID_STATE_KEY
from crosstune.schemas.rows import Tunings
from crosstune.vocabulary import (
    LIMITS,
    MAX_RESOLVE_BATCH_URLS,
    SEARCHABLE_PROVIDERS,
    Mode,
    Provider,
    SearchStatus,
)

if TYPE_CHECKING:
    from collections.abc import Callable

    from crosstune.links.search.types import Adapter
    from crosstune.models.user import User
    from crosstune.ratelimit import RateLimiter

router = APIRouter(prefix="/v1/links", tags=["links"])
public_router = APIRouter(prefix="/v1/public/links", tags=["links"])
INSTALL_ID_HEADER = "X-Install-ID"
# How many of one batch's links are looked up at the same time.
RESOLVE_BATCH_CONCURRENCY = 5


class ResolveRequest(BaseModel):
    """Body of a resolve request: the URL the user just pasted."""

    url: str = Field(min_length=1, max_length=LIMITS["recording_links"]["url"])


class ResolveResponse(BaseModel):
    """Provider, canonical URL, title, artwork, key, and tunings for a resolved link."""

    url: str
    provider: str
    provider_ref: str | None
    title: str | None
    track_title: str | None
    performer: str | None
    artwork_url: str | None
    key: str | None
    mode: Mode | None
    tunings: Tunings


class ResolveBatchRequest(BaseModel):
    """Body of a batch resolve request: the URLs the user pasted."""

    urls: list[
        Annotated[str, StringConstraints(min_length=1, max_length=LIMITS["recording_links"]["url"])]
    ] = Field(min_length=1, max_length=MAX_RESOLVE_BATCH_URLS)


class ResolveBatchResponse(BaseModel):
    """One resolved link for each URL of the request, in the same order."""

    links: list[ResolveResponse]


class SearchRequest(BaseModel):
    """Body of a search request: the text to look for and the services to ask."""

    q: str = Field(min_length=1, max_length=200)
    providers: list[Provider] = Field(min_length=1, max_length=len(SEARCHABLE_PROVIDERS))
    country: str = Field(default="US", pattern=r"^[A-Za-z]{2}$")

    @field_validator("providers")
    @classmethod
    def _searchable(cls, providers: list[Provider]) -> list[Provider]:
        if unsearchable := [p for p in providers if p not in SEARCHABLE_PROVIDERS]:
            msg = f"{unsearchable[0].value} cannot be searched"
            raise ValueError(msg)
        return providers


class SearchResult(BaseModel):
    """One recording a service found, in the form a paste of its URL would store."""

    url: str
    provider: Provider
    provider_ref: str | None
    title: str
    subtitle: str | None
    artwork_url: str | None


class SearchGroup(BaseModel):
    """One service's answer to a search, and its own search page as the fallback."""

    provider: Provider
    status: SearchStatus
    results: list[SearchResult]
    search_url: str


class SearchResponse(BaseModel):
    """One group per requested service, inline services first."""

    groups: list[SearchGroup]


def _charge(limiter: RateLimiter, user: User, reason: LimitReason, cost: int = 1) -> None:
    # Called in the handler rather than as a dependency, which FastAPI runs before validating
    # the request, so a malformed request never spends the caller's limit.
    wait = limiter.hit(user.id, cost)
    if wait is not None:
        raise TooManyRequestsError(wait, reason=reason)


@router.post("/resolve", responses=problem_responses(429))
async def resolve(
    body: ResolveRequest,
    request: Request,
    user: CurrentUser,
    session: DbSession,
) -> ResolveResponse:
    """Provider, canonical URL, title, and artwork for a pasted link."""
    # Each resolve is an outbound fetch.
    _charge(request.app.state.link_resolve_limiter, user, LimitReason.LINK_RESOLVE)
    settings = request.app.state.settings
    # Resolving the caller opened a transaction on a pooled connection. Commit it so the
    # fetch, which can wait out its whole timeout, holds nothing from the pool.
    await session.commit()
    link = await resolve_link(
        body.url, request.app.state.http_client, settings.link_resolve_timeout_seconds
    )
    return ResolveResponse(**dataclasses.asdict(link))


@router.post("/resolve-batch", responses=problem_responses(429))
async def resolve_batch(
    body: ResolveBatchRequest,
    request: Request,
    user: CurrentUser,
    session: DbSession,
) -> ResolveBatchResponse:
    """Look up many pasted links at once, answered in the order sent."""
    state = request.app.state
    with concurrency_slot(
        state.link_resolve_batch_slots, user.id, reason=LimitReason.LINK_RESOLVE_BATCH_CONCURRENCY
    ):
        _charge(
            state.link_resolve_batch_limiter, user, LimitReason.LINK_RESOLVE_BATCH, len(body.urls)
        )
        # Resolving the caller opened a transaction on a pooled connection. Commit it so the
        # fan-out, which can wait out many timeouts, holds nothing from the pool.
        await session.commit()
        return ResolveBatchResponse(links=await _look_up_batch(request, body.urls))


async def _look_up_batch(request: Request, urls: list[str]) -> list[ResolveResponse]:
    state = request.app.state
    batch_slots = asyncio.Semaphore(RESOLVE_BATCH_CONCURRENCY)

    async def look_up(url: str) -> ResolveResponse:
        # The batch's own slot first, so a batch queues at most that many lookups for the
        # shared slots and never fills the queue ahead of other batches.
        async with batch_slots, state.link_resolve_batch_lookup_slots:
            link = await resolve_link(
                url, state.http_client, state.settings.link_resolve_timeout_seconds
            )
        return ResolveResponse(**dataclasses.asdict(link))

    # A link sent twice is fetched once and answered in both places. Keyed by position, since
    # an error report scrubs values by their key and never a key itself.
    positions = [urls.index(url) for url in urls]
    # The task group cancels the other lookups if one raises.
    async with asyncio.TaskGroup() as group:
        lookups = {
            position: group.create_task(look_up(urls[position]))
            for position in dict.fromkeys(positions)
        }
    return [lookups[position].result() for position in positions]


async def _run_search(
    body: SearchRequest,
    request: Request,
    adapters: dict[Provider, Adapter],
    charge_fallback: Callable[[], bool],
) -> SearchResponse:
    state = request.app.state
    groups = await service.search(
        body.q,
        body.providers,
        body.country.upper(),
        adapters=adapters,
        client=state.http_client,
        timeout=state.settings.link_resolve_timeout_seconds,
        backoff=state.search_backoff,
        charge_fallback=charge_fallback,
    )
    return SearchResponse(
        groups=[
            SearchGroup(
                provider=g.provider,
                status=g.status,
                results=[SearchResult(**dataclasses.asdict(hit)) for hit in g.results],
                search_url=g.search_url,
            )
            for g in groups
        ]
    )


@router.post("/search", responses=problem_responses(429))
async def search(
    body: SearchRequest,
    request: Request,
    user: CurrentUser,
    session: DbSession,
) -> SearchResponse:
    """Recordings matching the text on each requested service, grouped by service."""
    state = request.app.state
    # Charged in outbound requests, so one account's share of each service's shared budget
    # is bounded by its limit rather than by how many services each search names. A region
    # fallback is one more request, charged by `charge_fallback` before it is sent.
    limiter = state.link_search_limiter
    _charge(
        limiter,
        user,
        LimitReason.ACCOUNT_SEARCH,
        search_cost(body.providers, state.search_adapters),
    )
    # Resolving the caller opened a transaction on a pooled connection. Commit it so the
    # fan-out, which can wait out its whole timeout, holds nothing from the pool.
    await session.commit()
    return await _run_search(
        body,
        request,
        state.search_adapters,
        charge_fallback=lambda: limiter.hit(user.id) is None,
    )


def _hit_public_limits(
    request: Request, install_id: uuid.UUID, cost: int = 1
) -> tuple[float, LimitReason] | None:
    """Count the cost against the install's limit, then the limit all installs share.

    Returns:
        tuple[float, LimitReason] | None: None when both allow it, otherwise the seconds to
        wait and which limit refused.
    """
    state = request.app.state
    install_limiter = state.public_search_install_limiter
    # Each limit is checked before either counts, so a refusal by one spends neither.
    wait = install_limiter.wait(install_id, cost)
    if wait is not None:
        return wait, LimitReason.PUBLIC_SEARCH_INSTALL
    wait = state.public_search_limiter.hit("public", cost)
    if wait is not None:
        return wait, LimitReason.PUBLIC_SEARCH_ALL
    install_limiter.hit(install_id, cost)
    return None


@public_router.post(
    "/search",
    # Named as the account route's operation with the public prefix, so the generated
    # Swift client calls it `searchV1PublicLinksSearchPost`.
    operation_id="search_v1_public_links_search_post",
    dependencies=[Depends(require_apple_platform)],
    responses=problem_responses(404, 429),
)
async def search_public(
    body: SearchRequest,
    request: Request,
    install_id: Annotated[uuid.UUID, Header(alias=INSTALL_ID_HEADER)],
) -> SearchResponse:
    """Recordings matching the text, for the app used with no account.

    Takes no token. The install ID the app makes once and keeps is the per-caller key,
    and a limit shared by every install bounds what anonymous callers spend together.
    """
    # First, so the line for a refused request also names the install.
    setattr(request.state, INSTALL_ID_STATE_KEY, str(install_id))
    state = request.app.state
    # Charged in outbound requests, as the account route is.
    refused = _hit_public_limits(
        request, install_id, search_cost(body.providers, state.search_adapters_public)
    )
    if refused is not None:
        wait, reason = refused
        raise TooManyRequestsError(wait, reason=reason)
    return await _run_search(
        body,
        request,
        state.search_adapters_public,
        charge_fallback=lambda: _hit_public_limits(request, install_id) is None,
    )
