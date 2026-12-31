"""Recordings sync like every other table, with server-owned columns a client cannot write."""

from __future__ import annotations

import uuid
from datetime import UTC, datetime, timedelta
from typing import NamedTuple

import pytest
from sqlalchemy import delete, select, update

from crosstune.db.base import next_server_seq, utc_now
from crosstune.db.engine import make_sessionmaker
from crosstune.jobs.sweep import queue_ready_splits
from crosstune.models import Job, Recording, RecordingLoop
from crosstune.sync import rules
from crosstune.vocabulary import (
    LIMITS,
    MAX_NAMES,
    PLACE_ACCURACY_M_MAX,
    SPLIT_FULL,
    SPLIT_ID_NOT_V7,
    SPLIT_REPLACED,
    SPLIT_UNNAMED,
    JobKind,
)
from tests.helpers import (
    T0,
    T1,
    T2,
    USER_A_SETTINGS,
    change,
    end_premium,
    pull,
    push,
    recording,
    split_uid,
    uid,
    uuid7_at,
)

pytestmark = pytest.mark.anyio


async def test_push_creates_a_pending_recording(client, auth_headers) -> None:
    rec = uid()
    [result] = await push(client, auth_headers("user_a"), recording(rec, label="Soldier's Joy"))
    assert result["status"] == "applied"
    row = result["row"]
    assert row["state"] == "pending_upload"
    assert row["tune_id"] is None
    assert row["duration_ms"] is None
    assert "playback_key" not in row


async def test_push_attaches_to_an_owned_tune(client, auth_headers) -> None:
    tune, rec = uid(), uid()
    await push(client, auth_headers("user_a"), change("tunes", tune, T0, title="Angeline"))
    [result] = await push(client, auth_headers("user_a"), recording(rec, tune_id=tune))
    assert result["status"] == "applied"
    assert result["row"]["tune_id"] == tune


async def test_push_rejects_another_users_tune(client, auth_headers) -> None:
    tune, rec = uid(), uid()
    await push(client, auth_headers("user_b"), change("tunes", tune, T0, title="B's"))
    [result] = await push(client, auth_headers("user_a"), recording(rec, tune_id=tune))
    assert result["status"] == "invalid"
    assert "tune_id" in result["reason"]


async def test_push_cannot_write_storage_keys(client, auth_headers) -> None:
    rec = uid()
    [result] = await push(client, auth_headers("user_a"), recording(rec, playback_key="x"))
    assert result["status"] == "invalid"
    assert "invalid fields" in result["reason"]


async def test_push_ignores_server_owned_row_keys(client, auth_headers, verify_session) -> None:
    # A client that keeps unknown pulled fields echoes them back; the push still applies.
    rec, split = uid(), split_uid(T0)
    echoed = {
        "state": "ready",
        "duration_ms": 1,
        "playback_mime": "audio/mp4",
        "playback_bytes": 1,
        "error": "x",
        "source_duration_ms": 1,
        "playback_start_ms": 0,
        "playback_end_ms": 1,
        "playback_rev": "r",
        "peaks_rev": "p",
        "split_completed_id": split,
        "user_id": str(uuid.uuid4()),
        "server_seq": 99,
    }
    [result] = await push(client, auth_headers("user_a"), recording(rec, label="A", **echoed))
    assert result["status"] == "applied"
    stored = await verify_session.get(Recording, uuid.UUID(rec))
    assert stored is not None
    assert stored.label == "A"
    assert stored.state == "pending_upload"
    assert stored.duration_ms is None
    assert stored.error is None
    assert stored.split_completed_id is None
    assert result["row"]["split_completed_id"] is None


async def test_push_keeps_server_columns(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(
            state="ready",
            playback_key="k",
            playback_bytes=1234,
            duration_ms=61000,
            source_duration_ms=61000,
            playback_start_ms=0,
            playback_end_ms=61000,
            playback_rev="abcd1234",
            peaks_key="peaks/k.bin",
            peaks_rev="efgh5678",
            peaks_bytes=999,
        )
    )
    await verify_session.commit()
    [result] = await push(client, auth_headers("user_a"), recording(rec, T1, label="Renamed"))
    assert result["status"] == "applied"
    row = result["row"]
    assert row["label"] == "Renamed"
    assert row["state"] == "ready"
    assert row["playback_bytes"] == 1234
    assert row["duration_ms"] == 61000
    assert row["source_duration_ms"] == 61000
    assert row["playback_start_ms"] == 0
    assert row["playback_end_ms"] == 61000
    assert row["playback_rev"] == "abcd1234"
    assert row["peaks_rev"] == "efgh5678"
    # No trim change is implied, so the row keeps matching its playback file.
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec)) is None


async def test_push_speed_out_of_range_is_invalid(client, auth_headers) -> None:
    rec = uid()
    [result] = await push(client, auth_headers("user_a"), recording(rec, speed_percent=40))
    assert result["status"] == "invalid"


@pytest.mark.parametrize(
    "fields",
    [
        {"isolate_high_hz": 16001},
        {"isolate_pan_start": 10, "isolate_pan_end": 0},
        {"isolate_low_hz": 4000, "isolate_high_hz": 200},
    ],
)
async def test_push_invalid_isolate_values_are_refused(client, auth_headers, fields) -> None:
    [result] = await push(client, auth_headers("user_a"), recording(uid(), **fields))
    assert result["status"] == "invalid"


async def test_push_without_is_mono_keeps_stored_value(client, auth_headers) -> None:
    rec = uid()
    headers = auth_headers("user_a")
    await push(client, headers, recording(rec, is_mono=True))
    [result] = await push(client, headers, recording(rec, T1, is_mono=None))
    assert result["status"] == "applied"
    rows = [r["row"] for r in (await pull(client, headers))["rows"] if r["table"] == "recordings"]
    assert [r["is_mono"] for r in rows] == [True]


async def _pulled_recording(client, headers: dict, rec: str) -> dict:
    [row] = [
        r["row"]
        for r in (await pull(client, headers))["rows"]
        if r["table"] == "recordings" and r["row"]["id"] == rec
    ]
    return row


# More short names than a list may hold, in text within the column limit.
_TOO_MANY_NAMES = [f"{first}{second}" for first in "ab" for second in "abcdefghijklmnopqrstuvwxyz"]


async def test_an_older_push_of_more_names_than_a_list_holds_keeps_the_first(
    client, auth_headers
) -> None:
    rec = uid()
    headers = auth_headers("user_a")
    text = ",".join(_TOO_MANY_NAMES)
    await push(client, headers, recording(rec, player_names=["Bruce Molsky"]))
    await push(client, headers, recording(rec, T1, players=text))
    row = await _pulled_recording(client, headers, rec)
    assert row["player_names"] == _TOO_MANY_NAMES[:MAX_NAMES]
    assert row["players"] == text


async def test_an_older_push_keeps_source_key_mode_and_tunings(client, auth_headers) -> None:
    rec = uid()
    headers = auth_headers("user_a")
    source = {
        "source_name": "Field Recordings",
        "source_url": "https://example.com/a",
        "key": "D",
        "mode": "major",
        "tunings": {"violin": {"tuning": "GDAD"}},
    }
    await push(client, headers, recording(rec, **source))
    await push(client, headers, recording(rec, T1, label="Renamed"))
    row = await _pulled_recording(client, headers, rec)
    assert {column: row[column] for column in source} == source
    assert row["label"] == "Renamed"


async def test_push_clamps_trim_to_playback_range(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(state="ready", playback_start_ms=500, playback_end_ms=1500)
    )
    await verify_session.commit()
    [result] = await push(
        client, auth_headers("user_a"), recording(rec, T1, trim_start_ms=0, trim_end_ms=3000)
    )
    assert result["status"] == "applied"
    assert (result["row"]["trim_start_ms"], result["row"]["trim_end_ms"]) == (500, 1500)
    # The clamped trim already matches the playback file, so no trim job is needed.
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec)) is None


async def test_push_trim_on_piece_clamps_to_slice(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(
            state="ready",
            source_offset_ms=5_000,
            source_duration_ms=15_000,
        )
    )
    await verify_session.commit()
    [result] = await push(
        client, auth_headers("user_a"), recording(rec, T1, trim_start_ms=0, trim_end_ms=15_000)
    )
    assert result["status"] == "applied"
    assert (result["row"]["trim_start_ms"], result["row"]["trim_end_ms"]) == (5_000, 15_000)


async def test_push_clamps_a_null_trim_end_to_a_narrower_playback_file(
    client, auth_headers, verify_session
) -> None:
    """A null end means the source end, which a trimmed playback file no longer reaches."""
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(state="ready", playback_start_ms=500, playback_end_ms=1500, source_duration_ms=2000)
    )
    await verify_session.commit()
    [result] = await push(
        client, auth_headers("user_a"), recording(rec, T1, trim_start_ms=500, trim_end_ms=None)
    )
    assert result["status"] == "applied"
    assert (result["row"]["trim_start_ms"], result["row"]["trim_end_ms"]) == (500, 1500)
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec)) is None


async def test_push_keeps_a_null_trim_end_when_the_playback_file_reaches_the_source_end(
    client, auth_headers, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(state="ready", playback_start_ms=500, playback_end_ms=2000, source_duration_ms=2000)
    )
    await verify_session.commit()
    [result] = await push(
        client, auth_headers("user_a"), recording(rec, T1, trim_start_ms=500, trim_end_ms=None)
    )
    assert result["status"] == "applied"
    assert (result["row"]["trim_start_ms"], result["row"]["trim_end_ms"]) == (500, None)


