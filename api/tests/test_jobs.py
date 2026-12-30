"""The transcode job and the runner around it."""

from __future__ import annotations

import asyncio
import dataclasses
import logging
import re
import uuid
from datetime import UTC, datetime, timedelta
from functools import partial
from typing import TYPE_CHECKING
from unittest.mock import AsyncMock

import pytest
from sqlalchemy import delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from crosstune.billing.grants import grant_comp
from crosstune.db.base import new_uuid7, utc_now
from crosstune.db.engine import make_sessionmaker
from crosstune.files.quota import OVER_QUOTA, slot_for_recording, used_bytes
from crosstune.inactivity.sweep import (
    INACTIVITY_RUN,
    RUN_EVERY,
    claim_inactivity_run,
    next_inactivity_run,
)
from crosstune.jobs import attempt as attempt_module
from crosstune.jobs import audio_rewrite as audio_rewrite_module
from crosstune.jobs import media
from crosstune.jobs import recording_peaks as recording_peaks_module
from crosstune.jobs import reencode as reencode_module
from crosstune.jobs import runner as runner_module
from crosstune.jobs import sweep as sweep_module
from crosstune.jobs import transcode as transcode_module
from crosstune.jobs import trim as trim_module
from crosstune.jobs.attempt import MAX_ATTEMPTS
from crosstune.jobs.handlers import HANDLERS
from crosstune.jobs.handlers import peaks as peaks_handler
from crosstune.jobs.handlers import reencode as reencode_handler
from crosstune.jobs.handlers import transcode as transcode_handler
from crosstune.jobs.handlers import trim as trim_handler
from crosstune.jobs.peaks import decode_peaks
from crosstune.jobs.recording_peaks import build_recording_peaks
from crosstune.jobs.runner import JobRunner
from crosstune.jobs.sweep import ABANDONED_SLOT_GRACE
from crosstune.jobs.transcode import transcode
from crosstune.jobs.trim import trim
from crosstune.models import (
    ImportUse,
    Job,
    JobLastClaim,
    MapsUsage,
    Recording,
    RecordingLoop,
    ScheduledRun,
    UploadSlot,
    User,
)
from crosstune.recordings.service import attach_playback, enqueue_job, ensure_trim_job
from crosstune.recordings.split_rules import latest_split_pieces, split_ready_to_complete
from crosstune.storage.prefixed import PrefixedStore
from crosstune.storage.store import (
    PLAYBACK_MIME,
    new_rev,
    original_key,
    peaks_key,
    playback_key,
    recording_prefix,
    staged_upload_key,
    upload_key,
    upload_revision,
)
from crosstune.vocabulary import (
    SPLIT_FAILED,
    ImportReadKind,
    ImportUseScope,
    JobKind,
    MapsUsageKind,
)
from tests.fake_media import FAKE_SOURCES, probe, read_fake
from tests.fakes import FakeClerkUsers, FakeMailer, FakeObjectStore
from tests.helpers import JOB_SETTINGS

if TYPE_CHECKING:
    from collections.abc import Awaitable, Callable
    from pathlib import Path

    from sqlalchemy import ScalarResult

    from crosstune.config import Settings
    from crosstune.jobs.media import Probe
    from crosstune.storage.store import Revision

pytestmark = pytest.mark.anyio

# A fixed revision for fabricated keys in tests that only care about the recording prefix.
REV = "aaaaaaaa"


async def make_user(session) -> User:
    user = User(id=new_uuid7(), clerk_user_id=f"user_{uuid.uuid4().hex[:8]}")
    session.add(user)
    await session.flush()
    return user


async def grant_premium(session, user_id: uuid.UUID) -> None:
    """Give the user an open-ended comp, for a test that sets the Premium quota or splits."""
    await grant_comp(
        session,
        user_id,
        expires_at=None,
        storage_addon=False,
        granted_by="test",
        reason="test",
        now=utc_now(),
    )


async def add_recording(session, user: User, state: str, **fields) -> Recording:
    rec = Recording(
        id=new_uuid7(),
        user_id=user.id,
        source="upload",
        added_at=utc_now(),
        created_at=utc_now(),
        updated_at=utc_now(),
        state=state,
        **fields,
    )
    session.add(rec)
    await session.flush()
    return rec


async def make_uploaded(
    session, store: FakeObjectStore, user: User, path, content_type: str
) -> Recording:
    # The quota tests set the Premium quota.
    await grant_premium(session, user.id)
    rec = await add_recording(session, user, "uploaded", playback_bytes=path.stat().st_size)
    store.put_bytes(upload_key(user.id, rec.id), path.read_bytes(), content_type)
    return rec


async def drop_mono_job(session, rec: Recording) -> None:
    """Clear the mono job a transcode queues, for a seed that stands for a measured recording."""
    await session.execute(
        delete(Job).where(Job.recording_id == rec.id, Job.kind == JobKind.MONO.value)
    )


async def test_transcode_passes_an_aac_upload_through(session, media_fixtures, tmp_path) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, media_fixtures["m4a"], "audio/mp4")
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    assert rec.state == "ready"
    assert rec.playback_key == playback_key(user.id, rec.id, rec.playback_rev)
    assert rec.playback_mime == "audio/mp4"
    assert rec.playback_bytes == len(store.get_bytes(rec.playback_key))
    assert rec.original_key is None
    assert 1_900 <= rec.duration_ms <= 2_100
    # The upload survives transcode(); the runner deletes it once the row is committed.
    assert sorted(store.keys()) == sorted(
        [rec.playback_key, rec.peaks_key, upload_key(user.id, rec.id)]
    )


async def test_transcode_writes_revisioned_playback(session, fake_media, tmp_path) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, fake_media["m4a"], "audio/mp4")
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    assert re.fullmatch(r"[0-9a-f]{8}", rec.playback_rev)
    assert rec.playback_key == playback_key(user.id, rec.id, rec.playback_rev)
    assert store.get_bytes(rec.playback_key)


async def test_transcode_sets_ranges_and_peaks(session, media_fixtures, tmp_path) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, media_fixtures["m4a"], "audio/mp4")
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    assert rec.playback_start_ms == 0
    assert rec.playback_end_ms == rec.source_duration_ms
    assert re.fullmatch(r"[0-9a-f]{8}", rec.peaks_rev)
    assert rec.peaks_key == peaks_key(user.id, rec.id, rec.peaks_rev)
    points = decode_peaks(store.get_bytes(rec.peaks_key))
    assert 90 <= len(points) <= 110


async def test_transcode_queues_a_mono_measurement(session, fake_media, tmp_path) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, fake_media["m4a"], "audio/mp4")
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    assert (rec.state, rec.is_mono) == ("ready", None)
    jobs = await session.scalars(
        select(Job).where(Job.recording_id == rec.id, Job.kind == JobKind.MONO.value)
    )
    assert len(jobs.all()) == 1


async def test_transcode_keeps_a_stored_mono_flag(session, fake_media, tmp_path) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, fake_media["m4a"], "audio/mp4")
    rec.is_mono = False
    await session.flush()
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    assert rec.is_mono is False
    jobs = await session.scalars(
        select(Job).where(Job.recording_id == rec.id, Job.kind == JobKind.MONO.value)
    )
    assert jobs.all() == []


async def test_transcode_applies_trim_saved_before_upload(
    session, media_fixtures, tmp_path
) -> None:
    """A fixture that needs encoding, so the cut runs on the raw upload, not a full remux."""
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, media_fixtures["wav"], "audio/wav")
    rec.trim_start_ms = 500
    rec.trim_end_ms = 1500
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    assert 970 <= rec.duration_ms <= 1030
    assert (rec.playback_start_ms, rec.playback_end_ms) == (500, 1500)


async def test_transcode_passthrough_trim_keeps_full_original(
    session, media_fixtures, tmp_path
) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, media_fixtures["m4a"], "audio/mp4")
    rec.trim_start_ms = 500
    rec.trim_end_ms = 1500
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    assert rec.original_key is not None
    original_path = tmp_path / "original_check"
    original_path.write_bytes(store.get_bytes(rec.original_key))
    original_info = await probe(original_path)
    assert 1_900 <= original_info.duration_ms <= 2_100
    assert (rec.playback_start_ms, rec.playback_end_ms) == (500, 1500)


async def test_transcode_keeps_an_existing_original_on_a_no_cut_retry(
    session, fake_media, tmp_path
) -> None:
    """A passthrough attempt that no longer needs a cut must not orphan a prior backup."""
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, fake_media["m4a"], "audio/mp4")
    existing = original_key(user.id, rec.id, "audio/mp4")
    store.put_bytes(existing, b"a prior full backup", "audio/mp4")
    rec.original_key = existing
    rec.original_bytes = 20
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    assert rec.original_key == existing
    assert rec.original_bytes == 20
    assert store.get_bytes(existing) == b"a prior full backup"


async def test_one_pending_trim_job(session) -> None:
    user = await make_user(session)
    rec = await add_recording(session, user, "ready")
    first = await enqueue_job(session, rec, JobKind.TRIM)
    second = await enqueue_job(session, rec, JobKind.TRIM)
    assert first is not None
    assert second is None
    rows = list(await session.scalars(select(Job).where(Job.recording_id == rec.id)))
    assert len(rows) == 1


async def test_peaks_job_backfills(session, media_fixtures, tmp_path) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, media_fixtures["m4a"], "audio/mp4")
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    await session.refresh(rec)
    seq_before = rec.server_seq
    rec.peaks_key = None
    rec.peaks_rev = None
    rec.peaks_bytes = None
    await session.flush()
    backfill_dir = tmp_path / "backfill"
    backfill_dir.mkdir()
    await build_recording_peaks(session, store, rec, backfill_dir)
    await session.refresh(rec)
    assert rec.peaks_rev is not None
    assert rec.peaks_key == peaks_key(user.id, rec.id, rec.peaks_rev)
    assert store.get_bytes(rec.peaks_key)
    assert rec.state == "ready"
    assert rec.server_seq > seq_before


async def test_peaks_job_measures_a_recording_with_no_length(session, fake_media, tmp_path) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, fake_media["m4a"], "audio/mp4")
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    await session.refresh(rec)
    rec.duration_ms = None
    rec.source_duration_ms = None
    rec.playback_end_ms = None
    rec.trim_end_ms = 99_000
    await session.flush()
    backfill_dir = tmp_path / "backfill"
    backfill_dir.mkdir()
    await build_recording_peaks(session, store, rec, backfill_dir)
    await session.refresh(rec)
    assert 1_900 <= rec.source_duration_ms <= 2_100
    assert rec.duration_ms == rec.source_duration_ms
    assert (rec.playback_start_ms, rec.playback_end_ms) == (0, rec.source_duration_ms)
    # A trim saved while the length was unknown is clamped to the length now known.
    assert rec.trim_end_ms == rec.source_duration_ms


async def test_peaks_job_keeps_a_known_length(
    session, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, fake_media["m4a"], "audio/mp4")
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    await session.refresh(rec)
    known = (rec.duration_ms, rec.source_duration_ms, rec.playback_start_ms, rec.playback_end_ms)

    probed: list[object] = []

    async def record_probe(path) -> None:
        probed.append(path)

    monkeypatch.setattr(recording_peaks_module, "probe", record_probe)
    backfill_dir = tmp_path / "backfill"
    backfill_dir.mkdir()
    await build_recording_peaks(session, store, rec, backfill_dir)
    await session.refresh(rec)
    assert probed == []
    assert (
        rec.duration_ms,
        rec.source_duration_ms,
        rec.playback_start_ms,
        rec.playback_end_ms,
    ) == known


@pytest.mark.parametrize(
    ("fixture", "content_type", "extension"),
    [("webm", "audio/webm", "webm"), ("wav", "audio/wav", "wav"), ("mp3", "audio/mpeg", "mp3")],
)
async def test_transcode_encodes_and_keeps_the_original(
    session, media_fixtures, tmp_path, fixture: str, content_type: str, extension: str
) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, media_fixtures[fixture], content_type)
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    assert rec.state == "ready"
    assert rec.original_key == original_key(user.id, rec.id, content_type)
    assert rec.original_key.endswith(f".{extension}")
    assert rec.original_bytes == media_fixtures[fixture].stat().st_size
    assert sorted(store.keys()) == sorted(
        [rec.playback_key, rec.peaks_key, rec.original_key, upload_key(user.id, rec.id)]
    )


async def test_transcode_raises_on_junk_and_leaves_the_upload(session, tmp_path) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    junk = tmp_path / "junk"
    junk.write_bytes(b"nope")
    rec = await make_uploaded(session, store, user, junk, "audio/mp4")
    with pytest.raises(Exception, match=r"ffprobe|audio"):
        await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    assert store.keys() == [upload_key(user.id, rec.id)]


class _DeleteFailsStore(FakeObjectStore):
    """An ObjectStore whose delete always fails, to exercise the bounded-leak path."""

    async def delete(self, *keys: str) -> None:
        msg = "delete failed"
        raise RuntimeError(msg)


@pytest.fixture
def runner(engine, tmp_path, settings: Settings) -> tuple[JobRunner, FakeObjectStore]:
    store = FakeObjectStore()
    return JobRunner(make_sessionmaker(engine), store, work_root=tmp_path, settings=settings), store


async def seed(verify_session, store: FakeObjectStore, path, content_type: str) -> Recording:
    user = await make_user(verify_session)
    rec = await make_uploaded(verify_session, store, user, path, content_type)
    verify_session.add(Job(recording_id=rec.id, user_id=user.id))
    await verify_session.commit()
    return rec


async def test_run_once_transcodes_one_job_and_removes_it(
    runner, verify_session, fake_media
) -> None:
    job_runner, store = runner
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    before_seq = rec.server_seq
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.state == "ready"
    assert rec.server_seq > before_seq
    assert upload_key(rec.user_id, rec.id) not in set(store.keys())
    [queued] = await verify_session.scalars(select(Job).where(Job.recording_id == rec.id))
    assert queued.kind == JobKind.MONO.value
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.is_mono is True
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None
    assert await job_runner.run_once() == 0


def _quota_runner(
    engine, tmp_path, settings: Settings, store: FakeObjectStore, quota: int
) -> JobRunner:
    """A runner whose Premium quota is `quota` bytes."""
    return JobRunner(
        make_sessionmaker(engine),
        store,
        work_root=tmp_path,
        settings=settings.model_copy(update={"premium_quota_bytes": quota}),
    )


@pytest.mark.parametrize(
    "upload",
    [("webm", "audio/webm", None), ("m4a", "audio/mp4", (500, 1500))],
    ids=["encode", "passthrough-cut"],
)
async def test_a_transcode_past_the_quota_fails_and_leaves_no_files(
    engine,
    tmp_path,
    settings,
    verify_session,
    media_fixtures,
    upload: tuple[str, str, tuple[int, int] | None],
) -> None:
    """The playback file and original of a low-rate upload outgrow the room the upload had."""
    fixture, content_type, trim_ms = upload
    store = FakeObjectStore()
    rec = await seed(verify_session, store, media_fixtures[fixture], content_type)
    if trim_ms is not None:
        rec.trim_start_ms, rec.trim_end_ms = trim_ms
        await verify_session.commit()
    quota = await used_bytes(verify_session, rec.user_id) + 1000
    job_runner = _quota_runner(engine, tmp_path, settings, store, quota)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.state, rec.error) == ("failed", OVER_QUOTA)
    assert (rec.playback_key, rec.original_key) == (None, None)
    assert await used_bytes(verify_session, rec.user_id) <= quota
    assert store.keys() == [upload_key(rec.user_id, rec.id)]
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None


async def test_a_recording_past_the_length_limit_fails_on_its_first_attempt(
    runner, verify_session, fake_media, monkeypatch
) -> None:
    job_runner, store = runner
    # The fixture is two seconds long, so a one-second limit puts it past the limit.
    monkeypatch.setattr(transcode_module, "MAX_RECORDING_MS", 1000)
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.state, rec.error) == ("failed", transcode_module.RECORDING_TOO_LONG)
    assert rec.playback_key is None
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None


async def test_a_recording_that_understates_its_length_is_refused_by_what_decodes(
    runner, verify_session, fake_media, monkeypatch
) -> None:
    job_runner, store = runner
    monkeypatch.setattr(transcode_module, "MAX_RECORDING_MS", 1000)
    real_probe = transcode_module.probe
    probed: list[Path] = []

    async def understated(path: Path) -> Probe:
        info = await real_probe(path)
        probed.append(path)
        # The upload's own metadata claims half a second; the file decodes for two.
        return dataclasses.replace(info, duration_ms=500) if len(probed) == 1 else info

    monkeypatch.setattr(transcode_module, "probe", understated)
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.state, rec.error) == ("failed", transcode_module.RECORDING_TOO_LONG)
    assert rec.playback_key is None


async def test_run_once_leaves_no_trim_job_after_applying_a_pre_upload_trim(
    runner, verify_session, fake_media
) -> None:
    """transcode() never queues a trim job itself; only the runner's ensure_trim_job call can."""
    job_runner, store = runner
    user = await make_user(verify_session)
    rec = await make_uploaded(verify_session, store, user, fake_media["m4a"], "audio/mp4")
    rec.trim_start_ms = 500
    rec.trim_end_ms = 1500
    verify_session.add(Job(recording_id=rec.id, user_id=user.id))
    await verify_session.commit()
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_start_ms, rec.playback_end_ms) == (500, 1500)
    trims = await verify_session.scalar(
        select(Job).where(Job.recording_id == rec.id, Job.kind == JobKind.TRIM.value)
    )
    assert trims is None


