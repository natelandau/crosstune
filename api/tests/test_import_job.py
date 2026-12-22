"""The import job: fetching a Slippery-Hill recording's audio into the bucket."""

from __future__ import annotations

import asyncio
import time
import uuid
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING, BinaryIO

import httpx2
import pytest
from sqlalchemy import func, select

from crosstune.db.base import new_uuid7, utc_now
from crosstune.db.engine import make_sessionmaker
from crosstune.db.locks import advisory_lock_key
from crosstune.jobs import importer as importer_module
from crosstune.jobs.attempt import MAX_ATTEMPTS
from crosstune.jobs.handlers.imports import (
    NOTES_COLLECTION_LABEL,
    NOTES_RELEASE_LABEL,
)
from crosstune.jobs.runner import JobRunner
from crosstune.links.slippery_hill import UPLOAD_FIELD
from crosstune.models import Job, Recording, User
from crosstune.storage.store import upload_key
from crosstune.vocabulary import LIMITS, MAX_NAMES, SLIPPERY_HILL_SOURCE_NAME, JobKind
from tests.fakes import FakeObjectStore
from tests.helpers import push, recording, slippery_hill_field, uid
from tests.shared_cases import FIXTURES_ROOT
from tests.test_jobs import add_recording, grant_premium, make_user

if TYPE_CHECKING:
    from collections.abc import AsyncIterator
    from pathlib import Path

    from sqlalchemy.ext.asyncio import AsyncSession

    from crosstune.config import Settings
    from tests.conftest import MockHttp

pytestmark = pytest.mark.anyio

PAGE = "https://www.slippery-hill.com/content/bear-creek-sally-goodin"
FILE = "https://www.slippery-hill.com/system/files/recordings/bearcreeksallygoodin_bobholt.mp3"
PAGE_HTML = (FIXTURES_ROOT / "link-metadata" / "pages" / "bear-creek-sally-goodin.html").read_text()
AUDIO = b"ID3" + b"\x00" * 2048


def page_with(**fields: str) -> str:
    """The saved page with more details, each named as its class is, less the `field-r-`."""
    extra = "".join(
        slippery_hill_field(f"field-r-{name.replace('_', '-')}", text)
        for name, text in fields.items()
    )
    return PAGE_HTML + extra


@pytest.fixture
def importer(
    engine, tmp_path, mock_http: MockHttp, settings: Settings
) -> tuple[JobRunner, FakeObjectStore]:
    store = FakeObjectStore()
    runner = JobRunner(
        make_sessionmaker(engine),
        store,
        work_root=tmp_path,
        http_client=mock_http.client(),
        settings=settings,
    )
    return runner, store


async def seed_import(session: AsyncSession, user: User | None = None) -> Recording:
    user = user or await make_user(session)
    # One stamp, as a client creates a row, so the import reads as untouched.
    now = utc_now()
    rec = Recording(
        id=new_uuid7(),
        user_id=user.id,
        source="import",
        origin="slippery_hill",
        origin_url=PAGE,
        added_at=now,
        created_at=now,
        updated_at=now,
        state="processing",
    )
    session.add(rec)
    await session.flush()
    session.add(Job(recording_id=rec.id, user_id=user.id, kind=JobKind.IMPORT.value))
    await session.commit()
    return rec


async def _job(session: AsyncSession, rec: Recording, kind: JobKind) -> Job | None:
    return await session.scalar(
        select(Job)
        .where(Job.recording_id == rec.id, Job.kind == kind.value)
        .execution_options(populate_existing=True)
    )


@pytest.mark.parametrize("plan", ["free", "premium"])
async def test_import_fetches_the_file_and_queues_a_transcode(
    engine, tmp_path, verify_session, mock_http: MockHttp, settings: Settings, plan: str
) -> None:
    # The other plan's quota has no room, so the import fits only under the account's own.
    other_quota = {"free": "premium_quota_bytes", "premium": "free_quota_bytes"}[plan]
    store = FakeObjectStore()
    runner = JobRunner(
        make_sessionmaker(engine),
        store,
        work_root=tmp_path,
        http_client=mock_http.client(),
        settings=settings.model_copy(update={other_quota: 0}),
    )
    user = await make_user(verify_session)
    if plan == "premium":
        await grant_premium(verify_session, user.id)
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session, user)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert store.get_bytes(upload_key(rec.user_id, rec.id)) == AUDIO
    assert rec.state == "uploaded"
    assert rec.playback_bytes == len(AUDIO)
    assert rec.error is None
    assert await _job(verify_session, rec, JobKind.TRANSCODE) is not None
    assert await _job(verify_session, rec, JobKind.IMPORT) is None


