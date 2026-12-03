"""Access resolves from grants; the entitlements row changes only when the result does."""

from __future__ import annotations

import uuid
from datetime import timedelta
from typing import TYPE_CHECKING

import pytest

from crosstune.billing.access import (
    Access,
    PaidGrant,
    access_for,
    refresh_entitlement,
    resolve,
)
from crosstune.models import Grant, User
from crosstune.vocabulary import WITHDRAWAL_WINDOW, GrantKind, GrantSource
from tests.helpers import T0, add_user

if TYPE_CHECKING:
    from crosstune.config import Settings

pytestmark = pytest.mark.anyio

NOW = T0
PREMIUM = 3_000_000_000
ADDON = 50_000_000_000


def _grant(kind: GrantKind, source: GrantSource, expires_at=None, *, auto_renews=False) -> Grant:
    return Grant(
        kind=kind.value, source=source.value, expires_at=expires_at, auto_renews=auto_renews
    )


def _premium(source: GrantSource, expires_at=None, *, auto_renews=False) -> Grant:
    return _grant(GrantKind.PREMIUM, source, expires_at, auto_renews=auto_renews)


def test_no_grants_is_free(settings: Settings) -> None:
    result = resolve([], NOW, settings)

    assert result.access == Access(premium=False, quota_bytes=100_000_000, recording_limit=5)
    assert result.premium_source is None
    assert result.premium_quota_bytes == PREMIUM


@pytest.mark.parametrize("source", [GrantSource.COMP, GrantSource.TRIAL])
def test_a_server_grant_is_premium_with_no_recording_limit_until_it_ends(
    settings: Settings, source: GrantSource
) -> None:
    ends = NOW + timedelta(days=3)
    running = resolve([_premium(source, ends)], NOW, settings)
    ended = resolve([_premium(source, ends)], ends, settings)

    assert running.access == Access(premium=True, quota_bytes=PREMIUM, recording_limit=None)
    assert (running.premium_source, running.premium_expires_at) == (source, ends)
    assert ended.access == Access(premium=False, quota_bytes=100_000_000, recording_limit=5)
    assert (ended.premium_source, ended.premium_expires_at) == (source, ends)


def test_expired_trial_with_open_comp_reports_comp(settings: Settings) -> None:
    ended = NOW - timedelta(days=1)
    result = resolve(
        [_premium(GrantSource.TRIAL, ended), _premium(GrantSource.COMP)], NOW, settings
    )

    assert result.access.premium is True
    assert result.access.quota_bytes == PREMIUM
    assert result.premium_source == GrantSource.COMP
    assert result.premium_expires_at is None


@pytest.mark.parametrize("source", [GrantSource.COMP, GrantSource.TRIAL])
def test_addon_adds_to_a_server_grants_quota(settings: Settings, source: GrantSource) -> None:
    result = resolve(
        [_premium(source), _grant(GrantKind.STORAGE_ADDON, GrantSource.COMP)],
        NOW,
        settings,
    )

    assert result.access.quota_bytes == PREMIUM + ADDON
    assert result.premium_quota_bytes == PREMIUM + ADDON


def test_expiry_at_now_is_not_active(settings: Settings) -> None:
    result = resolve([_premium(GrantSource.COMP, NOW)], NOW, settings)

    assert result.access.premium is False


def test_reported_grant_is_the_longest_lasting(settings: Settings) -> None:
    soon, later = NOW + timedelta(days=1), NOW + timedelta(days=9)
    dated = resolve(
        [
            _premium(GrantSource.APPLE, soon, auto_renews=True),
            _premium(GrantSource.COMP, later),
        ],
        NOW,
        settings,
    )
    assert dated.premium_source == GrantSource.COMP
    assert dated.premium_expires_at == later
    assert dated.auto_renews is False

    open_ended = resolve(
        [_premium(GrantSource.STRIPE, later, auto_renews=True), _premium(GrantSource.COMP)],
        NOW,
        settings,
    )
    assert open_ended.premium_source == GrantSource.COMP
    assert open_ended.premium_expires_at is None


