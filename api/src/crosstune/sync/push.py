"""Apply a batch of client changes with per-row last-write-wins."""

from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING, Any, cast

import asyncpg
from pydantic import TypeAdapter, ValidationError
from sqlalchemy import case, func, or_, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm.util import identity_key

from crosstune.billing.access import access_for
from crosstune.db.base import all_uuid, any_uuid, next_server_seq, utc_now
from crosstune.db.locks import lock_user
from crosstune.db.session import request_runner_wake
from crosstune.models import List, ListItem
from crosstune.schemas.common import CHANGE_RESULTS, Change, ChangeResult
from crosstune.sync.rules import RULES, RowRules, delete_applies
from crosstune.sync.tables import (
    TABLE_ORDER,
    TABLES,
    SyncedRow,
    TableSpec,
    cascade_edges,
    cascade_values,
    delete_judged_at,
    direct_delete_values,
    live_values,
    refile_values,
    resent_update_values,
    row_to_dict,
    scrub_values,
    stale_upsert_values,
    stamp_values,
    stored_unfiled_values,
    unfile_values,
)
from crosstune.vocabulary import SERVER_WRITTEN

# How far past server time a client's updated_at may run. A later stamp is cut to this
# ceiling, so a device whose clock runs fast cannot win every conflict until real time
# catches up with it.
CLIENT_CLOCK_TOLERANCE = timedelta(minutes=5)

_DATETIME = TypeAdapter(datetime)

if TYPE_CHECKING:
    import uuid
    from collections.abc import Iterable, Mapping

    from sqlalchemy import ColumnElement, Select
    from sqlalchemy.ext.asyncio import AsyncSession

    from crosstune.billing.access import Access
    from crosstune.config import Settings
    from crosstune.links.resolve import ResolvedLink
    from crosstune.vocabulary import TableName


async def apply_push(
    session: AsyncSession,
    user_id: uuid.UUID,
    changes: list[Change],
    settings: Settings,
    resolved_links: Mapping[str, ResolvedLink] | None = None,
    lock_wait_seconds: float | None = None,
) -> list[ChangeResult]:
    """Apply changes grouped by table in dependency order. Returns results in the input order.

    Args:
        session: The request's session; the caller commits.
        user_id: The pushing user.
        changes: The batch, in client order.
        settings: Source of the plan sizes the user's access resolves against.
        resolved_links: What each untitled link URL resolved to before the transaction, or
            None to store untitled links as pushed. A URL missing from it is stored in its
            offline form.
        lock_wait_seconds: How long to wait on the user's lock before refusing, or None to
            wait as long as another push holds it.
    """
    # Serializes this user's concurrent pushes so server_seq is assigned in commit order,
    # matching the order a pull cursor relies on. Released automatically when the request's
    # transaction ends.
    await lock_user(session, user_id, wait_seconds=lock_wait_seconds)
    # Resolved under the lock, so a grant change commits wholly before or after this push.
    access = await access_for(session, user_id, settings)
    ceiling = utc_now() + CLIENT_CLOCK_TOLERANCE
    changes = [_capped(change=change, ceiling=ceiling) for change in changes]

    grouped: dict[TableName, list[tuple[int, Change]]] = defaultdict(list)
    for index, change in enumerate(changes):
        grouped[change.table].append((index, change))

    results: dict[int, ChangeResult] = {}
    for table in TABLE_ORDER:
        spec = TABLES[table]
        entries = grouped.get(table, [])
        if not spec.pushable:
            for index, change in entries:
                results[index] = _invalid(change, SERVER_WRITTEN)
            continue
        # Held for the group: the identity map keeps rows only while something refers to them.
        _held = await _prefetch(session, spec, [change for _, change in entries])
        rules = RULES.get(table, RowRules)
        await rules.prepare_group(session, user_id, [change for _, change in entries], changes)
        if rules.defers_overlaps:
            await _apply_deferring_overlaps(session, spec, user_id, entries, results, access)
        else:
            for index, change in entries:
                if spec.append_only:
                    results[index] = await _insert(session, spec, user_id, change, access)
                elif change.op == "upsert":
                    results[index] = await _upsert(
                        session, spec, user_id, change, resolved_links, access
                    )
                else:
                    results[index] = await _delete(session, spec, user_id, change, access)
        await _refile_under_live_parents(session, spec, entries, results, user_id)
        await rules.settle(session, user_id)
    ordered = [results[i] for i in range(len(changes))]
    await _resend_related(session, user_id, changes, ordered)
    return ordered


def _capped(change: Change, ceiling: datetime) -> Change:
    """Cut a change's updated_at and created_at to the ceiling, the latest time a client clock may claim.

    Both stamps share the ceiling, so a fast clock's create still reads as untouched and a
    later edit, capped to a later ceiling, reads as an edit.
    """
    capped: dict[str, Any] = {}
    if change.updated_at > ceiling:
        capped["updated_at"] = ceiling
    created_at = _pushed_created_at(change)
    if created_at is not None and created_at > ceiling:
        capped["data"] = {**(change.data or {}), "created_at": ceiling}
    return change.model_copy(update=capped) if capped else change


def _pushed_created_at(change: Change) -> datetime | None:
    """The change's created_at, read as UTC when it has no zone, or None when it has none."""
    if not change.data or "created_at" not in change.data:
        return None
    try:
        created_at = _DATETIME.validate_python(change.data["created_at"])
    except ValidationError:
        # Left as pushed, so validation refuses the change and names the field.
        return None
    return created_at if created_at.tzinfo else created_at.replace(tzinfo=UTC)


