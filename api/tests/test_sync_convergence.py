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
    Sync,
    SyncLog,
    Tick,
    device_skews,
    offline_merges,
    rows_a_resend_brings_back_after_a_direct_delete,
    rows_a_revival_resend_overwrites,
    rows_raced_by_delete_and_newer_edit,
    run_offline_edits,
    run_scenario,
    scenarios,
    settle,
    shared_edits,
    shared_rows,
    split_parents_raced_on_many_devices,
    tunes_a_bring_back_keeps_after_a_direct_user_tune_delete,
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
# first tune offline, which unfiles its copy of the recording. The server keeps the recording
# under the second tune, which b's next pull brings back.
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

# Device c edits the second tune, and a deletes it later; c then edits the tune's user tune later
# still, and pushes both in one batch. The tune edit comes back stale with the tune deleted, and
# the user tune edit names the tune as one c can bring back. c queues its own copy of the tune
# before it stores the tombstone, so the next push brings the tune back with c's content.
REVIVABLE_USER_TUNE_BESIDE_A_STALE_TUNE: list[Step] = [
    *shared_rows(len(DEVICE_NAMES)),
    Edit(device=2, action="edit_tune", pick=1, value=0),
    Tick(seconds=1),
    Edit(device=0, action="delete_tune", pick=1, value=0),
    Edit(device=2, action="set_status", pick=1, value=0),
    Push(device=0),
    Push(device=2),
]