async def test_push_trim_queues_job(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(state="ready", playback_start_ms=0, playback_end_ms=5000, source_duration_ms=5000)
    )
    await verify_session.commit()
    [result] = await push(
        client, auth_headers("user_a"), recording(rec, T1, trim_start_ms=500, trim_end_ms=1500)
    )
    assert result["status"] == "applied"
    assert (result["row"]["trim_start_ms"], result["row"]["trim_end_ms"]) == (500, 1500)
    jobs = (await verify_session.scalars(select(Job).where(Job.recording_id == rec))).all()
    assert [job.kind for job in jobs] == ["trim"]


async def test_saving_a_trim_wakes_the_runner(
    client, auth_headers, verify_session, fake_runner
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(state="ready", playback_start_ms=0, playback_end_ms=5000, source_duration_ms=5000)
    )
    await verify_session.commit()
    assert fake_runner.wakes == 0
    await push(
        client, auth_headers("user_a"), recording(rec, T1, trim_start_ms=500, trim_end_ms=1500)
    )
    assert fake_runner.wakes == 1


async def test_push_trim_before_upload_queues_nothing(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec, trim_start_ms=500, trim_end_ms=1500))
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec)) is None


async def test_pull_returns_recordings(client, auth_headers) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    body = await pull(client, auth_headers("user_a"))
    assert [r["table"] for r in body["rows"]] == ["entitlements", "recordings"]


async def test_deleting_a_tune_soft_deletes_its_recordings(
    client, auth_headers, verify_session
) -> None:
    tune, rec = uid(), uid()
    await push(client, auth_headers("user_a"), change("tunes", tune, T0, title="X"))
    await push(client, auth_headers("user_a"), recording(rec, tune_id=tune))
    await push(client, auth_headers("user_a"), change("tunes", tune, T1, op="delete"))
    stored = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    assert stored.deleted_at is not None


async def test_deleting_a_tune_with_a_recording_wakes_the_runner(
    client, auth_headers, fake_runner
) -> None:
    tune, rec = uid(), uid()
    await push(client, auth_headers("user_a"), change("tunes", tune, T0, title="X"))
    await push(client, auth_headers("user_a"), recording(rec, tune_id=tune))
    await push(client, auth_headers("user_a"), change("tunes", tune, T1, title="Y"))
    assert fake_runner.wakes == 0
    await push(client, auth_headers("user_a"), change("tunes", tune, T2, op="delete"))
    assert fake_runner.wakes == 1


async def test_deleting_a_recording_wakes_the_runner(client, auth_headers, fake_runner) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await push(client, auth_headers("user_a"), recording(rec, T1, op="delete"))
    assert fake_runner.wakes == 1


async def test_user_settings_carry_audio_quality(client, auth_headers) -> None:
    settings = USER_A_SETTINGS
    [result] = await push(
        client,
        auth_headers("user_a"),
        change("user_settings", settings, T0, instruments=["violin"], audio_quality="high"),
    )
    assert result["status"] == "applied"
    assert result["row"]["audio_quality"] == "high"
    [bad] = await push(
        client,
        auth_headers("user_a"),
        change("user_settings", settings, T1, instruments=["violin"], audio_quality="best"),
    )
    assert bad["status"] == "invalid"


async def _origin_fields(verify_session, rec: str) -> tuple:
    row = (
        await verify_session.execute(
            select(Recording.source, Recording.origin, Recording.origin_url).where(
                Recording.id == uuid.UUID(rec)
            )
        )
    ).one()
    return tuple(row)


async def test_a_pushed_recording_defaults_to_own(client, auth_headers, verify_session) -> None:
    rec = uid()
    [result] = await push(client, auth_headers("user_a"), recording(rec))
    assert result["status"] == "applied"
    assert await _origin_fields(verify_session, rec) == ("microphone", "own", None)


async def test_push_refuses_an_origin_url_on_an_own_recording(client, auth_headers) -> None:
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(uid(), origin_url="https://www.slippery-hill.com/recording/1"),
    )
    assert result["status"] == "invalid"


async def test_push_refuses_an_import_without_an_origin(client, auth_headers) -> None:
    [result] = await push(client, auth_headers("user_a"), recording(uid(), source="import"))
    assert result["status"] == "invalid"


async def test_push_keeps_an_imported_origin(client, auth_headers, verify_session) -> None:
    rec = uid()
    page = "https://www.slippery-hill.com/recording/1"
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(rec, source="import", origin="slippery_hill", origin_url=page),
    )
    assert result["status"] == "applied"
    assert await _origin_fields(verify_session, rec) == ("import", "slippery_hill", page)


PAGE = "https://www.slippery-hill.com/recording/1"


@pytest.mark.parametrize(
    "data",
    [
        {"source": "microphone", "origin": "slippery_hill", "origin_url": PAGE},
        {"source": "import", "origin": "own", "origin_url": PAGE},
        {"source": "import", "origin": "own"},
        {"source": "import", "origin": "slippery_hill", "origin_url": None},
        {"source": "upload", "origin": "own", "origin_url": PAGE},
    ],
    ids=[
        "origin-without-import-source",
        "import-own-with-url",
        "import-own-without-url",
        "import-origin-without-url",
        "upload-own-with-url",
    ],
)
async def test_push_refuses_a_mismatched_provenance(
    client, auth_headers, verify_session, data: dict
) -> None:
    rec = uid()
    [result] = await push(client, auth_headers("user_a"), recording(rec, **data))
    assert result["status"] == "invalid"
    stored = await verify_session.execute(
        select(Recording.id).where(Recording.id == uuid.UUID(rec))
    )
    assert stored.first() is None


TUNE_PAGE = "https://www.slippery-hill.com/content/bear-creek-sally-goodin"


def _import(rec: str, at=T0, page: str = TUNE_PAGE, **data) -> dict:
    fields = {"recorded_at": None, "recorded_precision": None, **data}
    return recording(rec, at, source="import", origin="slippery_hill", origin_url=page, **fields)


async def _job_kinds(verify_session, rec: str) -> list[str]:
    jobs = await verify_session.scalars(select(Job).where(Job.recording_id == uuid.UUID(rec)))
    return [job.kind for job in jobs]


async def test_push_of_a_new_import_queues_an_import_job(
    client, auth_headers, verify_session, fake_runner
) -> None:
    rec = uid()
    [result] = await push(client, auth_headers("user_a"), _import(rec))
    assert result["status"] == "applied"
    assert result["row"]["state"] == "processing"
    assert result["row"]["error"] is None
    stored = await verify_session.get(Recording, uuid.UUID(rec))
    assert stored.state == "processing"
    assert result["row"]["server_seq"] == stored.server_seq
    assert await _job_kinds(verify_session, rec) == ["import"]
    assert fake_runner.wakes == 1


async def test_push_of_an_import_for_an_account_with_no_room_fails_it_without_a_fetch(
    app, client, auth_headers, verify_session
) -> None:
    app.state.settings = app.state.settings.model_copy(update={"free_quota_bytes": 0})
    rec = uid()
    [result] = await push(client, auth_headers("user_a"), _import(rec))
    assert result["status"] == "applied"
    assert (result["row"]["state"], result["row"]["error"]) == ("failed", "Storage quota exceeded")
    assert await _job_kinds(verify_session, rec) == []


async def test_push_of_an_import_from_another_host_fails_it(
    client, auth_headers, verify_session
) -> None:
    rec = uid()
    [result] = await push(
        client, auth_headers("user_a"), _import(rec, page="https://example.com/x")
    )
    assert result["status"] == "applied"
    assert (result["row"]["state"], result["row"]["error"]) == (
        "failed",
        "Can't import from this address.",
    )
    stored = await verify_session.get(Recording, uuid.UUID(rec))
    assert (stored.state, stored.error) == ("failed", "Can't import from this address.")
    assert await _job_kinds(verify_session, rec) == []


async def test_an_update_to_an_import_queues_nothing(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), _import(rec))
    [result] = await push(client, auth_headers("user_a"), _import(rec, T1, label="Renamed"))
    assert result["status"] == "applied"
    assert result["row"]["label"] == "Renamed"
    assert result["row"]["state"] == "processing"
    assert await _job_kinds(verify_session, rec) == ["import"]


async def test_an_own_recording_pushed_again_as_an_import_queues_nothing(
    client, auth_headers, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    [result] = await push(client, auth_headers("user_a"), _import(rec, T1))
    assert result["status"] == "applied"
    assert result["row"]["state"] == "pending_upload"
    assert await _origin_fields(verify_session, rec) == ("microphone", "own", None)
    assert await _job_kinds(verify_session, rec) == []


async def test_an_update_keeps_an_imports_provenance(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), _import(rec))
    [result] = await push(client, auth_headers("user_a"), recording(rec, T1, label="Renamed"))
    assert result["status"] == "applied"
    assert result["row"]["label"] == "Renamed"
    assert (result["row"]["source"], result["row"]["origin"], result["row"]["origin_url"]) == (
        "import",
        "slippery_hill",
        TUNE_PAGE,
    )
    assert await _origin_fields(verify_session, rec) == ("import", "slippery_hill", TUNE_PAGE)
    assert await _job_kinds(verify_session, rec) == ["import"]


async def test_a_stale_push_of_an_import_queues_nothing(
    client, auth_headers, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec, T1))
    [result] = await push(client, auth_headers("user_a"), _import(rec, T0))
    assert result["status"] == "stale"
    assert result["row"]["state"] == "pending_upload"
    assert await _job_kinds(verify_session, rec) == []


async def test_deleting_an_unknown_import_creates_nothing(
    client, auth_headers, verify_session
) -> None:
    rec = uid()
    [result] = await push(
        client, auth_headers("user_a"), change("recordings", rec, T0, op="delete")
    )
    assert result["status"] == "invalid"
    assert await verify_session.get(Recording, uuid.UUID(rec)) is None
    assert await _job_kinds(verify_session, rec) == []


