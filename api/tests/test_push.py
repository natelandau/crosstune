"""Push semantics: last-write-wins, isolation of invalid changes, ownership, cascade."""

from __future__ import annotations

import json
import uuid
from datetime import datetime, timedelta
from typing import TYPE_CHECKING, NamedTuple

import httpx2
import pytest
from sqlalchemy import Integer, event, func, literal, select, text, update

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
from tests.helpers import (
    CLIPPED_NAMES,
    CLIPPED_NAMES_TEXT,
    T0,
    T1,
    T2,
    USER_A_SETTINGS,
    change,
    pull,
    push,
    recording,
    slippery_hill_field,
    split_uid,
    uid,
)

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


async def test_a_create_stamped_past_the_tolerance_is_created_at_the_ceiling(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    tune_id = uid()
    [result] = await push(
        client,
        auth_headers("user_a"),
        change("tunes", tune_id, utc_now() + timedelta(days=365), title="Ahead"),
    )
    after = utc_now()
    assert result["status"] == "applied"
    tune = await verify_session.get(Tune, uuid.UUID(tune_id))
    assert tune.created_at == tune.updated_at
    assert tune.created_at <= after + CLIENT_CLOCK_TOLERANCE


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


@pytest.mark.parametrize(
    ("table", "fields"),
    [
        ("tunes", {"title": "Sally Ann \ud83d"}),
        ("recording_links", {"provider": "other", "url": "https://example.com/a?x=\ud83d"}),
        ("recording_links", {"provider": "other", "url": "https://example.com/\ud83d"}),
    ],
    ids=["tune title", "link query", "link path"],
)
async def test_text_with_half_an_emoji_does_not_reject_the_batch(
    client, auth_headers, table: str, fields: dict[str, str]
) -> None:
    tune_id = uid()
    if table == "recording_links":
        fields = {**fields, "tune_id": tune_id}
    changes = [
        change("tunes", tune_id, T0, title="Soldier's Joy"),
        change(table, uid(), T0, **fields),
        change("tunes", uid(), T0, title="Forked Deer"),
    ]
    # `json.dumps` escapes the half, as a browser does. The client's own encoder refuses it.
    response = await client.post(
        "/v1/sync/push",
        content=json.dumps({"changes": changes}),
        headers={**auth_headers("user_a"), "Content-Type": "application/json"},
    )
    assert response.status_code == 200, response.text
    statuses = [result["status"] for result in response.json()["results"]]
    assert statuses == ["applied", "invalid", "applied"]


HILL_PAGE = "https://www.slippery-hill.com/content/sally-ann"
CROSS_A = {"violin": {"tuning": "Cross A (AEAE)"}}
HILL_HTML = (
    "<title>Sally Ann | Slippery-Hill</title>"
    + slippery_hill_field("field-r-key", "A")
    + slippery_hill_field("field-r-tuning", "AEAE")
)


async def _push_hill_link(
    client: httpx2.AsyncClient, headers: dict[str, str], **fields: object
) -> dict:
    """Push a tune with one Slippery-Hill link holding `fields`, and return the link's result."""
    tune_id = uid()
    link = {"tune_id": tune_id, "url": HILL_PAGE, "provider": "slippery_hill", **fields}
    results = await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Sally Ann"),
        change("recording_links", uid(), T0, **link),
    )
    assert [r["status"] for r in results] == ["applied", "applied"]
    return results[1]


@pytest.mark.parametrize(
    ("response", "expected"),
    [
        (httpx2.Response(200, text=HILL_HTML), ("A", CROSS_A, True)),
        (httpx2.Response(403), (None, {}, False)),
        (httpx2.Response(200, text="<title>Just a moment...</title>"), (None, {}, False)),
    ],
    ids=["page", "failed-lookup", "not-a-site-page"],
)
async def test_an_untitled_link_takes_its_key_and_tunings_from_its_page(
    client,
    auth_headers,
    mock_http,
    verify_session: AsyncSession,
    response: httpx2.Response,
    expected: tuple,
) -> None:
    key, tunings, read = expected
    mock_http.add(HILL_PAGE, response)
    result = await _push_hill_link(client, auth_headers("user_a"))
    assert (result["row"]["key"], result["row"]["tunings"]) == (key, tunings)
    stored = await verify_session.get(RecordingLink, uuid.UUID(result["id"]))
    assert stored is not None
    assert (stored.page_read_at is not None) is read


@pytest.mark.parametrize(
    ("fields", "read"),
    [({"key": "A"}, True), ({"tunings": CROSS_A}, True), ({}, False)],
    ids=["key", "tunings", "neither"],
)
async def test_a_titled_link_counts_as_read_when_it_brings_a_key_or_tunings(
    client,
    auth_headers,
    verify_session: AsyncSession,
    fields: dict,
    read: bool,  # noqa: FBT001 -- parametrized value
) -> None:
    result = await _push_hill_link(client, auth_headers("user_a"), title="Sally Ann", **fields)
    assert (result["row"]["key"], result["row"]["tunings"]) == (
        fields.get("key"),
        fields.get("tunings", {}),
    )
    stored = await verify_session.get(RecordingLink, uuid.UUID(result["id"]))
    assert stored is not None
    assert (stored.page_read_at is not None) is read


@pytest.mark.parametrize(
    ("fields", "expected"),
    [
        ({}, ("x", "A", "minor", CROSS_A)),
        ({"key": None, "mode": None, "tunings": {}}, ("x", "A", "minor", CROSS_A)),
        ({"key": "", "mode": "major"}, ("x", "A", "minor", CROSS_A)),
        ({"key": "D"}, ("x", "D", None, CROSS_A)),
        # The title shows the page was read again.
        ({"title": None}, ("Sally Ann", "A", "minor", CROSS_A)),
    ],
    ids=["omitted", "empty", "mode-without-key", "new-key", "untitled"],
)
async def test_a_push_never_clears_a_links_key_mode_or_tunings(
    client,
    auth_headers,
    mock_http,
    verify_session: AsyncSession,
    fields: dict,
    expected: tuple,
) -> None:
    other_page = HILL_HTML.replace(">A<", ">D<").replace("AEAE", "GDGD")
    mock_http.add(HILL_PAGE, httpx2.Response(200, text=other_page))
    headers = auth_headers("user_a")
    tune_id, link_id = uid(), uid()
    link = {"tune_id": tune_id, "url": HILL_PAGE, "provider": "slippery_hill", "title": "x"}
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Sally Ann"),
        change("recording_links", link_id, T0, key="A", mode="minor", tunings=CROSS_A, **link),
    )
    first = await verify_session.get(RecordingLink, uuid.UUID(link_id))
    assert first is not None
    read_at = first.page_read_at

    [result] = await push(
        client, headers, change("recording_links", link_id, T1, **{**link, **fields})
    )

    assert result["status"] == "applied"
    row = result["row"]
    assert (row["title"], row["key"], row["mode"], row["tunings"]) == expected
    verify_session.expire_all()
    stored = await verify_session.get(RecordingLink, uuid.UUID(link_id))
    assert stored is not None
    assert stored.page_read_at == read_at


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
            lambda id_, at: recording(
                id_, at, trim_start_ms=500, split_id=split_uid(at), split_size=2
            ),
            "trim_start_ms",
        ),
    ],
    ids=["tune", "recording"],
)
async def test_cannot_overwrite_another_users_row_by_id(
    client, premium_headers, verify_session: AsyncSession, model, mine, stolen, column
) -> None:
    row_id = uid()
    await push(client, await premium_headers("user_a"), mine(row_id, T0))
    stored = await verify_session.get(model, uuid.UUID(row_id))
    before = (getattr(stored, column), stored.updated_at, stored.server_seq)
    results = await push(client, await premium_headers("user_b"), stolen(row_id, T2))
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