async def test_run_once_preserves_a_trim_pushed_during_the_job(
    runner, verify_session, engine, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A trim saved while the transcode runs must survive the job's own commit."""
    job_runner, store = runner
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    real_build_peaks = transcode_module.build_peaks

    async def push_trim_then_build(source) -> bytes:
        sessionmaker = make_sessionmaker(engine)
        async with sessionmaker() as pusher:
            pushed = await pusher.get(Recording, rec.id)
            pushed.trim_start_ms = 200
            pushed.trim_end_ms = 1800
            await pusher.commit()
        return await real_build_peaks(source)

    monkeypatch.setattr(transcode_module, "build_peaks", push_trim_then_build)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.trim_start_ms, rec.trim_end_ms) == (200, 1800)
    trims = list(
        await verify_session.scalars(
            select(Job).where(Job.recording_id == rec.id, Job.kind == JobKind.TRIM.value)
        )
    )
    assert len(trims) == 1


async def test_run_once_deletes_a_superseded_playback_and_peaks_revision(
    runner, verify_session, fake_media
) -> None:
    """A re-transcode that lands a new revision must not leave the old one behind."""
    job_runner, store = runner
    user = await make_user(verify_session)
    rec = await make_uploaded(verify_session, store, user, fake_media["m4a"], "audio/mp4")
    stale_playback = playback_key(user.id, rec.id, new_rev())
    stale_peaks = peaks_key(user.id, rec.id, new_rev())
    store.put_bytes(stale_playback, b"an old revision", "audio/mp4")
    store.put_bytes(stale_peaks, b"an old peaks file", "application/octet-stream")
    rec.playback_key = stale_playback
    rec.peaks_key = stale_peaks
    verify_session.add(Job(recording_id=rec.id, user_id=user.id))
    await verify_session.commit()
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.playback_key != stale_playback
    assert rec.peaks_key != stale_peaks
    assert stale_playback not in set(store.keys())
    assert stale_peaks not in set(store.keys())
    assert rec.playback_key in set(store.keys())
    assert rec.peaks_key in set(store.keys())


async def test_run_once_survives_a_transcode_failure_after_the_transaction_began(
    runner, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A failure once lock_user has issued SQL must not crash reading expired attributes.

    lock_user runs last, after the playback and peaks objects are already uploaded,
    so this also covers the failure path deleting what this attempt orphaned.
    """
    job_runner, store = runner
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    before_keys = set(store.keys())
    real_lock_user = transcode_module.lock_user
    uploaded: set[str] = set()

    async def lock_then_fail(session, user_id) -> None:
        uploaded.update(set(store.keys()) - before_keys)
        await real_lock_user(session, user_id)
        msg = "boom after the lock"
        raise RuntimeError(msg)

    monkeypatch.setattr(transcode_module, "lock_user", lock_then_fail)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    job = await verify_session.scalar(select(Job).where(Job.recording_id == rec.id))
    assert job is not None
    assert job.attempts == 1
    # The attempt really did upload a playback and a peaks object before failing.
    assert len(uploaded) == 2
    assert not (uploaded & set(store.keys()))


async def test_run_once_leaves_a_recording_ready_when_deleting_the_upload_fails(
    engine, verify_session, fake_media, tmp_path, settings: Settings
) -> None:
    store = _DeleteFailsStore()
    job_runner = JobRunner(make_sessionmaker(engine), store, work_root=tmp_path, settings=settings)
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.state == "ready"
    assert upload_key(rec.user_id, rec.id) in set(store.keys())


async def test_run_once_gives_up_after_max_attempts(
    runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = runner
    junk = tmp_path / "junk"
    junk.write_bytes(b"nope")
    rec = await seed(verify_session, store, junk, "audio/mp4")
    # populate_existing forces each iteration to see the runner's own commits instead of
    # verify_session's identity-mapped copy from the previous fetch.
    stmt = select(Job).where(Job.recording_id == rec.id).execution_options(populate_existing=True)
    for _ in range(MAX_ATTEMPTS):
        job = await verify_session.scalar(stmt)
        job.locked_until = None
        await verify_session.commit()
        await job_runner.run_once()
    await verify_session.refresh(rec)
    assert rec.state == "failed"
    assert rec.error == "The audio could not be read"
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None


async def seed_ready_for_peaks(
    verify_session, store: FakeObjectStore, sources, tmp_path
) -> Recording:
    """A ready recording, already transcoded, with its peaks columns cleared and a job queued."""
    user = await make_user(verify_session)
    rec = await make_uploaded(verify_session, store, user, sources["m4a"], "audio/mp4")
    await transcode(verify_session, store, rec, tmp_path, settings=JOB_SETTINGS)
    await drop_mono_job(verify_session, rec)
    rec.peaks_key = None
    rec.peaks_rev = None
    rec.peaks_bytes = None
    verify_session.add(Job(recording_id=rec.id, user_id=user.id, kind=JobKind.PEAKS.value))
    await verify_session.commit()
    # transcode() bumps server_seq through a SQL expression, which leaves it expired.
    await verify_session.refresh(rec)
    return rec


async def test_run_once_dispatches_a_peaks_job(
    runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = runner
    rec = await seed_ready_for_peaks(verify_session, store, fake_media, tmp_path)
    seq_before = rec.server_seq
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.state == "ready"
    assert rec.peaks_rev is not None
    assert rec.server_seq > seq_before
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None


async def test_run_once_preserves_a_trim_pushed_during_a_peaks_job(
    runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A trim saved while a peaks job runs must still reach ensure_trim_job's comparison."""
    job_runner, store = runner
    rec = await seed_ready_for_peaks(verify_session, store, fake_media, tmp_path)
    real_build_peaks = recording_peaks_module.build_peaks

    async def push_trim_then_build(source) -> bytes:
        sessionmaker = make_sessionmaker(engine)
        async with sessionmaker() as pusher:
            pushed = await pusher.get(Recording, rec.id)
            pushed.trim_start_ms = 200
            pushed.trim_end_ms = 1800
            await pusher.commit()
        return await real_build_peaks(source)

    monkeypatch.setattr(recording_peaks_module, "build_peaks", push_trim_then_build)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.trim_start_ms, rec.trim_end_ms) == (200, 1800)
    trims = list(
        await verify_session.scalars(
            select(Job).where(Job.recording_id == rec.id, Job.kind == JobKind.TRIM.value)
        )
    )
    assert len(trims) == 1


