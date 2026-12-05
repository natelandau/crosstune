"""POST /v1/links/search fans out to the chosen services and degrades per service."""

from __future__ import annotations

import asyncio
import json
import logging
import math
from pathlib import Path
from typing import TYPE_CHECKING

import httpx2
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec, rsa
from pydantic import SecretStr

from crosstune.links.search import apple_music, internet_archive, tidal
from crosstune.links.search.backoff import Backoff
from crosstune.links.search.budget import WAIT_SECONDS, OutboundBudget
from crosstune.links.search.registry import SearchTokens, adapters
from crosstune.links.search.service import AUTH_HOLD_SECONDS
from crosstune.links.search.tokens import TIDAL_TOKEN_URL
from crosstune.links.search.types import AdapterAnswer, RegionNotServedError, SearchHit
from crosstune.main import create_app
from crosstune.ratelimit import RateLimiter
from crosstune.vocabulary import Provider
from tests.helpers import Clock

if TYPE_CHECKING:
    from fastapi import FastAPI

    from crosstune.config import Settings
    from crosstune.links.search.types import Adapter
    from tests.conftest import MockHttp

pytestmark = pytest.mark.anyio

FIXTURES = Path(__file__).parent / "fixtures" / "search"
APPLE_SEARCH = "https://api.music.apple.com/v1/catalog/"
TIDAL_API = "https://openapi.tidal.com/"
TIDAL_SEARCH = "https://openapi.tidal.com/v2/searchResults"
TIDAL_TRACKS = "https://openapi.tidal.com/v2/tracks"
ARCHIVE_SEARCH = "https://archive.org/advancedsearch.php"
URL = "/v1/links/search"


def _pem() -> str:
    return (
        ec.generate_private_key(ec.SECP256R1())
        .private_bytes(
            serialization.Encoding.PEM,
            serialization.PrivateFormat.PKCS8,
            serialization.NoEncryption(),
        )
        .decode()
    )


def _body(*providers: str, q: str = "silver spear", **extra: str) -> dict:
    return {"q": q, "providers": list(providers), **extra}


def _fixture(name: str) -> dict:
    return json.loads((FIXTURES / f"{name}.json").read_text())


@pytest.fixture
def credentialed(app: FastAPI, settings: Settings, mock_http: MockHttp) -> SearchTokens:
    """Give the app Apple Music and TIDAL credentials, so both have adapters."""
    configured = settings.model_copy(
        update={
            "apple_team_id": "TEAM123456",
            "apple_music_key_id": "KEY1234567",
            "apple_music_private_key": SecretStr(_pem()),
            "tidal_client_id": "id",
            "tidal_client_secret": SecretStr("secret"),
        }
    )
    tokens = SearchTokens.from_settings(configured)
    app.state.search_tokens = tokens
    app.state.search_adapters = adapters(configured, tokens, app.state.search_backoff)
    mock_http.add(
        TIDAL_TOKEN_URL,
        httpx2.Response(200, json={"access_token": "tidal-access", "expires_in": 86_400}),
    )
    mock_http.add(ARCHIVE_SEARCH, httpx2.Response(200, json=_fixture("internet_archive")))
    return tokens


def _outbound(mock_http: MockHttp) -> list[httpx2.Request]:
    return [c for c in mock_http.calls if "clerk" not in str(c.url)]


async def test_groups_follow_the_fixed_order(client, auth_headers, mock_http) -> None:
    mock_http.add(ARCHIVE_SEARCH, httpx2.Response(200, json=_fixture("internet_archive")))
    response = await client.post(
        URL,
        json=_body("spotify", "internet_archive", "apple_music"),
        headers=auth_headers("user_123"),
    )

    assert response.status_code == 200
    assert [g["provider"] for g in response.json()["groups"]] == [
        "apple_music",
        "internet_archive",
        "spotify",
    ]


async def test_mixed_statuses_in_one_response(
    client, auth_headers, mock_http, credentialed
) -> None:
    mock_http.add(APPLE_SEARCH, httpx2.Response(200, json=_fixture("apple_music")))
    mock_http.add(TIDAL_SEARCH, httpx2.Response(500))
    response = await client.post(
        URL, json=_body("apple_music", "tidal", "spotify"), headers=auth_headers("user_123")
    )

    groups = response.json()["groups"]
    assert [(g["provider"], g["status"]) for g in groups] == [
        ("apple_music", "results"),
        ("tidal", "unavailable"),
        ("spotify", "search_only"),
    ]
    assert groups[0]["results"]
    assert groups[1]["results"] == groups[2]["results"] == []
    assert all(g["search_url"] for g in groups)


