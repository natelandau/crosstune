"""Push semantics: last-write-wins, isolation of invalid changes, ownership, cascade."""

from __future__ import annotations

import uuid
from datetime import datetime, timedelta
from typing import TYPE_CHECKING

import pytest
from sqlalchemy import Integer, event, func, literal, select, text

from crosstune.db.base import utc_now
from crosstune.models import (
    ListItem,
    PlayEvent,
    PracticeSession,
    Recording,
    RecordingLink,
    RecordingLoop,
    Tune,
    UserTune,
)
from crosstune.schemas.common import MAX_CASCADED_ROWS, Change
from crosstune.sync.push import CLIENT_CLOCK_TOLERANCE, _write
from crosstune.sync.rules import settings_id
from tests.helpers import T0, T1, T2, USER_A_SETTINGS, change, pull, push, recording, uid

if TYPE_CHECKING:
    from sqlalchemy.ext.asyncio import AsyncSession

pytestmark = pytest.mark.anyio


async def test_batch_creates_tune_user_tune_and_link(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    tune_id, us_id, link_id = uid(), uid(), uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, T0, title="Angeline the Baker", key="D"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known"),
        change(
            "recording_links",
            link_id,
            T0,
            tune_id=tune_id,
            url="https://example.com/x",
            provider="other",
            title="x",
        ),
    )
    assert [r["status"] for r in results] == ["applied", "applied", "applied"]
    tune = await verify_session.get(Tune, uuid.UUID(tune_id))
    assert tune is not None
    assert tune.title == "Angeline the Baker"
    assert tune.server_seq >= 1
    assert results[0]["row"]["server_seq"] == tune.server_seq


async def test_owner_comes_from_token_not_body(client, auth_headers) -> None:
    claimed = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", uid(), T0, title="Sally Ann", owner_user_id=claimed),
    )
    assert results[0]["status"] == "applied"
    assert results[0]["row"]["owner_user_id"] not in {None, claimed}


async def test_older_write_is_stale_and_returns_current_row(client, auth_headers) -> None:
    tune_id = uid()
    await push(client, auth_headers("user_a"), change("tunes", tune_id, T1, title="Newer"))
    results = await push(
        client, auth_headers("user_a"), change("tunes", tune_id, T0, title="Older")
    )
    assert results[0]["status"] == "stale"
    assert results[0]["row"]["title"] == "Newer"


async def test_newer_write_is_applied(client, auth_headers, verify_session: AsyncSession) -> None:
    tune_id = uid()
    await push(client, auth_headers("user_a"), change("tunes", tune_id, T0, title="First"))
    results = await push(
        client, auth_headers("user_a"), change("tunes", tune_id, T1, title="Second")
    )
    assert results[0]["status"] == "applied"
    tune = await verify_session.get(Tune, uuid.UUID(tune_id))
    assert tune.title == "Second"


@pytest.mark.parametrize(("op", "deleted"), [("upsert", False), ("delete", True)])
async def test_a_write_stamped_past_the_tolerance_is_stored_at_the_ceiling(
    client, auth_headers, verify_session: AsyncSession, *, op: str, deleted: bool
) -> None:
    tune_id = uid()
    await push(client, auth_headers("user_a"), change("tunes", tune_id, T0, title="First"))
    before = utc_now()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, before + timedelta(days=365), op, title="Ahead"),
    )
    after = utc_now()
    assert results[0]["status"] == "applied"
    tune = await verify_session.get(Tune, uuid.UUID(tune_id))
    assert before + CLIENT_CLOCK_TOLERANCE <= tune.updated_at <= after + CLIENT_CLOCK_TOLERANCE
    assert datetime.fromisoformat(results[0]["row"]["updated_at"]) == tune.updated_at
    assert tune.deleted_at == (tune.updated_at if deleted else None)


async def test_a_correct_clock_beats_a_write_from_a_fast_clock(client, auth_headers) -> None:
    tune_id = uid()
    fast_clock = utc_now() + timedelta(days=365)
    await push(client, auth_headers("user_a"), change("tunes", tune_id, fast_clock, title="Ahead"))
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, utc_now() + CLIENT_CLOCK_TOLERANCE, title="Correct clock"),
    )
    assert results[0]["status"] == "applied"
    assert results[0]["row"]["title"] == "Correct clock"


async def test_a_timestamp_without_a_zone_is_judged_as_utc(client, auth_headers) -> None:
    body = change("tunes", uid(), utc_now() + timedelta(days=365), title="No zone")
    body["updated_at"] = body["updated_at"].removesuffix("+00:00")
    results = await push(client, auth_headers("user_a"), body)
    after = utc_now()
    assert results[0]["status"] == "applied"
    stored = datetime.fromisoformat(results[0]["row"]["updated_at"])
    assert stored <= after + CLIENT_CLOCK_TOLERANCE


async def test_replay_is_a_no_op(client, auth_headers, verify_session: AsyncSession) -> None:
    tune_id = uid()
    c = change("tunes", tune_id, T0, title="Once")
    await push(client, auth_headers("user_a"), c)
    seq_before = (await verify_session.get(Tune, uuid.UUID(tune_id))).server_seq
    results = await push(client, auth_headers("user_a"), c)
    assert results[0]["status"] == "applied"
    verify_session.expire_all()
    seq_after = (await verify_session.get(Tune, uuid.UUID(tune_id))).server_seq
    assert seq_after == seq_before


async def test_invalid_change_does_not_reject_the_batch(client, auth_headers) -> None:
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", uid(), T0, title="Good"),
        change("tunes", uid(), T0, title="Bad", modes=["lydian"]),
        change("tunes", uid(), T0, title="Also good"),
    )
    assert [r["status"] for r in results] == ["applied", "invalid", "applied"]
    assert "modes" in results[1]["reason"]


