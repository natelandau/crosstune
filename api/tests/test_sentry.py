"""What the API sends to Sentry, and when."""

import asyncio
import json
import logging
import re
import sys
import uuid
from collections import deque
from datetime import UTC, datetime, timedelta

import httpx2
import pytest
import sentry_sdk
from fastapi import FastAPI
from pydantic import BaseModel, ValidationError
from sentry_sdk.envelope import Envelope
from sentry_sdk.integrations.anthropic import AnthropicIntegration
from sentry_sdk.integrations.logging import LoggingIntegration
from sentry_sdk.transport import Transport
from sqlalchemy.exc import OperationalError
from sqlalchemy.ext.asyncio import AsyncSession

from crosstune.billing import withdrawal
from crosstune.billing.emails import withdrawal_email
from crosstune.config import Settings
from crosstune.db.base import new_uuid7
from crosstune.db.engine import make_engine, make_sessionmaker
from crosstune.error_reports import (
    TRACE_ID_HEADER,
    account_scope,
    before_send,
    before_send_span,
    redacted_repr,
)
from crosstune.errors import install_error_handlers
from crosstune.imports.allowance import InstallCaller, ReadLimits, reserve
from crosstune.imports.found_values import check_found
from crosstune.imports.playlists import PlaylistRef, read_playlist
from crosstune.imports.prompt import TextTune
from crosstune.imports.reader import ClaudeTuneReader, ReadFailedError
from crosstune.imports.text_links import add_links
from crosstune.imports.text_parts import split_text
from crosstune.jobs.attempt import MAX_ATTEMPTS
from crosstune.jobs.media import MediaError, Probe, run_media_tool
from crosstune.jobs.runner import JobRunner
from crosstune.links.resolve import ResolvedLink
from crosstune.links.router import SearchResult
from crosstune.links.search.backoff import Backoff
from crosstune.links.search.budget import UNLIMITED
from crosstune.links.search.registry import SearchTokens
from crosstune.links.search.tokens import AppleMusicToken
from crosstune.main import (
    API_TRACES_SAMPLE_RATE,
    SYNC_TRACES_SAMPLE_RATE,
    create_app,
    traces_sampler,
)
from crosstune.models import Job
from crosstune.places.budget import DailyLimits, charge
from crosstune.places.maps import PlaceHit
from crosstune.ratelimit import RateLimiter
from crosstune.sync.rules import RecordingRules
from crosstune.trace_header import TraceIDHeader
from crosstune.vocabulary import ImportReadKind, JobKind, MapsUsageKind, Provider
from tests.fakes import FakeMailer
from tests.helpers import (
    OEMBED,
    T1,
    change,
    ec_pem,
    fetch_user_id,
    og_html,
    push,
    recording,
    tidal_items,
    uid,
)

DSN = "https://key@o1.ingest.sentry.io/1"
# Kept out of the test body, whose source lines a report carries as context.
_UNKNOWN_PROVIDER_HIT = {
    "url": "https://youtu.be/dQw4w9WgXcQ",
    "provider": "Sally Ann from Kyle Creed",
    "provider_ref": None,
    "title": "Sally Ann",
    "subtitle": None,
    "artwork_url": None,
}


def test_sentry_is_tagged_with_the_environment(mocker) -> None:
    init = mocker.patch("crosstune.main.sentry_sdk.init")
    create_app(Settings(sentry_dsn=DSN, environment="production"))
    init.assert_called_once()
    assert init.call_args.kwargs["environment"] == "production"
    assert init.call_args.kwargs["dsn"] == DSN


def _frame_report(local_variables: dict) -> dict:
    frame = {"in_app": True, "vars": local_variables}
    return {"exception": {"values": [{"stacktrace": {"frames": [frame]}}]}}