async def test_search_url_uses_the_country_that_answered(
    client, auth_headers, mock_http, credentialed
) -> None:
    mock_http.add(f"{APPLE_SEARCH}xx/", httpx2.Response(404))
    mock_http.add(f"{APPLE_SEARCH}us/", httpx2.Response(200, json=_fixture("apple_music")))
    response = await client.post(
        URL, json=_body("apple_music", country="XX"), headers=auth_headers("user_123")
    )

    [group] = response.json()["groups"]
    assert group["status"] == "results"
    assert "/us/search" in group["search_url"]


async def test_unconfigured_service_is_search_only(client, auth_headers, mock_http) -> None:
    response = await client.post(URL, json=_body("apple_music"), headers=auth_headers("user_123"))

    [group] = response.json()["groups"]
    assert group["status"] == "search_only"
    assert group["search_url"].startswith("https://music.apple.com/us/search?term=")
    assert _outbound(mock_http) == []


async def test_slippery_hill_answers_search_only(client, auth_headers, mock_http) -> None:
    response = await client.post(
        URL, json=_body("slippery_hill", q="cumberland gap"), headers=auth_headers("user_123")
    )

    [group] = response.json()["groups"]
    assert group["provider"] == "slippery_hill"
    assert group["status"] == "search_only"
    assert group["search_url"] == (
        "https://www.slippery-hill.com/tune-search?search_api_fulltext=cumberland%20gap"
    )
    assert _outbound(mock_http) == []


async def test_only_search_only_services_makes_no_outbound_call(
    client, auth_headers, mock_http
) -> None:
    response = await client.post(
        URL,
        json=_body("youtube", "spotify", "bandcamp", "soundcloud"),
        headers=auth_headers("user_123"),
    )

    assert {g["status"] for g in response.json()["groups"]} == {"search_only"}
    assert _outbound(mock_http) == []


async def test_auth_failure_invalidates_the_token(
    client, auth_headers, mock_http, credentialed, monkeypatch
) -> None:
    invalidated: list[str] = []
    token = credentialed.apple_music
    assert token is not None
    real = token.invalidate

    def spy() -> None:
        invalidated.append("apple_music")
        real()

    monkeypatch.setattr(token, "invalidate", spy)
    mock_http.add(APPLE_SEARCH, httpx2.Response(401))
    response = await client.post(URL, json=_body("apple_music"), headers=auth_headers("user_123"))

    [group] = response.json()["groups"]
    assert group["status"] == "unavailable"
    # The adapter drops the refused token itself; the service must not drop it a second time.
    assert invalidated == ["apple_music"]


async def test_slow_service_times_out_alone(app, client, auth_headers, settings: Settings) -> None:
    async def slow(*_args: object) -> AdapterAnswer:
        await asyncio.sleep(5)
        return AdapterAnswer([], "US")

    async def quick(*_args: object) -> AdapterAnswer:
        hit = SearchHit("https://archive.org/details/x", "internet_archive", "x", "X", None, None)
        return AdapterAnswer([hit], "US")

    app.state.settings = settings.model_copy(update={"link_resolve_timeout_seconds": 0.05})
    app.state.search_adapters = {Provider.APPLE_MUSIC: slow, Provider.INTERNET_ARCHIVE: quick}
    response = await client.post(
        URL,
        json=_body("apple_music", "internet_archive"),
        headers=auth_headers("user_123"),
    )

    assert [(g["provider"], g["status"]) for g in response.json()["groups"]] == [
        ("apple_music", "unavailable"),
        ("internet_archive", "results"),
    ]


