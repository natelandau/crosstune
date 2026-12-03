"""Billing states for test accounts."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import TYPE_CHECKING

import pytest
from sqlalchemy import select, text

from crosstune.billing.access import Access, access_for, refresh_entitlement
from crosstune.billing.grants import grant_comp
from crosstune.db.base import utc_now
from crosstune.db.locks import advisory_lock_key
from crosstune.models import Entitlement, Grant
from crosstune.ops.testdata.errors import DataCommandError
from crosstune.ops.testdata.seed import GRANTED_BY
from crosstune.ops.testdata.state import AccountState, apply_state
from crosstune.users.service import get_or_create_user
from crosstune.vocabulary import GrantKind, GrantSource

if TYPE_CHECKING:
    from sqlalchemy.ext.asyncio import AsyncSession

    from crosstune.config import Settings
    from crosstune.models import User

pytestmark = pytest.mark.anyio


async def _user(session: AsyncSession, settings: Settings, name: str) -> User:
    return await get_or_create_user(session, f"user_state_{name}", f"{name}@example.com", settings)


async def _entitlement(session: AsyncSession, user: User) -> Entitlement:
    return (
        await session.execute(
            select(Entitlement)
            .where(Entitlement.user_id == user.id)
            .execution_options(populate_existing=True)
        )
    ).scalar_one()


async def _grant(
    session: AsyncSession, user: User, kind: GrantKind, source: GrantSource
) -> Grant | None:
    return await session.scalar(
        select(Grant)
        .where(Grant.user_id == user.id, Grant.kind == kind.value, Grant.source == source.value)
        .execution_options(populate_existing=True)
    )


def _store_grant(user: User, source: GrantSource, expires_at: datetime) -> Grant:
    return Grant(
        user_id=user.id,
        kind=GrantKind.PREMIUM.value,
        source=source.value,
        external_id=f"{source.value}-subscription",
        expires_at=expires_at,
    )


@dataclass(frozen=True)
class _Expected:
    """The entitlements row a state leaves. `comp_days` is when its comp ends, None for never."""

    premium: bool
    source: str | None
    comp_days: int | None = None


EXPECTED = {
    AccountState.FREE: _Expected(premium=False, source=None),
    AccountState.PREMIUM: _Expected(premium=True, source="comp"),
    AccountState.COMP: _Expected(premium=True, source="comp", comp_days=30),
    AccountState.LAPSED: _Expected(premium=False, source="comp", comp_days=0),
}


async def _add_server_grants(session: AsyncSession, user: User, now: datetime) -> None:
    """Give the user a comp with the storage add-on, and a trial grant that outlasts every comp."""
    await grant_comp(
        session, user.id, expires_at=None, storage_addon=True, granted_by="t", reason="t", now=now
    )
    session.add(
        Grant(
            user_id=user.id,
            kind=GrantKind.PREMIUM.value,
            source=GrantSource.TRIAL.value,
            expires_at=now + timedelta(days=90),
        )
    )
    await session.flush()


@pytest.mark.parametrize("state", list(AccountState))
@pytest.mark.parametrize("before", [*AccountState, None])
async def test_state_replaces_whatever_the_account_held(
    session: AsyncSession, settings: Settings, before: AccountState | None, state: AccountState
) -> None:
    """With no earlier state, the account holds every kind of server grant."""
    user = await _user(session, settings, "transition")
    now = utc_now()
    if before is None:
        await _add_server_grants(session, user, now)
    else:
        await apply_state(session, user.id, before, settings, now - timedelta(days=1))

    await apply_state(session, user.id, state, settings, now)

    expected = EXPECTED[state]
    assert await access_for(session, user.id, settings, now) == Access(
        premium=expected.premium,
        quota_bytes=settings.premium_quota_bytes if expected.premium else settings.free_quota_bytes,
        recording_limit=None if expected.premium else settings.free_recording_limit,
    )
    row = await _entitlement(session, user)
    assert row.premium_source == expected.source
    assert row.premium_expires_at == (
        None if expected.comp_days is None else now + timedelta(days=expected.comp_days)
    )


async def test_a_state_comp_records_who_and_why(session: AsyncSession, settings: Settings) -> None:
    user = await _user(session, settings, "audit")

    await apply_state(session, user.id, AccountState.PREMIUM, settings, utc_now())

    comp = await _grant(session, user, GrantKind.PREMIUM, GrantSource.COMP)
    assert comp is not None
    assert comp.granted_by == GRANTED_BY
    assert comp.reason == "just api::testdata --state premium"


@pytest.mark.parametrize("state", list(AccountState))
async def test_state_resets_notice_marks(
    session: AsyncSession, settings: Settings, state: AccountState
) -> None:
    seen = utc_now()
    user = await _user(session, settings, f"marks_{state.value}")
    row = await _entitlement(session, user)
    row.recording_notice_seen_at = row.trial_reminder_seen_at = row.trial_end_seen_at = seen
    await session.flush()
    seq = row.server_seq
    now = seen + timedelta(minutes=5)

    await apply_state(session, user.id, state, settings, now)

    row = await _entitlement(session, user)
    assert row.recording_notice_seen_at is None
    assert row.trial_reminder_seen_at is None
    assert row.trial_end_seen_at is None
    assert row.server_seq > seq
    assert row.updated_at == now


async def test_store_subscription_refused(session: AsyncSession, settings: Settings) -> None:
    now = utc_now()
    user = await _user(session, settings, "store")
    session.add(
        Grant(
            user_id=user.id,
            kind=GrantKind.PREMIUM.value,
            source=GrantSource.APPLE.value,
            external_id="1000000000000001",
            expires_at=now + timedelta(days=30),
        )
    )
    await refresh_entitlement(session, user.id, settings, now)
    before = await _entitlement(session, user)
    snapshot = (before.premium_source, before.server_seq)

    with pytest.raises(DataCommandError, match="apple"):
        await apply_state(session, user.id, AccountState.LAPSED, settings, now)

    after = await _entitlement(session, user)
    assert (after.premium_source, after.server_seq) == snapshot


async def _holds_user_lock(session: AsyncSession, user: User) -> bool:
    key = advisory_lock_key(user.id) & 0xFFFFFFFFFFFFFFFF
    held = await session.scalar(
        text(
            "select count(*) from pg_locks where locktype = 'advisory'"
            " and pid = pg_backend_pid() and mode = 'ExclusiveLock' and objsubid = 1"
            " and classid::bigint = :high and objid::bigint = :low"
        ),
        {"high": key >> 32, "low": key & 0xFFFFFFFF},
    )
    return held == 1


async def test_state_takes_the_user_lock(session: AsyncSession, settings: Settings) -> None:
    user = await _user(session, settings, "lock")
    await session.commit()
    assert not await _holds_user_lock(session, user)

    await apply_state(session, user.id, AccountState.PREMIUM, settings, utc_now())

    assert await _holds_user_lock(session, user)


async def test_stripe_subscription_refused(session: AsyncSession, settings: Settings) -> None:
    now = utc_now()
    user = await _user(session, settings, "stripe")
    session.add(_store_grant(user, GrantSource.STRIPE, now + timedelta(days=30)))
    await session.flush()

    with pytest.raises(DataCommandError, match="stripe"):
        await apply_state(session, user.id, AccountState.PREMIUM, settings, now)


async def test_expired_store_grant_does_not_block(
    session: AsyncSession, settings: Settings
) -> None:
    now = utc_now()
    user = await _user(session, settings, "expired_store")
    session.add(_store_grant(user, GrantSource.APPLE, now - timedelta(days=1)))
    await session.flush()

    await apply_state(session, user.id, AccountState.PREMIUM, settings, now)

    assert (await _entitlement(session, user)).premium_source == "comp"