async def test_two_imports_from_one_page_each_queue_a_job(
    client, auth_headers, verify_session
) -> None:
    first, second = uid(), uid()
    results = await push(client, auth_headers("user_a"), _import(first), _import(second))
    assert [r["row"]["state"] for r in results] == ["processing", "processing"]
    assert await _job_kinds(verify_session, first) == ["import"]
    assert await _job_kinds(verify_session, second) == ["import"]


# The players an import job fills, and the year an import or transcode job fills, on a row
# after the client created it.
_FILLED_NAMES = ["Tommy Jarrell", "Fred Cockerham"]
_FILLED_TEXT = "Tommy Jarrell, Fred Cockerham"
_FILLED_YEAR = datetime(1965, 1, 1, tzinfo=UTC)
_FILLED_DETAILS = {
    "source_name": "Slippery-Hill",
    "source_url": "https://www.slippery-hill.com/content/x",
    "key": "A",
    "mode": "minor",
    "notes": "Release: Brunswick 556",
    "tunings": {"violin": {"tuning": "GDAD"}},
}


class _FilledRecording(NamedTuple):
    """A recording a job filled after the client created it, and the versions of it."""

    id: str
    created_seq: int
    filled_seq: int


async def _filled_recording(
    client, headers: dict, verify_session, *, imported: bool
) -> _FilledRecording:
    """Push a recording, then fill its details as a job does, with a new server_seq."""
    rec = uid()
    no_date = {"recorded_at": None, "recorded_precision": None}
    [created] = await push(client, headers, _import(rec) if imported else recording(rec, **no_date))
    filled_seq = (
        await verify_session.execute(
            update(Recording)
            .where(Recording.id == uuid.UUID(rec))
            .values(
                players=_FILLED_TEXT,
                player_names=_FILLED_NAMES,
                recorded_at=_FILLED_YEAR,
                recorded_precision="year",
                **_FILLED_DETAILS,
                server_seq=next_server_seq(),
            )
            .returning(Recording.server_seq)
        )
    ).scalar_one()
    await verify_session.commit()
    return _FilledRecording(rec, created["row"]["server_seq"], filled_seq)


def _seen(filled: _FilledRecording, base: str | None) -> dict:
    """The base_server_seq field of a push from a client that last held the `base` version."""
    seqs = {
        "never-received": 0,
        "created": filled.created_seq,
        "filled": filled.filled_seq,
        "ahead": filled.filled_seq + 1,
    }
    return {} if base is None else {"base_server_seq": seqs[base]}


# A released client sends no base; the others last held the row before or after the job filled it.
_BASES = pytest.mark.parametrize("base", [None, "never-received", "created", "filled", "ahead"])
# The bases whose clear stands: a released client that predates the field, or a client that
# saw the filled row.
_CLEAR_STANDS = {None, "filled", "ahead"}


@_BASES
@pytest.mark.parametrize("imported", [True, False], ids=["import", "own"])
@pytest.mark.parametrize(
    ("pushed", "replaced"),
    [
        ({"player_names": []}, None),
        ({"player_names": [], "players": None}, None),
        ({"players": None}, None),
        ({"players": None, "player_names": _FILLED_NAMES}, None),
        ({"player_names": ["Ed Haley"]}, (["Ed Haley"], "Ed Haley")),
        ({"players": "Ed Haley"}, (["Ed Haley"], "Ed Haley")),
    ],
    ids=[
        "empty-list",
        "empty-list-and-text",
        "older-push-of-no-text",
        "older-push-of-no-text-beside-the-echoed-list",
        "other-names",
        "older-push-of-other-names",
    ],
)
async def test_a_push_clears_import_players_unless_its_client_missed_them(
    client,
    auth_headers,
    verify_session,
    *,
    base: str | None,
    imported: bool,
    pushed: dict,
    replaced: tuple | None,
) -> None:
    headers = auth_headers("user_a")
    filled = await _filled_recording(client, headers, verify_session, imported=imported)
    edit = {**recording(filled.id, T1, label="Renamed", **pushed), **_seen(filled, base)}
    [result] = await push(client, headers, edit)
    assert result["status"] == "applied"
    row = await _pulled_recording(client, headers, filled.id)
    kept = imported and base not in _CLEAR_STANDS
    expected = replaced or ((_FILLED_NAMES, _FILLED_TEXT) if kept else ([], None))
    assert (row["player_names"], row["players"]) == expected
    assert row["label"] == "Renamed"


@_BASES
@pytest.mark.parametrize("imported", [True, False], ids=["import", "own"])
@pytest.mark.parametrize(
    ("pushed", "replaced"),
    [
        ({"recorded_at": None, "recorded_precision": None}, None),
        (
            {"recorded_at": "1998-05-01T00:00:00Z", "recorded_precision": "month"},
            (datetime(1998, 5, 1, tzinfo=UTC), "month"),
        ),
    ],
    ids=["no-date", "other-date"],
)
async def test_a_push_clears_a_filled_recorded_date_unless_its_client_missed_it(
    client,
    auth_headers,
    verify_session,
    *,
    base: str | None,
    imported: bool,
    pushed: dict,
    replaced: tuple | None,
) -> None:
    headers = auth_headers("user_a")
    filled = await _filled_recording(client, headers, verify_session, imported=imported)
    edit = {**recording(filled.id, T1, **pushed), **_seen(filled, base)}
    [result] = await push(client, headers, edit)
    assert result["status"] == "applied"
    row = await _pulled_recording(client, headers, filled.id)
    recorded_at = row["recorded_at"] and datetime.fromisoformat(row["recorded_at"])
    kept = (None, None) if base in _CLEAR_STANDS else (_FILLED_YEAR, "year")
    assert (recorded_at, row["recorded_precision"]) == (replaced or kept)


@_BASES
@pytest.mark.parametrize("imported", [True, False], ids=["import", "own"])
@pytest.mark.parametrize(
    "replaced",
    [
        {},
        {"source_name": "A lesson", "source_url": None},
        {"key": None, "mode": "dorian"},
        {"notes": "Mine"},
        {"tunings": {"five_string_banjo": {"tuning": "gDGBD"}}},
        {"tunings": {"violin": {"tuning": "AEAE"}}},
    ],
    ids=[
        "all-empty",
        "other-source",
        "only-a-mode",
        "other-notes",
        "another-instruments-tuning",
        "other-violin-tuning",
    ],
)
async def test_a_push_clears_import_details_unless_its_client_missed_them(
    client, auth_headers, verify_session, *, base: str | None, imported: bool, replaced: dict
) -> None:
    headers = auth_headers("user_a")
    filled = await _filled_recording(client, headers, verify_session, imported=imported)
    empty = {**dict.fromkeys(_FILLED_DETAILS), "tunings": {}}
    edit = {**recording(filled.id, T1, **{**empty, **replaced}), **_seen(filled, base)}
    [result] = await push(client, headers, edit)
    assert result["status"] == "applied"
    row = await _pulled_recording(client, headers, filled.id)
    kept = imported and base not in _CLEAR_STANDS
    expected = {**(_FILLED_DETAILS if kept else empty), **replaced}
    if kept:
        # A missed violin tuning stays beside the tunings the push sets for other instruments.
        expected["tunings"] = {**_FILLED_DETAILS["tunings"], **expected["tunings"]}
    assert {column: row[column] for column in _FILLED_DETAILS} == expected


@pytest.mark.parametrize(
    ("recorded_at", "precision"),
    [(None, "year"), (T0.isoformat(), None)],
    ids=["precision-without-date", "date-without-precision"],
)
async def test_push_refuses_a_recorded_date_without_its_precision(
    client, auth_headers, verify_session, recorded_at, precision
) -> None:
    rec = uid()
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(rec, recorded_at=recorded_at, recorded_precision=precision),
    )
    assert result["status"] == "invalid"
    assert result["reason"] == "invalid fields: recorded_at"
    assert await verify_session.get(Recording, uuid.UUID(rec)) is None


@pytest.mark.parametrize("precision", ["year", "month", "day"])
async def test_push_refuses_a_partial_recorded_date_more_than_a_day_ahead(
    client, auth_headers, precision
) -> None:
    ahead = (utc_now() + timedelta(days=2)).replace(hour=0, minute=0, second=0, microsecond=0)
    ahead = ahead.replace(year=ahead.year + 1, month=1, day=1)
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(uid(), recorded_at=ahead.isoformat(), recorded_precision=precision),
    )
    assert result["status"] == "invalid"
    assert result["reason"] == "invalid fields: recorded_at"


async def test_push_accepts_a_captured_time_more_than_a_day_ahead(client, auth_headers) -> None:
    """A capture from a device whose clock runs fast must still sync."""
    ahead = utc_now() + timedelta(days=2)
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(uid(), recorded_at=ahead.isoformat(), recorded_precision="time"),
    )
    assert result["status"] == "applied"


async def test_push_accepts_a_recorded_date_within_a_day_of_now(client, auth_headers) -> None:
    """A device clock running ahead, or a zone east of UTC, still saves today's date."""
    ahead = utc_now() + timedelta(hours=23)
    [result] = await push(
        client, auth_headers("user_a"), recording(uid(), recorded_at=ahead.isoformat())
    )
    assert result["status"] == "applied"


async def test_an_upload_has_no_recorded_date(client, auth_headers) -> None:
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(uid(), source="upload", recorded_at=None, recorded_precision=None),
    )
    assert result["status"] == "applied"
    assert (result["row"]["recorded_at"], result["row"]["recorded_precision"]) == (None, None)


async def test_push_refuses_a_recording_without_a_date_added(client, auth_headers) -> None:
    body = recording(uid())
    del body["data"]["added_at"]
    [result] = await push(client, auth_headers("user_a"), body)
    assert result["status"] == "invalid"
    assert result["reason"] == "invalid fields: added_at"


