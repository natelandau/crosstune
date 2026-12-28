"""Resolvers fetch a title and artwork, and never raise."""

from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING

import httpx2
import pytest

from crosstune.links import resolve as resolve_module
from crosstune.links.fetch import MAX_JSON_BYTES, MAX_PAGE_BYTES
from crosstune.links.resolve import resolve_link
from crosstune.vocabulary import LIMITS
from tests.helpers import OEMBED, T0, change, og_html, push, uid
from tests.shared_cases import FIXTURES_ROOT

if TYPE_CHECKING:
    from collections.abc import AsyncIterator

    from crosstune.links.opengraph import PageMeta

pytestmark = pytest.mark.anyio

SLIPPERY_HILL_PAGE = "https://www.slippery-hill.com/content/bear-creek-sally-goodin"
BEAR_CREEK_HTML = (
    FIXTURES_ROOT / "link-metadata" / "pages" / "bear-creek-sally-goodin.html"
).read_text(encoding="utf-8")

ITUNES = {
    "results": [
        {
            "trackName": "Angeline the Baker",
            "artistName": "Bruce Molsky",
            "artworkUrl100": "https://a.mzstatic.com/x.jpg",
        }
    ]
}
OG_HTML = """<html><head><title>fallback</title>
<meta property="og:title" content="Sally Ann | Fiddler" />
<meta content="https://f4.bcbits.com/img/a.jpg" property="og:image">
</head><body></body></html>"""


async def test_open_graph_reads_no_more_than_the_byte_cap(mock_http, monkeypatch) -> None:
    parsed: list[int] = []
    real_parse = resolve_module.parse_open_graph

    def spy(html: str) -> PageMeta:
        parsed.append(len(html))
        return real_parse(html)

    monkeypatch.setattr(resolve_module, "parse_open_graph", spy)
    huge = OG_HTML + "<p>" + "x" * (4 * MAX_PAGE_BYTES) + "</p>"
    mock_http.add("https://fiddler.bandcamp.com/track/huge", httpx2.Response(200, text=huge))
    async with mock_http.client() as client:
        link = await resolve_link("https://fiddler.bandcamp.com/track/huge", client, timeout=5.0)
    assert link.title == "Sally Ann | Fiddler"
    assert parsed == [MAX_PAGE_BYTES]


@pytest.mark.parametrize(
    ("endpoint", "body", "url"),
    [
        (
            "https://www.youtube.com/oembed",
            OEMBED,
            "https://youtu.be/dQw4w9WgXcQ",
        ),
        (
            "https://itunes.apple.com/lookup",
            ITUNES,
            "https://music.apple.com/us/album/x/1440935467?i=1440935474",
        ),
        (
            "https://archive.org/metadata/sleepy-marlin-soldiers-joy/metadata",
            {"result": {"title": "Soldier's Joy"}},
            "https://archive.org/details/sleepy-marlin-soldiers-joy",
        ),
    ],
    ids=["oembed", "itunes", "internet archive"],
)
async def test_json_resolver_refuses_a_body_over_the_byte_cap(
    mock_http, endpoint: str, body: dict, url: str
) -> None:
    mock_http.add(endpoint, httpx2.Response(200, json={**body, "padding": "x" * MAX_JSON_BYTES}))
    async with mock_http.client() as client:
        link = await resolve_link(url, client, timeout=5.0)
    assert link.title is None
    assert link.artwork_url is None


@pytest.mark.parametrize(
    "title", [rb"Sally \ud800", rb"Sally \u0000"], ids=["lone surrogate", "null character"]
)
async def test_text_that_cannot_be_sent_or_stored_is_dropped(mock_http, title: bytes) -> None:
    mock_http.add(
        "https://www.youtube.com/oembed",
        httpx2.Response(
            200, content=b'{"title": "%s", "thumbnail_url": "https://i.ytimg.com/x.jpg"}' % title
        ),
    )
    async with mock_http.client() as client:
        link = await resolve_link("https://youtu.be/dQw4w9WgXcQ", client, timeout=5.0)
    assert link.title is None
    assert link.artwork_url == "https://i.ytimg.com/x.jpg"


