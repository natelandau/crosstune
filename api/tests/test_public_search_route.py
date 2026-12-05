"""POST /v1/public/links/search answers the Apple app with no account, within its own limits."""

from __future__ import annotations

import json
import uuid
from pathlib import Path
from typing import TYPE_CHECKING

import httpx2
import pytest
from pydantic import SecretStr

from crosstune.links.search import internet_archive, tidal
from crosstune.links.search.budget import OutboundBudget
from crosstune.links.search.registry import SearchTokens
from crosstune.links.search.tokens import TIDAL_TOKEN_URL
from crosstune.ratelimit import RateLimiter
from crosstune.vocabulary import Provider
from tests.helpers import Clock

if TYPE_CHECKING:
    from fastapi import FastAPI

    from crosstune.config import Settings
    from tests.conftest import MockHttp

pytestmark = pytest.mark.anyio

FIXTURES = Path(__file__).parent / "fixtures" / "search"
ARCHIVE_SEARCH = "https://archive.org/advancedsearch.php"
TIDAL_API = "https://openapi.tidal.com/"
TIDAL_SEARCH = "https://openapi.tidal.com/v2/searchResults"
TIDAL_TRACKS = "https://openapi.tidal.com/v2/tracks"
PUBLIC_URL = "/v1/public/links/search"
ACCOUNT_URL = "/v1/links/search"
INSTALL_ID_HEADER = "X-Install-ID"


def _fixture(name: str) -> dict:
    return json.loads((FIXTURES / f"{name}.json").read_text())


def _headers(install_id: uuid.UUID | None = None, platform: str | None = "ios") -> dict[str, str]:
    headers = {INSTALL_ID_HEADER: str(install_id or uuid.uuid4())}
    if platform is not None:
        headers["X-Client-Platform"] = platform
        headers["X-Client-Version"] = "1.0.0"
    return headers


def _archive_body() -> dict:
    return {"q": "silver spear", "providers": ["internet_archive"]}


def _tidal_body() -> dict:
    return {"q": "silver spear", "providers": ["tidal"]}


@pytest.fixture(autouse=True)
def archive_answers(mock_http: MockHttp) -> None:
    mock_http.add(ARCHIVE_SEARCH, httpx2.Response(200, json=_fixture("internet_archive")))


async def test_searches_without_a_token(client) -> None:
    response = await client.post(PUBLIC_URL, json=_archive_body(), headers=_headers())

    assert response.status_code == 200
    [group] = response.json()["groups"]
    assert (group["provider"], group["status"]) == ("internet_archive", "results")
    assert group["results"]


@pytest.mark.parametrize("platform", ["web", None])
async def test_refuses_a_web_or_missing_platform(client, platform) -> None:
    response = await client.post(
        PUBLIC_URL, json=_archive_body(), headers=_headers(platform=platform)
    )

    assert response.status_code == 404


@pytest.mark.parametrize("install_id", [None, "not-a-uuid"])
async def test_refuses_a_missing_or_malformed_install_id(client, install_id) -> None:
    headers = {k: v for k, v in _headers().items() if k != INSTALL_ID_HEADER}
    if install_id is not None:
        headers[INSTALL_ID_HEADER] = install_id

    response = await client.post(PUBLIC_URL, json=_archive_body(), headers=headers)

    assert response.status_code == 422


async def test_limits_each_install(app, client) -> None:
    install = uuid.uuid4()
    per_install = app.state.settings.public_searches_per_minute_per_install
    for _ in range(per_install):
        response = await client.post(PUBLIC_URL, json=_archive_body(), headers=_headers(install))
        assert response.status_code == 200

    refused = await client.post(PUBLIC_URL, json=_archive_body(), headers=_headers(install))
    assert refused.status_code == 429
    assert float(refused.headers["Retry-After"]) > 0

    other = await client.post(PUBLIC_URL, json=_archive_body(), headers=_headers())
    assert other.status_code == 200