async def test_a_move_beats_the_delete_of_the_parent_it_left(client, premium_headers) -> None:
    headers = await premium_headers("user_a")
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


@pytest.mark.parametrize("stored_first", [True, False], ids=["moved", "new"])
async def test_a_recording_under_a_tune_deleted_before_its_first_push_is_stored_unfiled(
    client, auth_headers, *, stored_first: bool
) -> None:
    headers = auth_headers("user_a")
    old_tune, unsent_tune, rec_id = uid(), uid(), uid()
    if stored_first:
        await push(
            client,
            headers,
            change("tunes", old_tune, T0, title="Old"),
            recording(rec_id, tune_id=old_tune),
        )

    [_, kept] = await push(
        client,
        headers,
        change("tunes", unsent_tune, T2, op="delete"),
        recording(rec_id, T1, tune_id=unsent_tune, label="Kept"),
    )

    assert kept["status"] == "applied"
    assert (kept["row"]["deleted_at"], kept["row"]["tune_id"], kept["row"]["label"]) == (
        None,
        None,
        "Kept",
    )


async def test_a_recording_pushed_before_its_tune_is_filed_when_the_tune_arrives(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    headers = auth_headers("user_a")
    tune_id, rec_id = uid(), uid()
    await push(client, headers, recording(rec_id, tune_id=tune_id))

    await push(client, headers, change("tunes", tune_id, T0, title="Late"))

    filed = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert filed.tune_id == uuid.UUID(tune_id)


async def test_a_recording_under_another_users_tune_is_refused(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    tune_id, rec_id = uid(), uid()
    await push(client, auth_headers("user_b"), change("tunes", tune_id, T0, title="Theirs"))

    [refused] = await push(client, auth_headers("user_a"), recording(rec_id, tune_id=tune_id))

    assert refused["status"] == "invalid"
    assert await verify_session.get(Recording, uuid.UUID(rec_id)) is None


async def test_a_tune_another_user_stores_files_no_recording_that_waits_for_its_id(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    tune_id, rec_id = uid(), uid()
    await push(client, auth_headers("user_a"), recording(rec_id, tune_id=tune_id))

    await push(client, auth_headers("user_b"), change("tunes", tune_id, T0, title="Theirs"))

    waiting = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (waiting.deleted_at, waiting.tune_id) == (None, None)


@pytest.mark.parametrize("deletes_first", [True, False], ids=["deletes first", "move first"])
async def test_a_move_newer_than_a_tune_delete_that_named_the_recording_keeps_it_unfiled(
    client, premium_headers, verify_session: AsyncSession, *, deletes_first: bool
) -> None:
    headers = await premium_headers("user_a")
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
    client, premium_headers, verify_session: AsyncSession, *, delete_first: bool
) -> None:
    headers = await premium_headers("user_a")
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
    client, premium_headers, verify_session: AsyncSession, *, deletes_first: bool
) -> None:
    headers = await premium_headers("user_a")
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


@pytest.mark.parametrize("a_first", [True, False], ids=["unfile first", "recording delete first"])
async def test_a_tune_brought_back_keeps_its_recording_filed_in_either_push_order(
    client, premium_headers, verify_session: AsyncSession, *, a_first: bool
) -> None:
    headers = await premium_headers("user_a")
    tune_id, rec_id = uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Filed"),
        recording(rec_id, tune_id=tune_id),
    )
    # Device a edits the recording, then deletes its tune, which unfiles the recording.
    tune_delete = change("tunes", tune_id, T0 + timedelta(seconds=30), op="delete")
    tune_delete["cascaded"] = []
    device_a = [recording(rec_id, T2, tune_id=tune_id, label="Edited"), tune_delete]
    # Device c deletes the recording, then edits the tune, which brings the tune back.
    device_c = [
        change("recordings", rec_id, T1, op="delete"),
        change("tunes", tune_id, T0 + timedelta(seconds=40), title="Back"),
    ]

    for pushed in [device_a, device_c] if a_first else [device_c, device_a]:
        await push(client, headers, *pushed)

    verify_session.expire_all()
    kept = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (kept.deleted_at, kept.tune_id, kept.label) == (None, uuid.UUID(tune_id), "Edited")


@pytest.mark.parametrize(
    "unfiled_by",
    ["list leaves it out", "edit newer than the delete", "move after the delete"],
)
async def test_a_tune_brought_back_refiles_the_recordings_its_delete_unfiled(
    client, auth_headers, verify_session: AsyncSession, unfiled_by: str
) -> None:
    headers = auth_headers("user_a")
    tune_id, other_tune, rec_id = uid(), uid(), uid()
    deleted_at = T2
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Filed"),
        change("tunes", other_tune, T0, title="Other"),
        recording(rec_id, tune_id=other_tune if unfiled_by == "move after the delete" else tune_id),
    )
    tune_delete = change("tunes", tune_id, deleted_at, op="delete")
    if unfiled_by == "list leaves it out":
        tune_delete["cascaded"] = []
        await push(client, headers, tune_delete)
    elif unfiled_by == "edit newer than the delete":
        await push(client, headers, recording(rec_id, T2 + timedelta(seconds=5), tune_id=tune_id))
        await push(client, headers, tune_delete)
    else:
        await push(client, headers, tune_delete)
        await push(client, headers, recording(rec_id, T1, tune_id=tune_id))
    verify_session.expire_all()
    unfiled = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (unfiled.deleted_at, unfiled.tune_id) == (None, None)
    unfiled_seq, unfiled_stamp = unfiled.server_seq, unfiled.updated_at

    # A device that never held the recording brings the tune back.
    [revival] = await push(
        client, headers, change("tunes", tune_id, T2 + timedelta(seconds=10), title="Back")
    )
    assert revival["revived"] is True

    verify_session.expire_all()
    refiled = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (refiled.deleted_at, refiled.tune_id, refiled.updated_at) == (
        None,
        uuid.UUID(tune_id),
        unfiled_stamp,
    )
    assert refiled.server_seq > unfiled_seq


@pytest.mark.parametrize(
    ("later_write", "expected"),
    [
        ("move", (None, "other tune")),
        ("delete", ("deleted", None)),
        # A device that pulled the unfile edits it unfiled, the newest write.
        ("edit", (None, None)),
    ],
)
async def test_a_tune_brought_back_refiles_a_recording_only_when_nothing_wrote_it_since(
    client,
    auth_headers,
    verify_session: AsyncSession,
    later_write: str,
    expected: tuple[str | None, str | None],
) -> None:
    headers = auth_headers("user_a")
    tune_id, other_tune, rec_id = uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Filed"),
        change("tunes", other_tune, T0, title="Other"),
        recording(rec_id, tune_id=tune_id),
    )
    tune_delete = change("tunes", tune_id, T1, op="delete")
    tune_delete["cascaded"] = []
    await push(client, headers, tune_delete)
    written_at = T1 + timedelta(seconds=5)
    writes = {
        "move": recording(rec_id, written_at, tune_id=other_tune),
        "delete": change("recordings", rec_id, written_at, op="delete"),
        "edit": recording(rec_id, written_at, tune_id=None, label="Edited"),
    }
    [written] = await push(client, headers, writes[later_write])
    assert written["status"] == "applied"

    await push(client, headers, change("tunes", tune_id, T2, title="Back"))

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(rec_id))
    names = {None: None, "tune": uuid.UUID(tune_id), "other tune": uuid.UUID(other_tune)}
    assert (stored.deleted_at and "deleted", stored.tune_id) == (
        expected[0],
        names[expected[1]],
    )