async def test_a_partial_recorded_date_round_trips_through_pull(client, auth_headers) -> None:
    rec = uid()
    year = datetime(1937, 1, 1, tzinfo=UTC)
    await push(
        client,
        auth_headers("user_a"),
        recording(rec, source="upload", recorded_at=year.isoformat(), recorded_precision="year"),
    )
    rows = (await pull(client, auth_headers("user_a")))["rows"]
    [row] = [r["row"] for r in rows if r["table"] == "recordings"]
    assert row["id"] == rec
    assert datetime.fromisoformat(row["recorded_at"]) == year
    assert row["recorded_precision"] == "year"
    assert datetime.fromisoformat(row["added_at"]) == T0


async def test_an_update_keeps_the_date_added(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    [result] = await push(
        client, auth_headers("user_a"), recording(rec, T1, added_at=T2.isoformat(), label="x")
    )
    assert result["status"] == "applied"
    assert result["row"]["label"] == "x"
    assert datetime.fromisoformat(result["row"]["added_at"]) == T0
    stored = await verify_session.get(Recording, uuid.UUID(rec))
    assert stored.added_at == T0


@pytest.mark.parametrize(
    ("precision", "recorded_at"),
    [
        ("year", "1937-01-01T00:00:00Z"),
        ("month", "1998-05-01T00:00:00Z"),
        ("day", "1998-10-03T00:00:00Z"),
        ("day", "1998-10-03T02:00:00+02:00"),
        ("time", "1998-10-03T16:12:34.5Z"),
    ],
    ids=["year", "month", "day", "day-offset-at-utc-midnight", "time"],
)
async def test_push_accepts_a_date_at_the_start_of_its_period(
    client, auth_headers, precision: str, recorded_at: str
) -> None:
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(uid(), recorded_at=recorded_at, recorded_precision=precision),
    )
    assert result["status"] == "applied"
    assert result["row"]["recorded_precision"] == precision


@pytest.mark.parametrize(
    ("precision", "recorded_at"),
    [
        ("year", "1937-05-01T00:00:00Z"),
        ("year", "1937-01-01T00:00:01Z"),
        ("month", "1998-05-02T00:00:00Z"),
        ("month", "1998-05-01T00:00:00.001Z"),
        ("day", "2026-10-02T22:00:00Z"),
        ("day", "1998-10-03T00:00:00+02:00"),
    ],
    ids=[
        "year-mid-year",
        "year-past-midnight",
        "month-mid-month",
        "month-past-midnight",
        "day-local-midnight-east-of-utc",
        "day-offset-off-utc-midnight",
    ],
)
async def test_push_refuses_a_partial_date_off_the_start_of_its_period(
    client, auth_headers, verify_session, precision: str, recorded_at: str
) -> None:
    rec = uid()
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(rec, recorded_at=recorded_at, recorded_precision=precision),
    )
    assert result["status"] == "invalid"
    assert result["reason"] == "invalid fields: recorded_at"
    assert await verify_session.get(Recording, uuid.UUID(rec)) is None


async def test_push_stores_notes_players_and_place(client, auth_headers) -> None:
    rec = uid()
    fields = {
        "notes": "Joe's kitchen",
        "players": "Kevin and Ed",
        "place_name": "Galax, VA",
        "place_lat": 36.66,
        "place_lon": -80.92,
    }
    [result] = await push(client, auth_headers("user_a"), recording(rec, **fields))
    assert result["status"] == "applied"
    rows = (await pull(client, auth_headers("user_a")))["rows"]
    [row] = [r["row"] for r in rows if r["table"] == "recordings"]
    assert {key: row[key] for key in fields} == fields


async def test_push_keeps_full_precision(client, auth_headers) -> None:
    rec = uid()
    fields = {"place_lat": 36.661234, "place_lon": -80.923912, "place_accuracy_m": 12}
    await push(client, auth_headers("user_a"), recording(rec, **fields))
    rows = (await pull(client, auth_headers("user_a")))["rows"]
    [row] = [r["row"] for r in rows if r["table"] == "recordings"]
    assert {key: row[key] for key in fields} == fields


async def test_push_keeps_coordinates_without_a_name(client, auth_headers) -> None:
    rec = uid()
    [result] = await push(
        client, auth_headers("user_a"), recording(rec, place_lat=36.66, place_lon=-80.92)
    )
    assert result["status"] == "applied"
    assert result["row"]["place_name"] is None
    rows = (await pull(client, auth_headers("user_a")))["rows"]
    [row] = [r["row"] for r in rows if r["table"] == "recordings"]
    assert (row["place_lat"], row["place_lon"], row["place_name"]) == (36.66, -80.92, None)


async def test_push_takes_the_widest_accuracy(client, auth_headers) -> None:
    fields = {"place_lat": 1.0, "place_lon": 1.0, "place_accuracy_m": PLACE_ACCURACY_M_MAX}
    [result] = await push(client, auth_headers("user_a"), recording(uid(), **fields))
    assert result["status"] == "applied"


@pytest.mark.parametrize(
    ("fields", "field"),
    [
        ({"place_accuracy_m": 5}, "place_accuracy_m"),
        ({"place_lat": 1.0, "place_lon": 1.0, "place_accuracy_m": -1}, "place_accuracy_m"),
        ({"place_lat": 36.66}, "place_lon"),
        ({"place_lon": -80.92}, "place_lon"),
        ({"place_name": "Galax, VA"}, "place_name"),
        ({"place_lat": 91, "place_lon": 0}, "place_lat"),
        ({"place_lat": 0, "place_lon": -181}, "place_lon"),
        ({"players": "x" * 201}, "players"),
        ({"players": ""}, "players"),
        ({"players": " \n "}, "players"),
        ({"place_lat": 1.0, "place_lon": 1.0, "place_name": ""}, "place_name"),
        ({"place_lat": 1.0, "place_lon": 1.0, "place_name": "  "}, "place_name"),
        (
            {"place_lat": 1.0, "place_lon": 1.0, "place_accuracy_m": PLACE_ACCURACY_M_MAX + 1},
            "place_accuracy_m",
        ),
        ({"notes": "x" * (LIMITS["recordings"]["notes"] + 1)}, "notes"),
    ],
)
async def test_push_refuses_an_invalid_place_or_players(
    client, auth_headers, fields: dict, field: str
) -> None:
    [result] = await push(client, auth_headers("user_a"), recording(uid(), **fields))
    assert result["status"] == "invalid"
    assert result["reason"] == f"invalid fields: {field}"


async def _place_jobs(verify_session, rec: str) -> int:
    return len([kind for kind in await _job_kinds(verify_session, rec) if kind == "place"])


async def test_push_with_unnamed_coordinates_queues_one_place_job(
    client, auth_headers, verify_session
) -> None:
    rec = uid()
    place = {"place_lat": 36.6612, "place_lon": -80.9239}
    await push(client, auth_headers("user_a"), recording(rec, **place))
    assert await _place_jobs(verify_session, rec) == 1
    await push(client, auth_headers("user_a"), recording(rec, T1, label="Again", **place))
    assert await _place_jobs(verify_session, rec) == 1


async def test_push_with_a_named_place_queues_no_job(client, auth_headers, verify_session) -> None:
    rec = uid()
    place = {"place_lat": 36.6612, "place_lon": -80.9239, "place_name": "Galax, VA"}
    await push(client, auth_headers("user_a"), recording(rec, **place))
    assert await _place_jobs(verify_session, rec) == 0