@pytest.mark.parametrize(("field", "value"), [("feel", "Jig"), ("mode", "dorian")])
async def test_a_push_carrying_a_retired_tune_field_is_invalid(
    client, auth_headers, field: str, value: str
) -> None:
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", uid(), T0, title="Swallowtail", **{field: value}),
    )
    assert results[0]["status"] == "invalid"
    assert field in results[0]["reason"]


async def test_a_tune_pushed_without_modes_stores_an_empty_list(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    tune_id = uid()
    results = await push(
        client, auth_headers("user_a"), change("tunes", tune_id, T0, title="Sally Ann")
    )
    assert results[0]["row"]["modes"] == []
    stored = await verify_session.get(Tune, uuid.UUID(tune_id))
    assert stored is not None
    assert stored.modes == []


async def test_link_with_a_non_web_scheme_is_invalid(client, auth_headers) -> None:
    tune_id = uid()
    link = {"tune_id": tune_id, "provider": "other", "title": "x"}
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, T0, title="Soldier's Joy"),
        change("recording_links", uid(), T0, url="javascript:alert(1)", **link),
        change("recording_links", uid(), T0, url="example.com/x", **link),
    )
    assert [r["status"] for r in results] == ["applied", "invalid", "applied"]
    assert "url" in results[1]["reason"]


async def test_cannot_reference_another_users_tune(client, auth_headers) -> None:
    tune_id = uid()
    await push(client, auth_headers("user_a"), change("tunes", tune_id, T0, title="Mine"))
    results = await push(
        client,
        auth_headers("user_b"),
        change("user_tunes", uid(), T0, tune_id=tune_id, status="known"),
    )
    assert results[0]["status"] == "invalid"


@pytest.mark.parametrize(
    ("model", "mine", "stolen", "column"),
    [
        (
            Tune,
            lambda id_, at: change("tunes", id_, at, title="Mine"),
            lambda id_, at: change("tunes", id_, at, title="Stolen"),
            "title",
        ),
        (
            Recording,
            lambda id_, at: recording(id_, at, trim_start_ms=0),
            lambda id_, at: recording(id_, at, trim_start_ms=500, split_id=uid(), split_size=2),
            "trim_start_ms",
        ),
    ],
    ids=["tune", "recording"],
)
async def test_cannot_overwrite_another_users_row_by_id(
    client, auth_headers, verify_session: AsyncSession, model, mine, stolen, column
) -> None:
    row_id = uid()
    await push(client, auth_headers("user_a"), mine(row_id, T0))
    stored = await verify_session.get(model, uuid.UUID(row_id))
    before = (getattr(stored, column), stored.updated_at, stored.server_seq)
    results = await push(client, auth_headers("user_b"), stolen(row_id, T2))
    assert results[0]["status"] == "invalid"
    assert results[0]["reason"] == "id is not yours"
    assert results[0]["row"] is None
    verify_session.expire_all()
    stored = await verify_session.get(model, uuid.UUID(row_id))
    assert (getattr(stored, column), stored.updated_at, stored.server_seq) == before


async def test_cannot_overwrite_another_users_list_item_by_id(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    tune_a, us_a, list_a, item_id = uid(), uid(), uid(), uid()
    await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_a, T0, title="A's tune"),
        change("user_tunes", us_a, T0, tune_id=tune_a, status="known"),
        change("lists", list_a, T0, name="A's list"),
        change("list_items", item_id, T0, list_id=list_a, user_tune_id=us_a),
    )
    stored = await verify_session.get(ListItem, uuid.UUID(item_id))
    before = (stored.updated_at, stored.server_seq)

    tune_b, us_b, list_b = uid(), uid(), uid()
    await push(
        client,
        auth_headers("user_b"),
        change("tunes", tune_b, T0, title="B's tune"),
        change("user_tunes", us_b, T0, tune_id=tune_b, status="known"),
        change("lists", list_b, T0, name="B's list"),
    )
    results = await push(
        client,
        auth_headers("user_b"),
        change("list_items", item_id, T2, list_id=list_b, user_tune_id=us_b),
    )
    assert results[0]["status"] == "invalid"
    assert results[0]["row"] is None
    verify_session.expire_all()
    item = await verify_session.get(ListItem, uuid.UUID(item_id))
    assert item.list_id == uuid.UUID(list_a)
    assert (item.updated_at, item.server_seq) == before


async def test_duplicate_user_tune_is_invalid(client, auth_headers) -> None:
    tune_id = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, T0, title="Dup"),
        change("user_tunes", uid(), T0, tune_id=tune_id, status="known"),
        change("user_tunes", uid(), T0, tune_id=tune_id, status="learning"),
    )
    assert [r["status"] for r in results] == ["applied", "applied", "invalid"]


async def test_delete_tune_cascades_soft_delete(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    tune_id, us_id, link_id, list_id, item_id = uid(), uid(), uid(), uid(), uid()
    await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, T0, title="Gone"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known"),
        change(
            "recording_links",
            link_id,
            T0,
            tune_id=tune_id,
            url="https://example.com",
            provider="other",
            title="x",
        ),
        change("lists", list_id, T0, name="Set"),
        change("list_items", item_id, T0, list_id=list_id, user_tune_id=us_id),
    )
    dependents = (
        (Tune, tune_id),
        (UserTune, us_id),
        (RecordingLink, link_id),
        (ListItem, item_id),
    )
    seq_before = {
        id_: (await verify_session.get(model, uuid.UUID(id_))).server_seq
        for model, id_ in dependents
    }

    results = await push(client, auth_headers("user_a"), change("tunes", tune_id, T1, op="delete"))
    assert results[0]["status"] == "applied"
    verify_session.expire_all()
    for model, id_ in dependents:
        row = await verify_session.get(model, uuid.UUID(id_))
        assert row.deleted_at == T1, model.__name__
        # Only the deleted row takes the delete's time; each dependent keeps its own.
        assert row.updated_at == (T1 if model is Tune else T0), model.__name__
        assert row.server_seq > seq_before[id_], model.__name__