async def _prefetch(session: AsyncSession, spec: TableSpec, changes: list[Change]) -> list[object]:
    """Load the group's stored rows and the parents its changes name, one query per table.

    The ownership checks and table rules read rows one id at a time through `session.get`,
    which the identity map then answers without a round trip each. Earlier groups have
    already written, so a parent this push created or changed loads in its current state.
    Parents come from the validated fields, the same ids `_parents_owned` checks, so a list
    over its schema cap never reaches the query.
    """
    if not changes:
        return []
    wanted: dict[TableName, set[uuid.UUID]] = defaultdict(set)
    wanted[spec.name].update(change.id for change in changes)
    for change in changes:
        data, rejection = _validated(spec, change)
        if rejection:
            continue
        for column, parent_table in spec.parents:
            wanted[parent_table].update(_parent_ids(data.get(column)))
    loaded: list[object] = []
    for table, ids in wanted.items():
        model: Any = TABLES[table].model
        loaded.extend(await session.scalars(select(model).where(model.id.in_(ids))))
    return loaded


def _parent_ids(value: uuid.UUID | list[uuid.UUID] | None) -> list[uuid.UUID]:
    """The ids a validated parent column holds, which is none, one id, or a list of them."""
    if value is None:
        return []
    return value if isinstance(value, list) else [value]


async def _apply_deferring_overlaps(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    entries: list[tuple[int, Change]],
    results: dict[int, ChangeResult],
    access: Access,
) -> None:
    """Apply a batch's changes so a row never loses room another change in it frees.

    An outbox entry keeps its first position when its row is written again, so a loop can
    arrive ahead of the delete or the shrink that made room for it. Deletes go first, then
    each upsert that still overlaps a live row waits while the others land; once a pass
    makes no progress, the rest are applied and cut to their free stretch.
    """
    for index, change in entries:
        if change.op != "upsert":
            results[index] = await _delete(session, spec, user_id, change, access)
    pending = [(index, change) for index, change in entries if change.op == "upsert"]
    while pending:
        waiting: list[tuple[int, Change]] = []
        for index, change in pending:
            if await _overlaps(session, spec, user_id, change, access):
                waiting.append((index, change))
            else:
                results[index] = await _upsert(session, spec, user_id, change, None, access)
        if len(waiting) == len(pending):
            for index, change in waiting:
                results[index] = await _upsert(session, spec, user_id, change, None, access)
            return
        pending = waiting


async def _overlaps(
    session: AsyncSession, spec: TableSpec, user_id: uuid.UUID, change: Change, access: Access
) -> bool:
    """Whether a pushed row's own rules say it overlaps a live row, judged before any clamp."""
    data, rejection = _validated(spec, change)
    if rejection:
        return False
    return await _rules(session, spec.name, user_id, change, None, access).overlaps(data)


def _rules(
    session: AsyncSession,
    table: TableName,
    user_id: uuid.UUID,
    change: Change,
    resolved_links: Mapping[str, ResolvedLink] | None,
    access: Access,
) -> RowRules:
    return RULES.get(table, RowRules)(session, user_id, change, resolved_links, access)


def _invalid(change: Change, reason: str) -> ChangeResult:
    result: Any = CHANGE_RESULTS[change.table]
    return result(table=change.table, id=change.id, status="invalid", reason=reason)


def _result(
    spec: TableSpec,
    change: Change,
    status: str,
    current: SyncedRow,
    *,
    revived: bool = False,
    revivable_tune_id: uuid.UUID | None = None,
) -> ChangeResult:
    # The result and row types vary by table at runtime, so their fields aren't statically known.
    row_schema: Any = spec.row_schema
    result: Any = CHANGE_RESULTS[change.table]
    # Only the tunes result has a revived field, and only the user_tunes result a revivable one.
    extra: dict[str, Any] = {"revived": True} if revived else {}
    if revivable_tune_id is not None:
        extra["revivable_tune_id"] = revivable_tune_id
    return result(
        table=change.table,
        id=change.id,
        status=status,
        row=row_schema.model_validate(row_to_dict(current)),
        **extra,
    )


async def _fetch_owned(
    session: AsyncSession, spec: TableSpec, row_id: uuid.UUID, user_id: uuid.UUID
) -> SyncedRow | None:
    """The row with this id if the caller owns it, else None."""
    # spec.model varies by table at runtime; every synced model carries the SyncedRow columns.
    row = cast("SyncedRow | None", await session.get(spec.model, row_id))
    if row is None:
        return None
    if spec.owner_column is not None:
        return row if spec.row_owned_by(row, user_id) else None
    # list_items: owned when its list is owned.
    parent = await session.get(List, cast("ListItem", row).list_id)
    return row if parent is not None and parent.user_id == user_id else None


@dataclass(frozen=True)
class _ParentRefusal:
    """Why a change's parents refuse it, in which column, and when the parent was deleted.

    parent_absent is true when no account holds the parent, such as a tune a device made and
    deleted before its first push.
    parent_deleted_at is the parent's first delete, which its cascade stamped on the rows it
    reached. parent_latest_delete_at is the parent tombstone's updated_at, which a repeated
    delete moves. Both are None when the parent is missing or not the caller's.
    """

    reason: str
    column: str
    parent_deleted_at: datetime | None
    parent_latest_delete_at: datetime | None = None
    parent_absent: bool = False

    @property
    def parent_deleted(self) -> bool:
        """Whether the parent exists and is the caller's but is deleted."""
        return self.parent_deleted_at is not None


