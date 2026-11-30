"""Every device ends with the server's rows and history once all of them push and pull."""

from __future__ import annotations

import uuid
from dataclasses import dataclass
from datetime import timedelta
from typing import Any

import pytest
from hypothesis import event, example, given
from hypothesis import strategies as st

from crosstune.sync.tables import TABLES
from tests import helpers
from tests.helpers import settings_uid
from tests.sync_devices import (
    DeviceClock,
    IdFactory,
    RowKey,
    SimulatedDevice,
    assert_devices_match_server,
    assert_events_match_server,
    comparable,
    server_events,
    server_rows,
)
from tests.sync_scenarios import (
    Edit,
    OfflineMerge,
    Pull,
    Push,
    Step,
    SyncLog,
    Tick,
    device_skews,
    offline_merges,
    rows_changed_structurally_on_many_devices,
    rows_raced_by_delete_and_newer_edit,
    run_offline_edits,
    run_scenario,
    scenarios,
    settle,
    shared_edits,
    shared_rows,
    split_parents_reached_by_tune_delete,
)

pytestmark = pytest.mark.anyio

DEVICE_NAMES = ("a", "b", "c")
NO_SKEW = (timedelta(0),) * len(DEVICE_NAMES)

# Both devices edit one tune offline and the later edit is pushed first; both must agree after.
OFFLINE_CONFLICT: list[Step] = [
    Edit(device=0, action="create_tune", pick=0, value=0),
    Push(device=0),
    Pull(device=1),
    Tick(seconds=10),
    Edit(device=0, action="edit_tune", pick=0, value=0),
    Tick(seconds=10),
    Edit(device=1, action="edit_tune", pick=0, value=1),
    Push(device=1),
    Push(device=0),
    Pull(device=0),
    Pull(device=1),
]

# Device b plays a recording offline while device a deletes its tune, and a's delete reaches
# the server first; the play must still be stored once.
PLAY_UNDER_DELETED_TUNE: list[Step] = [
    Edit(device=0, action="create_tune", pick=0, value=0),
    Edit(device=0, action="create_recording", pick=0, value=0),
    Push(device=0),
    Pull(device=1),
    Tick(seconds=10),
    Edit(device=1, action="play", pick=0, value=0),
    Tick(seconds=10),
    Edit(device=0, action="delete_tune", pick=0, value=0),
    Push(device=0),
    Push(device=1),
]

# Device a moves the shared recording to the second tune and pushes, then device b deletes the
# first tune offline, tombstoning the recording and its loop. The server's cascade misses both,
# so b gets them back only because its delete names them.
MOVE_UNDER_DELETED_PARENT: list[Step] = [
    *shared_rows(len(DEVICE_NAMES)),
    Edit(device=0, action="refile_recording", pick=0, value=1),
    Push(device=0),
    Edit(device=1, action="delete_tune", pick=0, value=0),
]

# Device b deletes the first tune offline, tombstoning its dependents. Device a edits the tune
# later and pushes, so b's pull brings it back live with the delete still queued. b then edits
# the tune, which replaces the delete; the edit must keep naming the dependents, or b keeps
# them deleted while the server never deleted them.
EDIT_REPLACES_QUEUED_DELETE: list[Step] = [
    *shared_rows(len(DEVICE_NAMES)),
    Edit(device=1, action="delete_tune", pick=0, value=0),
    Tick(seconds=10),
    Edit(device=0, action="edit_tune", pick=0, value=2),
    Push(device=0),
    Pull(device=1),
    Edit(device=1, action="edit_tune", pick=0, value=3),
]

# A row deleted before its first push never reaches the server; both devices must still agree.
DELETE_BEFORE_FIRST_PUSH: list[Step] = [
    Edit(device=0, action="create_tune", pick=0, value=0),
    Tick(seconds=10),
    Edit(device=0, action="delete_tune", pick=0, value=0),
    Push(device=0),
    Pull(device=0),
    Pull(device=1),
]

