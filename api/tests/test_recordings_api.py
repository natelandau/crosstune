"""Upload slots, upload completion, retries, downloads, and the storage figures on /v1/me."""

from __future__ import annotations

import secrets
import uuid
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING

import pytest
from sqlalchemy import delete, select, update

from crosstune.files.quota import OVER_QUOTA, confirm_token_hash
from crosstune.models import Job, Recording, Scan, UploadSlot
from crosstune.ratelimit import RateLimiter
from crosstune.storage.store import upload_key
from tests.helpers import T0, T1, T2, change, push, recording, split_uid, uid

if TYPE_CHECKING:
    from crosstune.storage.store import ObjectInfo

pytestmark = pytest.mark.anyio


async def slot(client, headers, rec: str, bytes_: int = 1000, content_type: str = "audio/mp4"):
    return await client.post(
        f"/v1/recordings/{rec}/upload-slot",
        json={"bytes": bytes_, "content_type": content_type},
        headers=headers,
    )


async def test_slot_returns_a_presigned_put(client, auth_headers, object_store) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    response = await slot(client, auth_headers("user_a"), rec)
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["url"].startswith("https://fake.r2/")
    assert "content_type=audio/mp4" in body["url"]
    assert datetime.fromisoformat(body["expires_at"]) > datetime.now(UTC)
    first = object_store.presigned[-1][1]
    assert f"/{rec}/upload-" in first
    await slot(client, auth_headers("user_a"), rec)
    assert object_store.presigned[-1][1] not in (first, first.rpartition("/")[0] + "/upload")


async def test_slot_needs_an_owned_pending_recording(client, auth_headers) -> None:
    rec = uid()
    assert (await slot(client, auth_headers("user_a"), rec)).status_code == 404
    await push(client, auth_headers("user_b"), recording(rec))
    assert (await slot(client, auth_headers("user_a"), rec)).status_code == 404


async def test_slot_refuses_a_file_over_the_cap(client, app, auth_headers) -> None:
    app.state.settings.recording_max_file_bytes = 500
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    response = await slot(client, auth_headers("user_a"), rec, bytes_=501)
    assert response.status_code == 413
    assert response.json()["type"] == "urn:crosstune:file-too-large"


async def mark_split_parent(verify_session, rec: str) -> None:
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(split_id=uuid.uuid4(), split_size=2)
    )
    await verify_session.commit()


async def test_slot_accepts_a_split_parent_over_the_cap_up_to_its_own_limit(
    client, app, auth_headers, verify_session
) -> None:
    app.state.settings.recording_max_file_bytes = 500
    app.state.settings.recording_split_parent_max_file_bytes = 2000
    parent, unsplit = uid(), uid()
    await push(client, auth_headers("user_a"), recording(parent), recording(unsplit))
    await mark_split_parent(verify_session, parent)
    assert (await slot(client, auth_headers("user_a"), parent, bytes_=2000)).status_code == 200
    refused = await slot(client, auth_headers("user_a"), parent, bytes_=2001)
    assert refused.status_code == 413
    assert refused.json()["type"] == "urn:crosstune:file-too-large"
    assert (await slot(client, auth_headers("user_a"), unsplit, bytes_=501)).status_code == 413


async def test_uploaded_accepts_a_split_parent_over_the_cap(
    client, app, auth_headers, object_store, verify_session
) -> None:
    app.state.settings.recording_max_file_bytes = 10
    app.state.settings.recording_split_parent_max_file_bytes = 100
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await mark_split_parent(verify_session, rec)
    await slot(client, auth_headers("user_a"), rec, bytes_=50)
    object_store.put_bytes(object_store.presigned[-1][1], b"x" * 50, "audio/mp4")
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 204


async def test_slot_refuses_when_quota_would_be_exceeded(
    client, app, auth_headers, verify_session
) -> None:
    app.state.settings.free_quota_bytes = 1500
    first, second = uid(), uid()
    await push(client, auth_headers("user_a"), recording(first), recording(second))
    await verify_session.execute(
        update(Recording).where(Recording.id == first).values(state="ready", playback_bytes=1000)
    )
    await verify_session.commit()
    response = await slot(client, auth_headers("user_a"), second, bytes_=600)
    assert response.status_code == 413
    assert response.json()["type"] == "urn:crosstune:quota-exceeded"
    assert (await slot(client, auth_headers("user_a"), second, bytes_=500)).status_code == 200


async def test_open_slots_count_toward_quota_until_they_expire(
    client, app, auth_headers, verify_session
) -> None:
    app.state.settings.free_quota_bytes = 1000
    first, second = uid(), uid()
    await push(client, auth_headers("user_a"), recording(first), recording(second))
    assert (await slot(client, auth_headers("user_a"), first, bytes_=800)).status_code == 200
    assert (await slot(client, auth_headers("user_a"), second, bytes_=300)).status_code == 413
    await verify_session.execute(
        update(UploadSlot)
        .where(UploadSlot.recording_id == first)
        .values(expires_at=datetime.now(UTC) - timedelta(seconds=1))
    )
    await verify_session.commit()
    assert (await slot(client, auth_headers("user_a"), second, bytes_=300)).status_code == 200


