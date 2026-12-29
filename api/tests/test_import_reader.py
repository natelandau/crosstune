"""Reading a photo or a text with Claude, against the real SDK over a fake transport."""

from __future__ import annotations

import asyncio
import json
import logging
import re
import traceback
from typing import TYPE_CHECKING

import httpx2
import pytest
from opentelemetry import trace

from crosstune.config import Settings
from crosstune.imports.found_values import check_found
from crosstune.imports.prompt import PhotoTune, TextTune
from crosstune.imports.reader import ClaudeTuneReader, ReadFailedError, make_tune_reader
from crosstune.vocabulary import LIMITS
from tests.helpers import jpeg_base64

if TYPE_CHECKING:
    from collections.abc import AsyncIterator, Awaitable, Callable

pytestmark = pytest.mark.anyio

TITLE_LIMIT = 200
JPEG_BASE64 = jpeg_base64()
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
ABSENT = object()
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
    respond: Callable[[httpx2.Request], httpx2.Response | Awaitable[httpx2.Response]],
    *,
    timeout_seconds: float = 30.0,
) -> ClaudeTuneReader:
    return ClaudeTuneReader(
        Settings(anthropic_api_key="test-key", import_read_timeout_seconds=timeout_seconds),
        http_client=httpx2.AsyncClient(transport=httpx2.MockTransport(respond)),
    )


async def _drops() -> AsyncIterator[bytes]:
    yield _sse(_start())
    msg = "connection lost"
    raise httpx2.ReadError(msg)


async def _not_compressed() -> AsyncIterator[bytes]:
    yield b"plain words"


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
        pytest.param(
            lambda _: httpx2.Response(
                502, headers={"content-encoding": "gzip"}, content=_not_compressed()
            ),
            "unavailable",
            id="error-not-decoded",
        ),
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

    [photo_tune] = await reader.read_photo(JPEG_BASE64)
    [text_tune] = await reader.read_text("Sally Ann in A")

    assert photo_tune.position is not None
    assert photo_tune.position.model_dump() == EDGES
    assert text_tune.position is None
    photo, text = sent
    assert photo["messages"][0]["content"][0]["source"]["data"] == JPEG_BASE64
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
    # Reading allows for a missing edge, but Claude is asked for all four.
    schema = photo["output_config"]["format"]["schema"]
    assert schema["$defs"]["PhotoTune"]["required"] == [*TEXT_FIELDS, *EDGES]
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
        pytest.param({"key": "A \u017fharp"}, {"key": None}, ["Key A \u017fharp"], id="key-long-s"),
        pytest.param(
            {"key": "A m\u0131nor"}, {"key": None}, ["Key A m\u0131nor"], id="key-dotless-i"
        ),
        pytest.param(
            {"key": "A m\u0130nor"}, {"key": None}, ["Key A m\u0130nor"], id="key-dotted-i"
        ),
        pytest.param({"key": "\ufeffB\u00a0♭"}, {"key": None}, ["Key B ♭"], id="key-sign-apart"),
        pytest.param(
            {"key": "\ufeffB♭\u00a0Dor"}, {"key": "Bb", "modes": ["dorian"]}, [], id="key-spaces"
        ),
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
        pytest.param({"tuning": "[Cross\u00a0 A] ae ae"}, {"tuning": "AEAE"}, [], id="tuning-gaps"),
        pytest.param({"tuning": "Standard GDAE"}, {"tuning": "GDAE"}, [], id="tuning-unclear-both"),
        pytest.param({"tuning": "Doubled"}, {"tuning": "Doubled"}, [], id="tuning-not-the-name"),
        pytest.param(
            {"tuning": "Cross AAEAE"}, {"tuning": "Cross AAEAE"}, [], id="tuning-letters-joined"
        ),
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


def test_characters_that_cannot_be_stored_are_removed_from_every_text() -> None:
    # The null hides the key and the mode from the checks unless it goes first.
    texts = {
        "title": "\x00 Sally\x00 Ann",
        "key": "A\x00m",
        "modes": ["min\x00or"],
        "tuning": "AE\x00AE",
        "status": "learn\x00ing",
        "genre": "Old\x00-time",
        "tune_type": "Re\ud800el",
        "learned_from": "A\x00da, \x00",
    }

    found = check_found(TextTune.model_construct(**(TEXT_FIELDS | texts)))

    assert found is not None
    assert found.model_dump(exclude_defaults=True, exclude_none=True) == {
        "title": "Sally Ann",
        "key": "A",
        "modes": ["minor"],
        "tuning": "AEAE",
        "status": "learning",
        "genre": "Old-time",
        "tune_type": "Reel",
        "learned_from_names": ["Ada"],
        "hard_to_read": False,
        "not_imported": [],
    }


