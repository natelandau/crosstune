"""What the sync engine knows about each table."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any, Literal, Protocol, TypedDict, cast

from sqlalchemy import case, func, select
from sqlalchemy.orm import object_mapper

from crosstune.models import (
    Entitlement,
    List,
    ListItem,
    Place,
    PlayEvent,
    PracticeSession,
    Recording,
    RecordingLink,
    RecordingLoop,
    Scan,
    ScanView,
    Tune,
    UserSettings,
    UserTune,
)
from crosstune.reportable import reportable
from crosstune.schemas.rows import (
    DATA_SCHEMAS,
    ROW_SCHEMAS,
    EntitlementData,
    EntitlementRow,
    ListData,
    ListItemData,
    ListItemRow,
    ListRow,
    PlaceData,
    PlaceRow,
    PlayEventData,
    PlayEventRow,
    PracticeSessionData,
    PracticeSessionRow,
    RecordingData,
    RecordingLinkData,
    RecordingLinkRow,
    RecordingLoopData,
    RecordingLoopRow,
    RecordingRow,
    ScanData,
    ScanRow,
    ScanViewData,
    ScanViewRow,
    TuneData,
    TuneRow,
    UserSettingsData,
    UserSettingsRow,
    UserTuneData,
    UserTuneRow,
)
from crosstune.vocabulary import TOMBSTONE_URL

if TYPE_CHECKING:
    import uuid
    from collections.abc import Mapping
    from datetime import datetime

    from pydantic import BaseModel
    from sqlalchemy import ColumnElement
    from sqlalchemy.ext.asyncio import AsyncSession

    from crosstune.db.base import Base
    from crosstune.vocabulary import TableName


CascadeAction = Literal["delete", "unfile"]


class CascadeEdge(TypedDict):
    """One parent-to-child step a client's delete walks.

    action is "delete" when the delete tombstones the child, or "unfile" when it keeps the
    child and clears `column` in place.
    """

    parent: TableName
    child: TableName
    column: str
    action: CascadeAction


# Columns that must hold text or a URL scrub to these, so a tombstone still passes its row schema.
TOMBSTONE_TEXT = "deleted"


class SyncedRow(Protocol):
    """What the sync engine reads on a stored row of any synced table."""

    id: uuid.UUID
    created_at: datetime
    updated_at: datetime
    deleted_at: datetime | None
    server_seq: int


@reportable
@dataclass(frozen=True)
class TableSpec:
    """One synced table.

    owner_column names the column that must equal the calling user, or is None for a table
    owned through a parent.
    parents lists (column, parent table) pairs whose target must be owned by the caller. A
    column holds one id or a list of them.
    insert_only names client fields a push writes when it creates the row and never changes after.
    sticky names client fields a push may replace but never clear: a push that leaves one
    null keeps the stored value, so a device that has not pulled it never wipes it.
    deleted_parents names the foreign key columns whose soft-deleted parent still counts as
    owned, for rows a device can write after another device deleted the parent.
    absent_parents names the columns that may name a row the server does not hold, such as a
    recording it refused, which the device keeps. Code that reads one checks that the row
    exists and is the caller's, since another account may store that id later.
    unfiled_parents names the columns a push that names a deleted parent, or one no account
    holds, stores as null instead of refusing, for rows that outlive their parent's delete.
    A parent another account holds is still refused. A push whose stored
    row already names that parent is refused as usual: the delete reached that row.
    append_only marks an event table: a row is written once and never edited or deleted.
    pulled is False for a table the main pull leaves out.
    children lists (child table, foreign key column on the child) pairs a delete of this
    table's row soft-deletes in turn, grandchildren included.
    owns_files marks a table whose rows name bucket files, which only the runner's purge
    removes once a row is deleted.
    pushable is False for a table only the server writes; a push to it is refused.
    scrub maps each content column to the value a delete writes over it, in the same update
    that sets the tombstone. A value may be a SQL expression.
    deleted_by_parent_column names a server-only boolean column that a parent's cascade sets
    true and every live write or direct delete sets false, which tells a row its parent's
    delete removed from one deleted on its own.
    resent_over_column names a server-only timestamp column that holds, while set, the
    newest stamp of a write other than a re-send that the row reflects or outlasted. An
    applied re-send sets it to the row's updated_at from before the first re-send. A stale
    upsert that is not a re-send raises it to its own stamp, over a deleted row too. An applied
    upsert that is not a re-send, a direct delete, and a stamp move by a change that is not
    a re-send clear it. A delete of the row by its own id is judged against it while it is
    set, so a re-send never outlasts a delete the musician made before it.
    unfiled_from maps one of the table's unfiled columns to the server-only column that
    names the parent whose delete unfiled the row. A parent's cascade and a push stored
    unfiled under a deleted or absent parent set them. Every other applied write, a delete,
    and the refile clear them. When the parent comes back or arrives live, every live row
    still unfiled from it is filed under it, so the musician's filing survives in every push
    order. Another account may store an absent parent's id later, so code that reads one
    checks the owner.
    """

    name: TableName
    model: type[Base]
    data_schema: type[BaseModel]
    row_schema: type[BaseModel]
    owner_column: str | None
    parents: tuple[tuple[str, TableName], ...]
    insert_only: frozenset[str] = frozenset()
    sticky: frozenset[str] = frozenset()
    deleted_parents: frozenset[str] = frozenset()
    absent_parents: frozenset[str] = frozenset()
    unfiled_parents: frozenset[str] = frozenset()
    append_only: bool = False
    pulled: bool = True
    children: tuple[tuple[TableName, str], ...] = ()
    owns_files: bool = False
    pushable: bool = True
    scrub: Mapping[str, Any] = field(default_factory=dict)
    deleted_by_parent_column: str | None = None
    resent_over_column: str | None = None
    unfiled_from: Mapping[str, str] = field(default_factory=dict)

    def owned_by(self, user_id: uuid.UUID) -> ColumnElement[bool]:
        """A filter matching the stored rows of this table that `user_id` owns."""
        # The model varies by table, so its columns aren't statically known here.
        model: Any = self.model
        if self.owner_column is not None:
            return getattr(model, self.owner_column) == user_id
        # list_items carry no owner; scope through the owning list.
        return model.list_id.in_(select(List.id).where(List.user_id == user_id))

    def row_owned_by(self, row: object, user_id: uuid.UUID) -> bool:
        """Whether a loaded row of this table names `user_id` in its owner column.

        Call this on a row read by id, which a caller must not act on for another account.

        Raises:
            ValueError: If the table has no owner column, so ownership needs its parent.
        """
        if self.owner_column is None:
            msg = f"{self.name} has no owner column; check ownership through its parent"
            raise ValueError(msg)
        return getattr(row, self.owner_column) == user_id


async def fetch_owned(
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


def scrub_values(spec: TableSpec) -> dict[str, Any]:
    """The column values a delete of `spec`'s rows writes over their content."""
    return dict(spec.scrub)