async def test_a_tune_brought_back_leaves_recordings_another_tune_delete_unfiled(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    headers = auth_headers("user_a")
    tune_id, other_tune, rec_id = uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Filed"),
        change("tunes", other_tune, T0, title="Other"),
        recording(rec_id, tune_id=tune_id),
    )
    deletes = [change("tunes", id_, T1, op="delete") for id_ in (tune_id, other_tune)]
    for tune_delete in deletes:
        tune_delete["cascaded"] = []
    await push(client, headers, *deletes)

    [revival] = await push(client, headers, change("tunes", other_tune, T2, title="Back"))
    assert revival["revived"] is True

    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (stored.deleted_at, stored.tune_id) == (None, None)


@pytest.mark.parametrize(
    ("names_recordings", "fills_cap", "deleted"),
    [
        (None, False, {"named", "unnamed"}),
        ([], False, set()),
        (["named"], False, {"named"}),
        # A recording a cut list leaves out is unfiled, which keeps more data than a delete.
        (["named"], True, {"named"}),
        ([], True, set()),
    ],
    ids=[
        "no list",
        "list names none",
        "list names one",
        "list at the cap",
        "list at the cap names none",
    ],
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
    tune_id, user_tune_id = uid(), uid()
    ids = {"named": uid(), "unnamed": uid()}
    loop_ids = {name: uid() for name in ids}
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Gone"),
        change("user_tunes", user_tune_id, T0, tune_id=tune_id, status="known"),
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
    # The edge to a user tune deletes, so the list never keeps one.
    user_tune = await verify_session.get(UserTune, uuid.UUID(user_tune_id))
    assert user_tune.deleted_at == T2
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


async def test_a_tune_delete_with_its_recordings_own_deletes_in_one_push(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    headers = auth_headers("user_a")
    tune_id = uid()
    rec_ids = [uid(), uid()]
    loop_ids = [uid(), uid()]
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Gone"),
        *(recording(rec_id, tune_id=tune_id) for rec_id in rec_ids),
        *(
            change(
                "recording_loops",
                loop_id,
                T0,
                recording_id=rec_id,
                start_ms=0,
                end_ms=5000,
                color=2,
            )
            for rec_id, loop_id in zip(rec_ids, loop_ids, strict=True)
        ),
    )

    tune_delete = change("tunes", tune_id, T2, op="delete")
    tune_delete["cascaded"] = []
    recording_deletes = []
    for rec_id, loop_id in zip(rec_ids, loop_ids, strict=True):
        recording_delete = change("recordings", rec_id, T2, op="delete")
        recording_delete["cascaded"] = [{"table": "recording_loops", "id": loop_id}]
        recording_deletes.append(recording_delete)
    results = await push(client, headers, tune_delete, *recording_deletes)
    assert [r["status"] for r in results] == ["applied"] * 3

    verify_session.expire_all()
    assert (await verify_session.get(Tune, uuid.UUID(tune_id))).deleted_at == T2
    for rec_id, loop_id in zip(rec_ids, loop_ids, strict=True):
        assert (await verify_session.get(Recording, uuid.UUID(rec_id))).deleted_at == T2
        assert (await verify_session.get(RecordingLoop, uuid.UUID(loop_id))).deleted_at == T2


@pytest.mark.parametrize(
    ("op", "status"),
    [("delete", "stale"), ("upsert", "applied")],
    ids=["stale delete", "upsert replacing a delete"],
)
async def test_a_tune_change_that_keeps_the_tune_resends_the_recordings_it_left_out(
    client, auth_headers, op: str, status: str
) -> None:
    headers = auth_headers("user_a")
    tune_id, rec_id = uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Kept"),
        recording(rec_id, tune_id=tune_id),
    )
    await push(client, headers, change("tunes", tune_id, T2, title="Edited"))
    cursor = (await pull(client, headers))["next_since"]

    if op == "delete":
        kept = change("tunes", tune_id, T1, op="delete")
    else:
        kept = change("tunes", tune_id, T2 + timedelta(seconds=10), title="Edited again")
    kept["cascaded"] = []
    [result] = await push(client, headers, kept)
    assert result["status"] == status

    pulled = {
        r["row"]["id"]: r["row"]
        for r in (await pull(client, headers, since=cursor))["rows"]
        if r["table"] == "recordings"
    }
    assert pulled.keys() == {rec_id}
    assert (pulled[rec_id]["deleted_at"], pulled[rec_id]["tune_id"]) == (None, tune_id)
    assert datetime.fromisoformat(pulled[rec_id]["updated_at"]) == T0


@pytest.mark.parametrize(
    ("deleted", "resent", "status", "expected"),
    [
        (True, True, "stale", (T1, T1)),
        (False, True, "applied", (None, T2)),
        (True, False, "applied", (None, T2)),
    ],
    ids=["re-send over a deleted recording", "re-send over an unfiled recording", "newer edit"],
)
async def test_a_resent_recording_never_brings_back_a_deleted_recording(
    client,
    premium_headers,
    verify_session: AsyncSession,
    *,
    deleted: bool,
    resent: bool,
    status: str,
    expected: tuple[datetime | None, datetime],
) -> None:
    headers = await premium_headers("user_a")
    tune_id, rec_id = uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Revived"),
        recording(rec_id, tune_id=tune_id if deleted else None),
    )
    if deleted:
        await push(client, headers, change("recordings", rec_id, T1, op="delete"))
    pushed = recording(rec_id, T2, tune_id=tune_id)
    pushed["resent"] = resent

    [result] = await push(client, headers, pushed)

    assert result["status"] == status
    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(rec_id))
    # A stale re-send keeps the delete's stamp, so an edit made after the delete still wins.
    assert (stored.deleted_at, stored.updated_at) == expected
    returned = result["row"]["deleted_at"]
    assert (returned and datetime.fromisoformat(returned)) == expected[0]
    if status == "applied":
        assert stored.tune_id == uuid.UUID(tune_id)