# Device a deletes the second tune, then pulls before it pushes: the pull stores the tune's user
# tune live again, as the tune's queued delete names it but holds no change of its own. a then
# edits that user tune, so the edit comes back stale and names the tune a deleted. The bring-back
# is ignored, since a's own delete is the newer change, and the edit settles as stale.
EDIT_UNDER_A_LOCALLY_DELETED_TUNE: list[Step] = [
    *shared_rows(len(DEVICE_NAMES)),
    Edit(device=0, action="delete_tune", pick=1, value=0),
    Pull(device=0),
    Push(device=0),
    Edit(device=0, action="set_status", pick=1, value=0),
    Push(device=0),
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

# Devices a and b both edit a shared user tune, and b, whose clock runs 1 ms behind, then deletes
# the tune at a's stamp. b's user tune delete ties with the row the tune delete already removed,
# and still counts as the musician's own, so a's later revival of the tune leaves it deleted and
# a replay changes nothing.
USER_TUNE_DELETE_AT_THE_STORED_STAMP: list[Step] = [
    Edit(device=0, action="create_tune", pick=0, value=0),
    Edit(device=0, action="create_user_tune", pick=0, value=0),
    Push(device=0),
    Pull(device=1),
    Edit(device=1, action="set_status", pick=0, value=0),
    Edit(device=0, action="set_status", pick=0, value=0),
    Edit(device=1, action="delete_tune_with_recordings", pick=0, value=0),
    Sync(device=0),
    Sync(device=1),
    Edit(device=0, action="edit_tune", pick=0, value=0),
]

# Device b deletes a tune. Device a, with a later edit of the tune queued, pulls the delete and
# keeps the tune's rows, then deletes the user tune itself, and its list entry with it. Both sides
# hold the entry deleted, each at its own stamp.
DELETE_OF_A_KEPT_USER_TUNE: list[Step] = [
    Edit(device=0, action="create_tune", pick=0, value=0),
    Edit(device=0, action="create_user_tune", pick=0, value=0),
    Edit(device=0, action="create_list", pick=0, value=0),
    Edit(device=0, action="add_to_list", pick=0, value=0),
    Push(device=0),
    Pull(device=1),
    Edit(device=1, action="delete_tune_with_recordings", pick=0, value=0),
    Sync(device=1),
    Edit(device=0, action="edit_tune", pick=0, value=0),
    Pull(device=0),
    Edit(device=0, action="delete_user_tune", pick=0, value=0),
]


@dataclass(frozen=True)
class _Account:
    """A new account and one simulated device per name in `DEVICE_NAMES`, sharing one id factory."""

    account: str
    headers: dict[str, str]
    ids: IdFactory
    devices: list[SimulatedDevice]


async def _new_account(premium_headers, skews: tuple[timedelta, ...]) -> _Account:
    """Return a new account and its devices, one per skew, so runs never share rows."""
    account = f"sync-{uuid.uuid4().hex}"
    ids = IdFactory(uuid.uuid4())
    devices = [
        SimulatedDevice(name, DeviceClock(skew), ids, settings_id=settings_uid(account))
        for name, skew in zip(DEVICE_NAMES, skews, strict=True)
    ]
    return _Account(
        account=account, headers=await premium_headers(account), ids=ids, devices=devices
    )


@pytest.mark.slow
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
@example(
    skews=(timedelta(0), timedelta(0), timedelta(milliseconds=1)),
    steps=REVIVABLE_USER_TUNE_BESIDE_A_STALE_TUNE,
)
@example(skews=NO_SKEW, steps=EDIT_UNDER_A_LOCALLY_DELETED_TUNE)
@example(
    skews=(timedelta(0), timedelta(milliseconds=-1), timedelta(0)),
    steps=USER_TUNE_DELETE_AT_THE_STORED_STAMP,
)
@example(skews=NO_SKEW, steps=DELETE_OF_A_KEPT_USER_TUNE)
async def test_devices_agree_after_sync(
    client, premium_headers, skews: tuple[timedelta, ...], steps: list[Step]
) -> None:
    run = await _new_account(premium_headers, skews)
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


# Device c deletes the first tune. Device a edits it later and pulls the delete, so a holds the
# tune. Device b, which never pulled the delete, edits the tune later still and brings it back,
# with its rows. a's edit then comes back stale, with the tune live.
HELD_TUNE_BACK_ON_A_STALE_RESULT: list[Step] = [
    *shared_rows(len(DEVICE_NAMES)),
    Tick(seconds=10),
    Edit(device=2, action="delete_tune", pick=0, value=0),
    Push(device=2),
    Tick(seconds=10),
    Edit(device=0, action="edit_tune", pick=0, value=0),
    Pull(device=0),
    Tick(seconds=10),
    Edit(device=1, action="edit_tune", pick=0, value=1),
    Push(device=1),
    Push(device=1),
    Tick(seconds=10),
    Push(device=0),
]


# Through Hypothesis, since the sync log names conflicts as Hypothesis events.
@given(data=st.data())
async def test_held_tune_back_on_a_stale_result_sends_its_rows_again(
    client, premium_headers, data: st.DataObject
) -> None:
    run = await _new_account(premium_headers, NO_SKEW)
    device = run.devices[0]
    log = SyncLog()

    steps = data.draw(st.just(HELD_TUNE_BACK_ON_A_STALE_RESULT))
    await run_scenario(steps[:-1], run.devices, client, run.headers, log)
    tune = device.live("tunes")[0]
    assert tune in device.revival_holds
    await run_scenario(steps[-1:], run.devices, client, run.headers, log)

    assert tune not in device.revival_holds
    queued = {
        (change["table"], run.ids.logical(change["id"]))
        for change in device.outbox.values()
        if change.get("resent")
    }
    assert queued == {
        ("user_tunes", "a:3"),
        ("list_items", "a:6"),
        ("recording_links", "a:8"),
        ("recordings", "a:9"),
    }
    await settle(run.devices, client, run.headers, log)
    assert_devices_match_server(run.devices, await server_rows(client, run.headers))


# A loop is cut to the room left by the loops that reached the server before it, so its span
# depends on arrival order.
ORDER_DEPENDENT_TABLES = frozenset({"recording_loops"})

# Device a deletes a shared tune, and device b retitles it later. Pushed delete first, the edit
# revives the tune and b sends its rows again; pushed edit first, the delete is stale and
# nothing is deleted. Both orders leave the same rows.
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
# deleted tune and is refused, and b's revival never sends it, since b never held it. The
# property skips the link and compares the rest.
CHILD_OF_A_REVIVED_TUNE = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=0, value=0),
        Edit(device=1, action="edit_tune", pick=0, value=0),
        Edit(device=2, action="create_link", pick=0, value=0),
    ],
    orders=((0, 1, 2), (0, 2, 1)),
)