@pytest.mark.parametrize(
    ("event", "kept_out"),
    [
        (
            {
                "exception": {
                    "values": [{"value": "404 for url 'https://x.example/salt-creek?a=1'"}]
                }
            },
            ["salt-creek", "a=1"],
        ),
        (
            {
                "logentry": {"message": "%s failed", "params": ["https://x.example/salt-creek"]},
                "extra": {"cause": "404 for url 'https://x.example/salt-creek'"},
            },
            ["salt-creek"],
        ),
        (
            {
                "breadcrumbs": {
                    "values": [
                        {
                            "message": "GET https://x.example/salt-creek",
                            "data": {"cause": "404 for url 'https://x.example/salt-creek'"},
                        }
                    ]
                }
            },
            ["salt-creek"],
        ),
        (
            _frame_report(
                {
                    "cause": "invalid input for query argument $1: 'salt creek' (expected int)",
                    "link": "https://me:pw@x.example/o'brien-reel",
                    "login": "https://me:first@second@x.example/",
                }
            ),
            ["salt creek", "brien", "pw", "first", "second"],
        ),
        (
            _frame_report({"email": "a@example.com", "user": {"email": "b@example.com"}}),
            ["example.com"],
        ),
        (
            _frame_report(
                {
                    "exc": "RequestValidationError([{'type': 'a', 'input': 'salt creek'}])",
                    "errors": [{"type": "a", "input": "salt creek"}],
                }
            ),
            ["salt creek"],
        ),
        (
            _frame_report({"clerk_user_id": "user_2abc", "claims": {"sub": "user_2abc"}}),
            ["user_2abc"],
        ),
        (_frame_report({"tries": [{"Proxy-Authorization": "c1-secret"}]}), ["c1-secret"]),
        ({"request": {"data": {"apple_authorization_code": "c1-secret"}}}, ["c1-secret"]),
        ({"request": {"headers": {"X-Upload-Token": "c1-secret"}}}, ["c1-secret"]),
        (_frame_report({"reply": {"refresh_token": "c1-secret"}}), ["c1-secret"]),
        ({"extra": {"reply": {"password": "c1-secret"}}}, ["c1-secret"]),  # betterleaks:allow
        (
            {
                "threads": {
                    "values": [
                        {
                            "stacktrace": {
                                "frames": [
                                    {"in_app": True, "vars": {"q": "galax"}},
                                    {"in_app": False, "vars": {"unlisted": "silver spear"}},
                                ]
                            }
                        }
                    ]
                }
            },
            ["galax", "silver"],
        ),
        (
            _frame_report(
                {
                    "q": "galax",
                    "query": "silver spear",
                    "lat": "36.66",
                    "lon": "-80.92",
                    "params": {"loc": "36.66,-80.92"},
                    "track_title": "silver spear",
                }
            ),
            ["galax", "silver", "36.66", "80.92"],
        ),
        (
            {
                "breadcrumbs": {
                    "values": [
                        {
                            "category": "httplib",
                            "data": {
                                "url.full": "https://tunes.example.com/salt-creek?q=galax",
                                "url.query": "q=galax",
                                "http.query": "q=galax",
                                "http.fragment": "36.66",
                                "url.fragment": "36.66",
                            },
                        }
                    ]
                }
            },
            ["salt-creek", "galax", "36.66"],
        ),
    ],
    ids=[
        "URL in an error message",
        "URL in a log message and its extras",
        "URL in a breadcrumb",
        "quoted value and URL in a local",
        "email at any depth",
        "rejected input",
        "Clerk ID",
        "credential in a list",
        "request body",
        "request header",
        "credential inside a longer name",
        "log extra",
        "thread frames",
        "search text and coordinates",
        "outbound URL breadcrumb",
    ],
)
def test_sentry_scrubs_private_values_from_a_report(event: dict, kept_out: list[str]) -> None:
    sent = str(before_send(event, {}))
    for text in kept_out:
        assert text not in sent


def test_sentry_defaults_to_the_development_environment(mocker) -> None:
    init = mocker.patch("crosstune.main.sentry_sdk.init")
    create_app(Settings(sentry_dsn=DSN))
    assert init.call_args.kwargs["environment"] == "development"


def test_sentry_stays_off_without_a_dsn(mocker) -> None:
    init = mocker.patch("crosstune.main.sentry_sdk.init")
    create_app(Settings())
    init.assert_not_called()


def test_sentry_never_sends_request_bodies(mocker) -> None:
    init = mocker.patch("crosstune.main.sentry_sdk.init")
    create_app(Settings(sentry_dsn=DSN))
    assert init.call_args.kwargs["max_request_body_size"] == "never"


def test_sentry_drops_query_strings_from_requests() -> None:
    event = {
        "request": {
            "url": "https://api.example.com/v1/places/search?q=galax",
            "query_string": "q=galax",
        }
    }
    sent = before_send(event, {})
    assert "galax" not in str(sent)
    assert sent["request"]["url"] == "https://api.example.com/v1/places/search"


class _Captured(Transport):
    def __init__(self) -> None:
        super().__init__()
        self.envelopes: list[Envelope] = []

    def capture_envelope(self, envelope: Envelope) -> None:
        self.envelopes.append(envelope)


class _Notes(BaseModel):
    notes: str
    players: str


@pytest.fixture
def live_sentry(mocker):
    """Initialize the real SDK with the app's options and an in-memory transport."""
    init = mocker.patch("crosstune.main.sentry_sdk.init")
    create_app(Settings(sentry_dsn=DSN))
    options = init.call_args.kwargs
    mocker.stop(init)
    transport = _Captured()
    sentry_sdk.init(**options, transport=transport)
    yield transport
    sentry_sdk.get_client().close()
    sentry_sdk.init()


def test_sentry_reports_keep_coordinates_and_content_out_of_frame_locals(live_sentry) -> None:
    def fail() -> None:
        info = Probe(
            codec="aac",
            format_names=frozenset({"mov"}),
            bit_rate=None,
            duration_ms=1000,
            channels=1,
            location=(36.6612, -80.9239),
        )
        hit = PlaceHit(name="Galax, VA", lat=36.6612, lon=-80.9239, title="Galax, VA", kind="town")
        body = _Notes(notes="learned from Tommy", players="Kyle Creed")
        report = {
            "format": {"tags": {"com.apple.quicktime.location.ISO6709": "+36.6612-080.9239/"}}
        }
        location = "+36.6612-080.9239/"
        raise RuntimeError(str(len([info, hit, body, report, location])))

    try:
        fail()
    except RuntimeError:
        sentry_sdk.capture_exception()
    sentry_sdk.flush()

    # Source context quotes this test's own literals, so only the locals are checked.
    sent = json.dumps([frame.get("vars") for frame in _frames(live_sentry)])
    assert "<Probe redacted>" in sent
    for text in ("36.66", "80.92", "Galax", "Tommy", "Kyle"):
        assert text not in sent


@pytest.mark.anyio
async def test_a_media_tool_over_its_output_cap_keeps_the_report_out_of_sentry(
    live_sentry,
) -> None:
    # Hex keeps the coordinates out of the command line, so only the output holds them.
    tag = b"+36.6612-080.9239/".hex()
    script = f"print(bytes.fromhex('{tag}').decode() * 1000)"
    try:
        await run_media_tool(sys.executable, "-c", script, max_bytes=100)
    except MediaError:
        sentry_sdk.capture_exception()
    sentry_sdk.flush()

    assert "36.66" not in json.dumps([frame.get("vars") for frame in _frames(live_sentry)])


