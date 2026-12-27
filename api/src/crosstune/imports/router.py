"""AI reading of tune lists, and playlists, with and without an account."""

from __future__ import annotations

import uuid
from typing import Annotated, NoReturn

from fastapi import APIRouter, Depends, Header

from crosstune.auth.deps import (
    CurrentUser,  # noqa: TC001 -- FastAPI resolves this annotation at route registration
)
from crosstune.client_version import require_apple_platform
from crosstune.errors import ImportReadError, ServiceUnavailableError, problem_responses
from crosstune.imports.schemas import (  # noqa: TC001 -- FastAPI resolves these at route registration
    AllowanceUpdate,
    PlaylistRequest,
    PlaylistResponse,
    ReadAllowance,
    ReadRequest,
    ReadResponse,
)
from crosstune.links.router import INSTALL_ID_HEADER
from crosstune.vocabulary import ImportReadFailure

router = APIRouter(prefix="/v1/import", tags=["import"])
public_router = APIRouter(
    prefix="/v1/public/import",
    tags=["import"],
    dependencies=[Depends(require_apple_platform)],
)

InstallId = Annotated[uuid.UUID, Header(alias=INSTALL_ID_HEADER)]


def _unavailable() -> NoReturn:
    msg = "Importing is not available"
    raise ServiceUnavailableError(msg)


def _reading_not_configured() -> NoReturn:
    raise ImportReadError(ImportReadFailure.NOT_CONFIGURED)


@router.post("/read", responses=problem_responses(429, 502, 503, 504))
async def read(body: ReadRequest, user: CurrentUser) -> ReadResponse:  # noqa: ARG001
    """Read one photo page or one pasted text with AI."""
    _reading_not_configured()


@router.get("/allowance", responses=problem_responses(503))
async def allowance(user: CurrentUser) -> ReadAllowance:  # noqa: ARG001
    """How many AI reads the account has used and may use."""
    _unavailable()


@router.put("/allowance", responses=problem_responses(503))
async def raise_allowance(body: AllowanceUpdate, user: CurrentUser) -> ReadAllowance:  # noqa: ARG001
    """Count the reads a device made before sign-in. The higher count stays."""
    _unavailable()


@router.post("/playlist", responses=problem_responses(404, 429, 502, 503))
async def playlist(body: PlaylistRequest, user: CurrentUser) -> PlaylistResponse:  # noqa: ARG001
    """Part of the tracks of an Apple Music or TIDAL playlist."""
    _unavailable()


# Each public operation is named as the account one with the public prefix, as the public
# search is, so the generated Swift clients name them alike.
@public_router.post(
    "/read",
    operation_id="read_v1_public_import_read_post",
    responses=problem_responses(404, 429, 502, 503, 504),
)
async def read_public(body: ReadRequest, install_id: InstallId) -> ReadResponse:  # noqa: ARG001
    """Read one photo page or one pasted text, for the app used with no account."""
    _reading_not_configured()


@public_router.get(
    "/allowance",
    operation_id="allowance_v1_public_import_allowance_get",
    responses=problem_responses(404, 503),
)
async def allowance_public(install_id: InstallId) -> ReadAllowance:  # noqa: ARG001
    """The free limits with nothing used: the device keeps its own count."""
    _unavailable()


@public_router.post(
    "/playlist",
    operation_id="playlist_v1_public_import_playlist_post",
    responses=problem_responses(404, 429, 502, 503),
)
async def playlist_public(body: PlaylistRequest, install_id: InstallId) -> PlaylistResponse:  # noqa: ARG001
    """Part of the tracks of a playlist, for the app used with no account."""
    _unavailable()