# Device a splits the shared trimmed recording and pushes. Device b, which has not pulled the
# split, moves the trim's start and pushes the end it holds, past the first cut. The server
# keeps the split and holds the parent's trim to its first piece, so both devices end with it.
TRIM_AFTER_SPLIT: list[Step] = [
    *shared_rows(len(DEVICE_NAMES)),
    Edit(device=0, action="split_recording", pick=1, value=0),
    Push(device=0),
    Tick(seconds=10),
    Edit(device=1, action="trim_recording", pick=1, value=6),
    Push(device=1),
]


@dataclass(frozen=True)
class _Account:
    """A new account and one simulated device per name in `DEVICE_NAMES`, sharing one id factory."""

    account: str
    headers: dict[str, str]
    ids: IdFactory
    devices: list[SimulatedDevice]


def _new_account(auth_headers, skews: tuple[timedelta, ...]) -> _Account:
    """Return a new account and its devices, one per skew, so runs never share rows."""
    account = f"sync-{uuid.uuid4().hex}"
    ids = IdFactory(uuid.uuid4())
    devices = [
        SimulatedDevice(name, DeviceClock(skew), ids, settings_id=settings_uid(account))
        for name, skew in zip(DEVICE_NAMES, skews, strict=True)
    ]
    return _Account(account=account, headers=auth_headers(account), ids=ids, devices=devices)


@given(
    skews=device_skews(len(DEVICE_NAMES)),
    steps=scenarios(device_count=len(DEVICE_NAMES), max_steps=40),
)
@example(skews=NO_SKEW, steps=OFFLINE_CONFLICT)
@example(skews=NO_SKEW, steps=DELETE_BEFORE_FIRST_PUSH)
@example(skews=NO_SKEW, steps=PLAY_UNDER_DELETED_TUNE)
@example(skews=NO_SKEW, steps=MOVE_UNDER_DELETED_PARENT)
@example(skews=NO_SKEW, steps=EDIT_REPLACES_QUEUED_DELETE)
@example(skews=NO_SKEW, steps=TRIM_AFTER_SPLIT)
async def test_devices_agree_after_sync(
    client, auth_headers, skews: tuple[timedelta, ...], steps: list[Step]
) -> None:
    run = _new_account(auth_headers, skews)
    devices, headers = run.devices, run.headers
    log = SyncLog()

    await run_scenario(steps, devices, client, headers, log)
    await settle(devices, client, headers, log)
    assert_devices_match_server(devices, await server_rows(client, headers))
    events = await server_events(client, headers)
    assert_events_match_server(devices, events)

    # A replayed change that was applied or stale changes no row's content. A replayed stale
    # delete may resend a row's children, so only server_seq may move. A replayed event is
    # stored once already, so it changes nothing, server_seq included.
    since = max(device.since for device in devices)
    for batch in log.replayable:
        if batch:
            await helpers.push(client, headers, *batch)
    while True:
        page = await helpers.pull(client=client, headers=headers, since=since)
        for entry in page["rows"]:
            key = (entry["table"], entry["row"]["id"])
            replayed = _without_server_seq(entry["row"])
            for device in devices:
                held = _without_server_seq(device.rows.get(key, {}))
                assert held == replayed, (
                    f"replay changed row {key}: device {device.name} has {held!r},"
                    f" the server now has {replayed!r}"
                )
        since = page["next_since"]
        if not page["has_more"]:
            break
    assert await server_events(client, headers) == events, "replay changed the stored history"


# A loop is cut to the room left by the loops that reached the server before it, so its span
# depends on arrival order.
ORDER_DEPENDENT_TABLES = frozenset({"recording_loops"})