async def test_slot_signs_the_declared_size(client, auth_headers) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    response = await slot(client, auth_headers("user_a"), rec, bytes_=321)
    assert "content_length=321" in response.json()["url"]


async def test_slot_can_be_reissued_and_replaces_the_declared_size(
    client, auth_headers, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=100)
    await slot(client, auth_headers("user_a"), rec, bytes_=200)
    stored = await verify_session.scalar(select(UploadSlot).where(UploadSlot.recording_id == rec))
    assert stored.declared_bytes == 200


async def test_slot_rejects_a_non_audio_content_type(client, auth_headers) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    response = await slot(client, auth_headers("user_a"), rec, content_type="video/mp4")
    assert response.status_code == 422
    # What a browser's MediaRecorder declares, and what the signature must cover.
    accepted = await slot(
        client, auth_headers("user_a"), rec, content_type="audio/webm;codecs=opus"
    )
    assert accepted.status_code == 200, accepted.text
    assert "content_type=audio/webm;codecs=opus" in accepted.json()["url"]


async def test_slot_returns_a_failed_recording_to_pending_upload(
    client, auth_headers, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(state="failed", error="boom")
    )
    await verify_session.commit()
    before = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    seq_before = before.server_seq
    assert (await slot(client, auth_headers("user_a"), rec)).status_code == 200
    await verify_session.refresh(before)
    assert (before.state, before.error) == ("pending_upload", None)
    assert before.server_seq > seq_before


async def test_slot_for_a_failed_recording_stops_counting_its_old_upload(
    client, app, auth_headers, verify_session
) -> None:
    app.state.settings.free_quota_bytes = 1000
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(state="failed", error="boom", playback_bytes=800)
    )
    await verify_session.commit()
    # The new PUT overwrites the failed upload's object, so its 800 bytes must not
    # count alongside the 800 declared for the replacement.
    assert (await slot(client, auth_headers("user_a"), rec, bytes_=800)).status_code == 200
    me = await client.get("/v1/me", headers=auth_headers("user_a"))
    assert me.json()["storage"]["used_bytes"] == 800
    # An abandoned slot leaves the old object in the bucket, so it counts again.
    await verify_session.execute(
        update(UploadSlot)
        .where(UploadSlot.recording_id == rec)
        .values(expires_at=datetime.now(UTC) - timedelta(seconds=1))
    )
    await verify_session.commit()
    me = await client.get("/v1/me", headers=auth_headers("user_a"))
    assert me.json()["storage"]["used_bytes"] == 800
    assert (await slot(client, auth_headers("user_a"), rec, bytes_=900)).status_code == 200
    assert (await slot(client, auth_headers("user_a"), rec, bytes_=1001)).status_code == 413