async def _parents_owned(
    session: AsyncSession, spec: TableSpec, data: dict[str, Any], user_id: uuid.UUID
) -> _ParentRefusal | None:
    """Return a refusal when a referenced parent is missing, deleted, or not the caller's.

    A deleted parent still counts as owned in a column that accepts one: a loop is stored
    deleted instead, so a device that made it before learning of the delete gets a
    tombstone back, and an event is history a device can push after an offline delete.

    An absent parent passes in a column that accepts one. The group's prefetch already
    loaded every parent the server holds, so the identity map answers without a query.
    """
    for column, parent_table in spec.parents:
        target = TABLES[parent_table]
        # A null column, such as an unfiled recording's tune, names nothing to own.
        for parent_id in _parent_ids(data.get(column)):
            key = identity_key(target.model, parent_id)
            absent = key not in session.identity_map
            if absent and column in spec.absent_parents:
                continue
            parent = await _fetch_owned(session, target, parent_id, user_id)
            if parent is None:
                return _ParentRefusal(
                    reason=f"{column} does not reference one of your {parent_table}",
                    column=column,
                    parent_deleted_at=None,
                    parent_absent=absent,
                )
            if parent.deleted_at is not None and column not in spec.deleted_parents:
                return _ParentRefusal(
                    reason=f"{column} does not reference one of your {parent_table}",
                    column=column,
                    parent_deleted_at=parent.deleted_at,
                    parent_latest_delete_at=parent.updated_at,
                )
    return None


def _validated(spec: TableSpec, change: Change) -> tuple[dict[str, Any], ChangeResult | None]:
    """The change's fields, validated, with every key a pulled row carries that a push cannot write dropped.

    Dropped rather than refused, so a client that echoes pulled fields it does not know
    still syncs.
    """
    row_only = spec.row_schema.model_fields.keys() - spec.data_schema.model_fields.keys()
    data = {key: value for key, value in (change.data or {}).items() if key not in row_only}
    try:
        return spec.data_schema.model_validate(data).model_dump(), None
    except ValidationError as exc:
        fields = ", ".join(".".join(str(p) for p in e["loc"]) or "body" for e in exc.errors())
        return {}, _invalid(change, f"invalid fields: {fields}")


@dataclass(frozen=True)
class _CheckedChange:
    """A change's validated fields, or why it is refused, and the server-only values it writes.

    unfiled_from holds the values naming each deleted or absent parent the fields were
    cleared of, for a write stored unfiled under it.
    """

    data: dict[str, Any]
    rejection: ChangeResult | None
    unfiled_from: dict[str, Any]


async def _checked(
    session: AsyncSession, spec: TableSpec, user_id: uuid.UUID, change: Change, rules: RowRules
) -> _CheckedChange:
    """The change's validated fields, or a rejection when they or their parents fail.

    A write to a row the server holds, refused only because its parent is deleted, comes
    back stale with the stored row. The device missed the delete, and a stale result is
    the one answer that makes it store the server's row. A deleted or absent parent in one
    of the table's unfiled columns is cleared instead, unless that parent's delete reached
    the stored row and the change brings no split to it.
    """
    data, rejection = _validated(spec, change)
    unfiled_from: dict[str, Any] = {}
    if rejection:
        return _CheckedChange(data, rejection, unfiled_from)
    refusal = await _parents_owned(session, spec, data, user_id)
    while refusal is not None and await _stores_unfiled(
        session, spec, user_id, change, data, refusal, rules
    ):
        unfiled_from.update(stored_unfiled_values(spec, refusal.column, data[refusal.column]))
        data[refusal.column] = None
        refusal = await _parents_owned(session, spec, data, user_id)
    if refusal is None:
        return _CheckedChange(data, None, unfiled_from)
    if refusal.parent_deleted:
        current = await _fetch_owned(session, spec, change.id, user_id)
        if current is not None:
            await session.refresh(current)
            stale = _result(
                spec,
                change,
                "stale",
                current,
                revivable_tune_id=rules.revivable_parent(
                    refusal.column, data, refusal.parent_latest_delete_at
                ),
            )
            return _CheckedChange(data, stale, unfiled_from)
    return _CheckedChange(data, _invalid(change, refusal.reason), unfiled_from)


async def _restamp(
    session: AsyncSession, spec: TableSpec, current: SyncedRow, **columns: Any
) -> SyncedRow:
    """Write `columns` over a stored row with a new server_seq, and return the row.

    Call this for a stamp a change carries that the row's state already reflects, such as
    a newer updated_at, an earlier created_at, or a deleted row's own delete, so the result
    does not depend on which write arrived first. The new server_seq sends the stamp to
    every device, so each judges later writes the same.
    """
    model: Any = spec.model
    return (
        await session.execute(
            update(model)
            .where(model.id == current.id)
            .values(**columns, server_seq=next_server_seq())
            .returning(model),
            execution_options={"populate_existing": True},
        )
    ).scalar_one()


@dataclass(frozen=True)
class _RowOutcome:
    """A change's result, and whether the row's stamp must stay where the result left it.

    keeps_stamp is true only for a stale change whose stamp would decide a later write the
    wrong way if it moved the row's updated_at: an edit the client resends once it brings
    its parent back, an upsert a deleted row refuses to revive on, and a delete the table's
    rules refuse.
    """

    result: ChangeResult
    keeps_stamp: bool = False