async def test_import_fetches_an_upload_field_file_with_a_long_path(
    importer, verify_session, mock_http: MockHttp
) -> None:
    """A path longer than a stored link ref still names the file to fetch."""
    runner, store = importer
    long_path = f"recordings/{'a' * 200}.mp3"
    html = (
        '<html><body><audio src="/system/files/recordings/other.mp3"></audio>'
        f'<div class="{UPLOAD_FIELD}"><audio src="/system/files/{long_path}"></audio></div>'
        "</body></html>"
    )
    mock_http.add(PAGE, httpx2.Response(200, text=html))
    mock_http.add(
        f"https://www.slippery-hill.com/system/files/{long_path}",
        httpx2.Response(200, content=AUDIO),
    )
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert (rec.state, rec.error) == ("uploaded", None)
    assert store.get_bytes(upload_key(rec.user_id, rec.id)) == AUDIO
    assert not any("other.mp3" in str(call.url) for call in mock_http.calls)


async def test_import_reads_a_bare_host_page_from_the_canonical_host(
    importer, verify_session, mock_http: MockHttp
) -> None:
    """A page address that does not canonicalize keeps its path but moves to the www host."""
    runner, store = importer
    mock_http.add("https://www.slippery-hill.com/node/42", httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)
    rec.origin_url = "http://slippery-hill.com/node/42"
    await verify_session.commit()

    await runner.run_once()

    await verify_session.refresh(rec)
    assert (rec.state, rec.error) == ("uploaded", None)
    assert store.get_bytes(upload_key(rec.user_id, rec.id)) == AUDIO