@pytest.mark.parametrize(
    ("edges", "kept"),
    [
        pytest.param({}, True, id="on-the-page"),
        pytest.param({"left": 0, "top": 0, "right": 1, "bottom": 1}, True, id="whole-page"),
        pytest.param({"bottom": 1.01}, False, id="below-the-page"),
        pytest.param({"left": -0.1}, False, id="left-of-the-page"),
        pytest.param({"left": 0.9}, False, id="no-width"),
        pytest.param({"top": 0.5}, False, id="upside-down"),
        pytest.param({"top": None}, False, id="empty-edge"),
        pytest.param({"top": ABSENT}, False, id="missing-edge"),
    ],
)
def test_a_position_that_is_no_box_on_the_page_is_dropped(edges, kept) -> None:
    written = {name: value for name, value in (EDGES | edges).items() if value is not ABSENT}

    found = check_found(PhotoTune.model_validate(TEXT_FIELDS | written))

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
        pytest.param(
            "a" * (TITLE_LIMIT - 1) + " b", "a" * (TITLE_LIMIT - 1) + " ", id="space-at-cut"
        ),
        pytest.param("\ufeffSally Ann\u3000", "Sally Ann", id="shared-whitespace"),
        pytest.param("Sally Ann\u0085", "Sally Ann\u0085", id="not-shared-whitespace"),
        pytest.param(" \n ", None, id="blank"),
    ],
)
def test_titles_are_never_changed(written, title) -> None:
    found = check_found(TextTune.model_validate(TEXT_FIELDS | {"title": written}))

    assert (found.title if found else None) == title


A, B, C = (f"https://example.com/{path}" for path in "abc")


@pytest.mark.parametrize(
    ("pasted", "found"),
    [
        pytest.param(
            f"- [Yew Piney Mountain]({A}) sort of in A?\n- [Cuckoo's Nest]({B})\n- [Cuckoo]({C})",
            {"Yew Piney Mountain": [A], "Cuckoo's Nest": [B], "Cuckoo": [C]},
            id="markdown-links",
        ),
        pytest.param(
            '[Lost Girl](https://example.com/lost_(girl) "Lost Girl")',
            {"Lost Girl": ["https://example.com/lost_(girl)"]},
            id="brackets-in-the-address-and-a-link-title",
        ),
        pytest.param(
            f"**Lost Girl** in A - {A}.\nLost John (<{B}>), from Bruce",
            {"Lost Girl": [A], "Lost John": [B]},
            id="bare-addresses",
        ),
        pytest.param(
            f"[Last Chance / Sandy River Belle]({A})\nLost Girl / Lost John {B}",
            {"Last Chance": [A], "Sandy River Belle": [A], "Lost Girl": [B], "Lost John": [B]},
            id="one-link-for-a-medley",
        ),
        pytest.param(
            f"[Lost Girl]({A}) | [Lost John]({B})\nLast Chance {C}, Sally Ann {A}",
            {"Lost Girl": [A], "Lost John": [B], "Last Chance": [C], "Sally Ann": [A]},
            id="two-tunes-on-a-line-each-with-its-link",
        ),
        pytest.param(
            f"{A} Lost Girl, {B} Lost John",
            {"Lost Girl": [A], "Lost John": [B]},
            id="links-before-their-titles",
        ),
        pytest.param(
            f"[Lost Girl]({A}) and [video]({B}), [Lost John]({C})",
            {"Lost Girl": [A, B], "Lost John": [C]},
            id="a-second-link-is-named-as-not-imported",
        ),
        pytest.param(
            f"[Lost Girl]({A}) | [Lost Girl]({B})",
            {"Lost Girl": [A, B]},
            id="one-tune-linked-twice",
        ),
        pytest.param(
            f"Lost Girl\n{A}\nLost John\n[video]({B})",
            {"Lost Girl": [A], "Lost John": [B]},
            id="links-below-their-titles",
        ),
        pytest.param(
            f"Learning:\n{A}\nLost Girl\n{B}\nLost John",
            {"Lost Girl": [A], "Lost John": [B]},
            id="links-above-their-titles",
        ),
        pytest.param(
            f"Lost Girl, Lost John {A}",
            {"Lost Girl": [None], "Lost John": [None, A]},
            id="one-link-for-one-of-two-tunes",
        ),
        pytest.param(
            f"Lost Girl {A}, Lost Jon {B}",
            {"Lost Girl": [A, B], "Lost John": [None]},
            id="a-title-that-is-not-in-the-text",
        ),
        pytest.param(
            f"Lost Girl\nLost John\n\n{A}",
            {"Lost Girl": [None], "Lost John": [None, A]},
            id="a-link-apart-from-every-title",
        ),
        pytest.param(
            f"Lost Girl\nLost John\nSally Ann\n{A}",
            {"Lost Girl": [None], "Lost John": [None], "Sally Ann": [None, A]},
            id="one-link-below-a-whole-list",
        ),
        pytest.param(
            f"{A}\nLost Girl\nLost John",
            {"Lost Girl": [None, A], "Lost John": [None]},
            id="one-link-above-a-whole-list",
        ),
        pytest.param(
            f"Notes on Lost Girl {A}\nMore on Lost Girl {B}",
            {"Lost Girl": [None, A, B]},
            id="a-title-in-two-places",
        ),
        pytest.param(
            f"Like Lost Girl, see {B}\n- [Lost Girl]({A})",
            {"Lost Girl": [A, B]},
            id="a-title-that-a-comment-names-too",
        ),
        pytest.param(
            "[Lost Girl](notes.md) javascript:alert(1) www.example.com ftp://example.com",
            {"Lost Girl": [None]},
            id="not-web-addresses",
        ),
    ],
)
async def test_each_tune_gets_its_own_links_from_the_text(pasted, found) -> None:
    answer = _tunes(*(TEXT_FIELDS | {"title": title} for title in found))

    tunes = await _reader(lambda _: _streamed(_answer(answer))).read_text(pasted)

    # The first is the tune's link. Any other is named, so none is lost with no sign.
    assert {tune.title: [tune.url, *tune.not_imported] for tune in tunes} == {
        title: [urls[0], *(f"Link {url}" for url in urls[1:])] for title, urls in found.items()
    }


