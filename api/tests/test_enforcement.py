"""A free account keeps every edit and delete but cannot add recordings past its limit or split one."""

from __future__ import annotations

import uuid
from dataclasses import dataclass
from datetime import timedelta
from typing import TYPE_CHECKING

import pytest
from sqlalchemy import delete, select, update

from crosstune.models import Job, Recording, Scan
from crosstune.vocabulary import PREMIUM_REQUIRED
from tests.helpers import (
    T0,
    T1,
    T2,
    change,
    end_premium,
    give_premium,
    push,
    recording,
    split_uid,
    uid,
)
from tests.test_import_job import PAGE
from tests.test_scans_sync import scan, tune_change

if TYPE_CHECKING:
    import httpx2

pytestmark = pytest.mark.anyio

FREE_QUOTA = 100_000_000
SPLIT = split_uid(T0)


async def _recording_slot(client, headers, rec: str, bytes_: int = 1000) -> httpx2.Response:
    return await client.post(
        f"/v1/recordings/{rec}/upload-slot",
        json={"bytes": bytes_, "content_type": "audio/mp4"},
        headers=headers,
    )


async def _scan_slot(client, headers, scan_id: str, bytes_: int = 1000) -> httpx2.Response:
    return await client.post(
        f"/v1/scans/{scan_id}/upload-slot",
        json={"bytes": bytes_, "content_type": "image/jpeg"},
        headers=headers,
    )


def _recordings(count: int) -> list[dict]:
    """New recordings created one second apart, oldest first."""
    return [recording(uid(), T0 + timedelta(seconds=second)) for second in range(count)]


async def test_free_recording_past_the_limit_is_refused_until_one_is_deleted(
    client, auth_headers, verify_session
) -> None:
    headers = auth_headers("user_a")
    *held, fifth, sixth = _recordings(6)
    await push(client, headers, *held)

    (applied,) = await push(client, headers, fifth)
    assert applied["status"] == "applied", applied

    (refused,) = await push(client, headers, sixth)
    assert refused["status"] == "invalid"
    assert refused["reason"] == PREMIUM_REQUIRED
    assert await verify_session.get(Recording, uuid.UUID(sixth["id"])) is None

    await push(client, headers, change("recordings", held[0]["id"], T1, op="delete"))
    (applied,) = await push(client, headers, sixth)
    assert applied["status"] == "applied", applied


async def test_free_push_counts_the_recordings_it_already_added(client, auth_headers) -> None:
    headers = auth_headers("user_a")

    results = await push(client, headers, *_recordings(6))

    assert [r["status"] for r in results] == ["applied"] * 5 + ["invalid"]
    assert results[5]["reason"] == PREMIUM_REQUIRED


@pytest.mark.parametrize(
    ("import_state", "status"),
    [
        pytest.param("processing", "invalid", id="an import counts"),
        pytest.param("failed", "applied", id="a failed import without audio does not"),
    ],
)
async def test_free_link_import_counts_unless_it_failed(
    client, auth_headers, verify_session, import_state: str, status: str
) -> None:
    headers = auth_headers("user_a")
    link = recording(uid(), source="import", origin="slippery_hill", origin_url=PAGE)
    *held, added = _recordings(5)
    results = await push(client, headers, link, *held)
    assert {r["status"] for r in results} == {"applied"}, results
    await verify_session.execute(
        update(Recording).where(Recording.id == link["id"]).values(state=import_state)
    )
    await verify_session.commit()

    (result,) = await push(client, headers, added)

    assert result["status"] == status, result


async def test_free_new_recording_that_belongs_to_a_split_is_refused_with_room(
    client, auth_headers
) -> None:
    headers = auth_headers("user_a")
    parent = uid()
    await push(client, headers, recording(parent))

    results = await push(
        client,
        headers,
        recording(uid(), T1, split_from_id=parent, created_by_split_id=SPLIT),
        recording(uid(), T1, split_id=SPLIT, split_size=2),
    )

    assert [(r["status"], r["reason"]) for r in results] == [("invalid", PREMIUM_REQUIRED)] * 2