async def test_delete_list_cascades_to_items(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    tune1, tune2, us1, us2, list_id, item1, item2 = uid(), uid(), uid(), uid(), uid(), uid(), uid()
    await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune1, T0, title="One"),
        change("tunes", tune2, T0, title="Two"),
        change("user_tunes", us1, T0, tune_id=tune1, status="known"),
        change("user_tunes", us2, T0, tune_id=tune2, status="known"),
        change("lists", list_id, T0, name="Set"),
        change("list_items", item1, T0, list_id=list_id, user_tune_id=us1),
        change("list_items", item2, T0, list_id=list_id, user_tune_id=us2),
    )
    seq_before = {
        id_: (await verify_session.get(ListItem, uuid.UUID(id_))).server_seq
        for id_ in (item1, item2)
    }

    results = await push(client, auth_headers("user_a"), change("lists", list_id, T1, op="delete"))
    assert results[0]["status"] == "applied"
    verify_session.expire_all()
    for id_ in (item1, item2):
        item = await verify_session.get(ListItem, uuid.UUID(id_))
        assert item.deleted_at == T1
        assert item.updated_at == T0
        assert item.server_seq > seq_before[id_]


async def test_delete_user_tune_cascades_to_items(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    tune_id, us_id, list1, list2, item1, item2 = uid(), uid(), uid(), uid(), uid(), uid()
    await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, T0, title="Tune"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known"),
        change("lists", list1, T0, name="List 1"),
        change("lists", list2, T0, name="List 2"),
        change("list_items", item1, T0, list_id=list1, user_tune_id=us_id),
        change("list_items", item2, T0, list_id=list2, user_tune_id=us_id),
    )
    seq_before = {
        id_: (await verify_session.get(ListItem, uuid.UUID(id_))).server_seq
        for id_ in (item1, item2)
    }

    results = await push(
        client, auth_headers("user_a"), change("user_tunes", us_id, T1, op="delete")
    )
    assert results[0]["status"] == "applied"
    verify_session.expire_all()
    for id_ in (item1, item2):
        item = await verify_session.get(ListItem, uuid.UUID(id_))
        assert item.deleted_at == T1
        assert item.updated_at == T0
        assert item.server_seq > seq_before[id_]


@pytest.mark.parametrize(
    ("names_cascaded", "resent"),
    [
        # A client that names no cascaded rows dropped every descendant, so all come back.
        pytest.param(False, {"user_tune", "link"}, id="client-names-none"),
        # A client that names them gets back exactly those.
        pytest.param(True, {"user_tune"}, id="client-names-rows"),
    ],
)
async def test_stale_delete_resends_live_children(
    client, auth_headers, names_cascaded, resent: set[str]
) -> None:
    headers = auth_headers("user_a")
    tune_id, us_id, link_id = uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Kept"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known"),
        change(
            "recording_links",
            link_id,
            T0,
            tune_id=tune_id,
            url="https://example.com",
            provider="other",
            title="x",
        ),
    )
    await push(client, headers, change("tunes", tune_id, T2, title="Edited"))
    cursor = (await pull(client, headers))["next_since"]

    delete = change("tunes", tune_id, T1, op="delete")
    if names_cascaded:
        delete["cascaded"] = [{"table": "user_tunes", "id": us_id}]
    [result] = await push(client, headers, delete)
    assert result["status"] == "stale"
    assert result["row"]["title"] == "Edited"
    assert result["row"]["deleted_at"] is None
    assert datetime.fromisoformat(result["row"]["updated_at"]) == T2

    names = {us_id: "user_tune", link_id: "link"}
    rows = {r["row"]["id"]: r["row"] for r in (await pull(client, headers, since=cursor))["rows"]}
    assert {names[row_id] for row_id in rows.keys() & names.keys()} == resent
    for row_id in rows.keys() & names.keys():
        assert rows[row_id]["deleted_at"] is None, row_id
        assert datetime.fromisoformat(rows[row_id]["updated_at"]) == T0, row_id