async def test_services_run_concurrently(app, client, auth_headers) -> None:
    """Each adapter waits for the other to start, which only a concurrent run satisfies."""
    started = {Provider.APPLE_MUSIC: asyncio.Event(), Provider.INTERNET_ARCHIVE: asyncio.Event()}

    def waits_for(own: Provider, other: Provider) -> Adapter:
        async def search(*_args: object) -> AdapterAnswer:
            started[own].set()
            # A sequential run never sets the other event, so the wait fails instead of hanging.
            await asyncio.wait_for(started[other].wait(), timeout=2)
            return AdapterAnswer([], "US")

        return search

    app.state.search_adapters = {
        Provider.APPLE_MUSIC: waits_for(Provider.APPLE_MUSIC, Provider.INTERNET_ARCHIVE),
        Provider.INTERNET_ARCHIVE: waits_for(Provider.INTERNET_ARCHIVE, Provider.APPLE_MUSIC),
    }
    response = await client.post(
        URL,
        json=_body("apple_music", "internet_archive"),
        headers=auth_headers("user_123"),
    )

    assert [g["status"] for g in response.json()["groups"]] == ["results", "results"]


async def test_a_requested_service_twice_is_one_group(client, auth_headers) -> None:
    response = await client.post(
        URL, json=_body("spotify", "spotify"), headers=auth_headers("user_123")
    )

    assert [g["provider"] for g in response.json()["groups"]] == ["spotify"]


async def test_a_raising_adapter_is_unavailable(
    app, client, auth_headers, caplog: pytest.LogCaptureFixture
) -> None:
    async def broken(*_args: object) -> AdapterAnswer:
        msg = "boom"
        raise RuntimeError(msg)

    app.state.search_adapters = {Provider.INTERNET_ARCHIVE: broken}
    with caplog.at_level(logging.WARNING):
        response = await client.post(
            URL, json=_body("internet_archive"), headers=auth_headers("user_123")
        )

    assert response.status_code == 200
    assert response.json()["groups"][0]["status"] == "unavailable"
    [record] = [r for r in caplog.records if r.getMessage() == "music search failed"]
    assert record.levelno == logging.WARNING
    assert record.provider == "internet_archive"


def _search_log(caplog: pytest.LogCaptureFixture) -> logging.LogRecord:
    [record] = [r for r in caplog.records if r.name == "crosstune.links.search.service"]
    return record


async def test_refused_credentials_log_an_error_without_the_token(
    client, auth_headers, mock_http, credentialed, caplog: pytest.LogCaptureFixture
) -> None:
    mock_http.add(APPLE_SEARCH, httpx2.Response(401))
    with caplog.at_level(logging.WARNING):
        response = await client.post(
            URL, json=_body("apple_music"), headers=auth_headers("user_123")
        )

    assert response.json()["groups"][0]["status"] == "unavailable"
    record = _search_log(caplog)
    assert record.levelno == logging.ERROR
    assert record.exc_info is None
    assert record.provider == "apple_music"
    assert "Bearer" not in caplog.text
    assert "Bearer" not in repr(vars(record))


async def test_a_signing_failure_logs_an_error_without_the_key(
    client, auth_headers, credentialed, caplog: pytest.LogCaptureFixture, monkeypatch
) -> None:
    # ES256 cannot sign with an RSA key, so signing fails the way a corrupt key would.
    rsa_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    monkeypatch.setattr(credentialed.apple_music, "_private_key", rsa_key)
    with caplog.at_level(logging.WARNING):
        response = await client.post(
            URL, json=_body("apple_music"), headers=auth_headers("user_123")
        )

    assert response.json()["groups"][0]["status"] == "unavailable"
    record = _search_log(caplog)
    assert record.levelno == logging.ERROR
    assert record.exc_info is None
    assert "PRIVATE KEY" not in caplog.text


async def test_a_timeout_logs_a_warning_with_its_traceback(
    app, client, auth_headers, settings: Settings, caplog: pytest.LogCaptureFixture
) -> None:
    async def slow(*_args: object) -> AdapterAnswer:
        await asyncio.sleep(5)
        return AdapterAnswer([], "US")

    app.state.settings = settings.model_copy(update={"link_resolve_timeout_seconds": 0.05})
    app.state.search_adapters = {Provider.INTERNET_ARCHIVE: slow}
    with caplog.at_level(logging.WARNING):
        await client.post(URL, json=_body("internet_archive"), headers=auth_headers("user_123"))

    record = _search_log(caplog)
    assert record.levelno == logging.WARNING
    assert record.exc_info is not None


