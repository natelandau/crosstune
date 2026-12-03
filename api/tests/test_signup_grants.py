"""A new account starts free, or with the comp its email or its Apple build gets, exactly once."""

from __future__ import annotations

from datetime import timedelta
from typing import TYPE_CHECKING

import pytest
from sqlalchemy import select

from crosstune.billing.grants import grant_comp, revoke_comp
from crosstune.db.base import utc_now
from crosstune.models import Entitlement, Grant, PendingComp, User
from crosstune.vocabulary import GrantKind, GrantSource
from tests.helpers import client_headers

if TYPE_CHECKING:
    from sqlalchemy.ext.asyncio import AsyncSession

pytestmark = pytest.mark.anyio


async def _grants(session: AsyncSession) -> list[Grant]:
    return list((await session.scalars(select(Grant))).all())


@pytest.mark.parametrize(
    ("client_build", "comped"),
    [
        pytest.param(("ios", "1.8.1"), True, id="ios before the free plan"),
        pytest.param(("macos", "1.8.1"), True, id="macos before the free plan"),
        pytest.param(("ios", "1.9.0"), False, id="first ios with the free plan"),
        pytest.param(("web", "1.8.1"), False, id="web"),
        pytest.param(None, False, id="no client named"),
    ],
)
async def test_only_an_apple_build_older_than_the_free_plan_starts_with_a_comp(
    client, auth_headers, verify_session, client_build: tuple[str, str] | None, *, comped: bool
) -> None:
    before = utc_now()
    headers = auth_headers("user_a") | (client_headers(*client_build) if client_build else {})

    assert (await client.get("/v1/me", headers=headers)).status_code == 200

    grants = await _grants(verify_session)
    entitlement = await verify_session.scalar(select(Entitlement))
    if not comped:
        assert grants == []
        assert entitlement.premium_source is None
        return
    (grant,) = grants
    assert (grant.kind, grant.source) == (GrantKind.PREMIUM, GrantSource.COMP)
    assert grant.granted_by == "system"
    assert grant.reason
    assert grant.expires_at is not None
    assert before + timedelta(days=30) <= grant.expires_at <= utc_now() + timedelta(days=30)
    assert entitlement.premium_source == GrantSource.COMP
    assert entitlement.premium_expires_at == grant.expires_at


@pytest.mark.parametrize(
    "client_build", [("ios", "1.8.1"), ("macos", "1.8.1"), ("ios", "1.9.0"), ("web", "1.8.1"), None]
)
async def test_a_pending_comp_wins_whatever_the_client(
    client, make_token, verify_session, client_build: tuple[str, str] | None
) -> None:
    verify_session.add(PendingComp(email="friend@example.com", storage_addon=True))
    await verify_session.commit()
    token = make_token("user_a", email="Friend@Example.com")
    headers = {"Authorization": f"Bearer {token}"} | (
        client_headers(*client_build) if client_build else {}
    )

    assert (await client.get("/v1/me", headers=headers)).status_code == 200

    grants = await _grants(verify_session)
    assert {(g.kind, g.source) for g in grants} == {
        (GrantKind.PREMIUM, GrantSource.COMP),
        (GrantKind.STORAGE_ADDON, GrantSource.COMP),
    }
    assert all(g.expires_at is None for g in grants)
    assert await verify_session.scalar(select(PendingComp)) is None
    entitlement = await verify_session.scalar(select(Entitlement))
    assert entitlement.premium_source == GrantSource.COMP


async def test_an_unverified_email_claims_no_pending_comp_and_is_not_stored(
    client, make_token, verify_session
) -> None:
    verify_session.add(PendingComp(email="friend@example.com"))
    await verify_session.commit()
    token = make_token("user_a", email="friend@example.com", email_verified=False)

    await client.get("/v1/me", headers={"Authorization": f"Bearer {token}"})

    assert await _grants(verify_session) == []
    assert await verify_session.scalar(select(PendingComp)) is not None
    assert (await verify_session.scalar(select(User))).email is None


async def test_an_expired_pending_comp_is_dropped_and_the_account_is_free(
    client, make_token, verify_session
) -> None:
    verify_session.add(
        PendingComp(email="friend@example.com", expires_at=utc_now() - timedelta(days=1))
    )
    await verify_session.commit()
    headers = {"Authorization": f"Bearer {make_token('user_a', email='friend@example.com')}"}

    assert (await client.get("/v1/me", headers=headers)).status_code == 200

    assert await _grants(verify_session) == []
    assert await verify_session.scalar(select(PendingComp)) is None


async def test_later_requests_create_nothing(client, auth_headers, verify_session) -> None:
    headers = auth_headers("user_a") | client_headers("ios", "1.8.1")
    await client.get("/v1/me", headers=auth_headers("user_a"))
    first = {g.id for g in await _grants(verify_session)}
    seq = (await verify_session.scalar(select(Entitlement))).server_seq
    await verify_session.rollback()

    await client.get("/v1/me", headers=headers)

    assert {g.id for g in await _grants(verify_session)} == first
    assert (await verify_session.scalar(select(Entitlement))).server_seq == seq


async def test_a_changed_email_on_an_existing_user_grants_nothing(
    client, make_token, verify_session
) -> None:
    verify_session.add(PendingComp(email="new@example.com"))
    await verify_session.commit()
    first = {"Authorization": f"Bearer {make_token('user_a', email='old@example.com')}"}
    later = {"Authorization": f"Bearer {make_token('user_a', email='new@example.com')}"}

    await client.get("/v1/me", headers=first)
    await client.get("/v1/me", headers=later)

    assert await _grants(verify_session) == []
    assert (await verify_session.scalar(select(User))).email == "new@example.com"
    assert await verify_session.scalar(select(PendingComp)) is not None


async def test_a_token_without_an_email_makes_a_free_account(
    client, make_token, verify_session
) -> None:
    headers = {"Authorization": f"Bearer {make_token('user_a', email=None)}"}

    assert (await client.get("/v1/me", headers=headers)).status_code == 200

    assert await _grants(verify_session) == []


async def test_grant_comp_stores_who_and_why(client, auth_headers, verify_session) -> None:
    await client.get("/v1/me", headers=auth_headers("user_a"))
    user_id = (await verify_session.scalar(select(User))).id

    grant = await grant_comp(
        verify_session,
        user_id,
        expires_at=None,
        storage_addon=False,
        granted_by="operator",
        reason="beta tester",
        now=utc_now(),
    )

    assert (grant.granted_by, grant.reason) == ("operator", "beta tester")


async def test_comp_upsert_and_revoke(client, auth_headers, verify_session) -> None:
    await client.get("/v1/me", headers=auth_headers("user_a"))
    user_id = (await verify_session.scalar(select(User))).id
    now = utc_now()

    for addon in (True, False):
        await grant_comp(
            verify_session,
            user_id,
            expires_at=None,
            storage_addon=addon,
            granted_by="t",
            reason="r",
            now=now,
        )
    addon_grant = await verify_session.scalar(
        select(Grant).where(Grant.kind == GrantKind.STORAGE_ADDON)
    )
    assert addon_grant.expires_at == now

    assert await revoke_comp(verify_session, user_id, now) is True
    assert await revoke_comp(verify_session, user_id, now) is False