async def test_a_null_character_in_a_page_is_removed(mock_http) -> None:
    url = "https://fiddler.bandcamp.com/track/nul"
    mock_http.add(url, httpx2.Response(200, text=og_html("Sally\x00 Ann")))
    async with mock_http.client() as client:
        link = await resolve_link(url, client, timeout=5.0)
    assert link.title == "Sally Ann"


async def test_failure_returns_untitled_link(mock_http) -> None:
    def boom(request: httpx2.Request) -> httpx2.Response:
        msg = "slow"
        raise httpx2.ConnectTimeout(msg, request=request)

    async with httpx2.AsyncClient(transport=httpx2.MockTransport(boom)) as client:
        link = await resolve_link("https://youtu.be/dQw4w9WgXcQ", client, timeout=5.0)
    assert link.provider == "youtube"
    assert link.title is None
    assert link.artwork_url is None


async def test_a_failed_resolution_logs_the_host_only(caplog) -> None:
    def boom(request: httpx2.Request) -> httpx2.Response:
        msg = "slow"
        raise httpx2.ConnectTimeout(msg, request=request)

    async with httpx2.AsyncClient(transport=httpx2.MockTransport(boom)) as client:
        with caplog.at_level("WARNING", logger=resolve_module.__name__):
            await resolve_link("https://www.youtube.com/watch?v=abc", client, timeout=5.0)
    record = next(r for r in caplog.records if r.name == "crosstune.links.resolve")
    assert record.host == "www.youtube.com"
    assert not hasattr(record, "url")
    assert "abc" not in caplog.text


async def test_non_200_returns_untitled_link(mock_http) -> None:
    mock_http.add("https://www.youtube.com/oembed", httpx2.Response(404))
    async with mock_http.client() as client:
        link = await resolve_link("https://youtu.be/dQw4w9WgXcQ", client, timeout=5.0)
    assert link.title is None


async def test_resolve_endpoint(client, auth_headers, mock_http) -> None:
    mock_http.add("https://www.youtube.com/oembed", httpx2.Response(200, json=OEMBED))
    response = await client.post(
        "/v1/links/resolve",
        json={"url": "https://youtu.be/dQw4w9WgXcQ"},
        headers=auth_headers("user_a"),
    )
    assert response.status_code == 200
    assert response.json()["title"] == OEMBED["title"]


async def test_resolve_endpoint_cuts_the_track_title_and_performer_as_the_title(
    client, auth_headers, mock_http
) -> None:
    limit = LIMITS["recording_links"]["title"]
    item = {"trackName": "t" * (limit + 1), "artistName": "p" * (limit + 1)}
    mock_http.add("https://itunes.apple.com/lookup", httpx2.Response(200, json={"results": [item]}))
    response = await client.post(
        "/v1/links/resolve",
        json={"url": "https://music.apple.com/us/album/x/1440935467?i=1440935474"},
        headers=auth_headers("user_a"),
    )
    body = response.json()
    assert (body["title"], body["track_title"], body["performer"]) == (
        "t" * limit,
        "t" * limit,
        "p" * limit,
    )


async def test_resolve_endpoint_requires_auth(client) -> None:
    response = await client.post("/v1/links/resolve", json={"url": "https://youtu.be/dQw4w9WgXcQ"})
    assert response.status_code == 401


async def test_push_enriches_untitled_link(client, auth_headers, mock_http) -> None:
    mock_http.add("https://www.youtube.com/oembed", httpx2.Response(200, json=OEMBED))
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        change(
            "recording_links",
            uid(),
            T0,
            tune_id=tune,
            url="https://youtu.be/dQw4w9WgXcQ",
            provider="youtube",
        ),
    )
    assert results[1]["status"] == "applied"
    assert results[1]["row"]["title"] == OEMBED["title"]


