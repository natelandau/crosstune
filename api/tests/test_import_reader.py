"""Reading a photo or a text with Claude, against the real SDK over a fake transport."""

from __future__ import annotations

import asyncio
import json
import logging
import traceback
from typing import TYPE_CHECKING

import httpx2
import pytest

from crosstune.config import Settings
from crosstune.imports.prompt import PhotoTune, TextTune
from crosstune.imports.reader import (
    ClaudeTuneReader,
    ReadFailedError,
    check_found,
    make_tune_reader,
)

if TYPE_CHECKING:
    from collections.abc import AsyncIterator, Callable

pytestmark = pytest.mark.anyio

TITLE_LIMIT = 200
JPEG = b"\xff\xd8\xff photo bytes"
TEXT_FIELDS: dict[str, object] = {
    "title": "Sally Ann",
    "key": None,
    "modes": [],
    "tuning": None,
    "status": None,
    "genre": None,
    "tune_type": None,
    "learned_from": None,
    "hard_to_read": False,
}
EDGES = {"left": 0.1, "top": 0.2, "right": 0.9, "bottom": 0.3}


def _sse(*events: dict) -> bytes:
    return b"".join(
        f"event: {event['type']}\ndata: {json.dumps(event)}\n\n".encode() for event in events
    )


def _start() -> dict:
    return {
        "type": "message_start",
        "message": {
            "id": "msg_1",
            "type": "message",
            "role": "assistant",
            "model": "claude-test",
            "content": [],
            "stop_reason": None,
            "stop_sequence": None,
            "usage": {"input_tokens": 11, "output_tokens": 1},
        },
    }


def _answer(text: str, stop_reason: str = "end_turn") -> bytes:
    return _sse(
        _start(),
        {
            "type": "content_block_start",
            "index": 0,
            "content_block": {"type": "text", "text": ""},
        },
        {
            "type": "content_block_delta",
            "index": 0,
            "delta": {"type": "text_delta", "text": text},
        },
        {"type": "content_block_stop", "index": 0},
        {
            "type": "message_delta",
            "delta": {"stop_reason": stop_reason, "stop_sequence": None},
            "usage": {"output_tokens": 7},
        },
        {"type": "message_stop"},
    )


def _tunes(*tunes: dict) -> str:
    return json.dumps({"tunes": tunes})


def _streamed(body: bytes | AsyncIterator[bytes]) -> httpx2.Response:
    return httpx2.Response(200, headers={"content-type": "text/event-stream"}, content=body)


def _reader(
    respond: Callable[[httpx2.Request], httpx2.Response], *, timeout_seconds: float = 30.0
) -> ClaudeTuneReader:
    return ClaudeTuneReader(
        Settings(anthropic_api_key="test-key", import_read_timeout_seconds=timeout_seconds),
        http_client=httpx2.AsyncClient(transport=httpx2.MockTransport(respond)),
    )


async def _drops() -> AsyncIterator[bytes]:
    yield _sse(_start())
    msg = "connection lost"
    raise httpx2.ReadError(msg)


def _refuse_connection(_: httpx2.Request) -> httpx2.Response:
    msg = "no route"
    raise httpx2.ConnectError(msg)


def _error(status: int, kind: str) -> httpx2.Response:
    return httpx2.Response(status, json={"type": "error", "error": {"type": kind, "message": "no"}})


FOUND = _tunes(TEXT_FIELDS)


