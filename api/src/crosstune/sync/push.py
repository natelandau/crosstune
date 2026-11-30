"""Apply a batch of client changes with per-row last-write-wins."""

from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass
from datetime import timedelta
from typing import TYPE_CHECKING, Any, cast

import asyncpg
from pydantic import ValidationError
from sqlalchemy import case, func, or_, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.exc import DBAPIError, IntegrityError
from sqlalchemy.orm.util import identity_key

from crosstune.billing.access import access_for
from crosstune.db.base import all_uuid, any_uuid, next_server_seq, utc_now
from crosstune.db.locks import lock_user
from crosstune.db.session import request_runner_wake
from crosstune.models import List, ListItem
from crosstune.schemas.common import CHANGE_RESULTS, MAX_CASCADED_ROWS, Change, ChangeResult
from crosstune.sync.rules import RULES, RowRules
from crosstune.sync.tables import (
    TABLE_ORDER,
    TABLES,
    SyncedRow,
    TableSpec,
    row_to_dict,
    scrub_values,
)
from crosstune.vocabulary import SERVER_WRITTEN

# How far past server time a client's updated_at may run. A later stamp is cut to this
# ceiling, so a device whose clock runs fast cannot win every conflict until real time
# catches up with it.
CLIENT_CLOCK_TOLERANCE = timedelta(minutes=5)

if TYPE_CHECKING:
    import uuid
    from collections.abc import Iterable, Mapping
    from datetime import datetime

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
        await rules.settle(session, user_id)
    ordered = [results[i] for i in range(len(changes))]
    await _resend_live_descendants(session, user_id, changes, ordered)
    await _resend_cascaded(session, user_id, changes, ordered)
    return ordered


def _capped(change: Change, ceiling: datetime) -> Change:
    """Cut a change's updated_at to the ceiling, the latest time a client clock may claim."""
    if change.updated_at <= ceiling:
        return change
    return change.model_copy(update={"updated_at": ceiling})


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