async def test_push_keeps_client_title(client, auth_headers, mock_http) -> None:
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        change(
            "recording_links",
            uid(),
            T0,
            tune_id=tune,
            url="https://youtu.be/dQw4w9WgXcQ",
            provider="youtube",
            title="Mine",
        ),
    )
    assert results[1]["row"]["title"] == "Mine"
    assert not any("oembed" in str(c.url) for c in mock_http.calls)


async def test_push_enriches_every_untitled_link_in_a_batch(client, auth_headers, mock_http):
    titles = {
        "https://one.bandcamp.com/track/a": "One",
        "https://two.bandcamp.com/track/b": "Two",
        "https://three.bandcamp.com/track/c": "Three",
    }
    for url, title in titles.items():
        mock_http.add(url, httpx2.Response(200, text=og_html(title)))
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        *[
            change("recording_links", uid(), T0, tune_id=tune, url=url, provider="bandcamp")
            for url in titles
        ],
    )
    assert [r["status"] for r in results] == ["applied"] * 4
    assert {r["row"]["url"]: r["row"]["title"] for r in results[1:]} == titles


async def test_push_stores_an_unresolvable_link_untitled(client, auth_headers, mock_http):
    good = "https://good.bandcamp.com/track/a"
    bad = "https://bad.bandcamp.com/track/b"
    mock_http.add(good, httpx2.Response(200, text=og_html("Good")))
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        change("recording_links", uid(), T0, tune_id=tune, url=good, provider="bandcamp"),
        change("recording_links", uid(), T0, tune_id=tune, url=bad, provider="bandcamp"),
    )
    assert [r["status"] for r in results] == ["applied"] * 3
    assert {r["row"]["url"]: r["row"]["title"] for r in results[1:]} == {good: "Good", bad: None}


async def test_push_stores_the_canonical_url_of_an_enriched_link(client, auth_headers, mock_http):
    mock_http.add("https://www.youtube.com/oembed", httpx2.Response(200, json=OEMBED))
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        change(
            "recording_links",
            uid(),
            T0,
            tune_id=tune,
            url="https://youtu.be/dQw4w9WgXcQ?t=42",
            provider="youtube",
        ),
    )
    row = results[1]["row"]
    assert row["url"] == "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
    assert row["provider_ref"] == "dQw4w9WgXcQ"
    assert row["title"] == OEMBED["title"]


@pytest.mark.parametrize(
    ("ref", "stored"),
    [("../x.mp3", None), ("a:b.mp3", None), ("recordings/a.mp3", "recordings/a.mp3")],
)
async def test_push_keeps_only_a_valid_slippery_hill_ref(
    client, auth_headers, mock_http, ref: str, stored: str | None
) -> None:
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        change(
            "recording_links",
            uid(),
            T0,
            tune_id=tune,
            url="https://www.slippery-hill.com/content/june-apple-2",
            provider="slippery_hill",
            provider_ref=ref,
            title="Mine",
        ),
    )
    assert results[1]["row"]["provider_ref"] == stored


BANDCAMP_HTML = """<html><head>
<meta property="og:title" content="Live On Red Barn Radio II, by Tyler Childers">
<meta name="bc-page-properties" content="{&quot;item_type&quot;:&quot;a&quot;,&quot;item_id&quot;:84352595}">
</head></html>"""
ARCHIVE_ID = "78_soldiers-joy_sleepy-marlin_gbia0506187b"


async def test_bandcamp_page_failure_yields_no_title_or_ref(mock_http) -> None:
    mock_http.add("https://tylerchilders.bandcamp.com/album/live", httpx2.Response(500))
    async with mock_http.client() as client:
        link = await resolve_link(
            "https://tylerchilders.bandcamp.com/album/live", client, timeout=5.0
        )
    assert link.provider == "bandcamp"
    assert link.title is None
    assert link.provider_ref is None