def live_values(spec: TableSpec) -> dict[str, Any]:
    """The server-only column values every write that leaves one of `spec`'s rows live sets.

    A re-send's update writes `resent_update_values` over these.
    """
    values: dict[str, Any] = {}
    if spec.deleted_by_parent_column is not None:
        values[spec.deleted_by_parent_column] = False
    if spec.resent_over_column is not None:
        values[spec.resent_over_column] = None
    values.update(_cleared_unfiled_from(spec))
    return values


def _cleared_unfiled_from(spec: TableSpec) -> dict[str, Any]:
    """The values that forget which parent's delete unfiled a row of `spec`."""
    return dict.fromkeys(spec.unfiled_from.values())


def unfile_values(spec: TableSpec, column: str) -> dict[str, Any]:
    """The values a parent's cascade writes on a row it unfiles from `column`.

    The unfiled-from parent reads the column as stored before the update clears it.
    """
    values: dict[str, Any] = {column: None}
    parent_column = spec.unfiled_from.get(column)
    if parent_column is not None:
        # The model varies by table, so its columns aren't statically known here.
        model: Any = spec.model
        values[parent_column] = getattr(model, column)
    return values


def stored_unfiled_values(spec: TableSpec, column: str, parent_id: uuid.UUID) -> dict[str, Any]:
    """The values a push writes when it stores `column` null because `parent_id` is deleted or absent.

    Args:
        spec: The pushed table.
        column: The unfiled column the push named the parent in.
        parent_id: The deleted or absent parent.
    """
    parent_column = spec.unfiled_from.get(column)
    return {} if parent_column is None else {parent_column: parent_id}