async def _with_newest_stamp(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    outcome: _RowOutcome,
) -> ChangeResult:
    """Move the row's updated_at up to the change's, unless the outcome keeps the stamp.

    Call this on every upsert and delete outcome, before the result is answered. A stale or
    repeated change newer than the stored row, such as an edit under a deleted parent or a
    second delete, leaves the row's state as it is, and later writes are judged against the
    newest write the server received, whichever order they arrive in. Only a moved stamp
    takes a new server_seq.

    Raises:
        LookupError: If the row the result names is no longer stored.
    """
    result = outcome.result
    if (
        outcome.keeps_stamp
        or result.status == "invalid"
        or cast("Any", result).row.updated_at >= change.updated_at
    ):
        return result
    current = await _fetch_owned(session, spec, change.id, user_id)
    if current is None:
        msg = f"expected {spec.name} row {change.id} to be stored, got none for {result.status}"
        raise LookupError(msg)
    current = await _restamp(
        session,
        spec,
        current,
        updated_at=change.updated_at,
        **stamp_values(spec, resent=change.resent),
    )
    return _result(spec, change, result.status, current)


async def _stores_unfiled(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    data: dict[str, Any],
    refusal: _ParentRefusal,
    rules: RowRules,
) -> bool:
    """Whether a change refused for its parent is stored with that column null instead.

    A parent no account holds was deleted before its first push, or arrives in a later one,
    which files the row under it.

    A device that moved the row under the parent never saw the parent's delete, so the
    delete did not reach the row. A stored row that names the parent and was deleted with
    it is one the parent's cascade reached, and a change no newer than that delete keeps
    the stale answer, whichever push arrives first, unless the change brings a split: a
    parent the cascade reaches with a waiting piece is unfiled instead, so a split that
    arrives after the delete revives the row unfiled. A newer change wins, as the cascade
    unfiles a row edited after the delete, unless the table's rules keep the row deleted.
    A row deleted on its own before the parent was not reached, so an edit to it goes
    through last-write-wins like any other.
    """
    if refusal.column not in spec.unfiled_parents:
        return False
    if refusal.parent_absent:
        return True
    if refusal.parent_deleted_at is None:
        return False
    stored = await _fetch_owned(session, spec, change.id, user_id)
    # A direct delete can share the parent delete's stamp, so a table that records whether
    # the parent removed the row asks that too.
    reached_by_parent_delete = (
        stored is not None
        and getattr(stored, refusal.column) == data[refusal.column]
        and stored.deleted_at == refusal.parent_deleted_at
        and (
            spec.deleted_by_parent_column is None or getattr(stored, spec.deleted_by_parent_column)
        )
    )
    if not reached_by_parent_delete:
        return True
    if change.updated_at <= refusal.parent_deleted_at:
        return rules.revives_unfiled(stored, data)
    return not rules.stays_deleted(stored, data)


def _owner(spec: TableSpec, user_id: uuid.UUID) -> dict[str, uuid.UUID]:
    return {spec.owner_column: user_id} if spec.owner_column is not None else {}


async def _write(
    session: AsyncSession, change: Change, stmt: Any, **execution_options: Any
) -> tuple[SyncedRow | None, ChangeResult | None]:
    """Run a write in a savepoint: the row it returned, or a rejection on a constraint or bad data.

    A value the database refuses comes back invalid rather than failing the push, since the
    client resends a failed push unchanged and would never get past it.
    """
    try:
        async with session.begin_nested():
            written = (
                await session.execute(stmt, execution_options=execution_options)
            ).scalar_one_or_none()
    except IntegrityError as exc:
        return None, _invalid(change, f"constraint violation: {exc.orig.__class__.__name__}")
    except DBAPIError as exc:
        refused = _refused_data(exc)
        if refused is None:
            raise
        return None, _invalid(change, f"invalid data: {refused.__class__.__name__}")
    return written, None


def _refused_data(exc: DBAPIError) -> BaseException | None:
    """The driver error behind `exc` when the database or driver refused a value, else None.

    The asyncpg dialect wraps both a server data exception (SQLSTATE class 22) and a value
    the driver cannot encode, such as an int outside int32, in a generic DBAPIError.
    """
    cause = exc.orig.__cause__ if exc.orig is not None else None
    # The driver's own encode error is a ValueError; asyncpg.DataError is the server's.
    if isinstance(cause, (asyncpg.exceptions.DataError, ValueError)):
        return cause
    return None


async def _upsert(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    resolved_links: Mapping[str, ResolvedLink] | None,
    access: Access,
) -> ChangeResult:
    rules = _rules(session, spec.name, user_id, change, resolved_links, access)
    outcome = await _upsert_row(session, spec, user_id, change, rules)
    result = await _with_newest_stamp(session, spec, user_id, change, outcome)
    if result.status != "invalid":
        await rules.answered(cast("Any", result).row)
    return result


