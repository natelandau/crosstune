"""The background pass that reads saved Slippery-Hill links' pages for their key and tunings."""

from __future__ import annotations

import asyncio
import logging
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING

import httpx2
import pytest
from sqlalchemy import update
from sqlalchemy.exc import OperationalError

from crosstune.db.base import new_uuid7, utc_now
from crosstune.jobs import schedule
from crosstune.jobs.runner import JobRunner
from crosstune.links import page_fill
from crosstune.links.page_fill import (
    LEASE,
    LINK_PAGE_FILL_RUN,
    READ_EVERY,
    RETRY_AFTER,
    fill_next_page,
)
from crosstune.models import RecordingLink, Tune
from tests.fakes import FakeObjectStore
from tests.helpers import add_user, slippery_hill_field

if TYPE_CHECKING:
    import uuid

    from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

    from crosstune.config import Settings

pytestmark = pytest.mark.anyio

NOW = datetime(2027, 3, 1, 9, 0, tzinfo=UTC)
SAVED_AT = NOW - timedelta(days=30)
PAGE = "https://www.slippery-hill.com/content/june-apple"
AUDIO = "https://www.slippery-hill.com/system/files/recordings/june.mp3"
VIOLIN_AEAE = {"violin": {"tuning": "Cross A (AEAE)"}}


def tune_page(*, key: str | None = "Am", tuning: str | None = "AEAE") -> str:
    """Build a tune page that names `key` and `tuning`, each left out when None."""
    fields = {"tune-title": "June Apple", "key": key, "tuning": tuning}
    return "".join(
        slippery_hill_field(f"field-r-{name}", value)
        for name, value in fields.items()
        if value is not None
    )


class Site:
    """Answer each address as told, and record the requests."""

    def __init__(self, answers: dict[str, httpx2.Response | Exception]) -> None:
        self.answers = answers
        self.calls: list[str | float] = []

    def handler(self, request: httpx2.Request) -> httpx2.Response:
        self.calls.append(str(request.url))
        answer = self.answers[str(request.url)]
        if isinstance(answer, Exception):
            raise answer
        return httpx2.Response(
            answer.status_code, headers=answer.headers, content=answer.content, request=request
        )

    def client(self) -> httpx2.AsyncClient:
        # Follows redirects unless told not to, as the API's own client does.
        return httpx2.AsyncClient(
            transport=httpx2.MockTransport(self.handler), follow_redirects=True
        )


async def add_link(
    session: AsyncSession,
    *,
    url: str = PAGE,
    provider: str = "slippery_hill",
    key: str | None = None,
    mode: str | None = None,
    tunings: dict[str, dict[str, str]] | None = None,
    deleted_at: datetime | None = None,
) -> uuid.UUID:
    """Commit a link on a new account's tune, and return the link's ID."""
    user_id = await add_user(session)
    tune = Tune(
        id=new_uuid7(),
        owner_user_id=user_id,
        title="June Apple",
        created_at=SAVED_AT,
        updated_at=SAVED_AT,
    )
    session.add(tune)
    await session.flush()
    link = RecordingLink(
        id=new_uuid7(),
        tune_id=tune.id,
        added_by_user_id=user_id,
        url=url,
        provider=provider,
        title="My title",
        key=key,
        mode=mode,
        tunings=tunings or {},
        created_at=SAVED_AT,
        updated_at=SAVED_AT,
        deleted_at=deleted_at,
    )
    session.add(link)
    await session.commit()
    return link.id


async def stored(session: AsyncSession, link_id: uuid.UUID) -> RecordingLink:
    link = await session.get_one(RecordingLink, link_id, populate_existing=True)
    await session.commit()
    return link


async def fill(sessionmaker: async_sessionmaker[AsyncSession], site: Site) -> timedelta:
    async with site.client() as client:
        return await fill_next_page(sessionmaker, client, 5.0, clock=lambda: NOW)


FILLED = ("A", "minor", VIOLIN_AEAE)
EMPTY = (None, None, {})