@pytest.mark.parametrize(
    ("steps", "statuses", "expected"),
    [
        ((("resend", T2), ("delete", T1)), ["applied", "applied"], (T1, T1)),
        ((("delete", T1), ("resend", T2)), ["applied", "stale"], (T1, T1)),
        (
            (("resend", T2), ("resend", T2 + timedelta(seconds=5)), ("delete", T1)),
            ["applied", "applied", "applied"],
            (T1, T1),
        ),
        (
            (("edit", T2), ("resend", T2 + timedelta(seconds=5)), ("delete", T1)),
            ["applied", "applied", "stale"],
            (None, T2 + timedelta(seconds=5)),
        ),
        (
            (("resend", T2), ("edit", T2 + timedelta(seconds=5)), ("delete", T1)),
            ["applied", "applied", "stale"],
            (None, T2 + timedelta(seconds=5)),
        ),
        # The re-sent copy outlasts the older edit in one order and not the other, so the
        # content differs, but both orders keep the recording live.
        (
            (("resend", T2), ("edit", T1 + timedelta(seconds=5)), ("delete", T1)),
            ["applied", "stale", "stale"],
            (None, T2),
        ),
        (
            (("resend", T2), ("delete", T1), ("edit", T1 + timedelta(seconds=5))),
            ["applied", "applied", "applied"],
            (None, T1 + timedelta(seconds=5)),
        ),
    ],
    ids=[
        "re-send then an older delete",
        "delete then a newer re-send",
        "second re-send then an older delete",
        "edit then re-send then a delete older than the edit",
        "re-send then edit then a delete older than the edit",
        "re-send then an older edit then a delete older than the edit",
        "re-send then a delete then an older edit",
    ],
)
async def test_a_recording_delete_is_judged_against_the_last_write_before_a_re_send(
    client,
    premium_headers,
    verify_session: AsyncSession,
    steps: tuple[tuple[str, datetime], ...],
    statuses: list[str],
    expected: tuple[datetime | None, datetime],
) -> None:
    headers = await premium_headers("user_a")
    tune_id, rec_id = uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Revived"),
        recording(rec_id, tune_id=tune_id),
    )

    results: list[str] = []
    for kind, at in steps:
        if kind == "delete":
            pushed = change("recordings", rec_id, at, op="delete")
        else:
            pushed = recording(rec_id, at, tune_id=tune_id, notes=kind)
            pushed["resent"] = kind == "resend"
        [result] = await push(client, headers, pushed)
        results.append(result["status"])

    assert results == statuses
    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (stored.deleted_at, stored.updated_at) == expected


@pytest.mark.parametrize(
    ("deleted_by", "status", "live"),
    [("user_tunes", "stale", False), ("tunes", "applied", True)],
    ids=["user tune deleted directly", "user tune deleted with its tune"],
)
async def test_a_resent_user_tune_brings_back_only_what_its_tune_delete_removed(
    client,
    auth_headers,
    verify_session: AsyncSession,
    *,
    deleted_by: str,
    status: str,
    live: bool,
) -> None:
    headers = auth_headers("user_a")
    tune_id, us_id, list_id, item_id = uid(), uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Revived"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known"),
        change("lists", list_id, T0, name="Set"),
        change("list_items", item_id, T0, list_id=list_id, user_tune_id=us_id),
    )
    deleted_id = us_id if deleted_by == "user_tunes" else tune_id
    await push(client, headers, change(deleted_by, deleted_id, T1, op="delete"))
    user_tune = change("user_tunes", us_id, T2, tune_id=tune_id, status="known")
    item = change("list_items", item_id, T2, list_id=list_id, user_tune_id=us_id)
    user_tune["resent"] = item["resent"] = True

    _, user_tune_result, item_result = await push(
        client, headers, change("tunes", tune_id, T2, title="Revived"), user_tune, item
    )

    assert user_tune_result["status"] == status
    if live:
        assert item_result["status"] == "applied"
    verify_session.expire_all()
    stored_user_tune = await verify_session.get(UserTune, uuid.UUID(us_id))
    stored_item = await verify_session.get(ListItem, uuid.UUID(item_id))
    # A refused revive keeps the delete's stamp, so an edit made after the delete still wins.
    expected_user_tune = (None, T2) if live else (T1, T1)
    assert (stored_user_tune.deleted_at, stored_user_tune.updated_at) == expected_user_tune
    assert (stored_item.deleted_at is None) is live


@pytest.mark.parametrize(
    ("steps", "live"),
    [
        (("remove", "delete tune", "revive"), False),
        (("delete tune", "revive", "remove"), False),
        (("edit", "delete tune", "revive", "remove"), True),
        (("delete tune", "revive", "delete tune again", "remove", "revive again"), False),
        (("delete tune", "revive", "delete tune again", "edit", "remove", "revive again"), True),
    ],
    ids=[
        "removal then tune delete then revival",
        "tune delete then revival then an older removal",
        "edit then tune delete then revival then a removal older than the edit",
        "older removal between a second tune delete and a second revival",
        "removal older than an edit that met the second tune delete",
    ],
)
async def test_a_user_tune_removal_is_judged_against_the_last_write_before_a_re_send(
    client,
    auth_headers,
    verify_session: AsyncSession,
    *,
    steps: tuple[str, ...],
    live: bool,
) -> None:
    headers = auth_headers("user_a")
    tune_id, us_id, list_id, item_id = uid(), uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Revived"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known"),
        change("lists", list_id, T0, name="Set"),
        change("list_items", item_id, T0, list_id=list_id, user_tune_id=us_id),
    )
    revived_at = T2 + timedelta(seconds=10)

    def revival(at: datetime) -> list[dict]:
        user_tune = change("user_tunes", us_id, at, tune_id=tune_id, status="known")
        item = change("list_items", item_id, at, list_id=list_id, user_tune_id=us_id)
        user_tune["resent"] = item["resent"] = True
        return [change("tunes", tune_id, at, title="Retitled"), user_tune, item]

    pushes = {
        "remove": [change("user_tunes", us_id, T1, op="delete")],
        "edit": [
            change(
                "user_tunes", us_id, T1 + timedelta(seconds=5), tune_id=tune_id, status="learning"
            )
        ],
        "delete tune": [change("tunes", tune_id, T2, op="delete")],
        "revive": revival(revived_at),
        "delete tune again": [
            change("tunes", tune_id, revived_at + timedelta(seconds=10), op="delete")
        ],
        "revive again": revival(revived_at + timedelta(seconds=20)),
    }

    for step in steps:
        await push(client, headers, *pushes[step])

    verify_session.expire_all()
    stored_user_tune = await verify_session.get(UserTune, uuid.UUID(us_id))
    stored_item = await verify_session.get(ListItem, uuid.UUID(item_id))
    assert (stored_user_tune.deleted_at is None, stored_item.deleted_at is None) == (live, live)


@pytest.mark.parametrize(
    ("direct_delete_at", "status", "live"),
    [
        (T2 + timedelta(seconds=5), "stale", False),
        (T0 + timedelta(seconds=5), "stale", False),
        (T0, "applied", True),
    ],
    ids=["newer direct delete", "direct delete at the edit's stamp", "older direct delete"],
)
async def test_a_direct_user_tune_delete_after_its_tune_delete_outlasts_a_resend(
    client,
    auth_headers,
    verify_session: AsyncSession,
    *,
    direct_delete_at: datetime,
    status: str,
    live: bool,
) -> None:
    headers = auth_headers("user_a")
    tune_id, us_id = uid(), uid()
    user_tune_edited_at = T0 + timedelta(seconds=5)
    await push(client, headers, change("tunes", tune_id, T0, title="Revived"))
    await push(
        client,
        headers,
        change("user_tunes", us_id, user_tune_edited_at, tune_id=tune_id, status="known"),
    )
    # One device deletes the tune, another revives it, and a third removes the user tune.
    await push(client, headers, change("tunes", tune_id, T1, op="delete"))
    await push(client, headers, change("tunes", tune_id, T2, title="Revived"))
    await push(client, headers, change("user_tunes", us_id, direct_delete_at, op="delete"))
    resent_at = T2 + timedelta(seconds=10)
    user_tune = change("user_tunes", us_id, resent_at, tune_id=tune_id, status="known")
    user_tune["resent"] = True

    [result] = await push(client, headers, user_tune)

    assert result["status"] == status
    verify_session.expire_all()
    stored = await verify_session.get(UserTune, uuid.UUID(us_id))
    assert (stored.deleted_at is None) is live


