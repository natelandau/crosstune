"""Reading playlists for an import. The links are checked against fixtures/import, as the clients do."""

from __future__ import annotations

import contextlib
import json
from typing import TYPE_CHECKING, Any

import httpx2
import pytest
from pydantic import SecretStr

from crosstune.errors import LimitReason
from crosstune.imports.playlists import PlaylistRef, parse_playlist, playlist_budget
from crosstune.links.search.backoff import Backoff
from crosstune.links.search.budget import OutboundBudget, OverBudgetError, TokenBucket
from crosstune.links.search.registry import SearchTokens
from crosstune.links.search.tokens import TIDAL_TOKEN_URL
from crosstune.ratelimit import RateLimiter
from crosstune.request_log import INSTALL_ID_STATE_KEY, REQUEST_LOGGER
from crosstune.vocabulary import LIMITS, Provider
from tests.helpers import Clock, client_headers, ec_pem, install_headers, tidal_items
from tests.shared_cases import FIXTURES_ROOT

if TYPE_CHECKING:
    from collections.abc import Callable

    from fastapi import FastAPI

    from crosstune.config import Settings

pytestmark = pytest.mark.anyio

URL = "/v1/import/playlist"
PUBLIC_URL = "/v1/public/import/playlist"
APPLE_ID = "pl.u-Invented123"
APPLE_LINK = f"https://music.apple.com/ie/playlist/kitchen-tunes/{APPLE_ID}"
APPLE_PATH = f"/v1/catalog/ie/playlists/{APPLE_ID}"
TIDAL_ID = "748d84d2-37dc-4900-9bc5-68d8ac89d354"
TIDAL_LINK = f"https://tidal.com/playlist/{TIDAL_ID}"
TIDAL_PATH = f"/v2/playlists/{TIDAL_ID}"
LINKS = {"apple_music": APPLE_LINK, "tidal": TIDAL_LINK}
CURSOR = "cursor_" + "x" * 229


LINK_CASES: list[dict[str, Any]] = json.loads(
    (FIXTURES_ROOT / "import" / "playlist-links.json").read_text()
)


@pytest.mark.parametrize("case", LINK_CASES, ids=[case["name"] for case in LINK_CASES])
def test_finds_the_playlist_links_the_clients_find(case: dict[str, Any]) -> None:
    ref = parse_playlist(case["input"])

    assert (None if ref is None else {"provider": ref.provider}) == case["expected"]


@pytest.mark.parametrize(
    ("url", "expected"),
    [
        pytest.param(
            f"http://music.apple.com/IE/playlist/{APPLE_ID}/?l=en#top",
            PlaylistRef(Provider.APPLE_MUSIC, APPLE_ID, "ie"),
            id="apple",
        ),
        pytest.param(
            f"https://music.apple.com/playlist/caf%C3%A9/{APPLE_ID}",
            PlaylistRef(Provider.APPLE_MUSIC, APPLE_ID, "us"),
            id="apple-with-no-storefront",
        ),
        pytest.param(TIDAL_LINK, PlaylistRef(Provider.TIDAL, TIDAL_ID), id="tidal"),
        pytest.param(
            f"\ufeff{TIDAL_LINK}", PlaylistRef(Provider.TIDAL, TIDAL_ID), id="byte-order-mark"
        ),
        pytest.param(f"{TIDAL_LINK}\u0085", None, id="next-line-is-no-whitespace"),
        pytest.param(f"\x00{TIDAL_LINK}", None, id="control-character-in-front"),
        pytest.param(TIDAL_LINK.replace("list", "li\nst"), None, id="line-break-in-the-path"),
        pytest.param(TIDAL_LINK.replace("tidal", "ti\tdal"), None, id="tab-in-the-host"),
        pytest.param(
            "https://music.apple.com/us/playlist/x/pl.a%2F..%2Fsongs", None, id="apple-escaped-path"
        ),
        pytest.param(
            f"https://music.apple.com.example.com/us/playlist/x/{APPLE_ID}",
            None,
            id="look-alike-host",
        ),
        pytest.param(
            f"https://tidal.com@example.com/playlist/{TIDAL_ID}", None, id="host-after-a-login"
        ),
        pytest.param("https://[::1", None, id="not-an-address"),
    ],
)
def test_parse_playlist(url: str, expected: PlaylistRef | None) -> None:
    assert parse_playlist(url) == expected