async def test_push_without_a_place_queues_no_job(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    assert await _place_jobs(verify_session, rec) == 0


async def test_push_piece_keeps_split_columns(client, premium_headers) -> None:
    parent, piece, split = uid(), uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await push(client, headers, recording(parent))
    await push(client, headers, recording(parent, T1, split_id=split, split_size=2))
    [result] = await push(
        client, headers, recording(piece, split_from_id=parent, created_by_split_id=split)
    )
    assert result["status"] == "applied"
    rows = {
        r["row"]["id"]: r["row"]
        for r in (await pull(client, headers))["rows"]
        if r["table"] == "recordings"
    }
    assert set(rows) == {parent, piece}
    assert (rows[parent]["split_id"], rows[parent]["split_size"]) == (split, 2)
    assert rows[parent]["created_by_split_id"] is None
    assert rows[piece]["split_from_id"] == parent
    assert rows[piece]["created_by_split_id"] == split
    assert (rows[piece]["split_id"], rows[piece]["split_size"]) == (None, None)
    assert "source_offset_ms" not in rows[piece]
    assert rows[parent]["split_completed_id"] is None


async def test_split_from_id_and_created_by_split_id_are_insert_only(
    client, premium_headers
) -> None:
    parent, piece, split = uid(), uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await push(client, headers, recording(parent))
    await push(client, headers, recording(piece, split_from_id=parent, created_by_split_id=split))
    await push(client, headers, recording(piece, T1, split_from_id=None, created_by_split_id=uid()))
    rows = {
        r["row"]["id"]: r["row"]
        for r in (await pull(client, headers))["rows"]
        if r["table"] == "recordings"
    }
    assert rows[piece]["split_from_id"] == parent
    assert rows[piece]["created_by_split_id"] == split


async def test_a_split_id_that_is_not_uuid7_is_refused_for_its_row(
    client, auth_headers, verify_session
) -> None:
    parent, other = uid(), uid()
    headers = auth_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    split_result, other_result = await push(
        client,
        headers,
        recording(parent, T1, split_id=uid(), split_size=2, trim_end_ms=60_000),
        recording(other, T1),
    )
    assert split_result["status"] == "invalid"
    assert split_result["reason"] == SPLIT_ID_NOT_V7
    assert other_result["status"] == "applied"
    verify_session.expire_all()
    assert (await verify_session.get(Recording, uuid.UUID(parent))).split_id is None


async def test_an_edit_that_echoes_a_stored_split_id_without_time_applies(
    client, auth_headers, verify_session
) -> None:
    parent, stored_split = uid(), uid()
    headers = auth_headers("user_a")
    await _ready_parent(
        client, headers, verify_session, parent, split_id=stored_split, split_size=2
    )
    [result] = await push(
        client,
        headers,
        recording(parent, T1, label="Edited", split_id=stored_split, split_size=2),
    )
    assert result["status"] == "applied"
    assert result["row"]["label"] == "Edited"


async def test_piece_without_created_by_split_id_is_refused(client, premium_headers) -> None:
    parent, piece = uid(), uid()
    headers = await premium_headers("user_a")
    await push(client, headers, recording(parent))
    [result] = await push(client, headers, recording(piece, T1, split_from_id=parent))
    assert result["status"] == "invalid"
    assert result["reason"] == SPLIT_UNNAMED


async def test_piece_of_another_users_recording_is_refused(client, auth_headers) -> None:
    parent, piece = uid(), uid()
    await push(client, auth_headers("user_b"), recording(parent))
    [result] = await push(
        client,
        auth_headers("user_a"),
        recording(piece, split_from_id=parent, created_by_split_id=uid()),
    )
    assert result["status"] == "invalid"
    assert result["reason"] == "split_from_id does not reference one of your recordings"


async def test_piece_of_a_soft_deleted_parent_is_accepted(client, premium_headers) -> None:
    parent, piece = uid(), uid()
    headers = await premium_headers("user_a")
    await push(client, headers, recording(parent))
    await push(client, headers, change("recordings", parent, T1, op="delete"))
    [result] = await push(
        client, headers, recording(piece, T2, split_from_id=parent, created_by_split_id=uid())
    )
    assert result["status"] == "applied"


async def test_a_parent_undeleted_with_its_split_still_has_its_waiting_pieces_cut(
    client, premium_headers, verify_session
) -> None:
    """A delete leaves a waiting piece to the grace, since a newer push can bring the split."""
    parent, piece, split_id = uid(), uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    await push(
        client, headers, recording(piece, T1, split_from_id=parent, created_by_split_id=split_id)
    )
    await push(client, headers, change("recordings", parent, T2, op="delete"))
    [revive] = await push(
        client,
        headers,
        recording(parent, T2 + timedelta(seconds=10), split_id=split_id, split_size=2),
    )

    assert revive["status"] == "applied"
    assert await _piece_state(verify_session, piece) == "processing"
    assert await verify_session.scalar(
        select(Job.id).where(Job.recording_id == parent, Job.kind == JobKind.SPLIT)
    )


async def test_recording_of_a_soft_deleted_tune_is_stored_unfiled(client, auth_headers) -> None:
    tune, rec = uid(), uid()
    headers = auth_headers("user_a")
    await push(client, headers, change("tunes", tune, T0, title="Angeline"))
    await push(client, headers, change("tunes", tune, T1, op="delete"))
    [result] = await push(client, headers, recording(rec, T2, tune_id=tune))
    assert result["status"] == "applied"
    assert (result["row"]["deleted_at"], result["row"]["tune_id"]) == (None, None)


@pytest.mark.parametrize("size", [1, 51])
async def test_push_refuses_a_split_size_out_of_range(client, auth_headers, size) -> None:
    [result] = await push(client, auth_headers("user_a"), recording(uid(), split_size=size))
    assert result["status"] == "invalid"


async def _ready_parent(client, headers, verify_session, parent: str, **values) -> None:
    await push(client, headers, recording(parent))
    fields = {
        "state": "ready",
        "playback_start_ms": 0,
        "playback_end_ms": 180_000,
        "source_duration_ms": 180_000,
    }
    fields.update(values)
    await verify_session.execute(update(Recording).where(Recording.id == parent).values(**fields))
    await verify_session.commit()


async def _piece_state(verify_session, piece: str) -> str:
    verify_session.expire_all()
    return await verify_session.scalar(select(Recording.state).where(Recording.id == piece))


async def test_new_piece_is_processing_and_queues_split_on_ready_parent(
    client, premium_headers, verify_session
) -> None:
    parent, piece, split = uid(), uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent, split_id=split, split_size=2)
    [result] = await push(
        client, headers, recording(piece, T1, split_from_id=parent, created_by_split_id=split)
    )
    assert result["status"] == "applied"
    assert result["row"]["state"] == "processing"
    assert await _job_kinds(verify_session, parent) == ["split"]


async def test_new_piece_waits_when_parent_not_ready(
    client, premium_headers, verify_session
) -> None:
    parent, piece = uid(), uid()
    headers = await premium_headers("user_a")
    await push(client, headers, recording(parent))
    await push(
        client, headers, recording(piece, T1, split_from_id=parent, created_by_split_id=uid())
    )
    assert await _piece_state(verify_session, piece) == "processing"
    assert await _job_kinds(verify_session, parent) == []


async def test_piece_trim_clamps_to_parent_source_not_playback(
    client, premium_headers, verify_session
) -> None:
    parent, piece = uid(), uid()
    headers = await premium_headers("user_a")
    await _ready_parent(
        client,
        headers,
        verify_session,
        parent,
        trim_start_ms=0,
        trim_end_ms=60_000,
        playback_end_ms=60_000,
    )
    [result] = await push(
        client,
        headers,
        recording(
            piece,
            T1,
            split_from_id=parent,
            created_by_split_id=uid(),
            trim_start_ms=60_000,
            trim_end_ms=120_000,
        ),
    )
    assert result["status"] == "applied"
    assert (result["row"]["trim_start_ms"], result["row"]["trim_end_ms"]) == (60_000, 120_000)


@pytest.mark.parametrize("older_first", [True, False], ids=["older split first", "newer first"])
async def test_a_piece_of_a_split_another_device_replaced_is_stored_failed(
    client, premium_headers, verify_session, *, older_first: bool
) -> None:
    parent, older_piece, newer_piece, older, newer = (
        uid(),
        uid(),
        uid(),
        split_uid(T0),
        split_uid(T1),
    )
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    older_split = [
        recording(parent, T1, split_id=older, split_size=2, trim_end_ms=60_000),
        recording(
            older_piece,
            T1,
            label="Older",
            split_from_id=parent,
            created_by_split_id=older,
            trim_start_ms=60_000,
            trim_end_ms=180_000,
        ),
    ]
    newer_split = [
        recording(parent, T2, split_id=newer, split_size=2, trim_end_ms=90_000),
        recording(
            newer_piece,
            T2,
            split_from_id=parent,
            created_by_split_id=newer,
            trim_start_ms=90_000,
            trim_end_ms=180_000,
        ),
    ]

    replacing_seq = 0
    for pushed in [older_split, newer_split] if older_first else [newer_split, older_split]:
        results = await push(client, headers, *pushed)
        assert [result["status"] for result in results][1] == "applied"
        if pushed is newer_split:
            replacing_seq = results[0]["row"]["server_seq"]

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(older_piece))
    assert (stored.state, stored.error, stored.label) == ("failed", SPLIT_REPLACED, "Older")
    # Past the replacing split's write, so a device that pulled that write pulls this too.
    assert stored.server_seq > replacing_seq
    assert (stored.trim_start_ms, stored.trim_end_ms) == (60_000, 180_000)
    assert (await verify_session.get(Recording, uuid.UUID(parent))).split_id == uuid.UUID(newer)
    assert await _piece_state(verify_session, newer_piece) == "processing"


T3 = T2 + timedelta(seconds=10)


def _split_push(
    parent: str,
    piece: str,
    split: str,
    at: datetime,
    cut: int,
    *,
    tune: str | None = None,
    **parent_values: object,
) -> list[dict]:
    """A device's push of a two-piece split of `parent` at `cut`, made at `at`."""
    filed = {"tune_id": tune} if tune is not None else {}
    return [
        recording(
            parent, at, split_id=split, split_size=2, trim_end_ms=cut, **filed, **parent_values
        ),
        recording(
            piece,
            at,
            split_from_id=parent,
            created_by_split_id=split,
            trim_start_ms=cut,
            trim_end_ms=180_000,
            **filed,
        ),
    ]


class _SplitState(NamedTuple):
    """A parent's split, trim, and label, and each piece's state and error."""

    split_id: str
    split_size: int | None
    trim_start_ms: int
    trim_end_ms: int | None
    label: str | None
    pieces: list[tuple[str, str | None]]


async def _split_state(verify_session, parent: str, *pieces: str) -> _SplitState:
    verify_session.expire_all()
    row = await verify_session.get(Recording, uuid.UUID(parent))
    piece_rows = [await verify_session.get(Recording, uuid.UUID(piece)) for piece in pieces]
    return _SplitState(
        str(row.split_id),
        row.split_size,
        row.trim_start_ms,
        row.trim_end_ms,
        row.label,
        [(piece.state, piece.error) for piece in piece_rows],
    )


@pytest.mark.parametrize("loser_first", [True, False], ids=["loser first", "winner first"])
@pytest.mark.parametrize(
    ("loser", "winner"),
    [
        pytest.param(split_uid(T1), split_uid(T2), id="made later"),
        pytest.param(
            str(uuid7_at(T1, bytes(10))), str(uuid7_at(T1, b"\xff" * 10)), id="same millisecond"
        ),
    ],
)
async def test_the_later_of_two_splits_wins_in_either_order(
    client, premium_headers, verify_session, *, loser: str, winner: str, loser_first: bool
) -> None:
    parent, losing_piece, winning_piece = uid(), uid(), uid()
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    losing_split = _split_push(parent, losing_piece, loser, T1, 60_000)
    winning_split = _split_push(parent, winning_piece, winner, T2, 90_000)
    # A device that pulled neither split edits the parent after both.
    await push(client, headers, recording(parent, T3, label="Edited", trim_end_ms=170_000))
    for pushed in [losing_split, winning_split] if loser_first else [winning_split, losing_split]:
        await push(client, headers, *pushed)

    state = await _split_state(verify_session, parent, losing_piece, winning_piece)
    assert (state.split_id, state.split_size, state.label) == (winner, 2, "Edited")
    # The trim may still differ by order: the losing split narrows it when it arrives first.
    assert state.trim_end_ms <= 90_000
    assert state.pieces == [("failed", SPLIT_REPLACED), ("processing", None)]