# Device a deletes a shared tune, and device b retitles it later. Pushed delete first, the edit
# revives the tune but its user tune stays deleted; pushed edit first, the delete is stale and
# nothing is deleted. The property skips the user tune and compares the rest.
DELETE_THEN_NEWER_EDIT = OfflineMerge(
    shared=[
        Edit(device=0, action="create_tune", pick=0, value=0),
        Edit(device=0, action="create_user_tune", pick=0, value=0),
    ],
    offline=[
        Edit(device=0, action="delete_tune", pick=0, value=0),
        Edit(device=1, action="edit_tune", pick=0, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device a files a new recording under a shared tune, and device b, which holds nothing under
# the tune, deletes it later. b's delete names no rows, so the server keeps the recording,
# unfiled, in either order.
RECORDING_UNDER_TUNE_DELETED_ELSEWHERE = OfflineMerge(
    shared=[Edit(device=0, action="create_tune", pick=0, value=0)],
    offline=[
        Edit(device=0, action="create_recording", pick=0, value=0),
        Edit(device=1, action="delete_tune", pick=0, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device a deletes a shared tune, b retitles it later, and c adds a link to it later still. Pushed
# a, b, c, the tune is back when the link arrives, which lands. Pushed a, c, b, the link meets a
# deleted tune and is refused. The property skips the tune's dependents and compares the rest.
CHILD_OF_A_REVIVED_TUNE = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=0, value=0),
        Edit(device=1, action="edit_tune", pick=0, value=0),
        Edit(device=2, action="create_link", pick=0, value=0),
    ],
    orders=((0, 1, 2), (0, 2, 1)),
)

# Device c moves the shared recording to the second tune, a trims it while it is still under the
# first, and b deletes the first tune. Pushed a, b, c, the recording ends deleted. Pushed b, c, a,
# c's move revives it under the second tune before a's trim arrives. All three change the moved
# recording, so the property skips it.
THREE_DEVICES_CHANGE_ONE_ROW = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=2, action="refile_recording", pick=0, value=1),
        Edit(device=0, action="trim_recording", pick=0, value=1),
        Edit(device=1, action="delete_tune", pick=0, value=0),
    ],
    orders=((0, 1, 2), (1, 2, 0)),
)

# Devices b and c each split the shared trimmed recording, and a, which pulled neither split,
# trims it later. a's newer trim lands first in both orders, so both splits arrive stale, and
# the parent keeps whichever arrives first while the other's piece fails. All three change the
# split recording, so the property skips it and its pieces.
THREE_DEVICES_SPLIT_ONE_ROW = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=1, action="split_recording", pick=1, value=0),
        Edit(device=2, action="split_recording", pick=1, value=0),
        Edit(device=0, action="trim_recording", pick=1, value=1),
    ],
    orders=((0, 1, 2), (0, 2, 1)),
)

# Device a deletes both shared tunes, cascading to the second tune's recording; b deletes that
# recording; c deletes the first tune and then trims the recording, still under the second.
# c's trim is the newest write, so it decides the recording in either order: a tune delete
# unfiles a recording edited after it, and a newer edit beats the delete that reached it.
THREE_DEVICES_DELETE_AND_EDIT_ONE_ROW = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=0, value=0),
        Edit(device=0, action="delete_tune", pick=0, value=0),
        Edit(device=1, action="delete_recording", pick=1, value=0),
        Edit(device=2, action="delete_tune", pick=0, value=0),
        Edit(device=2, action="trim_recording", pick=0, value=1),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device a splits the shared trimmed recording, and device b, which has not pulled the split,
# later moves the trim's start, keeping the end it holds past the first cut. The split always
# lands, so the parent's split and trim do not depend on which push arrives first.
TRIM_OF_AN_UNPULLED_SPLIT = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="split_recording", pick=1, value=0),
        Edit(device=1, action="trim_recording", pick=1, value=6),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device b deletes the second tune, and device c splits its recording, never uploaded, later.
# Pushed b, c, the cascade removes the recording and the split does not bring it back, since
# there is no audio to cut. Pushed c, b, the split lands first and the tune delete unfiles the
# parent its waiting piece plays from. The property skips the parent and its piece.
SPLIT_OF_UNUPLOADED_RECORDING_UNDER_DELETED_TUNE = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=1, action="delete_tune", pick=1, value=0),
        Edit(device=2, action="split_recording", pick=1, value=0),
    ],
    orders=((0, 1, 2), (0, 2, 1)),
)

# Device b deletes the first tune, and c splits the shared trimmed recording and then its own
# piece. Then b splits its recording at pick 0, which is now the trimmed recording, since b
# deleted the first tune's. A piece waiting for its cut cannot be split, as the clients' Split
# is unavailable then, so c's second split does nothing.
SPLIT_OF_A_WAITING_PIECE = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=1, action="delete_tune", pick=0, value=0),
        Edit(device=2, action="split_recording", pick=1, value=0),
        Edit(device=2, action="split_recording", pick=2, value=0),
        Edit(device=1, action="split_recording", pick=0, value=0),
    ],
    orders=((0, 1, 2), (0, 2, 1)),
)