def test_paid_grants_list_each_stores_longest_subscription_under_the_reported_grant(
    settings: Settings,
) -> None:
    soon, later = NOW + timedelta(days=2), NOW + timedelta(days=9)
    result = resolve(
        [
            _premium(GrantSource.STRIPE, later, auto_renews=True),
            _premium(GrantSource.APPLE, soon),
            _premium(GrantSource.APPLE, later, auto_renews=True),
            _premium(GrantSource.APPLE, NOW - timedelta(days=1)),
            _premium(GrantSource.COMP),
        ],
        NOW,
        settings,
    )

    assert result.premium_source == GrantSource.COMP
    assert result.paid_grants == (
        PaidGrant(GrantSource.APPLE, later, auto_renews=True),
        PaidGrant(GrantSource.STRIPE, later, auto_renews=True),
    )


def test_paid_grants_skip_lapsed_subscriptions(settings: Settings) -> None:
    lapsed = resolve([_premium(GrantSource.STRIPE, NOW - timedelta(days=1))], NOW, settings)
    comp = resolve([_premium(GrantSource.COMP)], NOW, settings)

    assert lapsed.paid_grants == ()
    assert comp.paid_grants == ()


def test_equal_expiry_prefers_billing_then_comp_then_trial(settings: Settings) -> None:
    ends = NOW + timedelta(days=3)
    grants = [
        _premium(GrantSource.TRIAL, ends),
        _premium(GrantSource.COMP, ends),
        _premium(GrantSource.APPLE, ends, auto_renews=True),
    ]

    assert resolve(grants, NOW, settings).premium_source == GrantSource.APPLE
    assert resolve(grants[:2], NOW, settings).premium_source == GrantSource.COMP


@pytest.mark.parametrize(
    ("grants", "source", "ended_days_ago"),
    [
        ([(GrantSource.TRIAL, 1)], GrantSource.TRIAL, 1),
        ([(GrantSource.TRIAL, 40), (GrantSource.STRIPE, 2)], GrantSource.STRIPE, 2),
        ([(GrantSource.APPLE, 1), (GrantSource.TRIAL, 30)], GrantSource.APPLE, 1),
        ([(GrantSource.TRIAL, 1), (GrantSource.COMP, 5)], GrantSource.TRIAL, 1),
    ],
)
def test_a_free_account_reports_the_premium_grant_it_lost_last(
    settings: Settings,
    grants: list[tuple[GrantSource, int]],
    source: GrantSource,
    ended_days_ago: int,
) -> None:
    held = [_premium(held, NOW - timedelta(days=days)) for held, days in grants]
    result = resolve(held, NOW, settings)

    assert result.access.premium is False
    assert result.premium_source == source
    assert result.premium_expires_at == NOW - timedelta(days=ended_days_ago)
    assert result.auto_renews is False
    assert result.paid_grants == ()


async def test_access_for_reads_grants(session, settings: Settings) -> None:
    user_id = await add_user(session)
    assert (await access_for(session, user_id, settings, NOW)).premium is False

    grant = _premium(GrantSource.COMP)
    grant.user_id = user_id
    session.add(grant)
    await session.flush()

    assert (await access_for(session, user_id, settings, NOW)).quota_bytes == PREMIUM


async def test_refresh_bumps_server_seq_only_on_change(session, settings: Settings) -> None:
    user_id = await add_user(session)

    row = await refresh_entitlement(session, user_id, settings, NOW)
    first_seq = row.server_seq
    assert isinstance(first_seq, int)
    assert row.premium_source is None

    row = await refresh_entitlement(session, user_id, settings, NOW)
    assert row.server_seq == first_seq

    grant = _premium(GrantSource.COMP)
    grant.user_id = user_id
    session.add(grant)
    await session.flush()

    row = await refresh_entitlement(session, user_id, settings, NOW)
    assert isinstance(row.server_seq, int)
    assert row.server_seq > first_seq
    assert row.premium_source == "comp"
    assert row.premium_quota_bytes == PREMIUM