async def test_a_stale_newer_split_replaces_the_stored_one(
    client, premium_headers, verify_session
) -> None:
    parent, earlier_piece, later_piece = uid(), uid(), uid()
    earlier, later = split_uid(T1), split_uid(T2)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    await push(client, headers, *_split_push(parent, earlier_piece, earlier, T1, 60_000))
    edit = recording(parent, T3, label="Edited", split_id=earlier, split_size=2, trim_end_ms=60_000)
    await push(client, headers, edit)
    # A device that never pulled the first split splits the parent before that edit.
    results = await push(client, headers, *_split_push(parent, later_piece, later, T2, 90_000))

    assert results[0]["status"] == "stale"
    assert await _split_state(verify_session, parent, earlier_piece, later_piece) == _SplitState(
        later, 2, 0, 60_000, "Edited", [("failed", SPLIT_REPLACED), ("processing", None)]
    )
    stored = await verify_session.get(Recording, uuid.UUID(parent))
    assert stored.updated_at == T3


async def test_an_applied_push_with_an_older_split_keeps_the_stored_one(
    client, premium_headers, verify_session
) -> None:
    parent, earlier_piece, later_piece = uid(), uid(), uid()
    earlier, later = split_uid(T1), split_uid(T2)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    await push(client, headers, *_split_push(parent, later_piece, later, T2, 90_000))
    # A device split the parent before the stored split, then edited it, wider, after it.
    older = _split_push(parent, earlier_piece, earlier, T1, 60_000)
    older[0] = recording(
        parent, T3, label="Edited", split_id=earlier, split_size=2, trim_end_ms=150_000
    )
    results = await push(client, headers, *older)

    assert results[0]["status"] == "applied"
    assert await _split_state(verify_session, parent, earlier_piece, later_piece) == _SplitState(
        later, 2, 0, 90_000, "Edited", [("failed", SPLIT_REPLACED), ("processing", None)]
    )


async def test_a_free_plan_stale_push_never_changes_the_stored_split(
    client, premium_headers, verify_session, settings
) -> None:
    parent, earlier_piece = uid(), uid()
    earlier, later = split_uid(T1), split_uid(T2)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    await push(client, headers, *_split_push(parent, earlier_piece, earlier, T1, 60_000))
    edit = recording(parent, T3, label="Edited", split_id=earlier, split_size=2, trim_end_ms=60_000)
    await push(client, headers, edit)
    await end_premium(client, headers, verify_session, settings)
    await push(
        client, headers, recording(parent, T2, split_id=later, split_size=2, trim_end_ms=90_000)
    )

    state = await _split_state(verify_session, parent)
    assert state[:4] == (earlier, 2, 0, 60_000)


async def test_a_split_fails_waiting_pieces_of_another_split_pushed_before_it(
    client, premium_headers, verify_session
) -> None:
    parent, stray_piece, piece = uid(), uid(), uid()
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    stray = _split_push(parent, stray_piece, split_uid(T1), T1, 60_000)[1]
    await push(client, headers, stray)
    await push(client, headers, *_split_push(parent, piece, split_uid(T2), T2, 90_000))

    state = await _split_state(verify_session, parent, stray_piece, piece)
    assert state.pieces == [("failed", SPLIT_REPLACED), ("processing", None)]


@pytest.mark.parametrize(
    "later_piece_first", [True, False], ids=["later piece first", "earlier split first"]
)
async def test_a_piece_of_a_later_split_waits_through_an_earlier_split(
    client, premium_headers, verify_session, *, later_piece_first: bool
) -> None:
    parent, earlier_piece, later_piece = uid(), uid(), uid()
    earlier, later = split_uid(T1), split_uid(T2)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    earlier_split = _split_push(parent, earlier_piece, earlier, T1, 60_000)
    later_parent, later_split_piece = _split_push(parent, later_piece, later, T2, 90_000)
    # The later split's piece reaches the server before its parent does.
    first = [[later_split_piece], earlier_split]
    for pushed in first if later_piece_first else first[::-1]:
        await push(client, headers, *pushed)
    await push(client, headers, later_parent)

    state = await _split_state(verify_session, parent, earlier_piece, later_piece)
    assert (state.split_id, state.pieces) == (
        later,
        [("failed", SPLIT_REPLACED), ("processing", None)],
    )


async def test_piece_is_accepted_before_the_parent_carries_a_split_id(
    client, premium_headers
) -> None:
    parent, piece = uid(), uid()
    headers = await premium_headers("user_a")
    await push(client, headers, recording(parent))
    [result] = await push(
        client, headers, recording(piece, T1, split_from_id=parent, created_by_split_id=uid())
    )
    assert result["status"] == "applied"


async def test_parent_trim_job_held_while_a_piece_is_processing(
    client, premium_headers, verify_session
) -> None:
    parent, split = uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent, split_id=split, split_size=2)
    await push(
        client, headers, recording(uid(), T1, split_from_id=parent, created_by_split_id=split)
    )
    await push(
        client,
        headers,
        recording(parent, T2, split_id=split, split_size=2, trim_start_ms=500, trim_end_ms=1500),
    )
    assert await _job_kinds(verify_session, parent) == ["split"]


async def test_parent_trim_job_runs_when_no_piece_is_processing(
    client, auth_headers, verify_session
) -> None:
    parent, split = uid(), split_uid(T0)
    headers = auth_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent, split_id=split, split_size=2)
    await push(
        client,
        headers,
        recording(parent, T1, split_id=split, split_size=2, trim_start_ms=500, trim_end_ms=1500),
    )
    assert await _job_kinds(verify_session, parent) == ["trim"]


async def test_piece_of_a_failed_parent_fails_with_its_error(
    client, premium_headers, verify_session
) -> None:
    parent, piece, split = uid(), uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await _ready_parent(
        client,
        headers,
        verify_session,
        parent,
        state="failed",
        error="The audio could not be read",
        split_id=split,
        split_size=2,
    )
    [result] = await push(
        client, headers, recording(piece, T1, split_from_id=parent, created_by_split_id=split)
    )
    assert result["status"] == "applied"
    assert (result["row"]["state"], result["row"]["error"]) == (
        "failed",
        "The audio could not be read",
    )
    assert await _job_kinds(verify_session, parent) == []


async def test_tune_delete_that_removes_a_piece_lets_the_sweep_queue_its_parent_split_job(
    client, premium_headers, verify_session, engine
) -> None:
    parent, piece, split, tune = uid(), uid(), split_uid(T0), uid()
    headers = await premium_headers("user_a")
    await push(client, headers, change("tunes", tune, T0, title="Angeline"))
    await _ready_parent(client, headers, verify_session, parent, split_id=split, split_size=2)
    await push(
        client,
        headers,
        recording(piece, T1, split_from_id=parent, created_by_split_id=split, tune_id=tune),
    )
    await verify_session.execute(delete(Job).where(Job.recording_id == uuid.UUID(parent)))
    await verify_session.commit()

    [result] = await push(client, headers, change("tunes", tune, T2, op="delete"))
    assert result["status"] == "applied"
    assert await _piece_state(verify_session, piece) == "processing"
    assert await queue_ready_splits(make_sessionmaker(engine)) == 1
    assert await _job_kinds(verify_session, parent) == ["split"]
    assert await queue_ready_splits(make_sessionmaker(engine)) == 0


async def test_tune_delete_unfiles_a_held_parent_and_keeps_its_loops(
    client, premium_headers, verify_session
) -> None:
    parent, piece, other, loop, split, tune = uid(), uid(), uid(), uid(), split_uid(T0), uid()
    headers = await premium_headers("user_a")
    await push(client, headers, change("tunes", tune, T0, title="Angeline"))
    await _ready_parent(
        client, headers, verify_session, parent, split_id=split, split_size=2, tune_id=tune
    )
    await push(
        client,
        headers,
        recording(piece, T1, split_from_id=parent, created_by_split_id=split),
        recording(other, T1, tune_id=tune),
        change(
            "recording_loops",
            loop,
            T1,
            recording_id=parent,
            label="B part",
            start_ms=1000,
            end_ms=5000,
            color=2,
        ),
    )

    verify_session.expire_all()
    parent_edited_at = (await verify_session.get(Recording, uuid.UUID(parent))).updated_at

    [result] = await push(client, headers, change("tunes", tune, T2, op="delete"))
    assert result["status"] == "applied"
    verify_session.expire_all()
    kept = await verify_session.get(Recording, uuid.UUID(parent))
    assert (kept.deleted_at, kept.tune_id, kept.updated_at) == (None, None, parent_edited_at)
    assert (await verify_session.get(RecordingLoop, uuid.UUID(loop))).deleted_at is None
    assert (await verify_session.get(Recording, uuid.UUID(other))).deleted_at == T2
    assert await _piece_state(verify_session, piece) == "processing"
    [row] = [
        r["row"]
        for r in (await pull(client, headers))["rows"]
        if r["table"] == "recordings" and r["row"]["id"] == parent
    ]
    assert (row["deleted_at"], row["tune_id"]) == (None, None)


async def test_piece_beyond_its_split_size_is_refused(
    client, premium_headers, verify_session
) -> None:
    parent, split = uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent, split_id=split, split_size=2)
    [first] = await push(
        client, headers, recording(uid(), T1, split_from_id=parent, created_by_split_id=split)
    )
    [extra] = await push(
        client, headers, recording(uid(), T1, split_from_id=parent, created_by_split_id=split)
    )
    assert first["status"] == "applied"
    assert extra["status"] == "invalid"
    assert extra["reason"] == SPLIT_FULL