async def test_slot_conflicts_when_the_recording_is_past_upload(
    client, auth_headers, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(update(Recording).where(Recording.id == rec).values(state="ready"))
    await verify_session.commit()
    assert (await slot(client, auth_headers("user_a"), rec)).status_code == 409


async def test_slot_is_unavailable_without_a_store(client, app, auth_headers) -> None:
    app.state.object_store = None
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    assert (await slot(client, auth_headers("user_a"), rec)).status_code == 503


async def test_a_soft_deleted_recordings_slot_no_longer_counts_toward_quota(
    client, app, auth_headers
) -> None:
    app.state.settings.free_quota_bytes = 1000
    first, second = uid(), uid()
    await push(client, auth_headers("user_a"), recording(first), recording(second))
    assert (await slot(client, auth_headers("user_a"), first, bytes_=1000)).status_code == 200
    await push(client, auth_headers("user_a"), change("recordings", first, T1, op="delete"))
    assert (await slot(client, auth_headers("user_a"), second, bytes_=1000)).status_code == 200


async def test_a_deleted_split_parent_never_holds_storage_past_the_quota(
    client, app, premium_headers, object_store
) -> None:
    """A piece no split will cut must not let a deleted parent keep files outside the quota."""
    app.state.settings.premium_quota_bytes = 1000
    headers = await premium_headers("user_a")
    parent, other, piece = uid(), uid(), uid()
    await push(client, headers, recording(parent), recording(other))
    assert (await slot(client, headers, parent, bytes_=800)).status_code == 200
    object_store.put_bytes(object_store.presigned[-1][1], b"x" * 800, "audio/mp4")
    assert (await uploaded(client, headers, parent)).status_code == 204
    assert (await slot(client, headers, other, bytes_=800)).status_code == 413

    await push(
        client, headers, recording(piece, T1, split_from_id=parent, created_by_split_id=uid())
    )
    await push(client, headers, change("recordings", parent, T1, op="delete"))
    other_slot = await slot(client, headers, other, bytes_=800)
    [revive] = await push(client, headers, recording(parent, T2))

    assert other_slot.status_code == 413 or (revive["status"], revive["reason"]) == (
        "invalid",
        OVER_QUOTA,
    )
    storage = (await client.get("/v1/me", headers=headers)).json()["storage"]
    assert storage["used_bytes"] <= storage["quota_bytes"]


@pytest.mark.parametrize(
    ("kind", "quota", "status"),
    [
        ("recording", 2000, "applied"),
        ("recording", 1000, "invalid"),
        # Its files already count, so the revive adds nothing.
        ("held recording", 1000, "applied"),
        # Its open slot counts once it is live again.
        ("recording with an open slot", 1000, "invalid"),
        ("scan", 1000, "invalid"),
    ],
)
async def test_revive_of_a_deleted_file_must_fit_the_quota(
    client, app, premium_headers, verify_session, kind, quota, status
) -> None:
    app.state.settings.premium_quota_bytes = quota
    headers = await premium_headers("user_a")
    deleted, other, piece, split_id, tune = uid(), uid(), uid(), split_uid(T0), uid()
    await push(client, headers, recording(other))
    await verify_session.execute(
        update(Recording).where(Recording.id == other).values(state="ready", playback_bytes=300)
    )
    if kind == "scan":
        scan = {"tune_id": tune, "position": 0, "width": 10, "height": 10}
        await push(
            client,
            headers,
            change("tunes", tune, T0, title="X"),
            change("scans", deleted, T0, **scan),
        )
        await verify_session.execute(
            update(Scan)
            .where(Scan.id == deleted)
            .values(state="ready", file_key="k", file_bytes=800, deleted_at=datetime.now(UTC))
        )
        revive = change("scans", deleted, T1, **scan)
    elif kind == "recording with an open slot":
        await push(client, headers, recording(deleted))
        assert (await slot(client, headers, deleted, bytes_=800)).status_code == 200
        await verify_session.execute(
            update(Recording).where(Recording.id == deleted).values(deleted_at=datetime.now(UTC))
        )
        revive = recording(deleted, T1)
    else:
        await push(client, headers, recording(deleted))
        if kind == "held recording":
            await push(
                client,
                headers,
                recording(piece, split_from_id=deleted, created_by_split_id=split_id),
            )
        await verify_session.execute(
            update(Recording)
            .where(Recording.id == deleted)
            .values(
                state="ready",
                playback_bytes=800,
                split_id=split_id,
                split_size=2,
                deleted_at=datetime.now(UTC),
            )
        )
        revive = recording(deleted, T1)
    await verify_session.commit()

    [result] = await push(client, headers, revive)
    assert result["status"] == status
    if status == "invalid":
        assert result["reason"] == OVER_QUOTA


async def uploaded(client, headers, rec: str):
    return await client.post(f"/v1/recordings/{rec}/uploaded", headers=headers)


async def test_uploaded_moves_to_uploaded_and_queues_a_job(
    client, auth_headers, object_store, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=3)
    key = object_store.presigned[-1][1]
    object_store.put_bytes(key, b"abc", "audio/mp4")
    before = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    seq_before, updated_before = before.server_seq, before.updated_at
    response = await uploaded(client, auth_headers("user_a"), rec)
    assert response.status_code == 204, response.text
    await verify_session.refresh(before)
    assert before.state == "uploaded"
    assert before.playback_bytes == 3
    assert before.server_seq > seq_before
    assert before.updated_at == updated_before
    assert (
        await verify_session.scalar(select(UploadSlot).where(UploadSlot.recording_id == rec))
        is None
    )
    job = await verify_session.scalar(select(Job).where(Job.recording_id == rec))
    assert job is not None
    assert object_store.get_bytes(upload_key(before.user_id, before.id)) == b"abc"
    assert await object_store.head(key) is None


async def test_a_put_under_a_reissued_slots_old_url_is_never_confirmed(
    client, auth_headers, object_store, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=300)
    old = object_store.presigned[-1][1]
    await slot(client, auth_headers("user_a"), rec, bytes_=3)
    object_store.put_bytes(old, b"x" * 300, "audio/mp4")
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 409
    object_store.put_bytes(object_store.presigned[-1][1], b"abc", "audio/mp4")
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 204
    stored = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    assert stored.playback_bytes == 3
    assert object_store.get_bytes(upload_key(stored.user_id, stored.id)) == b"abc"


async def test_a_put_after_confirmation_never_reaches_the_transcoded_source(
    client, auth_headers, object_store, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=3)
    staged = object_store.presigned[-1][1]
    object_store.put_bytes(staged, b"abc", "audio/mp4")
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 204
    object_store.put_bytes(staged, b"xyz", "audio/mp4")
    stored = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    assert object_store.get_bytes(upload_key(stored.user_id, stored.id)) == b"abc"


async def test_a_slot_signed_for_the_upload_key_keeps_its_file(
    client, auth_headers, object_store, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=3)
    stored = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    key = upload_key(stored.user_id, stored.id)
    await verify_session.execute(
        update(UploadSlot).where(UploadSlot.recording_id == rec).values(object_key=key)
    )
    await verify_session.commit()
    object_store.put_bytes(key, b"abc", "audio/mp4")
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 204
    assert object_store.get_bytes(key) == b"abc"


async def test_confirm_wakes_the_runner(client, auth_headers, object_store, fake_runner) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=3)
    object_store.put_bytes(object_store.presigned[-1][1], b"abc", "audio/mp4")
    assert fake_runner.wakes == 0
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 204
    assert fake_runner.wakes == 1


