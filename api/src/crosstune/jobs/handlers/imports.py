"""Fetch an imported recording's audio into its upload object and queue a transcode."""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import TYPE_CHECKING

from crosstune.db.base import bump_server_seq
from crosstune.files.quota import OVER_QUOTA, room_bytes
from crosstune.jobs.attempt import (
    attempt_timeout,
    fail_recording,
    load_claimed,
    load_locked,
    reload,
    still_claimed,
)
from crosstune.jobs.importer import (
    IMPORT_MIME,
    ImportRefused,
    fetch_import,
)
from crosstune.models import Job, Recording
from crosstune.names import names_text, split_name_text, tidy_names
from crosstune.places.names import whole_characters
from crosstune.recordings.service import enqueue_transcode
from crosstune.storage.store import upload_key
from crosstune.vocabulary import (
    LIMITS,
    MAX_NAMES,
    SLIPPERY_HILL_SOURCE_NAME,
    RecordingPrecision,
)

if TYPE_CHECKING:
    import httpx2
    from sqlalchemy.ext.asyncio import AsyncSession

    from crosstune.jobs.attempt import JobContext
    from crosstune.jobs.importer import FetchedImport

log = logging.getLogger(__name__)


@dataclass
class _ImportWrite:
    """How far an import got toward its upload object, for cleanup after a failure."""

    key: str
    written: bool = False
    committing: bool = False
    committed: bool = False


async def run(ctx: JobContext, job: Job) -> None:
    """Fetch an imported recording's audio into its upload object and queue a transcode.

    The download and the bucket write run with no transaction open and no lock held,
    so the user's pushes never wait on Slippery-Hill or the bucket. Only then does a
    transaction take the user's lock, check the quota, and hand the recording to a
    transcode, so two imports can't both fit in the same free space. Any failure
    between the write and that commit deletes the object.
    """
    async with ctx.sessionmaker() as session:
        async with session.begin():
            prepared = await load_claimed(
                session, job, done=lambda recording: recording.deleted_at is not None
            )
        if prepared is None:
            return
        recording, _ = prepared
        write = _ImportWrite(key=upload_key(recording.user_id, recording.id))
        with ctx.work_dir() as folder:
            try:
                async with attempt_timeout():
                    path = Path(folder) / "import"
                    fetched = await _fetch_within_room(ctx, session, recording, path)
                    write.written = True
                    await ctx.store.upload(path, write.key, IMPORT_MIME)
                    await _commit(ctx, session, job, fetched, write)
            except asyncio.CancelledError:
                # A commit the cancel interrupted may have landed and queued a transcode
                # of this file, so only an upload that never reached a commit is removed.
                if write.written and not write.committing:
                    await ctx.delete_stale(write.key)
                raise
            except Exception as exc:  # noqa: BLE001 -- any import failure is a job failure, not a crash
                current: Recording | None = None
                async with session.begin():
                    current = await reload(session, Recording, job.recording_id)
                    stored_job = await reload(session, Job, job.id)
                    if current is not None and still_claimed(stored_job, job):
                        await fail_recording(
                            session, stored_job, current, exc, retry_state="processing"
                        )
                if write.written:
                    await _discard_upload(ctx, current, write.key)
                return
        if write.written and not write.committed:
            async with session.begin():
                current = await reload(session, Recording, job.recording_id)
            await _discard_upload(ctx, current, write.key)


async def _fetch_within_room(
    ctx: JobContext, session: AsyncSession, recording: Recording, path: Path
) -> FetchedImport:
    """Download the import only while the owner's quota has room.

    The quota check under the lock in `_commit` stays the one that counts; this one keeps
    an account with no room from making the server download, store, and delete a file.

    Raises:
        ImportRefused: When the account has no room left.
    """
    async with session.begin():
        room = await room_bytes(session, recording.user_id, ctx.settings, exclude=(recording.id,))
    if room <= 0:
        raise ImportRefused(OVER_QUOTA)
    return await fetch_import(
        _client(ctx),
        recording,
        path,
        max_bytes=ctx.settings.recording_max_file_bytes,
        room_bytes=room,
        timeout=ctx.settings.link_resolve_timeout_seconds,
    )


def _client(ctx: JobContext) -> httpx2.AsyncClient:
    if ctx.http_client is None:
        msg = "the job runner has no HTTP client for imports"
        raise RuntimeError(msg)
    return ctx.http_client


async def _commit(
    ctx: JobContext, session: AsyncSession, job: Job, fetched: FetchedImport, write: _ImportWrite
) -> None:
    """Under the user's lock, check the quota and hand the uploaded file to a transcode.

    Dates the recording from its page's year unless it already has a recorded date, and
    names its players, one per name in the page's artist, when the page names one and the
    recording has no player names yet. Fills its source and link when it has neither and
    no one has edited the recording since its creation, since an empty source on an edited
    recording is one a person cleared. The user may have set any of these while the file
    downloaded. Leaves `write.committed` false when the job is no longer this attempt's to
    finish.

    Raises:
        ImportRefused: When the file would take the user past their quota.
    """
    async with session.begin():
        prepared = await load_locked(session, job)
        if prepared is None:
            return
        recording, stored_job = prepared
        room = await room_bytes(session, recording.user_id, ctx.settings, exclude=(recording.id,))
        if fetched.size > room:
            raise ImportRefused(OVER_QUOTA)
        if fetched.year is not None and recording.recorded_at is None:
            recording.recorded_at = datetime(fetched.year, 1, 1, tzinfo=UTC)
            recording.recorded_precision = RecordingPrecision.YEAR.value
        if fetched.artist is not None and not recording.player_names:
            names = [
                whole_characters(name, LIMITS["recordings"]["player_names"]).rstrip()
                for name in split_name_text(fetched.artist)
            ]
            recording.player_names = tidy_names(names)[:MAX_NAMES]
            recording.players = names_text(recording.player_names, LIMITS["recordings"]["players"])
        if (
            recording.source_name is None
            and recording.source_url is None
            and _untouched_since_creation(recording)
        ):
            recording.source_name = SLIPPERY_HILL_SOURCE_NAME
            recording.source_url = recording.origin_url
        recording.playback_bytes = fetched.size
        recording.state = "uploaded"
        recording.error = None
        bump_server_seq(recording)
        await session.delete(stored_job)
        await enqueue_transcode(session, recording)
        write.committing = True
    write.committed = True


def _untouched_since_creation(recording: Recording) -> bool:
    """Whether no client edit has reached the recording since the client created it.

    Only a client push moves a recording's `updated_at`, and a client creates a row with
    both stamps equal. A push caps both at one ceiling, so a fast clock's create stays equal
    and its later edit, capped to a later ceiling, does not.
    """
    return recording.updated_at == recording.created_at


async def _discard_upload(ctx: JobContext, recording: Recording | None, key: str) -> None:
    """Delete an import's upload object unless the row shows a landed commit using it.

    A commit that raised can still have landed, and another pass may have finished
    the job. Only that commit sets `playback_bytes`, and the transcode it queued may
    already have moved the row on to `processing` or `failed` while it still needs
    the file.
    """
    if recording is None or recording.playback_bytes is None:
        await ctx.delete_stale(key)