ComparableRows = dict[tuple[str, str], dict[str, Any]]


@dataclass(frozen=True)
class MergeResults:
    """The live server rows after each push order, and the rows the comparison skips."""

    first: ComparableRows
    second: ComparableRows
    raced_dependents: frozenset[tuple[str, str]]
    structural_on_many_devices: frozenset[tuple[str, str]]
    unuploaded_split_parents: frozenset[tuple[str, str]]


async def _merge_in_both_orders(client, auth_headers, merge: OfflineMerge) -> MergeResults:
    """Run `merge` once per push order, each on a new account, and check that devices agree."""
    first_order, second_order = merge.orders
    run, log, shared = await _edit_offline(client, auth_headers, merge)
    # Both runs queue the same changes under the same names, so the first run's queues serve
    # both.
    raced = rows_raced_by_delete_and_newer_edit(run.devices, merge.orders)
    structural_on_many_devices = rows_changed_structurally_on_many_devices(run.devices, shared)
    split_under_deleted_tune = split_parents_reached_by_tune_delete(run.devices, shared)
    first = await _settled_rows(client, run, log, first_order)
    run, log, _ = await _edit_offline(client, auth_headers, merge)
    second = await _settled_rows(client, run, log, second_order)
    unuploaded = frozenset(
        key
        for key in split_under_deleted_tune
        if any(rows.get(key, {}).get("state") == "pending_upload" for rows in (first, second))
    )
    return MergeResults(
        first=first,
        second=second,
        raced_dependents=_dependents(roots=raced, states=(first, second)),
        structural_on_many_devices=structural_on_many_devices,
        unuploaded_split_parents=unuploaded | _dependents(roots=unuploaded, states=(first, second)),
    )


async def _edit_offline(
    client, auth_headers, merge: OfflineMerge
) -> tuple[_Account, SyncLog, dict[RowKey, dict[str, Any]]]:
    """Make `merge`'s shared and offline edits on a new account, leaving the offline ones queued."""
    run = _new_account(auth_headers, NO_SKEW)
    log = SyncLog()
    shared = await run_offline_edits(merge, run.devices, client, run.headers, log)
    return run, log, shared


async def _settled_rows(
    client, run: _Account, log: SyncLog, order: tuple[int, ...]
) -> ComparableRows:
    """Push every device in `order`, check that devices agree, and return the rows to compare."""
    await settle([run.devices[index] for index in order], client, run.headers, log)
    server = await server_rows(client, run.headers)
    assert_devices_match_server(run.devices, server)
    return {
        key: row
        for key, row in comparable(server, run.ids, run.account).items()
        # A table no push writes, such as entitlements, holds only the server's own rows,
        # stamped by its clock, which push order never touches.
        if TABLES[key[0]].pushable and key[0] not in ORDER_DEPENDENT_TABLES
    }


def _dependents(
    roots: frozenset[tuple[str, str]], states: tuple[ComparableRows, ...]
) -> frozenset[tuple[str, str]]:
    """Return every row that names a root through a parent column in any state, transitively.

    Each state is searched on its own, since one row can name a root in one state only.
    """
    found: set[tuple[str, str]] = set()
    parents = set(roots)
    while True:
        added = {
            key
            for rows in states
            for key, row in rows.items()
            if key not in found
            and any(
                (parent_table, name) in parents
                for column, parent_table in TABLES[key[0]].parents
                for name in _names(row.get(column))
            )
        }
        if not added:
            return frozenset(found)
        found |= added
        parents |= added


def _names(value: Any) -> list[Any]:
    return value if isinstance(value, list) else [value]


def _differing(first: ComparableRows, second: ComparableRows) -> list[tuple[str, str]]:
    return sorted(key for key in first.keys() | second.keys() if first.get(key) != second.get(key))