async def test_uploaded_twice_stays_confirmed_and_queues_one_job(
    client, auth_headers, object_store, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=3)
    object_store.put_bytes(object_store.presigned[-1][1], b"abc", "audio/mp4")
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 204
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 204
    jobs = (await verify_session.scalars(select(Job).where(Job.recording_id == rec))).all()
    assert len(jobs) == 1
    stored = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    assert stored.state == "uploaded"


async def test_uploaded_conflicts_for_a_failed_recording(
    client, auth_headers, object_store, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=3)
    object_store.put_bytes(object_store.presigned[-1][1], b"abc", "audio/mp4")
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(state="failed")
    )
    await verify_session.commit()
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 409


async def test_uploaded_fails_when_nothing_was_put(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=3)
    response = await uploaded(client, auth_headers("user_a"), rec)
    assert response.status_code == 409
    stored = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    assert stored.state == "pending_upload"


async def test_uploaded_deletes_an_object_over_the_declared_size(
    client, auth_headers, object_store
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=100)
    key = object_store.presigned[-1][1]
    object_store.put_bytes(key, b"x" * 200, "audio/mp4")
    response = await uploaded(client, auth_headers("user_a"), rec)
    assert response.status_code == 413
    assert response.json()["type"] == "urn:crosstune:quota-exceeded"
    assert await object_store.head(key) is None


async def test_uploaded_is_404_when_recording_is_tombstoned_while_the_bucket_is_checked(
    client, auth_headers, object_store, verify_session, monkeypatch: pytest.MonkeyPatch
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await slot(client, auth_headers("user_a"), rec, bytes_=100)
    object_store.put_bytes(object_store.presigned[-1][1], b"x" * 100, "audio/mp4")
    head = object_store.head

    async def tombstone_then_head(key: str) -> ObjectInfo | None:
        await verify_session.execute(
            update(Recording).where(Recording.id == rec).values(deleted_at=datetime.now(UTC))
        )
        await verify_session.commit()
        return await head(key)

    monkeypatch.setattr(object_store, "head", tombstone_then_head)
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 404
    stored = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    assert stored.state == "pending_upload"
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec)) is None