async def _upsert_row(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    rules: RowRules,
) -> _RowOutcome:
    checked = await _checked(session, spec, user_id, change, rules)
    data = checked.data
    refused = await _refused_upsert(session, spec, user_id, change, rules, checked.rejection)
    if refused is not None:
        return refused
    await _keep_sticky(session, spec, user_id, change, data)
    reason = await rules.prepare(data)
    if reason:
        return _RowOutcome(_invalid(change, reason))

    values = {
        "deleted_at": None,
        **data,
        "id": change.id,
        "updated_at": change.updated_at,
        **_owner(spec, user_id),
        **live_values(spec),
        **checked.unfiled_from,
    }

    model: Any = spec.model
    stmt = insert(model).values(**values, server_seq=next_server_seq())
    excluded = stmt.excluded
    # Strictly newer wins, and only over a stored row the caller owns: for list_items that
    # is the stored row's list, since _parents_owned only checked the incoming parents.
    # Equal timestamps fall through to the no-op branch below.
    condition = (model.updated_at < excluded.updated_at) & spec.owned_by(user_id)
    stmt = stmt.on_conflict_do_update(
        index_elements=[model.id],
        set_=_conflict_updates(spec, excluded=excluded, values=values, resent=change.resent),
        where=condition,
    ).returning(model)

    # populate_existing, so a copy of the row already in the session takes the write.
    written, rejection = await _write(session, change, stmt, populate_existing=True)
    if rejection:
        return _RowOutcome(rejection)

    if written is not None:
        await rules.written(written)

    resolved = await _current_and_status(session, spec, user_id, change, written)
    if resolved is None:
        return _RowOutcome(_invalid(change, "id is not yours"))
    current, status = resolved
    pushed_created_at: datetime = data["created_at"]
    if written is None and current.created_at > pushed_created_at:
        # A stale or equal upsert's earlier creation, so devices agree on the earliest one.
        current = await _restamp(session, spec, current, created_at=pushed_created_at)

    if status == "applied":
        await rules.applied(current)
    elif status == "stale":
        current = await _keep_stale_edit(session, spec, change, current)
        await rules.stale(current, data)

    revived = status == "applied" and rules.revived(current, wrote=written is not None)
    return _RowOutcome(_result(spec, change, status, current, revived=revived))


async def _keep_stale_edit(
    session: AsyncSession, spec: TableSpec, change: Change, current: SyncedRow
) -> SyncedRow:
    """Write the server-only values a stale upsert leaves on the stored row, and return the row.

    Only server-only columns change, so the row keeps its server_seq.
    """
    values = stale_upsert_values(
        spec=spec, row=current, change_at=change.updated_at, resent=change.resent
    )
    if not values:
        return current
    model: Any = spec.model
    return (
        await session.execute(
            update(model).where(model.id == current.id).values(**values).returning(model),
            execution_options={"populate_existing": True},
        )
    ).scalar_one()


def _conflict_updates(
    spec: TableSpec, *, excluded: Any, values: dict[str, Any], resent: bool
) -> dict[str, Any]:
    """The column values an upsert writes over a stored row it is newer than.

    Args:
        spec: The upserted table.
        excluded: The insert's excluded row, which holds the pushed values.
        values: The values the insert writes.
        resent: Whether the change is a re-send.
    """
    model: Any = spec.model
    set_: dict[str, Any] = {
        k: getattr(excluded, k)
        for k in values
        if k not in ("id", "created_at") and k not in spec.insert_only
    }
    # A fixed column that a delete scrubbed takes the device's value when an upsert revives
    # the row, so the revived row never shows the placeholder.
    for k in spec.insert_only & spec.scrub.keys() & values.keys():
        set_[k] = case(
            (model.deleted_at.is_not(None), getattr(excluded, k)), else_=getattr(model, k)
        )
    # Devices that each create a row under one shared id, such as the derived settings id,
    # agree on the earliest creation whatever order their pushes arrive in.
    set_["created_at"] = func.least(model.created_at, excluded.created_at)
    if resent:
        set_.update(resent_update_values(spec))
    # The value the insert already drew, so an update spends one sequence value, not two.
    set_["server_seq"] = excluded.server_seq
    return set_


async def _refused_upsert(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    rules: RowRules,
    rejection: ChangeResult | None,
) -> _RowOutcome | None:
    """Answer an upsert that never writes, and decide whether it keeps the stored stamp.

    Returns:
        _RowOutcome | None: The outcome for a change `_checked` rejected or a deleted row
            refuses to revive on, or None for a change the upsert goes on to write.
    """
    # A tombstone that refuses a revive keeps the delete's stamp, so an edit made after the
    # delete still revives the row, whichever of the two arrives first.
    tombstone = (
        await _refused_revive(session, spec, user_id, change, rules)
        if rejection is None or rejection.status == "stale"
        else None
    )
    if rejection is None:
        if tombstone is None:
            return None
        return _RowOutcome(_result(spec, change, "stale", tombstone), keeps_stamp=True)
    # The client keeps an edit under a revivable parent queued and resends it once it brings
    # the parent back, so the stored row must stay older than the edit for that to apply.
    revivable = getattr(rejection, "revivable_tune_id", None) is not None
    stored = await _fetch_owned(session, spec, change.id, user_id)
    if rejection.status == "stale" and stored is not None:
        # A later delete of the row is judged against this edit too.
        await _keep_stale_edit(session, spec, change, stored)
    return _RowOutcome(rejection, keeps_stamp=revivable or tombstone is not None)


async def _refused_revive(
    session: AsyncSession, spec: TableSpec, user_id: uuid.UUID, change: Change, rules: RowRules
) -> SyncedRow | None:
    """The stored tombstone when the rules keep the deleted row deleted, else None."""
    if not rules.may_refuse_revive():
        return None
    stored = await _fetch_owned(session, spec, change.id, user_id)
    if stored is None or stored.deleted_at is None:
        return None
    await session.refresh(stored)
    if not rules.refuses_revive(stored):
        return None
    return stored


async def _keep_sticky(
    session: AsyncSession, spec: TableSpec, user_id: uuid.UUID, change: Change, data: dict[str, Any]
) -> None:
    """Keep the stored value of each sticky field the change leaves null, in place."""
    if not spec.sticky:
        return
    stored = await _fetch_owned(session, spec, change.id, user_id)
    if stored is None:
        return
    for column in spec.sticky:
        if data.get(column) is None:
            data[column] = getattr(stored, column)


