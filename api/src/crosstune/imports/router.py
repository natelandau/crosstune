"""AI reading of tune lists, and playlists, with and without an account."""

from __future__ import annotations

import asyncio
import logging
import uuid
from contextlib import contextmanager
from typing import TYPE_CHECKING, Annotated

import asyncpg
from fastapi import APIRouter, Depends, Header, HTTPException, Request
from fastapi.exceptions import RequestValidationError
from fastapi.routing import APIRoute
from pydantic import TypeAdapter, ValidationError
from sqlalchemy.exc import IntegrityError, SQLAlchemyError
from starlette.requests import ClientDisconnect

from crosstune.auth.deps import (
    CLAIMS_STATE_KEY,
    CurrentUser,
)
from crosstune.billing.access import access_for
from crosstune.client_version import CLIENT_PLATFORM_HEADER, require_apple_platform
from crosstune.db.base import driver_error, utc_now
from crosstune.db.locks import lock_user
from crosstune.db.session import (
    DbSession,  # noqa: TC001 -- FastAPI resolves this annotation at route registration
)
from crosstune.errors import (
    AccountDeletedError,
    ImportReadError,
    LimitReason,
    NotFoundError,
    TooManyRequestsError,
    UserBusyError,
    problem_responses,
)
from crosstune.imports.allowance import (
    READ_SLOT_WAIT_SECONDS,
    AccountCaller,
    InstallCaller,
    allowance_for,
    allowance_without_account,
    give_back,
    got_no_answer,
    raise_to,
    read_limits,
    reserve,
)
from crosstune.imports.playlists import parse_playlist, read_playlist
from crosstune.imports.reader import ReadFailedError
from crosstune.imports.schemas import (
    AllowanceUpdate,
    FoundTune,
    PlaylistRequest,
    PlaylistResponse,
    ReadAllowance,
    ReadRequest,
    ReadResponse,
)
from crosstune.links.router import INSTALL_ID_HEADER
from crosstune.ratelimit import account_slot, hit_own_and_shared
from crosstune.request_log import INSTALL_ID_STATE_KEY
from crosstune.vocabulary import ImportReadFailure, ImportReadKind

if TYPE_CHECKING:
    from collections.abc import Callable, Coroutine, Generator
    from contextlib import AbstractContextManager
    from datetime import datetime

    from fastapi import Response
    from sqlalchemy.ext.asyncio import AsyncSession

    from crosstune.imports.allowance import Caller
    from crosstune.imports.playlists import PlaylistRef
    from crosstune.imports.reader import TuneReader
    from crosstune.links.search.budget import OutboundBudget

log = logging.getLogger(__name__)

router = APIRouter(prefix="/v1/import", tags=["import"])
public_router = APIRouter(
    prefix="/v1/public/import",
    tags=["import"],
    dependencies=[Depends(require_apple_platform)],
)

InstallId = Annotated[uuid.UUID, Header(alias=INSTALL_ID_HEADER)]
_UUID = TypeAdapter(uuid.UUID)

# How long the body of one read may take to arrive. The largest photo is 7 MB in base64, so two
# pages sent together over 1 Mbit/s need 112 seconds.
READ_BODY_TIMEOUT_SECONDS = 120.0


async def _receive_body(request: Request) -> None:
    """Receive the whole body, which the request keeps for the route.

    Raises:
        TooManyRequestsError: The body took too long, so its slot goes to another read.
        HTTPException: The caller disconnected.
    """
    try:
        async with asyncio.timeout(READ_BODY_TIMEOUT_SECONDS):
            await request.body()
    except TimeoutError:
        raise TooManyRequestsError(
            READ_SLOT_WAIT_SECONDS, reason=LimitReason.IMPORT_BODY_TIMEOUT
        ) from None
    except ClientDisconnect:
        raise HTTPException(400, "The request ended before its body did") from None