async def test_uploaded_deletes_an_object_over_the_file_cap(
    client, app, auth_headers, object_store
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    # Declared well above the object size, under the file cap set below, so only the
    # cap check fires and not the declared-size tolerance check.
    await slot(client, auth_headers("user_a"), rec, bytes_=1000)
    app.state.settings.recording_max_file_bytes = 10
    key = object_store.presigned[-1][1]
    object_store.put_bytes(key, b"x" * 11, "audio/mp4")
    response = await uploaded(client, auth_headers("user_a"), rec)
    assert response.status_code == 413
    assert response.json()["type"] == "urn:crosstune:file-too-large"
    assert await object_store.head(key) is None


async def test_uploaded_needs_an_open_slot(client, auth_headers) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    assert (await uploaded(client, auth_headers("user_a"), rec)).status_code == 409


async def uploaded_with_token(client, rec: str, token: str | None):
    headers = {} if token is None else {"X-Upload-Token": token}
    return await client.post(f"/v1/recordings/{rec}/uploaded-with-token", headers=headers)


async def slot_and_put(client, headers: dict[str, str], object_store, rec: str) -> str:
    """Open a pushed recording's slot, PUT three bytes, and return the slot's token."""
    response = await slot(client, headers, rec, bytes_=3)
    object_store.put_bytes(object_store.presigned[-1][1], b"abc", "audio/mp4")
    return response.json()["confirm_token"]


async def put_with_token(client, auth_headers, object_store, rec: str) -> str:
    """Push a recording, open its slot, PUT three bytes, and return the slot's token."""
    await push(client, auth_headers("user_a"), recording(rec))
    return await slot_and_put(client, auth_headers("user_a"), object_store, rec)


async def test_slot_returns_a_confirm_token(client, auth_headers) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    first = (await slot(client, auth_headers("user_a"), rec)).json()["confirm_token"]
    second = (await slot(client, auth_headers("user_a"), rec)).json()["confirm_token"]
    assert len(first) >= 43
    assert first != second


async def test_uploaded_with_token_confirms_without_sign_in(
    client, auth_headers, object_store, verify_session
) -> None:
    rec = uid()
    token = await put_with_token(client, auth_headers, object_store, rec)
    response = await uploaded_with_token(client, rec, token)
    assert response.status_code == 204, response.text
    stored = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    assert stored.state == "uploaded"
    jobs = (await verify_session.scalars(select(Job).where(Job.recording_id == rec))).all()
    assert len(jobs) == 1
    assert (
        await verify_session.scalar(select(UploadSlot).where(UploadSlot.recording_id == rec))
        is None
    )


@pytest.mark.parametrize(
    "case",
    [
        "wrong token",
        "missing header",
        "token of a replaced slot",
        "expired slot",
        "deleted recording",
        "another user's recording",
        "slot issued without a token",
    ],
)
async def test_uploaded_with_token_refuses_bad_tokens(
    case: str, client, auth_headers, object_store, verify_session
) -> None:
    rec = uid()
    token = await put_with_token(client, auth_headers, object_store, rec)
    target, sent = rec, token
    if case == "wrong token":
        sent = secrets.token_urlsafe(32)
    elif case == "missing header":
        sent = None
    elif case == "token of a replaced slot":
        await slot_and_put(client, auth_headers("user_a"), object_store, rec)
    elif case == "expired slot":
        await verify_session.execute(
            update(UploadSlot)
            .where(UploadSlot.recording_id == rec)
            .values(expires_at=datetime.now(UTC) - timedelta(seconds=1))
        )
        await verify_session.commit()
    elif case == "deleted recording":
        await verify_session.execute(
            update(Recording).where(Recording.id == rec).values(deleted_at=datetime.now(UTC))
        )
        await verify_session.commit()
    elif case == "slot issued without a token":
        await verify_session.execute(
            update(UploadSlot).where(UploadSlot.recording_id == rec).values(confirm_token_hash=None)
        )
        await verify_session.commit()
    else:
        target = uid()
        await push(client, auth_headers("user_b"), recording(target))
        await slot_and_put(client, auth_headers("user_b"), object_store, target)

    unknown = await uploaded_with_token(client, uid(), token)
    response = await uploaded_with_token(client, target, sent)
    assert response.status_code == 404
    assert response.json() == unknown.json()
    for row in (rec, target):
        stored = await verify_session.scalar(select(Recording).where(Recording.id == row))
        assert stored.state == "pending_upload"
    assert (
        await verify_session.scalar(select(Job).where(Job.recording_id.in_((rec, target)))) is None
    )


async def test_uploaded_with_token_twice_is_404_after_the_first_confirm(
    client, auth_headers, object_store, verify_session
) -> None:
    rec = uid()
    token = await put_with_token(client, auth_headers, object_store, rec)
    assert (await uploaded_with_token(client, rec, token)).status_code == 204
    assert (await uploaded_with_token(client, rec, token)).status_code == 404
    jobs = (await verify_session.scalars(select(Job).where(Job.recording_id == rec))).all()
    assert len(jobs) == 1


async def test_uploaded_with_token_is_rate_limited_per_recording(app, client) -> None:
    app.state.upload_token_limiter = RateLimiter(limit=2, window_seconds=60.0)
    rec = uid()
    for _ in range(2):
        assert (await uploaded_with_token(client, rec, "guess")).status_code == 404
    refused = await uploaded_with_token(client, rec, "guess")
    assert refused.status_code == 429
    assert 0 < int(refused.headers["retry-after"]) <= 60
    assert (await uploaded_with_token(client, uid(), "guess")).status_code == 404


async def test_uploaded_with_token_is_404_when_the_slot_is_reissued_while_the_bucket_is_checked(
    client, auth_headers, object_store, verify_session, monkeypatch: pytest.MonkeyPatch
) -> None:
    rec = uid()
    token = await put_with_token(client, auth_headers, object_store, rec)
    head = object_store.head

    async def reissue_then_head(key: str) -> ObjectInfo | None:
        await verify_session.execute(
            update(UploadSlot)
            .where(UploadSlot.recording_id == rec)
            .values(confirm_token_hash=confirm_token_hash(secrets.token_urlsafe(32)))
        )
        await verify_session.commit()
        return await head(key)

    monkeypatch.setattr(object_store, "head", reissue_then_head)
    assert (await uploaded_with_token(client, rec, token)).status_code == 404
    stored = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    assert stored.state == "pending_upload"
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec)) is None