# Recording content a push carries; none of it may reach an error report.
_CONTENT = {
    "notes": "Learned in Joe's kitchen",
    "players": "Kevin and Ed",
    "place_name": "Galax, VA",
    "place_lat": 36.6612,
    "place_lon": -80.9239,
    "place_accuracy_m": 17,
}
_CONTENT_TEXT = ("Joe's kitchen", "Kevin and Ed", "Galax", "36.66", "80.92")


def _pasted_link(url: str, provider: str) -> list[dict]:
    tune = uid()
    return [
        change("tunes", tune, T1, title="X"),
        change("recording_links", uid(), T1, tune_id=tune, url=url, provider=provider),
    ]


async def _push_failing(client, auth_headers, *changes: dict) -> None:
    with pytest.raises(RuntimeError):
        await client.post(
            "/v1/sync/push",
            json={"changes": list(changes) or [recording(uid(), **_CONTENT)]},
            headers=auth_headers("user_a"),
        )
    sentry_sdk.flush()


async def _search_failing(app, client, mocker, *, headers: dict, q: str = "galax") -> None:
    app.state.maps = mocker.Mock(search=mocker.AsyncMock(side_effect=RuntimeError("boom")))
    with pytest.raises(RuntimeError):
        await client.get(f"/v1/places/search?q={q}", headers=headers)
    sentry_sdk.flush()


def _events(transport: _Captured) -> list[dict]:
    events = [e.get_event() for e in transport.envelopes]
    sent = [event for event in events if event is not None]
    assert sent
    return sent


_TIME_KEYS = {"timestamp", "start_timestamp"}


def _untimed(value: object) -> object:
    # A timestamp's digits can match a coordinate's by chance.
    if isinstance(value, dict):
        return {k: _untimed(v) for k, v in value.items() if k not in _TIME_KEYS}
    if isinstance(value, list):
        return [_untimed(v) for v in value]
    return value


def _sent_event(transport: _Captured) -> str:
    return json.dumps(_untimed(_events(transport)))


def _assert_kept_out(transport: _Captured, *texts: str) -> None:
    sent = _sent_event(transport)
    for text in texts:
        assert text not in sent


def _frames(transport: _Captured) -> list[dict]:
    return [
        frame
        for event in _events(transport)
        for exception in event["exception"]["values"]
        for frame in exception["stacktrace"]["frames"]
    ]


def _frame(transport: _Captured, function: str) -> dict:
    [frame] = [f for f in _frames(transport) if f["function"] == function]
    return frame


@pytest.mark.anyio
async def test_an_unhandled_push_error_keeps_recording_content_out_of_sentry(
    live_sentry, client, auth_headers, mocker
) -> None:
    mocker.patch.object(RecordingRules, "prepare", side_effect=RuntimeError("boom"))
    await _push_failing(client, auth_headers)
    _assert_kept_out(live_sentry, *_CONTENT_TEXT)


@pytest.mark.anyio
async def test_an_error_in_a_push_write_keeps_recording_content_out_of_sentry(
    live_sentry, client, auth_headers, mocker
) -> None:
    mocker.patch.object(AsyncSession, "begin_nested", side_effect=RuntimeError("boom"))
    await _push_failing(client, auth_headers)
    _assert_kept_out(live_sentry, *_CONTENT_TEXT)
    # The API's own frames keep their locals, redacted where they hold content.
    assert _frame(live_sentry, "_write")["vars"]["change"] == "<Change redacted>"


def test_database_errors_leave_out_the_statement_values() -> None:
    engine = make_engine(Settings(database_url="postgresql+asyncpg://user@localhost/crosstune"))
    assert engine.sync_engine.hide_parameters is True


def test_sentry_keeps_harmless_locals_of_the_apis_own_frames(live_sentry) -> None:
    def fail() -> None:
        attempts = 3
        raise RuntimeError(str(attempts))

    try:
        fail()
    except RuntimeError:
        sentry_sdk.capture_exception()
    sentry_sdk.flush()

    assert _frame(live_sentry, "fail")["vars"]["attempts"] == "3"


@pytest.mark.anyio
async def test_an_unhandled_request_error_keeps_the_token_and_query_out_of_sentry(
    live_sentry, app, client, auth_headers, mocker
) -> None:
    headers = auth_headers("user_a")
    token = headers["Authorization"].removeprefix("Bearer ")
    await _search_failing(app, client, mocker, headers=headers, q="fiddlersgrove")

    signature = token.rsplit(".", 1)[1]
    _assert_kept_out(live_sentry, token, signature, "Bearer ey", "fiddlersgrove")


@pytest.mark.anyio
async def test_an_error_report_keeps_the_callers_ip_out_of_sentry(
    live_sentry, app, client, auth_headers, mocker
) -> None:
    headers = {**auth_headers("user_a"), "x-real-ip": "198.51.100.77"}
    await client.get("/v1/me", headers=headers)
    await _search_failing(app, client, mocker, headers=headers)

    _assert_kept_out(live_sentry, "198.51.100.77")