class FakeServices:
    """Apple Music and TIDAL, each answering for one playlist.

    `answers` maps a path and the position asked for to the answer.
    """

    def __init__(self) -> None:
        self.calls: list[httpx2.Request] = []
        self.token_answer: httpx2.Response | Exception = httpx2.Response(
            200, json={"access_token": "tidal-access", "expires_in": 86_400}
        )
        self.error: Exception | None = None
        self.on_request: Callable[[], None] | None = None
        self.answers: dict[tuple[str, str | None], httpx2.Response] = {
            (APPLE_PATH, None): _json({"data": [{"attributes": {"name": "Kitchen Tunes"}}]}),
            (f"{APPLE_PATH}/tracks", None): _json(
                {
                    "data": [_song(3, "Cluck Old Hen"), _song(1, "Sally Ann")],
                    "next": f"/v1/catalog/ie/playlists/{APPLE_ID}/tracks?offset=300&l=en",
                }
            ),
            (f"{APPLE_PATH}/tracks", "300"): _json({"data": [_song(3, "Cluck Old Hen")]}),
            (TIDAL_PATH, None): _json({"data": {"attributes": {"name": "Kitchen Tunes"}}}),
            (f"{TIDAL_PATH}/relationships/items", None): _json(
                tidal_items(("3", "Cluck Old Hen", None), ("1", "Sally Ann", "Live"), cursor=CURSOR)
            ),
            (f"{TIDAL_PATH}/relationships/items", CURSOR): _json(
                tidal_items(("3", "Cluck Old Hen", None))
            ),
        }

    def handle(self, request: httpx2.Request) -> httpx2.Response:
        self.calls.append(request)
        if self.on_request is not None:
            self.on_request()
        if str(request.url) == TIDAL_TOKEN_URL:
            if isinstance(self.token_answer, Exception):
                raise self.token_answer
            return self.token_answer
        if self.error is not None:
            raise self.error
        position = request.url.params.get("offset") or request.url.params.get("page[cursor]")
        return self.answers.get((request.url.path, position), httpx2.Response(404))

    def answer_tracks(self, provider: str, answer: httpx2.Response) -> None:
        """Set the first part's answer."""
        path = f"{APPLE_PATH}/tracks"
        if provider == "tidal":
            path = f"{TIDAL_PATH}/relationships/items"
        self.answers[path, None] = answer


def _json(body: object) -> httpx2.Response:
    # Escaped, as a service sends text that has no UTF-8 form.
    return httpx2.Response(200, content=json.dumps(body))


def _song(number: int, title: str, **attributes: object) -> dict:
    return {
        "id": str(number),
        "type": "songs",
        "attributes": {
            "name": title,
            "artistName": "The Invented Band",
            "albumName": "Kitchen Album",
            "url": f"https://music.apple.com/ie/album/kitchen/90?i={number}",
            **attributes,
        },
    }


@pytest.fixture
def clock() -> Clock:
    return Clock()


@pytest.fixture
def make_budget(settings: Settings, clock: Clock) -> Callable[..., object]:
    """Build a playlist budget, with search idle, whose waits move the clock and take no time."""
    total = TokenBucket(
        burst=settings.tidal_total_burst,
        per_second=settings.tidal_total_requests_per_second,
        clock=clock,
    )

    async def sleep(seconds: float) -> None:
        clock.now += seconds

    return lambda **sizes: playlist_budget(
        {Provider.TIDAL: TokenBucket(**sizes, clock=clock)}, tidal_total=total, sleep=sleep
    )


@pytest.fixture
def services(app: FastAPI, settings: Settings, clock: Clock, make_budget) -> FakeServices:
    """Give the app credentials for both services, fake answers, and a fake clock."""
    fake = FakeServices()
    app.state.http_client = httpx2.AsyncClient(transport=httpx2.MockTransport(fake.handle))
    app.state.search_tokens = SearchTokens.from_settings(
        settings.model_copy(
            update={
                "apple_team_id": "TEAM123456",
                "apple_music_key_id": "KEY1234567",
                "apple_music_private_key": SecretStr(ec_pem()),
                "tidal_client_id": "id",
                "tidal_client_secret": SecretStr("secret"),
            }
        )
    )
    app.state.search_backoff = Backoff(clock=clock)
    app.state.import_playlist_backoff = Backoff(clock=clock)
    app.state.import_playlist_budget = make_budget(burst=1, per_second=1.0)
    app.state.import_playlist_budget_public = make_budget(burst=1, per_second=0.5)
    return fake