@pytest.mark.parametrize(
    ("respond", "reason"),
    [
        pytest.param(lambda _: _streamed(_answer(FOUND, "refusal")), "refused", id="refusal"),
        pytest.param(
            lambda _: _streamed(_answer(FOUND, "max_tokens")), "unreadable", id="max-tokens"
        ),
        pytest.param(
            lambda _: _streamed(_answer(FOUND, "schema_enforcement_failed")),
            "unreadable",
            id="schema-enforcement-failed",
        ),
        pytest.param(
            lambda _: _streamed(_answer('{"tunes": [')), "unreadable", id="answer-not-json"
        ),
        pytest.param(lambda _: _error(429, "rate_limit_error"), "unavailable", id="429"),
        pytest.param(lambda _: _error(529, "overloaded_error"), "unavailable", id="529"),
        pytest.param(lambda _: _error(400, "invalid_request_error"), "unavailable", id="400"),
        pytest.param(_refuse_connection, "unavailable", id="no-connection"),
        pytest.param(lambda _: _streamed(_drops()), "unavailable", id="connection-lost"),
        pytest.param(lambda _: _streamed(_sse(_start())), "unavailable", id="answer-cut-off"),
        pytest.param(lambda _: _streamed(b""), "unavailable", id="empty-stream"),
        pytest.param(
            lambda _: _streamed(b"event: message_start\ndata: {\n\n"),
            "unavailable",
            id="broken-stream",
        ),
        pytest.param(
            lambda _: _streamed(
                _sse(_start(), {"type": "error", "error": {"type": "overloaded_error"}})
            ),
            "unavailable",
            id="error-in-stream",
        ),
    ],
)
async def test_only_end_turn_is_used(respond, reason) -> None:
    requests: list[httpx2.Request] = []

    def count(request: httpx2.Request) -> httpx2.Response:
        requests.append(request)
        return respond(request)

    reader = _reader(count)

    with pytest.raises(ReadFailedError) as failed:
        await reader.read_text("Sally Ann")

    assert failed.value.reason == reason
    assert len(requests) == 1


async def test_a_read_ends_at_the_limit_from_the_settings(monkeypatch) -> None:
    limit_seconds = 50
    loop = asyncio.get_running_loop()
    now = loop.time()
    pings = 0

    async def never_ends() -> AsyncIterator[bytes]:
        nonlocal now, pings
        while True:
            # One second passes with each ping, so no wait is long and the test never sleeps.
            now += 1
            pings += 1
            yield _sse({"type": "ping"})
            await asyncio.sleep(0)

    reader = _reader(lambda _: _streamed(never_ends()), timeout_seconds=limit_seconds)

    with monkeypatch.context() as patched:
        patched.setattr(loop, "time", lambda: now)
        with pytest.raises(ReadFailedError) as failed:
            await reader.read_text("Sally Ann")

    assert failed.value.reason == "timed_out"
    # The loop can run one more step before it cancels the read.
    assert limit_seconds <= pings <= limit_seconds + 1


async def test_each_kind_is_sent_to_its_own_model() -> None:
    sent: list[dict] = []

    def respond(request: httpx2.Request) -> httpx2.Response:
        body = json.loads(request.content)
        sent.append(body)
        kind = body["messages"][0]["content"][0]["type"]
        tune = TEXT_FIELDS | (EDGES if kind == "image" else {})
        return _streamed(_answer(_tunes(tune, tune | {"title": " "})))

    reader = _reader(respond)

    [photo_tune] = await reader.read_photo(JPEG)
    [text_tune] = await reader.read_text("Sally Ann in A")

    assert photo_tune.position is not None
    assert photo_tune.position.model_dump() == EDGES
    assert text_tune.position is None
    photo, text = sent
    settings = Settings()
    assert (photo["model"], photo["output_config"]["effort"]) == (
        settings.import_photo_model,
        settings.import_photo_effort,
    )
    assert (text["model"], text["output_config"]["effort"]) == (
        settings.import_text_model,
        settings.import_text_effort,
    )
    assert "Sally Ann in A" in text["messages"][0]["content"][0]["text"]
    assert not {"tools", "thinking"} & (photo.keys() | text.keys())