@pytest.mark.parametrize("length", [LIMITS["recording_links"]["url"], 2049])
async def test_a_link_too_long_to_store_is_named_as_not_imported(length: int) -> None:
    address = A.ljust(length, "a")

    [tune] = await _reader(lambda _: _streamed(_answer(FOUND))).read_text(f"Sally Ann {address}")

    is_stored = length == LIMITS["recording_links"]["url"]
    assert tune.url == (address if is_stored else None)
    assert [note.startswith(f"Link {A}") for note in tune.not_imported] == [True] * (not is_stored)


async def test_an_address_that_only_ai_wrote_is_not_used() -> None:
    answer = _tunes(TEXT_FIELDS | {"title": f"[Sally Ann]({A})"})

    [tune] = await _reader(lambda _: _streamed(_answer(answer))).read_text("Sally Ann")

    assert (tune.url, tune.not_imported) == (None, [])


def _pasted(request: httpx2.Request) -> str:
    return json.loads(request.content)["messages"][0]["content"][0]["text"]


LONG_TEXT = "Key of D\n" + "".join(f"Tune {number:04}\n" for number in range(2500))


class _PartsServer:
    """Answers each part with the tunes of its own lines, all held until `release` is set."""

    def __init__(self) -> None:
        self.asked: list[str] = []
        self.running = 0
        self.peak = 0
        self.release = asyncio.Event()

    async def respond(self, request: httpx2.Request) -> httpx2.Response:
        pasted = _pasted(request)
        self.asked.append(pasted)
        self.running += 1
        self.peak = max(self.peak, self.running)
        try:
            await self.release.wait()
        finally:
            self.running -= 1
        titles = re.findall(r"Tune \d{4}", pasted.split("<pasted_list>")[1])
        return _streamed(_answer(_tunes(*(TEXT_FIELDS | {"title": title} for title in titles))))


# With addresses of this length, parts start between a title and its link in every list below.
LINKED_TITLES = {
    f"Tune {number:04}": f"https://example.com/{'x' * 24}{number:04}" for number in range(200)
}
LINKED_LISTS = {
    "lines": "\n".join(f"{title}\n{url}" for title, url in LINKED_TITLES.items()),
    "links-first": "\n".join(f"{url}\n{title}" for title, url in LINKED_TITLES.items()),
    "one-line": " ".join(f"{title} {url}" for title, url in LINKED_TITLES.items()),
}


@pytest.mark.parametrize("heading", ["", "My list\n", "My list\ncamp\n"])
@pytest.mark.parametrize("pasted", LINKED_LISTS.values(), ids=LINKED_LISTS)
async def test_each_tune_of_a_long_text_gets_its_own_link(pasted: str, heading: str) -> None:
    server = _PartsServer()
    server.release.set()

    tunes = await _reader(server.respond).read_text(heading + pasted)

    assert len(server.asked) > 2
    assert {tune.title: tune.url for tune in tunes} == LINKED_TITLES
    assert [tune.not_imported for tune in tunes] == [[]] * len(LINKED_TITLES)