@pytest.fixture
def post(client, auth_headers):
    """Ask for one part of a playlist with an account."""

    async def _post(url: str, position: str | None = None) -> httpx2.Response:
        return await client.post(
            URL, json={"url": url, "position": position}, headers=auth_headers("user_a")
        )

    return _post


@pytest.mark.parametrize(
    ("link", "links", "titles"),
    [
        pytest.param(
            APPLE_LINK,
            [f"https://music.apple.com/ie/album/kitchen/90?i={n}" for n in (3, 1, 3)],
            ["Cluck Old Hen", "Sally Ann", "Cluck Old Hen"],
            id="apple-music",
        ),
        pytest.param(
            TIDAL_LINK,
            [f"https://tidal.com/track/{n}" for n in (3, 1, 3)],
            ["Cluck Old Hen", "Sally Ann (Live)", "Cluck Old Hen"],
            id="tidal",
        ),
    ],
)
async def test_reads_every_page_in_order(services, post, link, links, titles) -> None:
    parts = [(await post(link)).json()]
    parts.append((await post(link, parts[0]["next_position"])).json())

    tracks = [track for part in parts for track in part["tracks"]]
    assert [track["title"] for track in tracks] == titles
    assert [track["url"] for track in tracks] == links
    assert {track["performer"] for track in tracks} == {"The Invented Band"}
    assert [part["name"] for part in parts] == ["Kitchen Tunes", None]
    assert parts[1]["next_position"] is None
    # The name is asked for once, with the first part.
    assert len([c for c in services.calls if c.url.path in (APPLE_PATH, TIDAL_PATH)]) == 1


@pytest.mark.parametrize(
    ("provider", "body"),
    [
        pytest.param(
            "apple_music",
            {
                "data": [
                    {**_song(1, "A Video"), "type": "music-videos"},
                    {"id": "2", "type": "songs"},
                    _song(3, " "),
                    _song(4, "Broken \ud800"),
                    _song(5, "x" * 300, artistName="y" * 300),
                ]
            },
            id="apple-music",
        ),
        pytest.param(
            "tidal",
            {
                "data": [
                    {"id": "1", "type": "videos"},
                    {"id": "2", "type": "tracks"},
                    {"id": "5", "type": "tracks"},
                ],
                "included": [
                    {"id": "1", "type": "videos", "attributes": {"title": "A Video"}},
                    {
                        "id": "5",
                        "type": "tracks",
                        "attributes": {"title": "x" * 300},
                        "relationships": {"artists": {"data": [{"id": "9", "type": "artists"}]}},
                    },
                    {"id": "9", "type": "artists", "attributes": {"name": "y" * 300}},
                ],
            },
            id="tidal",
        ),
    ],
)
async def test_keeps_only_tracks_with_a_title_and_cuts_long_text(
    services, post, provider, body
) -> None:
    services.answer_tracks(provider, _json(body))

    [track] = (await post(LINKS[provider])).json()["tracks"]

    assert track["title"] == "x" * LIMITS["tunes"]["title"]
    assert track["performer"] == "y" * LIMITS["recordings"]["players"]


async def test_a_part_with_only_videos_leads_to_the_next(services, post) -> None:
    body = tidal_items(("1", "A Video", None), cursor=CURSOR)
    body["data"][0]["type"] = "videos"
    services.answer_tracks("tidal", _json(body))

    part = (await post(TIDAL_LINK)).json()

    assert (part["tracks"], part["next_position"]) == ([], CURSOR)