async def _split_parent(client, headers, verify_session) -> tuple[str, str]:
    """A ready parent narrowed to [1_000, 60_000] by a split whose one piece starts at 60_000."""
    parent, split = uid(), split_uid(T0)
    await _ready_parent(
        client,
        headers,
        verify_session,
        parent,
        split_id=split,
        split_size=2,
        trim_start_ms=1_000,
        trim_end_ms=60_000,
    )
    await push(
        client,
        headers,
        recording(
            uid(),
            T1,
            split_from_id=parent,
            created_by_split_id=split,
            trim_start_ms=60_000,
            trim_end_ms=180_000,
        ),
    )
    return parent, split


async def test_push_without_split_columns_keeps_the_stored_split_and_trim(
    client, premium_headers, verify_session
) -> None:
    headers = await premium_headers("user_a")
    parent, split = await _split_parent(client, headers, verify_session)
    [result] = await push(client, headers, recording(parent, T2, label="Renamed"))
    assert result["status"] == "applied"
    row = result["row"]
    assert row["label"] == "Renamed"
    assert (row["split_id"], row["split_size"]) == (split, 2)
    assert (row["trim_start_ms"], row["trim_end_ms"]) == (1_000, 60_000)


async def test_push_never_widens_a_split_parent_past_its_pieces(
    client, premium_headers, verify_session
) -> None:
    headers = await premium_headers("user_a")
    parent, split = await _split_parent(client, headers, verify_session)
    [result] = await push(
        client,
        headers,
        recording(parent, T2, split_id=split, split_size=2, trim_start_ms=0, trim_end_ms=120_000),
    )
    assert result["status"] == "applied"
    assert (result["row"]["trim_start_ms"], result["row"]["trim_end_ms"]) == (1_000, 60_000)


@pytest.mark.parametrize("premium", [True, False], ids=["premium", "free"])
@pytest.mark.parametrize("split_first", [True, False], ids=["split first", "edit first"])
async def test_a_split_and_a_newer_edit_without_it_agree_in_either_order(
    client, premium_headers, verify_session, settings, *, split_first: bool, premium: bool
) -> None:
    parent, piece, split, loop = uid(), uid(), split_uid(T0), uid()
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    # A loop that runs past where the split's first piece begins.
    await push(
        client,
        headers,
        change(
            "recording_loops",
            loop,
            T0,
            recording_id=parent,
            start_ms=50_000,
            end_ms=80_000,
            color=2,
        ),
    )
    if not premium:
        await end_premium(client, headers, verify_session, settings)
    split_push = [
        recording(
            parent, T1, split_id=split, split_size=2, trim_start_ms=1_000, trim_end_ms=60_000
        ),
        recording(
            piece,
            T1,
            split_from_id=parent,
            created_by_split_id=split,
            trim_start_ms=60_000,
            trim_end_ms=180_000,
        ),
    ]
    # A device that has not pulled the split widens the parent's trim later.
    widen = [recording(parent, T2, label="Wide", trim_start_ms=0, trim_end_ms=120_000)]

    for pushed in [split_push, widen] if split_first else [widen, split_push]:
        await push(client, headers, *pushed)

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(parent))
    stored_loop = await verify_session.get(RecordingLoop, uuid.UUID(loop))
    assert (stored.label, stored.updated_at) == ("Wide", T2)
    assert stored_loop.deleted_at is None
    if premium:
        assert (stored.split_id, stored.split_size) == (uuid.UUID(split), 2)
        assert (stored.trim_start_ms, stored.trim_end_ms) == (1_000, 60_000)
        assert (stored_loop.start_ms, stored_loop.end_ms) == (50_000, 60_000)
        assert await _piece_state(verify_session, piece) == "processing"
        assert "split" in await _job_kinds(verify_session, parent)
    else:
        assert (stored.split_id, stored.split_size) == (None, None)
        assert (stored.trim_start_ms, stored.trim_end_ms) == (0, 120_000)
        assert (stored_loop.start_ms, stored_loop.end_ms) == (50_000, 80_000)


@pytest.mark.parametrize(
    "arrivals",
    [("parent", "piece", "edit"), ("parent", "edit", "piece"), ("edit", "parent", "piece")],
    ids=" then ".join,
)
async def test_a_split_parent_trimmed_narrower_ends_the_same_whenever_its_piece_arrives(
    client, premium_headers, verify_session, arrivals: tuple[str, ...]
) -> None:
    parent, split, loop = uid(), split_uid(T0), uid()
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    await push(
        client,
        headers,
        change(
            "recording_loops",
            loop,
            T0,
            recording_id=parent,
            start_ms=30_000,
            end_ms=80_000,
            color=2,
        ),
    )
    pushes = {
        # The device that split the parent at 60_000 trimmed it narrower before it pushed.
        "parent": recording(
            parent, T1, split_id=split, split_size=2, trim_start_ms=1_000, trim_end_ms=40_000
        ),
        "piece": recording(
            uid(),
            T1,
            split_from_id=parent,
            created_by_split_id=split,
            trim_start_ms=60_000,
            trim_end_ms=180_000,
        ),
        # A device that has not pulled the split still holds the whole recording.
        "edit": recording(parent, T2, label="Moved"),
    }

    for arrival in arrivals:
        await push(client, headers, pushes[arrival])

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(parent))
    stored_loop = await verify_session.get(RecordingLoop, uuid.UUID(loop))
    assert (stored.label, stored.updated_at) == ("Moved", T2)
    assert (stored.trim_start_ms, stored.trim_end_ms) == (1_000, 60_000)
    assert stored_loop.deleted_at is None
    assert stored_loop.end_ms <= stored.trim_end_ms
    assert "split" in await _job_kinds(verify_session, parent)


@pytest.mark.parametrize("split_first", [True, False], ids=["split first", "delete first"])
async def test_a_split_and_a_tune_delete_that_named_its_parent_agree_in_either_order(
    client, premium_headers, verify_session, *, split_first: bool
) -> None:
    parent, piece, split, tune = uid(), uid(), split_uid(T0), uid()
    headers = await premium_headers("user_a")
    await push(client, headers, change("tunes", tune, T0, title="Gone"))
    await _ready_parent(client, headers, verify_session, parent, tune_id=tune)
    tune_delete = change("tunes", tune, T1, op="delete")
    tune_delete["cascaded"] = [{"table": "recordings", "id": parent}]
    # The splitting device never saw the delete, so its parent and piece still name the tune.
    split_push = [
        recording(
            parent,
            T2,
            tune_id=tune,
            label="Split",
            split_id=split,
            split_size=2,
            trim_start_ms=1_000,
            trim_end_ms=60_000,
        ),
        recording(
            piece,
            T2,
            tune_id=tune,
            split_from_id=parent,
            created_by_split_id=split,
            trim_start_ms=60_000,
            trim_end_ms=180_000,
        ),
    ]

    for pushed in [split_push, [tune_delete]] if split_first else [[tune_delete], split_push]:
        await push(client, headers, *pushed)

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(parent))
    assert (stored.deleted_at, stored.tune_id, stored.label, stored.updated_at) == (
        None,
        None,
        "Split",
        T2,
    )
    assert (stored.split_id, stored.split_size) == (uuid.UUID(split), 2)
    assert (stored.trim_start_ms, stored.trim_end_ms) == (1_000, 60_000)
    stored_piece = await verify_session.get(Recording, uuid.UUID(piece))
    assert (stored_piece.deleted_at, stored_piece.tune_id) == (None, None)
    assert await _piece_state(verify_session, piece) == "processing"
    assert "split" in await _job_kinds(verify_session, parent)


async def test_a_split_older_than_the_stored_one_never_revives_a_tune_deleted_parent(
    client, premium_headers, verify_session
) -> None:
    parent, tune = uid(), uid()
    stored_split, older_split = split_uid(T0), split_uid(T0 - timedelta(minutes=1))
    headers = await premium_headers("user_a")
    await push(client, headers, change("tunes", tune, T0, title="Gone"))
    await _ready_parent(
        client, headers, verify_session, parent, tune_id=tune, split_id=stored_split, split_size=2
    )
    tune_delete = change("tunes", tune, T2, op="delete")
    tune_delete["cascaded"] = [{"table": "recordings", "id": parent}]
    await push(client, headers, tune_delete)
    # A device that never pulled the stored split edits the parent, split earlier, before the delete.
    await push(
        client,
        headers,
        recording(parent, T1, tune_id=tune, split_id=older_split, split_size=2, trim_end_ms=60_000),
    )

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(parent))
    assert stored.deleted_at == T2
    assert stored.split_id == uuid.UUID(stored_split)


@pytest.mark.parametrize("split_first", [True, False], ids=["split first", "delete first"])
async def test_a_split_reaching_a_parent_its_tune_delete_removed_ignores_the_quota(
    client, app, premium_headers, verify_session, *, split_first: bool
) -> None:
    app.state.settings.premium_quota_bytes = 1000
    parent, piece, split, tune, other = uid(), uid(), split_uid(T0), uid(), uid()
    headers = await premium_headers("user_a")
    await push(client, headers, change("tunes", tune, T0, title="Gone"), recording(other))
    await _ready_parent(client, headers, verify_session, parent, tune_id=tune, playback_bytes=800)
    await verify_session.execute(
        update(Recording).where(Recording.id == other).values(state="ready", playback_bytes=300)
    )
    await verify_session.commit()
    tune_delete = change("tunes", tune, T1, op="delete")
    tune_delete["cascaded"] = [{"table": "recordings", "id": parent}]
    split_push = _split_push(
        parent, piece, split, T2, 60_000, tune=tune, label="Split", trim_start_ms=1_000
    )

    for pushed in [split_push, [tune_delete]] if split_first else [[tune_delete], split_push]:
        await push(client, headers, *pushed)

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(parent))
    assert (stored.deleted_at, stored.tune_id, stored.split_id) == (None, None, uuid.UUID(split))
    assert await _piece_state(verify_session, piece) == "processing"


