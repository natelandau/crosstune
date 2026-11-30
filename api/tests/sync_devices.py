"""Simulated client devices that write offline, push, and pull, for sync convergence tests.

Each device mirrors the current web client: it keeps local JSON copies of its rows, queues one
pending change per row, tombstones a deleted row's dependents as `tombstoneTune`,
`tombstoneTuneRecordings`, `deleteRecording`, and `deleteList` do, keeps a split parent whose
pieces wait for their cut as those commands do, applies push results as
`applyPushResults` does, and stores pulled rows as `applyPullPage` does. A delete names every
dependent it tombstoned in the deleted row's queued change, as `nameCascaded` does, so the
server re-sends any of them it still holds live. History rows, such as
plays, wait in the outbox and are kept apart from the synced rows once the server stores them.
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import TYPE_CHECKING, Any

from crosstune.schemas.common import MAX_CASCADED_ROWS
from crosstune.sync.tables import TABLES
from tests import helpers

if TYPE_CHECKING:
    import httpx2

RowKey = tuple[str, str]
"""A `(table, id)` pair naming one synced row."""

_MIN_STEP = timedelta(milliseconds=1)

# The dependents the web client tombstones with a deleted row, as (child table, foreign key)
# pairs. It queues a delete only for one with a queued change, and names every one on the
# deleted row's change, since the server's own cascade may miss one another device moved.
LOCAL_CASCADES: dict[str, tuple[tuple[str, str], ...]] = {
    "tunes": (
        ("user_tunes", "tune_id"),
        ("recording_links", "tune_id"),
        ("recordings", "tune_id"),
    ),
    "user_tunes": (("list_items", "user_tune_id"),),
    "lists": (("list_items", "list_id"),),
    "recordings": (("recording_loops", "recording_id"),),
}


def parse_stamp(stamp: str) -> datetime:
    """Parse a row's or a change's stamp, to compare it with another.

    The server writes `Z` where a device writes `+00:00`, so stamps compare parsed, never as
    text.

    Args:
        stamp: An ISO 8601 timestamp.

    Returns:
        datetime: The parsed time.
    """
    return datetime.fromisoformat(stamp)


def _strictly_after(previous: datetime | None, at: datetime) -> datetime:
    """Return `at`, or 1 ms after `previous` when `at` is not later, so two writes never tie."""
    if previous is None:
        return at
    return max(at, previous + _MIN_STEP)


def _next_updated_at(stored: str | None, requested: datetime) -> datetime:
    """Return the stamp the web client's `nextUpdatedAt` writes over a stored row.

    A write always lands after the stored row, even one from a device whose clock runs ahead,
    so a device never loses to its own copy.
    """
    return _strictly_after(None if stored is None else parse_stamp(stored), requested)


class IdFactory:
    """Derive row ids from readable names, so a failing example names its rows by origin."""

    def __init__(self, namespace: uuid.UUID) -> None:
        self._namespace = namespace
        self._logical: dict[str, str] = {}

    def new(self, logical: str) -> str:
        """Return the id for `logical`, the same id every time.

        Args:
            logical: A readable name for the row, such as `"a:3"`.

        Returns:
            str: The UUID5 of `logical` in this factory's namespace.
        """
        value = str(uuid.uuid5(self._namespace, logical))
        self._logical[value] = logical
        return value

    def logical(self, value: str) -> str | None:
        """Return the readable name behind an id this factory made, to label failure output.

        Args:
            value: A row id.

        Returns:
            str | None: The name passed to `new`, or None for an id this factory never made.
        """
        return self._logical.get(value)


@dataclass
class DeviceClock:
    """A device clock offset from true time that never repeats or runs backward."""

    skew: timedelta
    last: datetime | None = None

    def stamp(self, now: datetime) -> datetime:
        """Return the time this device writes for a change made at true time `now`.

        A device stamps each write strictly after its last, so its own edits never tie.

        Args:
            now: The true time of the write.

        Returns:
            datetime: `now` plus the skew, or 1 ms after the last stamp when that is later.
        """
        self.last = _strictly_after(self.last, now + self.skew)
        return self.last


class SimulatedDevice:
    """One client device: local rows, an outbox, and a pull cursor against one account.

    `settings_id` is the account's one settings row id, which a device needs before it can
    write a setting. None suits a device that never writes one.
    """

    def __init__(
        self, name: str, clock: DeviceClock, ids: IdFactory, settings_id: str | None = None
    ) -> None:
        self.name = name
        self.clock = clock
        self.ids = ids
        self.settings_id = settings_id
        self.rows: dict[RowKey, dict[str, Any]] = {}
        # Each history row this device pushed and the server stored, by id.
        self.events: dict[str, dict[str, Any]] = {}
        self.outbox: dict[RowKey, dict[str, Any]] = {}
        self.refused: set[RowKey] = set()
        # The length of each recording file this device captured. The client keeps the audio
        # and knows its length before any upload, so only this device can trim or split such a
        # recording while its end is open.
        self.local_durations: dict[str, int] = {}
        self.since = 0
        self._created = 0

    def live(self, table: str) -> list[str]:
        """Return ids of local rows in `table` that are not deleted, for picking an edit target.

        Args:
            table: The synced table name.

        Returns:
            list[str]: Ids by `created_at`, ties in the order this device first stored them.
        """
        return self._ids(table, include_deleted=False)

    def held(self, table: str) -> list[str]:
        """Return ids of every local row in `table`, tombstones included, for naming in history.

        Args:
            table: The synced table name.

        Returns:
            list[str]: Ids by `created_at`, ties in the order this device first stored them.
        """
        return self._ids(table, include_deleted=True)

    def _ids(self, table: str, *, include_deleted: bool) -> list[str]:
        # A tombstone always carries created_at: a device deletes only rows it holds whole.
        matched = [
            (row["created_at"], id_)
            for (row_table, id_), row in self.rows.items()
            if row_table == table and (include_deleted or row.get("deleted_at") is None)
        ]
        matched.sort(key=lambda entry: parse_stamp(entry[0]))
        return [id_ for _, id_ in matched]

    def create(self, table: str, now: datetime, **fields: Any) -> str:
        """Create a row locally and queue its upsert.

        Args:
            table: The synced table name.
            now: The true time of the write.
            **fields: The row's data fields.

        Returns:
            str: The new row's id.
        """
        return self.create_at(table, self.clock.stamp(now), **fields)

    def create_at(self, table: str, at: datetime, **fields: Any) -> str:
        """Create a row locally at stamp `at` and queue its upsert.

        A command that writes several rows at one instant, as the web client's split does,
        stamps them all with one reading of the device clock.

        Args:
            table: The synced table name.
            at: The stamp this device writes, already read from its clock.
            **fields: The row's data fields, and any local-only fields such as `state`.

        Returns:
            str: The new row's id.
        """
        self._created += 1
        id_ = self.ids.new(f"{self.name}:{self._created}")
        self._write_upsert(
            table=table, id_=id_, stamped=at, fields={"created_at": at.isoformat(), **fields}
        )
        return id_

    def record_event(self, table: str, now: datetime, **fields: Any) -> str:
        """Queue a history row's insert, as the web client's `recordEvent` does.

        The row waits only in the outbox: the server never returns history in a pull, so the
        device keeps it in `events` once a push stores it.

        Args:
            table: The history table name.
            now: The true time of the write.
            **fields: The row's data fields.

        Returns:
            str: The new row's id.
        """
        self._created += 1
        id_ = self.ids.new(f"{self.name}:{self._created}")
        created_at = self.clock.stamp(now).isoformat()
        self._enqueue(
            {
                "table": table,
                "op": "upsert",
                "id": id_,
                "updated_at": created_at,
                "data": {"created_at": created_at, **fields},
            }
        )
        return id_

    def upsert(self, table: str, id_: str, now: datetime, **fields: Any) -> None:
        """Merge fields into a local row and queue its upsert with every data field.

        Args:
            table: The synced table name.
            id_: The row id.
            now: The true time of the write.
            **fields: The data fields to change.
        """
        self.upsert_at(table, id_, self.clock.stamp(now), **fields)

    def upsert_at(self, table: str, id_: str, at: datetime, **fields: Any) -> None:
        """Merge fields into a local row at stamp `at`, as `putRow` does, and queue its upsert.

        The row lands 1 ms after its stored stamp when `at` is not later, as `nextUpdatedAt`.

        Args:
            table: The synced table name.
            id_: The row id.
            at: The stamp this device writes, already read from its clock.
            **fields: The data fields to change.
        """
        stored = self.rows.get((table, id_), {}).get("updated_at")
        stamped = _next_updated_at(stored, at)
        self._write_upsert(table=table, id_=id_, stamped=stamped, fields=fields)

    def delete(self, table: str, id_: str, now: datetime) -> None:
        """Mark a local row and its dependents deleted, and queue the row's delete.

        The delete names every dependent it tombstoned in `cascaded`. A dependent with a queued
        change gets its own delete too, as the client's `tombstone` does.

        Args:
            table: The synced table name.
            id_: The row id.
            now: The true time of the write.
        """
        if self.rows.get((table, id_), {}).get("deleted_at") is not None:
            return
        self.delete_at(table, id_, self.clock.stamp(now))

    def delete_at(self, table: str, id_: str, at: datetime) -> None:
        """Delete a live local row at stamp `at`, as `delete` does, for a command with one instant.

        The caller picks a live row, as `delete` and a split's loop moves do.

        Args:
            table: The synced table name.
            id_: The row id.
            at: The stamp this device writes, already read from its clock.
        """
        key = (table, id_)
        stamp = self._tombstone(key=key, at=at)
        self._enqueue({"table": table, "op": "delete", "id": id_, "updated_at": stamp})
        cascaded = self._tombstone_dependents(table=table, id_=id_, at=at)
        self._name_cascaded(key=key, cascaded=cascaded)

    def _tombstone(self, key: RowKey, at: datetime) -> str:
        row = self.rows.setdefault(key, {"id": key[1]})
        stamp = _next_updated_at(row.get("updated_at"), at).isoformat()
        row["deleted_at"] = stamp
        row["updated_at"] = stamp
        return stamp

    def _tombstone_dependents(self, table: str, id_: str, at: datetime) -> list[dict[str, str]]:
        """Tombstone the row's live dependents, grandchildren too, and return a ref to each."""
        cascaded: list[dict[str, str]] = []
        for child, column in LOCAL_CASCADES.get(table, ()):
            if (table, child) == ("tunes", "recordings"):
                self._unfile_held_split_parents(tune=id_, at=at)
            matched = [
                key for key, row in self.rows.items() if key[0] == child and row.get(column) == id_
            ]
            for key in matched:
                was_live = self.rows[key].get("deleted_at") is None
                if was_live:
                    stamp = self._tombstone(key=key, at=at)
                    # A queued change becomes the row's own delete, in place: the server may
                    # still hold the row under another parent, which this cascade never reaches.
                    if key in self.outbox:
                        self._enqueue(
                            {"table": child, "op": "delete", "id": key[1], "updated_at": stamp}
                        )
                cascaded.extend(self._tombstone_dependents(table=child, id_=key[1], at=at))
                # A dependent's ref follows its own children's, as `tombstoneTune` and
                # `tombstoneTuneRecordings` list them.
                if was_live:
                    cascaded.append({"table": child, "id": key[1]})
        return cascaded

    def waiting_split_parents(self, excluded: frozenset[str] = frozenset()) -> set[str]:
        """Return the parents of every live piece still waiting for its cut, as `waitingParentIds`.

        Such a parent keeps its audio, so the web client refuses to delete it.

        Args:
            excluded: Ids of pieces about to be deleted, which no longer hold their parent.

        Returns:
            set[str]: The ids of the recordings those pieces were split from.
        """
        return {
            row["split_from_id"]
            for (table, id_), row in self.rows.items()
            if table == "recordings"
            and row.get("split_from_id") is not None
            and row.get("deleted_at") is None
            and row.get("state") == "processing"
            and id_ not in excluded
        }

    def holds_split_audio(self, recording: str, waiting: set[str]) -> bool:
        """Return whether a recording's audio must stay, as the web client's `holdsSplitAudio`.

        Args:
            recording: The recording id.
            waiting: The ids from `waiting_split_parents`.

        Returns:
            bool: True when the recording has not failed and a waiting piece plays from it.
        """
        return self.rows["recordings", recording].get("state") != "failed" and recording in waiting

    def _unfile_held_split_parents(self, tune: str, at: datetime) -> None:
        """Unfile the tune's live recordings a waiting piece plays from, as `tombstoneTuneRecordings`.

        A piece filed under the same tune goes with it, so it holds no parent.
        """
        filed = [
            id_
            for id_ in self.live("recordings")
            if self.rows["recordings", id_].get("tune_id") == tune
        ]
        waiting = self.waiting_split_parents(excluded=frozenset(filed))
        for id_ in filed:
            if self.holds_split_audio(id_, waiting):
                self.upsert_at("recordings", id_, at, tune_id=None)

    def _name_cascaded(self, key: RowKey, cascaded: list[dict[str, str]]) -> None:
        """Put `cascaded` on the deleted row's queued change, as the web client's `nameCascaded`.

        A deleted row with no queued change gets a delete at its stored stamp, which changes
        nothing on the server and still carries the refs.

        Raises:
            ValueError: When the row has no queued change and is not deleted locally.
        """
        if not cascaded:
            return
        pending = self.outbox.get(key)
        if pending is not None:
            self._enqueue({**pending, "cascaded": cascaded})
            return
        row = self.rows.get(key)
        if row is None or row.get("deleted_at") is None:
            msg = f"expected {key} to be deleted locally, got {row!r}"
            raise ValueError(msg)
        self._enqueue(
            {
                "table": key[0],
                "op": "delete",
                "id": key[1],
                "updated_at": row["updated_at"],
                "cascaded": cascaded,
            }
        )

    def _enqueue(self, change: dict[str, Any]) -> None:
        """Queue `change` as the row's one change, as the web client's `enqueue` does.

        A change replacing a queued one takes its outbox position and keeps every ref the
        old one named in `cascaded`, since those rows stay deleted locally whatever the new
        change is. Duplicates are dropped, earlier refs first, cut to `MAX_CASCADED_ROWS`.
        A delete of a row with local cascades always carries `cascaded`, even empty, since the
        server reads a list as every row the device deleted and a missing one as a client that
        names none.
        """
        key = (change["table"], change["id"])
        earlier = self.outbox.get(key, {}).get("cascaded", [])
        merged: dict[tuple[str, str], dict[str, str]] = {}
        for ref in [*earlier, *change.pop("cascaded", [])]:
            merged[ref["table"], ref["id"]] = ref
        refs = list(merged.values())[:MAX_CASCADED_ROWS]
        names_rows = refs or (change["op"] == "delete" and change["table"] in LOCAL_CASCADES)
        self.outbox[key] = {**change, "cascaded": refs} if names_rows else change

    async def push(self, client: httpx2.AsyncClient, headers: dict[str, str]) -> list[dict]:
        """Send the outbox as one batch and apply each result as the web client does.

        Args:
            client: The API client.
            headers: The account's auth headers.

        Returns:
            list[dict]: The push results, in batch order.
        """
        batch = list(self.outbox.values())
        self.outbox.clear()
        results = await helpers.push(client, headers, *batch)
        for sent, result in zip(batch, results, strict=True):
            key = (sent["table"], sent["id"])
            if TABLES[sent["table"]].append_only:
                # A refused event is dropped: the server keeps no copy of it, so the local one
                # would count only on this device.
                if result["status"] == "applied":
                    self.events[sent["id"]] = {"id": sent["id"], **sent["data"]}
            elif result["status"] != "invalid":
                # The result restores only the pushed row: dependents it named in `cascaded`
                # come back live through the pull, if the server still holds them live.
                self._store(key=key, row=result["row"])
            elif sent["op"] == "upsert":
                self.refused.add(key)
            # A refused delete names a row the server never stored, so nothing is lost.
        return results

    async def pull(self, client: httpx2.AsyncClient, headers: dict[str, str]) -> None:
        """Page the pull from this device's cursor until no page is left, as `applyPullPage` does.

        A pulled row replaces the local copy and drops a pending upsert, unless that change is
        newer than the pulled row, which then waits for the next push. A pending delete, or a
        pending upsert that names rows in `cascaded`, always stays queued: it carries rows
        tombstoned locally that only the server's answer to it restores.

        Args:
            client: The API client.
            headers: The account's auth headers.
        """
        while True:
            page = await helpers.pull(client=client, headers=headers, since=self.since)
            for entry in page["rows"]:
                key = (entry["table"], entry["row"]["id"])
                pending = self.outbox.get(key)
                if pending is not None and parse_stamp(pending["updated_at"]) > parse_stamp(
                    entry["row"]["updated_at"]
                ):
                    continue
                self._store(key=key, row=entry["row"])
                if (
                    pending is not None
                    and pending["op"] != "delete"
                    and not pending.get("cascaded")
                ):
                    del self.outbox[key]
            self.since = page["next_since"]
            if not page["has_more"]:
                return

    def _store(self, key: RowKey, row: dict[str, Any]) -> None:
        # The server now holds this row, so an earlier refusal no longer explains a copy of it.
        self.rows[key] = row
        self.refused.discard(key)

    def _write_upsert(
        self, table: str, id_: str, stamped: datetime, fields: dict[str, Any]
    ) -> None:
        key = (table, id_)
        row = self.rows.setdefault(key, {"id": id_})
        row.update(fields)
        row["updated_at"] = stamped.isoformat()
        data_fields = TABLES[table].data_schema.model_fields
        self._enqueue(
            {
                "table": table,
                "op": "upsert",
                "id": id_,
                "updated_at": row["updated_at"],
                "data": {name: value for name, value in row.items() if name in data_fields},
            }
        )