@pytest.mark.parametrize(
    ("written", "expected", "notes"),
    [
        pytest.param({"key": "Bb"}, {"key": "Bb"}, [], id="key"),
        pytest.param({"key": "f♯"}, {"key": "F#"}, [], id="key-sign"),
        pytest.param({"key": "B flat"}, {"key": "Bb"}, [], id="key-word"),
        pytest.param({"key": "Em"}, {"key": "E", "modes": ["minor"]}, [], id="key-with-mode"),
        pytest.param(
            {"key": "A mixo", "modes": ["mixolydian"]},
            {"key": "A", "modes": ["mixolydian"]},
            [],
            id="same-mode-twice",
        ),
        pytest.param(
            {"key": "Am", "modes": ["dorian"]},
            {"key": "A", "modes": ["dorian"]},
            ["Key Am"],
            id="two-different-modes",
        ),
        pytest.param({"key": "H"}, {"key": None}, ["Key H"], id="no-such-key"),
        pytest.param({"key": "Cb"}, {"key": None}, ["Key Cb"], id="key-not-offered"),
        pytest.param({"key": "A/D"}, {"key": None}, ["Key A/D"], id="two-keys"),
        pytest.param({"modes": ["Minor"]}, {"modes": ["minor"]}, [], id="mode-case"),
        pytest.param(
            {"modes": ["lydian", "major"]}, {"modes": ["major"]}, ["Mode lydian"], id="bad-mode"
        ),
        pytest.param(
            {"modes": ["major", "minor", "major", "minor", "modal"]},
            {"modes": ["major", "minor", "major", "minor"]},
            ["Mode modal"],
            id="too-many-modes",
        ),
        pytest.param({"tuning": "ae-ae"}, {"tuning": "AEAE"}, [], id="tuning-letters"),
        pytest.param({"tuning": "Cross A (AEAE)"}, {"tuning": "AEAE"}, [], id="tuning-both"),
        pytest.param({"tuning": "sawmill"}, {"tuning": "gDGCD"}, [], id="tuning-name"),
        pytest.param({"tuning": "Standard"}, {"tuning": "Standard"}, [], id="tuning-unclear"),
        pytest.param({"tuning": "dad"}, {"tuning": "dad"}, [], id="tuning-three-strings-case"),
        pytest.param({"tuning": " GDGB "}, {"tuning": "GDGB"}, [], id="tuning-not-known"),
        pytest.param(
            {"tuning": "x" * 101},
            {"tuning": None},
            ["Tuning " + "x" * 99 + "…"],
            id="tuning-too-long",
        ),
        pytest.param({"status": "Learning"}, {"status": "learning"}, [], id="status-case"),
        pytest.param({"status": "Rusty"}, {"status": None}, ["Status Rusty"], id="bad-status"),
        pytest.param(
            {"genre": "a\nb" * 40},
            {"genre": None},
            ["Genre " + ("a b" * 40)[:99] + "…"],
            id="genre-too-long",
        ),
        pytest.param({"genre": " ", "key": ""}, {"genre": None, "key": None}, [], id="blank"),
        pytest.param(
            {"tune_type": "y" * 101},
            {"tune_type": None},
            ["Type " + "y" * 99 + "…"],
            id="type-too-long",
        ),
        pytest.param(
            {"learned_from": "Ada and Ben; Cy, cy"},
            {"learned_from_names": ["Ada and Ben", "Cy"]},
            [],
            id="names",
        ),
        pytest.param(
            {"learned_from": "z" * 201 + ", Ada"},
            {"learned_from_names": ["Ada"]},
            ["Learned From " + "z" * 99 + "…"],
            id="name-too-long",
        ),
        pytest.param(
            {"learned_from": ",".join(f"n{i}" for i in range(51))},
            {"learned_from_names": [f"n{i}" for i in range(50)]},
            ["Learned From n50"],
            id="too-many-names",
        ),
    ],
)
def test_bad_values_become_notes(written, expected, notes) -> None:
    found = check_found(TextTune.model_validate(TEXT_FIELDS | written))

    assert found is not None
    assert {name: getattr(found, name) for name in expected} == expected
    assert found.not_imported == notes