@pytest.mark.anyio
async def test_an_unhandled_token_confirm_error_keeps_the_upload_token_out_of_sentry(
    live_sentry, client, mocker
) -> None:
    mocker.patch("crosstune.recordings.router.slot_for_recording", side_effect=RuntimeError("boom"))
    with pytest.raises(RuntimeError):
        await client.post(
            f"/v1/recordings/{uid()}/uploaded-with-token",
            headers={"X-Upload-Token": "upload-token-sentinel"},
        )
    sentry_sdk.flush()

    assert "upload-token-sentinel" not in _sent_event(live_sentry)


@pytest.mark.anyio
async def test_an_error_in_a_batch_lookup_keeps_the_links_out_of_sentry(
    live_sentry, client, auth_headers, mocker
) -> None:
    mocker.patch("crosstune.links.router.resolve_link", side_effect=RuntimeError("boom"))
    with pytest.raises(ExceptionGroup):
        await client.post(
            "/v1/links/resolve-batch",
            json={"urls": ["https://private.example.com/privatewords"]},
            headers=auth_headers("user_a"),
        )
    sentry_sdk.flush()

    assert _frame(live_sentry, "_look_up_batch")["vars"]
    _assert_kept_out(live_sentry, "privatewords")


def test_sentry_drops_the_value_from_a_driver_encode_error() -> None:
    message = (
        "(sqlalchemy.dialects.postgresql.asyncpg.Error) <class 'asyncpg.exceptions.DataError'>: "
        "invalid input for query argument $3: 'Learned in Joe (the barn)...' "
        "(expected str, got int)\n[SQL: INSERT INTO recordings]"
    )
    event = {"exception": {"values": [{"type": "DBAPIError", "value": message}]}}
    value = before_send(event, {})["exception"]["values"][0]["value"]
    assert "Joe" not in value
    assert "invalid input for query argument $3: <value redacted> (expected str, got int)" in value
    assert "[SQL: INSERT INTO recordings]" in value


def test_sentry_drops_the_input_from_a_validation_error_message(live_sentry) -> None:
    def fail() -> None:
        SearchResult(**_UNKNOWN_PROVIDER_HIT)

    try:
        fail()
    except ValidationError:
        sentry_sdk.capture_exception()
    sentry_sdk.flush()

    [exception] = _events(live_sentry)[0]["exception"]["values"]
    assert "input_value=<value redacted>, input_type=str]" in exception["value"]
    assert _UNKNOWN_PROVIDER_HIT["provider"] not in _sent_event(live_sentry)


@pytest.mark.anyio
@pytest.mark.parametrize("kind", ["photo", "text"])
async def test_an_error_while_reading_a_list_keeps_the_list_out_of_sentry(
    live_sentry, mocker, kind
) -> None:
    mocker.patch("crosstune.imports.reader._found_tunes", side_effect=RuntimeError("boom"))
    reader = ClaudeTuneReader(
        Settings(anthropic_api_key="test-key"), http_client=httpx2.AsyncClient()
    )
    message = mocker.Mock(stop_reason="end_turn")
    message.usage = mocker.Mock(input_tokens=1, output_tokens=1)
    mocker.patch.object(reader, "_ask", return_value=message)
    private = "privatewords"
    try:
        if kind == "photo":
            await reader.read_photo(private)
        else:
            await reader.read_text(private)
    except RuntimeError:
        sentry_sdk.capture_exception()
    sentry_sdk.flush()
    await reader.aclose()

    # Only the reader's own frames: this test's locals hold the words on purpose.
    frames = [f for f in _frames(live_sentry) if f["module"] == "crosstune.imports.reader"]
    sent = json.dumps([frame["vars"] for frame in frames])
    assert "answer_type" in sent
    assert private not in sent


@pytest.mark.parametrize("patched", ["_KEY_HEADING", "_kind_in_own_words", "_next_cut", "_labels"])
def test_an_error_while_splitting_a_text_keeps_it_out_of_sentry(
    live_sentry, mocker, patched: str
) -> None:
    broken = mocker.Mock(side_effect=RuntimeError("boom"))
    broken.fullmatch.side_effect = RuntimeError("boom")
    mocker.patch(f"crosstune.imports.text_parts.{patched}", broken)
    try:
        # A long line, so it is cut inside.
        split_text("privatewords tunes\n" + "privatewords, " * 1000)
    except RuntimeError:
        sentry_sdk.capture_exception()
    sentry_sdk.flush()

    frames = [f for f in _frames(live_sentry) if f["module"] == "crosstune.imports.text_parts"]
    assert frames
    assert "privatewords" not in json.dumps([frame["vars"] for frame in frames])


def test_a_finished_task_keeps_its_result_out_of_sentry(live_sentry) -> None:
    async def fail() -> None:
        async def find() -> str:
            return "privatewords"

        found = asyncio.create_task(find())
        await found
        raise RuntimeError

    try:
        asyncio.run(fail())
    except RuntimeError:
        sentry_sdk.capture_exception()
    sentry_sdk.flush()

    assert "privatewords" not in json.dumps(_frame(live_sentry, "fail")["vars"])


_UNREAD_TUNE = {
    "key": None,
    "modes": [],
    "tuning": None,
    "status": None,
    "genre": None,
    "tune_type": None,
    "learned_from": None,
    "hard_to_read": False,
}