async def test_run_once_queues_a_trim_saved_before_a_recording_was_measured(
    runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = runner
    rec = await seed_ready_for_peaks(verify_session, store, fake_media, tmp_path)
    rec.duration_ms = None
    rec.source_duration_ms = None
    rec.playback_end_ms = None
    rec.trim_start_ms = 200
    rec.trim_end_ms = 1800
    await verify_session.commit()
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.playback_end_ms is not None
    trims = list(
        await verify_session.scalars(
            select(Job).where(Job.recording_id == rec.id, Job.kind == JobKind.TRIM.value)
        )
    )
    assert len(trims) == 1


async def test_peaks_job_gives_up_after_max_attempts_leaves_row_untouched(
    runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = runner
    rec = await seed_ready_for_peaks(verify_session, store, fake_media, tmp_path)
    playback = (rec.playback_key, rec.playback_rev, rec.playback_start_ms, rec.playback_end_ms)
    # Corrupt the stored playback object so every attempt to build peaks fails.
    store.put_bytes(rec.playback_key, b"not audio", "audio/mp4")
    stmt = select(Job).where(Job.recording_id == rec.id).execution_options(populate_existing=True)
    for _ in range(MAX_ATTEMPTS):
        job = await verify_session.scalar(stmt)
        job.locked_until = None
        await verify_session.commit()
        await job_runner.run_once()
    await verify_session.refresh(rec)
    assert rec.state == "ready"
    assert rec.error is None
    assert rec.peaks_rev is None
    # Everything the download route needs is untouched, so the recording still plays.
    assert (rec.playback_key, rec.playback_rev, rec.playback_start_ms, rec.playback_end_ms) == (
        playback
    )
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None


async def test_run_once_survives_a_peaks_failure_after_the_transaction_began(
    runner, verify_session, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A failure once the lock has issued SQL must not crash reading expired attributes.

    lock_user runs after the peaks object is already uploaded, so this also covers
    build_recording_peaks deleting what this attempt orphaned.
    """
    job_runner, store = runner
    rec = await seed_ready_for_peaks(verify_session, store, fake_media, tmp_path)
    before_keys = set(store.keys())
    real_lock_user = recording_peaks_module.lock_user
    uploaded: set[str] = set()

    async def lock_then_fail(session, user_id) -> None:
        uploaded.update(set(store.keys()) - before_keys)
        await real_lock_user(session, user_id)
        msg = "boom after the lock"
        raise RuntimeError(msg)

    monkeypatch.setattr(recording_peaks_module, "lock_user", lock_then_fail)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.peaks_rev is None
    job = await verify_session.scalar(select(Job).where(Job.recording_id == rec.id))
    assert job is not None
    assert job.attempts == 1
    # The attempt really did upload a peaks object before failing.
    assert len(uploaded) == 1
    assert not (uploaded & set(store.keys()))


async def test_peaks_job_aborts_when_playback_changes_during_the_job(
    session, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Peaks built for a playback file superseded mid-job must never attach to the row."""
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, fake_media["m4a"], "audio/mp4")
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    rec.peaks_key = None
    rec.peaks_rev = None
    rec.peaks_bytes = None
    await session.flush()
    real_build_peaks = recording_peaks_module.build_peaks

    async def build_then_supersede(source) -> bytes:
        data = await real_build_peaks(source)
        rec.playback_key = playback_key(user.id, rec.id, new_rev())
        await session.flush()
        return data

    monkeypatch.setattr(recording_peaks_module, "build_peaks", build_then_supersede)
    backfill_dir = tmp_path / "abort"
    backfill_dir.mkdir()
    keys_before = set(store.keys())
    await build_recording_peaks(session, store, rec, backfill_dir)
    assert rec.peaks_key is None
    assert rec.peaks_rev is None
    assert set(store.keys()) == keys_before


async def test_run_once_drops_a_peaks_job_with_no_playback_file(runner, verify_session) -> None:
    job_runner, _ = runner
    user = await make_user(verify_session)
    rec = await add_recording(verify_session, user, "pending_upload")
    verify_session.add(Job(recording_id=rec.id, user_id=user.id, kind=JobKind.PEAKS.value))
    await verify_session.commit()
    assert await job_runner.run_once() == 1
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None


def test_every_job_kind_has_a_handler() -> None:
    assert set(HANDLERS) == set(JobKind)


async def test_a_transcode_whose_attempts_never_finished_fails_its_recording(
    runner, verify_session, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, _ = runner
    monkeypatch.setattr(transcode_handler, "transcode", AsyncMock())
    user = await make_user(verify_session)
    rec = await add_recording(verify_session, user, "processing")
    verify_session.add(Job(recording_id=rec.id, user_id=user.id, attempts=MAX_ATTEMPTS))
    await verify_session.commit()
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.state, rec.error) == ("failed", "Processing failed")
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None
    transcode_handler.transcode.assert_not_awaited()


async def test_a_peaks_job_whose_attempts_never_finished_is_dropped(
    runner, verify_session, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, _ = runner
    monkeypatch.setattr(peaks_handler, "build_recording_peaks", AsyncMock())
    user = await make_user(verify_session)
    rec = await add_recording(verify_session, user, "ready", playback_key="u/r/playback")
    verify_session.add(
        Job(
            recording_id=rec.id,
            user_id=user.id,
            kind=JobKind.PEAKS.value,
            attempts=MAX_ATTEMPTS,
        )
    )
    await verify_session.commit()
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.state, rec.error) == ("ready", None)
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None
    peaks_handler.build_recording_peaks.assert_not_awaited()


async def test_run_once_skips_a_locked_job(runner, verify_session, fake_media) -> None:
    job_runner, store = runner
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    job = await verify_session.scalar(select(Job).where(Job.recording_id == rec.id))
    job.locked_until = datetime(2999, 1, 1, tzinfo=UTC)
    await verify_session.commit()
    assert await job_runner.run_once() == 0


async def test_run_once_purges_deleted_recordings(runner, verify_session) -> None:
    job_runner, store = runner
    user = await make_user(verify_session)
    rec_id = uuid.uuid4()
    rec = Recording(
        id=rec_id,
        user_id=user.id,
        source="microphone",
        added_at=utc_now(),
        recorded_at=utc_now(),
        recorded_precision="time",
        created_at=utc_now(),
        updated_at=utc_now(),
        deleted_at=utc_now(),
        state="ready",
        playback_key=playback_key(user.id, rec_id, new_rev()),
        playback_bytes=3,
        original_key=original_key(user.id, rec_id, "audio/webm"),
        original_bytes=3,
        error="boom",
    )
    verify_session.add(rec)
    await verify_session.commit()
    before_seq = rec.server_seq
    store.put_bytes(rec.playback_key, b"abc", "audio/mp4")
    store.put_bytes(rec.original_key, b"abc", "audio/webm")
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_key, rec.original_key, rec.playback_bytes, rec.original_bytes) == (
        None,
        None,
        None,
        None,
    )
    assert rec.state == "pending_upload"
    assert rec.error is None
    assert rec.server_seq > before_seq
    assert store.keys() == []
    assert await job_runner.run_once() == 0


async def test_run_once_purges_an_upload_deleted_before_it_transcoded(
    runner, verify_session
) -> None:
    job_runner, store = runner
    user = await make_user(verify_session)
    rec = Recording(
        id=uuid.uuid4(),
        user_id=user.id,
        source="upload",
        added_at=utc_now(),
        created_at=utc_now(),
        updated_at=utc_now(),
        deleted_at=utc_now(),
        state="uploaded",
        playback_bytes=3,
    )
    verify_session.add(rec)
    await verify_session.commit()
    store.put_bytes(upload_key(user.id, rec.id), b"abc", "audio/mp4")
    assert await job_runner.run_once() == 1
    assert store.keys() == []
    assert await job_runner.run_once() == 0


async def test_run_once_purges_an_upload_deleted_before_it_was_confirmed(
    runner, verify_session
) -> None:
    """A PUT can land after the row is deleted; only the open slot says the object may exist."""
    job_runner, store = runner
    user = await make_user(verify_session)
    rec = Recording(
        id=uuid.uuid4(),
        user_id=user.id,
        source="upload",
        added_at=utc_now(),
        created_at=utc_now(),
        updated_at=utc_now(),
        deleted_at=utc_now(),
        state="pending_upload",
    )
    verify_session.add(rec)
    await verify_session.flush()
    verify_session.add(
        UploadSlot(
            recording_id=rec.id,
            user_id=user.id,
            declared_bytes=3,
            content_type="audio/mp4",
            object_key=staged_upload_key(user.id, rec.id),
            expires_at=utc_now() - ABANDONED_SLOT_GRACE - timedelta(minutes=1),
        )
    )
    await verify_session.commit()
    store.put_bytes(upload_key(user.id, rec.id), b"abc", "audio/mp4")
    assert await job_runner.run_once() == 1
    assert store.keys() == []
    assert await slot_for_recording(verify_session, rec.id) is None
    assert await job_runner.run_once() == 0


async def test_run_once_collects_an_upload_that_lands_after_the_purge(
    runner, verify_session
) -> None:
    """A PUT signed before the delete can land after the purge; the kept slot brings it back."""
    job_runner, store = runner
    rec = await _pending_with_slot(verify_session, expired_for=-timedelta(minutes=5))
    rec.state = "uploaded"
    rec.playback_bytes = 3
    rec.deleted_at = utc_now()
    await verify_session.commit()
    assert await job_runner.run_once() == 1
    assert await slot_for_recording(verify_session, rec.id) is not None
    assert await job_runner.run_once() == 0
    store.put_bytes(upload_key(rec.user_id, rec.id), b"abc", "audio/mp4")
    slot = await slot_for_recording(verify_session, rec.id)
    slot.expires_at = utc_now() - ABANDONED_SLOT_GRACE - timedelta(minutes=1)
    await verify_session.commit()
    assert await job_runner.run_once() == 1
    assert store.keys() == []
    assert await slot_for_recording(verify_session, rec.id) is None
    assert await job_runner.run_once() == 0


async def _pending_with_slot(
    verify_session, *, expired_for: timedelta, playback_bytes: int | None = None
) -> Recording:
    user = await make_user(verify_session)
    rec = Recording(
        id=uuid.uuid4(),
        user_id=user.id,
        source="upload",
        added_at=utc_now(),
        created_at=utc_now(),
        updated_at=utc_now(),
        state="pending_upload",
        playback_bytes=playback_bytes,
    )
    verify_session.add(rec)
    await verify_session.flush()
    verify_session.add(
        UploadSlot(
            recording_id=rec.id,
            user_id=user.id,
            declared_bytes=3,
            content_type="audio/mp4",
            object_key=staged_upload_key(user.id, rec.id),
            expires_at=utc_now() - expired_for,
        )
    )
    await verify_session.commit()
    return rec


async def test_run_once_releases_a_slot_abandoned_past_the_grace(runner, verify_session) -> None:
    """An expired slot stops counting, so what its PUT left must not stay in the bucket."""
    job_runner, store = runner
    rec = await _pending_with_slot(
        verify_session, expired_for=ABANDONED_SLOT_GRACE + timedelta(minutes=1), playback_bytes=3
    )
    seq_before = rec.server_seq
    store.put_bytes(upload_key(rec.user_id, rec.id), b"abc", "audio/mp4")
    assert await job_runner.run_once() == 1
    assert store.keys() == []
    assert await slot_for_recording(verify_session, rec.id) is None
    await verify_session.refresh(rec)
    assert (rec.state, rec.playback_bytes, rec.deleted_at) == ("pending_upload", None, None)
    assert rec.server_seq > seq_before
    assert await job_runner.run_once() == 0


async def test_release_leaves_a_recording_confirmed_under_a_reissued_slot(
    runner, verify_session, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A slot reissued and confirmed while the bucket delete runs keeps its counted bytes."""
    job_runner, store = runner
    rec = await _pending_with_slot(
        verify_session, expired_for=ABANDONED_SLOT_GRACE + timedelta(minutes=1), playback_bytes=3
    )
    delete_objects = store.delete

    async def reissue_and_confirm(*keys: str) -> None:
        await delete_objects(*keys)
        slot = await slot_for_recording(verify_session, rec.id)
        assert slot is not None
        slot.expires_at = utc_now() + timedelta(hours=1)
        rec.state = "uploaded"
        rec.playback_bytes = 7
        await verify_session.commit()

    monkeypatch.setattr(store, "delete", reissue_and_confirm)
    assert await sweep_module.release_abandoned_slots(job_runner._sessionmaker, store) == 0
    await verify_session.refresh(rec)
    assert (rec.state, rec.playback_bytes) == ("uploaded", 7)
    assert await slot_for_recording(verify_session, rec.id) is not None


async def test_run_once_keeps_a_slot_inside_the_grace(runner, verify_session) -> None:
    """A PUT signed just before expiry may still be on its way."""
    job_runner, store = runner
    rec = await _pending_with_slot(verify_session, expired_for=timedelta(minutes=5))
    store.put_bytes(upload_key(rec.user_id, rec.id), b"abc", "audio/mp4")
    assert await job_runner.run_once() == 0
    assert store.keys() == [upload_key(rec.user_id, rec.id)]
    assert await slot_for_recording(verify_session, rec.id) is not None


async def test_purge_leaves_a_recording_undeleted_and_uploaded_meanwhile(
    runner, verify_session, monkeypatch: pytest.MonkeyPatch
) -> None:
    """The rows are re-read under the locks, so a recording live again keeps its new upload."""
    job_runner, store = runner
    user = await make_user(verify_session)
    rec = await add_recording(verify_session, user, "ready", deleted_at=utc_now(), playback_bytes=3)
    rec.playback_key = playback_key(user.id, rec.id, REV)
    await verify_session.commit()
    store.put_bytes(rec.playback_key, b"abc", "audio/mp4")
    scalars = AsyncSession.scalars
    planted = False

    async def undelete_and_upload_after_first_read(
        session, *args, **kwargs
    ) -> ScalarResult[Recording]:
        nonlocal planted
        result = await scalars(session, *args, **kwargs)
        if not planted and session is not verify_session:
            # Lands after the purge picked its candidates and before it touches the bucket.
            planted = True
            rec.deleted_at = None
            rec.playback_key = None
            rec.state = "uploaded"
            rec.playback_bytes = 7
            await verify_session.commit()
            store.put_bytes(upload_key(user.id, rec.id), b"abcdefg", "audio/mp4")
        return result

    monkeypatch.setattr(AsyncSession, "scalars", undelete_and_upload_after_first_read)
    seq_before = rec.server_seq
    assert await sweep_module.purge_deleted(job_runner._sessionmaker, store) == 0
    assert planted
    assert store.get_bytes(upload_key(user.id, rec.id)) == b"abcdefg"
    await verify_session.refresh(rec)
    assert (rec.state, rec.playback_bytes) == ("uploaded", 7)
    assert rec.server_seq == seq_before


async def _deleted_split_parent(verify_session, store, state: str = "ready") -> Recording:
    user = await make_user(verify_session)
    split_id = uuid.uuid4()
    rec = await add_recording(
        verify_session,
        user,
        state,
        deleted_at=utc_now(),
        playback_bytes=3,
        split_id=split_id,
        split_size=3,
    )
    rec.playback_key = playback_key(user.id, rec.id, REV)
    await verify_session.commit()
    store.put_bytes(rec.playback_key, b"abc", "audio/mp4")
    return rec


async def _add_waiting_piece(verify_session, parent: Recording, **fields) -> Recording:
    user = await verify_session.get(User, parent.user_id)
    piece = await add_recording(
        verify_session,
        user,
        "processing",
        split_from_id=parent.id,
        **{"created_by_split_id": parent.split_id, **fields},
    )
    await verify_session.commit()
    return piece


async def test_purge_skips_parent_while_a_piece_waits_for_its_cut(runner, verify_session) -> None:
    """A deleted parent keeps its original while a live piece still needs it."""
    job_runner, store = runner
    rec = await _deleted_split_parent(verify_session, store)
    await _add_waiting_piece(verify_session, rec)
    assert await sweep_module.purge_deleted(job_runner._sessionmaker, store) == 0
    assert store.get_bytes(rec.playback_key) == b"abc"
    await verify_session.refresh(rec)
    assert rec.state == "ready"


async def test_purge_deletes_parent_whose_split_has_no_waiting_piece(
    runner, verify_session
) -> None:
    """An uncompleted split holds nothing once no live piece waits for its cut."""
    job_runner, store = runner
    await _deleted_split_parent(verify_session, store)
    assert await sweep_module.purge_deleted(job_runner._sessionmaker, store) == 1
    assert store.keys() == []


async def test_purge_deletes_failed_parent_with_a_waiting_piece(runner, verify_session) -> None:
    """A failed parent has nothing to cut a piece from, so it holds nothing."""
    job_runner, store = runner
    rec = await _deleted_split_parent(verify_session, store, state="failed")
    await _add_waiting_piece(verify_session, rec)
    assert await sweep_module.purge_deleted(job_runner._sessionmaker, store) == 1
    assert store.keys() == []


@pytest.mark.parametrize(
    ("own_split", "waited", "fails"),
    [
        # A piece of no split the parent carries, past the grace.
        (False, timedelta(hours=2), True),
        # Its split may still arrive.
        (False, timedelta(minutes=10), False),
        # The parent's own split cuts it, however long it waits.
        (True, timedelta(hours=2), False),
    ],
)
async def test_a_piece_no_split_will_cut_fails_after_the_grace_and_releases_its_parent(
    runner, verify_session, own_split, waited, fails
) -> None:
    job_runner, store = runner
    rec = await _deleted_split_parent(verify_session, store)
    piece = await _add_waiting_piece(
        verify_session,
        rec,
        created_by_split_id=rec.split_id if own_split else uuid.uuid4(),
        received_at=utc_now() - waited,
    )

    failed = await sweep_module.fail_overdue_pieces(
        job_runner._sessionmaker, grace=timedelta(hours=1)
    )
    assert failed == int(fails)
    await verify_session.refresh(piece)
    assert (piece.state, piece.error) == (
        ("failed", SPLIT_FAILED) if fails else ("processing", None)
    )
    assert await sweep_module.purge_deleted(job_runner._sessionmaker, store) == int(fails)
    assert (store.keys() == []) is fails


async def test_purge_rechecks_the_split_hold_under_the_lock(
    runner, verify_session, engine, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A piece that arrives between the candidate read and the lock keeps the parent's files."""
    job_runner, store = runner
    rec = await _deleted_split_parent(verify_session, store)
    real_lock_users = sweep_module._lock_users

    async def piece_arrives_then_lock(session, rows) -> None:
        async with make_sessionmaker(engine)() as other:
            parent = await other.get(Recording, rec.id)
            await _add_waiting_piece(other, parent)
        await real_lock_users(session, rows)

    monkeypatch.setattr(sweep_module, "_lock_users", piece_arrives_then_lock)
    assert await sweep_module.purge_deleted(job_runner._sessionmaker, store) == 0
    assert store.get_bytes(rec.playback_key) == b"abc"


async def test_purge_deletes_parent_once_split_completes(runner, verify_session) -> None:
    job_runner, store = runner
    user = await make_user(verify_session)
    split_id = uuid.uuid4()
    rec = await add_recording(
        verify_session,
        user,
        "ready",
        deleted_at=utc_now(),
        playback_bytes=3,
        split_id=split_id,
        split_size=2,
        split_completed_id=split_id,
    )
    rec.playback_key = playback_key(user.id, rec.id, REV)
    await verify_session.commit()
    store.put_bytes(rec.playback_key, b"abc", "audio/mp4")
    assert await sweep_module.purge_deleted(job_runner._sessionmaker, store) == 1
    assert store.keys() == []


async def test_purge_keeps_a_purged_piece_counting_toward_its_split(runner, verify_session) -> None:
    """Purge leaves the piece row as a tombstone, so the parent's piece count holds."""
    job_runner, store = runner
    user = await make_user(verify_session)
    split_id = uuid.uuid4()
    parent = await add_recording(verify_session, user, "ready", split_id=split_id, split_size=2)
    piece = await add_recording(
        verify_session,
        user,
        "ready",
        deleted_at=utc_now(),
        playback_bytes=3,
        split_from_id=parent.id,
        created_by_split_id=split_id,
    )
    piece.playback_key = playback_key(user.id, piece.id, REV)
    await verify_session.commit()
    store.put_bytes(piece.playback_key, b"abc", "audio/mp4")
    assert await sweep_module.purge_deleted(job_runner._sessionmaker, store) == 1
    assert store.keys() == []
    await verify_session.refresh(parent)
    pieces = await verify_session.scalars(
        select(Recording.id).where(latest_split_pieces(parent.id, parent.split_id))
    )
    assert len(pieces.all()) == 1
    assert await split_ready_to_complete(verify_session, parent)


async def test_run_once_purges_objects_the_row_never_named(runner, verify_session) -> None:
    """A transcode that copied the original and then failed before committing leaves no key."""
    job_runner, store = runner
    user = await make_user(verify_session)
    rec = Recording(
        id=uuid.uuid4(),
        user_id=user.id,
        source="upload",
        added_at=utc_now(),
        created_at=utc_now(),
        updated_at=utc_now(),
        deleted_at=utc_now(),
        state="failed",
        playback_bytes=3,
    )
    verify_session.add(rec)
    await verify_session.commit()
    store.put_bytes(upload_key(user.id, rec.id), b"abc", "audio/webm")
    store.put_bytes(original_key(user.id, rec.id, "audio/webm"), b"abc", "audio/webm")
    other_id = uuid.uuid4()
    other_rev = new_rev()
    verify_session.add(
        Recording(
            id=other_id,
            user_id=user.id,
            source="upload",
            added_at=utc_now(),
            created_at=utc_now(),
            updated_at=utc_now(),
            state="ready",
            playback_key=playback_key(user.id, other_id, other_rev),
            playback_bytes=3,
        )
    )
    await verify_session.commit()
    store.put_bytes(playback_key(user.id, other_id, other_rev), b"abc", "audio/mp4")
    assert await job_runner.run_once() == 1
    assert store.keys() == [playback_key(user.id, other_id, other_rev)]


async def test_sweep_orphans_removes_prefixes_with_no_user(runner, verify_session) -> None:
    """A UUID prefix with no user row is garbage; anything else in the bucket is left alone."""
    job_runner, store = runner
    user = await make_user(verify_session)
    await verify_session.commit()
    gone = new_uuid7()
    store.put_bytes(playback_key(user.id, "r1", REV), b"a", "audio/mp4")
    store.put_bytes(playback_key(gone, "r1", REV), b"b", "audio/mp4")
    store.put_bytes(upload_key(gone, "r2"), b"c", "audio/mp4")
    store.put_bytes("not-a-user/r1/playback.m4a", b"d", "audio/mp4")
    assert await job_runner.sweep_orphans() == 1
    assert store.keys() == sorted(["not-a-user/r1/playback.m4a", playback_key(user.id, "r1", REV)])
    assert await job_runner.sweep_orphans() == 0


async def test_run_once_sweeps_orphans_once_per_interval(
    engine, tmp_path, settings: Settings
) -> None:
    store = FakeObjectStore()
    hourly = JobRunner(
        make_sessionmaker(engine), store, orphan_sweep_seconds=3600, settings=settings
    )
    first = new_uuid7()
    store.put_bytes(playback_key(first, "r1", REV), b"a", "audio/mp4")
    assert await hourly.run_once() == 1
    second = new_uuid7()
    store.put_bytes(playback_key(second, "r1", REV), b"b", "audio/mp4")
    assert await hourly.run_once() == 0
    assert store.keys() == [playback_key(second, "r1", REV)]
    always = JobRunner(make_sessionmaker(engine), store, orphan_sweep_seconds=0, settings=settings)
    assert await always.run_once() == 1
    assert store.keys() == []


async def test_run_once_skips_orphan_sweeps_when_off(engine, settings: Settings) -> None:
    store = FakeObjectStore()
    runner = JobRunner(
        make_sessionmaker(engine), store, orphan_sweep_seconds=None, settings=settings
    )
    store.put_bytes(playback_key(new_uuid7(), "r1", REV), b"a", "audio/mp4")

    assert await runner.run_once() == 0
    assert len(store.keys()) == 1
    assert await runner.next_due() > utc_now() + timedelta(days=365)


async def test_run_once_prunes_old_use_counts_with_orphan_sweeps_off(
    engine, verify_session, settings: Settings
) -> None:
    runner = JobRunner(
        make_sessionmaker(engine), FakeObjectStore(), orphan_sweep_seconds=None, settings=settings
    )
    old = utc_now().date() - timedelta(days=365)
    verify_session.add_all(
        [
            MapsUsage(user_id=None, kind=MapsUsageKind.SNAPSHOT.value, day=old, count=1),
            ImportUse(
                scope=ImportUseScope.EVERYONE.value,
                user_id=None,
                kind=ImportReadKind.PHOTO.value,
                day=old,
                count=1,
            ),
        ]
    )
    await verify_session.commit()

    await runner.run_once()

    for model in (MapsUsage, ImportUse):
        assert await verify_session.scalar(select(func.count()).select_from(model)) == 0


async def test_sweep_removes_recording_prefixes_with_no_row(runner, verify_session) -> None:
    """A recording prefix with no row under a live user is garbage, like a user prefix with no user."""
    job_runner, store = runner
    user = await make_user(verify_session)
    kept = await add_recording(verify_session, user, "ready")
    await verify_session.commit()
    stray = uuid.uuid4()
    store.put_bytes(playback_key(user.id, kept.id, REV), b"a", "audio/mp4")
    store.put_bytes(playback_key(user.id, stray, REV), b"b", "audio/mp4")
    store.put_bytes(upload_key(user.id, stray), b"c", "audio/mp4")
    assert await job_runner.sweep_orphans() == 1
    assert store.keys() == [playback_key(user.id, kept.id, REV)]


async def test_sweep_keeps_recordings_with_a_row_in_any_state(runner, verify_session) -> None:
    """Only a UUID recording prefix with no row goes; a purged row still claims its prefix."""
    job_runner, store = runner
    user = await make_user(verify_session)
    states = ["pending_upload", "uploaded", "processing", "ready", "failed"]
    recs = [await add_recording(verify_session, user, state) for state in states]
    # What _purge leaves behind: soft-deleted, keys cleared, ready to upload again.
    purged = await add_recording(verify_session, user, "pending_upload")
    purged.deleted_at = utc_now()
    await verify_session.commit()
    for rec in recs:
        store.put_bytes(playback_key(user.id, rec.id, REV), b"a", "audio/mp4")
    store.put_bytes(upload_key(user.id, purged.id), b"a", "audio/mp4")
    store.put_bytes(f"{user.id}/not-a-uuid/x", b"a", "audio/mp4")
    stray = new_uuid7()
    store.put_bytes(upload_key(user.id, stray), b"a", "audio/mp4")
    kept = sorted(
        [playback_key(user.id, rec.id, REV) for rec in recs]
        + [upload_key(user.id, purged.id), f"{user.id}/not-a-uuid/x"]
    )
    assert await job_runner.sweep_orphans() == 1
    assert store.keys() == kept
    assert await job_runner.sweep_orphans() == 0


async def test_sweep_removes_old_revisions_a_live_row_does_not_name(runner, verify_session) -> None:
    """Files an attempt uploaded but never committed go once no attempt could still name them."""
    job_runner, store = runner
    user = await make_user(verify_session)
    rec = await add_recording(verify_session, user, "ready")
    rec.playback_key = playback_key(user.id, rec.id, "live")
    rec.peaks_key = peaks_key(user.id, rec.id, "live")
    await verify_session.commit()
    named = [rec.playback_key, rec.peaks_key]
    strays = [playback_key(user.id, rec.id, "gone"), peaks_key(user.id, rec.id, "gone")]
    rewritten_in_place = [upload_key(user.id, rec.id), original_key(user.id, rec.id, "audio/mp4")]
    for key in [*named, *strays, *rewritten_in_place]:
        store.put_bytes(key, b"a", "audio/mp4")
        store.age(key, runner_module.STRAY_REVISION_AGE + timedelta(minutes=1))
    # Young enough that an attempt still running could yet commit it.
    in_flight = playback_key(user.id, rec.id, "new")
    store.put_bytes(in_flight, b"a", "audio/mp4")
    assert await job_runner.sweep_orphans() == 2
    assert store.keys() == sorted([*named, *rewritten_in_place, in_flight])
    assert await job_runner.sweep_orphans() == 0


async def test_sweep_removes_old_staged_uploads_no_slot_names(runner, verify_session) -> None:
    """A URL that outlived its slot can only have written where nothing reads."""
    job_runner, store = runner
    user = await make_user(verify_session)
    rec = await add_recording(verify_session, user, "pending_upload")
    named = staged_upload_key(user.id, rec.id)
    verify_session.add(
        UploadSlot(
            recording_id=rec.id,
            user_id=user.id,
            declared_bytes=1,
            content_type="audio/mp4",
            object_key=named,
            expires_at=utc_now() + timedelta(minutes=5),
        )
    )
    await verify_session.commit()
    stray = staged_upload_key(user.id, rec.id)
    for key in (named, stray):
        store.put_bytes(key, b"a", "audio/mp4")
        store.age(key, runner_module.STRAY_REVISION_AGE + timedelta(minutes=1))
    young = staged_upload_key(user.id, rec.id)
    store.put_bytes(young, b"a", "audio/mp4")
    assert await job_runner.sweep_orphans() == 1
    assert store.keys() == sorted([named, young])


def test_a_claim_outlasts_the_longest_attempt() -> None:
    assert attempt_module.LOCK_SECONDS > attempt_module.ATTEMPT_TIMEOUT_SECONDS
    assert runner_module.STRAY_REVISION_AGE.total_seconds() > attempt_module.LOCK_SECONDS


async def test_a_job_cancelled_at_shutdown_goes_back_uncounted_and_cleans_up(
    runner, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    monkeypatch.setattr(runner_module, "STOP_TIMEOUT_SECONDS", 0.1)
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    uploaded = playback_key(rec.user_id, rec.id, "cut")
    started = asyncio.Event()

    async def upload_then_hang(_session, _store, recording, _work_dir, **_kwargs) -> None:
        store.put_bytes(uploaded, b"a", "audio/mp4")
        recording.playback_key = uploaded
        started.set()
        await asyncio.sleep(60)

    monkeypatch.setattr(transcode_handler, "transcode", upload_then_hang)
    job_runner.start()
    await asyncio.wait_for(started.wait(), timeout=5)
    await asyncio.wait_for(job_runner.stop(), timeout=10)
    job = await verify_session.scalar(
        select(Job).where(Job.recording_id == rec.id).execution_options(populate_existing=True)
    )
    assert job is not None
    assert job.locked_until is None
    assert job.attempts == 0
    assert await store.head(uploaded) is None


async def test_an_attempt_past_its_time_limit_fails_and_backs_off(
    runner, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    monkeypatch.setattr(attempt_module, "ATTEMPT_TIMEOUT_SECONDS", 0.1)

    async def hang(*_args: object, **_kwargs: object) -> None:
        await asyncio.sleep(60)

    monkeypatch.setattr(transcode_handler, "transcode", hang)
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    await asyncio.wait_for(job_runner.run_once(), timeout=10)
    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    job = await verify_session.scalar(
        select(Job).where(Job.recording_id == rec.id).execution_options(populate_existing=True)
    )
    assert job is not None
    assert job.attempts == 1
    assert job.locked_until is not None
    assert job.locked_until > utc_now()


async def test_peaks_cancelled_after_its_upload_deletes_the_object(
    runner, verify_session, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    rec = await seed_ready_for_peaks(verify_session, store, fake_media, tmp_path)
    before_keys = set(store.keys())
    uploaded: set[str] = set()

    async def hang_at_the_lock(_session, _user_id) -> None:
        uploaded.update(set(store.keys()) - before_keys)
        await asyncio.sleep(60)

    monkeypatch.setattr(recording_peaks_module, "lock_user", hang_at_the_lock)
    task = asyncio.create_task(job_runner.run_once())
    for _ in range(500):
        if uploaded:
            break
        await asyncio.sleep(0.01)
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task
    assert len(uploaded) == 1
    assert not (uploaded & set(store.keys()))
    job = await verify_session.scalar(
        select(Job).where(Job.recording_id == rec.id).execution_options(populate_existing=True)
    )
    assert job is not None
    assert job.attempts == 0


async def test_sweep_through_a_prefix_leaves_other_environments_alone(
    engine, verify_session, settings: Settings
) -> None:
    """A pr-N sweep sees only pr-N/, never a sibling preview or the unprefixed keys beside it."""
    user_a = await make_user(verify_session)
    rec_a = await add_recording(verify_session, user_a, "ready")
    await verify_session.commit()
    user_b, rec_b = new_uuid7(), new_uuid7()
    bucket = FakeObjectStore()
    a_keys = [
        f"pr-6/{playback_key(user_a.id, rec_a.id, REV)}",
        f"pr-6/{upload_key(user_a.id, rec_a.id)}",
    ]
    others = [
        f"pr-7/{playback_key(user_b, rec_b, REV)}",
        playback_key(new_uuid7(), new_uuid7(), REV),
    ]
    for key in a_keys + others:
        bucket.put_bytes(key, b"a", "audio/mp4")
    job_runner = JobRunner(
        make_sessionmaker(engine), PrefixedStore(bucket, "pr-6/"), settings=settings
    )
    assert await job_runner.sweep_orphans() == 0
    assert bucket.keys() == sorted(a_keys + others)
    stray = f"pr-6/{playback_key(new_uuid7(), new_uuid7(), REV)}"
    bucket.put_bytes(stray, b"a", "audio/mp4")
    assert await job_runner.sweep_orphans() == 1
    assert bucket.keys() == sorted(a_keys + others)


class _RecordingDeletesStore(FakeObjectStore):
    """Records each prefix delete instead of scanning, so a huge sweep stays fast."""

    def __init__(self) -> None:
        super().__init__()
        self.deleted: list[str] = []

    async def delete_prefix(self, prefix: str) -> None:
        self.deleted.append(prefix)


async def test_sweep_handles_more_ids_than_postgres_bind_parameters(
    engine, verify_session, settings: Settings
) -> None:
    """Postgres drivers cap bind parameters at 32767, so each id set must bind as one."""
    user = await make_user(verify_session)
    kept = await add_recording(verify_session, user, "ready")
    await verify_session.commit()
    store = _RecordingDeletesStore()
    store.put_bytes(playback_key(user.id, kept.id, REV), b"a", "audio/mp4")
    expected = []
    for _ in range(33_000):
        stray, gone = new_uuid7(), new_uuid7()
        store.put_bytes(playback_key(user.id, stray, REV), b"b", "audio/mp4")
        store.put_bytes(playback_key(gone, new_uuid7(), REV), b"c", "audio/mp4")
        expected += [f"{user.id}/{stray}/", f"{gone}/"]
    job_runner = JobRunner(make_sessionmaker(engine), store, settings=settings)
    assert await job_runner.sweep_orphans() == len(expected)
    assert sorted(store.deleted) == sorted(expected)


async def test_sweep_removes_a_recording_filed_under_the_wrong_user(runner, verify_session) -> None:
    job_runner, store = runner
    owner = await make_user(verify_session)
    other = await make_user(verify_session)
    rec = await add_recording(verify_session, owner, "ready")
    await verify_session.commit()
    store.put_bytes(playback_key(other.id, rec.id, REV), b"a", "audio/mp4")
    assert await job_runner.sweep_orphans() == 1
    assert store.keys() == []


async def test_start_and_stop(runner) -> None:
    job_runner, _ = runner
    task = job_runner.start()
    await job_runner.stop()
    assert task.done()


async def test_stop_gives_up_on_a_job_that_will_not_finish(runner, monkeypatch) -> None:
    job_runner, _ = runner
    monkeypatch.setattr("crosstune.jobs.runner.STOP_TIMEOUT_SECONDS", 0.1)
    started = asyncio.Event()

    async def _run_once() -> int:
        started.set()
        await asyncio.sleep(60)
        return 0

    job_runner.run_once = _run_once
    task = job_runner.start()
    await asyncio.wait_for(started.wait(), timeout=2)
    await asyncio.wait_for(job_runner.stop(), timeout=5)
    assert task.done()


async def test_run_forever_survives_a_crash_and_sleeps_only_when_idle(runner, monkeypatch) -> None:
    job_runner, _ = runner
    monkeypatch.setattr("crosstune.jobs.runner.ERROR_RETRY_SECONDS", 0.01)
    mock_run_once = AsyncMock(side_effect=[RuntimeError("boom"), 1, 0, 0])
    job_runner.next_due = AsyncMock(return_value=utc_now() + timedelta(hours=1))
    idle = asyncio.Event()

    async def _run_once() -> int:
        worked = await mock_run_once()
        if worked == 0:
            idle.set()
        return worked

    job_runner.run_once = _run_once
    task = job_runner.start()
    await asyncio.wait_for(idle.wait(), timeout=2)
    await asyncio.sleep(0.05)
    assert mock_run_once.await_count == 3
    await job_runner.stop()
    assert task.done()


async def _idle_runner(job_runner: JobRunner) -> None:
    """Start the loop and wait until its first idle wait has begun."""
    idle = asyncio.Event()
    real_next_due = job_runner.next_due

    async def _next_due() -> datetime:
        due = await real_next_due()
        idle.set()
        return due

    job_runner.next_due = _next_due
    job_runner.start()
    await asyncio.wait_for(idle.wait(), timeout=5)


async def test_next_due_is_the_orphan_sweep_when_nothing_is_pending(runner) -> None:
    job_runner, _ = runner
    await job_runner.run_once()
    due = await job_runner.next_due()
    assert abs(due - (utc_now() + timedelta(hours=12))) < timedelta(seconds=1)


async def test_next_due_is_a_backed_off_job(runner, verify_session) -> None:
    job_runner, _ = runner
    await job_runner.run_once()
    user = await make_user(verify_session)
    rec = await add_recording(verify_session, user, "uploaded")
    locked_until = utc_now() + timedelta(seconds=45)
    verify_session.add(Job(recording_id=rec.id, user_id=user.id, locked_until=locked_until))
    await verify_session.commit()
    assert await job_runner.next_due() == locked_until


async def test_next_due_is_an_abandoned_slot_past_grace(runner, verify_session) -> None:
    job_runner, _ = runner
    await job_runner.run_once()
    # Past expiry but inside the grace, so it comes due before the hourly sweep.
    rec = await _pending_with_slot(verify_session, expired_for=timedelta(seconds=10))
    slot = await slot_for_recording(verify_session, rec.id)
    confirmed = await _pending_with_slot(verify_session, expired_for=timedelta(seconds=20))
    confirmed.state = "uploaded"
    await verify_session.commit()
    assert await job_runner.next_due() == slot.expires_at + ABANDONED_SLOT_GRACE


async def test_next_due_is_a_deleted_rows_slot_past_grace(runner, verify_session) -> None:
    """A purge keeps a deleted row's slot until no PUT can land, then must run again."""
    job_runner, _ = runner
    await job_runner.run_once()
    deleted = await _pending_with_slot(verify_session, expired_for=timedelta(seconds=10))
    deleted.deleted_at = utc_now()
    await verify_session.commit()
    slot = await slot_for_recording(verify_session, deleted.id)
    assert await job_runner.next_due() == slot.expires_at + ABANDONED_SLOT_GRACE


async def test_next_due_is_a_stranded_piece_past_grace(runner, verify_session) -> None:
    """A piece its parent's split will cut never comes due, however long it waits."""
    job_runner, store = runner
    await job_runner.run_once()
    grace = timedelta(seconds=job_runner._settings.split_piece_grace_seconds)
    rec = await _deleted_split_parent(verify_session, store)
    await _add_waiting_piece(verify_session, rec, received_at=utc_now() - 2 * grace)
    stranded = await _add_waiting_piece(
        verify_session,
        rec,
        created_by_split_id=uuid.uuid4(),
        received_at=utc_now() - grace + timedelta(hours=1),
    )
    assert await job_runner.next_due() == stranded.received_at + grace


async def test_wake_runs_work_that_arrived_while_idle(runner, verify_session) -> None:
    job_runner, store = runner
    await _idle_runner(job_runner)
    user = await make_user(verify_session)
    rec_id = uuid.uuid4()
    rec = Recording(
        id=rec_id,
        user_id=user.id,
        source="microphone",
        added_at=utc_now(),
        recorded_at=utc_now(),
        recorded_precision="time",
        created_at=utc_now(),
        updated_at=utc_now(),
        deleted_at=utc_now(),
        state="ready",
        playback_key=playback_key(user.id, rec_id, new_rev()),
        playback_bytes=3,
    )
    verify_session.add(rec)
    await verify_session.commit()
    store.put_bytes(rec.playback_key, b"abc", "audio/mp4")
    purged = asyncio.Event()
    real_run_once = job_runner.run_once

    async def _run_once() -> int:
        worked = await real_run_once()
        if worked:
            purged.set()
        return worked

    job_runner.run_once = _run_once
    job_runner.wake()
    await asyncio.wait_for(purged.wait(), timeout=5)
    assert store.keys() == []
    await verify_session.refresh(rec)
    assert rec.playback_key is None
    await job_runner.stop()


async def test_wake_during_a_pass_is_not_lost(runner) -> None:
    job_runner, _ = runner
    calls = 0
    second_pass = asyncio.Event()

    async def _run_once() -> int:
        nonlocal calls
        calls += 1
        if calls == 1:
            job_runner.wake()
        else:
            second_pass.set()
        return 0

    job_runner.run_once = _run_once
    job_runner.start()
    await asyncio.wait_for(second_pass.wait(), timeout=2)
    await job_runner.stop()


async def test_stop_interrupts_a_long_sleep(runner) -> None:
    job_runner, _ = runner
    await _idle_runner(job_runner)
    task = job_runner.task
    await asyncio.wait_for(job_runner.stop(), timeout=1)
    assert task.done()


async def test_next_due_failure_waits_and_continues(runner, monkeypatch) -> None:
    job_runner, _ = runner
    monkeypatch.setattr("crosstune.jobs.runner.ERROR_RETRY_SECONDS", 0.05)
    calls = 0
    second_call = asyncio.Event()

    async def _next_due() -> datetime:
        nonlocal calls
        calls += 1
        if calls == 1:
            msg = "database down"
            raise RuntimeError(msg)
        second_call.set()
        return utc_now() + timedelta(hours=1)

    job_runner.next_due = _next_due
    task = job_runner.start()
    await asyncio.wait_for(second_call.wait(), timeout=2)
    assert not task.done()
    await job_runner.stop()


def _inactivity_runner(
    engine,
    settings: Settings,
    monkeypatch,
    *,
    mailer: FakeMailer | None,
    clerk: FakeClerkUsers | None,
) -> JobRunner:
    # A mailer also turns on the daily billing pass; these tests count only the inactivity
    # one, so the billing pass is never due and never claimed.
    never = datetime.max.replace(tzinfo=UTC)
    monkeypatch.setattr(runner_module, "next_billing_notices_run", AsyncMock(return_value=never))
    monkeypatch.setattr(runner_module, "claim_billing_notices_run", AsyncMock(return_value=False))
    return JobRunner(
        make_sessionmaker(engine),
        FakeObjectStore(),
        orphan_sweep_seconds=None,
        mailer=mailer,
        clerk_users=clerk,
        settings=settings,
    )


@pytest.mark.parametrize("missing", ["mailer", "clerk"])
async def test_the_inactivity_pass_never_runs_without_mail_or_clerk(
    engine, settings: Settings, verify_session, monkeypatch, missing: str
) -> None:
    passes = AsyncMock(return_value=0)
    monkeypatch.setattr(runner_module, "run_inactivity", passes)
    job_runner = _inactivity_runner(
        engine,
        settings,
        monkeypatch,
        mailer=None if missing == "mailer" else FakeMailer(),
        clerk=None if missing == "clerk" else FakeClerkUsers(),
    )

    assert await job_runner.run_once() == 0
    assert await job_runner.next_due() == datetime.max.replace(tzinfo=UTC)
    passes.assert_not_awaited()
    assert await verify_session.scalar(select(ScheduledRun)) is None


async def test_the_inactivity_pass_runs_once_a_day(
    engine, settings: Settings, verify_session, monkeypatch
) -> None:
    passes = AsyncMock(return_value=0)
    monkeypatch.setattr(runner_module, "run_inactivity", passes)
    mailer, clerk = FakeMailer(), FakeClerkUsers()
    job_runner = _inactivity_runner(engine, settings, monkeypatch, mailer=mailer, clerk=clerk)
    assert await job_runner.next_due() <= utc_now()

    before = utc_now()
    assert await job_runner.run_once() == 1
    first_pass = job_runner.inactivity.task
    assert first_pass is not None
    await first_pass
    assert await job_runner.run_once() == 0
    assert job_runner.inactivity.task is first_pass

    passes.assert_awaited_once()
    args = passes.await_args.args
    assert args[1:4] == (mailer, clerk, settings)
    assert passes.await_args.kwargs == {"clock": utc_now}
    assert before <= args[4] <= utc_now()
    stored = await verify_session.scalar(
        select(ScheduledRun.next_run_at).where(ScheduledRun.name == INACTIVITY_RUN)
    )
    assert stored == args[4] + RUN_EVERY
    assert await job_runner.next_due() == stored


async def test_a_running_inactivity_pass_never_holds_up_queued_work(
    engine, settings: Settings, verify_session, monkeypatch
) -> None:
    started, release = asyncio.Event(), asyncio.Event()

    async def slow_pass(*_args: object, **_kwargs: object) -> int:
        started.set()
        await release.wait()
        return 0

    monkeypatch.setattr(runner_module, "run_inactivity", slow_pass)
    claims = AsyncMock(wraps=claim_inactivity_run)
    monkeypatch.setattr(runner_module, "claim_inactivity_run", claims)
    job_runner = _inactivity_runner(
        engine, settings, monkeypatch, mailer=FakeMailer(), clerk=FakeClerkUsers()
    )

    assert await job_runner.run_once() == 1
    running = job_runner.inactivity.task
    assert running is not None
    await asyncio.wait_for(started.wait(), timeout=5)

    # A job that exhausted its attempts is dropped by the loop while the pass is blocked.
    user = await make_user(verify_session)
    rec = await add_recording(verify_session, user, "processing")
    verify_session.add(Job(recording_id=rec.id, user_id=user.id, attempts=MAX_ATTEMPTS))
    await verify_session.commit()
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.state == "failed"
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None
    assert not running.done()

    # The loop goes on while the pass waits, and never starts a second one.
    assert await job_runner.run_once() == 0
    assert job_runner.inactivity.task is running
    assert claims.await_count == 1

    release.set()
    await running
    assert job_runner._wake.is_set()


async def test_a_not_yet_due_inactivity_pass_writes_nothing(
    engine, settings: Settings, verify_session, monkeypatch
) -> None:
    due = utc_now() + timedelta(hours=1)
    verify_session.add(ScheduledRun(name=INACTIVITY_RUN, next_run_at=due))
    await verify_session.commit()
    passes = AsyncMock(return_value=0)
    monkeypatch.setattr(runner_module, "run_inactivity", passes)
    claims = AsyncMock(wraps=claim_inactivity_run)
    monkeypatch.setattr(runner_module, "claim_inactivity_run", claims)
    job_runner = _inactivity_runner(
        engine, settings, monkeypatch, mailer=FakeMailer(), clerk=FakeClerkUsers()
    )

    for _ in range(3):
        assert await job_runner.run_once() == 0
    assert await job_runner.next_due() == due

    claims.assert_not_awaited()
    passes.assert_not_awaited()
    assert job_runner.inactivity.task is None


async def test_a_lost_inactivity_claim_rereads_the_due_time_once(
    engine, settings: Settings, truncate_all: None, monkeypatch
) -> None:
    passes = AsyncMock(return_value=0)
    monkeypatch.setattr(runner_module, "run_inactivity", passes)
    claims = AsyncMock(wraps=claim_inactivity_run)
    monkeypatch.setattr(runner_module, "claim_inactivity_run", claims)
    loser = _inactivity_runner(
        engine, settings, monkeypatch, mailer=FakeMailer(), clerk=FakeClerkUsers()
    )
    winner = _inactivity_runner(
        engine, settings, monkeypatch, mailer=FakeMailer(), clerk=FakeClerkUsers()
    )
    # The loser reads "never run" before the winner claims.
    assert await loser.next_due() <= utc_now()

    assert await winner.run_once() == 1
    assert winner.inactivity.task is not None
    await winner.inactivity.task
    assert await loser.run_once() == 0
    assert await loser.run_once() == 0

    assert claims.await_count == 2
    passes.assert_awaited_once()
    assert loser.inactivity.task is None
    assert await loser.next_due() == await winner.next_due()


async def test_stop_cancels_an_inactivity_pass_that_will_not_finish(
    engine, settings: Settings, truncate_all: None, monkeypatch
) -> None:
    monkeypatch.setattr(runner_module, "STOP_TIMEOUT_SECONDS", 0.1)
    started = asyncio.Event()

    async def stuck_pass(*_args: object, **_kwargs: object) -> int:
        started.set()
        await asyncio.Event().wait()
        return 0

    monkeypatch.setattr(runner_module, "run_inactivity", stuck_pass)
    job_runner = _inactivity_runner(
        engine, settings, monkeypatch, mailer=FakeMailer(), clerk=FakeClerkUsers()
    )
    job_runner.start()
    await asyncio.wait_for(started.wait(), timeout=5)
    running = job_runner.inactivity.task
    assert running is not None

    await asyncio.wait_for(job_runner.stop(), timeout=5)
    assert running.cancelled()
    assert job_runner.task is not None
    assert job_runner.task.done()


async def test_stop_waits_for_an_inactivity_pass_that_finishes_in_time(
    engine, settings: Settings, truncate_all: None, monkeypatch
) -> None:
    started, release = asyncio.Event(), asyncio.Event()
    finished: list[bool] = []

    async def short_pass(*_args: object, **_kwargs: object) -> int:
        started.set()
        await release.wait()
        finished.append(True)
        return 0

    monkeypatch.setattr(runner_module, "run_inactivity", short_pass)
    job_runner = _inactivity_runner(
        engine, settings, monkeypatch, mailer=FakeMailer(), clerk=FakeClerkUsers()
    )
    job_runner.start()
    await asyncio.wait_for(started.wait(), timeout=5)
    running = job_runner.inactivity.task
    assert running is not None

    stopping = asyncio.create_task(job_runner.stop())
    await asyncio.wait_for(job_runner.task, timeout=5)
    assert not stopping.done()
    release.set()
    await asyncio.wait_for(stopping, timeout=5)
    assert finished == [True]
    assert not running.cancelled()


async def test_stop_twice_in_a_row_is_safe(
    engine, settings: Settings, truncate_all: None, monkeypatch
) -> None:
    monkeypatch.setattr(runner_module, "STOP_TIMEOUT_SECONDS", 0.1)
    started = asyncio.Event()

    async def stuck_pass(*_args: object, **_kwargs: object) -> int:
        started.set()
        await asyncio.Event().wait()
        return 0

    monkeypatch.setattr(runner_module, "run_inactivity", stuck_pass)
    job_runner = _inactivity_runner(
        engine, settings, monkeypatch, mailer=FakeMailer(), clerk=FakeClerkUsers()
    )
    job_runner.start()
    await asyncio.wait_for(started.wait(), timeout=5)

    await asyncio.wait_for(job_runner.stop(), timeout=5)
    await asyncio.wait_for(job_runner.stop(), timeout=5)
    assert job_runner.inactivity.task is not None
    assert job_runner.inactivity.task.cancelled()


async def test_stop_finishes_the_inactivity_pass_after_the_loop_task_raised(
    engine, settings: Settings, truncate_all: None, monkeypatch, caplog
) -> None:
    monkeypatch.setattr(runner_module, "STOP_TIMEOUT_SECONDS", 0.1)
    started = asyncio.Event()

    async def stuck_pass() -> None:
        started.set()
        await asyncio.Event().wait()

    async def failing_loop() -> None:
        msg = "loop failed"
        raise RuntimeError(msg)

    job_runner = _inactivity_runner(
        engine, settings, monkeypatch, mailer=FakeMailer(), clerk=FakeClerkUsers()
    )
    pass_task = asyncio.create_task(stuck_pass())
    job_runner.inactivity.task = pass_task
    await asyncio.wait_for(started.wait(), timeout=5)
    loop_task = asyncio.create_task(failing_loop())
    job_runner.task = loop_task
    await asyncio.wait({loop_task}, timeout=5)

    with caplog.at_level(logging.ERROR, logger=runner_module.log.name):
        await asyncio.wait_for(job_runner.stop(), timeout=5)
    assert pass_task.cancelled()
    assert "job runner task failed" in caplog.text


async def test_claiming_the_inactivity_run_is_due_once_per_day(engine, verify_session) -> None:
    sessionmaker = make_sessionmaker(engine)
    at = datetime(2027, 3, 1, 9, 0, tzinfo=UTC)
    async with sessionmaker() as session:
        assert await next_inactivity_run(session) is None

    assert await claim_inactivity_run(sessionmaker, at) is True
    assert await claim_inactivity_run(sessionmaker, at) is False
    assert await claim_inactivity_run(sessionmaker, at + RUN_EVERY - timedelta(seconds=1)) is False
    async with sessionmaker() as session:
        assert await next_inactivity_run(session) == at + RUN_EVERY

    assert await claim_inactivity_run(sessionmaker, at + RUN_EVERY) is True
    async with sessionmaker() as session:
        assert await next_inactivity_run(session) == at + 2 * RUN_EVERY


async def test_two_processes_never_claim_the_same_inactivity_run(engine, verify_session) -> None:
    sessionmaker = make_sessionmaker(engine)
    at = datetime(2027, 3, 1, 9, 0, tzinfo=UTC)
    for day in range(3):
        claims = await asyncio.gather(
            *(claim_inactivity_run(sessionmaker, at + day * RUN_EVERY) for _ in range(4))
        )
        assert sorted(claims) == [False, False, False, True]


class _WriteTrackingStore(FakeObjectStore):
    """Records every key a job writes, so a test can prove a job wrote nothing."""

    def __init__(self) -> None:
        super().__init__()
        self.written: list[str] = []
        self.fail_uploads = False

    async def upload(self, path, key: str, content_type: str) -> int:
        if self.fail_uploads:
            msg = "upload failed"
            raise RuntimeError(msg)
        self.written.append(key)
        return await super().upload(path, key, content_type)

    async def copy(self, source: str, target: str) -> None:
        self.written.append(target)
        await super().copy(source, target)


@pytest.fixture
def trim_runner(engine, tmp_path, settings: Settings) -> tuple[JobRunner, _WriteTrackingStore]:
    store = _WriteTrackingStore()
    return JobRunner(make_sessionmaker(engine), store, work_root=tmp_path, settings=settings), store


async def seed_ready(verify_session, store: FakeObjectStore, path, content_type, tmp_path):
    """A recording transcoded to ready over its full source, with no job queued."""
    user = await make_user(verify_session)
    rec = await make_uploaded(verify_session, store, user, path, content_type)
    work = tmp_path / f"seed-{rec.id}"
    work.mkdir()
    await transcode(verify_session, store, rec, work, settings=JOB_SETTINGS)
    await drop_mono_job(verify_session, rec)
    await store.delete(upload_key(user.id, rec.id))
    await verify_session.commit()
    await verify_session.refresh(rec)
    if isinstance(store, _WriteTrackingStore):
        store.written.clear()
    return rec


async def save_trim(verify_session, rec: Recording, start_ms: int, end_ms: int | None) -> None:
    """What a push that changes the trim leaves behind: the new trim and one trim job."""
    rec.trim_start_ms = start_ms
    rec.trim_end_ms = end_ms
    await enqueue_job(verify_session, rec, JobKind.TRIM)
    await verify_session.commit()


async def trim_jobs(verify_session, rec: Recording) -> list[Job]:
    return list(
        await verify_session.scalars(
            select(Job).where(Job.recording_id == rec.id, Job.kind == JobKind.TRIM.value)
        )
    )


async def probe_key(store: FakeObjectStore, key: str, tmp_path) -> int:
    path = tmp_path / f"probe-{uuid.uuid4().hex}"
    path.write_bytes(store.get_bytes(key))
    return (await probe(path)).duration_ms


async def test_trim_cuts_from_original(
    trim_runner, verify_session, media_fixtures, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, media_fixtures["m4a"], "audio/mp4", tmp_path)
    assert rec.original_key is None
    old_playback, old_peaks, old_rev = rec.playback_key, rec.peaks_key, rec.playback_rev
    old_bytes = rec.playback_bytes
    full_audio = store.get_bytes(old_playback)
    seq_before = rec.server_seq
    await save_trim(verify_session, rec, 500, 1500)

    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.state == "ready"
    assert abs(rec.duration_ms - 1000) <= 30
    assert (rec.playback_start_ms, rec.playback_end_ms) == (500, 1500)
    assert rec.playback_rev != old_rev
    assert rec.playback_key == playback_key(rec.user_id, rec.id, rec.playback_rev)
    assert old_playback not in set(store.keys())
    assert old_peaks not in set(store.keys())
    assert rec.playback_key in set(store.keys())
    assert rec.peaks_key in set(store.keys())
    assert rec.playback_bytes < old_bytes
    assert rec.server_seq > seq_before
    # The playback file was the only full copy, so it became the original, byte for byte.
    assert rec.original_key == original_key(rec.user_id, rec.id, "audio/mp4")
    assert store.get_bytes(rec.original_key) == full_audio
    assert rec.original_bytes == len(full_audio)
    assert abs(await probe_key(store, rec.original_key, tmp_path) - 2000) <= 100
    # A kept second at 50 points per second, sliced from the full peaks file.
    assert abs(len(decode_peaks(store.get_bytes(rec.peaks_key))) - 50) <= 1
    assert await trim_jobs(verify_session, rec) == []


async def test_trim_a_piece_cuts_relative_to_its_slice(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    slice_path = dataclasses.replace(FAKE_SOURCES["m4a"], duration_ms=10_000).write(
        tmp_path / "slice.m4a"
    )
    user = await make_user(verify_session)
    rec = await add_recording(
        verify_session, user, "ready", source_offset_ms=5_000, source_duration_ms=15_000
    )
    data = slice_path.read_bytes()
    rec.original_key = original_key(user.id, rec.id, "audio/mp4")
    rec.original_bytes = len(data)
    store.put_bytes(rec.original_key, data, "audio/mp4")
    rec.playback_key = playback_key(user.id, rec.id, REV)
    rec.playback_rev = REV
    rec.playback_mime = PLAYBACK_MIME
    rec.playback_bytes = len(data)
    store.put_bytes(rec.playback_key, data, PLAYBACK_MIME)
    rec.duration_ms = 10_000
    rec.playback_start_ms, rec.playback_end_ms = 5_000, 15_000
    await save_trim(verify_session, rec, 12_000, 14_000)

    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_start_ms, rec.playback_end_ms) == (12_000, 14_000)
    assert abs(rec.duration_ms - 2_000) <= 50
    assert abs(await probe_key(store, rec.playback_key, tmp_path) - 2_000) <= 50


async def test_second_trim_narrows_from_original(
    trim_runner, verify_session, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    await save_trim(verify_session, rec, 200, 1800)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    original = store.get_bytes(rec.original_key)
    first_peaks = decode_peaks(store.get_bytes(rec.peaks_key))

    cut_sources: list[bytes] = []
    real_cut = audio_rewrite_module.cut

    async def recording_cut(source, target, start_ms, end_ms, *, info=None) -> None:
        cut_sources.append(source.read_bytes())
        await real_cut(source, target, start_ms, end_ms, info=info)

    monkeypatch.setattr(audio_rewrite_module, "cut", recording_cut)
    await save_trim(verify_session, rec, 500, 1500)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert abs(rec.duration_ms - 1000) <= 30
    assert (rec.playback_start_ms, rec.playback_end_ms) == (500, 1500)
    assert cut_sources == [original]
    assert store.get_bytes(rec.original_key) == original
    # 500-1500 ms of the source is 300-1300 ms into the first cut's peaks, which
    # start at 200 ms; 50 points per second puts that at points 15 to 65.
    assert decode_peaks(store.get_bytes(rec.peaks_key)) == first_peaks[15:65]


async def test_trim_start_only_with_null_end(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    await save_trim(verify_session, rec, 500, None)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_start_ms, rec.playback_end_ms) == (500, rec.source_duration_ms)
    assert rec.trim_end_ms is None
    assert abs(rec.duration_ms - (rec.source_duration_ms - 500)) <= 30
    assert await trim_jobs(verify_session, rec) == []


async def test_a_trim_past_the_quota_keeps_the_recording_as_it_was(
    engine, tmp_path, settings, verify_session, media_fixtures
) -> None:
    """A trim of an upload with no original must keep a backup the full account has no room for."""
    store = _WriteTrackingStore()
    rec = await seed_ready(verify_session, store, media_fixtures["m4a"], "audio/mp4", tmp_path)
    assert rec.original_key is None
    used = await used_bytes(verify_session, rec.user_id)
    keys = set(store.keys())
    playback = rec.playback_key
    await save_trim(verify_session, rec, 1, None)
    job_runner = _quota_runner(engine, tmp_path, settings, store, used)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.state == "ready"
    assert (rec.playback_key, rec.original_key) == (playback, None)
    assert await used_bytes(verify_session, rec.user_id) == used
    assert set(store.keys()) == keys
    assert await trim_jobs(verify_session, rec) == []


async def test_a_trim_that_stores_less_runs_past_the_quota(
    engine, tmp_path, settings, verify_session, media_fixtures
) -> None:
    store = _WriteTrackingStore()
    rec = await seed_ready(verify_session, store, media_fixtures["wav"], "audio/wav", tmp_path)
    assert rec.original_key is not None
    used = await used_bytes(verify_session, rec.user_id)
    await save_trim(verify_session, rec, 500, 1500)
    # Far past the quota, as a lapsed account's is: even the original alone is over it.
    job_runner = _quota_runner(engine, tmp_path, settings, store, 1)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_start_ms, rec.playback_end_ms) == (500, 1500)
    assert await used_bytes(verify_session, rec.user_id) < used


async def test_trim_keeps_an_existing_original(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    """An upload that was re-encoded already has its raw original; the trim never replaces it."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["wav"], "audio/wav", tmp_path)
    kept_key, kept = rec.original_key, store.get_bytes(rec.original_key)
    await save_trim(verify_session, rec, 500, 1500)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.original_key == kept_key
    assert store.get_bytes(kept_key) == kept
    assert kept_key not in store.written
    assert abs(rec.duration_ms - 1000) <= 30


async def test_trim_failure_keeps_ready(
    trim_runner, verify_session, fake_media, tmp_path, caplog: pytest.LogCaptureFixture
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    old_playback, old_peaks = rec.playback_key, rec.peaks_key
    keys_before = set(store.keys())
    old_state = (rec.playback_rev, rec.playback_start_ms, rec.playback_end_ms, rec.duration_ms)
    await save_trim(verify_session, rec, 500, 1500)
    store.fail_uploads = True
    stmt = select(Job).where(Job.recording_id == rec.id).execution_options(populate_existing=True)
    for _ in range(MAX_ATTEMPTS):
        job = await verify_session.scalar(stmt)
        assert job is not None
        job.locked_until = None
        await verify_session.commit()
        with caplog.at_level(logging.WARNING, logger=attempt_module.__name__):
            assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.state == "ready"
    assert rec.error is None
    assert rec.original_key is None
    assert (rec.playback_key, rec.peaks_key) == (old_playback, old_peaks)
    assert (rec.playback_rev, rec.playback_start_ms, rec.playback_end_ms, rec.duration_ms) == (
        old_state
    )
    # Every attempt copied a backup before its upload failed; none may outlive it.
    assert original_key(rec.user_id, rec.id, "audio/mp4") in store.written
    assert set(store.keys()) == keys_before
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None
    gave_up = [record for record in caplog.records if record.getMessage() == "trim gave up"]
    assert len(gave_up) == 1
    assert gave_up[0].levelno == logging.ERROR
    assert gave_up[0].exc_info is not None
    assert isinstance(gave_up[0].exc_info[1], RuntimeError)


async def test_trim_cleans_up_its_uploads_when_it_fails_late(
    trim_runner, verify_session, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A failure after both uploads must leave no object nothing will ever reference."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    old_playback = rec.playback_key
    await save_trim(verify_session, rec, 500, 1500)
    real_lock_user = trim_module.lock_user

    async def lock_then_fail(session, user_id) -> None:
        await real_lock_user(session, user_id)
        msg = "boom after the lock"
        raise RuntimeError(msg)

    monkeypatch.setattr(trim_module, "lock_user", lock_then_fail)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.playback_key == old_playback
    new_objects = [key for key in store.written if "/playback-" in key or "/peaks-" in key]
    assert len(new_objects) == 2
    assert not set(new_objects) & set(store.keys())
    job = (await trim_jobs(verify_session, rec))[0]
    assert job.attempts == 1


async def test_trim_cancelled_after_its_backup_deletes_it(
    trim_runner, verify_session, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A released trim may never run again, so the backup it copied cannot wait for a retry."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    await save_trim(verify_session, rec, 500, 1500)
    backup = original_key(rec.user_id, rec.id, "audio/mp4")
    reached_lock = asyncio.Event()

    async def hang_at_the_lock(_session, _user_id) -> None:
        reached_lock.set()
        await asyncio.sleep(60)

    monkeypatch.setattr(trim_module, "lock_user", hang_at_the_lock)
    task = asyncio.create_task(job_runner.run_once())
    await asyncio.wait_for(reached_lock.wait(), timeout=10)
    assert await store.head(backup) is not None
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task
    assert await store.head(backup) is None
    job = (await trim_jobs(verify_session, rec))[0]
    assert job.attempts == 0


async def test_trim_skips_deleted_recording(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    await save_trim(verify_session, rec, 500, 1500)
    rec.deleted_at = utc_now()
    await verify_session.commit()
    store.written.clear()
    await job_runner.run_once()
    assert store.written == []
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None
    await job_runner.run_once()
    assert [
        obj.key for obj in await store.list_objects(recording_prefix(rec.user_id, rec.id))
    ] == []


async def test_trim_skips_a_recording_that_already_matches(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    await enqueue_job(verify_session, rec, JobKind.TRIM)
    await verify_session.commit()
    store.written.clear()
    assert await job_runner.run_once() == 1
    assert store.written == []
    assert await trim_jobs(verify_session, rec) == []


async def test_trim_requeues_when_changed_during_job(
    trim_runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A trim saved while the cut runs wins: the stale cut is dropped and a new job queued."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    old = (rec.playback_key, rec.peaks_key, rec.playback_start_ms, rec.playback_end_ms)
    await save_trim(verify_session, rec, 200, 1800)
    real_cut = audio_rewrite_module.cut

    async def push_trim_then_cut(source, target, start_ms, end_ms, *, info=None) -> None:
        async with make_sessionmaker(engine)() as pusher:
            pushed = await pusher.get(Recording, rec.id)
            pushed.trim_start_ms = 500
            pushed.trim_end_ms = 1500
            # The running job already holds the one trim slot, so the push queues nothing.
            assert await enqueue_job(pusher, pushed, JobKind.TRIM) is None
            await pusher.commit()
        await real_cut(source, target, start_ms, end_ms, info=info)

    monkeypatch.setattr(audio_rewrite_module, "cut", push_trim_then_cut)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.trim_start_ms, rec.trim_end_ms) == (500, 1500)
    assert (rec.playback_key, rec.peaks_key, rec.playback_start_ms, rec.playback_end_ms) == old
    stale_cut = [key for key in store.written if "/playback-" in key or "/peaks-" in key]
    assert len(stale_cut) == 2
    assert not set(stale_cut) & set(store.keys())
    assert {old[0], old[1]} <= set(store.keys())
    jobs = await trim_jobs(verify_session, rec)
    assert len(jobs) == 1
    assert jobs[0].attempts == 0

    monkeypatch.setattr(audio_rewrite_module, "cut", real_cut)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_start_ms, rec.playback_end_ms) == (500, 1500)
    assert await trim_jobs(verify_session, rec) == []


async def test_a_stale_trim_past_the_quota_lets_its_backup_go_and_requeues(
    engine, tmp_path, settings, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    store = _WriteTrackingStore()
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    used = await used_bytes(verify_session, rec.user_id)
    keys = set(store.keys())
    await save_trim(verify_session, rec, 200, 1800)
    real_cut = audio_rewrite_module.cut

    async def push_trim_then_cut(source, target, start_ms, end_ms, *, info=None) -> None:
        async with make_sessionmaker(engine)() as pusher:
            pushed = await pusher.get(Recording, rec.id)
            pushed.trim_start_ms, pushed.trim_end_ms = 500, 1500
            await pusher.commit()
        await real_cut(source, target, start_ms, end_ms, info=info)

    monkeypatch.setattr(audio_rewrite_module, "cut", push_trim_then_cut)
    job_runner = _quota_runner(engine, tmp_path, settings, store, used)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.state, rec.original_key) == ("ready", None)
    assert await used_bytes(verify_session, rec.user_id) == used
    assert set(store.keys()) == keys
    assert len(await trim_jobs(verify_session, rec)) == 1


async def test_trim_commits_nothing_when_deleted_during_job(
    trim_runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A recording deleted while its cut runs keeps its files, and the purge takes them all."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    old = (rec.playback_key, rec.peaks_key, rec.playback_rev, rec.playback_start_ms)
    await save_trim(verify_session, rec, 500, 1500)
    real_upload = store.upload

    async def delete_after_the_cut_uploads(path, key: str, content_type: str) -> int:
        size = await real_upload(path, key, content_type)
        if "/peaks-" in key:
            async with make_sessionmaker(engine)() as deleter:
                row = await deleter.get(Recording, rec.id)
                row.deleted_at = utc_now()
                await deleter.commit()
        return size

    monkeypatch.setattr(store, "upload", delete_after_the_cut_uploads)
    job_runner._purge = AsyncMock(return_value=0)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_key, rec.peaks_key, rec.playback_rev, rec.playback_start_ms) == old
    cut = [key for key in store.written if "/playback-" in key or "/peaks-" in key]
    assert len(cut) == 2
    assert not set(cut) & set(store.keys())
    # The backup the cut copied is released too, never named on the deleted row.
    assert rec.original_key is None
    assert original_key(rec.user_id, rec.id, "audio/mp4") not in set(store.keys())
    assert await trim_jobs(verify_session, rec) == []

    del job_runner._purge
    await job_runner.run_once()
    assert [
        obj.key for obj in await store.list_objects(recording_prefix(rec.user_id, rec.id))
    ] == []


async def test_trim_keeps_its_backup_on_a_deleted_row_a_waiting_piece_holds(
    trim_runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A row deleted mid-cut keeps the backup when a piece still waits to be cut from it."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    await save_trim(verify_session, rec, 500, 1500)
    real_upload = store.upload

    async def split_and_delete_after_the_cut_uploads(path, key: str, content_type: str) -> int:
        size = await real_upload(path, key, content_type)
        if "/peaks-" in key:
            async with make_sessionmaker(engine)() as pusher:
                row = await pusher.get(Recording, rec.id)
                row.split_id, row.split_size, row.deleted_at = uuid.uuid4(), 2, utc_now()
                user = await pusher.get(User, rec.user_id)
                await add_recording(
                    pusher,
                    user,
                    "processing",
                    split_from_id=rec.id,
                    created_by_split_id=row.split_id,
                )
                await pusher.commit()
        return size

    monkeypatch.setattr(store, "upload", split_and_delete_after_the_cut_uploads)
    job_runner._purge = AsyncMock(return_value=0)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    backup = original_key(rec.user_id, rec.id, "audio/mp4")
    assert rec.original_key == backup
    assert backup in set(store.keys())


async def test_a_superseded_trim_failure_leaves_the_new_claim_alone(
    trim_runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A trim that outran its lock must not write its failure over the job's new claim."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    await save_trim(verify_session, rec, 500, 1500)
    reclaimed_until = utc_now() + timedelta(hours=1)

    async def reclaim_then_fail(source, target, start_ms, end_ms, *, info=None) -> None:
        async with make_sessionmaker(engine)() as other:
            job = await other.scalar(select(Job).where(Job.recording_id == rec.id))
            job.locked_until = reclaimed_until
            job.attempts += 1
            await other.commit()
        msg = "boom on a stale claim"
        raise RuntimeError(msg)

    monkeypatch.setattr(audio_rewrite_module, "cut", reclaim_then_fail)
    assert await job_runner.run_once() == 1
    [job] = await trim_jobs(verify_session, rec)
    assert job.locked_until == reclaimed_until
    assert job.attempts == 2
    assert job.last_error is None


def _reclaim_then_fail(
    engine, recording_id: uuid.UUID, reclaimed_until: datetime
) -> Callable[..., Awaitable[bytes]]:
    """A fake for a job's slow step: another pass claims the job, then the step fails."""

    async def step(*_args) -> bytes:
        async with make_sessionmaker(engine)() as other:
            job = await other.scalar(select(Job).where(Job.recording_id == recording_id))
            job.locked_until = reclaimed_until
            job.attempts += 1
            await other.commit()
        msg = "boom on a stale claim"
        raise RuntimeError(msg)

    return step


async def test_a_superseded_transcode_failure_leaves_the_new_claim_alone(
    runner, verify_session, engine, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    reclaimed_until = utc_now() + timedelta(hours=1)
    monkeypatch.setattr(
        transcode_module, "build_peaks", _reclaim_then_fail(engine, rec.id, reclaimed_until)
    )
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    # The new claim moved it to processing; the stale failure must not move it back.
    assert rec.state == "processing"
    job = await verify_session.scalar(select(Job).where(Job.recording_id == rec.id))
    assert (job.locked_until, job.attempts, job.last_error) == (reclaimed_until, 2, None)


async def test_a_superseded_peaks_failure_leaves_the_new_claim_alone(
    runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    rec = await seed_ready_for_peaks(verify_session, store, fake_media, tmp_path)
    reclaimed_until = utc_now() + timedelta(hours=1)
    monkeypatch.setattr(
        recording_peaks_module, "build_peaks", _reclaim_then_fail(engine, rec.id, reclaimed_until)
    )
    assert await job_runner.run_once() == 1
    job = await verify_session.scalar(select(Job).where(Job.recording_id == rec.id))
    assert (job.locked_until, job.attempts, job.last_error) == (reclaimed_until, 2, None)


def _finish_elsewhere_then_fail(engine, recording_id: uuid.UUID) -> Callable[..., Awaitable[bytes]]:
    """A fake for a job's slow step: another pass claims and finishes the job, then it fails."""

    async def step(*_args) -> bytes:
        async with make_sessionmaker(engine)() as other:
            job = await other.scalar(select(Job).where(Job.recording_id == recording_id))
            await other.delete(job)
            await other.commit()
        msg = "boom after another pass finished the job"
        raise RuntimeError(msg)

    return step


async def test_a_transcode_failure_after_another_pass_finished_the_job_is_quiet(
    runner, verify_session, engine, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    monkeypatch.setattr(
        transcode_module, "build_peaks", _finish_elsewhere_then_fail(engine, rec.id)
    )
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.state == "processing"
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None


async def test_a_peaks_failure_after_another_pass_finished_the_job_is_quiet(
    runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    rec = await seed_ready_for_peaks(verify_session, store, fake_media, tmp_path)
    monkeypatch.setattr(
        recording_peaks_module, "build_peaks", _finish_elsewhere_then_fail(engine, rec.id)
    )
    assert await job_runner.run_once() == 1
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec.id)) is None


async def test_a_trim_failure_after_another_pass_finished_the_job_is_quiet(
    trim_runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    await save_trim(verify_session, rec, 500, 1500)
    finish = _finish_elsewhere_then_fail(engine, rec.id)

    async def cut(source, target, start_ms, end_ms, *, info=None) -> None:
        await finish()

    monkeypatch.setattr(audio_rewrite_module, "cut", cut)
    assert await job_runner.run_once() == 1
    assert await trim_jobs(verify_session, rec) == []


async def test_trim_writes_back_a_range_it_had_to_clamp(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    """A trim shorter than the minimum is cut at the minimum and stored that way, so no job loops."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    await save_trim(verify_session, rec, 700, 1200)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.trim_start_ms, rec.trim_end_ms) == (700, 1700)
    assert (rec.playback_start_ms, rec.playback_end_ms) == (700, 1700)
    assert await trim_jobs(verify_session, rec) == []


async def test_trim_without_a_cut_writes_nothing(verify_session, fake_media, tmp_path) -> None:
    """A row with no original is only backed up when a cut is about to drop audio."""
    store = _WriteTrackingStore()
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    assert rec.original_key is None
    keys_before = set(store.keys())
    work = tmp_path / "no-cut"
    work.mkdir()
    assert await trim(verify_session, store, rec, work, settings=JOB_SETTINGS) == []
    assert store.written == []
    assert set(store.keys()) == keys_before
    assert rec.original_key is None


async def test_trim_clamped_to_the_playback_range_writes_nothing(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    """An end past the source clamps to the playback range already there: no cut, no backup."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    old_playback = rec.playback_key
    await save_trim(verify_session, rec, 0, rec.source_duration_ms + 5000)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert store.written == []
    assert rec.playback_key == old_playback
    assert rec.original_key is None
    assert rec.trim_end_ms == rec.source_duration_ms
    assert await trim_jobs(verify_session, rec) == []


async def test_trim_requeues_when_peaks_change_during_job(
    trim_runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """A cut sliced from a peaks file the row no longer names is stale."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    await save_trim(verify_session, rec, 500, 1500)
    newer_peaks = peaks_key(rec.user_id, rec.id, new_rev())
    real_cut = audio_rewrite_module.cut

    async def swap_peaks_then_cut(source, target, start_ms, end_ms, *, info=None) -> None:
        async with make_sessionmaker(engine)() as writer:
            row = await writer.get(Recording, rec.id)
            row.peaks_key = newer_peaks
            await writer.commit()
        await real_cut(source, target, start_ms, end_ms, info=info)

    monkeypatch.setattr(audio_rewrite_module, "cut", swap_peaks_then_cut)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.peaks_key == newer_peaks
    assert (rec.playback_start_ms, rec.playback_end_ms) == (0, rec.source_duration_ms)
    stale_cut = [key for key in store.written if "/playback-" in key or "/peaks-" in key]
    assert len(stale_cut) == 2
    assert not set(stale_cut) & set(store.keys())
    assert len(await trim_jobs(verify_session, rec)) == 1


async def test_trim_commit_failure_counts_an_attempt_and_leaves_no_orphans(
    trim_runner, verify_session, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    old_playback, old_peaks = rec.playback_key, rec.peaks_key
    keys_before = set(store.keys())
    await save_trim(verify_session, rec, 500, 1500)

    async def fail_to_queue(session, recording) -> None:
        msg = "boom after the cut"
        raise RuntimeError(msg)

    monkeypatch.setattr(trim_handler, "ensure_trim_job", fail_to_queue)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_key, rec.peaks_key) == (old_playback, old_peaks)
    assert rec.original_key is None
    assert len(store.written) == 3
    assert set(store.keys()) == keys_before
    job = (await trim_jobs(verify_session, rec))[0]
    assert job.attempts == 1
    assert job.last_error == "boom after the cut"


async def test_transcode_commit_failure_counts_an_attempt_and_leaves_no_orphans(
    runner, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    rec = await seed(verify_session, store, fake_media["m4a"], "audio/mp4")
    keys_before = set(store.keys())

    async def fail_to_queue(session, recording) -> None:
        msg = "boom after the transcode"
        raise RuntimeError(msg)

    monkeypatch.setattr(transcode_handler, "ensure_trim_job", fail_to_queue)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.state == "uploaded"
    assert rec.playback_key is None
    assert set(store.keys()) == keys_before
    job = await verify_session.scalar(select(Job).where(Job.recording_id == rec.id))
    assert job.attempts == 1


async def test_ensure_trim_job_skips_a_deleted_recording(
    verify_session, fake_media, tmp_path
) -> None:
    store = FakeObjectStore()
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    rec.trim_start_ms = 500
    rec.deleted_at = utc_now()
    await ensure_trim_job(verify_session, rec)
    await verify_session.commit()
    assert await trim_jobs(verify_session, rec) == []


async def add_loop(session, rec: Recording, start_ms: int, end_ms: int) -> RecordingLoop:
    """A live loop written straight to the table, past the push-time clamp."""
    row = RecordingLoop(
        id=uuid.uuid4(),
        user_id=rec.user_id,
        recording_id=rec.id,
        label=None,
        start_ms=start_ms,
        end_ms=end_ms,
        color=0,
        created_at=utc_now(),
        updated_at=utc_now(),
    )
    session.add(row)
    await session.flush()
    return row


async def test_transcode_reclamps_loops_to_the_measured_length(
    session, fake_media, tmp_path
) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, fake_media["m4a"], "audio/mp4")
    long, outside = (
        await add_loop(session, rec, 500, 30_000),
        await add_loop(session, rec, 30_000, 40_000),
    )
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    await session.refresh(long)
    await session.refresh(outside)
    assert (long.start_ms, long.end_ms) == (500, rec.source_duration_ms)
    assert long.deleted_at is None
    assert outside.deleted_at is not None


async def test_peaks_job_reclamps_loops_to_the_measured_length(
    session, fake_media, tmp_path
) -> None:
    store = FakeObjectStore()
    user = await make_user(session)
    rec = await make_uploaded(session, store, user, fake_media["m4a"], "audio/mp4")
    await transcode(session, store, rec, tmp_path, settings=JOB_SETTINGS)
    await session.refresh(rec)
    rec.duration_ms = None
    rec.source_duration_ms = None
    rec.playback_end_ms = None
    rec.trim_end_ms = None
    await session.flush()
    long = await add_loop(session, rec, 500, 60_000)
    backfill_dir = tmp_path / "backfill"
    backfill_dir.mkdir()
    await build_recording_peaks(session, store, rec, backfill_dir)
    await session.refresh(long)
    assert (long.start_ms, long.end_ms) == (500, rec.source_duration_ms)


async def test_trim_reclamps_loops_to_the_trim_it_wrote(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    past_end = rec.source_duration_ms + 5000
    long = await add_loop(verify_session, rec, 500, past_end - 1000)
    await save_trim(verify_session, rec, 0, past_end)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    await verify_session.refresh(long)
    assert rec.trim_end_ms == rec.source_duration_ms
    assert (long.start_ms, long.end_ms) == (500, rec.source_duration_ms)


async def reencode_jobs(verify_session, rec: Recording) -> list[Job]:
    return list(
        await verify_session.scalars(
            select(Job).where(Job.recording_id == rec.id, Job.kind == JobKind.REENCODE.value)
        )
    )


async def degrade_playback(
    store: FakeObjectStore, verify_session, rec: Recording, tmp_path, bit_rate: int = 96_000
) -> None:
    """Rebuild what the old fixed encode rate left: a playback file far below its original."""
    work = tmp_path / f"degrade-{uuid.uuid4().hex}"
    work.mkdir()
    source, target = work / "original", work / "playback.m4a"
    await store.download(rec.original_key, source)
    start_ms, end_ms = rec.playback_start_ms, rec.playback_end_ms
    fake = read_fake(source)
    if fake is None:
        await media._to_mp4(
            source,
            target,
            "-c:a",
            "aac",
            "-b:a",
            str(bit_rate),
            pre_input_args=("-ss", f"{start_ms}ms", "-to", f"{end_ms}ms"),
        )
    else:
        dataclasses.replace(fake, bit_rate=bit_rate, duration_ms=end_ms - start_ms).write(target)
    playback = await upload_revision(
        store, target, PLAYBACK_MIME, partial(playback_key, rec.user_id, rec.id)
    )
    attach_playback(
        rec,
        playback,
        duration_ms=(await probe(target)).duration_ms,
        start_ms=start_ms,
        end_ms=end_ms,
    )
    await verify_session.commit()
    await verify_session.refresh(rec)
    if isinstance(store, _WriteTrackingStore):
        store.written.clear()


async def queue_reencode(verify_session, rec: Recording) -> None:
    await enqueue_job(verify_session, rec, JobKind.REENCODE)
    await verify_session.commit()


async def probe_bit_rate(store: FakeObjectStore, key: str, tmp_path) -> int | None:
    path = tmp_path / f"probe-{uuid.uuid4().hex}"
    path.write_bytes(store.get_bytes(key))
    return (await probe(path)).bit_rate


async def test_reencode_lifts_a_playback_file_cut_below_its_original(
    trim_runner, verify_session, media_fixtures, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, media_fixtures["m4a_high"], "audio/mp4", tmp_path)
    assert rec.original_key is not None
    await degrade_playback(store, verify_session, rec, tmp_path)
    old_key, old_rev, old_peaks = rec.playback_key, rec.playback_rev, rec.peaks_key
    old_range = (rec.playback_start_ms, rec.playback_end_ms)
    seq_before = rec.server_seq
    await queue_reencode(verify_session, rec)

    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert await probe_bit_rate(store, rec.playback_key, tmp_path) >= 150_000
    assert rec.playback_rev != old_rev
    assert (rec.playback_start_ms, rec.playback_end_ms) == old_range
    assert rec.peaks_key == old_peaks
    assert rec.server_seq > seq_before
    assert old_key not in set(store.keys())
    assert await reencode_jobs(verify_session, rec) == []


async def test_reencode_skips_a_recording_already_at_its_target(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a_high"], "audio/mp4", tmp_path)
    # Under the 192 kbps mono target, but within the margin that counts as reached.
    record_playback_rate(rec, 180_000)
    await verify_session.commit()
    old_rev, seq_before = rec.playback_rev, rec.server_seq
    await queue_reencode(verify_session, rec)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert store.written == []
    assert (rec.playback_rev, rec.server_seq) == (old_rev, seq_before)
    assert await reencode_jobs(verify_session, rec) == []


def record_playback_rate(rec: Recording, bit_rate: int) -> None:
    """Size the row's playback file so its size and duration read as `bit_rate`."""
    rec.playback_bytes = bit_rate * rec.duration_ms // (8 * 1000)


async def test_reencode_discards_a_cut_that_is_no_better(
    trim_runner, verify_session, media_fixtures, tmp_path
) -> None:
    """A current rate under the first gate, but within reach of the cut, isolates the second."""
    job_runner, store = trim_runner
    rec = await seed_ready(
        verify_session, store, media_fixtures["wav_stereo"], "audio/wav", tmp_path
    )
    # Under 90% of the 320 kbps stereo target, and over what the cut measures divided by 1.1.
    record_playback_rate(rec, 275_000)
    await verify_session.commit()
    old_key, old_rev, seq_before = rec.playback_key, rec.playback_rev, rec.server_seq
    await queue_reencode(verify_session, rec)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    cut = [key for key in store.written if "/playback-" in key]
    assert len(cut) == 1
    assert cut[0] not in set(store.keys())
    assert (rec.playback_key, rec.playback_rev, rec.server_seq) == (old_key, old_rev, seq_before)
    assert old_key in set(store.keys())
    assert await reencode_jobs(verify_session, rec) == []


async def test_reencode_past_the_quota_keeps_the_current_file(
    engine, tmp_path, settings, verify_session, media_fixtures
) -> None:
    store = _WriteTrackingStore()
    rec = await seed_ready(verify_session, store, media_fixtures["m4a_high"], "audio/mp4", tmp_path)
    await degrade_playback(store, verify_session, rec, tmp_path)
    used = await used_bytes(verify_session, rec.user_id)
    old = (rec.playback_key, rec.playback_rev, rec.playback_bytes, rec.server_seq)
    await queue_reencode(verify_session, rec)
    job_runner = _quota_runner(engine, tmp_path, settings, store, used)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_key, rec.playback_rev, rec.playback_bytes, rec.server_seq) == old
    assert [key for key in store.written if key in set(store.keys())] == []
    assert await used_bytes(verify_session, rec.user_id) == used
    assert await reencode_jobs(verify_session, rec) == []


async def test_reencode_never_targets_more_than_the_original_has(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    """A playback file copied from a low-rate original is already all the original holds."""
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    assert rec.original_key is None
    rec.original_key = original_key(rec.user_id, rec.id, "audio/mp4")
    store.put_bytes(rec.original_key, store.get_bytes(rec.playback_key), "audio/mp4")
    await verify_session.commit()
    old_rev, seq_before = rec.playback_rev, rec.server_seq
    await queue_reencode(verify_session, rec)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert store.written == []
    assert (rec.playback_rev, rec.server_seq) == (old_rev, seq_before)
    assert await reencode_jobs(verify_session, rec) == []


async def test_reencode_skips_a_row_with_no_playback_size(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a_high"], "audio/mp4", tmp_path)
    await degrade_playback(store, verify_session, rec, tmp_path)
    rec.playback_bytes = None
    await verify_session.commit()
    old_rev, seq_before = rec.playback_rev, rec.server_seq
    await queue_reencode(verify_session, rec)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert store.written == []
    assert (rec.playback_rev, rec.server_seq) == (old_rev, seq_before)
    assert await reencode_jobs(verify_session, rec) == []


async def test_reencode_logs_its_outcome(
    trim_runner, verify_session, fake_media, tmp_path, caplog: pytest.LogCaptureFixture
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a_high"], "audio/mp4", tmp_path)
    await degrade_playback(store, verify_session, rec, tmp_path)
    await queue_reencode(verify_session, rec)
    with caplog.at_level(logging.INFO, logger=reencode_module.__name__):
        assert await job_runner.run_once() == 1
    [record] = [r for r in caplog.records if r.name == reencode_module.__name__]
    assert record.recording == str(rec.id)
    assert record.outcome == "replaced"
    assert record.target_bps == 192_000
    assert record.source_bps > record.current_bps
    assert record.cut_bps >= 1.1 * record.current_bps


async def test_reencode_logs_no_replacement_when_its_commit_fails(
    trim_runner,
    verify_session,
    fake_media,
    tmp_path,
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a_high"], "audio/mp4", tmp_path)
    await degrade_playback(store, verify_session, rec, tmp_path)
    old = (rec.playback_key, rec.playback_rev, rec.server_seq)
    await queue_reencode(verify_session, rec)
    real_reencode = reencode_handler.reencode

    async def reencode_then_fail_commit(session, *args, **kwargs) -> reencode_module.Replacement:
        replacement = await real_reencode(session, *args, **kwargs)
        assert replacement is not None
        real_commit = session.commit

        async def fail_once() -> None:
            session.commit = real_commit
            msg = "boom at commit"
            raise RuntimeError(msg)

        session.commit = fail_once
        return replacement

    monkeypatch.setattr(reencode_handler, "reencode", reencode_then_fail_commit)
    with caplog.at_level(logging.INFO, logger=reencode_module.__name__):
        assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_key, rec.playback_rev, rec.server_seq) == old
    assert [r for r in caplog.records if r.name == reencode_module.__name__] == []
    [job] = await reencode_jobs(verify_session, rec)
    assert job.last_error == "boom at commit"


async def test_claim_takes_every_other_kind_before_a_reencode(runner, verify_session) -> None:
    job_runner, _ = runner
    user = await make_user(verify_session)
    backfill = await add_recording(verify_session, user, "ready")
    uploaded = await add_recording(verify_session, user, "uploaded")
    earlier = utc_now() - timedelta(minutes=1)
    verify_session.add(
        Job(
            recording_id=backfill.id,
            user_id=user.id,
            kind=JobKind.REENCODE.value,
            created_at=earlier,
        )
    )
    verify_session.add(Job(recording_id=uploaded.id, user_id=user.id, created_at=utc_now()))
    await verify_session.commit()
    first = await job_runner._claim()
    assert first is not None
    assert (first.recording_id, first.kind) == (uploaded.id, JobKind.TRANSCODE.value)
    second = await job_runner._claim()
    assert second is not None
    assert (second.recording_id, second.kind) == (backfill.id, JobKind.REENCODE.value)


async def _queue(verify_session, user, kind: JobKind, minutes_ago: int) -> Job:
    recording = await add_recording(
        verify_session, user, "ready" if kind is JobKind.REENCODE else "uploaded"
    )
    job = Job(
        recording_id=recording.id,
        user_id=user.id,
        kind=kind.value,
        created_at=utc_now() - timedelta(minutes=minutes_ago),
    )
    verify_session.add(job)
    await verify_session.commit()
    return job


@dataclasses.dataclass(frozen=True)
class _Queued:
    """One job of a claim-order case, named by its account and its place in that account's line."""

    account: str
    index: int
    kind: JobKind
    minutes_ago: int
    # Queued once this many claims have run, for an account that arrives mid-burst.
    after_claims: int = 0

    @property
    def name(self) -> str:
        return f"{self.account}{self.index}"


def _burst(account: str, kind: JobKind, *minutes_ago: int) -> list[_Queued]:
    return [_Queued(account, i, kind, ago) for i, ago in enumerate(minutes_ago)]


def _paced_runner(
    engine, tmp_path, settings: Settings, place_lookups_per_minute: int | None
) -> JobRunner:
    if place_lookups_per_minute is not None:
        settings = settings.model_copy(
            update={"place_lookups_per_minute": place_lookups_per_minute}
        )
    return JobRunner(
        make_sessionmaker(engine), FakeObjectStore(), work_root=tmp_path, settings=settings
    )


async def _queue_uploaded(
    verify_session, store: FakeObjectStore, user: User, source: Path, minutes_ago: int
) -> Recording:
    """Queue a transcode of an uploaded file, for a test that runs the real handler."""
    rec = await make_uploaded(verify_session, store, user, source, "audio/mp4")
    verify_session.add(
        Job(
            recording_id=rec.id,
            user_id=user.id,
            created_at=utc_now() - timedelta(minutes=minutes_ago),
        )
    )
    await verify_session.commit()
    return rec


@dataclasses.dataclass(frozen=True)
class _ClaimCase:
    queued: list[_Queued]
    # The claimed names in order; None where nothing was claimable.
    expected: tuple[str | None, ...]
    # Delete each claimed job before the next claim, as a handler does when it succeeds.
    finish_each: bool = True
    place_lookups_per_minute: int | None = None


_T, _R, _P = JobKind.TRANSCODE, JobKind.REENCODE, JobKind.PLACE
_THREE_ACCOUNTS = [
    *_burst("a", _T, 60, 50, 40, 30, 20, 10),
    _Queued("b", 0, _T, 5),
    _Queued("c", 0, _T, 1),
]
_ROTATION = ("a0", "b0", "c0", "a1", "a2", "a3", "a4", "a5")


@pytest.mark.parametrize(
    "case",
    [
        pytest.param(
            _ClaimCase(_THREE_ACCOUNTS, _ROTATION, finish_each=False),
            id="claimed-jobs-still-queued",
        ),
        pytest.param(
            _ClaimCase(_THREE_ACCOUNTS, _ROTATION), id="each-job-finishes-before-the-next-claim"
        ),
        pytest.param(
            _ClaimCase(
                [*_burst("a", _R, 30, 20, 10), _Queued("b", 0, _R, 0)], ("a0", "b0", "a1", "a2")
            ),
            id="background-jobs-rotate-too",
        ),
        pytest.param(
            _ClaimCase(
                [
                    *_burst("a", _T, 40, 30, 20, 10),
                    _Queued("c", 0, _T, 5),
                    _Queued("b", 0, _T, 0, after_claims=3),
                ],
                ("a0", "c0", "a1", "b0", "a2", "a3"),
            ),
            id="a-late-account-claims-next",
        ),
        pytest.param(
            _ClaimCase(
                [
                    *_burst("a", _R, 30, 20),
                    _Queued("b", 1, _R, 10),
                    _Queued("a", 2, _T, 5),
                    _Queued("b", 2, _T, 0),
                ],
                ("a2", "b2", "a0", "b1", "a1"),
            ),
            id="foreground-before-background",
        ),
        pytest.param(
            _ClaimCase(
                [*_burst("a", _P, 30, 20), _Queued("a", 2, _R, 10), _Queued("b", 0, _R, 5)],
                ("a0", "b0", "a2", None),
                place_lookups_per_minute=1,
            ),
            id="held-place-jobs-block-no-other-job",
        ),
    ],
)
async def test_claim_round_robins_across_users(
    engine, tmp_path, settings: Settings, verify_session, case: _ClaimCase
) -> None:
    job_runner = _paced_runner(engine, tmp_path, settings, case.place_lookups_per_minute)
    accounts = dict.fromkeys(spec.account for spec in case.queued)
    users = {account: await make_user(verify_session) for account in accounts}
    names: dict[uuid.UUID, str] = {}
    claimed: list[str | None] = []
    for claims in range(len(case.expected)):
        for spec in case.queued:
            if spec.after_claims == claims:
                job = await _queue(verify_session, users[spec.account], spec.kind, spec.minutes_ago)
                names[job.id] = spec.name
        job = await job_runner._claim()
        claimed.append(names[job.id] if job else None)
        if job is not None and case.finish_each:
            await verify_session.execute(delete(Job).where(Job.id == job.id))
            await verify_session.commit()
    assert claimed == list(case.expected)


async def test_another_account_s_job_runs_before_a_burst_finishes(
    runner, verify_session, fake_media
) -> None:
    job_runner, store = runner
    busy, other = await make_user(verify_session), await make_user(verify_session)
    source = fake_media["m4a"]
    burst = [
        await _queue_uploaded(verify_session, store, busy, source, minutes_ago)
        for minutes_ago in (30, 20, 10)
    ]
    late = await _queue_uploaded(verify_session, store, other, source, 0)
    finished: list[uuid.UUID] = []
    for _ in range(4):
        assert await job_runner.run_once() == 1
        ready = await verify_session.scalars(
            select(Recording.id)
            .where(Recording.state == "ready")
            .execution_options(populate_existing=True)
        )
        finished += [rec_id for rec_id in ready if rec_id not in finished]
    assert finished == [burst[0].id, late.id, burst[1].id, burst[2].id]


async def test_claim_holds_back_place_lookups_past_the_user_s_pace(
    engine, tmp_path, settings: Settings, verify_session
) -> None:
    job_runner = _paced_runner(engine, tmp_path, settings, 2)
    busy, other = await make_user(verify_session), await make_user(verify_session)
    burst = [
        await _queue(verify_session, busy, JobKind.PLACE, minutes_ago)
        for minutes_ago in (30, 20, 10)
    ]
    late = await _queue(verify_session, other, JobKind.PLACE, 0)
    claimed = [await job_runner._claim() for _ in range(4)]
    assert [job.id if job else None for job in claimed] == [
        burst[0].id,
        late.id,
        burst[1].id,
        None,
    ]
    held = await verify_session.get(Job, burst[2].id, populate_existing=True)
    assert held is not None
    assert held.locked_until is not None
    assert held.locked_until > utc_now()
    assert held.attempts == 0


async def test_runners_claiming_at_once_never_share_a_job(
    engine, tmp_path, settings: Settings, verify_session
) -> None:
    sessionmaker = make_sessionmaker(engine)
    runners = [
        JobRunner(sessionmaker, FakeObjectStore(), work_root=tmp_path, settings=settings)
        for _ in range(4)
    ]
    users = [await make_user(verify_session) for _ in range(3)]
    queued = {
        (await _queue(verify_session, user, JobKind.TRANSCODE, minutes_ago)).id
        for user in users
        for minutes_ago in range(4)
    }
    claimed = [
        job.id
        for _ in range(3)
        for job in await asyncio.gather(*(runner._claim() for runner in runners))
        if job is not None
    ]
    assert sorted(claimed) == sorted(queued)


async def test_holding_an_account_s_place_jobs_skips_one_another_runner_holds(
    engine, tmp_path, settings: Settings, verify_session
) -> None:
    job_runner = _paced_runner(engine, tmp_path, settings, 1)
    busy = await make_user(verify_session)
    first = await _queue(verify_session, busy, JobKind.PLACE, 20)
    taken = await _queue(verify_session, busy, JobKind.PLACE, 10)
    job_runner._place_pace.hit(busy.id)
    async with AsyncSession(bind=engine) as other_runner, other_runner.begin():
        await other_runner.execute(select(Job).where(Job.id == taken.id).with_for_update())
        async with asyncio.timeout(10):
            assert await job_runner._claim_next() == (False, None)
    held = await verify_session.get(Job, first.id, populate_existing=True)
    assert held is not None
    assert held.locked_until is not None
    untouched = await verify_session.get(Job, taken.id, populate_existing=True)
    assert untouched is not None
    assert untouched.locked_until is None


@pytest.mark.parametrize(
    ("user_lock", "claims_recorded"),
    [
        pytest.param({}, 0, id="account-being-deleted"),
        pytest.param({"key_share": True}, 1, id="account-row-being-updated"),
    ],
)
async def test_a_claim_never_waits_on_its_account_s_row(
    runner, verify_session, user_lock: dict[str, bool], claims_recorded: int
) -> None:
    job_runner, _ = runner
    user = await make_user(verify_session)
    job = await _queue(verify_session, user, JobKind.TRANSCODE, 0)
    async with AsyncSession(bind=verify_session.bind) as holder, holder.begin():
        await holder.execute(select(User).where(User.id == user.id).with_for_update(**user_lock))
        async with asyncio.timeout(10):
            claimed = await job_runner._claim()
    assert claimed is not None
    assert claimed.id == job.id
    recorded = await verify_session.scalars(
        select(JobLastClaim).where(JobLastClaim.user_id == user.id)
    )
    assert len(recorded.all()) == claims_recorded


async def test_an_account_past_its_place_pace_has_its_backlog_held_in_one_pass(
    engine, tmp_path, settings: Settings, verify_session, monkeypatch
) -> None:
    job_runner = _paced_runner(engine, tmp_path, settings, 1)
    busy = await make_user(verify_session)
    backlog = [
        await _queue(verify_session, busy, JobKind.PLACE, minutes_ago)
        for minutes_ago in range(5, 0, -1)
    ]
    assert await job_runner._claim() is not None
    passes = 0
    claim_next = job_runner._claim_next

    async def counted() -> tuple[bool, Job | None]:
        nonlocal passes
        passes += 1
        return await claim_next()

    monkeypatch.setattr(job_runner, "_claim_next", counted)
    assert await job_runner._claim() is None
    # One pass holds the whole backlog, and one more finds nothing left to claim.
    assert passes == 2
    for job in backlog[1:]:
        held = await verify_session.get(Job, job.id, populate_existing=True)
        assert held is not None
        assert held.locked_until is not None
        assert held.attempts == 0


async def test_reencode_drops_a_recording_with_no_original(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a"], "audio/mp4", tmp_path)
    assert rec.original_key is None
    await queue_reencode(verify_session, rec)
    assert await job_runner.run_once() == 1
    assert store.written == []
    assert await reencode_jobs(verify_session, rec) == []


async def test_reencode_drops_a_deleted_recording(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a_high"], "audio/mp4", tmp_path)
    await degrade_playback(store, verify_session, rec, tmp_path)
    await queue_reencode(verify_session, rec)
    rec.deleted_at = utc_now()
    await verify_session.commit()
    job_runner._purge = AsyncMock(return_value=0)
    assert await job_runner.run_once() == 1
    assert store.written == []
    assert await reencode_jobs(verify_session, rec) == []


async def test_reencode_is_stale_when_a_trim_lands_during_the_job(
    trim_runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a_high"], "audio/mp4", tmp_path)
    await degrade_playback(store, verify_session, rec, tmp_path)
    await queue_reencode(verify_session, rec)
    concurrent_key = playback_key(rec.user_id, rec.id, new_rev())
    real_rewrite = reencode_module.rewrite_playback

    async def trim_lands_then_rewrite(*args, **kwargs) -> tuple[Revision, Probe]:
        result = await real_rewrite(*args, **kwargs)
        async with make_sessionmaker(engine)() as trimmer:
            row = await trimmer.get(Recording, rec.id)
            row.trim_start_ms = 500
            row.playback_key = concurrent_key
            await trimmer.commit()
        return result

    monkeypatch.setattr(reencode_module, "rewrite_playback", trim_lands_then_rewrite)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert rec.playback_key == concurrent_key
    cut = [key for key in store.written if "/playback-" in key]
    assert len(cut) == 1
    assert cut[0] not in set(store.keys())
    assert await reencode_jobs(verify_session, rec) == []


async def test_reencode_drops_a_recording_with_no_playback_range(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a_high"], "audio/mp4", tmp_path)
    await degrade_playback(store, verify_session, rec, tmp_path)
    rec.playback_start_ms = None
    rec.playback_end_ms = None
    await queue_reencode(verify_session, rec)
    assert await job_runner.run_once() == 1
    assert store.written == []
    assert await reencode_jobs(verify_session, rec) == []


async def test_reencode_is_stale_when_the_recording_is_deleted_during_the_job(
    trim_runner, verify_session, engine, fake_media, tmp_path, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a_high"], "audio/mp4", tmp_path)
    await degrade_playback(store, verify_session, rec, tmp_path)
    old = (rec.playback_key, rec.playback_rev, rec.server_seq)
    await queue_reencode(verify_session, rec)
    real_rewrite = reencode_module.rewrite_playback

    async def delete_then_rewrite(*args, **kwargs) -> tuple[Revision, Probe]:
        result = await real_rewrite(*args, **kwargs)
        async with make_sessionmaker(engine)() as deleter:
            row = await deleter.get(Recording, rec.id)
            row.deleted_at = utc_now()
            await deleter.commit()
        return result

    monkeypatch.setattr(reencode_module, "rewrite_playback", delete_then_rewrite)
    job_runner._purge = AsyncMock(return_value=0)
    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_key, rec.playback_rev, rec.server_seq) == old
    assert old[0] in set(store.keys())
    cut = [key for key in store.written if "/playback-" in key]
    assert len(cut) == 1
    assert cut[0] not in set(store.keys())
    assert await reencode_jobs(verify_session, rec) == []


async def test_reencode_failure_leaves_the_recording_playing(
    trim_runner, verify_session, fake_media, tmp_path
) -> None:
    job_runner, store = trim_runner
    rec = await seed_ready(verify_session, store, fake_media["m4a_high"], "audio/mp4", tmp_path)
    await degrade_playback(store, verify_session, rec, tmp_path)
    old = (rec.playback_key, rec.playback_rev, rec.state, rec.server_seq)
    await queue_reencode(verify_session, rec)
    store.fail_uploads = True

    assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_key, rec.playback_rev, rec.state, rec.server_seq) == old
    [job] = await reencode_jobs(verify_session, rec)
    assert job.attempts == 1
    assert job.last_error is not None

    stmt = select(Job).where(Job.recording_id == rec.id).execution_options(populate_existing=True)
    for _ in range(MAX_ATTEMPTS - 1):
        job = await verify_session.scalar(stmt)
        job.locked_until = None
        await verify_session.commit()
        assert await job_runner.run_once() == 1
    await verify_session.refresh(rec)
    assert (rec.playback_key, rec.playback_rev, rec.state, rec.server_seq) == old
    assert rec.error is None
    assert await reencode_jobs(verify_session, rec) == []


UPLOAD_PLACE = (36.661234567, -80.923912345)
UPLOAD_DATE = datetime(2024, 6, 1, 23, 30, tzinfo=UTC)


def _tagged_probe(
    monkeypatch: pytest.MonkeyPatch,
    *,
    location: tuple[float, float] | None = UPLOAD_PLACE,
    created_at: datetime | None = UPLOAD_DATE,
) -> None:
    """Make every probe report the given place and date, as a phone's file would."""
    real_probe = transcode_module.probe

    async def tagged(path) -> Probe:
        return dataclasses.replace(await real_probe(path), location=location, created_at=created_at)

    monkeypatch.setattr(transcode_module, "probe", tagged)


async def _seed_upload(verify_session, store, sources, **fields) -> Recording:
    user = await make_user(verify_session)
    rec = await make_uploaded(verify_session, store, user, sources["m4a"], "audio/mp4")
    for key, value in fields.items():
        setattr(rec, key, value)
    verify_session.add(Job(recording_id=rec.id, user_id=user.id))
    await verify_session.commit()
    return rec


async def _kinds(verify_session, rec: Recording) -> list[str]:
    """The jobs queued for `rec`, past the mono job every transcode queues."""
    jobs = await verify_session.scalars(
        select(Job).where(Job.recording_id == rec.id, Job.kind != JobKind.MONO.value)
    )
    return [job.kind for job in jobs]


async def test_transcode_takes_an_uploads_place_and_date(
    runner, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    _tagged_probe(monkeypatch)
    rec = await _seed_upload(verify_session, store, fake_media)

    await job_runner.run_once()

    await verify_session.refresh(rec)
    assert (rec.place_lat, rec.place_lon) == UPLOAD_PLACE
    assert (rec.place_name, rec.place_accuracy_m) == (None, None)
    assert rec.place_origin == "file"
    assert (rec.recorded_at, rec.recorded_precision) == (UPLOAD_DATE, "time")
    assert await _kinds(verify_session, rec) == [JobKind.PLACE.value]


async def test_transcode_keeps_an_uploads_own_place_and_date(
    runner, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    _tagged_probe(monkeypatch)
    own_date = datetime(2020, 1, 1, tzinfo=UTC)
    rec = await _seed_upload(
        verify_session,
        store,
        fake_media,
        place_lat=52.8436,
        place_lon=-8.9864,
        place_origin="picked",
        place_name="Ennis, Ireland",
        recorded_at=own_date,
        recorded_precision="year",
    )

    await job_runner.run_once()

    await verify_session.refresh(rec)
    assert (rec.place_lat, rec.place_lon, rec.place_name) == (52.8436, -8.9864, "Ennis, Ireland")
    assert (rec.recorded_at, rec.recorded_precision) == (own_date, "year")
    assert await _kinds(verify_session, rec) == []


async def test_transcode_never_reads_a_place_or_date_for_a_microphone_recording(
    runner, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    _tagged_probe(monkeypatch)
    rec = await _seed_upload(
        verify_session, store, fake_media, source="microphone", recorded_at=None
    )

    await job_runner.run_once()

    await verify_session.refresh(rec)
    assert (rec.place_lat, rec.place_lon) == (None, None)
    assert rec.recorded_at is None
    assert await _kinds(verify_session, rec) == []


async def test_transcode_keeps_a_place_and_date_pushed_during_the_job(
    runner, verify_session, engine, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    _tagged_probe(monkeypatch)
    rec = await _seed_upload(verify_session, store, fake_media)
    pushed_date = datetime(2019, 5, 1, tzinfo=UTC)
    real_build_peaks = transcode_module.build_peaks

    async def push_then_build(source) -> bytes:
        async with make_sessionmaker(engine)() as pusher:
            pushed = await pusher.get(Recording, rec.id)
            pushed.place_lat, pushed.place_lon = 52.8436, -8.9864
            pushed.place_origin = "picked"
            pushed.place_name = "Ennis, Ireland"
            pushed.recorded_at, pushed.recorded_precision = pushed_date, "month"
            await pusher.commit()
        return await real_build_peaks(source)

    monkeypatch.setattr(transcode_module, "build_peaks", push_then_build)

    await job_runner.run_once()

    await verify_session.refresh(rec)
    assert (rec.place_lat, rec.place_lon, rec.place_name) == (52.8436, -8.9864, "Ennis, Ireland")
    assert (rec.recorded_at, rec.recorded_precision) == (pushed_date, "month")
    assert await _kinds(verify_session, rec) == []


async def test_transcode_of_an_untagged_upload_sets_no_place_or_date(
    runner, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    _tagged_probe(monkeypatch, location=None, created_at=None)
    rec = await _seed_upload(verify_session, store, fake_media)

    await job_runner.run_once()

    await verify_session.refresh(rec)
    assert rec.state == "ready"
    assert (rec.place_lat, rec.recorded_at) == (None, None)
    assert await _kinds(verify_session, rec) == []


async def test_transcode_takes_an_uploads_date_when_it_has_only_a_place(
    runner, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    _tagged_probe(monkeypatch)
    rec = await _seed_upload(
        verify_session,
        store,
        fake_media,
        place_lat=52.8436,
        place_lon=-8.9864,
        place_origin="picked",
        place_name="Ennis, Ireland",
    )

    await job_runner.run_once()

    await verify_session.refresh(rec)
    assert (rec.place_lat, rec.place_lon, rec.place_name) == (52.8436, -8.9864, "Ennis, Ireland")
    assert (rec.recorded_at, rec.recorded_precision) == (UPLOAD_DATE, "time")
    assert await _kinds(verify_session, rec) == []


async def test_transcode_takes_an_uploads_place_when_it_has_only_a_date(
    runner, verify_session, fake_media, monkeypatch: pytest.MonkeyPatch
) -> None:
    job_runner, store = runner
    _tagged_probe(monkeypatch)
    own_date = datetime(2020, 1, 1, tzinfo=UTC)
    rec = await _seed_upload(
        verify_session, store, fake_media, recorded_at=own_date, recorded_precision="year"
    )

    await job_runner.run_once()

    await verify_session.refresh(rec)
    assert (rec.place_lat, rec.place_lon, rec.place_accuracy_m) == (*UPLOAD_PLACE, None)
    assert (rec.recorded_at, rec.recorded_precision) == (own_date, "year")
    assert await _kinds(verify_session, rec) == [JobKind.PLACE.value]