@pytest.mark.parametrize(
    ("state", "revived"),
    [
        # A failed parent follows the newer write, as the split-first order unfiles it.
        pytest.param("failed", True, id="failed"),
        # A purged parent has no files left, so its pieces could never be cut.
        pytest.param("pending_upload", False, id="purged"),
    ],
)
async def test_a_newer_split_revives_a_removed_failed_parent_but_not_a_purged_one(
    client, premium_headers, verify_session, state: str, *, revived: bool
) -> None:
    parent, piece, split, tune = uid(), uid(), split_uid(T0), uid()
    headers = await premium_headers("user_a")
    await push(client, headers, change("tunes", tune, T0, title="Gone"))
    await _ready_parent(client, headers, verify_session, parent, tune_id=tune)
    tune_delete = change("tunes", tune, T1, op="delete")
    tune_delete["cascaded"] = [{"table": "recordings", "id": parent}]
    await push(client, headers, tune_delete)
    # A failed parent, or one the purge reset to wait for an upload.
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == parent)
        .values(state=state, playback_key=None, playback_bytes=None)
    )
    await verify_session.commit()

    [parent_result, _] = await push(
        client,
        headers,
        *_split_push(
            parent, piece, split, T2, 60_000, tune=tune, label="Split", trim_start_ms=1_000
        ),
    )

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(parent))
    if revived:
        assert parent_result["status"] == "applied"
        assert (stored.deleted_at, stored.tune_id) == (None, None)
    else:
        assert parent_result["status"] == "stale"
        assert stored.deleted_at == T1


@pytest.mark.parametrize(
    ("by_tune_delete", "own_delete_at"),
    [(True, None), (False, T1), (True, T1 + timedelta(seconds=1))],
    ids=["tune delete", "own delete", "tune delete then own delete"],
)
async def test_a_new_piece_revives_only_a_parent_a_tune_delete_removed(
    client, premium_headers, verify_session, *, by_tune_delete: bool, own_delete_at: datetime | None
) -> None:
    parent, piece, tune = uid(), uid(), uid()
    headers = await premium_headers("user_a")
    await push(client, headers, change("tunes", tune, T0, title="Gone"))
    await _ready_parent(client, headers, verify_session, parent, tune_id=tune)
    if by_tune_delete:
        tune_delete = change("tunes", tune, T1, op="delete")
        tune_delete["cascaded"] = [{"table": "recordings", "id": parent}]
        await push(client, headers, tune_delete)
    if own_delete_at is not None:
        await push(client, headers, change("recordings", parent, own_delete_at, op="delete"))

    [result] = await push(
        client,
        headers,
        recording(piece, T2, split_from_id=parent, created_by_split_id=uid()),
    )
    assert result["status"] == "applied"

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(parent))
    if own_delete_at is None:
        assert (stored.deleted_at, stored.tune_id) == (None, None)
    else:
        assert (stored.deleted_at, stored.tune_id) == (own_delete_at, uuid.UUID(tune))


async def test_push_may_narrow_a_split_parent(client, premium_headers, verify_session) -> None:
    headers = await premium_headers("user_a")
    parent, split = await _split_parent(client, headers, verify_session)
    [result] = await push(
        client,
        headers,
        recording(
            parent, T2, split_id=split, split_size=2, trim_start_ms=5_000, trim_end_ms=50_000
        ),
    )
    assert (result["row"]["trim_start_ms"], result["row"]["trim_end_ms"]) == (5_000, 50_000)


async def test_push_with_a_new_split_id_applies_the_new_split(
    client, premium_headers, verify_session
) -> None:
    headers = await premium_headers("user_a")
    parent, _ = await _split_parent(client, headers, verify_session)
    again = split_uid(T2)
    [result] = await push(
        client,
        headers,
        recording(
            parent, T2, split_id=again, split_size=3, trim_start_ms=1_000, trim_end_ms=20_000
        ),
    )
    assert result["status"] == "applied"
    row = result["row"]
    assert (row["split_id"], row["split_size"]) == (again, 3)
    assert (row["trim_start_ms"], row["trim_end_ms"]) == (1_000, 20_000)


async def test_piece_before_its_parents_split_waits_then_queues_the_split(
    client, premium_headers, verify_session
) -> None:
    parent, piece, split = uid(), uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    [result] = await push(
        client,
        headers,
        recording(
            piece,
            T1,
            split_from_id=parent,
            created_by_split_id=split,
            trim_start_ms=60_000,
            trim_end_ms=180_000,
        ),
    )
    assert result["status"] == "applied"
    assert await _piece_state(verify_session, piece) == "processing"
    assert await _job_kinds(verify_session, parent) == []

    await push(
        client,
        headers,
        recording(parent, T2, split_id=split, split_size=2, trim_end_ms=60_000),
    )
    assert await _piece_state(verify_session, piece) == "processing"
    assert await _job_kinds(verify_session, parent) == ["split"]


async def _push_piece(client, headers, parent: str, split: str) -> str:
    [result] = await push(
        client, headers, recording(uid(), T1, split_from_id=parent, created_by_split_id=split)
    )
    return result["reason"] if result["status"] == "invalid" else result["status"]


@pytest.mark.parametrize(
    ("one_split", "parent_has_split", "third"),
    [
        pytest.param(True, True, SPLIT_FULL, id="one-split"),
        pytest.param(True, False, SPLIT_FULL, id="before-its-split"),
        pytest.param(False, False, SPLIT_FULL, id="unknown-splits"),
        # Each new split fails the last one's waiting piece, which then holds no room.
        pytest.param(False, True, "applied", id="replaced-splits"),
    ],
)
async def test_a_parent_holds_at_most_one_split_of_waiting_pieces(
    client, premium_headers, verify_session, monkeypatch, one_split, parent_has_split, third
) -> None:
    monkeypatch.setattr(rules, "MAX_SPLIT_PIECES", 3)
    parent, split = uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    reasons = []
    for n in range(3):
        if not one_split:
            split = split_uid(T0)
        if parent_has_split:
            # A split of three, so only the ceiling across splits refuses the third piece.
            at = T1 + timedelta(seconds=n)
            await push(client, headers, recording(parent, at, split_id=split, split_size=3))
        reasons.append(await _push_piece(client, headers, parent, split))
    assert reasons == ["applied", "applied", third]


async def test_a_parent_holds_a_bounded_number_of_replaced_pieces(
    client, premium_headers, verify_session, monkeypatch
) -> None:
    monkeypatch.setattr(rules, "MAX_SPLIT_PIECES", 3)
    parent = uid()
    headers = await premium_headers("user_a")
    await _ready_parent(
        client, headers, verify_session, parent, split_id=split_uid(T0), split_size=2
    )
    reasons = [await _push_piece(client, headers, parent, uid()) for _ in range(3)]
    assert reasons == ["applied", "applied", SPLIT_FULL]


@pytest.mark.parametrize("finished_state", ["ready", "failed"])
async def test_finished_pieces_leave_room_for_another_split(
    client, premium_headers, verify_session, monkeypatch, finished_state
) -> None:
    monkeypatch.setattr(rules, "MAX_SPLIT_PIECES", 3)
    parent = uid()
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent)
    for _ in range(2):
        await _push_piece(client, headers, parent, uid())
    await verify_session.execute(
        update(Recording).where(Recording.split_from_id == parent).values(state=finished_state)
    )
    await verify_session.commit()
    assert await _push_piece(client, headers, parent, uid()) == "applied"


async def test_a_failed_parent_holds_a_bounded_number_of_pieces(
    client, premium_headers, verify_session, monkeypatch
) -> None:
    monkeypatch.setattr(rules, "MAX_SPLIT_PIECES", 3)
    parent = uid()
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent, state="failed", error="bad")
    reasons = [await _push_piece(client, headers, parent, uid()) for _ in range(3)]
    assert reasons == ["applied", "applied", SPLIT_FULL]


async def test_deleting_a_failed_piece_lets_the_sweep_queue_the_parent_split_job(
    client, premium_headers, verify_session, engine
) -> None:
    parent, piece, split = uid(), uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await _ready_parent(client, headers, verify_session, parent, split_id=split, split_size=2)
    await push(
        client, headers, recording(piece, T1, split_from_id=parent, created_by_split_id=split)
    )
    await verify_session.execute(delete(Job).where(Job.recording_id == uuid.UUID(parent)))
    await verify_session.execute(
        update(Recording).where(Recording.id == uuid.UUID(piece)).values(state="failed")
    )
    await verify_session.commit()
    assert await _job_kinds(verify_session, parent) == []

    [result] = await push(client, headers, change("recordings", piece, T2, op="delete"))
    assert result["status"] == "applied"
    assert await queue_ready_splits(make_sessionmaker(engine)) == 1
    assert await _job_kinds(verify_session, parent) == ["split"]


async def test_pull_returns_split_completion_and_push_cannot_write_it(
    client, premium_headers, verify_session
) -> None:
    parent, split = uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    await push(client, headers, recording(parent))
    await push(client, headers, recording(parent, T1, split_id=split, split_size=2))
    [ignored] = await push(client, headers, recording(parent, T2, split_completed_id=split))
    assert ignored["status"] == "applied"
    assert ignored["row"]["split_completed_id"] is None
    await verify_session.execute(
        update(Recording).where(Recording.id == parent).values(split_completed_id=split)
    )
    await verify_session.commit()
    [row] = [
        r["row"]
        for r in (await pull(client, headers))["rows"]
        if r["table"] == "recordings" and r["row"]["id"] == parent
    ]
    assert row["split_completed_id"] == split