@pytest.mark.parametrize(
    ("tune", "patched", "results"),
    [
        pytest.param(
            {"key": "privatewords", "modes": ["privatewords"]},
            "parsed_key",
            [RuntimeError("boom")],
            id="key-and-modes",
        ),
        pytest.param(
            {"tuning": "Cross A privatewords"},
            "_compact_letters",
            ["privatewords", RuntimeError("boom")],
            id="tuning",
        ),
        pytest.param(
            {"learned_from": f"privatewords, {'x' * 1000}"},
            "_note",
            [RuntimeError("boom")],
            id="learned-from",
        ),
    ],
)
def test_an_error_while_checking_a_found_tune_keeps_it_out_of_sentry(
    live_sentry, mocker, tune: dict, patched: str, results: list
) -> None:
    mocker.patch(f"crosstune.imports.found_values.{patched}", side_effect=results)
    raw = TextTune.model_validate({**_UNREAD_TUNE, "title": "privatewords", **tune})
    try:
        check_found(raw)
    except RuntimeError:
        sentry_sdk.capture_exception()
    sentry_sdk.flush()

    frames = [f for f in _frames(live_sentry) if f["module"] == "crosstune.imports.found_values"]
    assert len(frames) == 2
    assert "privatewords" not in json.dumps([frame["vars"] for frame in frames]).lower()


@pytest.mark.parametrize(
    "patched",
    ["_without_ending", "_opening_bracket", "_matched", "_only_tune", "_is_beside", "_with_links"],
)
def test_an_error_while_adding_links_keeps_the_list_out_of_sentry(
    live_sentry, mocker, patched: str
) -> None:
    mocker.patch(f"crosstune.imports.text_links.{patched}", side_effect=RuntimeError("boom"))
    raw = TextTune.model_validate({**_UNREAD_TUNE, "title": "privatewords"})
    text = (
        "[privatewords](https://privatewords.example) https://privatewords.example\n"
        "privatewords\nhttps://privatewords.example"
    )
    try:
        add_links([check_found(raw)], text)
    except RuntimeError:
        sentry_sdk.capture_exception()
    sentry_sdk.flush()

    frames = [f for f in _frames(live_sentry) if f["module"] == "crosstune.imports.text_links"]
    assert frames
    assert "privatewords" not in json.dumps([frame["vars"] for frame in frames]).lower()


@pytest.mark.anyio
async def test_an_error_in_an_import_read_keeps_the_list_out_of_sentry(
    live_sentry, client, auth_headers, tune_reader
) -> None:
    tune_reader.error = RuntimeError("boom")
    with pytest.raises(RuntimeError):
        await client.post(
            "/v1/import/read", json={"text": "privatewords"}, headers=auth_headers("user_a")
        )
    sentry_sdk.flush()

    # Only the API's own frames: the fake reader's locals are not in production.
    frames = [f for f in _frames(live_sentry) if f["module"] == "crosstune.imports.router"]
    assert frames
    assert "privatewords" not in json.dumps([frame["vars"] for frame in frames])


@pytest.mark.anyio
@pytest.mark.parametrize("patched", ["build_hit", "PlaylistResponse"])
@pytest.mark.parametrize("provider", [Provider.APPLE_MUSIC, Provider.TIDAL])
async def test_an_error_while_reading_a_playlist_keeps_it_out_of_sentry(
    live_sentry, mocker, provider, patched
) -> None:
    mocker.patch(f"crosstune.imports.playlists.{patched}", side_effect=RuntimeError("boom"))
    song = {"name": "privatewords", "artistName": "privatewords", "url": "privatewords"}
    answers = {
        Provider.APPLE_MUSIC: {
            "data": [{"id": "privatewords", "type": "songs", "attributes": song}],
            "next": "/privatewords?offset=234565432",
        },
        Provider.TIDAL: tidal_items(
            ("privatewords", "privatewords", "privatewords"), cursor="privatewords_2"
        ),
    }
    client = httpx2.AsyncClient(
        transport=httpx2.MockTransport(lambda _: httpx2.Response(200, json=answers[provider]))
    )
    tokens = SearchTokens(
        apple_music=AppleMusicToken(team_id="TEAM", key_id="KEY", private_key=ec_pem()),
        tidal=mocker.AsyncMock(),
    )
    position = "123454321" if provider == Provider.APPLE_MUSIC else "privatewords"
    try:
        await read_playlist(
            PlaylistRef(provider, "privatewords"),
            position,
            tokens=tokens,
            client=client,
            budget=UNLIMITED,
            search_backoff=Backoff(),
            playlist_backoff=Backoff(),
            timeout=5.0,
        )
    except RuntimeError:
        sentry_sdk.capture_exception()
    sentry_sdk.flush()

    frames = [f for f in _frames(live_sentry) if f["module"] == "crosstune.imports.playlists"]
    assert len(frames) >= 2
    sent = json.dumps([frame["vars"] for frame in frames])
    assert not [text for text in ("privatewords", "123454321") if text in sent]


def test_sentry_has_no_anthropic_integration(live_sentry) -> None:
    client = sentry_sdk.get_client()
    assert client.get_integration(LoggingIntegration) is not None
    assert client.get_integration(AnthropicIntegration) is None


@pytest.mark.anyio
async def test_each_setup_error_of_the_claude_api_is_an_issue_of_its_own(live_sentry) -> None:
    statuses = iter((400, 401, 401))
    reader = ClaudeTuneReader(
        Settings(anthropic_api_key="test-key"),
        http_client=httpx2.AsyncClient(
            transport=httpx2.MockTransport(lambda _: httpx2.Response(next(statuses), json={}))
        ),
    )
    for _ in range(3):
        with pytest.raises(ReadFailedError):
            await reader.read_text("Sally Ann")
    sentry_sdk.flush()
    await reader.aclose()

    reports = [e for e in _events(live_sentry) if e.get("logger") == "crosstune.imports.reader"]
    bad_photo, bad_key, bad_key_again = [report.get("fingerprint") for report in reports]
    assert bad_photo != bad_key
    assert bad_key == bad_key_again