@pytest.mark.parametrize("empty_part", ["Tune 0000", "Tune 0100", "Tune 0199"])
@pytest.mark.parametrize("pasted", LINKED_LISTS.values(), ids=LINKED_LISTS)
async def test_the_links_of_a_part_with_no_tunes_go_to_no_other_tune(
    pasted: str, empty_part: str
) -> None:
    server = _PartsServer()
    server.release.set()

    async def respond(request: httpx2.Request) -> httpx2.Response:
        if empty_part in _pasted(request):
            return _streamed(_answer(_tunes()))
        return await server.respond(request)

    tunes = await _reader(respond).read_text(pasted)

    assert 0 < len(tunes) < len(LINKED_TITLES)
    assert [tune.title for tune in tunes if tune.url not in {None, LINKED_TITLES[tune.title]}] == []
    # No link of the text is lost with no sign.
    shown = {tune.url for tune in tunes}
    shown |= {note.removeprefix("Link ") for tune in tunes for note in tune.not_imported}
    assert shown >= set(LINKED_TITLES.values())


async def test_a_long_text_is_read_in_parts_with_a_limit_at_once_and_one_log(caplog) -> None:
    server = _PartsServer()
    reader = _reader(server.respond)

    with caplog.at_level(logging.INFO, logger="crosstune.imports.reader"):
        read = asyncio.create_task(reader.read_text(LONG_TEXT))
        async with asyncio.timeout(5):
            while server.running < 6:  # noqa: ASYNC110 -- the fake server has no other signal
                await asyncio.sleep(0.01)
        await asyncio.sleep(0.05)
        server.release.set()
        tunes = await read

    assert server.peak == 6
    assert [tune.title for tune in tunes] == [f"Tune {number:04}" for number in range(2500)]
    [logged] = [r for r in caplog.records if r.name == "crosstune.imports.reader"]
    parts = len(server.asked)
    assert parts > 6
    assert (vars(logged)["part_count"], vars(logged)["tunes"]) == (parts, 2500)
    assert (vars(logged)["input_tokens"], vars(logged)["output_tokens"]) == (11 * parts, 7 * parts)
    # Every part but the first starts below the heading.
    assert ["Key of D" in asked.split("<pasted_list>")[0] for asked in server.asked[1:]] == [
        True
    ] * (parts - 1)


async def test_parts_that_answer_out_of_order_keep_the_order_of_the_text() -> None:
    server = _PartsServer()
    server.release.set()
    first_may_answer = asyncio.Event()

    async def respond(request: httpx2.Request) -> httpx2.Response:
        if "Tune 0000" in _pasted(request):
            await first_may_answer.wait()
        elif "Tune 2499" in _pasted(request):
            first_may_answer.set()
        return await server.respond(request)

    async with asyncio.timeout(5):
        tunes = await _reader(respond).read_text(LONG_TEXT)

    assert [tune.title for tune in tunes] == [f"Tune {number:04}" for number in range(2500)]


@pytest.mark.parametrize("stopped", ["failed", "cancelled", "timed_out"])
async def test_a_long_read_that_stops_stops_every_part(stopped) -> None:
    server = _PartsServer()
    all_running = asyncio.Event()

    async def respond(request: httpx2.Request) -> httpx2.Response:
        if server.running == 5:
            all_running.set()
            if stopped == "failed":
                return _error(529, "overloaded_error")
        return await server.respond(request)

    timeout_seconds = 0.2 if stopped == "timed_out" else 30.0
    read = asyncio.create_task(
        _reader(respond, timeout_seconds=timeout_seconds).read_text(LONG_TEXT)
    )
    async with asyncio.timeout(5):
        await all_running.wait()
        if stopped == "cancelled":
            read.cancel()
        with pytest.raises((ReadFailedError, asyncio.CancelledError)) as raised:
            await read

    # A plain failure, never a group, so the read is given back by the usual rule.
    if stopped == "cancelled":
        assert raised.type is asyncio.CancelledError
    else:
        assert isinstance(raised.value, ReadFailedError)
        assert raised.value.reason == ("unavailable" if stopped == "failed" else "timed_out")
    assert server.running == 0
    # The parts that waited for their turn were never sent.
    assert len(server.asked) <= 6