async def test_a_late_recording_delete_never_moves_a_deleted_recording_stamp_back(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    headers = auth_headers("user_a")
    tune_id, rec_id = uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Reel"),
        recording(rec_id, tune_id=tune_id),
    )
    resent = recording(rec_id, T1, tune_id=tune_id)
    resent["resent"] = True
    await push(client, headers, resent)
    tune_delete = change("tunes", tune_id, T2, op="delete")
    tune_delete["cascaded"] = [{"table": "recordings", "id": rec_id}]
    await push(client, headers, tune_delete)

    await push(
        client, headers, change("recordings", rec_id, T0 + timedelta(seconds=1), op="delete")
    )
    [edited] = await push(client, headers, recording(rec_id, T0 + timedelta(seconds=2)))

    assert edited["status"] == "stale"
    verify_session.expire_all()
    stored = await verify_session.get(Recording, uuid.UUID(rec_id))
    assert (stored.deleted_at, stored.updated_at) == (T2, T1)


async def test_a_list_item_edit_older_than_its_tune_delete_applies_once_the_tune_is_revived(
    client, auth_headers, verify_session: AsyncSession
) -> None:
    headers = auth_headers("user_a")
    tune_id, us_id, list_id, item_id = uid(), uid(), uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Revived"),
        change("user_tunes", us_id, T0, tune_id=tune_id, status="known"),
        change("lists", list_id, T0, name="Set"),
        change("list_items", item_id, T0, list_id=list_id, user_tune_id=us_id, position=0),
    )
    await push(client, headers, change("tunes", tune_id, T1, op="delete"))
    user_tune = change("user_tunes", us_id, T2, tune_id=tune_id, status="known")
    user_tune["resent"] = True
    await push(client, headers, change("tunes", tune_id, T2, title="Revived"), user_tune)

    edited_at = T0 + timedelta(seconds=5)
    [result] = await push(
        client,
        headers,
        change("list_items", item_id, edited_at, list_id=list_id, user_tune_id=us_id, position=1),
    )

    assert result["status"] == "applied"
    verify_session.expire_all()
    stored = await verify_session.get(ListItem, uuid.UUID(item_id))
    assert (stored.deleted_at, stored.updated_at) == (None, edited_at)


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


@pytest.mark.parametrize(
    ("upsert_at", "repeated_delete_at", "names_tune"),
    [
        (T2, None, True),
        (T0 - timedelta(seconds=1), None, False),
        (T2, T2 + timedelta(seconds=10), False),
    ],
    ids=["newer-than-delete", "older-than-delete", "older-than-a-repeated-delete"],
)
async def test_a_user_tune_edit_under_a_deleted_tune_names_it_only_when_newer_than_the_delete(
    client, auth_headers, upsert_at, repeated_delete_at, names_tune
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
    if repeated_delete_at is not None:
        await push(client, headers, change("tunes", tune_id, repeated_delete_at, op="delete"))

    [result] = await push(
        client, headers, change("user_tunes", us_id, upsert_at, tune_id=tune_id, status="learning")
    )

    assert result["status"] == "stale"
    assert result["revivable_tune_id"] == (tune_id if names_tune else None)


@pytest.mark.parametrize(
    ("user_tune_at", "user_tune_delete_at", "deleted_first", "deleted"),
    [
        (T1 + timedelta(seconds=5), T2, False, True),
        (T2, T1 + timedelta(seconds=5), False, False),
        (T0, T2, True, True),
    ],
    ids=[
        "user tune delete in the push applies",
        "user tune delete in the push is stale",
        "user tune deleted by an earlier push",
    ],
)
async def test_only_a_live_user_tune_newer_than_a_tune_delete_keeps_the_tune(
    client,
    auth_headers,
    verify_session: AsyncSession,
    *,
    user_tune_at: datetime,
    user_tune_delete_at: datetime,
    deleted_first: bool,
    deleted: bool,
) -> None:
    headers = auth_headers("user_a")
    tune_id, user_tune_id = uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Gone"),
        change("user_tunes", user_tune_id, user_tune_at, tune_id=tune_id, status="known"),
    )
    # The tune delete is stamped before the user tune delete, as from a device with a slow
    # clock that removes both in one push.
    tune_delete = change("tunes", tune_id, T1, op="delete")
    tune_delete["cascaded"] = [{"table": "user_tunes", "id": user_tune_id}]
    user_tune_delete = change("user_tunes", user_tune_id, user_tune_delete_at, op="delete")

    if deleted_first:
        [user_tune_deleted] = await push(client, headers, user_tune_delete)
        assert user_tune_deleted["status"] == "applied"
        [deleted_tune] = await push(client, headers, tune_delete)
    else:
        deleted_tune, _ = await push(client, headers, tune_delete, user_tune_delete)

    assert deleted_tune["status"] == ("applied" if deleted else "stale")
    verify_session.expire_all()
    tune = await verify_session.get(Tune, uuid.UUID(tune_id))
    user_tune = await verify_session.get(UserTune, uuid.UUID(user_tune_id))
    assert (tune.deleted_at is not None, user_tune.deleted_at is not None) == (deleted, deleted)
    if deleted:
        assert tune.deleted_at == T1


async def test_a_notes_edit_newer_than_a_tune_delete_keeps_the_tune_in_either_push_order(
    client, auth_headers
) -> None:
    headers = auth_headers("user_a")
    revived_at = T2 + timedelta(seconds=10)

    async def setup() -> tuple[str, str, str, str]:
        tune_id, user_tune_id, list_id, item_id = uid(), uid(), uid(), uid()
        await push(
            client,
            headers,
            change("tunes", tune_id, T0, title="Kept"),
            change("user_tunes", user_tune_id, T0, tune_id=tune_id, status="known"),
            change("lists", list_id, T0, name="Set"),
            list_entry(list_id, item_id, user_tune_id, T0),
        )
        return tune_id, user_tune_id, list_id, item_id

    def list_entry(list_id: str, item_id: str, user_tune_id: str, at: datetime) -> dict:
        return change("list_items", item_id, at, list_id=list_id, user_tune_id=user_tune_id)

    def tune_delete(tune_id: str, user_tune_id: str, item_id: str) -> dict:
        delete = change("tunes", tune_id, T1, op="delete")
        delete["cascaded"] = [
            {"table": "user_tunes", "id": user_tune_id},
            {"table": "list_items", "id": item_id},
        ]
        return delete

    def notes_edit(tune_id: str, user_tune_id: str) -> dict:
        return change("user_tunes", user_tune_id, T2, tune_id=tune_id, status="learning")

    edit_first = await setup()
    tune_id, user_tune_id, _, item_id = edit_first
    [edited] = await push(client, headers, notes_edit(tune_id, user_tune_id))
    [deleted] = await push(client, headers, tune_delete(tune_id, user_tune_id, item_id))
    assert (edited["status"], deleted["status"]) == ("applied", "stale")
    assert deleted["row"]["deleted_at"] is None

    delete_first = await setup()
    tune_id, user_tune_id, list_id, item_id = delete_first
    [deleted] = await push(client, headers, tune_delete(tune_id, user_tune_id, item_id))
    [edited] = await push(client, headers, notes_edit(tune_id, user_tune_id))
    assert (deleted["status"], edited["status"]) == ("applied", "stale")
    assert edited["revivable_tune_id"] == tune_id
    [revived] = await push(client, headers, change("tunes", tune_id, revived_at, title="Kept"))
    assert (revived["status"], revived["revived"]) == ("applied", True)
    # The device's revival resends the queued edit unchanged, and the list entry anew.
    [restored, entry] = await push(
        client,
        headers,
        notes_edit(tune_id, user_tune_id),
        list_entry(list_id, item_id, user_tune_id, revived_at),
    )
    assert (restored["status"], entry["status"]) == ("applied", "applied")

    rows = {r["row"]["id"]: r["row"] for r in (await pull(client, headers))["rows"]}

    def content(row_id: str) -> dict:
        ignored = {"id", "tune_id", "list_id", "user_tune_id", "updated_at", "server_seq"}
        return {key: value for key, value in rows[row_id].items() if key not in ignored}

    for kept, restored_row in zip(edit_first, delete_first, strict=True):
        assert content(kept) == content(restored_row)
    assert content(user_tune_id)["deleted_at"] is None
    assert content(user_tune_id)["status"] == "learning"
    assert content(item_id)["deleted_at"] is None