@pytest.mark.parametrize(
    ("edges", "kept"),
    [
        pytest.param({}, True, id="on-the-page"),
        pytest.param({"left": 0, "top": 0, "right": 1, "bottom": 1}, True, id="whole-page"),
        pytest.param({"bottom": 1.01}, False, id="below-the-page"),
        pytest.param({"left": -0.1}, False, id="left-of-the-page"),
        pytest.param({"left": 0.9}, False, id="no-width"),
        pytest.param({"top": 0.5}, False, id="upside-down"),
        pytest.param({"top": None}, False, id="missing-edge"),
    ],
)
def test_a_position_that_is_no_box_on_the_page_is_dropped(edges, kept) -> None:
    found = check_found(PhotoTune.model_validate(TEXT_FIELDS | EDGES | edges))

    assert found is not None
    assert (found.position is not None) is kept
    assert found.not_imported == []


@pytest.mark.parametrize(
    ("written", "title"),
    [
        pytest.param("Angelina the Bakker", "Angelina the Bakker", id="misspelled"),
        pytest.param(
            "  St. Anne\u2019s  Reel (in D)\n", "St. Anne\u2019s  Reel (in D)", id="outer-space"
        ),
        pytest.param("3. whiskey / soda", "3. whiskey / soda", id="marks"),
        pytest.param("é" * TITLE_LIMIT + "x", "é" * TITLE_LIMIT, id="too-long"),
        pytest.param(" \n ", None, id="blank"),
    ],
)
def test_titles_are_never_changed(written, title) -> None:
    found = check_found(TextTune.model_validate(TEXT_FIELDS | {"title": written}))

    assert (found.title if found else None) == title


PRIVATE = "privatewords"


@pytest.mark.parametrize(
    ("respond", "level", "http_status"),
    [
        pytest.param(
            lambda _: _streamed(_answer(_tunes(TEXT_FIELDS | {"title": PRIVATE, "key": PRIVATE}))),
            logging.INFO,
            None,
            id="answer",
        ),
        pytest.param(
            lambda _: _streamed(_answer(PRIVATE)), logging.INFO, None, id="answer-not-json"
        ),
        pytest.param(
            lambda _: _streamed(_answer(_tunes({"title": PRIVATE}))),
            logging.INFO,
            None,
            id="answer-incomplete",
        ),
        pytest.param(
            lambda _: _streamed(f"event: message_start\ndata: {PRIVATE}\n\n".encode()),
            logging.INFO,
            None,
            id="broken-stream",
        ),
        pytest.param(
            lambda _: httpx2.Response(401, json={"error": {"message": PRIVATE}}),
            logging.ERROR,
            401,
            id="our-setup",
        ),
        pytest.param(
            lambda _: httpx2.Response(529, json={"error": {"message": PRIVATE}}),
            logging.INFO,
            529,
            id="overloaded",
        ),
    ],
)
async def test_no_content_in_logs_or_errors(caplog, respond, level, http_status) -> None:
    reader = _reader(respond)
    raised = ""

    with caplog.at_level(logging.DEBUG):
        try:
            await reader.read_text(PRIVATE)
        except ReadFailedError as error:
            raised = "".join(traceback.format_exception(error)) + repr(error)

    assert PRIVATE not in raised
    assert not [r for r in caplog.records if PRIVATE in f"{r.getMessage()} {vars(r)}"]
    [logged] = [r for r in caplog.records if r.name == "crosstune.imports.reader"]
    plain = vars(logging.makeLogRecord({}))
    assert vars(logged).keys() - plain.keys() - {"message", "asctime"} == {
        "model",
        "duration_ms",
        "http_status",
        "input_tokens",
        "output_tokens",
        "stop_reason",
        "tunes",
    }
    assert (logged.levelno, vars(logged)["http_status"]) == (level, http_status)


async def test_without_a_key_there_is_no_reader() -> None:
    assert make_tune_reader(Settings(anthropic_api_key="")) is None

    reader = make_tune_reader(Settings(anthropic_api_key="test-key"))
    assert reader is not None
    await reader.aclose()