async def test_the_first_part_that_failed_gives_the_reason() -> None:
    others_running = asyncio.Event()

    async def respond(request: httpx2.Request) -> httpx2.Response:
        if "Tune 0000" not in _pasted(request):
            await others_running.wait()
            return _streamed(_answer(FOUND, "refusal"))
        others_running.set()
        try:
            await asyncio.Event().wait()
        except asyncio.CancelledError:
            # A part that is told to stop can fail in a way of its own.
            msg = "connection lost"
            raise httpx2.ReadError(msg) from None
        raise AssertionError

    async with asyncio.timeout(5):
        with pytest.raises(ReadFailedError) as failed:
            await _reader(respond).read_text(LONG_TEXT)

    assert failed.value.reason == "refused"


PRIVATE = "privatewords"


@pytest.mark.parametrize(
    ("respond", "level", "http_status", "error_type"),
    [
        pytest.param(
            lambda _: _streamed(_answer(_tunes(TEXT_FIELDS | {"title": PRIVATE, "key": PRIVATE}))),
            logging.INFO,
            None,
            None,
            id="answer",
        ),
        pytest.param(
            lambda _: _streamed(_answer(PRIVATE)),
            logging.INFO,
            None,
            "ValidationError",
            id="answer-not-json",
        ),
        pytest.param(
            lambda _: _streamed(_answer(_tunes({"title": PRIVATE}))),
            logging.INFO,
            None,
            "ValidationError",
            id="answer-incomplete",
        ),
        pytest.param(
            lambda _: _streamed(f"event: message_start\ndata: {PRIVATE}\n\n".encode()),
            logging.INFO,
            None,
            "JSONDecodeError",
            id="broken-stream",
        ),
        pytest.param(
            lambda _: httpx2.Response(401, json={"error": {"message": PRIVATE}}),
            logging.ERROR,
            401,
            "AuthenticationError",
            id="our-setup",
        ),
        pytest.param(
            lambda _: httpx2.Response(529, json={"error": {"message": PRIVATE}}),
            logging.INFO,
            529,
            "OverloadedError",
            id="overloaded",
        ),
    ],
)
async def test_no_content_in_logs_or_errors(
    caplog, respond, level, http_status, error_type
) -> None:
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
        "error_type",
        "http_status",
        "input_tokens",
        "output_tokens",
        "stop_reason",
        "tunes",
        "part_count",
    }
    assert (logged.levelno, vars(logged)["http_status"]) == (level, http_status)
    assert vars(logged)["error_type"] == error_type


async def test_a_fault_of_our_own_is_named_in_the_log(caplog, mocker) -> None:
    mocker.patch("crosstune.imports.reader._found_tunes", side_effect=KeyError(PRIVATE))
    reader = _reader(lambda _: _streamed(_answer(FOUND)))

    with caplog.at_level(logging.INFO), pytest.raises(KeyError):
        await reader.read_text(PRIVATE)

    [logged] = [r for r in caplog.records if r.name == "crosstune.imports.reader"]
    assert vars(logged)["error_type"] == "KeyError"
    assert PRIVATE not in str(vars(logged))


class _RecordedSpan(trace.NonRecordingSpan):
    """A span that keeps what is put on it, since the API package alone records nothing."""

    def __init__(self, kept: list[object]) -> None:
        super().__init__(trace.INVALID_SPAN_CONTEXT)
        self._kept = kept

    def is_recording(self) -> bool:
        return True

    def set_attribute(self, key: str, value: object) -> None:
        self._kept.append((key, value))

    def set_attributes(self, attributes: object) -> None:
        self._kept.append(attributes)

    def add_event(self, *args: object, **kwargs: object) -> None:
        self._kept.append((args, kwargs))


async def test_no_content_in_spans_when_the_environment_asks_for_it(monkeypatch, mocker) -> None:
    monkeypatch.setenv("ANTHROPIC_OPEN_TELEMETRY_TRACES_CONTENT_MODE", "content")
    kept: list[object] = []

    def start_span(*args: object, **kwargs: object) -> _RecordedSpan:
        kept.append((args, kwargs))
        return _RecordedSpan(kept)

    tracer = mocker.Mock(spec=trace.Tracer, start_span=start_span)
    mocker.patch("opentelemetry.trace.get_tracer", return_value=tracer)
    reader = _reader(lambda _: _streamed(_answer(_tunes(TEXT_FIELDS | {"title": PRIVATE}))))

    await reader.read_text(PRIVATE)

    assert PRIVATE not in str(kept)


async def test_without_a_key_there_is_no_reader() -> None:
    assert make_tune_reader(Settings(anthropic_api_key="")) is None

    reader = make_tune_reader(Settings(anthropic_api_key="test-key"))
    assert reader is not None
    await reader.aclose()