@pytest.mark.parametrize(
    ("provider", "body", "status"),
    [
        pytest.param(
            "apple_music", {"data": [{"id": "1", "type": "songs"}]}, 200, id="apple-removed-track"
        ),
        pytest.param(
            "tidal",
            {"data": [{"id": "1", "type": "tracks"}], "included": []},
            200,
            id="tidal-removed-track",
        ),
        pytest.param("apple_music", {"data": []}, 200, id="apple-empty"),
        pytest.param(
            "apple_music",
            {"data": [{**_song(1, "Sally Ann"), "type": "music-videos"}]},
            200,
            id="apple-only-videos",
        ),
        pytest.param(
            "apple_music",
            {"data": [{**_song(1, "Sally Ann"), "type": "tracks"}]},
            502,
            id="apple-unknown-type",
        ),
        pytest.param(
            "apple_music",
            {"data": [{"id": "1", "type": "songs", "attributes": {"title": "Sally Ann"}}]},
            502,
            id="apple-no-title",
        ),
        pytest.param("tidal", {"data": []}, 200, id="tidal-empty"),
        pytest.param(
            "tidal", {"data": [{"id": "1", "type": "videos"}]}, 200, id="tidal-only-videos"
        ),
        pytest.param(
            "tidal",
            {
                "data": [{"id": "1", "type": "songs"}],
                "included": [{"id": "1", "type": "songs", "attributes": {"title": "Sally Ann"}}],
            },
            502,
            id="tidal-unknown-type",
        ),
        pytest.param(
            "tidal",
            {
                "data": [{"id": "1", "type": "tracks"}],
                "included": [{"id": "1", "type": "tracks", "attributes": {"name": "Sally Ann"}}],
            },
            502,
            id="tidal-no-title",
        ),
    ],
)
async def test_a_part_where_nothing_is_known_is_502(
    services, post, caplog, provider, body, status
) -> None:
    services.answer_tracks(provider, _json(body))

    response = await post(LINKS[provider])

    assert response.status_code == status
    logged = [r for r in caplog.records if r.name == "crosstune.imports.playlists"]
    assert len(logged) == (status == 502)
    assert "Sally" not in " ".join(str(vars(r)) for r in logged)


@pytest.mark.parametrize("provider", LINKS)
@pytest.mark.parametrize(
    ("answer", "name"),
    [
        pytest.param(httpx2.Response(404), None, id="missing"),
        pytest.param(httpx2.Response(401), None, id="credentials-refused"),
        pytest.param(httpx2.Response(429), None, id="limited"),
        pytest.param(httpx2.Response(200, text="Kitchen"), None, id="not-json"),
        pytest.param("K" * 300, "K" * LIMITS["lists"]["name"], id="long"),
    ],
)
async def test_the_name_never_costs_the_tracks(services, post, provider, answer, name) -> None:
    if isinstance(answer, str):
        data: object = {"attributes": {"name": answer}}
        answer = _json({"data": [data] if provider == "apple_music" else data})
    services.answers[{"apple_music": APPLE_PATH, "tidal": TIDAL_PATH}[provider], None] = answer

    response = await post(LINKS[provider])

    assert response.status_code == 200
    assert response.json()["name"] == name
    assert len(response.json()["tracks"]) == 2


async def test_no_connection_is_held_while_a_playlist_is_read(services, post, engine) -> None:
    held: list[int] = []
    services.on_request = lambda: held.append(engine.pool.checkedout())

    assert (await post(TIDAL_LINK)).status_code == 200

    assert held == [0, 0, 0]


@pytest.mark.parametrize("provider", LINKS)
async def test_a_limited_service_is_left_alone_until_its_wait_is_over(
    services, clock, client, post, provider
) -> None:
    services.answer_tracks(provider, httpx2.Response(429, headers={"Retry-After": "30"}))
    await post(LINKS[provider])
    sent = len(services.calls)
    clock.now += 10

    # Every caller shares the hold, since the service limits the app.
    refused = await client.post(
        PUBLIC_URL, json={"url": LINKS[provider]}, headers=install_headers()
    )
    assert (refused.status_code, refused.headers["Retry-After"]) == (429, "20")
    assert refused.json()["limit"] == "wait"
    assert len(services.calls) == sent

    clock.now += 20
    await post(LINKS[provider])
    assert len(services.calls) > sent