async def test_a_change_resends_the_live_rows_it_names_as_cascaded(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    headers = auth_headers("user_a")
    kept_tune, root_tune, live_id, deleted_id, refused_ref_id = uid(), uid(), uid(), uid(), uid()
    play_id = uid()
    link_fields = {"tune_id": kept_tune, "url": "https://example.com", "provider": "other"}
    await push(
        client,
        headers,
        change("tunes", kept_tune, T0, title="Kept"),
        change("tunes", root_tune, T0, title="Root"),
        change("user_tunes", live_id, T0, tune_id=kept_tune, status="known"),
        change("recording_links", deleted_id, T0, title="Deleted", **link_fields),
        change("recording_links", refused_ref_id, T0, title="Refused", **link_fields),
        change(
            "play_events",
            play_id,
            T0,
            link_id=refused_ref_id,
            context="row",
            started_at=T0.isoformat(),
            listened_ms=30_000,
        ),
    )
    await push(client, headers, change("recording_links", deleted_id, T1, op="delete"))
    other_tune = uid()
    await push(client, auth_headers("user_b"), change("tunes", other_tune, T0, title="B's"))
    other_seq = (await verify_session.get(Tune, uuid.UUID(other_tune))).server_seq
    play_seq = (await verify_session.get(PlayEvent, uuid.UUID(play_id))).server_seq
    cursor = (await pull(client, headers))["next_since"]

    root = change("tunes", root_tune, T2, op="delete")
    root["cascaded"] = [
        {"table": "user_tunes", "id": live_id},
        {"table": "recording_links", "id": deleted_id},
        {"table": "tunes", "id": other_tune},
        {"table": "play_events", "id": play_id},
    ]
    refused = change("user_tunes", uid(), T2, tune_id=uid(), status="known")
    refused["cascaded"] = [{"table": "recording_links", "id": refused_ref_id}]
    results = await push(client, headers, root, refused)
    assert [r["status"] for r in results] == ["applied", "invalid"]

    rows = {r["row"]["id"]: r["row"] for r in (await pull(client, headers, since=cursor))["rows"]}
    assert rows.keys() == {root_tune, live_id}
    assert rows[live_id]["deleted_at"] is None
    assert datetime.fromisoformat(rows[live_id]["updated_at"]) == T0
    verify_session.expire_all()
    assert (await verify_session.get(Tune, uuid.UUID(other_tune))).server_seq == other_seq
    assert (await verify_session.get(PlayEvent, uuid.UUID(play_id))).server_seq == play_seq


async def test_a_replay_never_revives_a_cascaded_child(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    headers = auth_headers("user_a")
    tune_id, us_id = uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Gone"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known"),
    )
    await push(client, headers, change("tunes", tune_id, T1, op="delete"))

    [revived, replayed] = await push(
        client,
        headers,
        change("tunes", tune_id, T2, title="Back"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known"),
    )
    assert revived["status"] == "applied"
    assert replayed["status"] == "applied"
    verify_session.expire_all()
    user_tune = await verify_session.get(UserTune, uuid.UUID(us_id))
    assert user_tune.deleted_at == T1


async def test_a_move_beats_the_delete_of_the_parent_it_left(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    old_tune, new_tune, rec_id = uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", old_tune, T0, title="Old"),
        change("tunes", new_tune, T0, title="New"),
        recording(rec_id, tune_id=old_tune),
    )
    await push(client, headers, change("tunes", old_tune, T2, op="delete"))

    [kept] = await push(client, headers, recording(rec_id, T1, tune_id=old_tune, label="Kept"))
    assert kept["status"] == "stale"
    assert kept["row"]["deleted_at"] is not None

    # Newer than the refused edit, whose time the stored row now carries.
    moved_at = T1 + timedelta(seconds=5)
    [moved] = await push(
        client, headers, recording(rec_id, moved_at, tune_id=new_tune, label="Moved")
    )
    assert moved["status"] == "applied"
    assert moved["row"]["deleted_at"] is None
    assert moved["row"]["tune_id"] == new_tune
    assert moved["row"]["label"] == "Moved"


@pytest.mark.parametrize("deletes_first", [True, False], ids=["deletes first", "move first"])
async def test_a_move_newer_than_a_tune_delete_that_named_the_recording_keeps_it_unfiled(
    client, auth_headers, verify_session: AsyncSession, *, deletes_first: bool
) -> None:
    headers = auth_headers("user_a")
    old_tune, new_tune, rec_id = uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", old_tune, T0, title="Old"),
        change("tunes", new_tune, T0, title="New"),
        recording(rec_id, tune_id=old_tune),
    )
    # One device moved the recording into the tune, then deleted the tune with it.
    tune_delete = change("tunes", new_tune, T1, op="delete")
    tune_delete["cascaded"] = [{"table": "recordings", "id": rec_id}]
    deletes = [tune_delete, change("recordings", rec_id, T1, op="delete")]
    # Another device moved it into the same tune later.
    move = [recording(rec_id, T2, tune_id=new_tune, label="Moved later")]

    for pushed in [deletes, move] if deletes_first else [move, deletes]:
        await push(client, headers, *pushed)

    verify_session.expire_all()
    kept = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (kept.deleted_at, kept.tune_id, kept.label, kept.updated_at) == (
        None,
        None,
        "Moved later",
        T2,
    )


@pytest.mark.parametrize("delete_first", [True, False], ids=["delete first", "edit first"])
async def test_an_edit_newer_than_a_tune_delete_that_named_the_recording_keeps_it_unfiled(
    client, auth_headers, verify_session: AsyncSession, *, delete_first: bool
) -> None:
    headers = auth_headers("user_a")
    tune_id, rec_id = uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Gone"),
        recording(rec_id, tune_id=tune_id),
    )
    tune_delete = change("tunes", tune_id, T1, op="delete")
    tune_delete["cascaded"] = [{"table": "recordings", "id": rec_id}]
    # Another device, offline, edited the recording in place after the delete's time.
    edit = recording(rec_id, T2, tune_id=tune_id, label="Edited later")

    for pushed in [tune_delete, edit] if delete_first else [edit, tune_delete]:
        await push(client, headers, pushed)

    verify_session.expire_all()
    kept = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (kept.deleted_at, kept.tune_id, kept.label, kept.updated_at) == (
        None,
        None,
        "Edited later",
        T2,
    )


@pytest.mark.parametrize("move_first", [True, False], ids=["move first", "delete first"])
async def test_a_move_into_a_tune_another_device_deletes_keeps_the_recording(
    client, auth_headers, verify_session: AsyncSession, *, move_first: bool
) -> None:
    headers = auth_headers("user_a")
    old_tune, new_tune, rec_id, loop_id = uid(), uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", old_tune, T0, title="Old"),
        change("tunes", new_tune, T0, title="New"),
        recording(rec_id, tune_id=old_tune),
        change(
            "recording_loops", loop_id, T0, recording_id=rec_id, start_ms=0, end_ms=5000, color=2
        ),
    )
    move = recording(rec_id, T1, tune_id=new_tune, label="Moved")
    tune_delete = change("tunes", new_tune, T2, op="delete")
    tune_delete["cascaded"] = []

    for pushed in (move, tune_delete) if move_first else (tune_delete, move):
        [result] = await push(client, headers, pushed)
        assert result["status"] == "applied"

    verify_session.expire_all()
    kept = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (kept.deleted_at, kept.tune_id, kept.label, kept.updated_at) == (None, None, "Moved", T1)
    assert (await verify_session.get(RecordingLoop, uuid.UUID(loop_id))).deleted_at is None
    assert (await verify_session.get(Tune, uuid.UUID(new_tune))).deleted_at == T2