async def test_uploaded_with_token_deletes_an_object_over_the_declared_size(
    client, auth_headers, object_store
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    token = (await slot(client, auth_headers("user_a"), rec, bytes_=100)).json()["confirm_token"]
    key = object_store.presigned[-1][1]
    object_store.put_bytes(key, b"x" * 200, "audio/mp4")
    response = await uploaded_with_token(client, rec, token)
    assert response.status_code == 413
    assert response.json()["type"] == "urn:crosstune:quota-exceeded"
    assert await object_store.head(key) is None


async def test_download_returns_a_presigned_get_for_a_ready_recording(
    client, auth_headers, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    response = await client.get(f"/v1/recordings/{rec}/download", headers=auth_headers("user_a"))
    assert response.status_code == 409
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(
            state="ready",
            playback_key=f"u/{rec}/playback.m4a",
            playback_bytes=1,
            playback_rev="abc12345",
            playback_start_ms=250,
        )
    )
    await verify_session.commit()
    response = await client.get(f"/v1/recordings/{rec}/download", headers=auth_headers("user_a"))
    assert response.status_code == 200
    body = response.json()
    assert body["url"] == f"https://fake.r2/u/{rec}/playback.m4a?get&expires=3600"
    assert body["playback_rev"] == "abc12345"
    assert body["playback_start_ms"] == 250
    other = await client.get(f"/v1/recordings/{rec}/download", headers=auth_headers("user_b"))
    assert other.status_code == 404


async def test_download_conflict_without_a_revision(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(state="ready", playback_key=f"u/{rec}/playback.m4a", playback_bytes=1)
    )
    await verify_session.commit()
    response = await client.get(f"/v1/recordings/{rec}/download", headers=auth_headers("user_a"))
    assert response.status_code == 409


async def peaks(client, headers, rec: str):
    return await client.get(f"/v1/recordings/{rec}/peaks", headers=headers)


async def test_peaks_url(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(peaks_key=f"u/{rec}/peaks.bin", peaks_rev="def67890")
    )
    await verify_session.commit()
    response = await peaks(client, auth_headers("user_a"), rec)
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["url"] == f"https://fake.r2/u/{rec}/peaks.bin?get&expires=3600"
    assert body["peaks_rev"] == "def67890"


async def test_peaks_conflict_without_peaks(client, auth_headers) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    response = await peaks(client, auth_headers("user_a"), rec)
    assert response.status_code == 409


async def test_peaks_conflict_without_a_revision(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(peaks_key=f"u/{rec}/peaks.bin")
    )
    await verify_session.commit()
    response = await peaks(client, auth_headers("user_a"), rec)
    assert response.status_code == 409


async def test_peaks_other_user_not_found(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(peaks_key=f"u/{rec}/peaks.bin")
    )
    await verify_session.commit()
    response = await peaks(client, auth_headers("user_b"), rec)
    assert response.status_code == 404


async def test_retry_requeues_a_failed_recording(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    assert (
        await client.post(f"/v1/recordings/{rec}/retry", headers=auth_headers("user_a"))
    ).status_code == 409
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(state="failed", error="boom")
    )
    await verify_session.commit()
    before = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    seq_before, updated_before = before.server_seq, before.updated_at
    response = await client.post(f"/v1/recordings/{rec}/retry", headers=auth_headers("user_a"))
    assert response.status_code == 204
    await verify_session.refresh(before)
    assert (before.state, before.error) == ("uploaded", None)
    assert before.server_seq > seq_before
    assert before.updated_at == updated_before
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec)) is not None


async def test_retry_refuses_past_the_account_s_limit_and_counts_only_queued_work(
    app, client, auth_headers, verify_session
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    url = f"/v1/recordings/{rec}/retry"

    async def fail_it() -> None:
        await verify_session.execute(
            update(Recording).where(Recording.id == rec).values(state="failed", error="boom")
        )
        await verify_session.commit()

    limit = app.state.settings.recording_retries_per_minute
    for _ in range(limit):
        await fail_it()
        assert (await client.post(url, headers=auth_headers("user_a"))).status_code == 204
        # A repeat after a lost response changes nothing, so it spends nothing.
        assert (await client.post(url, headers=auth_headers("user_a"))).status_code == 204
    await fail_it()
    refused = await client.post(url, headers=auth_headers("user_a"))
    assert refused.status_code == 429
    assert 0 < int(refused.headers["retry-after"]) <= 60


@pytest.mark.parametrize(
    ("parent_is", "status", "state", "parent_jobs"),
    [
        pytest.param("open", 204, "processing", ["split"], id="open-split"),
        pytest.param("completed", 409, "failed", [], id="completed-split"),
        pytest.param("deleted", 409, "failed", [], id="deleted-parent"),
    ],
)
async def test_retry_of_a_failed_piece_sends_it_back_to_its_split(
    client, premium_headers, verify_session, parent_is, status, state, parent_jobs
) -> None:
    parent, piece, split = uid(), uid(), split_uid(T0)
    headers = await premium_headers("user_a")
    # An imported parent, so its piece would otherwise read as an import that never arrived.
    imported = {"source": "import", "origin": "slippery_hill", "origin_url": TUNE_PAGE}
    await push(client, headers, recording(parent, **imported))
    await push(
        client,
        headers,
        recording(piece, T1, split_from_id=parent, created_by_split_id=split, **imported),
    )
    await verify_session.execute(delete(Job))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == parent)
        .values(
            state="ready",
            split_id=split,
            split_size=2,
            split_completed_id=split if parent_is == "completed" else None,
            deleted_at=datetime.now(UTC) if parent_is == "deleted" else None,
        )
    )
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == piece)
        .values(state="failed", error="Storage quota exceeded")
    )
    await verify_session.commit()

    response = await client.post(f"/v1/recordings/{piece}/retry", headers=headers)
    assert response.status_code == status, response.text
    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(piece))
    assert stored.state == state
    jobs = await verify_session.scalars(select(Job))
    assert [(str(job.recording_id), job.kind) for job in jobs] == [
        (parent, kind) for kind in parent_jobs
    ]