@pytest.mark.parametrize(
    ("position", "trim_end_ms"),
    [
        pytest.param(4, 4000, id="the fifth oldest takes the pushed trim"),
        pytest.param(5, 5000, id="the sixth oldest keeps the stored trim"),
    ],
)
async def test_free_trim_changes_only_a_recording_that_plays(
    client, premium_headers, verify_session, settings, position: int, trim_end_ms: int
) -> None:
    headers = await premium_headers("user_a")
    held = _recordings(6)
    for row in held:
        row["data"] |= {"trim_start_ms": 1000, "trim_end_ms": 5000}
    await push(client, headers, *held)
    await end_premium(client, headers, verify_session, settings)
    edited = held[position]["id"]

    (result,) = await push(
        client,
        headers,
        recording(edited, T1, label="Renamed", trim_start_ms=1000, trim_end_ms=4000),
    )

    assert result["status"] == "applied", result
    assert result["row"]["label"] == "Renamed"
    assert (result["row"]["trim_start_ms"], result["row"]["trim_end_ms"]) == (1000, trim_end_ms)


@pytest.mark.parametrize(
    "pushed",
    [
        pytest.param({"split_size": 50}, id="split-size"),
        pytest.param(
            {"split_id": split_uid(T1), "split_size": 3, "trim_end_ms": 4000}, id="newer-split"
        ),
        pytest.param(
            {
                "split_id": split_uid(T0 - timedelta(seconds=1)),
                "split_size": 3,
                "trim_end_ms": 4000,
            },
            id="older-split",
        ),
    ],
)
async def test_free_split_change_keeps_the_stored_trim_and_split(
    client, premium_headers, verify_session, settings, pushed: dict[str, object]
) -> None:
    headers = await premium_headers("user_a")
    rec = uid()
    kept = {"trim_start_ms": 1000, "trim_end_ms": 5000, "split_id": SPLIT, "split_size": 2}
    await push(client, headers, recording(rec, **kept))
    # A ready file cut to the stored trim, so a changed trim would otherwise queue a trim job.
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(
            state="ready",
            playback_start_ms=1000,
            playback_end_ms=5000,
            source_duration_ms=10_000,
        )
    )
    await verify_session.commit()
    await end_premium(client, headers, verify_session, settings)

    (result,) = await push(client, headers, recording(rec, T1, label="Renamed", **kept | pushed))

    assert result["status"] == "applied", result
    assert result["row"]["label"] == "Renamed"
    assert {column: result["row"][column] for column in kept} == kept
    stored = await verify_session.get(Recording, uuid.UUID(rec))
    await verify_session.refresh(stored)
    assert {column: getattr(stored, column) for column in kept} == {
        **kept,
        "split_id": uuid.UUID(SPLIT),
    }
    jobs = await verify_session.scalars(select(Job.kind).where(Job.recording_id == uuid.UUID(rec)))
    assert "trim" not in list(jobs)


async def test_free_delete_of_a_recording_applies(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    rec = uid()
    await push(client, headers, recording(rec))

    (result,) = await push(client, headers, change("recordings", rec, T1, op="delete"))

    assert result["status"] == "applied"
    assert result["row"]["deleted_at"] is not None


async def test_free_restore_of_a_deleted_recording_applies_at_the_limit(
    client, auth_headers
) -> None:
    headers = auth_headers("user_a")
    rec = uid()
    await push(client, headers, recording(rec))
    await push(client, headers, change("recordings", rec, T1, op="delete"), *_recordings(5))

    (result,) = await push(client, headers, recording(rec, T2, label="Back"))

    assert result["status"] == "applied", result
    assert result["row"]["deleted_at"] is None
    assert result["row"]["label"] == "Back"


@pytest.mark.parametrize(
    "held",
    [pytest.param(1, id="within the limit"), pytest.param(39, id="lapsed with 40 recordings")],
)
async def test_free_recording_slot_is_granted_up_to_the_quota(
    client, premium_headers, verify_session, settings, held: int
) -> None:
    headers = await premium_headers("user_a")
    *stored, waiting = _recordings(held + 1)
    await push(client, headers, *stored, waiting)
    await verify_session.execute(
        update(Recording)
        .where(Recording.id.in_([row["id"] for row in stored]))
        .values(state="ready", playback_bytes=0)
    )
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == stored[0]["id"])
        .values(playback_bytes=settings.free_quota_bytes - 1000)
    )
    await verify_session.commit()
    await end_premium(client, headers, verify_session, settings)

    refused = await _recording_slot(client, headers, waiting["id"], bytes_=1001)
    assert refused.status_code == 413, refused.text
    assert refused.json()["type"] == "urn:crosstune:quota-exceeded"
    granted = await _recording_slot(client, headers, waiting["id"], bytes_=1000)
    assert granted.status_code == 200, granted.text