async def test_import_without_audio_fails_at_once(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, store = importer
    mock_http.add(PAGE, httpx2.Response(200, text="<html><body>No audio</body></html>"))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "failed"
    assert rec.error == "Couldn't find the audio on Slippery-Hill"
    assert await _job(verify_session, rec, JobKind.IMPORT) is None
    assert store.keys() == []


async def test_import_over_the_file_cap_fails_and_stores_nothing(
    engine, tmp_path, verify_session, mock_http: MockHttp, settings: Settings
) -> None:
    store = FakeObjectStore()
    runner = JobRunner(
        make_sessionmaker(engine),
        store,
        work_root=tmp_path,
        http_client=mock_http.client(),
        settings=settings.model_copy(update={"recording_max_file_bytes": 1024}),
    )
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "failed"
    assert rec.error == "File too large"
    assert store.keys() == []
    assert await _job(verify_session, rec, JobKind.IMPORT) is None


async def test_import_over_quota_fails(
    engine, tmp_path, verify_session, mock_http: MockHttp, settings: Settings
) -> None:
    store = FakeObjectStore()
    runner = JobRunner(
        make_sessionmaker(engine),
        store,
        work_root=tmp_path,
        http_client=mock_http.client(),
        settings=settings.model_copy(update={"free_quota_bytes": 4096}),
    )
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    user = await make_user(verify_session)
    await add_recording(verify_session, user, "ready", playback_bytes=4096 - len(AUDIO) + 1)
    rec = await seed_import(verify_session, user)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "failed"
    assert rec.error == "Storage quota exceeded"
    assert store.keys() == []
    assert await _job(verify_session, rec, JobKind.IMPORT) is None


def _quota_runner(
    engine, tmp_path, mock_http: MockHttp, settings: Settings, quota: int
) -> tuple[JobRunner, FakeObjectStore]:
    store = FakeObjectStore()
    runner = JobRunner(
        make_sessionmaker(engine),
        store,
        work_root=tmp_path,
        http_client=mock_http.client(),
        settings=settings.model_copy(update={"free_quota_bytes": quota}),
    )
    return runner, store


async def test_import_for_an_account_with_no_room_fails_without_fetching(
    engine, tmp_path, verify_session, mock_http: MockHttp, settings: Settings
) -> None:
    runner, store = _quota_runner(engine, tmp_path, mock_http, settings, quota=4096)
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    user = await make_user(verify_session)
    await add_recording(verify_session, user, "ready", playback_bytes=4096)
    rec = await seed_import(verify_session, user)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert (rec.state, rec.error) == ("failed", "Storage quota exceeded")
    assert [call for call in mock_http.calls if "slippery-hill" in str(call.url)] == []
    assert store.uploaded == []


async def test_import_larger_than_the_room_left_stops_before_the_upload(
    engine, tmp_path, verify_session, mock_http: MockHttp, settings: Settings
) -> None:
    runner, store = _quota_runner(engine, tmp_path, mock_http, settings, quota=4096)
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    user = await make_user(verify_session)
    await add_recording(verify_session, user, "ready", playback_bytes=4096 - 100)
    rec = await seed_import(verify_session, user)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert (rec.state, rec.error) == ("failed", "Storage quota exceeded")
    assert store.uploaded == []


async def test_import_past_both_the_room_and_the_file_cap_says_the_file_is_too_large(
    engine, tmp_path, verify_session, mock_http: MockHttp, settings: Settings
) -> None:
    store = FakeObjectStore()
    runner = JobRunner(
        make_sessionmaker(engine),
        store,
        work_root=tmp_path,
        http_client=mock_http.client(),
        settings=settings.model_copy(
            update={"free_quota_bytes": 4096, "recording_max_file_bytes": 1024}
        ),
    )
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    user = await make_user(verify_session)
    await add_recording(verify_session, user, "ready", playback_bytes=4096 - 100)
    rec = await seed_import(verify_session, user)

    await runner.run_once()

    await verify_session.refresh(rec)
    # Freeing space would not let a file over the cap in, so the cap is the reason given.
    assert (rec.state, rec.error) == ("failed", "File too large")
    assert store.uploaded == []


async def test_import_refuses_a_redirect_off_the_host(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, store = importer
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(302, headers={"Location": "https://example.com/x.mp3"}))
    mock_http.add("https://example.com/", httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "failed"
    assert rec.error == "Couldn't find the audio on Slippery-Hill"
    assert store.keys() == []
    assert not [call for call in mock_http.calls if call.url.host == "example.com"]


async def test_import_follows_a_redirect_on_the_host(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, store = importer
    moved = "https://www.slippery-hill.com/system/files/recordings/moved.mp3"
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(302, headers={"Location": moved}))
    mock_http.add(moved, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert store.get_bytes(upload_key(rec.user_id, rec.id)) == AUDIO


async def test_import_network_failure_retries_then_fails(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, store = importer
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(503))
    rec = await seed_import(verify_session)

    for attempt in range(1, MAX_ATTEMPTS + 1):
        job = await _job(verify_session, rec, JobKind.IMPORT)
        assert job is not None
        job.locked_until = None
        await verify_session.commit()
        await runner.run_once()
        await verify_session.refresh(rec)
        if attempt < MAX_ATTEMPTS:
            # A retry still waits on the import, so the row never claims an upload it lacks.
            assert rec.state == "processing"

    assert rec.state == "failed"
    assert rec.error == "Couldn't reach Slippery-Hill"
    assert store.keys() == []
    assert await _job(verify_session, rec, JobKind.IMPORT) is None


async def test_import_of_a_page_that_cannot_be_reached_retries(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, store = importer
    mock_http.add(PAGE, httpx2.Response(503))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    job = await _job(verify_session, rec, JobKind.IMPORT)
    assert job is not None
    assert job.attempts == 1
    assert rec.state == "processing"
    assert store.keys() == []


async def _chunks(data: bytes, *, then_wait: asyncio.Event | None = None) -> AsyncIterator[bytes]:
    """A response body with no Content-Length, so the cap is enforced while streaming."""
    for start in range(0, len(data), 512):
        yield data[start : start + 512]
    if then_wait is not None:
        await then_wait.wait()


async def test_import_over_the_cap_while_streaming_leaves_no_scratch_file(
    engine, tmp_path, verify_session, mock_http: MockHttp, settings: Settings
) -> None:
    store = FakeObjectStore()
    work_root = tmp_path / "work"
    work_root.mkdir()
    runner = JobRunner(
        make_sessionmaker(engine),
        store,
        work_root=work_root,
        http_client=mock_http.client(),
        settings=settings.model_copy(update={"recording_max_file_bytes": 1024}),
    )
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=_chunks(AUDIO)))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.error == "File too large"
    assert store.keys() == []
    assert list(work_root.iterdir()) == []


@pytest.mark.parametrize("status", [404, 410])
async def test_import_of_a_missing_file_fails_at_once(
    importer, verify_session, mock_http: MockHttp, status: int
) -> None:
    runner, store = importer
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(status))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "failed"
    assert rec.error == "Couldn't find the audio on Slippery-Hill"
    assert await _job(verify_session, rec, JobKind.IMPORT) is None
    assert store.keys() == []


async def test_import_refuses_a_redirect_to_another_port(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, store = importer
    elsewhere = "https://www.slippery-hill.com:8443/system/files/recordings/x.mp3"
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(302, headers={"Location": elsewhere}))
    mock_http.add(elsewhere, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "failed"
    assert rec.error == "Couldn't find the audio on Slippery-Hill"
    assert store.keys() == []
    assert not [call for call in mock_http.calls if call.url.port == 8443]


async def test_import_that_outlasts_the_download_limit_retries(
    importer, verify_session, mock_http: MockHttp, monkeypatch: pytest.MonkeyPatch
) -> None:
    runner, store = importer
    monkeypatch.setattr(importer_module, "DOWNLOAD_TIMEOUT_SECONDS", 0.01)
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=_chunks(AUDIO, then_wait=asyncio.Event())))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    job = await _job(verify_session, rec, JobKind.IMPORT)
    assert job is not None
    assert job.attempts == 1
    assert rec.state == "processing"
    assert store.keys() == []