def refile_values(spec: TableSpec, column: str) -> dict[str, Any]:
    """The values that file a row back under the parent its unfiled-from column names.

    Empty when `column` remembers no parent.
    """
    parent_column = spec.unfiled_from.get(column)
    if parent_column is None:
        return {}
    # The model varies by table, so its columns aren't statically known here.
    model: Any = spec.model
    return {column: getattr(model, parent_column), parent_column: None}


def resent_update_values(spec: TableSpec) -> dict[str, Any]:
    """The server-only column values a re-send's upsert writes when it updates a stored row.

    Each is a SQL expression over the stored row, so it reads the row as it was before the
    update. A second re-send keeps the stamp the first one stored.
    """
    column = spec.resent_over_column
    if column is None:
        return {}
    # The model varies by table, so its columns aren't statically known here.
    model: Any = spec.model
    return {column: func.coalesce(getattr(model, column), model.updated_at)}


def stale_upsert_values(
    spec: TableSpec, row: SyncedRow, *, change_at: datetime, resent: bool
) -> dict[str, Any]:
    """The server-only column values a stale upsert writes over the stored `row`.

    An edit that loses to a re-sent copy still counts against later deletes, so it raises
    the stamp a delete is judged against to its own. Empty when there is nothing to write.

    Args:
        spec: The upserted table.
        row: The stored row the upsert lost to.
        change_at: The upsert's updated_at.
        resent: Whether the upsert is a re-send.
    """
    column = spec.resent_over_column
    if column is None or resent:
        return {}
    resent_over_at: datetime | None = getattr(row, column)
    if resent_over_at is None or resent_over_at >= change_at:
        return {}
    return {column: change_at}


def stamp_values(spec: TableSpec, *, resent: bool) -> dict[str, Any]:
    """The server-only column values a change writes when it moves a row's stamp forward.

    The moved stamp is newer than every write the row reflects, so a change that is not a
    re-send clears the re-send stamp, and a re-send records the stamp from before it, as
    its write would.
    """
    if resent:
        return resent_update_values(spec)
    column = spec.resent_over_column
    return {} if column is None else {column: None}


def delete_judged_at(spec: TableSpec, row: SyncedRow) -> datetime:
    """The stamp a delete of `row` by its own id must not be older than to apply.

    The row's updated_at, or the stamp from before a re-send wrote the row while the
    table's resent column holds one.
    """
    column = spec.resent_over_column
    resent_over_at: datetime | None = None if column is None else getattr(row, column)
    return row.updated_at if resent_over_at is None else resent_over_at


def direct_delete_values(spec: TableSpec) -> dict[str, Any]:
    """The server-only column values a delete of one of `spec`'s rows by its own id writes.

    A direct delete that takes over from a parent's writes them over a row already deleted
    too, so it decides whether the row's parent removed it and clears a re-send's stamp.
    """
    return live_values(spec)


def cascade_values(spec: TableSpec) -> dict[str, Any]:
    """The server-only column values a parent's cascade writes on `spec`'s rows it deletes."""
    values = _cleared_unfiled_from(spec)
    if spec.deleted_by_parent_column is not None:
        values[spec.deleted_by_parent_column] = True
    return values