class _ReadRoute(APIRoute):
    """Hold a read's slot from before its body is received until its answer is ready.

    FastAPI receives the body before any dependency runs, so a slot taken in the route itself
    would not limit how many bodies are in memory.
    """

    def _hold_slot(self, request: Request) -> AbstractContextManager[None]:
        raise NotImplementedError

    def get_route_handler(self) -> Callable[[Request], Coroutine[object, object, Response]]:
        """Wrap FastAPI's handler, which receives the body and calls the route."""
        answer = super().get_route_handler()

        async def answer_in_slot(request: Request) -> Response:
            with self._hold_slot(request):
                # A copy that this route can clear. Error reports filter it by the name `request`.
                request = Request(request.scope, request.receive)
                try:
                    await _receive_body(request)
                    return await answer(request)
                finally:
                    # FastAPI and Sentry keep a request until its answer is sent. The body leaves
                    # memory with the slot, however slowly the caller takes the answer.
                    for body_attribute in ("_body", "_json"):
                        vars(request).pop(body_attribute, None)

        return answer_in_slot


class _AccountReadRoute(_ReadRoute):
    def _hold_slot(self, request: Request) -> AbstractContextManager[None]:
        # Missing only on a request with no body, which the route refuses.
        claims = getattr(request.state, CLAIMS_STATE_KEY, None)
        return request.app.state.import_account_read_slots.hold(claims["sub"] if claims else None)


class _InstallReadRoute(_ReadRoute):
    def _hold_slot(self, request: Request) -> AbstractContextManager[None]:
        # FastAPI makes both checks too, but only after it has the body.
        require_apple_platform(request.headers.get(CLIENT_PLATFORM_HEADER))
        install_id = _valid_install_id(request)
        # Before the slot, so the line for a refused request also names the install.
        setattr(request.state, INSTALL_ID_STATE_KEY, str(install_id))
        return request.app.state.import_install_read_slots.hold(install_id)


def _valid_install_id(request: Request) -> uuid.UUID:
    """Read the install ID from its header, with the errors that FastAPI gives for the header.

    Raises:
        RequestValidationError: The header is missing or is not a UUID.
    """
    location = ("header", INSTALL_ID_HEADER)
    text = request.headers.get(INSTALL_ID_HEADER)
    if text is None:
        raise RequestValidationError(
            [{"type": "missing", "loc": location, "msg": "Field required", "input": None}]
        )
    try:
        return _UUID.validate_python(text)
    except ValidationError as error:
        raise RequestValidationError(
            [{**details, "loc": location} for details in error.errors()]
        ) from None


def _configured_reader(request: Request) -> TuneReader:
    reader = request.app.state.tune_reader
    if reader is None:
        raise ImportReadError(ImportReadFailure.NOT_CONFIGURED)
    return reader


@contextmanager
def _refuse_deleted_account() -> Generator[None]:
    """Answer a write for an account deleted after sign-in as the account's next request is.

    Raises:
        AccountDeletedError: The account is gone, so the write names no user.
    """
    try:
        yield
    except IntegrityError as error:
        if isinstance(driver_error(error), asyncpg.exceptions.ForeignKeyViolationError):
            raise AccountDeletedError from None
        raise


def _kind(body: ReadRequest) -> ImportReadKind:
    return ImportReadKind.TEXT if body.image_base64 is None else ImportReadKind.PHOTO


async def _count_read(
    request: Request,
    session: AsyncSession,
    *,
    caller: Caller,
    body: ReadRequest,
    lock_wait_seconds: float | None = None,
) -> datetime:
    """Count a read before it is made, and commit, so the read holds no lock or connection.

    Returns:
        datetime: When it was counted, which `_read_counted` needs to give the read back.

    Raises:
        TooManyRequestsError: A limit refused the read. Nothing is counted.
        ImportReadError: A limit of 0 turns this reading off.
        AccountDeletedError: The account was deleted meanwhile.
    """
    kind = _kind(body)
    counted_at = utc_now()
    with _refuse_deleted_account():
        refusal = await reserve(
            session,
            caller=caller,
            kind=kind,
            limits=read_limits(request.app.state.settings, kind=kind),
            now=counted_at,
            lock_wait_seconds=lock_wait_seconds,
        )
    if refusal is not None:
        raise TooManyRequestsError(refusal.retry_after_seconds, reason=refusal.reason)
    await session.commit()
    return counted_at