@pytest.mark.parametrize("delete_first", [True, False], ids=["delete first", "edit first"])
async def test_a_tune_delete_refused_by_newer_notes_keeps_the_tune_stamp(
    client, auth_headers, *, delete_first: bool
) -> None:
    headers = auth_headers("user_a")
    tune_id, user_tune_id = uid(), uid()
    edited_at = T0 + timedelta(seconds=5)
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Original"),
        change("user_tunes", user_tune_id, T2, tune_id=tune_id, status="learning"),
    )
    # One device deletes the tune before the notes edit; another retitles it before that.
    tune_delete = {**change("tunes", tune_id, T1, op="delete"), "cascaded": []}
    title_edit = change("tunes", tune_id, edited_at, title="Retitled")
    first, second = (tune_delete, title_edit) if delete_first else (title_edit, tune_delete)

    [first_result] = await push(client, headers, first)
    [second_result] = await push(client, headers, second)

    deleted, edited = (
        (first_result, second_result) if delete_first else (second_result, first_result)
    )
    assert (deleted["status"], edited["status"]) == ("stale", "applied")
    assert datetime.fromisoformat(deleted["row"]["updated_at"]) == (
        T0 if delete_first else edited_at
    )
    [tune] = [r["row"] for r in (await pull(client, headers))["rows"] if r["row"]["id"] == tune_id]
    assert (tune["title"], tune["deleted_at"]) == ("Retitled", None)
    assert datetime.fromisoformat(tune["updated_at"]) == edited_at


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