TUNE_PAGE = "https://www.slippery-hill.com/content/bear-creek-sally-goodin"


async def _failed_import(client, auth_headers, verify_session, page: str = TUNE_PAGE) -> Recording:
    rec = uid()
    await push(
        client,
        auth_headers("user_a"),
        recording(
            rec,
            source="import",
            origin="slippery_hill",
            origin_url=page,
        ),
    )
    await verify_session.execute(delete(Job).where(Job.recording_id == rec))
    await verify_session.execute(
        update(Recording)
        .where(Recording.id == rec)
        .values(state="failed", error="Couldn't reach Slippery-Hill")
    )
    await verify_session.commit()
    return await verify_session.scalar(select(Recording).where(Recording.id == rec))


async def test_retry_reimports_a_failed_import_with_no_file(
    client, auth_headers, verify_session, fake_runner
) -> None:
    stored = await _failed_import(client, auth_headers, verify_session)
    seq_before, wakes_before = stored.server_seq, fake_runner.wakes
    response = await client.post(
        f"/v1/recordings/{stored.id}/retry", headers=auth_headers("user_a")
    )
    assert response.status_code == 204
    await verify_session.refresh(stored)
    assert (stored.state, stored.error) == ("processing", None)
    assert stored.server_seq > seq_before
    jobs = (await verify_session.scalars(select(Job).where(Job.recording_id == stored.id))).all()
    assert [job.kind for job in jobs] == ["import"]
    assert fake_runner.wakes == wakes_before + 1


async def test_retry_of_an_import_for_an_account_with_no_room_is_refused(
    app, client, auth_headers, verify_session, fake_runner
) -> None:
    stored = await _failed_import(client, auth_headers, verify_session)
    app.state.settings = app.state.settings.model_copy(update={"free_quota_bytes": 0})
    seq_before, wakes_before = stored.server_seq, fake_runner.wakes
    response = await client.post(
        f"/v1/recordings/{stored.id}/retry", headers=auth_headers("user_a")
    )
    assert response.status_code == 413, response.text
    assert response.json()["type"] == "urn:crosstune:quota-exceeded"
    await verify_session.refresh(stored)
    assert stored.state == "failed"
    assert stored.server_seq == seq_before
    assert await verify_session.scalar(select(Job).where(Job.recording_id == stored.id)) is None
    assert fake_runner.wakes == wakes_before


async def test_retry_fails_an_import_from_another_host(
    client, auth_headers, verify_session
) -> None:
    stored = await _failed_import(client, auth_headers, verify_session, "https://example.com/x")
    response = await client.post(
        f"/v1/recordings/{stored.id}/retry", headers=auth_headers("user_a")
    )
    assert response.status_code == 204
    await verify_session.refresh(stored)
    assert (stored.state, stored.error) == ("failed", "Can't import from this address.")
    assert await verify_session.scalar(select(Job).where(Job.recording_id == stored.id)) is None


async def test_retry_twice_leaves_a_refused_import_untouched(
    client, auth_headers, verify_session
) -> None:
    stored = await _failed_import(client, auth_headers, verify_session, "https://example.com/x")
    url = f"/v1/recordings/{stored.id}/retry"
    assert (await client.post(url, headers=auth_headers("user_a"))).status_code == 204
    await verify_session.refresh(stored)
    seq_after_first = stored.server_seq
    assert (await client.post(url, headers=auth_headers("user_a"))).status_code == 204
    await verify_session.refresh(stored)
    assert (stored.state, stored.error) == ("failed", "Can't import from this address.")
    assert stored.server_seq == seq_after_first
    assert await verify_session.scalar(select(Job).where(Job.recording_id == stored.id)) is None