@pytest.mark.parametrize("deletes_first", [True, False], ids=["deletes first", "edit first"])
async def test_an_edit_of_a_recording_deleted_before_its_tune_keeps_it_unfiled(
    client, auth_headers, verify_session: AsyncSession, *, deletes_first: bool
) -> None:
    headers = auth_headers("user_a")
    tune_id, rec_id = uid(), uid()
    tune_deleted_at = T2 + timedelta(seconds=10)
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Gone"),
        recording(rec_id, tune_id=tune_id),
    )
    # One device deletes the recording alone, then its tune, so the tune's list leaves it out.
    recording_delete = change("recordings", rec_id, T1, op="delete")
    tune_delete = change("tunes", tune_id, tune_deleted_at, op="delete")
    tune_delete["cascaded"] = []
    # Another device, offline, edited the recording between the two deletes.
    edit = recording(rec_id, T2, tune_id=tune_id, label="Edited")
    deletes = [recording_delete, tune_delete]

    for pushed in [*deletes, edit] if deletes_first else [edit, *deletes]:
        await push(client, headers, pushed)

    verify_session.expire_all()
    kept = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (kept.deleted_at, kept.tune_id, kept.label, kept.updated_at) == (
        None,
        None,
        "Edited",
        T2,
    )


@pytest.mark.parametrize(
    ("names_recordings", "fills_cap", "deleted"),
    [
        (None, False, {"named", "unnamed"}),
        (["named"], False, {"named"}),
        # A client cuts a longer list to the cap, so a full list may have lost its recordings.
        (["named"], True, {"named", "unnamed"}),
    ],
    ids=["no list", "list names one", "list at the cap"],
)
async def test_a_tune_delete_unfiles_each_recording_its_list_leaves_out(
    client,
    auth_headers,
    verify_session: AsyncSession,
    names_recordings: list[str] | None,
    *,
    fills_cap: bool,
    deleted: set[str],
) -> None:
    headers = auth_headers("user_a")
    tune_id = uid()
    ids = {"named": uid(), "unnamed": uid()}
    loop_ids = {name: uid() for name in ids}
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Gone"),
        *(recording(rec_id, tune_id=tune_id) for rec_id in ids.values()),
        *(
            change(
                "recording_loops",
                loop_ids[name],
                T0,
                recording_id=ids[name],
                start_ms=0,
                end_ms=5000,
                color=2,
            )
            for name in ids
        ),
    )
    cursor = (await pull(client, headers))["next_since"]

    tune_delete = change("tunes", tune_id, T2, op="delete")
    if names_recordings is not None:
        tune_delete["cascaded"] = [
            ref
            for name in names_recordings
            for ref in (
                {"table": "recordings", "id": ids[name]},
                {"table": "recording_loops", "id": loop_ids[name]},
            )
        ]
    if fills_cap:
        tune_delete["cascaded"] += [
            {"table": "recording_loops", "id": uid()}
            for _ in range(MAX_CASCADED_ROWS - len(tune_delete["cascaded"]))
        ]
    [result] = await push(client, headers, tune_delete)
    assert result["status"] == "applied"

    verify_session.expire_all()
    for name, rec_id in ids.items():
        stored = await verify_session.get(Recording, uuid.UUID(rec_id))
        loop = await verify_session.get(RecordingLoop, uuid.UUID(loop_ids[name]))
        if name in deleted:
            assert (stored.deleted_at, loop.deleted_at) == (T2, T2), name
        else:
            assert (stored.deleted_at, stored.tune_id, stored.updated_at) == (
                None,
                None,
                T0,
            ), name
            assert loop.deleted_at is None, name
    pulled = {
        r["row"]["id"]: r["row"]
        for r in (await pull(client, headers, since=cursor))["rows"]
        if r["table"] == "recordings"
    }
    assert pulled.keys() == set(ids.values())


@pytest.mark.parametrize("edit_first", [True, False], ids=["edit first", "delete first"])
async def test_an_older_move_never_revives_a_row_deleted_after_a_newer_edit(
    client, auth_headers, verify_session: AsyncSession, *, edit_first: bool
) -> None:
    headers = auth_headers("user_a")
    old_tune, new_tune, rec_id = uid(), uid(), uid()
    tune_deleted_at = T2 + timedelta(seconds=10)
    await push(
        client,
        headers,
        change("tunes", old_tune, T0, title="Old"),
        change("tunes", new_tune, T0, title="New"),
        recording(rec_id, tune_id=old_tune),
    )
    move = recording(rec_id, T1, tune_id=new_tune, label="Moved")
    edit = recording(rec_id, T2, tune_id=old_tune, label="Edited")
    tune_delete = change("tunes", old_tune, tune_deleted_at, op="delete")
    tune_delete["cascaded"] = [{"table": "recordings", "id": rec_id}]

    for pushed in [edit, tune_delete, move] if edit_first else [tune_delete, edit, move]:
        await push(client, headers, pushed)

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (stored.deleted_at, stored.tune_id, stored.updated_at) == (
        tune_deleted_at,
        uuid.UUID(old_tune),
        T2,
    )

    seq_before = stored.server_seq
    [replayed] = await push(client, headers, edit)
    assert replayed["status"] == "stale"
    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (stored.server_seq, stored.updated_at) == (seq_before, T2)