async def server_rows(
    client: httpx2.AsyncClient, headers: dict[str, str]
) -> dict[RowKey, dict[str, Any]]:
    """Return every row the account's pull holds, as the reference every device must match.

    Args:
        client: The API client.
        headers: The account's auth headers.

    Returns:
        dict[RowKey, dict[str, Any]]: Each pulled row by table and id.
    """
    reader = server_reader()
    await reader.pull(client, headers)
    return reader.rows


def server_reader() -> SimulatedDevice:
    """Return a device that never writes, whose pulls mirror the server's rows.

    Returns:
        SimulatedDevice: A device with an empty outbox and no rows yet.
    """
    return SimulatedDevice("server", DeviceClock(timedelta(0)), IdFactory(uuid.uuid4()))


# Fields that name the account, which differs between two runs of one scenario.
_ACCOUNT_FIELDS = frozenset({"server_seq", "user_id", "owner_user_id", "added_by_user_id"})


def comparable(
    rows: dict[RowKey, dict[str, Any]], ids: IdFactory, account: str
) -> dict[tuple[str, str], dict[str, Any]]:
    """Return the live `rows` with every id named by origin, to compare two accounts' runs.

    Each id `ids` made becomes its readable name, in keys and in field values, lists included.
    The account's settings id becomes `"settings"`. Fields that name the account, and
    `server_seq`, are dropped. Deleted rows are left out, so a tombstone and a missing row
    compare equal.

    Args:
        rows: Rows by table and id, such as from `server_rows`.
        ids: The factory that made the run's ids.
        account: The run's Clerk user id.

    Returns:
        dict[tuple[str, str], dict[str, Any]]: Each live row by table and readable name.
    """
    settings = helpers.settings_uid(account)

    def named(value: Any) -> Any:
        if isinstance(value, list):
            return [named(item) for item in value]
        if not isinstance(value, str):
            return value
        if value == settings:
            return "settings"
        return ids.logical(value) or value

    return {
        (table, named(id_)): {
            name: named(value) for name, value in row.items() if name not in _ACCOUNT_FIELDS
        }
        for (table, id_), row in rows.items()
        # Users see only live rows, and the agreement property already checks every device
        # against the server's tombstones, so a tombstone's stamps and fields are not compared.
        if row.get("deleted_at") is None
    }