async def _insert(
    session: AsyncSession, spec: TableSpec, user_id: uuid.UUID, change: Change, access: Access
) -> ChangeResult:
    """Store an event row once; a replay of a stored id is applied and changes nothing."""
    if change.op != "upsert":
        return _invalid(change, f"{spec.name} are insert-only")
    rules = _rules(session, spec.name, user_id, change, None, access)
    checked = await _checked(session, spec, user_id, change, rules)
    data = checked.data
    if checked.rejection:
        return checked.rejection

    model: Any = spec.model
    stmt = (
        insert(model)
        .values(**data, **_owner(spec, user_id), id=change.id, server_seq=next_server_seq())
        .on_conflict_do_nothing(index_elements=[model.id])
        .returning(model)
    )
    written, rejection = await _write(session, change, stmt)
    if rejection:
        return rejection

    current = written or await _fetch_owned(session, spec, change.id, user_id)
    if current is None:
        return _invalid(change, "id is not yours")
    return _result(spec, change, "applied", current)


async def _current_and_status(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    written: SyncedRow | None,
) -> tuple[SyncedRow, str] | None:
    """The row now in place and whether the change applied, or None when the id isn't the caller's.

    A row the write skipped is either newer or someone else's, and only a read tells which.
    """
    if written is not None:
        return written, "applied"
    current = await _fetch_owned(session, spec, change.id, user_id)
    if current is None:
        return None
    await session.refresh(current)
    return current, "applied" if current.updated_at == change.updated_at else "stale"


async def _delete(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    access: Access,
) -> ChangeResult:
    outcome = await _delete_row(session, spec, user_id, change, access)
    return await _with_newest_stamp(session, spec, user_id, change, outcome)


async def _delete_row(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    access: Access,
) -> _RowOutcome:
    current = await _fetch_owned(session, spec, change.id, user_id)
    if current is None:
        return _RowOutcome(_invalid(change, "not found"))
    rules = _rules(session, spec.name, user_id, change, None, access)
    model: Any = spec.model
    if current.deleted_at is not None:
        # The row's own delete takes over from its parent's, deleted_at included, since a
        # deleted_at equal to the parent's reads as the parent's delete. A replay changes
        # nothing, so it takes no new server_seq.
        own_delete = direct_delete_values(spec)
        written = {
            "deleted_at": change.updated_at,
            "updated_at": change.updated_at,
            **own_delete,
        }
        if (
            own_delete
            and _own_delete_takes_over(spec, change, current)
            and any(getattr(current, column) != value for column, value in written.items())
        ):
            current = await _restamp(session, spec, current, **written)
        # The cascade already ran at the first delete, so it does not run again.
        await rules.deleted(current)
        return _RowOutcome(_result(spec, change, "applied", current))
    if not delete_applies(
        delete_at=change.updated_at, stored_updated_at=delete_judged_at(spec=spec, row=current)
    ):
        return _RowOutcome(_result(spec, change, "stale", current))
    if rules.refuses_delete(current):
        return _RowOutcome(_result(spec, change, "stale", current), keeps_stamp=True)

    await rules.deleting(current)
    # populate_existing, so the copy of the row already in the session takes the write.
    current = (
        await session.execute(
            update(model)
            .where(model.id == change.id)
            .values(
                deleted_at=change.updated_at,
                updated_at=change.updated_at,
                server_seq=next_server_seq(),
                **scrub_values(spec),
                **direct_delete_values(spec),
            )
            .returning(model),
            execution_options={"populate_existing": True},
        )
    ).scalar_one()
    await cascade_delete(
        session,
        spec,
        [change.id],
        change.updated_at,
        user_id,
        deleted_locally=_deleted_locally(change),
    )
    await rules.deleted(current)
    if _reaches_files(spec):
        # A deleted row that owns files, or one the cascade reached, has files only the
        # runner's purge removes, and a purge has no due time to wake it.
        request_runner_wake(session)
    return _RowOutcome(_result(spec, change, "applied", current))


def _own_delete_takes_over(spec: TableSpec, change: Change, current: SyncedRow) -> bool:
    """Whether a delete of an already deleted row by its own id replaces the delete it holds.

    A table without files that records whether the parent removed the row judges it as it
    would the live row, so the two deletes agree in either order. Any other table takes only
    a newer delete: an older one would move the stamp back, and an older edit could then
    revive a row whose files the purge removed.
    """
    if spec.deleted_by_parent_column is None or spec.owns_files:
        return change.updated_at > current.updated_at
    return delete_applies(
        delete_at=change.updated_at, stored_updated_at=delete_judged_at(spec=spec, row=current)
    )


def _deleted_locally(change: Change) -> dict[TableName, frozenset[uuid.UUID]] | None:
    """The rows a delete's client deleted locally along with it, by table, or None when it does not say.

    Only unfile edges read the list, so a list a client cut to `MAX_CASCADED_ROWS` still
    counts: a row cut from it is unfiled, which keeps more data than deleting it would.
    """
    if change.cascaded is None:
        return None
    named: dict[TableName, set[uuid.UUID]] = defaultdict(set)
    for ref in change.cascaded:
        named[ref.table].add(ref.id)
    return {table: frozenset(ids) for table, ids in named.items()}


@dataclass(frozen=True)
class _DescendantLink:
    """One table under a deleted or resent parent, and a select of its rows under that parent."""

    spec: TableSpec
    fk_column: str
    parent_ids: Iterable[uuid.UUID] | Select[tuple[uuid.UUID]]
    ids: Select[tuple[uuid.UUID]]
    direct: bool