@pytest.mark.parametrize(
    "body",
    [
        _body("spotify", q=""),
        _body("spotify", q="x" * 201),
        _body("other"),
        {"q": "silver spear"},
        _body("spotify", country="USA"),
        _body("spotify", country="U1"),
        _body("nonsense"),
    ],
)
async def test_invalid_requests(client, auth_headers, body) -> None:
    response = await client.post(URL, json=body, headers=auth_headers("user_123"))

    assert response.status_code == 422
    assert response.headers["content-type"] == "application/problem+json"


async def test_country_defaults_to_us(client, auth_headers) -> None:
    response = await client.post(URL, json=_body("apple_music"), headers=auth_headers("user_123"))

    assert "/us/search" in response.json()["groups"][0]["search_url"]


async def test_country_is_passed_uppercased(app, client, auth_headers) -> None:
    seen: list[str] = []

    async def adapter(_query: str, country: str, *_rest: object) -> AdapterAnswer:
        seen.append(country)
        return AdapterAnswer([], "US")

    app.state.search_adapters = {Provider.INTERNET_ARCHIVE: adapter}
    await client.post(
        URL,
        json=_body("internet_archive", country="ie"),
        headers=auth_headers("user_123"),
    )

    assert seen == ["IE"]


async def test_the_region_fallback_gets_what_is_left_of_the_timeout(
    app, client, auth_headers
) -> None:
    timeouts: list[float] = []

    async def adapter(
        _query: str,
        country: str,
        _client: object,
        timeout: float,  # noqa: ASYNC109 -- the adapter signature
    ) -> AdapterAnswer:
        timeouts.append(timeout)
        if country != "US":
            await asyncio.sleep(0.01)
            raise RegionNotServedError(country)
        return AdapterAnswer([], country)

    app.state.search_adapters = {Provider.INTERNET_ARCHIVE: adapter}
    await client.post(
        URL, json=_body("internet_archive", country="ZZ"), headers=auth_headers("user_123")
    )

    assert len(timeouts) == 2
    assert timeouts[1] < timeouts[0]


async def test_search_rate_limit(app, client, auth_headers) -> None:
    resolve_limiter = app.state.link_resolve_limiter
    headers = auth_headers("user_123")

    codes = [
        (await client.post(URL, json=_body("spotify"), headers=headers)).status_code
        for _ in range(20)
    ]
    refused = await client.post(URL, json=_body("spotify"), headers=headers)

    assert codes == [200] * 20
    assert refused.status_code == 429
    assert refused.headers["content-type"] == "application/problem+json"
    assert 0 < int(refused.headers["retry-after"]) <= 60
    assert resolve_limiter.tracked == 0
    assert isinstance(app.state.link_search_limiter, RateLimiter)


async def test_invalid_requests_do_not_count_against_the_rate_limit(client, auth_headers) -> None:
    headers = auth_headers("user_123")
    # A first valid search commits the caller's account, so every later request is charged
    # to the same user rather than to an account the 422 rolls back.
    first = await client.post(URL, json=_body("spotify"), headers=headers)

    codes = [
        (await client.post(URL, json=_body("spotify", q=""), headers=headers)).status_code
        for _ in range(25)
    ]
    valid = await client.post(URL, json=_body("spotify"), headers=headers)

    assert first.status_code == 200
    assert codes == [422] * 25
    assert valid.status_code == 200


async def test_get_is_not_allowed(client, auth_headers) -> None:
    response = await client.get(URL, headers=auth_headers("user_123"))

    assert response.status_code == 405


async def test_requires_sign_in(client) -> None:
    response = await client.post(URL, json=_body("spotify"))

    assert response.status_code == 401


@pytest.mark.parametrize(("retry_after", "held_for"), [("30", 30.0), (None, 60.0)])
async def test_a_rate_limited_service_is_left_alone_until_it_may_be_called(
    app, client, auth_headers, mock_http, credentialed, retry_after, held_for
) -> None:
    clock = Clock()
    app.state.search_backoff = Backoff(clock=clock)
    headers = {"Retry-After": retry_after} if retry_after else {}
    mock_http.add(TIDAL_SEARCH, httpx2.Response(429, headers=headers))

    async def tidal_status() -> str:
        response = await client.post(URL, json=_body("tidal"), headers=auth_headers("user_123"))
        [group] = response.json()["groups"]
        return group["status"]

    assert await tidal_status() == "unavailable"
    assert len([c for c in _outbound(mock_http) if str(c.url).startswith(TIDAL_SEARCH)]) == 1

    clock.now += held_for - 1
    assert await tidal_status() == "unavailable"
    assert len([c for c in _outbound(mock_http) if str(c.url).startswith(TIDAL_SEARCH)]) == 1

    clock.now += 1
    assert await tidal_status() == "unavailable"
    assert len([c for c in _outbound(mock_http) if str(c.url).startswith(TIDAL_SEARCH)]) == 2