async def _return_read(
    request: Request,
    session: AsyncSession,
    *,
    caller: Caller,
    kind: ImportReadKind,
    counted_at: datetime,
) -> None:
    """Return a read, logging a failure to do so, so the read's own error still goes out."""
    wait_seconds = request.app.state.settings.request_lock_timeout_seconds
    try:
        await give_back(
            session, caller=caller, kind=kind, now=counted_at, lock_wait_seconds=wait_seconds
        )
        await session.commit()
    # SQLAlchemy lets the OSError of a refused connection through as it is.
    except (SQLAlchemyError, OSError, UserBusyError) as error:
        # No exc_info: the chained error is the read's, and may hold the list.
        log.error(  # noqa: TRY400
            "could not give back an AI read", extra={"error_type": type(error).__name__}
        )


async def _read_counted(
    request: Request,
    session: AsyncSession,
    *,
    reader: TuneReader,
    caller: Caller,
    body: ReadRequest,
    counted_at: datetime,
) -> list[FoundTune]:
    """Read the list, and give the read back when Claude gave no answer.

    Raises:
        ImportReadError: Claude gave no tunes that can be used.
    """
    try:
        if body.image_base64 is not None:
            return await reader.read_photo(body.image_base64)
        # The body holds exactly one of the two.
        return await reader.read_text(body.text or "")
    except ReadFailedError as error:
        if got_no_answer(error.reason):
            await _return_read(
                request, session, caller=caller, kind=_kind(body), counted_at=counted_at
            )
        raise ImportReadError(error.reason) from None
    except BaseException:
        # A fault of the API's own, or a cancelled request. The day's counts keep the read, which
        # bounds the cost of a fault that repeats. A killed process never gets here, so its reads
        # stay used.
        await _return_read(request, session, caller=caller, kind=_kind(body), counted_at=counted_at)
        raise


async def read(
    body: ReadRequest, request: Request, user: CurrentUser, session: DbSession
) -> ReadResponse:
    """Read one photo page or one pasted text with AI."""
    reader = _configured_reader(request)
    settings = request.app.state.settings
    # Around the wait for the lock only. The read can take minutes.
    with account_slot(request, user.id):
        access = await access_for(session, user.id, settings)
        caller = AccountCaller(user_id=user.id, premium=access.premium)
        counted_at = await _count_read(
            request,
            session,
            caller=caller,
            body=body,
            lock_wait_seconds=settings.request_lock_timeout_seconds,
        )
    tunes = await _read_counted(
        request, session, reader=reader, caller=caller, body=body, counted_at=counted_at
    )
    return ReadResponse(
        tunes=tunes,
        allowance=await allowance_for(
            session, user_id=caller.user_id, premium=caller.premium, settings=settings
        ),
    )


router.add_api_route(
    "/read",
    read,
    methods=["POST"],
    responses=problem_responses(429, 502, 503, 504),
    route_class_override=_AccountReadRoute,
)


@router.get("/allowance", responses=problem_responses())
async def allowance(request: Request, user: CurrentUser, session: DbSession) -> ReadAllowance:
    """How many AI reads the account has used and may use."""
    settings = request.app.state.settings
    access = await access_for(session, user.id, settings)
    return await allowance_for(session, user_id=user.id, premium=access.premium, settings=settings)


@router.put("/allowance", responses=problem_responses(429))
async def raise_allowance(
    body: AllowanceUpdate, request: Request, user: CurrentUser, session: DbSession
) -> ReadAllowance:
    """Count the reads a device made before sign-in. The higher count stays."""
    wait_seconds = request.app.state.settings.request_lock_timeout_seconds
    with account_slot(request, user.id):
        # The write waits on the user's row while the account is deleted, with no bound of its
        # own. A deletion holds this lock for that time, so the bounded wait is here.
        await lock_user(session, user.id, wait_seconds=wait_seconds)
        with _refuse_deleted_account():
            await raise_to(session, user_id=user.id, used=body.used)
    return await allowance(request, user, session)


def _find_playlist(body: PlaylistRequest) -> PlaylistRef:
    """Find the playlist a request names. Call it before the read is counted.

    Raises:
        NotFoundError: The link names no playlist the API can read.
    """
    ref = parse_playlist(body.url)
    if ref is None:
        msg = "The link is not an Apple Music or TIDAL playlist"
        raise NotFoundError(msg)
    return ref


