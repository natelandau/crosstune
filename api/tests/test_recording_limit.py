"""Check which recordings play under a plan's limit, and the room left, in part against fixtures/playing-recordings."""

from __future__ import annotations

import uuid
from datetime import datetime, timedelta
from typing import TYPE_CHECKING, cast

import pytest
from sqlalchemy import func, select

from crosstune.billing.access import Access
from crosstune.models import Recording
from crosstune.recordings.limit import counts_toward_limit, plays, recording_room, takes_place
from tests.helpers import T0, add_user, uid
from tests.shared_cases import SharedCase, load_shared_cases

if TYPE_CHECKING:
    from sqlalchemy.ext.asyncio import AsyncSession

pytestmark = pytest.mark.anyio


def _case_rows(case: SharedCase) -> list[dict[str, object]]:
    return cast("list[dict[str, object]]", case.input["recordings"])


# The server holds accepted rows only, so a case with any other row is for the clients.
CASES = [
    case
    for case in load_shared_cases("playing-recordings", "api")
    if all(cast("int", row["server_seq"]) > 0 for row in _case_rows(case))
]


def _access(limit: int | None) -> Access:
    return Access(premium=limit is None, quota_bytes=1, recording_limit=limit)


def _recording(user_id: uuid.UUID, **values) -> Recording:
    fields = {
        "id": uuid.UUID(uid()),
        "user_id": user_id,
        "source": "microphone",
        "added_at": T0,
        "created_at": T0,
        "updated_at": T0,
        "state": "ready",
        "playback_bytes": 1,
    }
    return Recording(**fields | values)


def _case_recording(user_id: uuid.UUID, row: dict[str, object]) -> Recording:
    times = {
        column: datetime.fromisoformat(cast("str", row[column])) if row[column] else None
        for column in ("created_at", "deleted_at")
    }
    return _recording(user_id, **row | times | {"id": uuid.UUID(cast("str", row["id"]))})


def test_finds_the_shared_cases() -> None:
    assert len(CASES) >= 4


@pytest.mark.parametrize("case", CASES, ids=[case.name for case in CASES])
async def test_plays_like_the_shared_case(session: AsyncSession, case: SharedCase) -> None:
    user_id = await add_user(session)
    recordings = [_case_recording(user_id, row) for row in _case_rows(case)]
    session.add_all(recordings)
    await session.flush()
    access = _access(cast("int | None", case.input["limit"]))

    in_order = sorted(recordings, key=lambda row: (row.created_at, row.id))
    playing = [str(row.id) for row in in_order if await plays(session, row, access)]
    counted = await session.scalar(
        select(func.count()).where(Recording.user_id == user_id, counts_toward_limit())
    )

    assert playing == case.expected["playing"]
    assert counted == case.expected["counted"]
    assert sum(takes_place(row) for row in recordings) == counted
    assert await recording_room(session, user_id, access) == case.expected["room"]


async def test_recordings_created_at_the_same_time_play_by_id(session: AsyncSession) -> None:
    user_id = await add_user(session)
    second, first = (_recording(user_id, id=uuid.UUID(int=value)) for value in (2, 1))
    session.add_all([second, first])
    await session.flush()

    assert await plays(session, first, _access(1))
    assert not await plays(session, second, _access(1))


async def test_without_a_limit_every_recording_not_deleted_plays(session: AsyncSession) -> None:
    user_id = await add_user(session)
    failed = _recording(user_id, state="failed", playback_bytes=None)
    deleted = _recording(user_id, deleted_at=T0)
    session.add_all([failed, deleted])
    await session.flush()

    assert await plays(session, failed, _access(None))
    assert not await plays(session, deleted, _access(None))
    assert await recording_room(session, user_id, _access(None)) is None


async def test_room_leaves_out_other_accounts(session: AsyncSession) -> None:
    user_id, other_id = await add_user(session), await add_user(session)
    held = _recording(user_id)
    others = [_recording(other_id, created_at=T0 - timedelta(days=1)) for _ in range(2)]
    session.add_all([held, *others])
    await session.flush()

    assert await recording_room(session, user_id, _access(2)) == 1
    assert await plays(session, held, _access(2))