def _descendant_links(
    spec: TableSpec,
    parent_ids: Iterable[uuid.UUID] | Select[tuple[uuid.UUID]],
    user_id: uuid.UUID,
    *,
    direct: bool = True,
) -> list[_DescendantLink]:
    """List every table under the parents, grandchildren before their parents.

    Use this for any walk of a parent's descendants, so a resend reaches exactly the rows a
    delete would. Each select carries the caller's ownership, so no walk can reach another
    account's rows even if a parent row ever slipped past the ownership checks.

    Args:
        spec: The table of the parents.
        parent_ids: The parents.
        user_id: The owner of every row the walk may reach.
        direct: Whether `parent_ids` are the walk's own parents, not descendants of them.

    Returns:
        list[_DescendantLink]: One link per descendant table, depth first in `children`
            order.
    """
    links: list[_DescendantLink] = []
    for child_name, fk_column in spec.children:
        child = TABLES[child_name]
        model: Any = child.model
        child_ids = select(model.id).where(
            getattr(model, fk_column).in_(parent_ids), child.owned_by(user_id)
        )
        links.extend(_descendant_links(child, child_ids, user_id, direct=False))
        links.append(
            _DescendantLink(
                spec=child,
                fk_column=fk_column,
                parent_ids=parent_ids,
                ids=child_ids,
                direct=direct,
            )
        )
    return links


async def cascade_delete(
    session: AsyncSession,
    spec: TableSpec,
    parent_ids: Iterable[uuid.UUID] | Select[tuple[uuid.UUID]],
    at: datetime,
    user_id: uuid.UUID,
    deleted_locally: Mapping[TableName, frozenset[uuid.UUID]] | None = None,
) -> None:
    """Soft-delete every dependent of the deleted parents, so no live row names a deleted one.

    Each dependent takes `deleted_at = at`, a new `server_seq`, and its table's
    `cascade_values`, and keeps its own `updated_at`. A dependent's later edits are judged
    against its own last edit, not the parent's delete: an edit that moved it to a live
    parent before the delete applies and brings it back, and a replay of a write it already
    holds stays a no-op.

    Grandchildren are marked before their parents. A dependent the parent names in one of
    its table's unfiled columns is unfiled instead, with its own dependents, when its
    table's rules keep it, such as a recording whose original a waiting piece still needs,
    or when its own last edit is newer than the delete. An unfiled row remembers the parent
    in its table's unfiled-from columns, so the parent's revival files it back.
    Unfiling runs before any row is marked, so an unfiled row's dependents drop out of the
    walk.

    Args:
        session: The caller's session, holding the user's lock.
        spec: The table of the deleted parents.
        parent_ids: The deleted parents.
        at: The delete's time, written to each dependent's `deleted_at`.
        user_id: The owner of every row the cascade may reach.
        deleted_locally: The rows the deleting client deleted along with the parents, by
            table, or None to delete every one. A row directly under a parent in an unfiled
            column that it leaves out is unfiled with its dependents, since the client never
            saw it there. Rows under every other column are deleted whatever it holds.
    """
    links = _descendant_links(spec, parent_ids, user_id)
    for link in links:
        if link.fk_column not in link.spec.unfiled_parents:
            continue
        model: Any = link.spec.model
        conditions = [
            condition
            for condition in (
                RULES.get(link.spec.name, RowRules).kept_by_cascade(),
                _left_out(link, model, deleted_locally),
                _edited_after(link, model, at),
            )
            if condition is not None
        ]
        if not conditions:
            continue
        await session.execute(
            update(model)
            .where(
                getattr(model, link.fk_column).in_(link.parent_ids),
                link.spec.owned_by(user_id),
                model.deleted_at.is_(None),
                or_(*conditions),
            )
            .values(**unfile_values(link.spec, link.fk_column), server_seq=next_server_seq())
        )
    for link in links:
        model: Any = link.spec.model
        await session.execute(
            update(model)
            .where(model.id.in_(link.ids), model.deleted_at.is_(None))
            .values(
                deleted_at=at,
                server_seq=next_server_seq(),
                **scrub_values(link.spec),
                **cascade_values(link.spec),
            )
        )


def _left_live(
    entries: list[tuple[int, Change]], results: Mapping[int, ChangeResult]
) -> list[uuid.UUID]:
    """The rows a push group's changes name that its results leave live.

    A row's latest state is the one its group wrote last, the result with the highest
    server_seq, so a later change to the same row in the group decides it.
    """
    latest: dict[uuid.UUID, Any] = {}
    for index, change in entries:
        result = results[index]
        if result.status == "invalid":
            continue
        row: Any = cast("Any", result).row
        held = latest.get(change.id)
        if held is None or row.server_seq >= held.server_seq:
            latest[change.id] = row
    return [row_id for row_id, row in latest.items() if row.deleted_at is None]


async def _refile_under_live_parents(
    session: AsyncSession,
    spec: TableSpec,
    entries: list[tuple[int, Change]],
    results: Mapping[int, ChangeResult],
    user_id: uuid.UUID,
) -> None:
    """File each live row back under the parent whose delete unfiled it, now that it is live.

    Call this after a push group's changes apply, with their results. A parent that comes
    back leaves it live, and a row whose unfiled-from column still names it has taken no
    write since the unfile but one stored unfiled under that same deleted parent: every
    other write clears that column. The rows take a new server_seq so every device
    pulls them filed, and keep their updated_at, since the refile is no device's edit.
    """
    refiled = [
        (TABLES[edge["child"]], edge["column"])
        for edge in cascade_edges()
        if edge["parent"] == spec.name
        and edge["action"] == "unfile"
        and edge["column"] in TABLES[edge["child"]].unfiled_from
    ]
    parent_ids = _left_live(entries, results) if refiled else []
    if not parent_ids:
        return
    for child, column in refiled:
        refile = refile_values(child, column)
        model: Any = child.model
        await session.execute(
            update(model)
            .where(
                refile[column] == any_uuid(parent_ids),
                getattr(model, column).is_(None),
                model.deleted_at.is_(None),
                child.owned_by(user_id),
            )
            .values(**refile, server_seq=next_server_seq())
        )