async def test_push_without_ai_permissions_keeps_them(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    id_ = USER_A_SETTINGS
    await push(
        client,
        headers,
        change("user_settings", id_, T0, ai_photos_allowed=True, ai_text_allowed=True),
    )
    results = await push(client, headers, change("user_settings", id_, T1, audio_quality="high"))
    assert results[0]["status"] == "applied"
    rows = (await pull(client, headers))["rows"]
    stored = [r["row"] for r in rows if r["table"] == "user_settings"]
    assert [(r["ai_photos_allowed"], r["ai_text_allowed"]) for r in stored] == [(True, True)]


@pytest.mark.parametrize(
    ("older", "expected"),
    [
        ({"ai_photos_allowed": False}, (False, True)),
        ({"ai_photos_allowed": False, "ai_text_allowed": False}, (False, False)),
        ({}, (True, True)),
    ],
    ids=["one refused", "both refused", "neither answered"],
)
async def test_an_older_push_still_takes_back_ai_permissions(
    client, auth_headers, older: dict[str, bool], expected: tuple[bool, bool]
) -> None:
    headers = auth_headers("user_a")
    id_ = USER_A_SETTINGS
    await push(
        client,
        headers,
        change("user_settings", id_, T0, ai_photos_allowed=True, ai_text_allowed=True),
        change("user_settings", id_, T2, audio_quality="high"),
    )
    since = (await pull(client, headers))["next_since"]

    older_push = change("user_settings", id_, T1, audio_quality="low", **older)
    results = await push(client, headers, older_push)

    assert results[0]["status"] == "stale"
    answered = results[0]["row"]
    assert (answered["ai_photos_allowed"], answered["ai_text_allowed"]) == expected
    # The newer change of the other setting stays, and the other devices pull the refusal.
    assert answered["audio_quality"] == "high"
    pulled = [r["row"] for r in (await pull(client, headers, since=since))["rows"]]
    answers = [(row["ai_photos_allowed"], row["ai_text_allowed"]) for row in pulled]
    assert answers == ([expected] if older else [])


@pytest.mark.parametrize(
    ("saw", "expected"),
    [("the refusal", True), ("only the yes", False), ("not sent", False)],
)
async def test_a_yes_to_ai_counts_only_from_a_client_that_saw_the_refusal(
    client, auth_headers, saw: str, *, expected: bool
) -> None:
    headers = auth_headers("user_a")
    id_ = USER_A_SETTINGS
    yes = await push(client, headers, change("user_settings", id_, T0, ai_text_allowed=True))
    no = change("user_settings", id_, T1, ai_text_allowed=False)
    refusal = await push(client, headers, no)
    seqs = {
        "only the yes": yes[0]["row"]["server_seq"],
        "the refusal": refusal[0]["row"]["server_seq"],
    }
    later = change("user_settings", id_, T2, audio_quality="high", ai_text_allowed=True)
    if saw in seqs:
        later["base_server_seq"] = seqs[saw]

    results = await push(client, headers, later)

    assert results[0]["status"] == "applied"
    row = results[0]["row"]
    assert (row["audio_quality"], row["ai_text_allowed"]) == ("high", expected)


@pytest.mark.parametrize(
    ("base", "pushed_at", "status", "saw_latest_row"),
    [
        ("no row stored", T2, "applied", True),
        ("latest", T2, "applied", True),
        ("latest", T0, "stale", True),
        ("older", T2, "applied", False),
        ("older", T0, "stale", False),
        ("not sent", T2, "applied", False),
        ("latest", None, "invalid", False),
    ],
)
async def test_a_settings_result_says_if_the_client_held_the_latest_row(
    client,
    auth_headers,
    base: str,
    pushed_at: datetime | None,
    status: str,
    *,
    saw_latest_row: bool,
) -> None:
    headers = auth_headers("user_a")
    id_ = USER_A_SETTINGS
    pushed = change("user_settings", id_, pushed_at or T2, audio_quality="high")
    if pushed_at is None:
        pushed["data"]["audio_quality"] = "unheard of"
    if base != "no row stored":
        older = await push(client, headers, change("user_settings", id_, T0))
        latest = await push(client, headers, change("user_settings", id_, T1))
        seqs = {"older": older, "latest": latest}
        if base in seqs:
            pushed["base_server_seq"] = seqs[base][0]["row"]["server_seq"]

    [result] = await push(client, headers, pushed)

    assert (result["status"], result["saw_latest_row"]) == (status, saw_latest_row)


async def test_an_older_yes_never_restores_ai_permissions(client, auth_headers) -> None:
    headers = auth_headers("user_a")
    id_ = USER_A_SETTINGS
    await push(client, headers, change("user_settings", id_, T1, ai_photos_allowed=False))
    results = await push(client, headers, change("user_settings", id_, T0, ai_photos_allowed=True))
    assert (results[0]["status"], results[0]["row"]["ai_photos_allowed"]) == ("stale", False)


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


async def test_a_push_of_new_rows_reads_their_table_once(client, auth_headers, engine) -> None:
    statements: list[str] = []

    def record(_conn, _cursor, statement: str, *_args) -> None:
        statements.append(" ".join(statement.split()).lower())

    event.listen(engine.sync_engine, "before_cursor_execute", record)
    try:
        results = await push(
            client,
            auth_headers("user_a"),
            *(change("lists", uid(), T0, name=f"L{i}") for i in range(10)),
        )
    finally:
        event.remove(engine.sync_engine, "before_cursor_execute", record)
    assert {r["status"] for r in results} == {"applied"}
    list_reads = [sql for sql in statements if sql.startswith("select") and "from lists" in sql]
    assert len(list_reads) == 1


async def test_a_non_resent_upsert_over_a_deleted_row_reads_no_more_than_over_a_live_one(
    client, auth_headers, engine
) -> None:
    headers = auth_headers("user_a")
    tune_ids = {"live": uid(), "deleted": uid()}
    user_tune_ids = {"live": uid(), "deleted": uid()}
    await push(
        client,
        headers,
        *(change("tunes", tune_id, T0, title=name) for name, tune_id in tune_ids.items()),
        *(
            change("user_tunes", user_tune_ids[name], T0, tune_id=tune_ids[name], status="known")
            for name in tune_ids
        ),
    )
    await push(client, headers, change("user_tunes", user_tune_ids["deleted"], T1, op="delete"))

    async def user_tune_reads(name: str) -> int:
        statements: list[str] = []

        def record(_conn, _cursor, statement: str, *_args) -> None:
            statements.append(" ".join(statement.split()).lower())

        event.listen(engine.sync_engine, "before_cursor_execute", record)
        try:
            [result] = await push(
                client,
                headers,
                change(
                    "user_tunes",
                    user_tune_ids[name],
                    T2,
                    tune_id=tune_ids[name],
                    status="learning",
                ),
            )
        finally:
            event.remove(engine.sync_engine, "before_cursor_execute", record)
        assert result["status"] == "applied"
        return len(
            [sql for sql in statements if sql.startswith("select") and "from user_tunes" in sql]
        )

    assert await user_tune_reads("deleted") == await user_tune_reads("live")


async def test_a_push_reads_revivable_user_tunes_in_one_query(client, auth_headers, engine) -> None:
    headers = auth_headers("user_a")
    tunes = [uid() for _ in range(10)]
    await push(
        client, headers, *(change("tunes", t, T0, title=f"T{i}") for i, t in enumerate(tunes))
    )
    statements: list[str] = []

    def record(_conn, _cursor, statement: str, *_args) -> None:
        statements.append(" ".join(statement.split()).lower())

    event.listen(engine.sync_engine, "before_cursor_execute", record)
    try:
        results = await push(
            client, headers, *(change("tunes", t, T1, title=f"Edited {t}") for t in tunes)
        )
    finally:
        event.remove(engine.sync_engine, "before_cursor_execute", record)
    assert {r["status"] for r in results} == {"applied"}
    user_tune_reads = [
        sql for sql in statements if sql.startswith("select") and "from user_tunes" in sql
    ]
    assert len(user_tune_reads) == 1


@pytest.mark.parametrize(
    ("deleted_at", "upsert_at", "status", "revived"),
    [
        (None, T2, "applied", False),
        (T1, T2, "applied", True),
        (T2, T1, "stale", False),
        (T1, utc_now() + timedelta(days=365), "applied", True),
    ],
    ids=["live", "newer-than-delete", "older-than-delete", "clock-ahead"],
)
async def test_a_tune_upsert_reports_revived_only_when_it_brings_back_a_deleted_tune(
    client, auth_headers, deleted_at, upsert_at, status, revived
) -> None:
    headers = auth_headers("user_a")
    tune_id = uid()
    await push(client, headers, change("tunes", tune_id, T0, title="Original"))
    if deleted_at is not None:
        await push(client, headers, change("tunes", tune_id, deleted_at, op="delete"))

    [result] = await push(client, headers, change("tunes", tune_id, upsert_at, title="Edited"))

    assert result["status"] == status
    assert result["revived"] is revived


@pytest.mark.parametrize(
    ("steps", "tune_edit_at", "revived"),
    [
        ([("tunes", T1, "delete"), ("tunes", T2, "upsert")], T2, True),
        (
            [
                ("tunes", T1, "delete"),
                ("tunes", T2, "upsert"),
                ("user_tunes", T2 + timedelta(seconds=10), "upsert"),
            ],
            T2 + timedelta(seconds=20),
            False,
        ),
        ([("user_tunes", T1, "delete")], T2, False),
        (
            [
                ("tunes", T1, "delete"),
                ("tunes", T2, "upsert"),
                ("user_tunes", T2 + timedelta(seconds=10), "upsert"),
                ("user_tunes", T2 + timedelta(seconds=20), "delete"),
            ],
            T2 + timedelta(seconds=30),
            False,
        ),
        ([("tunes", T1, "delete")], T1, False),
    ],
    ids=[
        "replay-after-tune-delete",
        "user-tune-back",
        "user-tune-deleted-directly",
        "user-tune-deleted-directly-after-coming-back",
        "edit-at-the-delete-stamp-leaves-the-tune-deleted",
    ],
)
async def test_a_tune_upsert_reports_revived_while_the_user_tune_is_deleted_with_the_tune(
    client, auth_headers, steps, tune_edit_at, revived
) -> None:
    headers = auth_headers("user_a")
    tune_id, user_tune_id = uid(), uid()
    await push(
        client,
        headers,
        change("tunes", tune_id, T0, title="Original"),
        change("user_tunes", user_tune_id, T0, tune_id=tune_id, status="known"),
    )
    for table, at, op in steps:
        if op == "delete":
            step = change(table, tune_id if table == "tunes" else user_tune_id, at, op="delete")
        elif table == "tunes":
            step = change("tunes", tune_id, at, title="Edited")
        else:
            step = change("user_tunes", user_tune_id, at, tune_id=tune_id, status="known")
        [stepped] = await push(client, headers, step)
        assert stepped["status"] == "applied"

    [result] = await push(client, headers, change("tunes", tune_id, tune_edit_at, title="Edited"))

    assert result["status"] == "applied"
    assert result["revived"] is revived


class _NameColumns(NamedTuple):
    table: str
    model: type[Recording | Tune | UserTune]
    text: str
    names: str


_NAME_COLUMNS = pytest.mark.parametrize(
    "columns",
    [
        _NameColumns("recordings", Recording, "players", "player_names"),
        _NameColumns("tunes", Tune, "composer", "composer_names"),
        _NameColumns("user_tunes", UserTune, "learned_from", "learned_from_names"),
    ],
    ids=["players", "composer", "learned-from"],
)


class _NameFields(NamedTuple):
    """The name fields one push carries.

    A field left None is left out of the push. `clears_text` pushes the text as null.
    """

    text: str | None = None
    names: list[str] | None = None
    clears_text: bool = False


class _NamePush(NamedTuple):
    """A row's stored names, a later push of them, and what the row holds after it."""

    stored: _NameFields
    pushed: _NameFields
    names: list[str]
    text: str | None


class _NamedRow(NamedTuple):
    """A row with a column of names, and the tune a user tune belongs to."""

    columns: _NameColumns
    tune_id: str
    row_id: str

    def change(self, at: datetime, values: _NameFields) -> dict[str, object]:
        fields: dict[str, str | list[str] | None] = {}
        if values.clears_text:
            fields[self.columns.text] = None
        if values.text is not None:
            fields[self.columns.text] = values.text
        if values.names is not None:
            fields[self.columns.names] = values.names
        if self.columns.table == "recordings":
            return recording(self.row_id, at, **fields)
        if self.columns.table == "tunes":
            return change("tunes", self.tune_id, at, title="Angeline", **fields)
        return change("user_tunes", self.row_id, at, tune_id=self.tune_id, status="known", **fields)

    async def pulled(
        self, client: httpx2.AsyncClient, headers: dict[str, str]
    ) -> tuple[list[str], str | None]:
        [row] = [
            r["row"]
            for r in (await pull(client, headers))["rows"]
            if r["table"] == self.columns.table and r["row"]["id"] == self.row_id
        ]
        return row[self.columns.names], row[self.columns.text]


async def _named_row(
    client: httpx2.AsyncClient, headers: dict[str, str], columns: _NameColumns
) -> _NamedRow:
    tune_id = uid()
    await push(client, headers, change("tunes", tune_id, T0, title="Angeline"))
    return _NamedRow(columns, tune_id, tune_id if columns.table == "tunes" else uid())


@_NAME_COLUMNS
@pytest.mark.parametrize(
    "case",
    [
        _NamePush(
            stored=_NameFields(text="Ed Haley"),
            pushed=_NameFields(names=["Bruce Molsky", "Rayna Gellert"]),
            names=["Bruce Molsky", "Rayna Gellert"],
            text="Bruce Molsky, Rayna Gellert",
        ),
        _NamePush(
            stored=_NameFields(text="Ed Haley"),
            pushed=_NameFields(names=CLIPPED_NAMES),
            names=CLIPPED_NAMES,
            text=CLIPPED_NAMES_TEXT,
        ),
        _NamePush(
            stored=_NameFields(names=["Ed Haley"]),
            pushed=_NameFields(names=[]),
            names=[],
            text=None,
        ),
        _NamePush(
            stored=_NameFields(names=CLIPPED_NAMES),
            pushed=_NameFields(text=CLIPPED_NAMES_TEXT),
            names=CLIPPED_NAMES,
            text=CLIPPED_NAMES_TEXT,
        ),
        _NamePush(
            stored=_NameFields(names=["Bruce Molsky"]),
            pushed=_NameFields(text="Ed Haley & Clark Kessinger"),
            names=["Ed Haley", "Clark Kessinger"],
            text="Ed Haley & Clark Kessinger",
        ),
        _NamePush(
            stored=_NameFields(names=[]),
            pushed=_NameFields(text="Ed Haley", names=[]),
            names=["Ed Haley"],
            text="Ed Haley",
        ),
        _NamePush(
            stored=_NameFields(names=["Bruce Molsky", "Rayna Gellert"]),
            pushed=_NameFields(
                text="Ed Haley & Clark Kessinger", names=["Bruce Molsky", "Rayna Gellert"]
            ),
            names=["Ed Haley", "Clark Kessinger"],
            text="Ed Haley & Clark Kessinger",
        ),
        _NamePush(
            stored=_NameFields(names=["Bruce Molsky"]),
            pushed=_NameFields(text="Ed Haley & Clark Kessinger", names=["Rayna Gellert"]),
            names=["Ed Haley", "Clark Kessinger"],
            text="Ed Haley & Clark Kessinger",
        ),
        _NamePush(
            stored=_NameFields(names=["Bruce Molsky"]),
            pushed=_NameFields(text="Bruce Molsky", names=["Rayna Gellert"]),
            names=["Bruce Molsky"],
            text="Bruce Molsky",
        ),
        _NamePush(
            stored=_NameFields(names=["Ed Haley"]),
            pushed=_NameFields(text="Simon and Garfunkel", names=["Simon and Garfunkel"]),
            names=["Simon and Garfunkel"],
            text="Simon and Garfunkel",
        ),
        _NamePush(
            stored=_NameFields(names=["Simon and Garfunkel"]),
            pushed=_NameFields(text="Simon and Garfunkel", names=["Simon and Garfunkel"]),
            names=["Simon and Garfunkel"],
            text="Simon and Garfunkel",
        ),
        _NamePush(
            stored=_NameFields(names=["Bruce Molsky", "Rayna Gellert"]),
            pushed=_NameFields(clears_text=True, names=["Bruce Molsky", "Rayna Gellert"]),
            names=[],
            text=None,
        ),
    ],
    ids=[
        "names-set-the-text",
        "names-past-the-limit-set-the-names-that-fit",
        "no-names-clear-the-text",
        "older-push-of-the-same-text-keeps-the-names",
        "older-push-of-new-text-splits-it",
        "older-push-of-new-text-beside-an-echoed-empty-list-splits-it",
        "older-push-of-new-text-beside-the-echoed-list-splits-it",
        "older-push-of-new-text-beside-a-stale-echoed-list-splits-it",
        "older-push-of-the-stored-text-beside-a-stale-list-keeps-the-names",
        "new-names-beside-the-text-they-make-keep-the-names",
        "push-of-the-stored-text-and-list-keeps-them",
        "older-push-clearing-the-text-beside-the-echoed-list-clears-the-names",
    ],
)
async def test_a_push_keeps_name_text_and_list_in_step(
    client, auth_headers, columns: _NameColumns, case: _NamePush
) -> None:
    headers = auth_headers("user_a")
    row = await _named_row(client, headers, columns)
    await push(client, headers, row.change(T1, case.stored))
    await push(client, headers, row.change(T2, case.pushed))

    assert await row.pulled(client, headers) == (case.names, case.text)


@_NAME_COLUMNS
async def test_a_push_of_the_text_its_unchanged_list_makes_keeps_the_list(
    client, auth_headers, verify_session: AsyncSession, columns: _NameColumns
) -> None:
    headers = auth_headers("user_a")
    row = await _named_row(client, headers, columns)
    names = ["Simon and Garfunkel"]
    await push(client, headers, row.change(T1, _NameFields(names=names)))
    # Text written before lists existed, which no longer matches the list.
    await verify_session.execute(
        update(columns.model)
        .where(columns.model.id == uuid.UUID(row.row_id))
        .values({columns.text: "Paul Simon"})
    )
    await verify_session.commit()

    await push(
        client, headers, row.change(T2, _NameFields(text="Simon and Garfunkel", names=names))
    )

    assert await row.pulled(client, headers) == (names, "Simon and Garfunkel")