# Parents before children, so a batch that creates a tune and its links applies in one pass.
TABLE_ORDER: tuple[TableName, ...] = (
    "tunes",
    "user_tunes",
    "lists",
    "list_items",
    "recording_links",
    "places",
    "recordings",
    "scans",
    "recording_loops",
    "play_events",
    "practice_sessions",
    "scan_views",
    "user_settings",
    "entitlements",
)

TABLES: dict[TableName, TableSpec] = {
    "tunes": TableSpec(
        "tunes",
        Tune,
        TuneData,
        TuneRow,
        "owner_user_id",
        (),
        children=(
            ("user_tunes", "tune_id"),
            ("recording_links", "tune_id"),
            ("recordings", "tune_id"),
            ("scans", "tune_id"),
        ),
        scrub={
            "title": TOMBSTONE_TEXT,
            "alternate_titles": [],
            "composer_names": [],
            "tunings": {},
            "modes": [],
            **dict.fromkeys(
                (
                    "genre",
                    "tune_type",
                    "part_structure",
                    "composer",
                    "key",
                    "lyrics",
                    "time_signature",
                )
            ),
        },
    ),
    "user_tunes": TableSpec(
        "user_tunes",
        UserTune,
        UserTuneData,
        UserTuneRow,
        "user_id",
        (
            ("tune_id", "tunes"),
            ("play_recording_id", "recordings"),
            ("play_link_id", "recording_links"),
        ),
        deleted_parents=frozenset({"play_recording_id", "play_link_id"}),
        absent_parents=frozenset({"play_recording_id", "play_link_id"}),
        children=(("list_items", "user_tune_id"),),
        scrub={"learned_from": None, "learned_from_names": [], "notes": None},
        deleted_by_parent_column="deleted_with_tune",
        resent_over_column="resent_over_at",
    ),
    "lists": TableSpec(
        "lists",
        List,
        ListData,
        ListRow,
        "user_id",
        (),
        children=(("list_items", "list_id"),),
        scrub={"name": TOMBSTONE_TEXT},
    ),
    "list_items": TableSpec(
        "list_items",
        ListItem,
        ListItemData,
        ListItemRow,
        None,  # ownership is proven through both parents
        (("list_id", "lists"), ("user_tune_id", "user_tunes")),
    ),
    "recording_links": TableSpec(
        "recording_links",
        RecordingLink,
        RecordingLinkData,
        RecordingLinkRow,
        "added_by_user_id",
        (("tune_id", "tunes"),),
        scrub={
            "url": TOMBSTONE_URL,
            "provider_ref": None,
            "title": None,
            "artwork_url": None,
            "key": None,
            "mode": None,
            "tunings": {},
            "page_read_at": None,
        },
    ),
    "places": TableSpec(
        "places",
        Place,
        PlaceData,
        PlaceRow,
        "user_id",
        (),
        # Coordinates are not nullable, so a delete moves them to the equator and prime meridian.
        scrub={"name": TOMBSTONE_TEXT, "address": None, "apple_place_id": None, "lat": 0, "lon": 0},
    ),
    "recordings": TableSpec(
        "recordings",
        Recording,
        RecordingData,
        RecordingRow,
        "user_id",
        (("tune_id", "tunes"), ("split_from_id", "recordings")),
        # Provenance decides whether the server fetches the file, so it is fixed at creation,
        # as is the date the recording was added. A piece never changes its parent recording
        # or the split that created it.
        insert_only=frozenset(
            {"source", "origin", "origin_url", "added_at", "split_from_id", "created_by_split_id"}
        ),
        # A device that has not measured the file pushes is_mono null, which would erase a
        # measurement. The split columns merge by when the split was made, and the columns a
        # job fills by the version the client saw, in the push rules.
        sticky=frozenset({"is_mono"}),
        # A device can push a piece after another device deleted its parent recording.
        deleted_parents=frozenset({"split_from_id"}),
        # A recording holds audio, so one a device moved into a tune that another device
        # deleted stays, unfiled.
        unfiled_parents=frozenset({"tune_id"}),
        children=(("recording_loops", "recording_id"),),
        owns_files=True,
        scrub={
            "label": None,
            "error": None,
            "notes": None,
            "players": None,
            "player_names": [],
            "source_name": None,
            "source_url": None,
            "key": None,
            "mode": None,
            "tunings": {},
            "place_name": None,
            "place_lat": None,
            "place_lon": None,
            "place_accuracy_m": None,
            "place_id": None,
            "place_origin": None,
            # An imported recording keeps a URL so ck_recordings_origin_url still holds.
            "origin_url": case((Recording.origin_url.is_(None), None), else_=TOMBSTONE_URL),
        },
        deleted_by_parent_column="deleted_with_tune",
        resent_over_column="resent_over_at",
        unfiled_from={"tune_id": "unfiled_from_tune_id"},
    ),
    "scans": TableSpec(
        "scans",
        Scan,
        ScanData,
        ScanRow,
        "user_id",
        (("tune_id", "tunes"),),
        owns_files=True,
    ),
    "recording_loops": TableSpec(
        "recording_loops",
        RecordingLoop,
        RecordingLoopData,
        RecordingLoopRow,
        "user_id",
        (("recording_id", "recordings"),),
        deleted_parents=frozenset({"recording_id"}),
        scrub={"label": None},
    ),
    "user_settings": TableSpec(
        "user_settings", UserSettings, UserSettingsData, UserSettingsRow, "user_id", ()
    ),
    "play_events": TableSpec(
        "play_events",
        PlayEvent,
        PlayEventData,
        PlayEventRow,
        "user_id",
        (
            ("tune_id", "tunes"),
            ("recording_id", "recordings"),
            ("link_id", "recording_links"),
            ("list_id", "lists"),
        ),
        deleted_parents=frozenset({"tune_id", "recording_id", "link_id", "list_id"}),
        append_only=True,
        pulled=False,
    ),
    "practice_sessions": TableSpec(
        "practice_sessions",
        PracticeSession,
        PracticeSessionData,
        PracticeSessionRow,
        "user_id",
        (
            ("recording_id", "recordings"),
            ("tune_id", "tunes"),
            ("loop_ids", "recording_loops"),
        ),
        deleted_parents=frozenset({"recording_id", "tune_id", "loop_ids"}),
        absent_parents=frozenset({"loop_ids"}),
        append_only=True,
        pulled=False,
    ),
    "scan_views": TableSpec(
        "scan_views",
        ScanView,
        ScanViewData,
        ScanViewRow,
        "user_id",
        (("tune_id", "tunes"), ("list_id", "lists")),
        deleted_parents=frozenset({"tune_id", "list_id"}),
        append_only=True,
        pulled=False,
    ),
    "entitlements": TableSpec(
        "entitlements",
        Entitlement,
        EntitlementData,
        EntitlementRow,
        "user_id",
        (),
        pushable=False,
    ),
}

assert set(TABLES) == set(DATA_SCHEMAS) == set(ROW_SCHEMAS)  # noqa: S101
assert all(  # noqa: S101
    spec.deleted_parents | spec.absent_parents | spec.unfiled_parents
    <= {column for column, _ in spec.parents}
    and not spec.deleted_parents & spec.unfiled_parents
    and spec.unfiled_from.keys() <= spec.unfiled_parents
    for spec in TABLES.values()
)


def row_to_dict(obj: object) -> dict[str, Any]:
    """Every mapped column of an ORM row, ready for jsonable_encoder."""
    return {attr.key: getattr(obj, attr.key) for attr in object_mapper(obj).column_attrs}


def cascade_edges() -> list[CascadeEdge]:
    """List the steps a client's delete walks, parents first, for the client to cascade from.

    A child whose column is in its `unfiled_parents` outlives the parent's delete, so the
    edge to it unfiles instead of deleting.
    """
    return [
        CascadeEdge(
            parent=table,
            child=child,
            column=column,
            action="unfile" if column in TABLES[child].unfiled_parents else "delete",
        )
        for table in TABLE_ORDER
        for child, column in TABLES[table].children
    ]