async def test_import_cut_off_while_opening_its_file_closes_it(
    importer, verify_session, mock_http: MockHttp, monkeypatch: pytest.MonkeyPatch
) -> None:
    runner, _ = importer
    opened: list[tuple[Path, BinaryIO]] = []
    open_for_write = importer_module._open_for_write

    def slow_open(path: Path) -> BinaryIO:
        time.sleep(0.2)
        file = open_for_write(path)
        opened.append((path, file))
        return file

    monkeypatch.setattr(importer_module, "DOWNLOAD_TIMEOUT_SECONDS", 0.05)
    monkeypatch.setattr(importer_module, "_open_for_write", slow_open)
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=_chunks(AUDIO)))
    rec = await seed_import(verify_session)

    await runner.run_once()

    job = await _job(verify_session, rec, JobKind.IMPORT)
    assert job is not None
    assert job.attempts == 1
    [(path, file)] = opened
    assert file.closed
    assert not path.exists()


class _GatedStore(FakeObjectStore):
    """A store whose upload waits for the test, so it can look while the upload runs."""

    def __init__(self) -> None:
        super().__init__()
        self.uploading = asyncio.Event()
        self.release = asyncio.Event()

    async def upload(self, path: Path, key: str, content_type: str) -> int:
        self.uploading.set()
        await self.release.wait()
        return await super().upload(path, key, content_type)


async def test_import_does_not_hold_the_user_lock_while_uploading(
    engine, tmp_path, verify_session, mock_http: MockHttp, settings: Settings
) -> None:
    store = _GatedStore()
    runner = JobRunner(
        make_sessionmaker(engine),
        store,
        work_root=tmp_path,
        http_client=mock_http.client(),
        settings=settings,
    )
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    task = asyncio.create_task(runner.run_once())
    try:
        await store.uploading.wait()
        async with make_sessionmaker(engine)() as other, other.begin():
            # The try-lock answers at once, so a held lock fails the test instead of hanging it.
            acquired = await other.scalar(
                select(func.pg_try_advisory_xact_lock(advisory_lock_key(rec.user_id)))
            )
        assert acquired is True
    finally:
        store.release.set()
        await task

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"