@pytest.mark.parametrize("backoff", ["search_backoff", "import_playlist_backoff"])
async def test_a_read_that_waits_for_its_budget_honors_a_new_hold(
    app, services, clock, post, backoff
) -> None:
    async def sleep(seconds: float) -> None:
        clock.now += seconds
        getattr(app.state, backoff).hold(Provider.TIDAL, 30)

    bucket = TokenBucket(burst=1, per_second=1.0, clock=clock)
    budget = playlist_budget({Provider.TIDAL: bucket}, sleep=sleep)
    await budget.spend(Provider.TIDAL)
    app.state.import_playlist_budget = budget

    response = await post(TIDAL_LINK)

    assert (response.status_code, response.headers["Retry-After"]) == (429, "30")
    assert response.json()["limit"] == "wait"
    assert services.calls == []
    # The request was not sent, so the next one may go at once.
    await budget.spend(Provider.TIDAL, max_wait=0)


async def test_a_track_with_no_page_keeps_its_title(services, post) -> None:
    services.answer_tracks("apple_music", _json({"data": [_song(1, "Sally Ann", url=None)]}))

    [track] = (await post(APPLE_LINK)).json()["tracks"]

    assert (track["title"], track["url"]) == ("Sally Ann", None)


async def test_reads_a_part_of_300_tracks(services, post) -> None:
    # Apple's own entries hold artwork, previews, and notes beside what is read here.
    songs = [_song(n, f"Tune {n}", editorialNotes="n" * 3000) for n in range(1, 301)]
    services.answer_tracks("apple_music", _json({"data": songs}))

    assert len((await post(APPLE_LINK)).json()["tracks"]) == 300


@pytest.mark.parametrize(
    ("provider", "status"),
    [("apple_music", 404), ("tidal", 404), ("tidal", 403)],
)
async def test_private_playlist_is_404(services, post, caplog, provider, status) -> None:
    services.answer_tracks(provider, httpx2.Response(status))

    response = await post(LINKS[provider])

    assert response.status_code == 404
    warnings = [r for r in caplog.records if r.name == "crosstune.imports.playlists"]
    assert [r.status for r in warnings] == ([403] if status == 403 else [])


@pytest.mark.parametrize(
    ("provider", "position", "status", "sent"),
    [
        pytest.param("apple_music", CURSOR, 404, False, id="apple-given-a-cursor"),
        pytest.param("tidal", "a=b-_", 404, True, id="tidal-given-an-unknown-cursor"),
        pytest.param("apple_music", "../../songs", 422, False, id="path"),
        pytest.param("tidal", "x&include=owners", 422, False, id="another-parameter"),
    ],
)
async def test_position_cannot_change_the_address(
    services, post, provider, position, status, sent
) -> None:
    services.answers[f"{TIDAL_PATH}/relationships/items", "a=b-_"] = httpx2.Response(400)

    response = await post(LINKS[provider], position)

    assert response.status_code == status
    reads = [call for call in services.calls if str(call.url) != TIDAL_TOKEN_URL]
    assert len(reads) == int(sent)
    for call in reads:
        assert call.url.path == f"{TIDAL_PATH}/relationships/items"
        assert dict(call.url.params) == {
            "countryCode": "US",
            "include": "items.artists",
            "page[cursor]": position,
        }


@pytest.mark.parametrize(
    ("provider", "body"),
    [
        pytest.param(
            "apple_music",
            {"data": [_song(1, "Sally Ann")], "next": "/v1/tracks?offset=0"},
            id="apple-same-place",
        ),
        pytest.param(
            "apple_music",
            {"data": [_song(1, "Sally Ann")], "next": "/v1/tracks"},
            id="apple-no-place",
        ),
        pytest.param(
            "apple_music", {"data": [], "next": "/v1/tracks?offset=300"}, id="apple-empty-part"
        ),
        pytest.param(
            "tidal",
            tidal_items(("1", "Sally Ann", None), cursor="a b"),
            id="tidal-not-a-position",
        ),
        pytest.param("tidal", tidal_items(cursor=CURSOR), id="tidal-empty-part"),
    ],
)
async def test_a_next_position_that_cannot_be_used_is_502(services, post, provider, body) -> None:
    services.answer_tracks(provider, _json(body))

    assert (await post(LINKS[provider])).status_code == 502


async def test_a_cursor_that_does_not_move_is_502(services, post) -> None:
    services.answers[f"{TIDAL_PATH}/relationships/items", CURSOR] = _json(
        tidal_items(("1", "Sally Ann", None), cursor=CURSOR)
    )

    assert (await post(TIDAL_LINK, CURSOR)).status_code == 502


