"""Which of an account's recordings count toward its plan's limit, and which play under it.

A recording that does not count can still play: it takes no place, so the limit never locks it.
The clients apply the same rule, checked against fixtures/playing-recordings. They also place
rows the server has not accepted, which it never holds.
"""

from __future__ import annotations

from typing import TYPE_CHECKING

from sqlalchemy import and_, func, or_, select

from crosstune.errors import PremiumRequiredError
from crosstune.models import Recording

if TYPE_CHECKING:
    import uuid

    from sqlalchemy import ColumnElement
    from sqlalchemy.ext.asyncio import AsyncSession

    from crosstune.billing.access import Access


def counts_toward_limit() -> ColumnElement[bool]:
    """Match the recordings that take a place under the limit.

    A failed recording with no playback file, such as an import that never fetched, has
    nothing to play and takes none.
    """
    return and_(
        Recording.deleted_at.is_(None),
        or_(Recording.state != "failed", Recording.playback_bytes.is_not(None)),
    )


def takes_place(recording: Recording) -> bool:
    """Check whether one stored recording counts, as `counts_toward_limit` matches it in a query."""
    return recording.deleted_at is None and (
        recording.state != "failed" or recording.playback_bytes is not None
    )


async def recording_room(session: AsyncSession, user_id: uuid.UUID, access: Access) -> int | None:
    """Count how many more recordings the user's plan allows, to check before adding one.

    The caller holds the user's lock, so no other push or job adds one before its commit.

    Args:
        session: The session to query through.
        user_id: Whose recordings to count.
        access: What the user's plan allows.

    Returns:
        int | None: The places left, never below 0, or None when the plan has no limit.
    """
    if access.recording_limit is None:
        return None
    counted = select(func.count()).where(Recording.user_id == user_id, counts_toward_limit())
    return max(0, access.recording_limit - (await session.scalar(counted) or 0))


async def require_room_if_uncounted(
    session: AsyncSession, recording: Recording, access: Access
) -> None:
    """Refuse to return a failed recording with no playback file to work when its plan is full.

    Such a recording takes no place under the limit until it leaves `failed`. Any other one
    already has its place, so it is never refused. The caller holds the user's lock.

    Args:
        session: The session to query through.
        recording: The live recording about to be uploaded, cut, or fetched again.
        access: What its owner's plan allows.

    Raises:
        PremiumRequiredError: When the recording needs a place and none is left.
    """
    if takes_place(recording):
        return
    if await recording_room(session, recording.user_id, access) == 0:
        raise PremiumRequiredError


async def plays(session: AsyncSession, recording: Recording, access: Access) -> bool:
    """Check whether a recording plays on its owner's plan, before changing its audio.

    A deleted recording never plays. With a limit, the oldest recordings that count play, up
    to the limit, and so does every recording that is not deleted and does not count. Without
    a limit, every recording that is not deleted plays.

    Args:
        session: The session to query through.
        recording: The stored recording.
        access: What its owner's plan allows.
    """
    if recording.deleted_at is not None:
        return False
    if access.recording_limit is None:
        return True
    recordings_past_limit = (
        select(Recording.id)
        .where(Recording.user_id == recording.user_id, counts_toward_limit())
        .order_by(Recording.created_at, Recording.id)
        .offset(access.recording_limit)
        .subquery()
    )
    id_past_limit = await session.scalar(
        select(recordings_past_limit.c.id).where(recordings_past_limit.c.id == recording.id)
    )
    return id_past_limit is None