# Device a deletes the second tune, b retitles it later, and c deletes it later still. Pushed a,
# b, c, b's edit brings the tune back and b sends its rows again, but c's newer delete lands
# before them. The resent user tune meets that delete and starts no second revival, so the
# tune ends deleted, as it does pushed a, c, b, where b's older edit is simply stale.
REVIVAL_BETWEEN_TWO_DELETES = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=1, value=0),
        Edit(device=1, action="edit_tune", pick=1, value=0),
        Edit(device=2, action="delete_tune", pick=1, value=0),
    ],
    orders=((0, 1, 2), (0, 2, 1)),
)

# As REVIVAL_BETWEEN_TWO_DELETES, but c deletes the tune with its recordings. Pushed a, b, c,
# b's resent copy of the recording arrives after c's delete of it and is newer, but a resend
# never brings back a deleted recording, so it ends deleted in both orders.
RESEND_AFTER_A_NEWER_RECORDING_DELETE = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=1, value=0),
        Edit(device=1, action="edit_tune", pick=1, value=0),
        Edit(device=2, action="delete_tune_with_recordings", pick=1, value=0),
    ],
    orders=((0, 1, 2), (0, 2, 1)),
)

# As REVIVAL_BETWEEN_TWO_DELETES, but c deletes the tune's user tune directly. b's resent user
# tune arrives after c's delete of it and is newer, but a resend never brings back a user tune
# deleted on its own, and its list entry stays refused, so both end deleted in both orders.
RESEND_AFTER_A_NEWER_USER_TUNE_DELETE = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=1, value=0),
        Edit(device=1, action="edit_tune", pick=1, value=0),
        Edit(device=2, action="delete_user_tune", pick=1, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device a deletes the second tune, b edits its user tune later, and c deletes the tune later
# still. Pushed a, b, c, b's edit can bring the tune back, and b queues the tune stamped with its
# edit's time, which c's newer delete beats. Both orders end with the tune deleted.
BRING_BACK_BEFORE_A_NEWER_DELETE = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=1, value=0),
        Edit(device=1, action="set_status", pick=1, value=0),
        Edit(device=2, action="delete_tune", pick=1, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device a deletes the first tune; b edits its user tune later and then records under the tune.
# Pushed a first, b's push returns the tune's revival offer and the new recording unfiled by
# the delete. b keeps the recording under the tune it is bringing back, and its re-send files
# it there, as pushed b first. Both orders end with the recording under the tune.
NEW_RECORDING_BESIDE_A_BRING_BACK = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=0, value=0),
        Edit(device=1, action="set_status", pick=0, value=0),
        Edit(device=1, action="create_recording", pick=0, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device a deletes the first tune's user tune and records under the tune, b deletes the tune
# later, c retitles it later still, and a then adds a new user tune for it, which the server
# refuses, since the account still holds the deleted one, so a never brings the tune back.
# Pushed a, b, c, b's delete unfiles a's recording, and c's revival does not send it again.
# Pushed b, c, a, the tune is back when a's recording arrives, which files it. The property
# skips the recording.
NEW_RECORDING_BESIDE_A_REFUSED_USER_TUNE = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_user_tune", pick=0, value=0),
        Edit(device=0, action="create_recording", pick=0, value=0),
        Edit(device=1, action="delete_tune", pick=0, value=0),
        Edit(device=2, action="edit_tune", pick=0, value=0),
        Edit(device=0, action="create_user_tune", pick=0, value=0),
    ],
    orders=((0, 1, 2), (1, 2, 0)),
)

# Device a deletes the second tune, b edits its user tune later, and c deletes that user tune
# directly later still. Pushed a, b, c, b's edit brings the tune back with a tune row stamped at
# the edit's time, which outlasts c's delete of the user tune. Pushed b, c, a, c's delete leaves
# no live user tune to protect the tune, so a's older delete applies. The property skips the
# tune and its rows.
BRING_BACK_THEN_DIRECT_USER_TUNE_DELETE = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=1, value=0),
        Edit(device=1, action="set_status", pick=1, value=0),
        Edit(device=2, action="delete_user_tune", pick=1, value=0),
    ],
    orders=((0, 1, 2), (1, 2, 0)),
)

