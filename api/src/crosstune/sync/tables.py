"""What the sync engine knows about each table."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any, Protocol

from sqlalchemy import case, select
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

    from crosstune.db.base import Base
    from crosstune.vocabulary import TableName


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
    recording kept on the device until the user subscribes. Code that reads one checks that
    the row exists and is the caller's, since another account may store that id later.
    unfiled_parents names the columns a push that names a deleted parent stores as null
    instead of refusing, for rows that outlive their parent's delete. A push whose stored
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

    def owned_by(self, user_id: uuid.UUID) -> ColumnElement[bool]:
        """A filter matching the stored rows of this table that `user_id` owns."""
        # The model varies by table, so its columns aren't statically known here.
        model: Any = self.model
        if self.owner_column is not None:
            return getattr(model, self.owner_column) == user_id
        # list_items carry no owner; scope through the owning list.
        return model.list_id.in_(select(List.id).where(List.user_id == user_id))


def scrub_values(spec: TableSpec) -> dict[str, Any]:
    """The column values a delete of `spec`'s rows writes over their content."""
    return dict(spec.scrub)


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
        scrub={"learned_from": None, "notes": None},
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
        # A device that has not pulled a split pushes its parent without it, and clearing
        # it would strand the pieces and drop the parent to the plain upload cap. A device
        # that has not measured the file pushes is_mono null, which would erase a measurement.
        sticky=frozenset({"split_id", "split_size", "is_mono"}),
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
            "place_name": None,
            "place_lat": None,
            "place_lon": None,
            "place_accuracy_m": None,
            "place_id": None,
            "place_origin": None,
            # An imported recording keeps a URL so ck_recordings_origin_url still holds.
            "origin_url": case((Recording.origin_url.is_(None), None), else_=TOMBSTONE_URL),
        },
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
    for spec in TABLES.values()
)


def row_to_dict(obj: object) -> dict[str, Any]:
    """Every mapped column of an ORM row, ready for jsonable_encoder."""
    return {attr.key: getattr(obj, attr.key) for attr in object_mapper(obj).column_attrs}