async def test_retry_reimports_a_failed_import_with_a_stray_object(
    client, auth_headers, verify_session, object_store, fake_runner
) -> None:
    """An object the import never committed was never checked against the quota."""
    stored = await _failed_import(client, auth_headers, verify_session)
    object_store.put_bytes(upload_key(stored.user_id, stored.id), b"mp3", "audio/mpeg")
    response = await client.post(
        f"/v1/recordings/{stored.id}/retry", headers=auth_headers("user_a")
    )
    assert response.status_code == 204
    await verify_session.refresh(stored)
    assert (stored.state, stored.error) == ("processing", None)
    jobs = (await verify_session.scalars(select(Job).where(Job.recording_id == stored.id))).all()
    assert [job.kind for job in jobs] == ["import"]


async def test_retry_retranscodes_a_failed_import_with_its_file(
    client, auth_headers, verify_session, object_store
) -> None:
    stored = await _failed_import(client, auth_headers, verify_session)
    object_store.put_bytes(upload_key(stored.user_id, stored.id), b"mp3", "audio/mpeg")
    await verify_session.execute(
        update(Recording).where(Recording.id == stored.id).values(playback_bytes=3)
    )
    await verify_session.commit()
    response = await client.post(
        f"/v1/recordings/{stored.id}/retry", headers=auth_headers("user_a")
    )
    assert response.status_code == 204
    await verify_session.refresh(stored)
    assert (stored.state, stored.error) == ("uploaded", None)
    jobs = (await verify_session.scalars(select(Job).where(Job.recording_id == stored.id))).all()
    assert [job.kind for job in jobs] == ["transcode"]


async def test_retry_twice_answers_204_and_queues_one_job(
    client, auth_headers, verify_session
) -> None:
    """A client that replays a retry after a gateway error must not see a conflict."""
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(state="failed", error="boom")
    )
    await verify_session.commit()
    url = f"/v1/recordings/{rec}/retry"
    assert (await client.post(url, headers=auth_headers("user_a"))).status_code == 204
    stored = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    seq_after_first = stored.server_seq
    assert (await client.post(url, headers=auth_headers("user_a"))).status_code == 204
    await verify_session.refresh(stored)
    assert stored.server_seq == seq_after_first
    jobs = (await verify_session.scalars(select(Job).where(Job.recording_id == rec))).all()
    assert len(jobs) == 1


async def test_retry_of_a_ready_recording_answers_204(client, auth_headers, verify_session) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(update(Recording).where(Recording.id == rec).values(state="ready"))
    await verify_session.commit()
    response = await client.post(f"/v1/recordings/{rec}/retry", headers=auth_headers("user_a"))
    assert response.status_code == 204
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec)) is None


async def test_retry_of_a_pending_upload_is_a_conflict(client, auth_headers) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    response = await client.post(f"/v1/recordings/{rec}/retry", headers=auth_headers("user_a"))
    assert response.status_code == 409


async def test_retry_wakes_the_runner(client, auth_headers, verify_session, fake_runner) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(state="failed", error="boom")
    )
    await verify_session.commit()
    response = await client.post(f"/v1/recordings/{rec}/retry", headers=auth_headers("user_a"))
    assert response.status_code == 204
    assert fake_runner.wakes == 1


async def test_retry_is_unavailable_without_a_store(
    client, app, auth_headers, verify_session
) -> None:
    app.state.object_store = None
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(state="failed", error="boom")
    )
    await verify_session.commit()
    response = await client.post(f"/v1/recordings/{rec}/retry", headers=auth_headers("user_a"))
    assert response.status_code == 503
    row = await verify_session.scalar(select(Recording).where(Recording.id == rec))
    assert row.state == "failed"
    assert await verify_session.scalar(select(Job).where(Job.recording_id == rec)) is None


async def test_uploaded_for_other_user_makes_no_r2_call(
    client, auth_headers, object_store, monkeypatch
) -> None:
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    head_calls: list[str] = []

    async def spy_head(key: str) -> ObjectInfo | None:
        head_calls.append(key)
        return await object_store.head(key)

    monkeypatch.setattr(object_store, "head", spy_head)
    response = await uploaded(client, auth_headers("user_b"), rec)
    assert response.status_code == 404
    assert len(head_calls) == 0


async def test_me_reports_storage(client, app, auth_headers, verify_session) -> None:
    app.state.settings.free_quota_bytes = 5000
    rec = uid()
    await push(client, auth_headers("user_a"), recording(rec))
    await verify_session.execute(
        update(Recording).where(Recording.id == rec).values(state="ready", playback_bytes=1200)
    )
    await verify_session.commit()
    body = (await client.get("/v1/me", headers=auth_headers("user_a"))).json()
    assert body["storage"] == {
        "used_bytes": 1200,
        "quota_bytes": 5000,
        "max_file_bytes": 50_000_000,
        "split_parent_max_file_bytes": 1_800_000_000,
    }