def _count_public_playlist_read(request: Request, *, install_id: uuid.UUID) -> None:
    """Count a read against the install's limit and the limit all installs share.

    Raises:
        TooManyRequestsError: One of them refused the read. Neither counts it.
    """
    state = request.app.state
    refused = hit_own_and_shared(
        state.import_playlist_install_limiter,
        install_id,
        state.import_playlist_public_limiter,
        own_reason=LimitReason.IMPORT_PLAYLIST,
        shared_reason=LimitReason.IMPORT_PLAYLIST_WITHOUT_ACCOUNT,
    )
    if refused is not None:
        wait, reason = refused
        raise TooManyRequestsError(wait, reason=reason)


async def _read_playlist(
    body: PlaylistRequest, request: Request, *, ref: PlaylistRef, budget: OutboundBudget
) -> PlaylistResponse:
    state = request.app.state
    return await read_playlist(
        ref,
        body.position,
        tokens=state.search_tokens,
        client=state.http_client,
        budget=budget,
        search_backoff=state.search_backoff,
        playlist_backoff=state.import_playlist_backoff,
        timeout=state.settings.link_resolve_timeout_seconds,
    )


@router.post("/playlist", responses=problem_responses(404, 429, 502, 503, 504))
async def playlist(
    body: PlaylistRequest, request: Request, user: CurrentUser, session: DbSession
) -> PlaylistResponse:
    """Part of the tracks of an Apple Music or TIDAL playlist."""
    state = request.app.state
    ref = _find_playlist(body)
    wait = state.import_playlist_limiter.hit(user.id)
    if wait is not None:
        raise TooManyRequestsError(wait, reason=LimitReason.IMPORT_PLAYLIST)
    # Resolving the caller opened a transaction on a pooled connection. Commit it so the read,
    # which can wait for the budget and the service, holds nothing from the pool.
    await session.commit()
    return await _read_playlist(body, request, ref=ref, budget=state.import_playlist_budget)


async def read_public(
    body: ReadRequest, request: Request, install_id: InstallId, session: DbSession
) -> ReadResponse:
    """Read one photo page or one pasted text, for the app used with no account."""
    state = request.app.state
    reader = _configured_reader(request)
    caller = InstallCaller(install_id=install_id, limiters=state.import_install_limiters)
    counted_at = await _count_read(request, session, caller=caller, body=body)
    tunes = await _read_counted(
        request, session, reader=reader, caller=caller, body=body, counted_at=counted_at
    )
    return ReadResponse(
        tunes=tunes, allowance=allowance_without_account(state.settings, now=utc_now())
    )


# Each public operation is named as the account one with the public prefix, as the public
# search is, so the generated Swift clients name them alike.
public_router.add_api_route(
    "/read",
    read_public,
    methods=["POST"],
    operation_id="read_v1_public_import_read_post",
    responses=problem_responses(404, 429, 502, 503, 504),
    route_class_override=_InstallReadRoute,
)


@public_router.get(
    "/allowance",
    operation_id="allowance_v1_public_import_allowance_get",
    responses=problem_responses(404),
)
async def allowance_public(request: Request, install_id: InstallId) -> ReadAllowance:
    """The free limits with nothing used: the device keeps its own count."""
    setattr(request.state, INSTALL_ID_STATE_KEY, str(install_id))
    return allowance_without_account(request.app.state.settings, now=utc_now())


@public_router.post(
    "/playlist",
    operation_id="playlist_v1_public_import_playlist_post",
    responses=problem_responses(404, 429, 502, 503, 504),
)
async def playlist_public(
    body: PlaylistRequest, request: Request, install_id: InstallId
) -> PlaylistResponse:
    """Part of the tracks of a playlist, for the app used with no account."""
    setattr(request.state, INSTALL_ID_STATE_KEY, str(install_id))
    state = request.app.state
    ref = _find_playlist(body)
    _count_public_playlist_read(request, install_id=install_id)
    return await _read_playlist(body, request, ref=ref, budget=state.import_playlist_budget_public)