async def test_import_of_a_recording_deleted_during_the_upload_keeps_nothing(
    engine, tmp_path, verify_session, mock_http: MockHttp, settings: Settings
) -> None:
    store = _GatedStore()
    runner = JobRunner(
        make_sessionmaker(engine),
        store,
        work_root=tmp_path,
        http_client=mock_http.client(),
        settings=settings,
    )
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    async def run_the_job_alone() -> None:
        # Claimed and run directly, so the purge sweep in run_once can't be what removes it.
        job = await runner._claim()
        assert job is not None
        await runner._run_job(job)

    task = asyncio.create_task(run_the_job_alone())
    try:
        await store.uploading.wait()
        rec.deleted_at = utc_now()
        await verify_session.commit()
    finally:
        store.release.set()
        await task

    assert store.keys() == []
    assert await _job(verify_session, rec, JobKind.IMPORT) is None


async def test_import_dates_the_recording_from_the_page_year(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)
    seq_before = rec.server_seq
    updated_before = rec.updated_at

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert (rec.recorded_at, rec.recorded_precision) == (datetime(1997, 1, 1, tzinfo=UTC), "year")
    assert rec.server_seq > seq_before
    assert rec.updated_at == updated_before


async def test_import_splits_the_artist_into_players(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    html = PAGE_HTML.replace("Bob Holt", "Tommy Jarrell and Fred Cockerham")
    mock_http.add(PAGE, httpx2.Response(200, text=html))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert rec.player_names == ["Tommy Jarrell", "Fred Cockerham"]
    assert rec.players == "Tommy Jarrell, Fred Cockerham"


@pytest.mark.parametrize(
    ("played_by", "artist", "expected"),
    [
        ("Ann Lee, Bo Ray &amp; Cy Dow", "Barn Band", ["Ann Lee", "Bo Ray", "Cy Dow"]),
        ("Ann Lee with the Barn Band", "Ann Lee", ["Ann Lee"]),
        ("Ann Lee with Bo Ray, and Cy Dow", "Barn Band", ["Ann Lee", "Bo Ray", "Cy Dow"]),
        ("Ann Lee with probably Bo Ray, piano", "Ann Lee", ["Ann Lee"]),
        ("Ann Lee and His Barn Band", "Ann Lee", ["Ann Lee"]),
        ("Ann Lee", "", ["Ann Lee"]),
        ("Ann Lee with probably Bo Ray, piano", "", ["Ann Lee"]),
        ("The Barn Band", "", ["The Barn Band"]),
    ],
    ids=[
        "several-names",
        "one-name",
        "names-after-with",
        "instrument",
        "band-phrase",
        "no-artist",
        "instrument-no-artist",
        "band-no-artist",
    ],
)
async def test_import_prefers_played_by_when_it_names_several_people(
    importer, verify_session, mock_http: MockHttp, played_by: str, artist: str, expected: list[str]
) -> None:
    runner, _ = importer
    html = page_with(played_by=played_by).replace("Bob Holt", artist)
    mock_http.add(PAGE, httpx2.Response(200, text=html))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.player_names == expected


@pytest.mark.parametrize(
    ("fields", "key", "tunings", "notes"),
    [
        (
            {
                "key": "A minor",
                "collections_reference": "Milliner-Koken",
                "media_source": "Brunswick 556",
                "tuning": "GDAD",
            },
            ("A", "minor"),
            {"violin": {"tuning": "GDAD"}},
            f"{NOTES_RELEASE_LABEL}: Brunswick 556\n{NOTES_COLLECTION_LABEL}: Milliner-Koken",
        ),
        ({"tuning": "AEAE"}, (None, None), {"violin": {"tuning": "Cross A (AEAE)"}}, None),
        ({}, (None, None), {}, None),
    ],
    ids=["every-detail", "a-named-tuning", "no-details"],
)
async def test_import_fills_key_and_notes(
    importer,
    verify_session,
    mock_http: MockHttp,
    fields: dict[str, str],
    key: tuple[str | None, str | None],
    tunings: dict,
    notes: str | None,
) -> None:
    runner, _ = importer
    mock_http.add(PAGE, httpx2.Response(200, text=page_with(**fields)))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert (rec.key, rec.mode) == key
    assert rec.tunings == tunings
    assert rec.notes == notes


async def test_import_clips_notes_to_their_limit(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    limit = LIMITS["recordings"]["notes"]
    mock_http.add(PAGE, httpx2.Response(200, text=page_with(media_source="x" * limit)))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert rec.notes is not None
    assert len(rec.notes) == limit


_BANJO = {"five_string_banjo": {"tuning": "gDGBD"}}


@pytest.mark.parametrize(
    ("user_values", "tunings_after", "edited_after"),
    [
        (
            {"key": "D", "mode": None, "notes": "Mine", "tunings": {"violin": {"tuning": "AEAE"}}},
            {"violin": {"tuning": "AEAE"}},
            timedelta(0),
        ),
        (
            {"key": None, "mode": "minor", "notes": "Mine", "tunings": _BANJO},
            {**_BANJO, "violin": {"tuning": "GDAD"}},
            timedelta(0),
        ),
        ({"key": None, "mode": None, "notes": None, "tunings": {}}, {}, timedelta(seconds=5)),
    ],
    ids=["set", "only-a-mode-and-another-instrument-set", "cleared"],
)
async def test_import_keeps_a_key_notes_and_tunings_the_user_set_or_cleared(
    importer,
    verify_session,
    mock_http: MockHttp,
    user_values: dict,
    tunings_after: dict,
    edited_after: timedelta,
) -> None:
    runner, _ = importer
    html = page_with(key="A minor", tuning="GDAD")
    mock_http.add(PAGE, httpx2.Response(200, text=html))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)
    for column, value in user_values.items():
        setattr(rec, column, value)
    rec.updated_at = rec.created_at + edited_after
    await verify_session.commit()

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    expected = {**user_values, "tunings": tunings_after}
    assert {column: getattr(rec, column) for column in expected} == expected


async def test_import_keeps_players_set_while_downloading(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)
    rec.players = "My band"
    rec.player_names = ["My band"]
    await verify_session.commit()

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert rec.player_names == ["My band"]
    assert rec.players == "My band"


async def test_import_caps_the_names_at_fifty_and_fits_each_to_its_limit(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    name_limit = LIMITS["recordings"]["player_names"]
    names = [f"{index:02}" + "x" * (name_limit - 2) for index in range(MAX_NAMES + 5)]
    html = PAGE_HTML.replace("Bob Holt", ", ".join(names))
    mock_http.add(PAGE, httpx2.Response(200, text=html))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.player_names == names[:MAX_NAMES]
    # Each name fills the text limit, so only the first fits the older text column.
    assert rec.players == names[0]


async def test_import_clips_a_long_name_without_splitting_a_character(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    limit = LIMITS["recordings"]["player_names"]
    # The accent lands one past the limit, so a plain slice would strand its base.
    artist = "x" * (limit - 1) + "e\u0301 band"
    html = PAGE_HTML.replace("Bob Holt", f"{artist}, Ann")
    mock_http.add(PAGE, httpx2.Response(200, text=html))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.player_names == ["x" * (limit - 1), "Ann"]


async def test_import_leaves_players_alone_without_an_artist(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    html = PAGE_HTML.replace("field--name-field-r-source ", "field--name-field-r-other ")
    mock_http.add(PAGE, httpx2.Response(200, text=html))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)
    # Text with no list, as a row older than name lists holds it.
    rec.players = "My band"
    await verify_session.commit()

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert rec.player_names == []
    assert rec.players == "My band"


async def _push_import(
    client: httpx2.AsyncClient, headers: dict[str, str], rec_id: str, at: datetime, **data
) -> None:
    """Push an import with no source, as an older app does, stamped `at` on its clock."""
    [result] = await push(
        client,
        headers,
        recording(
            rec_id,
            at,
            source="import",
            origin="slippery_hill",
            origin_url=PAGE,
            recorded_at=None,
            recorded_precision=None,
            **data,
        ),
    )
    assert result["status"] == "applied"


async def _pushed_import_after_run(
    runner: JobRunner, session: AsyncSession, rec_id: str
) -> Recording:
    await runner.run_once()
    rec = await session.get(Recording, uuid.UUID(rec_id))
    assert rec is not None
    assert rec.state == "uploaded"
    return rec


@pytest.mark.parametrize(
    "clock_ahead", [timedelta(0), timedelta(days=365)], ids=["correct-clock", "fast-clock"]
)
@pytest.mark.usefixtures("fake_runner")
async def test_import_fills_source_and_link(
    importer, client, auth_headers, verify_session, mock_http: MockHttp, clock_ahead: timedelta
) -> None:
    runner, _ = importer
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec_id = uid()
    await _push_import(client, auth_headers("user_a"), rec_id, utc_now() + clock_ahead)

    rec = await _pushed_import_after_run(runner, verify_session, rec_id)

    assert (rec.source_name, rec.source_url) == (SLIPPERY_HILL_SOURCE_NAME, PAGE)


@pytest.mark.usefixtures("fake_runner")
async def test_import_leaves_no_source_on_a_fast_clock_import_edited_during_the_download(
    importer, client, auth_headers, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    headers = auth_headers("user_a")
    rec_id = uid()
    fast_clock = utc_now() + timedelta(days=365)
    await _push_import(client, headers, rec_id, fast_clock)
    await _push_import(client, headers, rec_id, fast_clock + timedelta(seconds=5), label="Renamed")

    rec = await _pushed_import_after_run(runner, verify_session, rec_id)

    assert (rec.source_name, rec.source_url) == (None, None)


@pytest.mark.parametrize(
    "created_source",
    [(SLIPPERY_HILL_SOURCE_NAME, PAGE), (None, None)],
    ids=["cleared-during-the-download", "older-app-edit-during-the-download"],
)
async def test_import_leaves_no_source_on_a_recording_edited_since_its_creation(
    importer, verify_session, mock_http: MockHttp, created_source: tuple[str | None, str | None]
) -> None:
    runner, _ = importer
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)
    rec.source_name, rec.source_url = created_source
    await verify_session.commit()
    rec.source_name = rec.source_url = None
    rec.label = "Renamed"
    rec.updated_at = rec.created_at + timedelta(seconds=5)
    await verify_session.commit()

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert (rec.source_name, rec.source_url) == (None, None)


async def test_import_keeps_a_source_the_user_set(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)
    rec.source_name = "CD"
    rec.source_url = "https://example.com/cd"
    await verify_session.commit()

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.source_name == "CD"
    assert rec.source_url == "https://example.com/cd"


async def test_import_keeps_a_recorded_date_the_user_set(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    mock_http.add(PAGE, httpx2.Response(200, text=PAGE_HTML))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)
    chosen = datetime(1998, 10, 3, tzinfo=UTC)
    rec.recorded_at, rec.recorded_precision = chosen, "day"
    await verify_session.commit()

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert (rec.recorded_at, rec.recorded_precision) == (chosen, "day")


@pytest.mark.parametrize(
    "html",
    [
        (
            '<html><body><audio src="/system/files/recordings/bearcreeksallygoodin_bobholt.mp3">'
            "</audio></body></html>"
        ),
        PAGE_HTML.replace(">1997<", ">19x7<"),
    ],
    ids=["no-year", "malformed-year"],
)
async def test_import_without_a_page_year_leaves_the_date_unknown(
    importer, verify_session, mock_http: MockHttp, html: str
) -> None:
    runner, _ = importer
    mock_http.add(PAGE, httpx2.Response(200, text=html))
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert (rec.recorded_at, rec.recorded_precision) == (None, None)


async def test_import_of_a_file_address_leaves_the_date_unknown(
    importer, verify_session, mock_http: MockHttp
) -> None:
    """A file address names no page, so there is no year to read."""
    runner, _ = importer
    mock_http.add(FILE, httpx2.Response(200, content=AUDIO))
    rec = await seed_import(verify_session)
    rec.origin_url = FILE
    await verify_session.commit()

    await runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert (rec.recorded_at, rec.recorded_precision) == (None, None)


async def test_failed_import_fails_the_pieces_waiting_on_it(
    importer, verify_session, mock_http: MockHttp
) -> None:
    runner, _ = importer
    mock_http.add(PAGE, httpx2.Response(200, text="<html><body>No audio</body></html>"))
    rec = await seed_import(verify_session)
    rec.split_id = new_uuid7()
    rec.split_size = 2
    user = await verify_session.get(User, rec.user_id)
    piece = await add_recording(
        verify_session,
        user,
        "processing",
        split_from_id=rec.id,
        created_by_split_id=rec.split_id,
    )
    await verify_session.commit()

    await runner.run_once()

    await verify_session.refresh(rec)
    await verify_session.refresh(piece)
    assert rec.state == "failed"
    assert (piece.state, piece.error) == ("failed", rec.error)