async def test_upsert_under_a_deleted_parent_returns_the_stored_row(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    tune_id, us_id = uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Gone"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known"),
    )
    await push(client, headers, change("tunes", tune_id, T1, op="delete"))

    [edited, created] = await push(
        client,
        headers,
        change("user_tunes", us_id, T2, tune_id=tune_id, status="learning"),
        change("user_tunes", uid(), T2, tune_id=tune_id, status="learning"),
    )
    assert edited["status"] == "stale"
    assert edited["row"]["deleted_at"] is not None
    assert edited["row"]["status"] == "known"
    assert created["status"] == "invalid"
    assert created["reason"] == "tune_id does not reference one of your tunes"


async def test_newer_delete_of_a_deleted_row_moves_its_stamp(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    headers = auth_headers("user_a")
    tune_id = uid()
    second_delete_at = T2 + timedelta(seconds=10)
    await push(client, headers, change("tunes", tune_id, T0, title="Gone"))
    await push(client, headers, change("tunes", tune_id, T1, op="delete"))
    [second] = await push(client, headers, change("tunes", tune_id, second_delete_at, op="delete"))
    assert second["status"] == "applied"

    [edit] = await push(client, headers, change("tunes", tune_id, T2, title="Back"))
    assert edit["status"] == "stale"
    assert edit["row"]["deleted_at"] is not None

    tune = await verify_session.get(Tune, uuid.UUID(tune_id))
    seq_before = tune.server_seq
    [replay] = await push(client, headers, change("tunes", tune_id, second_delete_at, op="delete"))
    assert replay["status"] == "applied"
    verify_session.expire_all()
    tune = await verify_session.get(Tune, uuid.UUID(tune_id))
    assert tune.deleted_at is not None
    assert tune.server_seq == seq_before


async def test_delete_unknown_row_is_invalid(client, auth_headers) -> None:
    results = await push(client, auth_headers("user_a"), change("tunes", uid(), T0, op="delete"))
    assert results[0]["status"] == "invalid"


async def test_delete_is_idempotent(client, auth_headers) -> None:
    tune_id = uid()
    await push(client, auth_headers("user_a"), change("tunes", tune_id, T0, title="X"))
    first = await push(client, auth_headers("user_a"), change("tunes", tune_id, T1, op="delete"))
    second = await push(client, auth_headers("user_a"), change("tunes", tune_id, T1, op="delete"))
    assert first[0]["status"] == "applied"
    assert second[0]["status"] == "applied"


async def test_push_requires_auth(client) -> None:
    response = await client.post("/v1/sync/push", json={"changes": []})
    assert response.status_code == 401


@pytest.mark.parametrize(
    ("clerk_user_id", "expected"),
    [
        ("user_1", "a1e77df3-556d-5fd2-a1ca-b5e4928735b5"),
        ("user_2", "809838a4-3b2c-54a3-9adf-a4500d2ad180"),
    ],
)
def test_settings_id_matches_the_clients_derivation(clerk_user_id: str, expected: str) -> None:
    # Golden values from the web client's `uuid` v5, which the Apple tests pin too. A drift
    # here refuses every settings push.
    assert str(settings_id(clerk_user_id)) == expected


async def test_user_settings_take_only_the_account_derived_id(client, auth_headers) -> None:
    owner, other = auth_headers("user_a"), auth_headers("user_b")
    for headers, id_ in ((owner, uid()), (other, USER_A_SETTINGS)):
        [result] = await push(
            client, headers, change("user_settings", id_, T0, instruments=["violin"])
        )
        assert result["status"] == "invalid"
        assert result["reason"] == "id is not this account's settings id"
    [result] = await push(
        client,
        owner,
        change("user_settings", USER_A_SETTINGS, T1, instruments=["five_string_banjo"]),
    )
    assert result["status"] == "applied"
    rows = (await pull(client, owner))["rows"]
    assert [
        (r["row"]["id"], r["row"]["instruments"]) for r in rows if r["table"] == "user_settings"
    ] == [(USER_A_SETTINGS, ["five_string_banjo"])]


async def test_push_user_settings_with_search_providers_round_trips(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    results = await push(
        client,
        headers,
        change("user_settings", USER_A_SETTINGS, T0, search_providers=["tidal"]),
    )
    assert results[0]["status"] == "applied"
    assert results[0]["row"]["search_providers"] == ["tidal"]
    rows = (await pull(client, headers))["rows"]
    assert [r["row"]["search_providers"] for r in rows if r["table"] == "user_settings"] == [
        ["tidal"]
    ]


async def test_push_user_settings_play_first_round_trips(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    results = await push(
        client,
        headers,
        change("user_settings", USER_A_SETTINGS, T0, play_first="apple_music"),
    )
    assert results[0]["status"] == "applied"
    assert results[0]["row"]["play_first"] == "apple_music"
    rows = (await pull(client, headers))["rows"]
    assert [r["row"]["play_first"] for r in rows if r["table"] == "user_settings"] == [
        "apple_music"
    ]


async def test_push_user_settings_new_tune_defaults_round_trip(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    results = await push(
        client,
        headers,
        change(
            "user_settings",
            USER_A_SETTINGS,
            T0,
            new_tune_genre="Old-time",
            new_tune_status="known",
        ),
    )
    assert results[0]["status"] == "applied"
    rows = (await pull(client, headers))["rows"]
    stored = [r["row"] for r in rows if r["table"] == "user_settings"]
    assert [(r["new_tune_genre"], r["new_tune_status"]) for r in stored] == [("Old-time", "known")]


async def test_push_user_settings_tuner_a4_hz_round_trip(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    results = await push(
        client, headers, change("user_settings", USER_A_SETTINGS, T0, tuner_a4_hz=442)
    )
    assert results[0]["status"] == "applied"
    rows = (await pull(client, headers))["rows"]
    stored = [r["row"] for r in rows if r["table"] == "user_settings"]
    assert [r["tuner_a4_hz"] for r in stored] == [442]


async def test_push_user_settings_without_tuner_a4_hz_keeps_the_stored_value(
    client, auth_headers
) -> None:
    # A client older than the tuner sends every other field and no reference pitch.
    headers = auth_headers("user_a")
    id_ = USER_A_SETTINGS
    await push(client, headers, change("user_settings", id_, T0, tuner_a4_hz=442))
    results = await push(client, headers, change("user_settings", id_, T1, audio_quality="high"))
    assert results[0]["status"] == "applied"
    assert results[0]["row"]["tuner_a4_hz"] == 442
    rows = (await pull(client, headers))["rows"]
    stored = [r["row"] for r in rows if r["table"] == "user_settings"]
    assert [(r["audio_quality"], r["tuner_a4_hz"]) for r in stored] == [("high", 442)]


async def test_push_user_tune_pin_round_trips(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    tune_id, us_id, rec_id = uid(), uid(), uid()
    results = await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Sally Ann"),
        recording(rec_id, tune_id=tune_id),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known", play_recording_id=rec_id),
    )
    assert [r["status"] for r in results] == ["applied"] * 3
    assert results[2]["row"]["play_recording_id"] == rec_id
    assert results[2]["row"]["play_link_id"] is None
    rows = (await pull(client, headers))["rows"]
    pinned = [r["row"]["play_recording_id"] for r in rows if r["table"] == "user_tunes"]
    assert pinned == [rec_id]


async def test_push_user_tune_keeps_a_pin_to_a_deleted_recording(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    tune_id, us_id, rec_id = uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Sally Ann"),
        recording(rec_id, tune_id=tune_id),
        change(
            "user_tunes", us_id, T0, tune_id=tune_id, status="learning", play_recording_id=rec_id
        ),
    )
    await push(client, headers, change("recordings", rec_id, T1, op="delete"))
    results = await push(
        client,
        headers,
        change("user_tunes", us_id, T2, tune_id=tune_id, status="known", play_recording_id=rec_id),
    )
    assert results[0]["status"] == "applied"
    assert results[0]["row"]["play_recording_id"] == rec_id
    rows = (await pull(client, headers))["rows"]
    pinned = [r["row"]["play_recording_id"] for r in rows if r["table"] == "user_tunes"]
    assert pinned == [rec_id]


async def test_push_creates_a_recording_and_pins_it_in_one_batch(client, auth_headers) -> None:
    tune_id, us_id, rec_id = uid(), uid(), uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, T0, title="Sally Ann"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known", play_recording_id=rec_id),
        recording(rec_id, tune_id=tune_id),
    )
    assert [r["status"] for r in results] == ["applied"] * 3


@pytest.mark.parametrize(
    ("table", "column", "target", "target_table"),
    [
        ("user_tunes", "play_recording_id", "recording", "recordings"),
        ("user_tunes", "play_link_id", "link", "recording_links"),
        ("practice_sessions", "loop_ids", "loop", "recording_loops"),
    ],
)
async def test_a_reference_to_another_users_row_is_invalid(
    client,
    auth_headers,
    verify_session: AsyncSession,
    table: str,
    column: str,
    target: str,
    target_table: str,
) -> None:
    theirs = {"tune": uid(), "recording": uid(), "link": uid(), "loop": uid()}
    await push(
        client,
        auth_headers("user_b"),
        change("tunes", theirs["tune"], T0, title="Theirs"),
        recording(theirs["recording"], tune_id=theirs["tune"]),
        change(
            "recording_links",
            theirs["link"],
            T0,
            tune_id=theirs["tune"],
            url="https://youtu.be/x",
            provider="youtube",
            title="Theirs",
        ),
        change(
            "recording_loops",
            theirs["loop"],
            T0,
            recording_id=theirs["recording"],
            start_ms=1000,
            end_ms=5000,
            color=2,
        ),
    )
    headers = auth_headers("user_a")
    tune_id, rec_id, row_id = uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Mine"),
        recording(rec_id, tune_id=tune_id),
    )
    if table == "user_tunes":
        pushed = change(
            table, row_id, T0, tune_id=tune_id, status="known", **{column: theirs[target]}
        )
    else:
        # The device's own loop the server has not stored is kept beside the foreign one.
        pushed = change(
            table,
            row_id,
            T0,
            recording_id=rec_id,
            started_at=T0.isoformat(),
            duration_ms=60_000,
            speed_percent=100,
            pitch_cents=0,
            loop_ids=[uid(), theirs["loop"]],
        )
    [result] = await push(client, headers, pushed)
    assert result["status"] == "invalid"
    assert result["reason"] == f"{column} does not reference one of your {target_table}"
    model = UserTune if table == "user_tunes" else PracticeSession
    assert await verify_session.get(model, uuid.UUID(row_id)) is None


async def test_user_settings_newer_write_wins(client, auth_headers) -> None:
    settings_id = USER_A_SETTINGS
    await push(
        client,
        auth_headers("user_a"),
        change("user_settings", settings_id, T1, instruments=["violin"]),
    )
    results = await push(
        client,
        auth_headers("user_a"),
        change("user_settings", settings_id, T0, instruments=["five_string_banjo"]),
    )
    assert results[0]["status"] == "stale"
    assert results[0]["row"]["instruments"] == ["violin"]


@pytest.mark.parametrize("earlier_first", [True, False], ids=["earlier-first", "later-first"])
async def test_user_settings_keep_the_earliest_creation(
    client, auth_headers, earlier_first
) -> None:
    # Two devices create the row under one derived id; the earlier creation is kept
    # whichever push arrives first.
    headers = auth_headers("user_a")
    earlier = change("user_settings", USER_A_SETTINGS, T0, instruments=["violin"])
    later = change("user_settings", USER_A_SETTINGS, T1, instruments=["five_string_banjo"])
    for pushed in (earlier, later) if earlier_first else (later, earlier):
        await push(client, headers, pushed)
    rows = (await pull(client, headers))["rows"]
    [stored] = [r["row"] for r in rows if r["table"] == "user_settings"]
    assert datetime.fromisoformat(stored["created_at"]) == T0
    assert stored["instruments"] == ["five_string_banjo"]


async def test_user_settings_rejects_an_unknown_instrument(client, auth_headers) -> None:
    results = await push(
        client,
        auth_headers("user_a"),
        change("user_settings", USER_A_SETTINGS, T0, instruments=["kazoo"]),
    )
    assert results[0]["status"] == "invalid"
    assert "instruments" in results[0]["reason"]


async def test_lyrics_round_trip_through_push_and_pull(client, auth_headers) -> None:
    tune_id = uid()
    words = "Did you ever go to meeting, Uncle Joe\n\nDon't mind the weather"
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, T0, title="Uncle Joe", lyrics=words),
    )
    assert results[0]["status"] == "applied"
    response = await client.get("/v1/sync/pull?since=0", headers=auth_headers("user_a"))
    assert response.status_code == 200, response.text
    rows = [r for r in response.json()["rows"] if r["table"] == "tunes"]
    assert rows[0]["row"]["lyrics"] == words


async def test_an_applied_upsert_reads_its_row_back_from_the_write(
    client, auth_headers, engine
) -> None:
    tune_id = uid()
    await push(client, auth_headers("user_a"), change("tunes", tune_id, T0, title="Old"))
    statements: list[str] = []

    def record(_conn, _cursor, statement: str, *_args) -> None:
        statements.append(" ".join(statement.split()).lower())

    event.listen(engine.sync_engine, "before_cursor_execute", record)
    try:
        results = await push(
            client, auth_headers("user_a"), change("tunes", tune_id, T1, title="New")
        )
    finally:
        event.remove(engine.sync_engine, "before_cursor_execute", record)
    assert results[0]["status"] == "applied"
    assert results[0]["row"]["title"] == "New"
    write = next(i for i, sql in enumerate(statements) if sql.startswith("insert into tunes"))
    assert not [sql for sql in statements[write + 1 :] if "from tunes" in sql]


@pytest.mark.parametrize("field", ["violin_tuning", "banjo_tuning"])
async def test_a_legacy_tuning_push_is_invalid(
    client, auth_headers, verify_session: AsyncSession, field: str
) -> None:
    tune_id = uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, T0, title="Sally Ann", **{field: "AEAE"}),
    )
    assert results[0]["status"] == "invalid"
    assert field in results[0]["reason"]
    assert await verify_session.get(Tune, uuid.UUID(tune_id)) is None


