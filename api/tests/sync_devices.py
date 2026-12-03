"""Simulated client devices that write offline, push, and pull, for sync convergence tests.

Each device mirrors the current clients: it keeps local JSON copies of its rows, queues one
pending change per row, deletes a row along the published cascade edges as `deleteCascading`
does, tombstoning the dependents the edges delete and unfiling the ones they keep, applies push
results as `applyPushResults` does, and stores pulled rows as `applyPullPage` does. A delete
names every dependent it tombstoned in the deleted row's queued change, as `nameCascaded` does,
so the server re-sends any of them it still holds live. A device keeps a tune's rows through a
pull while a queued edit brings the tune back, and sends them again once the edit lands, as
`fixtures/revival` states. History rows, such as plays, wait in the outbox and are kept apart
from the synced rows once the server stores them.
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import TYPE_CHECKING, Any

from crosstune.schemas.common import MAX_CASCADED_ROWS
from crosstune.sync.tables import TABLE_ORDER, TABLES, cascade_edges
from tests import helpers

if TYPE_CHECKING:
    import httpx2

RowKey = tuple[str, str]
"""A `(table, id)` pair naming one synced row."""

_MIN_STEP = timedelta(milliseconds=1)

CASCADE_EDGES = cascade_edges()

# The tables whose delete walks cascade edges, so its queued delete always carries `cascaded`.
_CASCADING_TABLES = frozenset(edge["parent"] for edge in CASCADE_EDGES)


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


def _is_newer_than_local(local: dict[str, Any], returned: dict[str, Any]) -> bool:
    """Return whether the row the server returned is a newer write than the local copy.

    Call for a recording that comes back unfiled. A tune's delete unfiles a recording with its
    `updated_at` unchanged, and a push stored unfiled under a deleted tune comes back at its
    own stamp. So a newer returned row is another device's later write, and keeping the local
    tune would let a revival's re-send, stamped past that row, undo it.
    """
    return parse_stamp(returned["updated_at"]) > parse_stamp(local["updated_at"])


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

    def new_split(self, logical: str, at: datetime) -> str:
        """Return the split ID for `logical`, a UUIDv7 made at `at`, the same ID every time.

        Args:
            logical: A readable name for the split, such as `"a:split:<stamp>"`.
            at: When the device made the split.

        Returns:
            str: A UUIDv7 whose time is `at` and whose random bits come from `logical`.
        """
        value = str(helpers.uuid7_at(at, uuid.uuid5(self._namespace, logical).bytes))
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
        # The tunes a queued edit brings back, whose rows pulls keep live until the tune's push
        # result arrives, as the client's `revival_holds`.
        self.revival_holds: set[str] = set()
        # Each row whose queued change a revival or bring-back wrote, so its `updated_at` depends
        # on push order: a resend takes the current time, and a bring-back of a tune the time of
        # the user tune edit that started it. A later write of the musician's clears the mark.
        self.resent: set[RowKey] = set()
        # Each row the device holds as a tombstone it stamped itself, while a pull skipped the
        # server's tombstone during a revival: a kept row a failed revival deleted, or a row the
        # device deleted itself while its tune was held, before or after that pull. No later pull
        # carries the server's tombstone, since the pull cursor is past it.
        self.own_tombstones: set[RowKey] = set()
        # The rows of each held tune whose pulled tombstone or unfiling a pull skipped, until the
        # server confirms them or the revival ends.
        self.kept_copies: dict[str, set[RowKey]] = {}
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
        at = self._past_rows_it_deletes(table=table, id_=id_, at=at)
        stamp = self._tombstone(key=key, at=at)
        self._enqueue({"table": table, "op": "delete", "id": id_, "updated_at": stamp})
        cascaded = self._tombstone_dependents(table=table, id_=id_, at=at)
        self._name_cascaded(key=key, cascaded=cascaded)
        if table == "tunes":
            # A local delete of a held tune ends its revival.
            self._end_hold(id_)

    def _past_rows_it_deletes(self, table: str, id_: str, at: datetime) -> datetime:
        """Return `at`, or 1 ms after the newest stamp of the row or a row its cascade deletes.

        A device's wall clock runs past every row it has seen, so its delete is newer than each
        row the delete removes. The model's clocks tie and run on true time, so this keeps a
        delete from losing to a dependent stamped a moment later by another device, a clock skew
        last-write-wins does not settle. The device's clock moves up to the stamp it writes.
        """
        stamps: list[datetime] = []
        pending = [(table, id_)]
        while pending:
            parent_table, parent_id = pending.pop()
            row = self.rows.get((parent_table, parent_id), {})
            if row.get("updated_at") is not None:
                stamps.append(parse_stamp(row["updated_at"]))
            pending += [
                (edge["child"], key[1])
                for edge in CASCADE_EDGES
                if edge["parent"] == parent_table and edge["action"] == "delete"
                for key, child in self.rows.items()
                if key[0] == edge["child"]
                and child.get(edge["column"]) == parent_id
                and child.get("deleted_at") is None
            ]
        stamped = _strictly_after(max(stamps, default=None), at)
        self.clock.last = stamped if self.clock.last is None else max(self.clock.last, stamped)
        return stamped

    def delete_tune_with_recordings(self, tune: str, now: datetime) -> None:
        """Delete a live tune and the recordings filed under it, as `deleteTune` with the option.

        Each recording the delete can remove gets its own delete, naming its loops, ahead of the
        tune's. A split parent that a piece outside the delete still plays from stays, unfiled
        by the tune's delete.

        Args:
            tune: The tune id.
            now: The true time of the write.
        """
        at = self.clock.stamp(now)
        filed = [
            id_
            for id_ in self.live("recordings")
            if self.rows["recordings", id_].get("tune_id") == tune
        ]
        waiting = self.waiting_split_parents(excluded=frozenset(filed))
        for recording in filed:
            if not self.holds_split_audio(recording, waiting):
                self.delete_at("recordings", recording, at)
        self.delete_at("tunes", tune, at)

    def _tombstone(self, key: RowKey, at: datetime) -> str:
        row = self.rows.setdefault(key, {"id": key[1]})
        stamp = _next_updated_at(row.get("updated_at"), at).isoformat()
        row["deleted_at"] = stamp
        row["updated_at"] = stamp
        if any(key in kept for kept in self.kept_copies.values()):
            self.own_tombstones.add(key)
        return stamp

    def _tombstone_dependents(self, table: str, id_: str, at: datetime) -> list[dict[str, str]]:
        """Walk the cascade edges below the row, grandchildren too, as `deleteCascading` does.

        A dependent the edge keeps is unfiled in place to the state the server writes: the
        column cleared, `updated_at` unchanged, and no queued change. Every other live
        dependent is tombstoned. Return a ref to each tombstoned one.
        """
        cascaded: list[dict[str, str]] = []
        for edge in CASCADE_EDGES:
            if edge["parent"] != table:
                continue
            child, column = edge["child"], edge["column"]
            matched = [
                key for key, row in self.rows.items() if key[0] == child and row.get(column) == id_
            ]
            if edge["action"] == "unfile":
                for key in matched:
                    if self.rows[key].get("deleted_at") is None:
                        self.rows[key][column] = None
                continue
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
                # A dependent's ref follows its own children's, as `deleteCascading` lists them.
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
        self.resent.discard(key)
        earlier = self.outbox.get(key, {}).get("cascaded", [])
        merged: dict[tuple[str, str], dict[str, str]] = {}
        for ref in [*earlier, *change.pop("cascaded", [])]:
            merged[ref["table"], ref["id"]] = ref
        refs = list(merged.values())[:MAX_CASCADED_ROWS]
        names_rows = refs or (change["op"] == "delete" and change["table"] in _CASCADING_TABLES)
        self.outbox[key] = {**change, "cascaded": refs} if names_rows else change

    async def push(
        self, client: httpx2.AsyncClient, headers: dict[str, str], now: datetime
    ) -> list[dict]:
        """Send the outbox as one batch and apply each result as the web client does.

        Every change a result queues, such as a failed revival's tombstones, takes one clock
        reading. A revival's resends take the revived tune's stamp instead.

        Args:
            client: The API client.
            headers: The account's auth headers.
            now: The true time the results arrive.

        Returns:
            list[dict]: The push results, in batch order.
        """
        batch = list(self.outbox.values())
        self.outbox.clear()
        results = await helpers.push(client, headers, *batch)
        at = self.clock.stamp(now)
        # Only the musician's own user tune edit brings a tune back: a resend that meets a newer
        # delete starts no second revival, and counts as stale. So does an edit under a tune the
        # device holds deleted, as the clients bring a tune back only from a live local copy.
        live_tunes = set(self.live("tunes"))
        revivable = [
            (sent, result["revivable_tune_id"])
            for sent, result in zip(batch, results, strict=True)
            if result.get("revivable_tune_id") is not None
            and not sent.get("resent")
            and result["revivable_tune_id"] in live_tunes
        ]
        # A tune is brought back from the device's own copy, so these results go before a stale
        # result of the tune in the same batch replaces that copy with the server's tombstone.
        for sent, tune in revivable:
            self._bring_back_tune_of_user_tune(sent=sent, tune=tune)
        brought_back = {id(sent) for sent, _ in revivable}
        offered = {tune for _, tune in revivable}
        # Read before any result is stored, as the client reads the returned rows first.
        newer_unfiled = {
            (sent["table"], sent["id"])
            for sent, result in zip(batch, results, strict=True)
            if self._returns_newer_unfiled(sent=sent, result=result)
        }
        # In the server's table order, so a tune's revival settles before its recordings'
        # results are stored, as the client applies revivals before it stores any row.
        answered = sorted(
            zip(batch, results, strict=True), key=lambda pair: TABLE_ORDER.index(pair[0]["table"])
        )
        for sent, result in answered:
            key = (sent["table"], sent["id"])
            if TABLES[sent["table"]].append_only:
                # A refused event is dropped: the server keeps no copy of it, so the local one
                # would count only on this device.
                if result["status"] == "applied":
                    self.events[sent["id"]] = {"id": sent["id"], **sent["data"]}
            elif id(sent) in brought_back:
                continue
            elif result["status"] != "invalid":
                # The result restores only the pushed row: dependents it named in `cascaded`
                # come back live through the pull, if the server still holds them live.
                self._store(
                    key=key, row=self._kept_filed(key=key, row=result["row"], offered=offered)
                )
            elif sent["op"] == "upsert":
                self.refused.add(key)
            # A refused delete names a row the server never stored, so nothing is lost.
            if sent["table"] == "tunes" and sent["op"] == "upsert":
                self._finish_revival(
                    tune=sent["id"], result=result, at=at, newer_unfiled=newer_unfiled
                )
        return results

    def _returns_newer_unfiled(self, sent: dict[str, Any], result: dict[str, Any]) -> bool:
        """Return whether a result returns a recording filed here unfiled, as a newer write.

        Such a row is stored as returned, whether or not its tune is held or comes back in the
        same batch, so a revival never sends the recording again.
        """
        row = result.get("row")
        if sent["table"] != "recordings" or result["status"] == "invalid" or row is None:
            return False
        local = self.rows.get((sent["table"], sent["id"]), {})
        return (
            local.get("tune_id") is not None
            and row["tune_id"] is None
            and row["deleted_at"] is None
            and _is_newer_than_local(local=local, returned=row)
        )

    def _kept_filed(self, key: RowKey, row: dict[str, Any], offered: set[str]) -> dict[str, Any]:
        """Return a recording result's row, still filed under a tune this device brings back.

        A result that unfiles the recording keeps the local tune when that tune is held, or
        when this push's results offer to bring it back, as the client does. The revival's
        re-send then files the recording there again. A returned row newer than the local copy
        is stored as sent: see `_is_newer_than_local`.
        """
        if key[0] != "recordings" or row.get("tune_id") is not None:
            return row
        local = self.rows.get(key, {})
        tune = local.get("tune_id")
        if tune is None or (tune not in self.revival_holds and tune not in offered):
            return row
        return row if _is_newer_than_local(local=local, returned=row) else {**row, "tune_id": tune}

    def _bring_back_tune_of_user_tune(self, sent: dict[str, Any], tune: str) -> None:
        """Keep a user tune edit the tune's delete refused, and queue the tune to bring it back.

        As a user tune result with `revivable_tune_id`: the user tune's queued edit and local
        row stay, the local tune is queued stamped with that edit's own `updated_at`, so a newer
        tune delete from another device still wins, and the tune is held. A later
        stale result of the tune in the same batch stores the server's tombstone, while the
        queued upsert keeps the device's content and a later push brings the tune back.
        """
        self._enqueue(dict(sent))
        self._write_upsert(
            table="tunes", id_=tune, stamped=parse_stamp(sent["updated_at"]), fields={}
        )
        self.resent.add(("tunes", tune))
        self.revival_holds.add(tune)

    def _finish_revival(
        self, tune: str, result: dict[str, Any], at: datetime, newer_unfiled: set[RowKey]
    ) -> None:
        """Apply a tune upsert's result to its revival, as the client's revival rules do.

        The tune is back when the result is applied with `revived`, or, while the tune is held,
        when the result returns the tune live, applied or stale. Then the tune's rows are sent
        again, except those in `newer_unfiled`, and the hold ends. A held tune whose result returns
        it deleted, or is refused, drops the kept copies and ends the hold, unless an upsert of
        the tune is still queued to bring it back.
        """
        held = tune in self.revival_holds
        row = result.get("row")
        live = result["status"] != "invalid" and row is not None and row["deleted_at"] is None
        if (result["status"] == "applied" and result.get("revived")) or (held and live):
            self._end_hold(tune)
            self._resend_rows_of_revived_tune(
                tune=tune, revived_at=parse_stamp(row["updated_at"]), left_out=newer_unfiled
            )
        elif held:
            self._end_failed_revival(tune=tune, at=at)

    def _end_failed_revival(self, tune: str, at: datetime) -> None:
        """Drop a held tune's kept copies and end its hold, unless an upsert of it is still queued."""
        if tune in self.revival_holds and ("tunes", tune) not in self.outbox:
            self._drop_kept_copies(tune=tune, at=at)
            self._end_hold(tune)

    def _end_hold(self, tune: str) -> None:
        self.revival_holds.discard(tune)
        self.kept_copies.pop(tune, None)

    def _rows_under_tune(self, tune: str) -> list[RowKey]:
        """Return the tune's live user tunes, each followed by its list entries, links, recordings.

        The order of the published cascade edges, a row's own children right after it, rows of
        one table by id.
        """
        found: list[RowKey] = []

        def visit(table: str, id_: str) -> None:
            for edge in CASCADE_EDGES:
                if edge["parent"] != table or edge["child"] == "scans":
                    continue
                children = sorted(
                    key[1]
                    for key, row in self.rows.items()
                    if key[0] == edge["child"]
                    and row.get(edge["column"]) == id_
                    and row.get("deleted_at") is None
                )
                for child in children:
                    found.append((edge["child"], child))
                    if edge["action"] == "delete":
                        visit(edge["child"], child)

        visit("tunes", tune)
        return found

    def _resend_rows_of_revived_tune(
        self, tune: str, revived_at: datetime, left_out: set[RowKey]
    ) -> None:
        """Queue each live row under a revived tune, as the client resends them.

        Each row is stamped as `nextUpdatedAt` stamps it from the reviving tune's stamp: at
        least that stamp, which is past the tune's delete that tombstoned or unfiled the row,
        and past the row's own stored stamp. A delete or edit made after the revival still
        wins over the resend. A row in `left_out` is not sent again: the same batch returns it
        as another device's newer write, which is stored instead.
        """
        for table, id_ in self._rows_under_tune(tune):
            if (table, id_) in left_out:
                continue
            self.upsert_at(table, id_, revived_at)
            # Marked as a resend, so the server keeps a recording deleted since deleted, and a
            # later write of the musician's, which replaces the queued change, clears the mark.
            self.outbox[table, id_]["resent"] = True
            self.resent.add((table, id_))

    def _drop_kept_copies(self, tune: str, at: datetime) -> None:
        """Delete the rows a held tune kept, with nothing queued, as a failed revival does.

        The caller drops only when no upsert of the tune that could still bring it back is
        queued. Then a kept row is dropped only when it is unchanged and unconfirmed: it has no
        queued change, is still live locally, and the server has not sent it since the pull
        kept it. A kept recording is unfiled with its `updated_at` unchanged, as the server's
        delete left it. Every other kept row is deleted locally at `at`.
        """
        for key in sorted(self.kept_copies.get(tune, set())):
            row = self.rows[key]
            if key in self.outbox or row.get("deleted_at") is not None:
                continue
            if key[0] == "recordings":
                if row.get("tune_id") == tune:
                    row["tune_id"] = None
                continue
            self._tombstone(key=key, at=at)

    async def pull(self, client: httpx2.AsyncClient, headers: dict[str, str]) -> None:
        """Page the pull from this device's cursor until no page is left, as `applyPullPage` does.

        A pulled row replaces the local copy and drops a pending upsert, unless that change is
        newer than the pulled row, which then waits for the next push. A pending delete, or a
        pending upsert that names rows in `cascaded`, always stays queued: it carries rows
        tombstoned locally that only the server's answer to it restores. While a tune is held,
        its rows stay as `_held_tune_kept_by` says.

        Args:
            client: The API client.
            headers: The account's auth headers.
        """
        while True:
            page = await helpers.pull(client=client, headers=headers, since=self.since)
            held = self._held_tunes_for_pull(page["rows"])
            for entry in page["rows"]:
                key = (entry["table"], entry["row"]["id"])
                pending = self.outbox.get(key)
                if pending is not None and parse_stamp(pending["updated_at"]) > parse_stamp(
                    entry["row"]["updated_at"]
                ):
                    continue
                row = entry["row"]
                kept_for = self._held_tune_kept_by(held=held, table=entry["table"], row=row)
                if kept_for is not None and entry["table"] != "recordings":
                    if self.rows.get(key, {}).get("deleted_at") is not None:
                        self.own_tombstones.add(key)
                    elif entry["table"] != "tunes":
                        self.kept_copies.setdefault(kept_for, set()).add(key)
                    continue
                self._store(key=key, row=row if kept_for is None else {**row, "tune_id": kept_for})
                if kept_for is not None:
                    self.kept_copies.setdefault(kept_for, set()).add(key)
                if (
                    pending is not None
                    and pending["op"] != "delete"
                    and not pending.get("cascaded")
                ):
                    del self.outbox[key]
            self.revival_holds = held
            self.since = page["next_since"]
            if not page["has_more"]:
                return

    def _newer_edit_queued(self, key: RowKey, pulled_updated_at: str) -> bool:
        """Return whether the musician's own upsert of the row, newer than the pulled row, is queued.

        A resend is not the musician's edit, so it never starts a hold.
        """
        pending = self.outbox.get(key)
        return (
            pending is not None
            and pending["op"] == "upsert"
            and not pending.get("resent")
            and parse_stamp(pending["updated_at"]) > parse_stamp(pulled_updated_at)
        )

    def _held_tunes_for_pull(self, rows: list[dict[str, Any]]) -> set[str]:
        """Return the tunes a pull page keeps live, as the client's `heldTuneIdsForPull`.

        Those already held, and each tune whose pulled tombstone is older than a queued upsert of
        the tune or of one of its user tunes.
        """
        held = set(self.revival_holds)
        for entry in rows:
            if entry["table"] != "tunes" or entry["row"]["deleted_at"] is None:
                continue
            tune, deleted_at = entry["row"]["id"], entry["row"]["updated_at"]
            user_tunes = [
                key
                for key, row in self.rows.items()
                if key[0] == "user_tunes" and row.get("tune_id") == tune
            ]
            if any(
                self._newer_edit_queued(key, deleted_at) for key in [("tunes", tune), *user_tunes]
            ):
                held.add(tune)
        return held

    def _held_tune_kept_by(self, held: set[str], table: str, row: dict[str, Any]) -> str | None:
        """Return the held tune a pulled row would take a kept row from, or None to store it.

        As the client's `rowKeptForRevival`: a pull skips the tombstone of a held tune, and
        those of its user tunes, their list entries, and its links, and stores a live recording
        the delete unfiled still filed under the held tune. A pulled recording newer than the
        local copy is stored as sent: see `_is_newer_than_local`.
        """
        if not held:
            return None
        local = self.rows.get((table, row["id"]), {})
        match table:
            case "tunes":
                tune = row["id"]
            case "user_tunes" | "recording_links":
                tune = local.get("tune_id")
            case "list_items":
                user_tune = self.rows.get(("user_tunes", local.get("user_tune_id")), {})
                tune = user_tune.get("tune_id")
            case "recordings":
                tune = local.get("tune_id")
                unfiled = row["tune_id"] is None and row["deleted_at"] is None
                kept = (
                    unfiled and tune in held and not _is_newer_than_local(local=local, returned=row)
                )
                return tune if kept else None
            case _:
                return None
        return tune if row["deleted_at"] is not None and tune in held else None

    def _store(self, key: RowKey, row: dict[str, Any]) -> None:
        # The server now holds this row, so an earlier refusal no longer explains a copy of it.
        self.rows[key] = row
        self.refused.discard(key)
        self.own_tombstones.discard(key)
        for kept in self.kept_copies.values():
            kept.discard(key)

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
    rows: dict[RowKey, dict[str, Any]],
    ids: IdFactory,
    account: str,
    resent: frozenset[tuple[str, str]] = frozenset(),
) -> dict[tuple[str, str], dict[str, Any]]:
    """Return the live `rows` with every id named by origin, to compare two accounts' runs.

    Each id `ids` made becomes its readable name, in keys and in field values, lists included.
    The account's settings id becomes `"settings"`. Fields that name the account, and
    `server_seq`, are dropped. So is `updated_at` of each row in `resent`, which a revival
    stamped when it ran. Deleted rows are left out, so a tombstone and a missing row compare
    equal.

    Args:
        rows: Rows by table and id, such as from `server_rows`.
        ids: The factory that made the run's ids.
        account: The run's Clerk user id.
        resent: The `(table, readable name)` of each row a revival sent again, in either run.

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

    def fields(key: tuple[str, str], row: dict[str, Any]) -> dict[str, Any]:
        dropped = _ACCOUNT_FIELDS | {"updated_at"} if key in resent else _ACCOUNT_FIELDS
        return {name: named(value) for name, value in row.items() if name not in dropped}

    return {
        (table, named(id_)): fields((table, named(id_)), row)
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
    or as a tombstone of a row deleted before any push reached the server. A tombstone in
    `own_tombstones` the device stamped itself, so it matches any server tombstone.

    Args:
        devices: The devices to check.
        server: The rows from `server_rows`.

    Raises:
        AssertionError: Naming the device, the row key, and both values for the first mismatch.
    """
    for device in devices:
        for key, expected in server.items():
            local = device.rows.get(key)
            if key in device.own_tombstones and expected.get("deleted_at") is not None:
                continue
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