@given(merge=offline_merges(device_count=len(DEVICE_NAMES), max_steps=30))
@example(merge=DELETE_THEN_NEWER_EDIT)
@example(merge=RECORDING_UNDER_TUNE_DELETED_ELSEWHERE)
@example(merge=CHILD_OF_A_REVIVED_TUNE)
@example(merge=THREE_DEVICES_CHANGE_ONE_ROW)
@example(merge=THREE_DEVICES_SPLIT_ONE_ROW)
@example(merge=THREE_DEVICES_DELETE_AND_EDIT_ONE_ROW)
@example(merge=SPLIT_OF_A_WAITING_PIECE)
@example(merge=TRIM_OF_AN_UNPULLED_SPLIT)
@example(merge=SPLIT_OF_UNUPLOADED_RECORDING_UNDER_DELETED_TUNE)
async def test_offline_edits_merge_the_same_in_any_push_order(
    client, auth_headers, merge: OfflineMerge
) -> None:
    results = await _merge_in_both_orders(client, auth_headers, merge)
    # A row a newer edit brings back after its delete keeps its cascaded dependents deleted,
    # and a child pushed while it was deleted is refused, so which dependents survive depends
    # on arrival order. Devices still agree.
    _count_skips("a raced row's dependents", results.raced_dependents)
    # Three devices writing one row offline, one of them moving, splitting, or deleting it, or
    # deleting a recording or loop by cascade, leave a result that depends on which writes each
    # later one is judged against. A known gap, which the agreement property still covers.
    _count_skips("rows three devices changed, one structurally", results.structural_on_many_devices)
    # A split parent still waiting for its first upload has no audio to cut, so a split that
    # arrives after its tune's cascade does not bring it back, while one that arrives first
    # keeps it. A known gap, which the agreement property still covers.
    _count_skips(
        "never-uploaded split parents a tune delete reached", results.unuploaded_split_parents
    )
    skipped = (
        results.raced_dependents
        | results.structural_on_many_devices
        | results.unuploaded_split_parents
    )
    differing = [key for key in _differing(results.first, results.second) if key not in skipped]
    assert not differing, "\n".join(
        f"{key}: order {merge.orders[0]} gives {results.first.get(key)!r},"
        f" order {merge.orders[1]} gives {results.second.get(key)!r}"
        for key in differing
    )


def _count_skips(reason: str, skipped: frozenset[tuple[str, str]]) -> None:
    if skipped:
        event(f"order comparison skips {reason}")
        for table in sorted({table for table, _ in skipped}):
            event(f"order comparison skips {reason}: {table}")


# Each fails once the server merges its case the same in every push order, so the order
# property's exemption for it can be dropped.
@pytest.mark.parametrize(
    ("merge", "exemption", "skipped_rows"),
    [
        pytest.param(
            DELETE_THEN_NEWER_EDIT,
            "raced_dependents",
            "the tune's dependents",
            id="delete-before-newer-edit",
        ),
        pytest.param(
            THREE_DEVICES_CHANGE_ONE_ROW,
            "structural_on_many_devices",
            "the moved recording",
            id="three-devices-move",
        ),
        pytest.param(
            THREE_DEVICES_SPLIT_ONE_ROW,
            "structural_on_many_devices",
            "the split recording and its pieces",
            id="three-devices-split",
        ),
        pytest.param(
            SPLIT_OF_UNUPLOADED_RECORDING_UNDER_DELETED_TUNE,
            "unuploaded_split_parents",
            "the split parent and its piece",
            id="split-of-unuploaded-recording",
        ),
    ],
)
# Through Hypothesis, since the sync log names conflicts as Hypothesis events.
@given(data=st.data())
async def test_order_exemption_still_needed(
    client,
    auth_headers,
    merge: OfflineMerge,
    exemption: str,
    skipped_rows: str,
    data: st.DataObject,
) -> None:
    results = await _merge_in_both_orders(client, auth_headers, data.draw(st.just(merge)))
    skipped: frozenset[tuple[str, str]] = getattr(results, exemption)
    assert skipped, f"expected the exemption to skip {skipped_rows}"
    differing = _differing(results.first, results.second)
    assert differing, "both orders now leave the same rows, so the exemption is no longer needed"
    assert set(differing) <= skipped, f"rows outside the exemption differ: {differing}"


def _without_server_seq(row: dict[str, Any]) -> dict[str, Any]:
    return {name: value for name, value in row.items() if name != "server_seq"}