async def test_a_settings_push_holding_banjo_is_invalid(client, auth_headers) -> None:
    results = await push(
        client,
        auth_headers("user_a"),
        change("user_settings", USER_A_SETTINGS, T0, instruments=["banjo"]),
    )
    assert results[0]["status"] == "invalid"
    assert "instruments" in results[0]["reason"]


async def test_a_push_in_song_names_is_refused_whole(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    response = await client.post(
        "/v1/sync/push",
        json={"changes": [change("songs", uid(), T0, title="Sally Ann")]},
        headers=auth_headers("user_a"),
    )
    assert response.status_code == 422
    stored = await verify_session.execute(select(func.count()).select_from(Tune))
    assert stored.scalar_one() == 0


async def test_a_song_id_field_is_an_unknown_field(client, auth_headers) -> None:
    tune_id, user_tune_id = uid(), uid()
    results = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, T0, title="Sally Ann"),
        change("user_tunes", user_tune_id, T0, song_id=tune_id, status="known"),
    )
    assert [r["status"] for r in results] == ["applied", "invalid"]
    assert "song_id" in results[1]["reason"]


@pytest.mark.parametrize(
    ("stmt", "refused_by"),
    [
        (text("SELECT CAST(2147483648 AS integer)"), "NumericValueOutOfRangeError"),
        (select(literal(2**31, Integer)), "DataError"),
    ],
    ids=["server", "driver"],
)
async def test_a_write_refused_as_bad_data_is_invalid(
    session: AsyncSession, stmt, refused_by: str
) -> None:
    write_change = Change.model_validate(change("tunes", uid(), T0, title="Sally Ann"))
    written, rejection = await _write(session, write_change, stmt)
    assert written is None
    assert rejection is not None
    assert rejection.status == "invalid"
    assert rejection.reason == f"invalid data: {refused_by}"


async def test_a_push_reads_each_tables_parents_in_one_query(client, auth_headers, engine) -> None:
    tunes = [uid() for _ in range(20)]
    await push(
        client,
        auth_headers("user_a"),
        *(change("tunes", t, T0, title=f"T{i}") for i, t in enumerate(tunes)),
    )
    statements: list[str] = []

    def record(_conn, _cursor, statement: str, *_args) -> None:
        statements.append(" ".join(statement.split()).lower())

    event.listen(engine.sync_engine, "before_cursor_execute", record)
    try:
        results = await push(
            client,
            auth_headers("user_a"),
            *(change("user_tunes", uid(), T0, tune_id=t, status="known") for t in tunes),
        )
    finally:
        event.remove(engine.sync_engine, "before_cursor_execute", record)
    assert {r["status"] for r in results} == {"applied"}
    tune_reads = [sql for sql in statements if sql.startswith("select") and "from tunes" in sql]
    assert len(tune_reads) == 1