async def test_a_rate_limit_holds_only_that_service(
    app, client, auth_headers, mock_http, credentialed
) -> None:
    app.state.search_backoff = Backoff(clock=Clock())
    mock_http.add(TIDAL_SEARCH, httpx2.Response(429, headers={"Retry-After": "30"}))
    mock_http.add(APPLE_SEARCH, httpx2.Response(200, json=_fixture("apple_music")))
    await client.post(URL, json=_body("tidal"), headers=auth_headers("user_123"))

    response = await client.post(
        URL, json=_body("apple_music", "tidal"), headers=auth_headers("user_123")
    )

    assert [(g["provider"], g["status"]) for g in response.json()["groups"]] == [
        ("apple_music", "results"),
        ("tidal", "unavailable"),
    ]


async def test_refused_credentials_hold_the_service(
    app, client, auth_headers, mock_http, credentialed
) -> None:
    clock = Clock()
    app.state.search_backoff = Backoff(clock=clock)
    mock_http.add(TIDAL_TOKEN_URL, httpx2.Response(401, json={"error": "invalid_client"}))
    headers = auth_headers("user_123")

    assert (await _tidal_group(client, headers))["status"] == "unavailable"
    assert (await _tidal_group(client, headers))["status"] == "unavailable"
    assert _calls_to(mock_http, TIDAL_TOKEN_URL) == 1

    clock.now += AUTH_HOLD_SECONDS
    await _tidal_group(client, headers)
    assert _calls_to(mock_http, TIDAL_TOKEN_URL) == 2


@pytest.fixture
def budget_clock(app: FastAPI, credentialed: SearchTokens) -> Clock:
    """Give every adapter the app's default budget, on a clock the test moves by hand."""
    clock = Clock()
    budget = OutboundBudget.from_settings(app.state.settings, clock=clock, sleep=_no_wait)
    assert credentialed.apple_music is not None
    assert credentialed.tidal is not None
    app.state.search_budget = budget
    app.state.search_adapters = {
        Provider.APPLE_MUSIC: apple_music.adapter(credentialed.apple_music, budget),
        Provider.TIDAL: tidal.adapter(credentialed.tidal, app.state.search_backoff, budget),
        Provider.INTERNET_ARCHIVE: internet_archive.adapter(budget),
    }
    return clock


async def _no_wait(_seconds: float) -> None:
    """Return at once without moving the clock, so a burst of searches arrives together."""


def _tidal_requests_allowed(settings: Settings) -> int:
    """Return how many TIDAL requests a burst at one instant may send, waits included."""
    waited_for = math.floor(settings.tidal_search_requests_per_second * WAIT_SECONDS)
    return settings.tidal_search_burst + waited_for


def _calls_to(mock_http: MockHttp, prefix: str | tuple[str, ...]) -> int:
    return len([c for c in _outbound(mock_http) if str(c.url).startswith(prefix)])


async def _tidal_group(client, headers: dict[str, str]) -> dict:
    response = await client.post(URL, json=_body("tidal"), headers=headers)
    [group] = response.json()["groups"]
    return group


@pytest.fixture
def tidal_answers(mock_http: MockHttp) -> None:
    mock_http.add(TIDAL_SEARCH, httpx2.Response(200, json=_fixture("tidal")))
    mock_http.add(TIDAL_TRACKS, httpx2.Response(200, json=_fixture("tidal_tracks")))


async def test_one_accounts_burst_never_sends_tidal_more_than_the_budget(
    app, client, auth_headers, mock_http, budget_clock, tidal_answers
) -> None:
    headers = auth_headers("user_123")
    statuses = [(await _tidal_group(client, headers))["status"] for _ in range(10)]

    allowed = _tidal_requests_allowed(app.state.settings)
    assert _calls_to(mock_http, (TIDAL_API, TIDAL_TOKEN_URL)) == allowed
    # The token request spends one, then each search spends two, and the last search the
    # budget reaches answers without its artist lookup.
    answered = math.ceil((allowed - 1) / 2)
    assert statuses == ["results"] * answered + ["unavailable"] * (10 - answered)