def _result(spec: TableSpec, change: Change, status: str, current: SyncedRow) -> ChangeResult:
    # The result and row types vary by table at runtime, so their fields aren't statically known.
    row_schema: Any = spec.row_schema
    result: Any = CHANGE_RESULTS[change.table]
    return result(
        table=change.table,
        id=change.id,
        status=status,
        row=row_schema.model_validate(row_to_dict(current)),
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
        return row if getattr(row, spec.owner_column) == user_id else None
    # list_items: owned when its list is owned.
    parent = await session.get(List, cast("ListItem", row).list_id)
    return row if parent is not None and parent.user_id == user_id else None


@dataclass(frozen=True)
class _ParentRefusal:
    """Why a change's parents refuse it, in which column, and when the parent was deleted.

    parent_deleted_at is None when the parent is missing or not the caller's.
    """

    reason: str
    column: str
    parent_deleted_at: datetime | None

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
            if column in spec.absent_parents and key not in session.identity_map:
                continue
            parent = await _fetch_owned(session, target, parent_id, user_id)
            parent_deleted_at = parent.deleted_at if parent is not None else None
            if parent is None or (
                parent_deleted_at is not None and column not in spec.deleted_parents
            ):
                return _ParentRefusal(
                    reason=f"{column} does not reference one of your {parent_table}",
                    column=column,
                    parent_deleted_at=parent_deleted_at,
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


async def _checked(
    session: AsyncSession, spec: TableSpec, user_id: uuid.UUID, change: Change, access: Access
) -> tuple[dict[str, Any], ChangeResult | None]:
    """The change's validated fields, or a rejection when they or their parents fail.

    A write to a row the server holds, refused only because its parent is deleted, comes
    back stale with the stored row. The device missed the delete, and a stale result is
    the one answer that makes it store the server's row. A deleted parent in one of the
    table's unfiled columns is cleared instead, unless that parent's delete reached the
    stored row and the change brings no split to it.
    """
    data, rejection = _validated(spec, change)
    if rejection:
        return data, rejection
    refusal = await _parents_owned(session, spec, data, user_id)
    while refusal is not None and await _stores_unfiled(
        session, spec, user_id, change, data, refusal, access
    ):
        data[refusal.column] = None
        refusal = await _parents_owned(session, spec, data, user_id)
    if refusal is None:
        return data, None
    if refusal.parent_deleted:
        current = await _fetch_owned(session, spec, change.id, user_id)
        if current is not None:
            await session.refresh(current)
            return data, _result(spec, change, "stale", current)
    return data, _invalid(change, refusal.reason)


async def _restamp(
    session: AsyncSession, spec: TableSpec, current: SyncedRow, **columns: Any
) -> SyncedRow:
    """Write `columns` over a stored row with a new server_seq, and return the row.

    Call this for a stamp a change carries that the row's state already reflects, such as
    a newer updated_at or an earlier created_at, so the result does not depend on which
    write arrived first. The new server_seq sends the stamp to every device, so each judges
    later writes the same.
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


async def _with_newest_stamp(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    result: ChangeResult,
) -> ChangeResult:
    """Move the row's updated_at up to the change's, for every change not refused as invalid.

    Call this last for every upsert and delete. A stale or repeated change newer than the
    stored row, such as an edit under a deleted parent or a second delete, leaves the row's
    state as it is, and later writes are judged against the newest write the server
    received, whichever order they arrive in. Only a moved stamp takes a new server_seq.
    """
    if result.status == "invalid" or cast("Any", result).row.updated_at >= change.updated_at:
        return result
    current = await _fetch_owned(session, spec, change.id, user_id)
    if current is None:
        msg = f"expected {spec.name} row {change.id} to be stored, got none for {result.status}"
        raise LookupError(msg)
    current = await _restamp(session, spec, current, updated_at=change.updated_at)
    return _result(spec, change, result.status, current)


async def _stores_unfiled(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    data: dict[str, Any],
    refusal: _ParentRefusal,
    access: Access,
) -> bool:
    """Whether a change refused for a deleted parent is stored with that column null instead.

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
    if refusal.parent_deleted_at is None or refusal.column not in spec.unfiled_parents:
        return False
    stored = await _fetch_owned(session, spec, change.id, user_id)
    reached_by_parent_delete = (
        stored is not None
        and getattr(stored, refusal.column) == data[refusal.column]
        and stored.deleted_at == refusal.parent_deleted_at
    )
    if not reached_by_parent_delete:
        return True
    rules = _rules(session, spec.name, user_id, change, None, access)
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
    result = await _upsert_row(session, spec, user_id, change, resolved_links, access)
    result = await _with_newest_stamp(session, spec, user_id, change, result)
    if result.status != "invalid":
        rules = _rules(session, spec.name, user_id, change, resolved_links, access)
        await rules.answered(cast("Any", result).row)
    return result


async def _upsert_row(
    session: AsyncSession,
    spec: TableSpec,
    user_id: uuid.UUID,
    change: Change,
    resolved_links: Mapping[str, ResolvedLink] | None,
    access: Access,
) -> ChangeResult:
    data, rejection = await _checked(session, spec, user_id, change, access)
    if rejection:
        return rejection
    await _keep_sticky(session, spec, user_id, change, data)
    rules = _rules(session, spec.name, user_id, change, resolved_links, access)
    reason = await rules.prepare(data)
    if reason:
        return _invalid(change, reason)

    values = {
        "deleted_at": None,
        **data,
        "id": change.id,
        "updated_at": change.updated_at,
        **_owner(spec, user_id),
    }

    model: Any = spec.model
    stmt = insert(model).values(**values, server_seq=next_server_seq())
    excluded = stmt.excluded
    set_ = {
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
    # The value the insert already drew, so an update spends one sequence value, not two.
    set_["server_seq"] = excluded.server_seq
    # Strictly newer wins, and only over a stored row the caller owns: for list_items that
    # is the stored row's list, since _parents_owned only checked the incoming parents.
    # Equal timestamps fall through to the no-op branch below.
    condition = (model.updated_at < excluded.updated_at) & spec.owned_by(user_id)
    stmt = stmt.on_conflict_do_update(
        index_elements=[model.id], set_=set_, where=condition
    ).returning(model)

    # populate_existing, so a copy of the row already in the session takes the write.
    written, rejection = await _write(session, change, stmt, populate_existing=True)
    if rejection:
        return rejection

    if written is not None:
        await rules.written(written)

    resolved = await _current_and_status(session, spec, user_id, change, written)
    if resolved is None:
        return _invalid(change, "id is not yours")
    current, status = resolved
    pushed_created_at: datetime = data["created_at"]
    if written is None and current.created_at > pushed_created_at:
        # A stale or equal upsert's earlier creation, so devices agree on the earliest one.
        current = await _restamp(session, spec, current, created_at=pushed_created_at)

    if status == "applied":
        await rules.applied(current)
    elif status == "stale":
        await rules.stale(current, data)

    return _result(spec, change, status, current)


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
    data, rejection = await _checked(session, spec, user_id, change, access)
    if rejection:
        return rejection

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
    session: AsyncSession, spec: TableSpec, user_id: uuid.UUID, change: Change, access: Access
) -> ChangeResult:
    result = await _delete_row(session, spec, user_id, change, access)
    return await _with_newest_stamp(session, spec, user_id, change, result)


async def _delete_row(
    session: AsyncSession, spec: TableSpec, user_id: uuid.UUID, change: Change, access: Access
) -> ChangeResult:
    current = await _fetch_owned(session, spec, change.id, user_id)
    if current is None:
        return _invalid(change, "not found")
    rules = _rules(session, spec.name, user_id, change, None, access)
    model: Any = spec.model
    if current.deleted_at is not None:
        # The cascade already ran at the first delete, so it does not run again.
        await rules.deleted(current)
        return _result(spec, change, "applied", current)
    if current.updated_at > change.updated_at:
        return _result(spec, change, "stale", current)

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
    return _result(spec, change, "applied", current)


def _deleted_locally(change: Change) -> dict[TableName, frozenset[uuid.UUID]] | None:
    """The rows a delete's client deleted locally along with it, by table, or None when it does not say.

    A list at `MAX_CASCADED_ROWS` counts as not saying: a client cuts a longer list to the
    cap, and a row cut from it would read as one the client never saw, so the cascade would
    keep it.
    """
    if change.cascaded is None or len(change.cascaded) >= MAX_CASCADED_ROWS:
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

    Each dependent takes `deleted_at = at` and a new `server_seq`, and keeps its own
    `updated_at`. A dependent's later edits are judged against its own last edit, not the
    parent's delete: an edit that moved it to a live parent before the delete applies and
    brings it back, and a replay of a write it already holds stays a no-op.

    Grandchildren are marked before their parents. A dependent the parent names in one of
    its table's unfiled columns is unfiled instead, with its own dependents, when its
    table's rules keep it, such as a recording whose original a waiting piece still needs,
    or when its own last edit is newer than the delete.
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
            saw it there.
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
            .values({link.fk_column: None, "server_seq": next_server_seq()})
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
            )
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


async def _resend_live_descendants(
    session: AsyncSession, user_id: uuid.UUID, changes: list[Change], results: list[ChangeResult]
) -> None:
    """Bump server_seq on every live descendant of a row whose delete came back stale.

    Only a delete from a client that names no cascaded rows counts: that client tombstoned
    every descendant along with the row, and pulls them live again only when their
    server_seq moves. A client that names them gets exactly those back from
    `_resend_cascaded`.
    """
    stale: dict[TableName, set[uuid.UUID]] = defaultdict(set)
    for change, result in zip(changes, results, strict=True):
        if change.op == "delete" and result.status == "stale" and change.cascaded is None:
            stale[change.table].add(change.id)
    for table in TABLE_ORDER:
        if parent_ids := stale.get(table):
            for link in _descendant_links(TABLES[table], parent_ids, user_id):
                model: Any = link.spec.model
                await _resend_live(session, link.spec, model.id.in_(link.ids), user_id)


async def _resend_cascaded(
    session: AsyncSession, user_id: uuid.UUID, changes: list[Change], results: list[ChangeResult]
) -> None:
    """Bump server_seq on each live row a change names as deleted locally along with it.

    A device's local cascade guesses the server's. When another device has moved a row
    out of the deleted tree, the server keeps it live while the device holds it deleted,
    and no pull would send it back. A change that came back invalid wrote nothing, so its
    refs are ignored, as are refs to tables a device neither pushes nor pulls as live rows.
    """
    named: dict[TableName, set[uuid.UUID]] = defaultdict(set)
    for change, result in zip(changes, results, strict=True):
        if result.status != "invalid":
            for ref in change.cascaded or ():
                named[ref.table].add(ref.id)
    for table in TABLE_ORDER:
        spec = TABLES[table]
        ids = named.get(table)
        if not ids or not spec.pushable or not spec.pulled or spec.append_only:
            continue
        model: Any = spec.model
        await _resend_live(session, spec, model.id == any_uuid(ids), user_id)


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