# Device a deletes the first tune, c deletes its link later, and b retitles the tune later
# still. Pushed a, b, c, b's resent link, stamped at the retitle, is newer than c's delete and
# brings it back. Pushed b, a, c, a's delete is stale, nothing is sent again, and c's delete
# stands. The property skips the link.
RESEND_AFTER_A_DIRECT_LINK_DELETE = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=0, value=0),
        Edit(device=2, action="delete_link", pick=0, value=0),
        Edit(device=1, action="edit_tune", pick=0, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device a deletes the first tune's user tune and its link, then the tune, whose delete names no
# rows since its dependents are already deleted; b retitles the tune later. Pushed a, b, c, b's
# resent link, stamped at the retitle, is newer than a's delete of it and brings it back. Pushed
# b, a, c, a's tune delete is stale and its link delete stands. The property skips the link.
TUNE_DELETE_NAMING_NO_ROWS = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_user_tune", pick=0, value=0),
        Edit(device=0, action="delete_link", pick=0, value=0),
        Edit(device=0, action="delete_tune", pick=0, value=0),
        Edit(device=1, action="edit_tune", pick=0, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device a deletes the second tune, which unfiles its trimmed recording, and then trims the
# recording; b retitles the tune later. Pushed a first, b's edit revives the tune and b sends its
# own older copy of the recording again at a newer stamp, which files it back and undoes a's
# trim. Pushed b first, a's delete is stale and a's trim stands. The property skips the
# recording.
RESEND_OVER_A_NEWER_EDIT = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=1, value=0),
        Edit(device=0, action="trim_recording", pick=1, value=1),
        Edit(device=1, action="edit_tune", pick=1, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device a deletes the second tune, c trims its recording later, and b retitles the tune later
# still. Pushed a, b, c, b's edit revives the tune and b sends its own older copy of the
# recording again at a newer stamp than c's trim, so the trim arrives stale and the recording
# keeps b's copy. Pushed b, a, c, a's delete is stale, nothing is sent again, and c's trim
# stands. The property skips the recording.
STALE_EDIT_AFTER_A_RESEND = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_tune", pick=1, value=0),
        Edit(device=2, action="trim_recording", pick=1, value=1),
        Edit(device=1, action="edit_tune", pick=1, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device c moves the shared recording to the second tune, a trims it while it is still under the
# first, and b deletes the first tune. The tune delete only unfiles the recording, so the move
# and the trim decide it the same in every order.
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
# the parent keeps c's later split in either order while b's piece fails.
THREE_DEVICES_SPLIT_ONE_ROW = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=1, action="split_recording", pick=1, value=0),
        Edit(device=2, action="split_recording", pick=1, value=0),
        Edit(device=0, action="trim_recording", pick=1, value=1),
    ],
    orders=((0, 1, 2), (0, 2, 1)),
)

# As above, but a's trim ends past b's first cut and before c's. When b's split arrives first
# it narrows the parent to its own cut, and c's later split cannot restore a's end.
TWO_SPLITS_AND_A_WIDER_TRIM = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=1, action="split_recording", pick=1, value=1),
        Edit(device=2, action="split_recording", pick=1, value=0),
        Edit(device=0, action="trim_recording", pick=1, value=6),
    ],
    orders=((0, 1, 2), (0, 2, 1)),
)

# Devices b and c move the second shared recording, to the first tune and out of every tune,
# and a trims it later. The newest write decides it in every order.
TWO_MOVES_AND_A_TRIM = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=1, action="refile_recording", pick=1, value=0),
        Edit(device=2, action="refile_recording", pick=1, value=2),
        Edit(device=0, action="trim_recording", pick=1, value=1),
    ],
    orders=((0, 1, 2), (2, 1, 0)),
)

# Three devices move one recording to three places. The newest move wins in every order.
THREE_MOVES_OF_ONE_ROW = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="refile_recording", pick=1, value=0),
        Edit(device=1, action="refile_recording", pick=1, value=2),
        Edit(device=2, action="refile_recording", pick=1, value=1),
    ],
    orders=((0, 1, 2), (1, 2, 0)),
)