async def test_refresh_stores_paid_grants_and_leaves_them_unchanged_next_time(
    session, settings: Settings
) -> None:
    user_id = await add_user(session)
    ends = NOW + timedelta(days=30)
    for grant in (_premium(GrantSource.STRIPE, ends, auto_renews=True), _premium(GrantSource.COMP)):
        grant.user_id = user_id
        if grant.source == GrantSource.STRIPE:
            grant.external_id = "sub_1"
        session.add(grant)
    await session.flush()

    row = await refresh_entitlement(session, user_id, settings, NOW)
    first_seq = row.server_seq
    assert row.premium_source == "comp"
    assert row.paid_grants == [
        {"source": "stripe", "expires_at": ends.isoformat(), "auto_renews": True}
    ]
    row = await refresh_entitlement(session, user_id, settings, NOW)
    assert row.server_seq == first_seq


async def test_refresh_reports_no_trial_window_for_a_trial_grant(
    session, settings: Settings
) -> None:
    user_id = await add_user(session)
    trial = _premium(GrantSource.TRIAL, NOW + timedelta(days=9))
    trial.user_id = user_id
    session.add(trial)
    await session.flush()

    row = await refresh_entitlement(session, user_id, settings, NOW)

    assert (row.trial_starts_at, row.trial_ends_at) == (None, None)


def test_resolver_holds_premium_in_apple_grace(settings: Settings) -> None:
    grace_ends = NOW + timedelta(days=6)

    result = resolve([_premium(GrantSource.APPLE, grace_ends, auto_renews=False)], NOW, settings)

    assert result.access.premium is True
    assert result.premium_source == GrantSource.APPLE
    assert result.premium_expires_at == grace_ends


async def _paid_user(
    session, source: GrantSource, *, started_days_ago: int, withdrew: bool = False
) -> uuid.UUID:
    user_id = await add_user(session)
    grant = _premium(source, NOW + timedelta(days=365), auto_renews=True)
    grant.user_id = user_id
    grant.external_id = f"sub_{uuid.uuid4().hex}"
    grant.started_at = NOW - timedelta(days=started_days_ago)
    session.add(grant)
    if withdrew:
        user = await session.get(User, user_id)
        user.withdrew_at = NOW - timedelta(days=1)
    await session.flush()
    return user_id


async def test_refresh_opens_the_withdrawal_window_of_a_new_web_subscription(
    session, settings: Settings
) -> None:
    user_id = await _paid_user(session, GrantSource.STRIPE, started_days_ago=13)

    row = await refresh_entitlement(session, user_id, settings, NOW)

    assert row.withdraw_until == NOW - timedelta(days=13) + WITHDRAWAL_WINDOW
    assert row.withdrawal_used is False


async def test_refresh_closes_the_withdrawal_window_after_fourteen_days(
    session, settings: Settings
) -> None:
    user_id = await _paid_user(session, GrantSource.STRIPE, started_days_ago=13)
    row = await refresh_entitlement(session, user_id, settings, NOW)
    first_seq = row.server_seq

    row = await refresh_entitlement(session, user_id, settings, NOW + timedelta(days=2))

    assert row.withdraw_until is None
    assert row.server_seq > first_seq


async def test_refresh_gives_no_withdrawal_window_on_day_fifteen(
    session, settings: Settings
) -> None:
    user_id = await _paid_user(session, GrantSource.STRIPE, started_days_ago=15)

    row = await refresh_entitlement(session, user_id, settings, NOW)

    assert row.withdraw_until is None


async def test_refresh_gives_no_withdrawal_window_after_a_withdrawal(
    session, settings: Settings
) -> None:
    user_id = await _paid_user(session, GrantSource.STRIPE, started_days_ago=2, withdrew=True)

    row = await refresh_entitlement(session, user_id, settings, NOW)

    assert row.withdraw_until is None
    assert row.withdrawal_used is True


async def test_refresh_reports_a_used_withdrawal_with_no_premium_left(
    session, settings: Settings
) -> None:
    user_id = await add_user(session)
    user = await session.get(User, user_id)
    user.withdrew_at = NOW - timedelta(days=30)
    await session.flush()

    row = await refresh_entitlement(session, user_id, settings, NOW)

    assert row.premium_source is None
    assert row.withdrawal_used is True


async def test_refresh_gives_no_withdrawal_window_to_an_apple_subscription(
    session, settings: Settings
) -> None:
    user_id = await _paid_user(session, GrantSource.APPLE, started_days_ago=2)

    row = await refresh_entitlement(session, user_id, settings, NOW)

    assert row.withdraw_until is None