async def test_push_detects_the_provider_of_a_titled_link_sent_as_other(
    client, auth_headers, mock_http
):
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        change(
            "recording_links",
            uid(),
            T0,
            tune_id=tune,
            url="https://tidal.com/browse/track/45670321/u",
            provider="other",
            title="Ground Hog",
        ),
    )
    row = results[1]["row"]
    assert row["provider"] == "tidal"
    assert row["provider_ref"] == "track:45670321"
    assert row["url"] == "https://tidal.com/track/45670321"
    assert row["title"] == "Ground Hog"
    assert not any("tidal" in str(call.url) for call in mock_http.calls)


async def test_push_stores_the_bandcamp_embed_id(client, auth_headers, mock_http):
    url = "https://tylerchilders.bandcamp.com/album/live"
    mock_http.add(url, httpx2.Response(200, text=BANDCAMP_HTML))
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        change("recording_links", uid(), T0, tune_id=tune, url=url, provider="bandcamp"),
    )
    assert results[1]["row"]["provider_ref"] == "album:84352595"


async def test_open_graph_follows_a_public_redirect(mock_http) -> None:
    mock_http.add(
        "https://short.example/x",
        httpx2.Response(302, headers={"Location": "https://long.example/track"}),
    )
    mock_http.add("https://long.example/track", httpx2.Response(200, text=og_html("Cluck Old Hen")))
    async with mock_http.client() as client:
        link = await resolve_link("https://short.example/x", client, timeout=5.0)
    assert link.title == "Cluck Old Hen"


async def test_a_link_on_a_private_address_resolves_untitled(guarded_http) -> None:
    async with guarded_http.client({"internal.example": ["10.0.0.5"]}) as client:
        link = await resolve_link("https://internal.example/tune", client, timeout=5.0)
    assert link.provider == "other"
    assert link.url == "https://internal.example/tune"
    assert link.title is None
    assert guarded_http.calls == []


async def test_a_link_that_redirects_to_a_private_address_resolves_untitled(guarded_http) -> None:
    guarded_http.add(
        "https://public.example/",
        httpx2.Response(302, headers={"Location": "http://169.254.169.254/latest/meta-data/"}),
    )
    async with guarded_http.client({"public.example": ["93.184.216.34"]}) as client:
        link = await resolve_link("https://public.example/", client, timeout=5.0)
    assert link.title is None
    assert [str(call.url) for call in guarded_http.calls] == ["https://93.184.216.34/"]


async def test_a_cookie_one_resolve_receives_is_not_sent_on_the_next(guarded_http) -> None:
    guarded_http.add(
        "https://public.example/",
        httpx2.Response(200, headers={"Set-Cookie": "visitor=one"}, text=og_html("Title")),
    )
    async with guarded_http.client({"public.example": ["93.184.216.34"]}) as client:
        await resolve_link("https://public.example/a", client, timeout=5.0)
        await resolve_link("https://public.example/b", client, timeout=5.0)
    assert [call.headers.get("Cookie") for call in guarded_http.calls] == [None, None]


async def test_a_cookie_set_on_a_redirect_is_sent_on_the_next_hop_only(guarded_http) -> None:
    guarded_http.add("https://public.example/check", httpx2.Response(200, text=og_html("Title")))
    guarded_http.add(
        "https://public.example/",
        httpx2.Response(302, headers={"Set-Cookie": "visitor=one", "Location": "/check"}),
    )
    async with guarded_http.client({"public.example": ["93.184.216.34"]}) as client:
        first = await resolve_link("https://public.example/a", client, timeout=5.0)
        await resolve_link("https://public.example/b", client, timeout=5.0)
    assert first.title == "Title"
    assert [call.headers.get("Cookie") for call in guarded_http.calls] == [
        None,
        "visitor=one",
        None,
        "visitor=one",
    ]