# Device b moves a recording, a trims it, and c deletes it. The delete is newest, so the
# recording ends deleted in every order.
MOVE_TRIM_AND_DELETE_OF_ONE_ROW = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=1, action="refile_recording", pick=1, value=0),
        Edit(device=0, action="trim_recording", pick=1, value=1),
        Edit(device=2, action="delete_recording", pick=1, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device a deletes both shared tunes, unfiling the second tune's recording; b deletes that
# recording; c deletes the first tune and then trims the recording, still under the second.
# c's trim is the newest write, so it decides the recording in either order.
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

# Device a splits the shared trimmed recording and then trims it narrower, and device b, which
# has not pulled the split, moves the recording later. b's push carries the trim it holds, the
# newest, so the parent ends at the first cut whether or not a's pieces had arrived before it.
MOVE_OF_AN_UNPULLED_TRIMMED_SPLIT = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="split_recording", pick=1, value=0),
        Edit(device=0, action="trim_recording", pick=1, value=5),
        Edit(device=1, action="refile_recording", pick=1, value=0),
    ],
    orders=((0, 1, 2), (1, 0, 2)),
)

# Device b deletes the second tune, and device c splits its recording, never uploaded, later.
# The tune delete only unfiles the recording, so the split lands in either order.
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

# Device c makes a tune offline, moves a shared recording into it, and deletes it before any push,
# which unfiles c's copy. The server never stored the tune, so the move lands unfiled.
MOVE_UNDER_A_TUNE_DELETED_BEFORE_ITS_PUSH = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=2, action="create_tune", pick=0, value=0),
        Edit(device=2, action="delete_tune", pick=0, value=0),
        Edit(device=2, action="refile_recording", pick=1, value=1),
        Edit(device=2, action="delete_tune", pick=1, value=0),
    ],
    orders=((0, 1, 2), (0, 1, 2)),
)

# Device a writes the first tune's recording under the tune it is already in, c deletes the tune
# later, a edits its user tune later still, and b then moves the recording out of every tune, the
# newest write. b's three new tunes only make its move pick no tune. Pushed a first, c's delete
# is stale and b's move stands. Pushed b, c, a, a's write of the recording comes back stale with
# b's newer row, in the push that offers the tune back. a stores that row as sent, so its
# revival does not send the recording again, and b's move stands in both orders.
MOVE_NEWER_THAN_THE_REVIVING_EDIT = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="refile_recording", pick=0, value=0),
        Edit(device=1, action="create_tune", pick=0, value=0),
        Edit(device=1, action="create_tune", pick=0, value=0),
        Edit(device=1, action="create_tune", pick=0, value=0),
        Edit(device=2, action="delete_tune", pick=0, value=0),
        Edit(device=0, action="set_status", pick=0, value=0),
        Edit(device=1, action="refile_recording", pick=0, value=5),
    ],
    orders=((0, 1, 2), (1, 2, 0)),
)