async def server_events(
    client: httpx2.AsyncClient, headers: dict[str, str]
) -> dict[str, dict[str, Any]]:
    """Return every history row the account's events pull holds, by id.

    Args:
        client: The API client.
        headers: The account's auth headers.

    Returns:
        dict[str, dict[str, Any]]: Each history row by id, every history table together.

    Raises:
        AssertionError: When the pull returns one id twice, since history is stored once.
    """
    events: dict[str, dict[str, Any]] = {}
    since = 0
    while True:
        response = await client.get(f"/v1/sync/events?since={since}", headers=headers)
        assert response.status_code == 200, response.text
        page = response.json()
        for entry in page["rows"]:
            id_ = entry["row"]["id"]
            if id_ in events:
                msg = f"events pull returned {entry['table']} row {id_} twice: {entry['row']!r}"
                raise AssertionError(msg)
            events[id_] = {"table": entry["table"], **entry["row"]}
        since = page["next_since"]
        if not page["has_more"]:
            return events


def assert_events_match_server(
    devices: list[SimulatedDevice], server: dict[str, dict[str, Any]]
) -> None:
    """Assert every history row a device holds is stored, with the fields the device sent.

    Fields compare through the table's data schema, since the server writes a stamp with `Z`
    where the device writes `+00:00`.

    Args:
        devices: The devices to check.
        server: The rows from `server_events`.

    Raises:
        AssertionError: Naming the device, the row id, and both values for the first mismatch.
    """
    for device in devices:
        for id_, local in device.events.items():
            stored = server.get(id_)
            if stored is None:
                msg = f"device {device.name} event {id_}: device has {local!r}, server has None"
                raise AssertionError(msg)
            schema = TABLES[stored["table"]].data_schema
            sent = schema.model_validate({k: v for k, v in local.items() if k != "id"})
            kept = schema.model_validate(
                {k: v for k, v in stored.items() if k in schema.model_fields}
            )
            if sent != kept:
                msg = (
                    f"device {device.name} event {id_}: device has {local!r}, server has {stored!r}"
                )
                raise AssertionError(msg)


def assert_devices_match_server(
    devices: list[SimulatedDevice], server: dict[RowKey, dict[str, Any]]
) -> None:
    """Assert each device holds every server row as the server does, and nothing else it kept.

    A device may keep a row the server lacks only when the server refused that row's upsert,
    or as a tombstone of a row deleted before any push reached the server.

    Args:
        devices: The devices to check.
        server: The rows from `server_rows`.

    Raises:
        AssertionError: Naming the device, the row key, and both values for the first mismatch.
    """
    for device in devices:
        for key, expected in server.items():
            local = device.rows.get(key)
            if local != expected:
                msg = (
                    f"device {device.name} row {key}: device has {local!r}, server has {expected!r}"
                )
                raise AssertionError(msg)
        for key, local in device.rows.items():
            if key in server or key in device.refused or local.get("deleted_at") is not None:
                continue
            msg = (
                f"device {device.name} row {key}: device has {local!r}, server has None,"
                " and its upsert was never refused"
            )
            raise AssertionError(msg)