PRIVATE = (APPLE_ID, TIDAL_ID, "Kitchen", "Sally", "Invented", CURSOR)


@pytest.mark.parametrize("provider", ["apple_music", "tidal"])
@pytest.mark.parametrize(
    ("answer", "expected"),
    [
        pytest.param(httpx2.Response(401), (502, None, "ERROR"), id="credentials-refused"),
        pytest.param(httpx2.Response(500), (502, None, "WARNING"), id="server-error"),
        pytest.param(httpx2.Response(200, text="Sally"), (502, None, "WARNING"), id="not-json"),
        pytest.param(_json({"data": "Sally"}), (502, None, "WARNING"), id="another-shape"),
        pytest.param(httpx2.ReadTimeout("slow"), (504, None, "WARNING"), id="timeout"),
        # What the bound around the whole request raises.
        pytest.param(TimeoutError(), (504, None, "WARNING"), id="out-of-time"),
        pytest.param(
            httpx2.Response(429, headers={"Retry-After": "30"}),
            (429, "30", "WARNING"),
            id="limited",
        ),
        pytest.param(httpx2.Response(429), (429, "5", "WARNING"), id="limited-with-no-wait"),
        pytest.param(
            httpx2.Response(429, headers={"Retry-After": "soon"}),
            (429, "5", "WARNING"),
            id="limited-with-an-unreadable-wait",
        ),
    ],
)
async def test_a_failed_read(app, services, post, caplog, provider, answer, expected) -> None:
    if isinstance(answer, Exception):
        services.error = answer
    else:
        services.answer_tracks(provider, answer)

    response = await post(LINKS[provider])

    [record] = [r for r in caplog.records if r.name == "crosstune.imports.playlists"]
    retry_after = response.headers.get("Retry-After")
    assert (response.status_code, retry_after, record.levelname) == expected
    assert response.json().get("limit") == ("wait" if retry_after else None)
    # A playlist read never stops search.
    assert not app.state.search_backoff.held(Provider(provider))
    written = " ".join(str(vars(r)) for r in caplog.records if r.name.startswith("crosstune"))
    assert not [text for text in PRIVATE if text in written + response.text]


async def test_apple_refusing_the_credentials_is_not_a_private_playlist(services, post) -> None:
    services.answer_tracks("apple_music", httpx2.Response(403))

    assert (await post(APPLE_LINK)).status_code == 502


async def test_a_refused_tidal_token_is_replaced_on_the_next_read(services, post) -> None:
    services.answer_tracks("tidal", httpx2.Response(401))
    await post(TIDAL_LINK)
    services.answer_tracks("tidal", _json(tidal_items()))

    assert (await post(TIDAL_LINK)).status_code == 200
    assert [str(call.url) for call in services.calls].count(TIDAL_TOKEN_URL) == 2


@pytest.mark.parametrize(
    ("answer", "status"),
    [
        pytest.param(httpx2.Response(403), 502, id="refused"),
        pytest.param(httpx2.Response(200, json={}), 502, id="no-token"),
        pytest.param(
            httpx2.Response(200, json={"access_token": "a", "expires_in": 10**400}),
            502,
            id="huge-lifetime",
        ),
        pytest.param(httpx2.ConnectTimeout("slow"), 504, id="timeout"),
    ],
)
async def test_a_failed_token_request_is_not_a_private_playlist(
    services, post, answer, status
) -> None:
    services.token_answer = answer

    assert (await post(TIDAL_LINK)).status_code == status


@pytest.mark.parametrize("link", LINKS.values(), ids=LINKS)
async def test_a_service_with_no_credentials_is_503(app, services, post, link) -> None:
    app.state.search_tokens = SearchTokens(apple_music=None, tidal=None)

    assert (await post(link)).status_code == 503


async def test_a_search_hold_stops_playlist_reads(app, clock, services, post) -> None:
    app.state.search_backoff.hold(Provider.TIDAL, 30)
    clock.now += 10

    response = await post(TIDAL_LINK)

    assert (response.status_code, response.headers["Retry-After"]) == (429, "20")
    assert response.json()["limit"] == "wait"
    assert services.calls == []