# Device a deletes the second tune's recording, b deletes the tune with its recordings later,
# and c splits the recording later still. b's delete of the recording shares the tune delete's
# stamp but is a delete of its own, which the tune's delete never reached, so c's split, the
# newest write, brings the recording back unfiled in either order.
SPLIT_AFTER_TWO_DELETES = OfflineMerge(
    shared=shared_edits(),
    offline=[
        Edit(device=0, action="delete_recording", pick=1, value=0),
        Edit(device=1, action="delete_tune_with_recordings", pick=1, value=0),
        Edit(device=2, action="split_recording", pick=1, value=0),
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
    trim_of_raced_split_parents: frozenset[tuple[str, str]]
    overwritten_by_resend: frozenset[tuple[str, str]]
    brought_back_after_direct_delete: frozenset[tuple[str, str]]
    kept_by_bring_back_after_direct_delete: frozenset[tuple[str, str]]


async def _merge_in_both_orders(client, premium_headers, merge: OfflineMerge) -> MergeResults:
    """Run `merge` once per push order, each on a new account, and check that devices agree."""
    first_order, second_order = merge.orders
    run, log, shared = await _edit_offline(client, premium_headers, merge)
    # Both runs queue the same changes under the same names, so the first run's queues serve
    # both.
    raced = rows_raced_by_delete_and_newer_edit(run.devices, merge.orders, shared)
    overwritten = rows_a_revival_resend_overwrites(run.devices, merge.orders)
    brought_back = rows_a_resend_brings_back_after_a_direct_delete(run.devices, merge.orders)
    kept_tunes = tunes_a_bring_back_keeps_after_a_direct_user_tune_delete(run.devices, merge.orders)
    raced_split_parents = split_parents_raced_on_many_devices(run.devices, shared)
    first_run = await _settled_run(client, run, log, first_order)
    run, log, _ = await _edit_offline(client, premium_headers, merge)
    second_run = await _settled_run(client, run, log, second_order)
    resent = first_run.resent | second_run.resent
    first, second = first_run.comparable(resent), second_run.comparable(resent)
    trimmed_split_parents = frozenset(
        key
        for key in raced_split_parents
        if _differing_fields(first.get(key), second.get(key)) <= _TRIM_FIELDS
    )
    return MergeResults(
        first=first,
        second=second,
        raced_dependents=_dependents(roots=raced.roots, states=(first, second))
        | raced.added_under_revived_tunes,
        # The server clamps a recording's loops to its trim, so they follow the trim.
        trim_of_raced_split_parents=trimmed_split_parents
        | frozenset(
            key
            for key in _dependents(roots=trimmed_split_parents, states=(first, second))
            if key[0] == "recording_loops"
        ),
        overwritten_by_resend=overwritten,
        brought_back_after_direct_delete=brought_back,
        kept_by_bring_back_after_direct_delete=kept_tunes
        | _dependents(roots=kept_tunes, states=(first, second)),
    )


async def _edit_offline(
    client, premium_headers, merge: OfflineMerge
) -> tuple[_Account, SyncLog, dict[RowKey, dict[str, Any]]]:
    """Make `merge`'s shared and offline edits on a new account, leaving the offline ones queued."""
    run = await _new_account(premium_headers, NO_SKEW)
    log = SyncLog()
    shared = await run_offline_edits(merge, run.devices, client, run.headers, log)
    return run, log, shared


@dataclass(frozen=True)
class _SettledRun:
    """One push order's server rows, and the rows a revival sent again, by readable name."""

    run: _Account
    server: dict[RowKey, dict[str, Any]]
    resent: frozenset[tuple[str, str]]

    def comparable(self, resent: frozenset[tuple[str, str]]) -> ComparableRows:
        """Return the rows to compare, leaving out the stamps of rows either run sent again."""
        return {
            key: row
            for key, row in comparable(self.server, self.run.ids, self.run.account, resent).items()
            # A table no push writes, such as entitlements, holds only the server's own rows,
            # stamped by its clock, which push order never touches.
            if TABLES[key[0]].pushable and key[0] not in ORDER_DEPENDENT_TABLES
        }


async def _settled_run(client, run: _Account, log: SyncLog, order: tuple[int, ...]) -> _SettledRun:
    """Push every device in `order`, check that devices agree, and return the server's rows."""
    await settle([run.devices[index] for index in order], client, run.headers, log)
    server = await server_rows(client, run.headers)
    assert_devices_match_server(run.devices, server)
    resent = frozenset(
        (table, run.ids.logical(id_) or id_)
        for device in run.devices
        for table, id_ in device.resent
    )
    return _SettledRun(run=run, server=server, resent=resent)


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


_TRIM_FIELDS = frozenset({"trim_start_ms", "trim_end_ms"})


def _differing_fields(first: dict[str, Any] | None, second: dict[str, Any] | None) -> set[str]:
    if first is None or second is None:
        return {"row"}
    return {
        field for field in first.keys() | second.keys() if first.get(field) != second.get(field)
    }


def _differing(first: ComparableRows, second: ComparableRows) -> list[tuple[str, str]]:
    return sorted(key for key in first.keys() | second.keys() if first.get(key) != second.get(key))


@pytest.mark.slow
@given(merge=offline_merges(device_count=len(DEVICE_NAMES), max_steps=30))
@example(merge=DELETE_THEN_NEWER_EDIT)
@example(merge=RECORDING_UNDER_TUNE_DELETED_ELSEWHERE)
@example(merge=CHILD_OF_A_REVIVED_TUNE)
@example(merge=THREE_DEVICES_CHANGE_ONE_ROW)
@example(merge=THREE_DEVICES_SPLIT_ONE_ROW)
@example(merge=TWO_SPLITS_AND_A_WIDER_TRIM)
@example(merge=TWO_MOVES_AND_A_TRIM)
@example(merge=THREE_MOVES_OF_ONE_ROW)
@example(merge=MOVE_TRIM_AND_DELETE_OF_ONE_ROW)
@example(merge=THREE_DEVICES_DELETE_AND_EDIT_ONE_ROW)
@example(merge=SPLIT_OF_A_WAITING_PIECE)
@example(merge=TRIM_OF_AN_UNPULLED_SPLIT)
@example(merge=MOVE_OF_AN_UNPULLED_TRIMMED_SPLIT)
@example(merge=SPLIT_OF_UNUPLOADED_RECORDING_UNDER_DELETED_TUNE)
@example(merge=RESEND_OVER_A_NEWER_EDIT)
@example(merge=STALE_EDIT_AFTER_A_RESEND)
@example(merge=REVIVAL_BETWEEN_TWO_DELETES)
@example(merge=RESEND_AFTER_A_NEWER_RECORDING_DELETE)
@example(merge=RESEND_AFTER_A_NEWER_USER_TUNE_DELETE)
@example(merge=RESEND_AFTER_A_DIRECT_LINK_DELETE)
@example(merge=TUNE_DELETE_NAMING_NO_ROWS)
@example(merge=BRING_BACK_BEFORE_A_NEWER_DELETE)
@example(merge=BRING_BACK_THEN_DIRECT_USER_TUNE_DELETE)
@example(merge=NEW_RECORDING_BESIDE_A_BRING_BACK)
@example(merge=NEW_RECORDING_BESIDE_A_REFUSED_USER_TUNE)
@example(merge=MOVE_UNDER_A_TUNE_DELETED_BEFORE_ITS_PUSH)
@example(merge=MOVE_NEWER_THAN_THE_REVIVING_EDIT)
@example(merge=SPLIT_AFTER_TWO_DELETES)
async def test_offline_edits_merge_the_same_in_any_push_order(
    client, premium_headers, merge: OfflineMerge
) -> None:
    results = await _merge_in_both_orders(client, premium_headers, merge)
    # A row other than a tune that a newer edit brings back after its delete keeps its cascaded
    # dependents deleted. Under a revived tune, the revival sends only the reviving device's
    # rows, so a row another device adds there, or that the deleting device deletes directly
    # with the tune, ends by arrival order. Devices still agree.
    _count_skips("a raced row's dependents", results.raced_dependents)
    # A revival sends the reviving device's own copies again at the reviving change's stamp, so
    # when the tune's delete arrives first they overwrite a newer offline edit another device
    # made to them before that change. An accepted effect, which the agreement property still
    # covers.
    _count_skips("rows a revival's resend overwrites", results.overwritten_by_resend)
    # A revival's resend of a link or list entry is newer than another device's direct delete
    # of it made before the reviving change, so when the tune's delete arrives first the row
    # comes back: the server cannot tell that delete from the tune's cascade. An accepted
    # effect, which the agreement property still covers.
    _count_skips(
        "links and list entries a resend brings back", results.brought_back_after_direct_delete
    )
    # A bring-back writes the tune row at the user tune edit's time, which outlasts another
    # device's later direct delete of that user tune, while pushed edit first the deleted user
    # tune no longer protects the tune. An accepted three-device effect, which the agreement
    # property still covers.
    _count_skips(
        "tunes a bring-back keeps after a direct user tune delete",
        results.kept_by_bring_back_after_direct_delete,
    )
    # Two splits of one recording among three writers: a losing split that arrives first narrows
    # the parent's trim, and the trim it replaced is not kept. Only the trim, and the loops it
    # clamps, may differ.
    _count_skips("trims of split parents three devices raced", results.trim_of_raced_split_parents)
    skipped = (
        results.raced_dependents
        | results.trim_of_raced_split_parents
        | results.overwritten_by_resend
        | results.brought_back_after_direct_delete
        | results.kept_by_bring_back_after_direct_delete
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


# Device c deletes the first tune, a edits its user tune later, and b moves the tune's recording
# out of every tune later still. a makes no change to the recording, and pulls b's move and c's
# delete before it pushes. Its edit holds the tune, the pulled recording is newer than a's copy
# and is stored as sent, and a's revival does not send it again. b's move, the newest write,
# stands, as it does when a pushes first and c's delete is stale.
MOVE_NEWER_THAN_A_HELD_TUNE_EDIT: list[Step] = [
    *shared_rows(len(DEVICE_NAMES)),
    Tick(seconds=10),
    Edit(device=2, action="delete_tune", pick=0, value=0),
    Tick(seconds=10),
    Edit(device=0, action="set_status", pick=0, value=0),
    Tick(seconds=10),
    Edit(device=1, action="refile_recording", pick=0, value=2),
    Tick(seconds=10),
    Push(device=1),
    Push(device=2),
    Pull(device=0),
    Push(device=0),
]


# Through Hypothesis, since the sync log names conflicts as Hypothesis events.
@given(data=st.data())
async def test_move_newer_than_a_held_tune_edit_stands(
    client, premium_headers, data: st.DataObject
) -> None:
    run = await _new_account(premium_headers, NO_SKEW)
    log = SyncLog()

    steps = data.draw(st.just(MOVE_NEWER_THAN_A_HELD_TUNE_EDIT))
    await run_scenario(steps, run.devices, client, run.headers, log)
    await settle(run.devices, client, run.headers, log)

    server = await server_rows(client, run.headers)
    assert_devices_match_server(run.devices, server)
    rows = comparable(server, run.ids, run.account)
    assert ("tunes", "a:1") in rows, (
        "expected the tune back, since a's edit is newer than its delete"
    )
    assert rows["recordings", "a:9"]["tune_id"] is None


# Each fails once the server merges its case the same in every push order, so the order
# property's exemption for it can be dropped.
@pytest.mark.parametrize(
    ("merge", "exemption", "skipped_rows"),
    [
        pytest.param(
            TWO_SPLITS_AND_A_WIDER_TRIM,
            "trim_of_raced_split_parents",
            "the split recording's trim",
            id="two-splits-and-a-wider-trim",
        ),
        pytest.param(
            CHILD_OF_A_REVIVED_TUNE,
            "raced_dependents",
            "the link a third device added",
            id="child-of-a-revived-tune",
        ),
        pytest.param(
            RESEND_OVER_A_NEWER_EDIT,
            "overwritten_by_resend",
            "the recording edited after the tune's delete",
            id="resend-over-a-newer-edit",
        ),
        pytest.param(
            STALE_EDIT_AFTER_A_RESEND,
            "overwritten_by_resend",
            "the recording another device trimmed before the revival",
            id="stale-edit-after-a-resend",
        ),
        pytest.param(
            RESEND_AFTER_A_DIRECT_LINK_DELETE,
            "brought_back_after_direct_delete",
            "the link deleted after the tune",
            id="resend-after-a-direct-delete",
        ),
        pytest.param(
            BRING_BACK_THEN_DIRECT_USER_TUNE_DELETE,
            "kept_by_bring_back_after_direct_delete",
            "the tune and its rows",
            id="bring-back-then-direct-user-tune-delete",
        ),
    ],
)
# Through Hypothesis, since the sync log names conflicts as Hypothesis events.
@given(data=st.data())
async def test_order_exemption_still_needed(
    client,
    premium_headers,
    merge: OfflineMerge,
    exemption: str,
    skipped_rows: str,
    data: st.DataObject,
) -> None:
    results = await _merge_in_both_orders(client, premium_headers, data.draw(st.just(merge)))
    skipped: frozenset[tuple[str, str]] = getattr(results, exemption)
    assert skipped, f"expected the exemption to skip {skipped_rows}"
    differing = _differing(results.first, results.second)
    assert differing, "both orders now leave the same rows, so the exemption is no longer needed"
    assert set(differing) <= skipped, f"rows outside the exemption differ: {differing}"


def _without_server_seq(row: dict[str, Any]) -> dict[str, Any]:
    return {name: value for name, value in row.items() if name != "server_seq"}
