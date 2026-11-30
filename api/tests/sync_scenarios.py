"""Random sequences of device edits, pushes, and pulls, for sync convergence properties.

A scenario names its targets by position (`pick`) and its values by index (`value`), never by
id, so Hypothesis can shrink a failing scenario without breaking the ids it refers to.

Each run reports, as Hypothesis events, the conflicts it reached: a concurrent same-row write,
a stale push result, a refused upsert, a tie stamp, a child pushed under a deleted parent,
a trim or loop the server clamped, a split, and a change that names the rows its delete
cascaded to.
`--hypothesis-show-statistics` prints how often each occurred.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timedelta
from itertools import pairwise
from typing import TYPE_CHECKING, Any, Literal, get_args

from hypothesis import event
from hypothesis import strategies as st

from crosstune.sync.tables import TABLES
from crosstune.vocabulary import (
    LOOP_COLOR_COUNT,
    MAX_LOOPS_PER_RECORDING,
    MAX_RECORDING_MS,
    MAX_SPLIT_PIECES,
    MIN_LOOP_MS,
    MIN_TRIM_MS,
)
from tests.helpers import T0
from tests.sync_devices import parse_stamp, server_reader

if TYPE_CHECKING:
    from collections.abc import Callable

    import httpx2

    from tests.sync_devices import RowKey, SimulatedDevice

Action = Literal[
    "create_tune",
    "edit_tune",
    "delete_tune",
    "create_user_tune",
    "set_status",
    "delete_user_tune",
    "create_list",
    "rename_list",
    "delete_list",
    "add_to_list",
    "remove_from_list",
    "create_link",
    "delete_link",
    "set_tuner",
    "create_recording",
    "trim_recording",
    "refile_recording",
    "split_recording",
    "delete_recording",
    "create_loop",
    "move_loop",
    "delete_loop",
    "play",
]
"""Every edit a simulated device can make."""

ACTIONS: tuple[Action, ...] = get_args(Action)


@dataclass(frozen=True)
class Edit:
    """One local write on one device.

    `pick` selects the target as `live[pick % len(live)]` when the edit runs, and an edit with
    no live target does nothing. `value` selects the written value from the action's fixed list.
    """

    device: int
    action: Action
    pick: int
    value: int


@dataclass(frozen=True)
class Push:
    """One device sends its outbox."""

    device: int


@dataclass(frozen=True)
class Pull:
    """One device pulls every row changed since its cursor."""

    device: int


@dataclass(frozen=True)
class Sync:
    """One device pushes, then pulls, as the client does on each sync."""

    device: int


@dataclass(frozen=True)
class Tick:
    """True time moves forward for every device. Zero seconds keeps two writes at one instant."""

    seconds: int


Step = Edit | Push | Pull | Sync | Tick

# Zero lets two zero-skew devices stamp the same instant; ten outruns every skew.
TICK_SECONDS = (0, 1, 2, 10)

# Ties, a gap below the clock step, and a gap above most ticks, so stamps from two devices
# tie, interleave, and arrive out of order.
SKEWS: tuple[timedelta, ...] = (
    timedelta(0),
    timedelta(milliseconds=1),
    timedelta(milliseconds=-1),
    timedelta(seconds=2),
    timedelta(seconds=-2),
)

TUNE_TITLES = ("Sally Ann", "Soldier's Joy", "Cluck Old Hen", "Forked Deer")
TUNE_EDITS: tuple[tuple[str, Any], ...] = (
    ("title", "Sally Ann (A)"),
    ("title", "Sally Ann (B)"),
    ("key", "A"),
    ("key", "D"),
    ("is_crooked", True),
    ("is_crooked", False),
)
STATUSES = ("known", "learning", "want_to_learn")
LIST_NAMES = ("Jam", "Gig", "Practice")
LINKS: tuple[tuple[str, str], ...] = (
    ("https://www.youtube.com/watch?v=aaaaaaaaaaa", "Sally Ann, live"),
    ("https://www.youtube.com/watch?v=bbbbbbbbbbb", "Soldier's Joy, slow"),
    ("https://www.youtube.com/watch?v=ccccccccccc", "Forked Deer"),
)
TUNER_PITCHES = (440, 442, 432, 445)
# Where a trim moves its handles, each held inside the current trim. A None end leaves the end
# handle where it is, so a trim that moves only its start keeps an end past a split's first cut.
# Every trim cuts some loop.
TRIMS: tuple[tuple[int, int | None], ...] = (
    (0, None),
    (1000, 5000),
    (2500, 7000),
    (0, 3000),
    (6000, 600000),
    (8000, 8100),
    (8000, None),
)
# Spans that overlap one another, so loops from two devices collide on the server.
LOOP_SPANS: tuple[tuple[int, int], ...] = (
    (0, 4000),
    (2000, 6000),
    (5000, 12000),
    (3000, 3400),
    (1000, 9000),
)
# The length of every recording a device captures, longer than every trim end, so a trim of a
# captured recording can fix its end.
CAPTURED_MS = 900_000
# How many pieces a split makes: the parent keeps the first, and each other becomes a new row.
SPLIT_SIZES = (2, 3, 4)
PLAY_CONTEXTS = ("row", "dock", "recording_screen")
LISTENED_MS = (0, 30000, 185000)

_MAX_INDEX = 7


def device_skews(device_count: int) -> st.SearchStrategy[tuple[timedelta, ...]]:
    """Draw one clock skew per device, for a scenario's devices.

    Args:
        device_count: How many devices the scenario runs.

    Returns:
        st.SearchStrategy[tuple[timedelta, ...]]: One skew from `SKEWS` per device.
    """
    return st.tuples(*[st.sampled_from(SKEWS) for _ in range(device_count)])


def shared_edits() -> list[Edit]:
    """Return the edits that make the rows every device shares before a scenario starts.

    Device 0 creates two tunes, a user tune for each, a list holding both, a link, and a
    recording under the first tune with one loop, and a recording under the second tune trimmed
    to a fixed end.

    Returns:
        list[Edit]: The edits, in order, all on device 0.
    """
    return [
        Edit(device=0, action="create_tune", pick=0, value=0),
        Edit(device=0, action="create_tune", pick=0, value=1),
        Edit(device=0, action="create_user_tune", pick=0, value=0),
        Edit(device=0, action="create_user_tune", pick=0, value=1),
        Edit(device=0, action="create_list", pick=0, value=0),
        Edit(device=0, action="add_to_list", pick=0, value=0),
        Edit(device=0, action="add_to_list", pick=0, value=1),
        Edit(device=0, action="create_link", pick=0, value=0),
        Edit(device=0, action="create_recording", pick=0, value=0),
        Edit(device=0, action="create_loop", pick=0, value=0),
        Edit(device=0, action="create_recording", pick=1, value=0),
        # A trim with a fixed end, so the client allows a split of this recording, which has
        # no file and so no other known end.
        Edit(device=0, action="trim_recording", pick=1, value=4),
    ]


def shared_rows(device_count: int) -> list[Step]:
    """Return the steps that give every device the same rows to edit before a scenario starts.

    Device 0 makes `shared_edits` and pushes, then every other device pulls. Random steps then
    edit and delete rows every device holds, which is where concurrent writes come from.

    Args:
        device_count: How many devices the scenario runs.

    Returns:
        list[Step]: The steps, in order.
    """
    return [
        *shared_edits(),
        Push(device=0),
        *[Pull(device=device) for device in range(1, device_count)],
    ]


def scenarios(device_count: int, max_steps: int) -> st.SearchStrategy[list[Step]]:
    """Draw the shared rows' steps, then edits, pushes, pulls, syncs, and ticks across devices.

    Args:
        device_count: How many devices the steps address.
        max_steps: The most random steps after the shared rows' steps.

    Returns:
        st.SearchStrategy[list[Step]]: Steps in the order they run.
    """
    device = st.integers(min_value=0, max_value=device_count - 1)
    edit = _edits(device_count)
    # Edits listed three times, so a scenario writes more often than it syncs. `one_of` would
    # merge the repeated entries into one, so the weights go through `sampled_from`.
    kinds: list[st.SearchStrategy[Step]] = [
        edit,
        edit,
        edit,
        st.builds(Push, device=device),
        st.builds(Pull, device=device),
        st.builds(Sync, device=device),
        st.builds(Tick, seconds=st.sampled_from(TICK_SECONDS)),
    ]
    step = st.sampled_from(kinds).flatmap(lambda kind: kind)
    # Inside the drawn list, so a shrunk example still shows the steps that made its rows.
    prefix = shared_rows(device_count)
    return _evenly_long_lists(step, max_steps).map(lambda steps: [*prefix, *steps])


def _edits(device_count: int) -> st.SearchStrategy[Edit]:
    device = st.integers(min_value=0, max_value=device_count - 1)
    index = st.integers(min_value=0, max_value=_MAX_INDEX)
    return st.builds(Edit, device=device, action=st.sampled_from(ACTIONS), pick=index, value=index)


def _evenly_long_lists[T](
    elements: st.SearchStrategy[T], max_size: int
) -> st.SearchStrategy[list[T]]:
    # A plain list averages a handful of elements whatever its cap, too few for two devices to
    # share a row, so the length is drawn first, evenly across the whole range. An integer
    # strategy would favor the ends of the range instead.
    return st.sampled_from(range(max_size + 1)).flatmap(
        lambda length: st.lists(elements, min_size=length, max_size=length)
    )


@dataclass(frozen=True)
class OfflineMerge:
    """Shared rows, offline edits on every device, and two orders in which the devices push.

    `shared` edits run on device 0, which pushes; every device then pulls. `offline` edits run
    with no sync, `OFFLINE_EDIT_GAP` apart. Each order is a permutation of the devices.
    """

    shared: list[Edit]
    offline: list[Edit]
    orders: tuple[tuple[int, ...], tuple[int, ...]]


# Longer than the clock step, so no two offline writes share a stamp and the newer write always
# wins whichever order the pushes arrive in.
OFFLINE_EDIT_GAP = timedelta(seconds=10)


def offline_merges(device_count: int, max_steps: int) -> st.SearchStrategy[OfflineMerge]:
    """Draw offline edits over the shared rows and two push orders, for the order property.

    Args:
        device_count: How many devices the merge runs.
        max_steps: The most offline edits.

    Returns:
        st.SearchStrategy[OfflineMerge]: Merges whose shared edits are the shared rows' edits.
    """
    order = st.permutations(range(device_count)).map(tuple)
    return st.builds(
        OfflineMerge,
        shared=st.just(shared_edits()),
        offline=_evenly_long_lists(_edits(device_count), max_steps),
        orders=st.tuples(order, order),
    )


async def run_offline_edits(
    merge: OfflineMerge,
    devices: list[SimulatedDevice],
    client: httpx2.AsyncClient,
    headers: dict[str, str],
    log: SyncLog,
) -> dict[RowKey, dict[str, Any]]:
    """Give every device the shared rows, then make the offline edits, which leaves them queued.

    Args:
        merge: The shared and offline edits.
        devices: The devices the edits address by index.
        client: The API client.
        headers: The account's auth headers.
        log: Records every push and pull.

    Returns:
        dict[RowKey, dict[str, Any]]: A copy of the rows every device held before the offline
            edits, to tell which offline edits moved a row.
    """
    now = T0
    for edit in merge.shared:
        apply_edit(devices[0], edit, now)
    await log.push(devices[0], client, headers)
    for device in devices[1:]:
        await log.pull(device, client, headers)
    shared = {key: dict(row) for key, row in devices[0].rows.items()}
    for edit in merge.offline:
        now += OFFLINE_EDIT_GAP
        apply_edit(devices[edit.device], edit, now)
    return shared


def rows_raced_by_delete_and_newer_edit(
    devices: list[SimulatedDevice], orders: tuple[tuple[int, ...], tuple[int, ...]]
) -> frozenset[tuple[str, str]]:
    """Return the rows whose dependents depend on push order, for the order property to skip.

    A delete that arrives first cascades to the row's dependents, and a newer edit that follows
    revives only the row. Which dependents then survive depends on arrival order: the cascaded
    ones stay deleted, and a child pushed while the row is deleted is refused. Pushed edit
    first, the delete is stale and deletes nothing. The row itself ends the same either way.

    Args:
        devices: The devices, with their offline changes still queued.
        orders: The two push orders, as permutations of the device indexes.

    Returns:
        frozenset[tuple[str, str]]: The `(table, readable name)` of every row with a delete
            queued on one device that names rows in `cascaded`, a newer upsert queued on
            another device, and an order that pushes the delete first.
    """
    raced: set[tuple[str, str]] = set()
    for deleter, deleting in enumerate(devices):
        for key, change in deleting.outbox.items():
            if change["op"] != "delete" or not change.get("cascaded"):
                continue
            stamp = parse_stamp(change["updated_at"])
            for editor, editing in enumerate(devices):
                edit = editing.outbox.get(key)
                if (
                    editor != deleter
                    and edit is not None
                    and edit["op"] == "upsert"
                    and parse_stamp(edit["updated_at"]) > stamp
                    and any(order.index(deleter) < order.index(editor) for order in orders)
                ):
                    raced.add((key[0], deleting.ids.logical(key[1]) or key[1]))
    return frozenset(raced)


# The fewest devices whose offline changes to one row the order property leaves uncompared.
MIN_DEVICES_FOR_ORDER_SKIP = 3


# The tables whose rows a cascade ref makes a structural change to, for the order property's
# three-device skip: recordings, whose cascades the server unfiles or revives, and their loops.
_STRUCTURAL_CASCADE_TABLES = frozenset({"recordings", "recording_loops"})


def rows_changed_structurally_on_many_devices(
    devices: list[SimulatedDevice], shared: dict[RowKey, dict[str, Any]]
) -> frozenset[tuple[str, str]]:
    """Return rows `MIN_DEVICES_FOR_ORDER_SKIP` or more devices changed, one structurally.

    A device changed a row when it queued an upsert or delete of it, or named it in a queued
    change's `cascaded`. A change is structural when it moves the row to a different parent
    than `shared` has, gives a recording a `split_id` other than the one in `shared`, deletes
    the row, or names a recording or loop in `cascaded`. With three writers and a structural
    change, which earlier write a later one is judged against depends on arrival order, so the
    order property leaves these rows out, with every queued piece of a split row, whose state
    follows which split the parent keeps. Rows that three devices changed only field by field
    stay compared.

    Args:
        devices: The devices, with their offline changes still queued.
        shared: The rows every device held before the offline edits, from `run_offline_edits`.

    Returns:
        frozenset[tuple[str, str]]: The `(table, readable name)` of each such row and piece.
    """
    writers: dict[RowKey, set[str]] = {}
    structural: set[RowKey] = set()
    split: set[RowKey] = set()
    for device in devices:
        for key, change in device.outbox.items():
            before = shared.get(key)
            splits = key[0] == "recordings" and _splits(change=change, before=before or {})
            if splits:
                split.add(key)
            if change["op"] == "delete" or splits or _moves(change=change, before=before):
                structural.add(key)
            writers.setdefault(key, set()).add(device.name)
            for ref in change.get("cascaded", []):
                ref_key = (ref["table"], ref["id"])
                writers.setdefault(ref_key, set()).add(device.name)
                if ref["table"] in _STRUCTURAL_CASCADE_TABLES:
                    structural.add(ref_key)
    skipped = {key for key in structural if len(writers[key]) >= MIN_DEVICES_FOR_ORDER_SKIP}
    pieces = {
        key
        for device in devices
        for key, change in device.outbox.items()
        if key[0] == "recordings"
        and change["op"] == "upsert"
        and ("recordings", change["data"].get("split_from_id")) in skipped & split
    }
    names = devices[0].ids
    return frozenset((table, names.logical(id_) or id_) for table, id_ in skipped | pieces)


def _moves(change: dict[str, Any], before: dict[str, Any] | None) -> bool:
    """Return whether an upsert files a shared row under a different parent than before."""
    if change["op"] != "upsert" or before is None:
        return False
    return any(
        change["data"].get(column) != before.get(column)
        for column, _ in TABLES[change["table"]].parents
    )


def split_parents_reached_by_tune_delete(
    devices: list[SimulatedDevice], shared: dict[RowKey, dict[str, Any]]
) -> frozenset[tuple[str, str]]:
    """Return the recordings one device splits offline while another deletes their tune.

    The tune delete reaches the recording when the shared row, the splitting device's upsert,
    or the delete's `cascaded` names it under that tune. A recording still waiting for its
    first upload has no audio to cut, so a split that arrives after the cascade does not bring
    it back, while one that arrives first keeps it. The order property leaves such a parent and
    its pieces out, once a server state shows it is still waiting for its upload.

    Args:
        devices: The devices, with their offline changes still queued.
        shared: The rows every device held before the offline edits, from `run_offline_edits`.

    Returns:
        frozenset[tuple[str, str]]: The `(table, readable name)` of each such recording.
    """
    reached: set[tuple[str, str]] = set()
    for deleter, deleting in enumerate(devices):
        for (table, tune), change in deleting.outbox.items():
            if table != "tunes" or change["op"] != "delete":
                continue
            cascaded = {
                ref["id"] for ref in change.get("cascaded", []) if ref["table"] == "recordings"
            }
            for splitter, splitting in enumerate(devices):
                if splitter == deleter:
                    continue
                for (row_table, id_), split in splitting.outbox.items():
                    before = shared.get((row_table, id_), {})
                    if row_table != "recordings" or not _splits(change=split, before=before):
                        continue
                    filed = (before.get("tune_id"), split["data"].get("tune_id"))
                    if tune in filed or id_ in cascaded:
                        reached.add((row_table, splitting.ids.logical(id_) or id_))
    return frozenset(reached)


def _splits(change: dict[str, Any], before: dict[str, Any]) -> bool:
    """Return whether an upsert gives a recording a split it did not have before."""
    split_id = change["data"].get("split_id") if change["op"] == "upsert" else None
    return split_id is not None and split_id != before.get("split_id")


def _every_field(table: str, **fields: Any) -> dict[str, Any]:
    """Return every data field of `table`, defaults filled in, as the current client sends."""
    placeholder = {"created_at": T0.isoformat()}
    row = TABLES[table].data_schema.model_validate({**placeholder, **fields})
    return row.model_dump(mode="json", exclude={"created_at"})


def _picked(ids: list[str], pick: int) -> str | None:
    return ids[pick % len(ids)] if ids else None


def _pick_live(device: SimulatedDevice, table: str, pick: int) -> str | None:
    """Return the live row of `table` at position `pick`, or None when the device has none."""
    return _picked(device.live(table), pick)


def _choice[T](values: tuple[T, ...], value: int) -> T:
    return values[value % len(values)]


def _live_rows(device: SimulatedDevice, table: str) -> list[dict[str, Any]]:
    return [device.rows[table, id_] for id_ in device.live(table)]


def apply_edit(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    """Make one local write on `device`, as a person using that device would.

    A create sends every field of the table's data schema. An edit of a row the device holds
    changes only the edited field, since the local row already holds the rest.

    Args:
        device: The device that writes.
        edit: What to write and which target and value to pick.
        now: The true time of the write.
    """
    if table := _DELETED_TABLES.get(edit.action):
        target = _pick_live(device, table, edit.pick)
        if target is not None:
            device.delete(table, target, now)
        return
    _WRITERS[edit.action](device, edit, now)


_DELETED_TABLES: dict[Action, str] = {
    "delete_tune": "tunes",
    "delete_user_tune": "user_tunes",
    "delete_list": "lists",
    "remove_from_list": "list_items",
    "delete_link": "recording_links",
    "delete_loop": "recording_loops",
}


def _create_tune(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    title = _choice(TUNE_TITLES, edit.value)
    device.create("tunes", now, **_every_field("tunes", title=title))


def _edit_tune(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    tune = _pick_live(device, "tunes", edit.pick)
    if tune is None:
        return
    name, value = _choice(TUNE_EDITS, edit.value)
    device.upsert("tunes", tune, now, **{name: value})


def _create_user_tune(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    # A device holds one user tune per tune, as the client offers no second one.
    held = {row["tune_id"] for row in _live_rows(device, "user_tunes")}
    untracked = [tune for tune in device.live("tunes") if tune not in held]
    tune = _picked(untracked, edit.pick)
    if tune is None:
        return
    status = _choice(STATUSES, edit.value)
    device.create("user_tunes", now, **_every_field("user_tunes", tune_id=tune, status=status))


def _set_status(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    user_tune = _pick_live(device, "user_tunes", edit.pick)
    if user_tune is None:
        return
    device.upsert("user_tunes", user_tune, now, status=_choice(STATUSES, edit.value))


def _create_list(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    name = _choice(LIST_NAMES, edit.value)
    device.create("lists", now, **_every_field("lists", name=name))


def _rename_list(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    list_id = _pick_live(device, "lists", edit.pick)
    if list_id is None:
        return
    device.upsert("lists", list_id, now, name=_choice(LIST_NAMES, edit.value))


def _create_link(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    tune = _pick_live(device, "tunes", edit.pick)
    if tune is None:
        return
    url, title = _choice(LINKS, edit.value)
    fields = _every_field("recording_links", tune_id=tune, url=url, provider="youtube", title=title)
    device.create("recording_links", now, **fields)


def _add_to_list(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    list_id = _pick_live(device, "lists", edit.pick)
    user_tune = _pick_live(device, "user_tunes", edit.value)
    if list_id is None or user_tune is None:
        return
    # A list holds a user tune once, as the client offers no second add.
    if any(
        row["list_id"] == list_id and row["user_tune_id"] == user_tune
        for row in _live_rows(device, "list_items")
    ):
        return
    fields = _every_field("list_items", list_id=list_id, user_tune_id=user_tune)
    device.create("list_items", now, **fields)


def _set_tuner(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    if device.settings_id is None:
        msg = f"device {device.name} has no settings id, so it cannot write a setting"
        raise ValueError(msg)
    pitch = _choice(TUNER_PITCHES, edit.value)
    if ("user_settings", device.settings_id) in device.rows:
        device.upsert("user_settings", device.settings_id, now, tuner_a4_hz=pitch)
        return
    # The device's own clock reading, since only the server's first insert keeps created_at.
    created_at = (now + device.clock.skew).isoformat()
    fields = _every_field("user_settings", tuner_a4_hz=pitch)
    device.upsert("user_settings", device.settings_id, now, created_at=created_at, **fields)


def _next_position(device: SimulatedDevice, tune: str | None) -> int:
    """Return the web client's `nextPosition` among the tune's live recordings.

    A None `tune` counts the live unfiled recordings, where a split puts its pieces.
    """
    positions = [
        row["position"] for row in _live_rows(device, "recordings") if row["tune_id"] == tune
    ]
    return max((position + 1 for position in positions), default=0)


def _create_recording(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    tune = _picked([*device.live("tunes"), None], edit.pick)
    # The device's own clock reading: a microphone recording was added the moment it was made.
    recorded_at = (now + device.clock.skew).isoformat()
    fields = _every_field(
        "recordings",
        tune_id=tune,
        source="microphone",
        added_at=recorded_at,
        recorded_at=recorded_at,
        recorded_precision="time",
        position=0 if tune is None else _next_position(device, tune),
    )
    recording = device.create("recordings", now, **fields)
    device.local_durations[recording] = CAPTURED_MS


def _local_end(device: SimulatedDevice, recording: str, *names: str) -> int | None:
    """Return the first of the row's `names` that is set, else this device's file length."""
    row = device.rows["recordings", recording]
    known = (row.get(name) for name in names if row.get(name) is not None)
    return next(known, device.local_durations.get(recording))


def _trim_recording(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    # As the trim editor, `initialTrim` and `trimPatch`: the handles start on the current trim
    # and move only inside it, so a trim only narrows. An open end stays open unless its handle
    # moves. With no known end there is no range to move in.
    recording = _pick_live(device, "recordings", edit.pick)
    if recording is None:
        return
    row = device.rows["recordings", recording]
    low = row["trim_start_ms"]
    high = _local_end(device, recording, "trim_end_ms", "source_duration_ms")
    if high is None or high <= low:
        return
    start_ms, end_ms = _choice(TRIMS, edit.value)
    start = min(max(start_ms, low), max(low, high - MIN_TRIM_MS))
    end = high if end_ms is None else min(max(end_ms, min(high, start + MIN_TRIM_MS)), high)
    if (start, end) == (low, high):
        return
    trim_end = None if row["trim_end_ms"] is None and end == high else end
    device.upsert("recordings", recording, now, trim_start_ms=start, trim_end_ms=trim_end)


def _refile_recording(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    recording = _pick_live(device, "recordings", edit.pick)
    if recording is None:
        return
    tune = _picked([*device.live("tunes"), None], edit.value)
    row = device.rows["recordings", recording]
    # As `updateRecording`: a move to another tune goes last among its recordings, and an
    # unfiled recording keeps its position.
    position = row["position"]
    if tune is not None and tune != row["tune_id"]:
        position = _next_position(device, tune)
    device.upsert("recordings", recording, now, tune_id=tune, position=position)


def _delete_recording(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    # As `deleteRecording`: refused while a piece split from it still plays from its audio.
    recording = _pick_live(device, "recordings", edit.pick)
    if recording is None or device.holds_split_audio(recording, device.waiting_split_parents()):
        return
    device.delete("recordings", recording, now)


def _split_bounds(device: SimulatedDevice, recording: str, size: int) -> list[int] | None:
    """Return the web client's split bounds: the range's ends and evenly spaced cuts between.

    None where `splitRecording` refuses: the range has no known end, or a piece is too short,
    or, for a range over `MAX_RECORDING_MS`, too long.
    """
    start = device.rows["recordings", recording]["trim_start_ms"]
    # As `splitRangeEnd`.
    end = _local_end(device, recording, "trim_end_ms", "source_duration_ms", "duration_ms")
    if end is None or size > MAX_SPLIT_PIECES:
        return None
    bounds = [start + (end - start) * index // size for index in range(size + 1)]
    lengths = [high - low for low, high in pairwise(bounds)]
    over_limit = end - start > MAX_RECORDING_MS
    if any(
        length < MIN_TRIM_MS or (over_limit and length > MAX_RECORDING_MS) for length in lengths
    ):
        return None
    return bounds


def _piece_label(parent_label: str | None, number: int) -> str:
    """Return the web client's `pieceLabel`: the parent's label and the piece number."""
    label = (parent_label or "").strip()
    return f"{label}, part {number}" if label else f"Part {number}"


# The fields a piece copies from its parent, as `pieceRow` does.
_PIECE_COPIED_FIELDS = (
    "source",
    "origin",
    "origin_url",
    "notes",
    "players",
    "place_name",
    "place_id",
    "place_origin",
    "place_lat",
    "place_lon",
    "place_accuracy_m",
    "added_at",
    "recorded_at",
    "recorded_precision",
    "speed_percent",
    "pitch_cents",
    "is_mono",
    "isolate_effect",
    "isolate_pan_start",
    "isolate_pan_end",
    "isolate_low_hz",
    "isolate_high_hz",
)


def _split_recording(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    # As `splitRecording`: the parent keeps the first piece, each later piece is a new unfiled
    # row, and each loop moves to the piece that holds it whole or is deleted.
    recording = _pick_live(device, "recordings", edit.pick)
    if recording is None:
        return
    parent = dict(device.rows["recordings", recording])
    # As `splitDisabledReason`: a parent waits for its split's pieces before another split
    # (`splitIncomplete`), and a piece waits for its own cut (`waitsForCut`).
    if (
        parent.get("split_id") is not None
        and parent.get("split_completed_id") != parent["split_id"]
    ):
        return
    if parent.get("split_from_id") is not None and parent.get("state") == "processing":
        return
    size = _choice(SPLIT_SIZES, edit.value)
    bounds = _split_bounds(device, recording, size)
    if bounds is None:
        return
    event("split recording")
    at = device.clock.stamp(now)
    split_id = device.ids.new(f"{device.name}:split:{at.isoformat()}")
    device.upsert_at(
        "recordings", recording, at, split_id=split_id, split_size=size, trim_end_ms=bounds[1]
    )
    position = _next_position(device, None)
    pieces: list[str] = []
    for index in range(1, size):
        fields = _every_field(
            "recordings",
            **{name: parent.get(name) for name in _PIECE_COPIED_FIELDS},
            tune_id=None,
            label=_piece_label(parent.get("label"), index + 1),
            split_from_id=recording,
            created_by_split_id=split_id,
            position=position,
            trim_start_ms=bounds[index],
            trim_end_ms=bounds[index + 1],
        )
        position += 1
        # A new piece waits for the server to cut it, which these tests never run.
        pieces.append(device.create_at("recordings", at, state="processing", **fields))
    for loop in _live_rows(device, "recording_loops"):
        if loop["recording_id"] != recording:
            continue
        index = next(
            (
                index
                for index in range(size)
                if loop["start_ms"] >= bounds[index] and loop["end_ms"] <= bounds[index + 1]
            ),
            None,
        )
        if index == 0:
            continue
        device.delete_at("recording_loops", loop["id"], at)
        if index is not None:
            # A copy under a new id, as `putRow` of `{...loop, id: newId()}` makes.
            copied = {
                name: loop[name]
                for name in TABLES["recording_loops"].data_schema.model_fields
                if name not in ("created_at", "recording_id")
            }
            fields = _every_field("recording_loops", **copied, recording_id=pieces[index - 1])
            device.create_at("recording_loops", at, **fields)


def _loop_bounds(device: SimulatedDevice, recording: str) -> tuple[int, float]:
    """Return the web client's loop bounds: the trim, with no end while the length is unknown."""
    row = device.rows["recordings", recording]
    end = row["trim_end_ms"]
    if end is None:
        end = row.get("source_duration_ms")
    return row["trim_start_ms"], float("inf") if end is None else end