async def test_playlist_reads_leave_the_search_budget_alone(app, client, clock, services) -> None:
    before = clock.now
    # With search idle, the playlist's own rate decides: the tracks, then the name 2 s later.
    response = await client.post(PUBLIC_URL, json={"url": TIDAL_LINK}, headers=install_headers())
    assert response.status_code == 200, response.text
    assert clock.now - before == pytest.approx(2)

    # With no refill, both searches still have all of their own requests.
    for budget, burst in (
        (app.state.search_budget, app.state.settings.tidal_search_burst),
        (app.state.search_budget_public, app.state.settings.public_search_tidal_burst),
    ):
        for _ in range(burst):
            await budget.spend(Provider.TIDAL, max_wait=0)
    # The account's playlist budget is its own too.
    await app.state.import_playlist_budget.spend(Provider.TIDAL, max_wait=0)


async def test_apple_music_playlists_spend_budgets_of_their_own(app, settings) -> None:
    for budget, burst in (
        (app.state.import_playlist_budget, settings.import_playlist_apple_music_burst),
        (
            app.state.import_playlist_budget_public,
            settings.public_import_playlist_apple_music_burst,
        ),
    ):
        for _ in range(burst):
            await budget.spend(Provider.APPLE_MUSIC, max_wait=0)
        with pytest.raises(OverBudgetError):
            await budget.spend(Provider.APPLE_MUSIC, max_wait=0)

    # Both searches still have all of their own requests.
    for budget, burst in (
        (app.state.search_budget, settings.apple_music_search_burst),
        (app.state.search_budget_public, settings.public_search_apple_music_burst),
    ):
        for _ in range(burst):
            await budget.spend(Provider.APPLE_MUSIC, max_wait=0)


async def test_the_apps_budgets_share_one_count_of_tidal_requests(app, settings) -> None:
    for budget, burst in (
        (app.state.search_budget, settings.tidal_search_burst),
        (app.state.search_budget_public, settings.public_search_tidal_burst),
    ):
        for _ in range(burst):
            await budget.spend(Provider.TIDAL, max_wait=0)

    for budget in (app.state.import_playlist_budget, app.state.import_playlist_budget_public):
        with pytest.raises(OverBudgetError):
            await budget.spend(Provider.TIDAL, max_wait=0)


async def test_a_playlist_waits_for_search_and_never_the_reverse(
    app, settings, clock, services, post
) -> None:
    total = TokenBucket(
        burst=settings.tidal_total_burst,
        per_second=settings.tidal_total_requests_per_second,
        clock=clock,
    )
    searches = [
        OutboundBudget.from_settings(settings, tidal_total=total, clock=clock),
        OutboundBudget.from_public_settings(settings, tidal_total=total, clock=clock),
    ]
    searched: list[float] = []

    async def search_all() -> None:
        for budget in searches:
            with contextlib.suppress(OverBudgetError):
                while True:
                    await budget.spend(Provider.TIDAL, max_wait=0)
                    searched.append(clock.now)

    async def sleep(seconds: float) -> None:
        # Search takes every request it may, up to the moment the playlist wakes.
        end = clock.now + seconds
        while clock.now < end:
            clock.now = min(clock.now + 0.05, end)
            await search_all()

    started = clock.now
    await search_all()
    app.state.import_playlist_budget = playlist_budget(
        {Provider.TIDAL: TokenBucket(burst=1, per_second=1.0, clock=clock)},
        tidal_total=total,
        sleep=sleep,
    )

    response = await post(TIDAL_LINK)

    assert response.status_code == 429, response.text
    assert response.json()["limit"] == "wait"
    assert int(response.headers["Retry-After"]) > 0
    assert services.calls == []
    # Search sent its bursts and its whole rate, as with no playlist at all.
    burst = settings.tidal_search_burst + settings.public_search_tidal_burst
    rate = settings.tidal_search_requests_per_second + (
        settings.public_search_tidal_requests_per_second
    )
    assert len(searched) >= burst + int(rate * (clock.now - started)) - 2


async def test_an_empty_budget_says_when_the_next_request_is_due(
    app, make_budget, services, post
) -> None:
    app.state.import_playlist_budget = make_budget(burst=1, per_second=0.1)
    # The tracks take the only request, and the part goes out without its name.
    first = await post(TIDAL_LINK)
    assert (first.status_code, first.json()["name"]) == (200, None)

    response = await post(TIDAL_LINK)

    assert (response.status_code, response.headers["Retry-After"]) == (429, "10")
    assert response.json()["limit"] == "wait"