async def test_limits_all_installs_together(app, client) -> None:
    total = 3
    app.state.public_search_limiter = RateLimiter(limit=total, window_seconds=60.0)
    for _ in range(total):
        response = await client.post(PUBLIC_URL, json=_archive_body(), headers=_headers())
        assert response.status_code == 200

    install = uuid.uuid4()
    app.state.public_search_install_limiter = RateLimiter(limit=1, window_seconds=60.0)
    refused = await client.post(PUBLIC_URL, json=_archive_body(), headers=_headers(install))
    assert refused.status_code == 429
    assert "Retry-After" in refused.headers

    # The shared refusal spent none of the install's own limit.
    app.state.public_search_limiter = RateLimiter(limit=total, window_seconds=60.0)
    allowed = await client.post(PUBLIC_URL, json=_archive_body(), headers=_headers(install))
    assert allowed.status_code == 200


@pytest.fixture
def separate_budgets(app: FastAPI, settings: Settings, mock_http: MockHttp) -> None:
    """Give the account and public routes their own TIDAL adapter and budget, on a frozen clock."""
    configured = settings.model_copy(
        update={"tidal_client_id": "id", "tidal_client_secret": SecretStr("secret")}
    )
    tokens = SearchTokens.from_settings(configured)
    assert tokens.tidal is not None
    clock = Clock()
    account_budget = OutboundBudget.from_settings(configured, clock=clock)
    public_budget = OutboundBudget.from_public_settings(configured, clock=clock)
    app.state.search_budget = account_budget
    app.state.search_budget_public = public_budget
    app.state.search_adapters = {
        Provider.TIDAL: tidal.adapter(tokens.tidal, app.state.search_backoff, account_budget),
        Provider.INTERNET_ARCHIVE: internet_archive.adapter(account_budget),
    }
    app.state.search_adapters_public = {
        Provider.TIDAL: tidal.adapter(tokens.tidal, app.state.search_backoff, public_budget),
        Provider.INTERNET_ARCHIVE: internet_archive.adapter(public_budget),
    }
    mock_http.add(
        TIDAL_TOKEN_URL,
        httpx2.Response(200, json={"access_token": "tidal-access", "expires_in": 86_400}),
    )
    mock_http.add(TIDAL_SEARCH, httpx2.Response(200, json=_fixture("tidal")))
    mock_http.add(TIDAL_TRACKS, httpx2.Response(200, json=_fixture("tidal_tracks")))


async def test_spends_its_own_budget(
    app, client, auth_headers, mock_http, separate_budgets
) -> None:
    for _ in range(app.state.settings.public_search_tidal_burst):
        await app.state.search_budget_public.spend(Provider.TIDAL)

    public = await client.post(PUBLIC_URL, json=_tidal_body(), headers=_headers())
    assert public.json()["groups"][0]["status"] == "unavailable"
    assert not [c for c in mock_http.calls if str(c.url).startswith((TIDAL_API, TIDAL_TOKEN_URL))]

    account = await client.post(ACCOUNT_URL, json=_tidal_body(), headers=auth_headers("user_123"))
    assert account.json()["groups"][0]["status"] == "results"


async def test_a_cold_token_still_leaves_room_for_a_tidal_search(
    client, mock_http, separate_budgets
) -> None:
    response = await client.post(PUBLIC_URL, json=_tidal_body(), headers=_headers())

    [group] = response.json()["groups"]
    assert group["status"] == "results"
    assert group["results"]
    assert [c for c in mock_http.calls if str(c.url).startswith(TIDAL_TOKEN_URL)]


async def test_body_over_the_limit_is_refused_before_reading(app, client) -> None:
    app.state.settings.max_request_body_bytes = 100
    body = json.dumps({"q": "x" * 500, "providers": ["internet_archive"]})

    response = await client.post(
        PUBLIC_URL,
        content=body,
        headers={**_headers(), "Content-Type": "application/json"},
    )

    assert response.status_code == 413