async def _fail_recording(
    client, headers, verify_session, kind: str, *, others: int, playback_bytes: int | None = None
) -> str:
    """Store a failed recording beside `others` that count, the first of them a split parent.

    Returns:
        str: The failed recording's id.
    """
    parent, *rest = _recordings(others)
    fields = {
        "recorded": {},
        "import": {"source": "import", "origin": "slippery_hill", "origin_url": PAGE},
        "piece": {"split_from_id": parent["id"], "created_by_split_id": SPLIT},
    }[kind]
    failed = recording(uid(), T1, **fields)
    results = await push(client, headers, parent, *rest, failed)
    assert {r["status"] for r in results} == {"applied"}, results
    await verify_session.execute(delete(Job))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == parent["id"])
        .values(state="ready", split_id=SPLIT, split_size=2)
    )
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == failed["id"])
        .values(state="failed", error="x", playback_bytes=playback_bytes)
    )
    await verify_session.commit()
    return failed["id"]


async def _request_slot_or_retry(client, headers, rec: str, route: str) -> httpx2.Response:
    if route == "upload-slot":
        return await _recording_slot(client, headers, rec)
    return await client.post(f"/v1/recordings/{rec}/retry", headers=headers)


@dataclass(frozen=True)
class _FailedCase:
    """A failed recording with no audio beside `others` that count, and what its request gives."""

    kind: str
    route: str
    others: int
    status: int
    state: str


@pytest.mark.parametrize(
    "case",
    [
        _FailedCase("recorded", "upload-slot", others=4, status=200, state="pending_upload"),
        _FailedCase("recorded", "upload-slot", others=5, status=403, state="failed"),
        _FailedCase("recorded", "retry", others=4, status=204, state="uploaded"),
        _FailedCase("recorded", "retry", others=5, status=403, state="failed"),
        _FailedCase("import", "retry", others=4, status=204, state="processing"),
        _FailedCase("import", "retry", others=5, status=403, state="failed"),
        _FailedCase("piece", "retry", others=4, status=204, state="processing"),
        _FailedCase("piece", "retry", others=5, status=403, state="failed"),
    ],
    ids=lambda case: f"{case.kind}-{case.route}-{case.others}-others",
)
async def test_free_failed_recording_without_audio_needs_room(
    client, premium_headers, verify_session, settings, case: _FailedCase
) -> None:
    headers = await premium_headers("user_a")
    rec = await _fail_recording(client, headers, verify_session, case.kind, others=case.others)
    await end_premium(client, headers, verify_session, settings)

    response = await _request_slot_or_retry(client, headers, rec, case.route)

    assert response.status_code == case.status, response.text
    assert ("urn:crosstune:premium-required" in response.text) == (case.status == 403)
    state = await verify_session.scalar(select(Recording.state).where(Recording.id == rec))
    assert state == case.state


@pytest.mark.parametrize("route", ["upload-slot", "retry"])
async def test_free_failed_recording_with_audio_already_has_its_place(
    client, premium_headers, verify_session, settings, route
) -> None:
    headers = await premium_headers("user_a")
    rec = await _fail_recording(
        client, headers, verify_session, "recorded", others=5, playback_bytes=800
    )
    await end_premium(client, headers, verify_session, settings)

    response = await _request_slot_or_retry(client, headers, rec, route)

    assert response.is_success, response.text


async def test_free_push_of_a_new_scan_applies(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    tune = uid()

    results = await push(client, headers, tune_change(tune), scan(uid(), tune))

    assert [r["status"] for r in results] == ["applied", "applied"], results


async def test_free_scan_slot_is_granted_up_to_the_quota(
    client, auth_headers, verify_session, settings
) -> None:
    headers = auth_headers("user_a")
    tune, scan_id, held = uid(), uid(), uid()
    await push(client, headers, tune_change(tune), scan(scan_id, tune), recording(held))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == held)
        .values(state="ready", playback_bytes=settings.free_quota_bytes - 1000)
    )
    await verify_session.commit()

    refused = await _scan_slot(client, headers, scan_id, bytes_=1001)
    assert refused.status_code == 413, refused.text
    assert refused.json()["type"] == "urn:crosstune:quota-exceeded"
    granted = await _scan_slot(client, headers, scan_id, bytes_=1000)
    assert granted.status_code == 200, granted.text