@pytest.mark.parametrize(
    ("url", "answer", "values", "read", "wait"),
    [
        pytest.param(
            PAGE, httpx2.Response(200, text=tune_page()), FILLED, True, READ_EVERY, id="site-page"
        ),
        pytest.param(PAGE, httpx2.Response(404), EMPTY, True, READ_EVERY, id="not-found"),
        pytest.param(PAGE, httpx2.Response(410), EMPTY, True, READ_EVERY, id="gone"),
        pytest.param(AUDIO, None, EMPTY, True, RETRY_AFTER, id="audio-file"),
        pytest.param(
            "https://www.slippery-hill.com/system/files/june.m4a",
            None,
            EMPTY,
            True,
            RETRY_AFTER,
            id="other-file-type",
        ),
        pytest.param("https://example.com/june", None, EMPTY, True, RETRY_AFTER, id="another-site"),
        pytest.param(
            PAGE,
            httpx2.Response(200, text="<title>Just a moment</title>"),
            EMPTY,
            False,
            RETRY_AFTER,
            id="challenge-page",
        ),
        pytest.param(PAGE, httpx2.Response(403), EMPTY, False, RETRY_AFTER, id="refused"),
        pytest.param(PAGE, httpx2.Response(500), EMPTY, False, RETRY_AFTER, id="server-error"),
        pytest.param(PAGE, httpx2.ReadTimeout("slow"), EMPTY, False, RETRY_AFTER, id="timeout"),
        pytest.param(PAGE, httpx2.ConnectError("down"), EMPTY, False, RETRY_AFTER, id="connection"),
    ],
)
async def test_each_answer_fills_marks_and_waits(
    sessionmaker, verify_session, url, answer, values, read, wait
) -> None:
    link_id = await add_link(verify_session, url=url)
    site = Site({} if answer is None else {url: answer})

    assert await fill(sessionmaker, site) == wait

    link = await stored(verify_session, link_id)
    assert (link.key, link.mode, link.tunings) == values
    assert link.page_read_at == (NOW if read else None)
    assert site.calls == ([] if answer is None else [url])


MOVED = "https://www.slippery-hill.com/content/june-apple-0"
MOVED_AGAIN = "https://www.slippery-hill.com/content/june-apple-1"
MOVED_THRICE = "https://www.slippery-hill.com/content/june-apple-2"


def redirect(location: str) -> httpx2.Response:
    return httpx2.Response(301, headers={"Location": location})


WAIT = READ_EVERY.total_seconds()
FOUND = httpx2.Response(200, text=tune_page())


@pytest.mark.parametrize(
    ("answers", "steps", "values", "read", "wait"),
    [
        pytest.param(
            {PAGE: redirect("/content/june-apple-0"), MOVED: FOUND},
            [PAGE, WAIT, MOVED],
            FILLED,
            True,
            READ_EVERY,
            id="one-hop",
        ),
        pytest.param(
            {PAGE: redirect(MOVED), MOVED: redirect(MOVED_AGAIN), MOVED_AGAIN: FOUND},
            [PAGE, WAIT, MOVED, WAIT, MOVED_AGAIN],
            FILLED,
            True,
            READ_EVERY,
            id="two-hops",
        ),
        pytest.param(
            {PAGE: redirect(MOVED), MOVED: httpx2.Response(404)},
            [PAGE, WAIT, MOVED],
            EMPTY,
            True,
            READ_EVERY,
            id="moved-page-is-gone",
        ),
        pytest.param(
            {
                PAGE: redirect(MOVED),
                MOVED: redirect(MOVED_AGAIN),
                MOVED_AGAIN: redirect(MOVED_THRICE),
                MOVED_THRICE: FOUND,
            },
            [PAGE, WAIT, MOVED, WAIT, MOVED_AGAIN],
            EMPTY,
            False,
            RETRY_AFTER,
            id="too-many-hops",
        ),
        *(
            pytest.param(
                {PAGE: redirect(target), target: FOUND},
                [PAGE],
                EMPTY,
                False,
                RETRY_AFTER,
                id=name,
            )
            for name, target in [
                ("another-site", "https://example.com/june"),
                ("not-https", "http://www.slippery-hill.com/content/june-apple-0"),
                ("another-port", "https://www.slippery-hill.com:8443/content/june-apple-0"),
                ("look-alike-host", "https://www.slippery-hill.com.example.com/june"),
            ]
        ),
    ],
)
async def test_a_redirect_is_followed_at_the_page_pace_and_only_on_the_site(
    sessionmaker, verify_session, answers, steps, values, read, wait
) -> None:
    link_id = await add_link(verify_session)
    site = Site(answers)

    # Waits join the requests, so the order of both is checked.
    async def record_wait(seconds: float) -> None:
        site.calls.append(seconds)

    async with site.client() as client:
        waited = await fill_next_page(
            sessionmaker, client, 5.0, clock=lambda: NOW, sleep=record_wait
        )

    assert waited == wait
    assert site.calls == steps
    link = await stored(verify_session, link_id)
    assert (link.key, link.mode, link.tunings) == values
    assert link.page_read_at == (NOW if read else None)


async def test_one_request_fills_every_account_with_the_address(
    sessionmaker, verify_session
) -> None:
    ids = [await add_link(verify_session), await add_link(verify_session)]
    before = [(await stored(verify_session, link_id)).server_seq for link_id in ids]
    site = Site({PAGE: httpx2.Response(200, text=tune_page())})

    await fill(sessionmaker, site)

    assert site.calls == [PAGE]
    for link_id, server_seq in zip(ids, before, strict=True):
        link = await stored(verify_session, link_id)
        assert (link.key, link.mode, link.tunings) == FILLED
        assert link.server_seq > server_seq
        assert (link.updated_at, link.title) == (SAVED_AT, "My title")