def test_sentry_scrubs_apple_maps_place_fields_from_frames() -> None:
    result = {
        "coordinate": {"latitude": 36.6612, "longitude": -80.9239},
        "structuredAddress": {"locality": "Galax", "fullThoroughfare": "12 Oldtown Rd"},
        "formattedAddressLines": ["12 Oldtown Rd", "Galax, VA 24333"],
    }
    suggestion = {
        "displayLines": ["Rex Theater", "113 E Grayson St, Galax, VA  24333, United States"],
        "location": {"latitude": 36.6612, "longitude": -80.9239},
    }
    local_variables = {
        "result": result,
        "results": [result, suggestion],
        "coordinate": result["coordinate"],
        "location": suggestion["location"],
        "address": result["structuredAddress"],
        "locality": "Galax",
        "raw": suggestion["displayLines"],
        "lines": suggestion["displayLines"],
        "parts": ["113 E Grayson St", "Galax", "VA"],
        "part": "113 E Grayson St",
        "rest": "Galax",
        "padded": " Galax ",
        "street": "113 e grayson st",
        "towns": {"galax", "galax va"},
        "regions": ("", "VA", "Galax"),
        "post_code": "24333",
        "town": "Galax, VA",
        "title": "Rex Theater",
        "subtitle": "113 E Grayson St, Galax, VA",
        "stored": "Rex Theater, 113 E Grayson St, Galax, VA",
        "picked": {"title": "Rex Theater"},
        "country": "IE",
        "home": {"name": "Ireland"},
    }
    sent = str(before_send(_frame_report(local_variables), {}))
    for text in ("36.66", "80.92", "Galax", "Oldtown", "Rex", "Grayson", "IE", "Ireland"):
        assert text not in sent


@pytest.mark.anyio
async def test_an_error_while_settling_a_pushed_place_keeps_coordinates_out_of_sentry(
    live_sentry, client, auth_headers, mocker
) -> None:
    mocker.patch("crosstune.sync.rules.matching_place_id", side_effect=RuntimeError("boom"))
    await _push_failing(client, auth_headers)
    assert _frame(live_sentry, "_settle_place")["vars"]
    _assert_kept_out(live_sentry, *_CONTENT_TEXT)


@pytest.mark.anyio
async def test_an_error_while_reaching_back_keeps_place_coordinates_out_of_sentry(
    live_sentry, client, auth_headers, mocker
) -> None:
    headers = auth_headers("user_a")
    await push(client, headers, recording(uid(), **_CONTENT))
    mocker.patch("crosstune.places.matching.distance_m", side_effect=RuntimeError("boom"))
    with pytest.raises(RuntimeError):
        await client.post(
            "/v1/sync/push",
            json={
                "changes": [change("places", uid(), T1, name="Porch", lat=36.6612, lon=-80.9239)]
            },
            headers=headers,
        )
    sentry_sdk.flush()
    assert _frame(live_sentry, "link_earlier_recordings")["vars"]
    _assert_kept_out(live_sentry, *_CONTENT_TEXT)


@pytest.mark.anyio
async def test_an_error_in_a_push_write_keeps_pasted_links_out_of_sentry(
    live_sentry, client, auth_headers, mock_http, mocker
) -> None:
    mock_http.add("https://www.youtube.com/oembed", httpx2.Response(200, json=OEMBED))
    mocker.patch.object(AsyncSession, "begin_nested", side_effect=RuntimeError("boom"))
    await _push_failing(
        client,
        auth_headers,
        *_pasted_link("https://youtu.be/dQw4w9WgXcQ", "youtube"),
    )
    assert _frame(live_sentry, "apply_push")["vars"]
    _assert_kept_out(live_sentry, "dQw4w9WgXcQ", OEMBED["title"])


@pytest.mark.anyio
async def test_a_sync_timing_names_only_the_host_of_a_pasted_link(
    live_sentry, client, auth_headers, mock_http, mocker
) -> None:
    mocker.patch("crosstune.main.SYNC_TRACES_SAMPLE_RATE", 1.0)
    mock_http.add("https://tunes.example.com/", httpx2.Response(200, text=og_html("Salt Creek")))
    await push(
        client,
        auth_headers("user_a"),
        *_pasted_link("https://tunes.example.com/salt-creek-by-kyle?take=2", "other"),
    )
    sentry_sdk.flush()

    spans = [
        span
        for envelope in live_sentry.envelopes
        for item in envelope.items
        if item.type == "span"
        for span in item.payload.json["items"]
    ]
    assert any(span["name"] == "GET https://tunes.example.com" for span in spans)
    assert "salt-creek" not in json.dumps(spans)


@pytest.mark.anyio
async def test_a_fetched_link_is_sent_no_sentry_trace(
    live_sentry, client, auth_headers, mock_http
) -> None:
    mock_http.add("https://tunes.example.com/", httpx2.Response(200, text=og_html("Salt Creek")))
    await push(
        client,
        auth_headers("user_a"),
        *_pasted_link("https://tunes.example.com/salt-creek-by-kyle", "other"),
    )
    [fetch] = [call for call in mock_http.calls if call.url.host == "tunes.example.com"]
    assert "sentry-trace" not in fetch.headers
    assert "baggage" not in fetch.headers


def test_a_span_for_a_malformed_url_is_still_scrubbed() -> None:
    span = {
        "name": "GET https://[salt-creek",
        "attributes": {"sentry.op": "http.client", "url.full": "https://[salt-creek"},
    }
    assert "salt-creek" not in str(before_send_span(span, {}))