async def _use_the_callers_limit(app: FastAPI, post) -> None:
    app.state.import_playlist_limiter = RateLimiter(limit=1, window_seconds=60.0)
    await post(TIDAL_LINK)


async def _use_the_budget(app: FastAPI, _post) -> None:
    empty = TokenBucket(burst=0, per_second=0.0)
    app.state.import_playlist_budget = playlist_budget({Provider.TIDAL: empty})


async def _get_a_hold(_app: FastAPI, post) -> None:
    await post(TIDAL_LINK)


@pytest.mark.parametrize(
    ("use_up", "reason"),
    [
        pytest.param(None, LimitReason.IMPORT_PLAYLIST_HOLD, id="service-asks-for-a-wait"),
        pytest.param(_get_a_hold, LimitReason.IMPORT_PLAYLIST_HOLD, id="held-since-before"),
        pytest.param(_use_the_budget, LimitReason.IMPORT_PLAYLIST_BUDGET, id="budget"),
        pytest.param(_use_the_callers_limit, LimitReason.IMPORT_PLAYLIST, id="caller"),
    ],
)
async def test_a_refusal_logs_what_refused_it(app, services, post, caplog, use_up, reason) -> None:
    services.answer_tracks("tidal", httpx2.Response(429))
    if use_up is not None:
        await use_up(app, post)
    caplog.clear()

    response = await post(TIDAL_LINK)

    assert response.json()["limit"] == "wait"
    [refusal] = [r for r in caplog.records if hasattr(r, "retry_after_seconds")]
    assert refusal.reason == reason


async def test_all_installs_share_a_limit_and_a_refusal_spends_neither(
    app, client, services
) -> None:
    def limiter(limit: int) -> RateLimiter:
        return RateLimiter(limit=limit, window_seconds=60.0)

    app.state.import_playlist_install_limiter = limiter(1)
    app.state.import_playlist_public_limiter = limiter(2)
    first, second, third = (install_headers() for _ in range(3))

    async def post_as(install: dict[str, str]) -> httpx2.Response:
        return await client.post(PUBLIC_URL, json={"url": APPLE_LINK}, headers=install)

    # The first install's own refusal leaves the shared limit with room for the second.
    statuses = [(await post_as(install)).status_code for install in (first, first, second)]
    assert statuses == [200, 429, 200]
    refused = await post_as(third)
    assert (refused.status_code, refused.json()["limit"]) == (429, "wait")

    # The shared refusal left the third install its own limit.
    app.state.import_playlist_public_limiter = limiter(1)
    assert (await post_as(third)).status_code == 200


async def test_only_a_playlist_link_counts_against_the_account(
    app, client, auth_headers, services, post
) -> None:
    per_minute = app.state.settings.import_playlist_reads_per_minute
    assert (await post("https://open.spotify.com/playlist/37i9dQZF1DX")).status_code == 404
    statuses = [(await post(APPLE_LINK)).status_code for _ in range(per_minute + 1)]

    assert statuses == [200] * per_minute + [429]
    other = await client.post(URL, json={"url": APPLE_LINK}, headers=auth_headers("user_b"))
    assert other.status_code == 200


async def test_the_public_route_needs_an_apple_client_and_counts_each_install(
    app, client, services, caplog
) -> None:
    install = install_headers()
    body = {"url": APPLE_LINK}
    web = {**install, **client_headers("web", "1.0.0")}
    assert (await client.post(PUBLIC_URL, json=body, headers=web)).status_code == 404

    per_minute = app.state.settings.import_playlist_reads_per_minute_per_install
    statuses = [
        (await client.post(PUBLIC_URL, json=body, headers=install)).status_code
        for _ in range(per_minute + 1)
    ]
    assert statuses == [200] * per_minute + [429]
    assert (await client.post(PUBLIC_URL, json=body, headers=install_headers())).status_code == 200

    caplog.clear()
    await client.post(PUBLIC_URL, json=body, headers=install)
    [line] = [r for r in caplog.records if r.name == REQUEST_LOGGER]
    assert getattr(line, INSTALL_ID_STATE_KEY) == install["X-Install-ID"]