@pytest.mark.parametrize(
    ("kept", "page", "values"),
    [
        pytest.param({}, tune_page(key=None, tuning=None), EMPTY, id="page-says-nothing"),
        pytest.param(
            {"key": "D", "mode": "major"},
            tune_page(),
            ("D", "major", VIOLIN_AEAE),
            id="keeps-key-and-mode",
        ),
        pytest.param(
            {"key": "D"}, tune_page(), ("D", None, VIOLIN_AEAE), id="no-mode-joins-a-kept-key"
        ),
        pytest.param(
            {"mode": "dorian"},
            tune_page(tuning=None),
            (None, "dorian", {}),
            id="keeps-a-lone-mode",
        ),
        pytest.param(
            {"tunings": {"violin": {"tuning": "GDAE"}}},
            tune_page(),
            ("A", "minor", {"violin": {"tuning": "GDAE"}}),
            id="keeps-violin-tuning",
        ),
        pytest.param(
            {"tunings": {"banjo_5": {"tuning": "gDGBD"}}},
            tune_page(),
            ("A", "minor", {"banjo_5": {"tuning": "gDGBD"}, **VIOLIN_AEAE}),
            id="keeps-other-instruments",
        ),
    ],
)
async def test_only_empty_values_are_filled(
    sessionmaker, verify_session, kept, page, values
) -> None:
    link_id = await add_link(verify_session, **kept)
    before = await stored(verify_session, link_id)
    unchanged = (before.key, before.mode, before.tunings)
    server_seq = before.server_seq

    await fill(sessionmaker, Site({PAGE: httpx2.Response(200, text=page)}))

    link = await stored(verify_session, link_id)
    assert (link.key, link.mode, link.tunings) == values
    assert link.page_read_at == NOW
    # A device pulls the link again only when something a client can see changed.
    assert (link.server_seq != server_seq) == (values != unchanged)


@pytest.mark.parametrize(
    ("change", "values", "read_at"),
    [
        pytest.param({"deleted_at": NOW}, EMPTY, None, id="deleted"),
        pytest.param(
            {"key": "D", "mode": "major"}, ("D", "major", VIOLIN_AEAE), NOW, id="given-a-key"
        ),
    ],
)
async def test_a_link_changed_while_its_page_is_fetched_keeps_the_change(
    sessionmaker, verify_session, change, values, read_at
) -> None:
    link_id = await add_link(verify_session)

    async def answer(_request: httpx2.Request) -> httpx2.Response:
        async with sessionmaker() as session, session.begin():
            await session.execute(
                update(RecordingLink).where(RecordingLink.id == link_id).values(**change)
            )
        return httpx2.Response(200, text=tune_page())

    async with httpx2.AsyncClient(transport=httpx2.MockTransport(answer)) as client:
        await fill_next_page(sessionmaker, client, 5.0, clock=lambda: NOW)

    link = await stored(verify_session, link_id)
    assert (link.key, link.mode, link.tunings) == values
    assert link.page_read_at == read_at


@pytest.mark.parametrize(
    "url",
    [
        pytest.param("https://slippery-hill.com/node/12", id="no-www"),
        pytest.param("http://www.slippery-hill.com/node/12", id="not-https"),
        pytest.param("https://www.slippery-hill.com:8443/node/12", id="another-port"),
    ],
)
async def test_a_page_saved_at_another_form_of_the_site_is_read_at_its_own_host(
    sessionmaker, verify_session, url
) -> None:
    link_id = await add_link(verify_session, url=url)
    site = Site({"https://www.slippery-hill.com/node/12": FOUND})

    assert await fill(sessionmaker, site) == READ_EVERY

    assert site.calls == ["https://www.slippery-hill.com/node/12"]
    link = await stored(verify_session, link_id)
    assert (link.key, link.mode, link.tunings) == FILLED
    assert link.page_read_at == NOW


@pytest.mark.parametrize(
    "link",
    [
        pytest.param({"deleted_at": SAVED_AT}, id="deleted"),
        pytest.param({"provider": "youtube"}, id="another-service"),
    ],
)
async def test_other_links_are_never_read(sessionmaker, verify_session, link) -> None:
    link_id = await add_link(verify_session, **link)
    site = Site({})

    assert await fill(sessionmaker, site) == RETRY_AFTER

    assert site.calls == []
    assert (await stored(verify_session, link_id)).page_read_at is None