def test_a_storage_span_leaves_out_the_object_keys() -> None:
    span = {
        "name": "S3.CopyObject",
        "attributes": {
            "sentry.op": "object.copy",
            "aws.s3.key": "account-1/recording",
            "aws.s3.copy_source": "bucket/account-1/recording",
            "aws.s3.delete": '{"Objects":[{"Key":"account-1/recording"}]}',
        },
    }
    assert "account-1" not in str(before_send_span(span, {}))


def test_an_error_log_reports_an_event_without_the_callers_locals(live_sentry) -> None:
    def refuse() -> None:
        unlisted = "provider-reply"
        logging.getLogger("crosstune.test").error("refused", extra={"size": len(unlisted)})

    refuse()
    sentry_sdk.flush()

    [event] = _events(live_sentry)
    assert event["logentry"]["message"] == "refused"
    assert event["extra"]["size"] == len("provider-reply")
    assert "threads" not in event
    assert {item.type for envelope in live_sentry.envelopes for item in envelope.items} == {"event"}


@pytest.mark.anyio
async def test_an_error_after_fetching_a_pasted_link_keeps_the_link_out_of_sentry(
    live_sentry, client, auth_headers, mock_http, mocker
) -> None:
    mock_http.add("https://tunes.example.com/", httpx2.Response(200, text=og_html("Salt Creek")))
    mocker.patch.object(AsyncSession, "begin_nested", side_effect=RuntimeError("boom"))
    await _push_failing(
        client,
        auth_headers,
        *_pasted_link("https://tunes.example.com/salt-creek-by-kyle", "other"),
    )
    assert "salt-creek" not in _sent_event(live_sentry)
    [event] = _events(live_sentry)
    crumbs = [crumb.get("data", {}) for crumb in event["breadcrumbs"]["values"]]
    assert "https://tunes.example.com" in [crumb.get("url") for crumb in crumbs]


@pytest.mark.anyio
async def test_an_error_report_names_the_account_by_its_internal_id_alone(
    live_sentry, app, client, auth_headers, mocker
) -> None:
    await _search_failing(app, client, mocker, headers=auth_headers("user_a"))
    user_id = await fetch_user_id(client, auth_headers("user_a"))
    [event] = _events(live_sentry)
    assert event["user"] == {"id": str(user_id)}


@pytest.mark.anyio
async def test_each_maps_use_report_is_an_issue_of_its_own(
    live_sentry, engine, verify_session
) -> None:
    first_day = datetime(2026, 11, 14, 12, tzinfo=UTC)
    kinds = (MapsUsageKind.SERVICE_CALL, MapsUsageKind.SNAPSHOT)
    async with make_sessionmaker(engine)() as session, session.begin():
        for now in (first_day, first_day + timedelta(days=1)):
            for kind in kinds:
                for _ in range(10):
                    await charge(
                        session,
                        user_id=None,
                        kind=kind,
                        limits=DailyLimits(per_account=1, team=10),
                        now=now,
                    )
    logging.getLogger("crosstune.test").error("after the charges")
    sentry_sdk.flush()

    *reports, after = _events(live_sentry)
    # Two levels of two kinds on two days, one event each.
    assert len(reports) == 8
    assert len({tuple(report["fingerprint"]) for report in reports}) == 8
    assert "fingerprint" not in after


@pytest.mark.anyio
async def test_high_import_use_is_reported_for_installs_and_for_everyone(
    live_sentry, engine, verify_session
) -> None:
    limits = ReadLimits(
        free_total=1,
        per_account=1,
        per_account_month=None,
        per_install=10,
        without_account=5,
        everyone=10,
    )
    install = InstallCaller(
        install_id=uuid.uuid4(),
        limiters={ImportReadKind.TEXT: RateLimiter(limit=10, window_seconds=60)},
    )
    # The sixth is refused by the limit of all installs, so it is not reported for everyone.
    async with make_sessionmaker(engine)() as session, session.begin():
        for _ in range(6):
            await reserve(
                session,
                caller=install,
                kind=ImportReadKind.TEXT,
                limits=limits,
                now=datetime(2026, 11, 14, 12, tzinfo=UTC),
            )
    sentry_sdk.flush()

    reports = _events(live_sentry)
    assert [(report["extra"]["callers"], report["extra"]["count"]) for report in reports] == [
        ("without_account", 3),
        ("without_account", 4),
        ("everyone", 5),
    ]
    assert len({tuple(report["fingerprint"]) for report in reports}) == 3
    assert str(install.install_id) not in str(reports)


@pytest.mark.anyio
async def test_a_job_error_names_its_account_and_later_reports_do_not(
    live_sentry, engine, tmp_path, mocker
) -> None:
    user_id = new_uuid7()
    job = Job(
        id=new_uuid7(),
        user_id=user_id,
        recording_id=new_uuid7(),
        kind=JobKind.TRANSCODE.value,
        attempts=MAX_ATTEMPTS + 1,
    )
    runner = JobRunner(
        make_sessionmaker(engine), mocker.AsyncMock(), work_root=tmp_path, settings=Settings()
    )
    mocker.patch.object(runner, "_claim", return_value=job)
    await runner.run_once()
    logging.getLogger("crosstune.test").error("after the job")
    sentry_sdk.flush()
    in_job, after = _events(live_sentry)
    assert in_job["user"] == {"id": str(user_id)}
    assert "user" not in after