def _other_loops(
    device: SimulatedDevice, recording: str, exclude: str | None = None
) -> list[tuple[int, int]]:
    """Return the spans of the recording's live loops other than `exclude`, by start."""
    return sorted(
        (row["start_ms"], row["end_ms"])
        for row in _live_rows(device, "recording_loops")
        if row["recording_id"] == recording and row["id"] != exclude
    )


def _room_around(
    start: int, end: int, others: list[tuple[int, int]], bounds: tuple[int, float]
) -> tuple[float, float]:
    """Return the web client's `roomAround`: the free span up to the neighbors or the bounds."""
    low, high = bounds
    for other_start, other_end in others:
        if other_end <= start:
            low = max(low, other_end)
        elif other_start >= end:
            high = min(high, other_start)
    return low, high


def _within(span: tuple[int, int], room: tuple[float, float]) -> tuple[int, int] | None:
    """Return the web client's `within`: `span` held inside `room`, or None with no room left."""
    start = int(max(span[0], room[0]))
    end = min(span[1], room[1])
    if end - start < MIN_LOOP_MS:
        return None
    return start, int(end)


def _create_loop(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    # As `addLoop`: the loop goes in the free gap around its start, or nowhere.
    recording = _pick_live(device, "recordings", edit.pick)
    if recording is None:
        return
    others = _other_loops(device, recording)
    if len(others) >= MAX_LOOPS_PER_RECORDING:
        return
    span = _choice(LOOP_SPANS, edit.value)
    if any(start <= span[0] < end for start, end in others):
        return
    room = _room_around(span[0], span[0], others, _loop_bounds(device, recording))
    if placed := _within(span, room):
        fields = _every_field(
            "recording_loops",
            recording_id=recording,
            start_ms=placed[0],
            end_ms=placed[1],
            color=edit.value % LOOP_COLOR_COUNT,
        )
        device.create("recording_loops", now, **fields)


def _move_loop(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    # As `updateLoop`: the loop moves only inside the room its neighbors leave it.
    loop = _pick_live(device, "recording_loops", edit.pick)
    if loop is None:
        return
    row = device.rows["recording_loops", loop]
    recording = row["recording_id"]
    # The client refuses to move a loop whose recording it holds deleted or not at all.
    parent = device.rows.get(("recordings", recording))
    if parent is None or parent.get("deleted_at") is not None:
        return
    others = _other_loops(device, recording, exclude=loop)
    room = _room_around(row["start_ms"], row["end_ms"], others, _loop_bounds(device, recording))
    if placed := _within(_choice(LOOP_SPANS, edit.value), room):
        device.upsert("recording_loops", loop, now, start_ms=placed[0], end_ms=placed[1])


def _play(device: SimulatedDevice, edit: Edit, now: datetime) -> None:
    # A play names its recording and that recording's tune, either of which may be deleted.
    recording = _picked(device.held("recordings"), edit.pick)
    if recording is None:
        return
    fields = _every_field(
        "play_events",
        tune_id=device.rows["recordings", recording].get("tune_id"),
        recording_id=recording,
        context=_choice(PLAY_CONTEXTS, edit.value),
        started_at=(now + device.clock.skew).isoformat(),
        listened_ms=_choice(LISTENED_MS, edit.value),
    )
    device.record_event("play_events", now, **fields)


_WRITERS: dict[Action, Callable[[SimulatedDevice, Edit, datetime], None]] = {
    "create_tune": _create_tune,
    "edit_tune": _edit_tune,
    "create_user_tune": _create_user_tune,
    "set_status": _set_status,
    "create_list": _create_list,
    "rename_list": _rename_list,
    "add_to_list": _add_to_list,
    "create_link": _create_link,
    "set_tuner": _set_tuner,
    "create_recording": _create_recording,
    "trim_recording": _trim_recording,
    "refile_recording": _refile_recording,
    "split_recording": _split_recording,
    "delete_recording": _delete_recording,
    "create_loop": _create_loop,
    "move_loop": _move_loop,
    "play": _play,
}
"""The writer of every action that is not a delete."""


@dataclass
class SyncLog:
    """Every batch a scenario's devices pushed, in push order, and the conflicts they reached.

    Pushes and pulls go through the log, so it can replay the batches in the order the server
    first received them and name each conflict as a Hypothesis event.

    `replayable` holds each batch limited to the changes a resend must leave unchanged: those
    applied, and those stale against a row at least as new as the change. A refused change, or
    one stale against an older row, was judged on a parent the change names rather than on its
    stamp, so a resend gets a fresh judgment and may apply. Both are left out.
    """

    batches: list[list[dict[str, Any]]] = field(default_factory=list)
    replayable: list[list[dict[str, Any]]] = field(default_factory=list)
    # Each applied write of a row: the device, the batch index, and the stamp it sent.
    _applied: dict[RowKey, list[tuple[str, int, str]]] = field(default_factory=dict)
    # How many batches a device had seen the effect of when it last received a row.
    _seen: dict[tuple[str, RowKey], int] = field(default_factory=dict)
    _sent: set[tuple[str, RowKey]] = field(default_factory=set)
    _deleted: set[RowKey] = field(default_factory=set)
    # The server's rows, pulled after a push that applied a delete naming cascaded rows.
    _server: SimulatedDevice = field(default_factory=server_reader)

    async def push(
        self, device: SimulatedDevice, client: httpx2.AsyncClient, headers: dict[str, str]
    ) -> None:
        """Push `device`'s outbox, recording the batch and the conflicts it meets.

        The client sends nothing while its outbox is empty, so neither does this.

        Args:
            device: The device that pushes.
            client: The API client.
            headers: The account's auth headers.
        """
        if not device.outbox:
            return
        batch = list(device.outbox.values())
        for change in batch:
            self._note_sent(device=device.name, change=change)
        index = len(self.batches)
        self.batches.append(batch)
        results = await device.push(client, headers)
        for change, result in zip(batch, results, strict=True):
            self._note_result(device=device.name, index=index, change=change, result=result)
        await self._note_cascaded(client=client, headers=headers, batch=batch, results=results)
        self.replayable.append(
            [
                change
                for change, result in zip(batch, results, strict=True)
                if _settled_by_stamp(change=change, result=result)
            ]
        )

    async def pull(
        self, device: SimulatedDevice, client: httpx2.AsyncClient, headers: dict[str, str]
    ) -> None:
        """Pull on `device`, which then holds the server's copy of every row it holds.

        Args:
            device: The device that pulls.
            client: The API client.
            headers: The account's auth headers.
        """
        await device.pull(client, headers)
        for key in device.rows:
            self._seen[device.name, key] = len(self.batches)

    def _note_sent(self, device: str, change: dict[str, Any]) -> None:
        key = (change["table"], change["id"])
        seen = self._seen.get((device, key), 0)
        others = [write for write in self._applied.get(key, []) if write[0] != device]
        if any(index >= seen for _, index, _ in others):
            event(f"concurrent same-row write: {change['table']}")
        stamp = parse_stamp(change["updated_at"])
        if any(parse_stamp(sent) == stamp for _, _, sent in others):
            event("tie stamp")
        if change.get("cascaded"):
            event("change names cascaded rows")
            if change["op"] == "upsert":
                event("edit keeps a replaced delete's cascaded rows")
        if change["op"] == "upsert":
            for column, parent_table in TABLES[change["table"]].parents:
                if (parent_table, change["data"].get(column)) in self._deleted:
                    event(f"child pushed under a deleted parent: {change['table']}")

    async def _note_cascaded(
        self,
        client: httpx2.AsyncClient,
        headers: dict[str, str],
        batch: list[dict[str, Any]],
        results: list[dict],
    ) -> None:
        """Count the rows an applied delete names in `cascaded` as deleted parents.

        A named row the server re-sent live is left out: another device moved it out of the
        deleted tree, so a child pushed under it meets a live parent.
        """
        named = {
            (ref["table"], ref["id"])
            for change, result in zip(batch, results, strict=True)
            if change["op"] == "delete" and result["status"] == "applied"
            for ref in change.get("cascaded") or ()
        }
        if not named:
            return
        await self._server.pull(client, headers)
        live = {key for key, row in self._server.rows.items() if row["deleted_at"] is None}
        self._deleted.update(named - live)

    def _note_result(
        self, device: str, index: int, change: dict[str, Any], result: dict[str, Any]
    ) -> None:
        key = (change["table"], change["id"])
        first = (device, key) not in self._sent
        self._sent.add((device, key))
        match result["status"]:
            case "stale":
                event(f"stale push result: {change['table']}")
                if first:
                    event("stale on a first push of a row")
            case "invalid" if change["op"] == "upsert":
                event(f"refused upsert: {change['table']}")
            case "applied":
                self._applied.setdefault(key, []).append((device, index, change["updated_at"]))
                if change["op"] == "delete":
                    self._deleted.add(key)
                else:
                    self._deleted.discard(key)
        if result["status"] != "invalid":
            self._seen[device, key] = index + 1
            _note_clamp(change=change, row=result["row"])


# The fields a server rule may rewrite on a pushed row, by table.
_CLAMPED_FIELDS: dict[str, tuple[str, ...]] = {
    "recordings": ("trim_start_ms", "trim_end_ms"),
    "recording_loops": ("start_ms", "end_ms"),
}


def _note_clamp(change: dict[str, Any], row: dict[str, Any]) -> None:
    """Name a pushed trim or loop span that the server stored changed, as a Hypothesis event."""
    fields = _CLAMPED_FIELDS.get(change["table"])
    if fields is None or change["op"] != "upsert":
        return
    # A stale result returns another write's row, which this change never asked for.
    if parse_stamp(row["updated_at"]) != parse_stamp(change["updated_at"]):
        return
    if any(change["data"][name] != row[name] for name in fields):
        event(f"{change['table']} span clamped on push")


def _settled_by_stamp(change: dict[str, Any], result: dict[str, Any]) -> bool:
    """Return whether a push result rests on timestamps alone, so a resend changes nothing."""
    match result["status"]:
        case "applied":
            return True
        case "stale":
            returned = parse_stamp(result["row"]["updated_at"])
            return returned >= parse_stamp(change["updated_at"])
        case _:
            return False


async def run_scenario(
    steps: list[Step],
    devices: list[SimulatedDevice],
    client: httpx2.AsyncClient,
    headers: dict[str, str],
    log: SyncLog,
) -> None:
    """Run each step in order, with true time starting at `T0` and moving only on a tick.

    Args:
        steps: The scenario.
        devices: The devices the steps address by index.
        client: The API client.
        headers: The account's auth headers.
        log: Records every push and pull.
    """
    now = T0
    for step in steps:
        match step:
            case Edit():
                apply_edit(devices[step.device], step, now)
            case Push():
                await log.push(devices[step.device], client, headers)
            case Pull():
                await log.pull(devices[step.device], client, headers)
            case Sync():
                await log.push(devices[step.device], client, headers)
                await log.pull(devices[step.device], client, headers)
            case Tick():
                now += timedelta(seconds=step.seconds)


async def settle(
    devices: list[SimulatedDevice],
    client: httpx2.AsyncClient,
    headers: dict[str, str],
    log: SyncLog,
) -> None:
    """Push every device, then pull every device, so each has seen every other's writes.

    Args:
        devices: The devices to settle.
        client: The API client.
        headers: The account's auth headers.
        log: Records every push and pull.
    """
    for device in devices:
        await log.push(device, client, headers)
    for device in devices:
        await log.pull(device, client, headers)