async def test_addresses_with_no_page_are_all_marked_in_one_call(
    sessionmaker, verify_session
) -> None:
    ids = [
        await add_link(verify_session, url=AUDIO),
        await add_link(verify_session, url="https://example.com/june"),
    ]
    site = Site({})

    assert await fill(sessionmaker, site) == RETRY_AFTER

    assert site.calls == []
    assert [(await stored(verify_session, link_id)).page_read_at for link_id in ids] == [NOW, NOW]


async def test_a_page_that_always_fails_does_not_hold_back_the_rest(
    sessionmaker, verify_session
) -> None:
    broken = "https://www.slippery-hill.com/content/broken"
    await add_link(verify_session, url=broken)
    good = await add_link(verify_session)
    site = Site({broken: httpx2.Response(500), PAGE: httpx2.Response(200, text=tune_page())})

    # The pick is random, so 40 runs miss the good page once in about 10^12.
    for _ in range(40):
        await fill(sessionmaker, site)
        if (await stored(verify_session, good)).page_read_at:
            break

    assert (await stored(verify_session, good)).page_read_at == NOW


def make_runner(
    sessionmaker: async_sessionmaker[AsyncSession],
    settings: Settings,
    client: httpx2.AsyncClient | None,
) -> JobRunner:
    return JobRunner(
        sessionmaker,
        FakeObjectStore(),
        orphan_sweep_seconds=None,
        http_client=client,
        maps=None,
        settings=settings,
    )


async def run_together(*runners: JobRunner) -> None:
    await asyncio.gather(*(runner.run_once() for runner in runners))
    tasks: list[asyncio.Task[None] | None] = [r.link_page_fill.task for r in runners]
    await asyncio.gather(*(task for task in tasks if task is not None))


@pytest.mark.parametrize(
    ("enabled", "has_client"),
    [pytest.param(False, True, id="setting-off"), pytest.param(True, False, id="no-client")],
)
async def test_the_runner_reads_nothing_unless_it_can_and_should(
    sessionmaker, verify_session, settings: Settings, *, enabled: bool, has_client: bool
) -> None:
    link_id = await add_link(verify_session)
    site = Site({PAGE: httpx2.Response(200, text=tune_page())})
    chosen = settings.model_copy(update={"slippery_hill_link_fill": enabled})

    async with site.client() as client:
        runner = make_runner(sessionmaker, chosen, client if has_client else None)
        await run_together(runner)
        assert await runner.next_due() == datetime.max.replace(tzinfo=UTC)

    assert site.calls == []
    assert (await stored(verify_session, link_id)).page_read_at is None


@pytest.mark.parametrize(
    ("answer", "wait"),
    [
        pytest.param(httpx2.Response(200, text=tune_page()), READ_EVERY, id="page-read"),
        pytest.param(httpx2.Response(500), RETRY_AFTER, id="page-failed"),
    ],
)
async def test_two_runners_send_one_request_and_wait_out_the_answer(
    sessionmaker, verify_session, settings: Settings, answer, wait
) -> None:
    await add_link(verify_session)
    await add_link(verify_session, url="https://www.slippery-hill.com/content/other")
    site = Site({PAGE: answer, "https://www.slippery-hill.com/content/other": answer})
    chosen = settings.model_copy(update={"slippery_hill_link_fill": True})

    async with site.client() as client:
        runners = [make_runner(sessionmaker, chosen, client) for _ in range(2)]
        started = utc_now()
        await run_together(*runners)
        finished = utc_now()
        # Neither runs again before the wait is over.
        await run_together(*runners)
        (reader,) = [runner for runner in runners if runner.link_page_fill.task]
        due = await reader.next_due()

    assert len(site.calls) == 1
    async with sessionmaker() as session:
        next_run_at = await schedule.next_run(session, LINK_PAGE_FILL_RUN)
    assert next_run_at is not None
    assert started + wait <= next_run_at <= finished + wait
    assert due == next_run_at


async def test_a_database_error_is_logged_and_the_read_waits_for_the_claim_to_end(
    sessionmaker,
    verify_session,
    settings: Settings,
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> None:
    await add_link(verify_session)
    site = Site({PAGE: httpx2.Response(200, text=tune_page())})
    chosen = settings.model_copy(update={"slippery_hill_link_fill": True})

    async def failing_lock(*_args: object) -> None:
        statement = "select"
        raise OperationalError(statement, {}, ConnectionError())

    monkeypatch.setattr(page_fill, "lock_user", failing_lock)
    async with site.client() as client:
        runner = make_runner(sessionmaker, chosen, client)
        started = utc_now()
        with caplog.at_level(logging.ERROR):
            await run_together(runner)
        finished = utc_now()
        await run_together(runner)

    assert "link page fill failed" in caplog.messages
    assert len(site.calls) == 1
    async with sessionmaker() as session:
        next_run_at = await schedule.next_run(session, LINK_PAGE_FILL_RUN)
    assert next_run_at is not None
    assert started + LEASE <= next_run_at <= finished + LEASE