def test_an_error_that_leaves_an_account_scope_is_reported_once_with_its_account(
    live_sentry,
) -> None:
    def fail() -> None:
        raise RuntimeError

    user_id = new_uuid7()
    try:
        with account_scope(user_id):
            fail()
    except RuntimeError:
        logging.getLogger("crosstune.test").exception("pass failed")
    sentry_sdk.flush()
    [event] = _events(live_sentry)
    assert event["user"] == {"id": str(user_id)}


@pytest.mark.anyio
async def test_an_error_report_leaves_out_the_clients_address(
    live_sentry, app, client, auth_headers, mocker
) -> None:
    address = "203.0.113.7"
    await _search_failing(
        app,
        client,
        mocker,
        headers={
            **auth_headers("user_a"),
            "X-Forwarded-For": address,
            "X-Envoy-External-Address": address,
            "X-Client-IP": address,
            "X-Client-Version": "1.2.3",
            "X-Railway-Request-Id": "railway-request-1",
            "User-Agent": "Crosstune/1",
        },
    )
    sent = _sent_event(live_sentry)
    assert address not in sent
    assert "Crosstune/1" in sent
    assert "1.2.3" in sent
    assert "railway-request-1" in sent


def test_an_access_line_keeps_the_clients_address_out_of_sentry(live_sentry) -> None:
    address = "203.0.113.7"
    logging.getLogger("uvicorn.access").error(
        '%s - "%s %s HTTP/%s" %d', f"{address}:0", "GET", "/v1/fail", "1.1", 500
    )
    sentry_sdk.capture_message("boom")
    sentry_sdk.flush()
    assert address not in _sent_event(live_sentry)


def test_sentry_redacts_a_container_past_its_depth_limit(live_sentry) -> None:
    reply = {"a": {"b": {"c": {"d": {"e": {"email": "kyle.creed@example.com"}}}}}}
    logging.getLogger("crosstune.test").error("refused", extra={"reply": reply})
    sentry_sdk.flush()
    assert "kyle.creed" not in _sent_event(live_sentry)


@pytest.mark.anyio
async def test_an_unrecorded_withdrawal_email_keeps_the_address_and_body_out_of_sentry(
    live_sentry, mocker
) -> None:
    address = "kyle.creed@example.com"
    settings = Settings()
    message = withdrawal_email(to=address, web_origin=settings.web_origin)
    mocker.patch.object(withdrawal, "notice_recorded", mocker.AsyncMock(return_value=False))
    mocker.patch.object(
        withdrawal,
        "record_notice",
        mocker.AsyncMock(
            side_effect=OperationalError("INSERT", params=None, orig=Exception("down"))
        ),
    )
    await withdrawal.send_confirmation(mocker.Mock(), FakeMailer(), address, "sub_1", settings)
    sentry_sdk.flush()
    assert _frame(live_sentry, "send_confirmation")["vars"]
    _assert_kept_out(
        live_sentry, "kyle.creed", message.subject, *filter(None, message.text.splitlines())
    )


@pytest.mark.parametrize(
    ("value", "redacted"),
    [
        (ResolvedLink("https://youtu.be/x", "youtube", "x", "Angeline", None), True),
        (DailyLimits(per_account=1, team=2), False),
        ({"email": "a@example.com"}.items(), True),
        (deque(["a@example.com"]), True),
    ],
)
def test_containers_and_unmarked_dataclasses_are_redacted(value: object, *, redacted: bool) -> None:
    assert (redacted_repr(value) is not None) is redacted


def _trace_app() -> FastAPI:
    app = FastAPI()
    install_error_handlers(app)
    app.add_middleware(TraceIDHeader)

    @app.get("/v1/ok")
    async def ok() -> dict[str, bool]:
        return {"ok": True}

    @app.get("/v1/fail")
    async def fail() -> None:
        raise RuntimeError

    return app


@pytest.mark.anyio
@pytest.mark.parametrize("path", ["/v1/ok", "/v1/fail"], ids=["success", "unhandled error"])
@pytest.mark.parametrize("sentry", [True, False], ids=["sentry", "no sentry"])
async def test_a_response_names_its_sentry_trace_only_when_sentry_reports(
    request: pytest.FixtureRequest, *, path: str, sentry: bool
) -> None:
    if sentry:
        request.getfixturevalue("live_sentry")
    transport = httpx2.ASGITransport(app=_trace_app(), raise_app_exceptions=False)
    async with httpx2.AsyncClient(transport=transport, base_url="http://test") as client:
        response = await client.get(path)
    trace_id = response.headers.get(TRACE_ID_HEADER)
    if sentry:
        assert trace_id is not None
        assert re.fullmatch(r"[0-9a-f]{32}", trace_id)
        sentry_sdk.flush()
        if path == "/v1/fail":
            [event] = _events(request.getfixturevalue("live_sentry"))
            assert event["contexts"]["trace"]["trace_id"] == trace_id
    else:
        assert trace_id is None


@pytest.mark.parametrize(
    ("path", "rate"),
    [
        ("/v1/sync/push", SYNC_TRACES_SAMPLE_RATE),
        ("/v1/sync/pull", SYNC_TRACES_SAMPLE_RATE),
        ("/v1/syncs", API_TRACES_SAMPLE_RATE),
        ("/v1/region", API_TRACES_SAMPLE_RATE),
        ("/healthz", 0.0),
    ],
)
def test_only_api_requests_are_sampled_for_timings(path: str, rate: float) -> None:
    assert traces_sampler({"asgi_scope": {"type": "http", "path": path}}) == rate


def test_work_outside_a_request_is_never_sampled() -> None:
    assert traces_sampler({}) == 0.0
