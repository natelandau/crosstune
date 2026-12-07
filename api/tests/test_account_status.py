"""A signed-out device asks whether its account was deleted, with a token that may be expired."""

from __future__ import annotations

import time
from typing import TYPE_CHECKING

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from sqlalchemy import func, select

from crosstune.body import ACCOUNT_STATUS_PATH
from crosstune.config import Settings
from crosstune.errors import ACCOUNT_DELETED_PROBLEM
from crosstune.models import AccountClientVersion, DeletedAccount, InactivityNotice, User
from tests.helpers import client_headers

if TYPE_CHECKING:
    import httpx2
    from sqlalchemy.ext.asyncio import AsyncSession

pytestmark = pytest.mark.anyio

ONE_DAY_SECONDS = 86_400


@pytest.fixture
def settings(database_url: str) -> Settings:
    return Settings(database_url=database_url, apple_min_version="1.2.4")


def _bearer(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


async def _ask(client, make_token, clerk_user_id: str, **claims) -> httpx2.Response:
    claims.setdefault("exp", int(time.time()) - ONE_DAY_SECONDS)
    return await client.post(
        ACCOUNT_STATUS_PATH, headers=_bearer(make_token(clerk_user_id, **claims))
    )


async def test_expired_token_of_a_deleted_account_answers_deleted(
    client, make_token, verify_session: AsyncSession
) -> None:
    verify_session.add(DeletedAccount(clerk_user_id="user_a"))
    await verify_session.commit()

    response = await _ask(client, make_token, "user_a")

    assert response.status_code == 200
    assert response.json() == {"deleted": True}


async def test_live_account_answers_not_deleted(client, make_token, auth_headers) -> None:
    assert (await client.get("/v1/me", headers=auth_headers("user_a"))).status_code == 200

    response = await _ask(client, make_token, "user_a")

    assert response.status_code == 200
    assert response.json() == {"deleted": False}


async def test_unknown_account_answers_not_deleted(
    client, make_token, verify_session: AsyncSession
) -> None:
    response = await _ask(client, make_token, "user_a")

    assert response.json() == {"deleted": False}
    assert await verify_session.scalar(select(func.count()).select_from(User)) == 0


_OTHER_KEY = rsa.generate_private_key(public_exponent=65537, key_size=2048)


@pytest.mark.parametrize(
    "claims",
    [
        {"kid": "retired-kid"},
        {"iss": "https://other"},
        {"sid": None},
        {"sts": "pending"},
        {"azp": "https://evil.example"},
    ],
    ids=["unknown-key", "wrong-issuer", "no-sid", "pending", "disallowed-party"],
)
async def test_unverifiable_tokens_are_refused(client, make_token, claims) -> None:
    response = await _ask(client, make_token, "user_a", **claims)

    assert response.status_code == 401
    assert response.json().get("type") != ACCOUNT_DELETED_PROBLEM


async def test_token_signed_by_another_key_is_refused(client, settings) -> None:
    now = int(time.time())
    token = jwt.encode(
        {
            "sub": "user_a",
            "iss": settings.clerk_issuer,
            "iat": now,
            "exp": now - ONE_DAY_SECONDS,
            "sid": "sess_test",
        },
        _OTHER_KEY,
        algorithm="RS256",
        headers={"kid": "test-kid"},
    )

    response = await client.post(ACCOUNT_STATUS_PATH, headers=_bearer(token))

    assert response.status_code == 401


async def test_missing_bearer_is_refused(client) -> None:
    assert (await client.post(ACCOUNT_STATUS_PATH)).status_code == 401


async def test_the_check_changes_nothing(
    client, make_token, auth_headers, verify_session: AsyncSession
) -> None:
    assert (await client.get("/v1/me", headers=auth_headers("user_a"))).status_code == 200
    user = await verify_session.scalar(select(User).where(User.clerk_user_id == "user_a"))
    verify_session.add(InactivityNotice(user_id=user.id, active_since=user.created_at))
    await verify_session.commit()
    before = (user.last_synced_at, user.updated_at)

    response = await client.post(
        ACCOUNT_STATUS_PATH,
        headers=_bearer(make_token("user_a")) | client_headers("web", "9.9.9"),
    )

    assert response.status_code == 200
    verify_session.expire_all()
    user = await verify_session.scalar(select(User).where(User.clerk_user_id == "user_a"))
    assert (user.last_synced_at, user.updated_at) == before
    assert await verify_session.scalar(select(func.count()).select_from(InactivityNotice)) == 1
    assert await verify_session.scalar(select(func.count()).select_from(AccountClientVersion)) == 0


async def test_the_check_is_limited_per_account(client, make_token, settings) -> None:
    for _ in range(settings.account_status_checks_per_hour):
        assert (await _ask(client, make_token, "user_a")).status_code == 200

    limited = await _ask(client, make_token, "user_a")

    assert limited.status_code == 429
    assert "Retry-After" in limited.headers
    assert (await _ask(client, make_token, "user_b")).status_code == 200


async def test_an_outdated_build_is_told_to_update_and_not_recorded(
    client, make_token, auth_headers, verify_session: AsyncSession
) -> None:
    assert (await client.get("/v1/me", headers=auth_headers("user_a"))).status_code == 200

    response = await client.post(
        ACCOUNT_STATUS_PATH,
        headers=_bearer(make_token("user_a")) | client_headers("ios", "0.0.1"),
    )

    assert response.status_code == 426
    assert await verify_session.scalar(select(func.count()).select_from(AccountClientVersion)) == 0


async def test_an_expired_token_with_a_body_is_still_answered(client, make_token) -> None:
    response = await client.post(
        ACCOUNT_STATUS_PATH,
        headers=_bearer(make_token("user_a", exp=int(time.time()) - ONE_DAY_SECONDS)),
        json={},
    )

    assert response.status_code == 200