async def test_free_adds_scans_on_any_tune_and_shares_one_quota_with_recordings(
    client, auth_headers, verify_session
) -> None:
    headers = auth_headers("user_a")
    tunes = [uid() for _ in range(3)]
    stored, filling = uid(), uid()
    others = [uid() for _ in tunes]
    big, waiting = uid(), uid()
    results = await push(
        client,
        headers,
        *(tune_change(tune) for tune in tunes),
        scan(stored, tunes[0]),
        scan(filling, tunes[0], position=1),
        *(scan(other, tune, position=2) for other, tune in zip(others, tunes, strict=True)),
        recording(big),
        recording(waiting),
    )
    assert {r["status"] for r in results} == {"applied"}, results
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == big)
        .values(state="ready", playback_bytes=FREE_QUOTA - 3000)
    )
    await verify_session.execute(
        update(Scan).where(Scan.id == stored).values(state="ready", file_bytes=1000)
    )
    await verify_session.commit()

    storage = (await client.get("/v1/me", headers=headers)).json()["storage"]
    assert (storage["quota_bytes"], storage["used_bytes"]) == (FREE_QUOTA, FREE_QUOTA - 2000)
    assert (await _scan_slot(client, headers, filling, bytes_=2001)).status_code == 413
    assert (await _scan_slot(client, headers, filling, bytes_=2000)).status_code == 200
    assert (await _recording_slot(client, headers, waiting, bytes_=1)).status_code == 413
    assert (await _scan_slot(client, headers, others[1], bytes_=1)).status_code == 413


async def test_free_at_quota_then_comp_raises_it(
    client, auth_headers, verify_session, settings
) -> None:
    headers = auth_headers("user_a")
    held, rec = uid(), uid()
    await push(client, headers, recording(held), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == held)
        .values(state="ready", playback_bytes=FREE_QUOTA)
    )
    await verify_session.commit()

    assert (await _recording_slot(client, headers, rec, bytes_=1)).status_code == 413

    await give_premium(client, headers, verify_session, settings)

    assert (await _recording_slot(client, headers, rec, bytes_=1)).status_code == 200


async def test_me_reports_the_free_quota_and_every_file_on_free(
    client, auth_headers, verify_session, settings
) -> None:
    headers = auth_headers("user_a")
    tune, scan_id, rec = uid(), uid(), uid()
    await push(client, headers, tune_change(tune), scan(scan_id, tune), recording(rec))
    await verify_session.execute(
        update(Scan).where(Scan.id == scan_id).values(state="ready", file_bytes=700)
    )
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(state="ready", playback_bytes=9000)
    )
    await verify_session.commit()

    storage = (await client.get("/v1/me", headers=headers)).json()["storage"]

    assert storage["quota_bytes"] == settings.free_quota_bytes
    assert storage["used_bytes"] == 9700


async def test_free_stale_trim_change_reports_stale(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    rec = uid()
    await push(client, headers, recording(rec, T1, trim_start_ms=1000, trim_end_ms=5000))

    (result,) = await push(
        client, headers, recording(rec, T0, trim_start_ms=1000, trim_end_ms=4000)
    )

    assert result["status"] == "stale"
    assert result["row"]["trim_end_ms"] == 5000


async def test_free_account_downloads_its_recordings(client, auth_headers, verify_session) -> None:
    headers = auth_headers("user_a")
    rec = uid()
    await push(client, headers, recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == uuid.UUID(rec))
        .values(
            state="ready",
            playback_key=f"u/{rec}/playback.m4a",
            playback_bytes=1,
            playback_rev="abc12345",
            playback_start_ms=0,
        )
    )
    await verify_session.commit()

    response = await client.get(f"/v1/recordings/{rec}/download", headers=headers)

    assert response.status_code == 200, response.text
    assert response.json()["url"]
