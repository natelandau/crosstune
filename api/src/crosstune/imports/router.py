"""AI reading of tune lists, and playlists, with and without an account."""

from __future__ import annotations

import logging
import uuid
from contextlib import contextmanager
from typing import TYPE_CHECKING, Annotated

import asyncpg
from fastapi import APIRouter, Depends, Header, Request
from sqlalchemy.exc import IntegrityError, SQLAlchemyError

from crosstune.auth.deps import (
    CurrentUser,  # noqa: TC001 -- FastAPI resolves this annotation at route registration
)
from crosstune.billing.access import access_for
from crosstune.client_version import require_apple_platform
from crosstune.db.base import utc_now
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
from crosstune.ratelimit import account_slot
from crosstune.request_log import INSTALL_ID_STATE_KEY
from crosstune.vocabulary import ImportReadFailure, ImportReadKind

if TYPE_CHECKING:
    from collections.abc import Generator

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
        cause = error.orig.__cause__ if error.orig is not None else None
        if isinstance(cause, asyncpg.exceptions.ForeignKeyViolationError):
            raise AccountDeletedError from None
        raise


async def _count_read(
    request: Request,
    session: AsyncSession,
    *,
    caller: Caller,
    body: ReadRequest,
    lock_wait_seconds: float | None = None,
) -> None:
    """Count a read before it is made, and commit, so the read holds no lock or connection.

    Raises:
        TooManyRequestsError: A limit refused the read. Nothing is counted.
        AccountDeletedError: The account was deleted meanwhile.
    """
    kind = ImportReadKind.TEXT if body.image_base64 is None else ImportReadKind.PHOTO
    with _refuse_deleted_account():
        refusal = await reserve(
            session,
            caller=caller,
            kind=kind,
            limits=read_limits(request.app.state.settings, kind=kind),
            now=utc_now(),
            lock_wait_seconds=lock_wait_seconds,
        )
    if refusal is not None:
        raise TooManyRequestsError(refusal.retry_after_seconds, reason=refusal.reason)
    await session.commit()


async def _return_free_read(request: Request, session: AsyncSession, *, caller: Caller) -> None:
    """Return a free read, logging a failure to do so, so the read's own error still goes out."""
    wait_seconds = request.app.state.settings.request_lock_timeout_seconds
    try:
        await give_back(session, caller=caller, lock_wait_seconds=wait_seconds)
        await session.commit()
    # SQLAlchemy lets the OSError of a refused connection through as it is.
    except (SQLAlchemyError, OSError, UserBusyError) as error:
        # No exc_info: the chained error is the read's, and may hold the list.
        log.error(  # noqa: TRY400
            "could not give back a free AI read", extra={"error_type": type(error).__name__}
        )


async def _read_counted(
    request: Request,
    session: AsyncSession,
    *,
    reader: TuneReader,
    caller: Caller,
    body: ReadRequest,
) -> list[FoundTune]:
    """Read the list, and return the free read when Claude gave no answer.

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
            await _return_free_read(request, session, caller=caller)
        raise ImportReadError(error.reason) from None
    except BaseException:
        # A fault of the API's own, or a cancelled request. The day's counts keep the read, which
        # bounds the cost of a fault that repeats. A killed process never gets here, so its free
        # reads stay used.
        await _return_free_read(request, session, caller=caller)
        raise


@router.post("/read", responses=problem_responses(429, 502, 503, 504))
async def read(
    body: ReadRequest, request: Request, user: CurrentUser, session: DbSession
) -> ReadResponse:
    """Read one photo page or one pasted text with AI."""
    reader = _configured_reader(request)
    settings = request.app.state.settings
    with request.app.state.import_account_read_slots.hold(user.id):
        # Around the wait for the lock only. The read can take minutes.
        with account_slot(request, user.id):
            access = await access_for(session, user.id, settings)
            caller = AccountCaller(user_id=user.id, premium=access.premium)
            await _count_read(
                request,
                session,
                caller=caller,
                body=body,
                lock_wait_seconds=settings.request_lock_timeout_seconds,
            )
        tunes = await _read_counted(request, session, reader=reader, caller=caller, body=body)
    return ReadResponse(
        tunes=tunes,
        allowance=await allowance_for(
            session, user_id=caller.user_id, premium=caller.premium, settings=settings
        ),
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
    install_limiter = state.import_playlist_install_limiter
    # Each limit is checked before either counts, so a refusal by one spends neither.
    wait = install_limiter.wait(install_id)
    if wait is not None:
        raise TooManyRequestsError(wait, reason=LimitReason.IMPORT_PLAYLIST)
    wait = state.import_playlist_public_limiter.hit("public")
    if wait is not None:
        raise TooManyRequestsError(wait, reason=LimitReason.IMPORT_PLAYLIST_WITHOUT_ACCOUNT)
    install_limiter.hit(install_id)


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


# Each public operation is named as the account one with the public prefix, as the public
# search is, so the generated Swift clients name them alike.
@public_router.post(
    "/read",
    operation_id="read_v1_public_import_read_post",
    responses=problem_responses(404, 429, 502, 503, 504),
)
async def read_public(
    body: ReadRequest, request: Request, install_id: InstallId, session: DbSession
) -> ReadResponse:
    """Read one photo page or one pasted text, for the app used with no account."""
    # First, so the line for a refused request also names the install.
    setattr(request.state, INSTALL_ID_STATE_KEY, str(install_id))
    state = request.app.state
    reader = _configured_reader(request)
    caller = InstallCaller(install_id=install_id, limiters=state.import_install_limiters)
    with state.import_install_read_slots.hold(install_id):
        await _count_read(request, session, caller=caller, body=body)
        tunes = await _read_counted(request, session, reader=reader, caller=caller, body=body)
    return ReadResponse(
        tunes=tunes, allowance=allowance_without_account(state.settings, now=utc_now())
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