def _edited_after(link: _DescendantLink, model: Any, at: datetime) -> ColumnElement[bool] | None:
    """Match the link's rows directly under the parents whose last edit is newer than the delete.

    The newer write wins, so a row moved under the parent after the delete's time ends
    unfiled whichever push arrives first, as a move that arrives after the delete does.
    None when the rows are not directly under the parents.
    """
    return model.updated_at > at if link.direct else None


def _left_out(
    link: _DescendantLink,
    model: Any,
    deleted_locally: Mapping[TableName, frozenset[uuid.UUID]] | None,
) -> ColumnElement[bool] | None:
    """Match the link's rows directly under the parents that the deleting client left out.

    None when the client names no rows, or the rows are not directly under the parents.
    """
    if not link.direct or deleted_locally is None:
        return None
    return model.id != all_uuid(deleted_locally.get(link.spec.name, frozenset()))


async def _resend_related(
    session: AsyncSession, user_id: uuid.UUID, changes: list[Change], results: list[ChangeResult]
) -> None:
    """Bump server_seq on the live rows a client holds wrongly after its own changes.

    A client's local cascade guesses the server's, and no pull sends a row back until its
    server_seq moves. A change that came back invalid wrote nothing, so it resends nothing.
    Each table's rows are bumped in one statement.
    """
    answered = [
        (change, result)
        for change, result in zip(changes, results, strict=True)
        if result.status != "invalid"
    ]
    matches: dict[TableName, list[ColumnElement[bool]]] = defaultdict(list)
    for found in (
        _stale_delete_descendants(answered, user_id),
        _named_cascaded_rows(answered),
        _rows_filed_under_kept(answered),
    ):
        for table, condition in found:
            matches[table].append(condition)
    for table in TABLE_ORDER:
        if conditions := matches.get(table):
            await _resend_live(session, TABLES[table], or_(*conditions), user_id)


def _stale_delete_descendants(
    answered: list[tuple[Change, ChangeResult]], user_id: uuid.UUID
) -> list[tuple[TableName, ColumnElement[bool]]]:
    """Match every descendant of a row whose delete came back stale, by table.

    Only a delete from a client that names no cascaded rows counts: that client tombstoned
    every descendant along with the row.
    """
    parents: dict[TableName, set[uuid.UUID]] = defaultdict(set)
    for change, result in answered:
        if change.op == "delete" and result.status == "stale" and change.cascaded is None:
            parents[change.table].add(change.id)
    found: list[tuple[TableName, ColumnElement[bool]]] = []
    for table, parent_ids in parents.items():
        for link in _descendant_links(TABLES[table], parent_ids, user_id):
            model: Any = link.spec.model
            found.append((link.spec.name, model.id.in_(link.ids)))
    return found


def _named_cascaded_rows(
    answered: list[tuple[Change, ChangeResult]],
) -> list[tuple[TableName, ColumnElement[bool]]]:
    """Match each row a change names as deleted locally along with it, by table.

    Another device may have moved the row out of the deleted tree, so the server keeps it
    live. Tables a device neither pushes nor pulls as live rows are skipped.
    """
    named: dict[TableName, set[uuid.UUID]] = defaultdict(set)
    for change, _ in answered:
        for ref in change.cascaded or ():
            named[ref.table].add(ref.id)
    found: list[tuple[TableName, ColumnElement[bool]]] = []
    for table, ids in named.items():
        spec = TABLES[table]
        if spec.pushable and spec.pulled and not spec.append_only:
            model: Any = spec.model
            found.append((table, model.id == any_uuid(ids)))
    return found


def _rows_filed_under_kept(
    answered: list[tuple[Change, ChangeResult]],
) -> list[tuple[TableName, ColumnElement[bool]]]:
    """Match the rows filed, in an unfiled column, under a row a cascading change left live.

    A client that sends `cascaded` unfiled these rows locally without queuing a change. When
    its change leaves the row live, such as a stale delete or an upsert in place of a queued
    delete, the server keeps them filed.
    """
    kept: dict[TableName, set[uuid.UUID]] = defaultdict(set)
    for change, result in answered:
        if change.cascaded is not None and cast("Any", result).row.deleted_at is None:
            kept[change.table].add(change.id)
    found: list[tuple[TableName, ColumnElement[bool]]] = []
    for edge in cascade_edges():
        parent_ids = kept.get(edge["parent"])
        if parent_ids and edge["action"] == "unfile":
            model: Any = TABLES[edge["child"]].model
            found.append((edge["child"], getattr(model, edge["column"]) == any_uuid(parent_ids)))
    return found


async def _resend_live(
    session: AsyncSession, spec: TableSpec, matches_id: ColumnElement[bool], user_id: uuid.UUID
) -> None:
    """Bump server_seq on the matched rows the caller owns that are live, and nothing else.

    Only server_seq moves, so a later write to a row is still judged against its own
    updated_at.
    """
    model: Any = spec.model
    await session.execute(
        update(model)
        .where(matches_id, spec.owned_by(user_id), model.deleted_at.is_(None))
        .values(server_seq=next_server_seq())
    )


def _reaches_files(spec: TableSpec) -> bool:
    """Whether deleting a row of this table can delete a row that owns bucket files."""
    return spec.owns_files or any(_reaches_files(TABLES[child]) for child, _ in spec.children)