async def test_a_spent_service_is_unavailable_without_a_call_while_others_answer(
    app, client, auth_headers, mock_http, budget_clock, tidal_answers
) -> None:
    mock_http.add(APPLE_SEARCH, httpx2.Response(200, json=_fixture("apple_music")))
    for _ in range(_tidal_requests_allowed(app.state.settings)):
        await app.state.search_budget.spend(Provider.TIDAL)

    response = await client.post(
        URL,
        json=_body("apple_music", "tidal", "internet_archive"),
        headers=auth_headers("user_123"),
    )

    assert [(g["provider"], g["status"]) for g in response.json()["groups"]] == [
        ("apple_music", "results"),
        ("tidal", "unavailable"),
        ("internet_archive", "results"),
    ]
    assert _calls_to(mock_http, TIDAL_API) == 0


async def test_another_account_gets_tidal_once_the_budget_refills(
    client, auth_headers, mock_http, budget_clock, tidal_answers
) -> None:
    first = auth_headers("user_123")
    for _ in range(10):
        await _tidal_group(client, first)
    second = auth_headers("user_456")

    assert (await _tidal_group(client, second))["status"] == "unavailable"
    budget_clock.now += 2
    group = await _tidal_group(client, second)
    assert group["status"] == "results"
    # The artist lookup had a token too.
    assert group["results"][0]["subtitle"]


@pytest.mark.parametrize(
    ("providers", "allowed"),
    [
        (("tidal",), 10),
        (("apple_music", "tidal", "internet_archive"), 5),
    ],
)
async def test_the_search_limit_counts_outbound_requests(
    client, auth_headers, mock_http, credentialed, tidal_answers, providers, allowed
) -> None:
    mock_http.add(APPLE_SEARCH, httpx2.Response(200, json=_fixture("apple_music")))
    headers = auth_headers("user_123")

    codes = [
        (await client.post(URL, json=_body(*providers), headers=headers)).status_code
        for _ in range(allowed + 1)
    ]

    assert codes == [200] * allowed + [429]


_TIDAL_QUERY = f"{TIDAL_SEARCH}?filter%5Bquery%5D=silver+spear&countryCode="
# Per service: the ZZ request it refuses, the US request it answers, and its host prefix.
_REGION_URLS = {
    "apple_music": (f"{APPLE_SEARCH}zz/", f"{APPLE_SEARCH}us/", APPLE_SEARCH),
    "tidal": (f"{_TIDAL_QUERY}ZZ", f"{_TIDAL_QUERY}US", TIDAL_API),
}


@pytest.mark.parametrize("provider", list(_REGION_URLS))
async def test_the_search_limit_counts_the_region_fallback(
    app, client, auth_headers, mock_http, credentialed, provider
) -> None:
    refused, answered, outbound = _REGION_URLS[provider]
    mock_http.add(refused, httpx2.Response(404))
    mock_http.add(answered, httpx2.Response(200, json=_fixture(provider)))
    mock_http.add(TIDAL_TRACKS, httpx2.Response(200, json=_fixture("tidal_tracks")))
    headers = auth_headers("user_123")
    limit = app.state.settings.link_searches_per_minute

    statuses = [
        (await client.post(URL, json=_body(provider, country="ZZ"), headers=headers)).status_code
        for _ in range(limit)
    ]

    assert statuses[-1] == 429
    assert _calls_to(mock_http, outbound) <= limit


async def test_the_app_gives_its_adapters_the_budget(
    app, client, auth_headers, mock_http, settings: Settings
) -> None:
    # No refill, so the real clock cannot add a token before the search runs.
    built = create_app(
        settings.model_copy(update={"internet_archive_search_requests_per_second": 0.0})
    )
    app.state.search_budget = built.state.search_budget
    app.state.search_adapters = built.state.search_adapters
    for _ in range(settings.internet_archive_search_burst):
        await app.state.search_budget.spend(Provider.INTERNET_ARCHIVE)

    response = await client.post(
        URL, json=_body("internet_archive"), headers=auth_headers("user_123")
    )

    assert response.json()["groups"][0]["status"] == "unavailable"
    assert _outbound(mock_http) == []