def _pool_watching_client(engine, mock_http, seen: list[int]) -> httpx2.AsyncClient:
    """An outbound client that notes how many pooled connections are out at each provider call."""

    def handler(request: httpx2.Request) -> httpx2.Response:
        if "oembed" in str(request.url):
            seen.append(engine.pool.checkedout())
        return mock_http.handler(request)

    return httpx2.AsyncClient(transport=httpx2.MockTransport(handler))


async def test_resolve_endpoint_holds_no_connection_while_it_fetches(
    app, client, auth_headers, mock_http, engine
) -> None:
    mock_http.add("https://www.youtube.com/oembed", httpx2.Response(200, json=OEMBED))
    seen: list[int] = []
    app.state.http_client = _pool_watching_client(engine, mock_http, seen)
    response = await client.post(
        "/v1/links/resolve",
        json={"url": "https://youtu.be/dQw4w9WgXcQ"},
        headers=auth_headers("user_a"),
    )
    assert response.status_code == 200
    assert seen == [0]


async def test_push_holds_no_connection_while_it_resolves_links(
    app, client, auth_headers, mock_http, engine
) -> None:
    mock_http.add("https://www.youtube.com/oembed", httpx2.Response(200, json=OEMBED))
    seen: list[int] = []
    app.state.http_client = _pool_watching_client(engine, mock_http, seen)
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        change(
            "recording_links",
            uid(),
            T0,
            tune_id=tune,
            url="https://youtu.be/dQw4w9WgXcQ",
            provider="youtube",
        ),
    )
    assert [r["status"] for r in results] == ["applied", "applied"]
    assert seen == [0]


async def test_slippery_hill_page_failure_yields_no_title_or_ref(mock_http) -> None:
    mock_http.add(SLIPPERY_HILL_PAGE, httpx2.Response(403))
    async with mock_http.client() as client:
        link = await resolve_link(SLIPPERY_HILL_PAGE, client, timeout=5.0)
    assert link.title is None
    assert link.provider_ref is None


async def test_push_stores_the_slippery_hill_ref(client, auth_headers, mock_http) -> None:
    mock_http.add(SLIPPERY_HILL_PAGE, httpx2.Response(200, text=BEAR_CREEK_HTML))
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        change(
            "recording_links",
            uid(),
            T0,
            tune_id=tune,
            url=SLIPPERY_HILL_PAGE,
            provider="slippery_hill",
        ),
    )
    row = results[1]["row"]
    assert row["provider_ref"] == "recordings/bearcreeksallygoodin_bobholt.mp3"
    assert row["title"] == "Bear Creek Sally Goodin - Bob Holt"


async def test_push_enriches_a_link_whose_page_title_is_overlong(
    client, auth_headers, mock_http
) -> None:
    mock_http.add(
        "https://fiddler.bandcamp.com/track/sally-ann",
        httpx2.Response(200, text=og_html("x" * 400)),
    )
    tune = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune, T0, title="X"),
        change(
            "recording_links",
            uid(),
            T0,
            tune_id=tune,
            url="https://fiddler.bandcamp.com/track/sally-ann",
            provider="bandcamp",
        ),
    )
    assert results[1]["status"] == "applied"
    assert results[1]["row"]["title"] == "x" * LIMITS["recording_links"]["title"]


async def test_a_page_that_never_finishes_resolves_untitled_within_its_deadline(mock_http) -> None:
    async def drip() -> AsyncIterator[bytes]:
        yield b"<html><head>"
        while True:
            await asyncio.sleep(0.01)
            yield b" "

    mock_http.add("https://fiddler.bandcamp.com/track/slow", httpx2.Response(200, content=drip()))
    async with mock_http.client() as client:
        link = await asyncio.wait_for(
            resolve_link("https://fiddler.bandcamp.com/track/slow", client, timeout=0.05),
            timeout=5,
        )
    assert link.title is None
    assert link.url == "https://fiddler.bandcamp.com/track/slow"
