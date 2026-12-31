"""The rules a push applies to one table's rows around the generic upsert."""

from __future__ import annotations

import uuid
from dataclasses import dataclass, field
from types import MappingProxyType
from typing import TYPE_CHECKING, Any, ClassVar, cast

from sqlalchemy import func, select

from crosstune.db.base import bump_server_seq, next_server_seq, utc_now
from crosstune.files.quota import OVER_QUOTA, revive_exceeds_quota
from crosstune.links.detect import detect_provider, normalize_url, valid_slippery_hill_ref
from crosstune.links.resolve import unresolved_link
from crosstune.models import (
    Place,
    Recording,
    RecordingLink,
    RecordingLoop,
    Scan,
    StatusChange,
    Tune,
    User,
    UserSettings,
    UserTune,
)
from crosstune.names import names_text, split_name_text
from crosstune.places.matching import (
    MATCH_RADIUS_M,
    Area,
    distance_m,
    link_earlier_recordings,
    matching_place_id,
    unlink_place,
)
from crosstune.recordings.limit import plays, recording_room
from crosstune.recordings.loops import (
    clamp_loop,
    clamp_span,
    largest_free_stretch,
    loop_bounds,
    reclamp_recording_loops,
)
from crosstune.recordings.service import (
    ensure_place_job,
    ensure_split_jobs,
    ensure_trim_job,
    start_import,
)
from crosstune.recordings.split_rules import (
    fail_pieces,
    holds_original,
    is_timed_split_id,
    later_split,
    latest_split_pieces,
    split_first_cut,
    uncut_pieces,
    waiting_pieces,
)
from crosstune.recordings.trim_rules import clamp_trim, original_range
from crosstune.sync.tables import TABLES, fetch_owned, scrub_values, stored_unfiled_values
from crosstune.vocabulary import (
    LIMITS,
    MAX_LOOPS_PER_RECORDING,
    MAX_NAMES,
    MAX_SCANS_PER_TUNE,
    MAX_SPLIT_PIECES,
    MIN_LOOP_MS,
    MIN_TRIM_MS,
    PREMIUM_REQUIRED,
    SPLIT_FULL,
    SPLIT_ID_NOT_V7,
    SPLIT_REPLACED,
    SPLIT_UNNAMED,
    Instrument,
    PlaceOrigin,
    RecordingOrigin,
    RecordingSource,
    TableName,
)

if TYPE_CHECKING:
    from collections.abc import Iterable, Mapping
    from datetime import datetime

    from sqlalchemy import ColumnElement
    from sqlalchemy.ext.asyncio import AsyncSession
    from sqlalchemy.orm import InstrumentedAttribute

    from crosstune.billing.access import Access
    from crosstune.links.resolve import ResolvedLink
    from crosstune.schemas.common import Change
    from crosstune.sync.tables import SyncedRow


class RowRules:
    """Hooks a table adds around the generic upsert of one pushed row. The base adds none.

    One instance serves one change, so state a hook reads before the write, such as the
    stored row, is still there for a hook after it.
    """

    # Whether a batch applies this table's deletes first and holds back each upsert that
    # `overlaps` reports, so a row never loses room another change in the batch frees.
    defers_overlaps: ClassVar[bool] = False

    def __init__(
        self,
        session: AsyncSession,
        user_id: uuid.UUID,
        change: Change,
        resolved_links: Mapping[str, ResolvedLink] | None,
        access: Access,
    ) -> None:
        self.session = session
        self.user_id = user_id
        self.change = change
        self.resolved_links = resolved_links
        self.access = access

    @classmethod
    async def prepare_group(
        cls,
        session: AsyncSession,  # noqa: ARG003 -- a hook the subclasses fill in
        user_id: uuid.UUID,  # noqa: ARG003 -- a hook the subclasses fill in
        group: list[Change],  # noqa: ARG003 -- a hook the subclasses fill in
        push: list[Change],  # noqa: ARG003 -- a hook the subclasses fill in
    ) -> None:
        """Read what the table's hooks need for its changes in a push, once for the group.

        Runs before any of the group's changes applies, after earlier groups have written.
        State it leaves in `session.info` is dropped by `settle`.

        Args:
            session: The push's session.
            user_id: The pushing user.
            group: The push's changes to this table.
            push: Every change in the push, in client order.
        """
        return

    async def overlaps(self, data: dict[str, Any]) -> bool:  # noqa: ARG002 -- a hook the subclasses fill in
        """Whether the row's span, before any clamp, overlaps another live row's.

        Read only when `defers_overlaps` is set.
        """
        return False

    async def prepare(self, data: dict[str, Any]) -> str | None:  # noqa: ARG002 -- a hook the subclasses fill in
        """Rewrite the validated fields in place before the write.

        Returns:
            str | None: Why the change is refused, or None to write it.
        """
        return None

    async def _owned(self, row_id: uuid.UUID) -> SyncedRow | None:
        """The caller's row with this id in the change's table, or None if unknown or foreign."""
        return await fetch_owned(self.session, TABLES[self.change.table], row_id, self.user_id)

    async def live_siblings(
        self, parent_column: InstrumentedAttribute[uuid.UUID], parent_id: uuid.UUID
    ) -> int:
        """How many of the user's live rows share this parent, not counting this change's row.

        The count behind every per-parent cap, such as loops per recording.
        """
        # The table varies with the caller, so its columns aren't statically known here.
        model: Any = parent_column.class_
        live = await self.session.scalar(
            select(func.count())
            .select_from(model)
            .where(
                parent_column == parent_id,
                model.user_id == self.user_id,
                model.deleted_at.is_(None),
                model.id != self.change.id,
            )
        )
        return live or 0

    def _settle_names(
        self,
        data: dict[str, Any],
        stored: object | None,
        *,
        text_column: str,
        list_column: str,
    ) -> None:
        """Keep a column of names as text in step with its list of names, in place.

        Released Apple builds read and write only the text, and echo the list they pulled
        unchanged beside it, so an unchanged list never outranks new text. The rules, in order:

        1. A list pushed without text, or a new list beside the text it makes, is an edit of
           the list: it sets the text to the whole names that fit, and an empty list clears it.
           A list beside other text is an older build's stale echo, never an edit.
        2. The stored text keeps the stored list, since the text of a long list holds only
           the names that fit.
        3. Text that the pushed list makes keeps that list, so a name such as "Simon and
           Garfunkel" is never split.
        4. Any other text is an edit by an older build and becomes the list split from it.

        Args:
            data: The validated fields the upsert writes.
            stored: The caller's stored row, or None when it has none; read for the two columns.
            text_column: The column older clients read and write.
            list_column: The column that holds the names as a list.
        """
        pushed = self.change.data or {}
        limit = LIMITS[self.change.table][text_column]
        list_pushed = list_column in pushed
        list_text = names_text(data[list_column], limit=limit)
        list_edited = list_pushed and (
            text_column not in pushed
            or (
                data[text_column] == list_text
                and (stored is None or data[list_column] != getattr(stored, list_column))
            )
        )
        if list_edited:
            data[text_column] = list_text
        elif stored is not None and data[text_column] == getattr(stored, text_column):
            data[list_column] = list(getattr(stored, list_column))
        elif list_pushed and data[text_column] == list_text:
            return
        else:
            # Text within the column limit can still hold more short names than a list may.
            data[list_column] = split_name_text(data[text_column])[:MAX_NAMES]

    async def written(self, row: Any) -> None:  # noqa: ARG002 -- the row's model varies by table
        """Act on the row the upsert wrote, before the result is read."""
        return

    async def applied(self, row: Any) -> None:  # noqa: ARG002 -- the row's model varies by table
        """Act on the row in place after a change that applied, written now or before."""
        return

    async def stale(self, row: Any, data: dict[str, Any]) -> None:  # noqa: ARG002 -- a hook the subclasses fill in
        """Act on the stored row after an upsert that lost to it, given the change's fields."""
        return

    async def deleting(self, row: Any) -> None:  # noqa: ARG002 -- the row's model varies by table
        """Act on a live row a delete change is about to delete, before the delete writes."""
        return

    async def deleted(self, row: Any) -> None:  # noqa: ARG002 -- the row's model varies by table
        """Act on a row a delete change left deleted, written now or before."""
        return

    def revives_unfiled(self, stored: Any, data: dict[str, Any]) -> bool:  # noqa: ARG002 -- a hook the subclasses fill in
        """Whether the change brings back, unfiled, a stored row its parent's cascade deleted.

        Read only for a change that names, in one of the table's unfiled columns, the
        deleted parent whose cascade reached the stored row.
        """
        return False

    def stays_deleted(self, stored: Any, data: dict[str, Any]) -> bool:  # noqa: ARG002 -- a hook the subclasses fill in
        """Whether a change newer than its parent's delete still leaves the stored row deleted.

        Read only for a change that names, in one of the table's unfiled columns, the
        deleted parent whose cascade reached the stored row.
        """
        return False

    def may_refuse_revive(self) -> bool:
        """Whether `refuses_revive` may refuse this change, checked before the stored row is read.

        Lets every other upsert skip the read of the stored row that `refuses_revive` needs.
        """
        return False

    def refuses_revive(self, stored: Any) -> bool:  # noqa: ARG002 -- a hook the subclasses fill in
        """Whether the upsert leaves the deleted `stored` row deleted, answered stale with its tombstone.

        Called only when `may_refuse_revive` is true. A refused revive never moves the
        tombstone's stamp.
        """
        return False

    def revived(self, row: Any, *, wrote: bool) -> bool:  # noqa: ARG002 -- the row's model varies by table
        """Whether an applied upsert brought back a deleted row, reported on its result.

        Args:
            row: The row in place after the upsert.
            wrote: Whether the upsert wrote the row, rather than finding the change in place.
        """
        return False

    def refuses_delete(self, row: Any) -> bool:  # noqa: ARG002 -- the row's model varies by table
        """Whether a delete that would apply to the live `row` comes back stale instead.

        A refused delete never moves the row's stamp.
        """
        return False

    def revivable_parent(
        self,
        column: str,  # noqa: ARG002 -- a hook the subclasses fill in
        data: dict[str, Any],  # noqa: ARG002 -- a hook the subclasses fill in
        parent_latest_delete_at: datetime | None,  # noqa: ARG002 -- a hook the subclasses fill in
    ) -> uuid.UUID | None:
        """The deleted parent a stale upsert's client may bring back to keep its edit, or None.

        Read only for a change to a row the server holds that a deleted parent in `column`
        refuses. A named parent tells the client to keep the edit queued and resend it once
        the parent is back, so the row keeps its stamp.

        Args:
            column: The column that names the deleted parent.
            data: The change's validated fields.
            parent_latest_delete_at: The parent tombstone's updated_at, which a repeated
                delete moves.
        """
        return None

    async def answered(self, row: Any) -> None:  # noqa: ARG002 -- the row's schema varies by table
        """Act on the row an upsert's result returns, for every result but an invalid one."""
        return

    def result_fields(self) -> dict[str, Any]:
        """The fields that only this table's upsert results have, for every result but an invalid one."""
        return {}

    @classmethod
    def kept_by_cascade(cls) -> ColumnElement[bool] | None:
        """Match the rows a parent's cascade unfiles instead of deleting, or None for none.

        Read only for rows the parent names in one of the table's unfiled columns.
        """
        return None

    @classmethod
    async def settle(cls, session: AsyncSession, user_id: uuid.UUID) -> None:  # noqa: ARG003 -- a hook the subclasses fill in
        """Finish work the table's changes in one push queued, once all of them have applied."""
        return


class RecordingLinkRules(RowRules):
    """Store a pushed link in the shape the online paste path stores."""

    async def prepare(self, data: dict[str, Any]) -> str | None:
        """Rewrite the link's url, provider, ref, title, artwork, and page details in place."""
        brings_details = bool(data["key"] or data["tunings"])
        resolved: ResolvedLink | None = None
        if self.resolved_links is not None and data.get("title") is None:
            resolved = self.resolved_links.get(data["url"]) or unresolved_link(data["url"])
            # Store what the online paste path would have stored: the canonical url and the
            # provider the resolver identified, not the raw string the client happened to hold.
            data["url"] = resolved.url
            data["provider"] = resolved.provider
            data["provider_ref"] = resolved.provider_ref or data.get("provider_ref")
            data["title"] = resolved.title
            data["artwork_url"] = data.get("artwork_url") or resolved.artwork_url

        if data["provider"] == "other":
            # A client that predates a provider saves its links as other, and a titled link
            # is never resolved, so detect it here, without a fetch.
            provider, ref = detect_provider(data["url"])
            if provider != "other":
                data["url"] = normalize_url(data["url"], provider, ref)
                data["provider"] = provider
                data["provider_ref"] = ref

        # A client-sent ref is appended to the site origin, so only a valid one is kept.
        if data["provider"] == "slippery_hill" and not valid_slippery_hill_ref(
            data.get("provider_ref") or ""
        ):
            data["provider_ref"] = None

        stored = cast("RecordingLink | None", await self._owned(self.change.id))
        self._settle_details(data, stored=stored, resolved=resolved)
        was_read = (resolved is not None and resolved.page_read) or (
            data["provider"] == "slippery_hill" and brings_details
        )
        if was_read and (stored is None or stored.page_read_at is None):
            data["page_read_at"] = utc_now()
        return None

    def _settle_details(
        self,
        data: dict[str, Any],
        *,
        stored: RecordingLink | None,
        resolved: ResolvedLink | None,
    ) -> None:
        """Fill the key, mode, and tunings a push leaves empty, so it never clears them.

        Clients never edit these fields. A client that lets a person clear one needs a new rule
        here.

        The mode belongs to the key, so the two are kept or replaced together and an old
        mode never joins a new key.
        """
        if not data["key"]:
            source = stored if stored is not None and stored.key else resolved
            data["key"] = source.key if source else None
            data["mode"] = source.mode if source else None
        data["tunings"] = (
            data["tunings"]
            or (stored.tunings if stored else None)
            or (resolved.tunings if resolved else {})
        )


# The origins of a fix the server links to a saved place on its own.
_AUTOMATIC_ORIGINS = frozenset({PlaceOrigin.DEVICE.value, PlaceOrigin.FILE.value})


def _settle_repick(data: dict[str, Any], stored: Recording | None, *, same_point: bool) -> None:
    """Mark a 1.0.0 hand pick at the stored point as picked, and drop its echoed link.

    A 1.0.0 client drops the accuracy and sets its own name for a hand pick but echoes
    the automatic origin and link it pulled, which would leave the pick open to an
    address rename and shown under the linked place's name. A current client marks its
    own picks, and its other edits keep the name or the accuracy, so none reads as a pick.
    """
    if (
        stored is not None
        and same_point
        and stored.place_origin in _AUTOMATIC_ORIGINS
        and data["place_origin"] == stored.place_origin
        and data["place_name"] != stored.place_name
        and data["place_accuracy_m"] is None
        and stored.place_accuracy_m is not None
    ):
        data["place_origin"] = PlaceOrigin.PICKED.value
        if data["place_id"] == stored.place_id:
            data["place_id"] = None


# Where a push's place rules gather the areas its changes touched, until the places group ends.
_PLACE_AREAS = "crosstune.place_areas"


@dataclass(repr=False)
class _PlaceAreas:
    # Each place a change created or moved, read for its final state once the group ends.
    placed: dict[uuid.UUID, Place] = field(default_factory=dict)
    vacated: list[Area] = field(default_factory=list)


class PlaceRules(RowRules):
    """Link earlier recordings to a created or moved place, and unlink them from a deleted one.

    Linking waits until every place change in the push has applied, then runs once for all of
    them, so its cost grows with the push and not with how many places stand close together.
    """

    # The stored point as it was before the upsert, which refreshes the stored row in place.
    stored_point: tuple[float, float] | None = None

    def _areas(self) -> _PlaceAreas:
        return self.session.info.setdefault(_PLACE_AREAS, _PlaceAreas())

    async def prepare(self, data: dict[str, Any]) -> str | None:  # noqa: ARG002 -- the hook's signature
        """Remember the stored point to tell a move from a replay."""
        stored = await self.session.get(Place, self.change.id)
        if stored is not None and stored.user_id == self.user_id:
            self.stored_point = (stored.lat, stored.lon)
        return None

    async def applied(self, row: Place) -> None:
        """Queue a new or moved place, and the point it left, for linking.

        Runs for a replayed or stale push too, which leaves the point as it was and so
        links nothing a second time.
        """
        if row.deleted_at is None and self.stored_point != (row.lat, row.lon):
            areas = self._areas()
            areas.placed[row.id] = row
            # Moving away can leave a neighbor of the old point as some recording's only match.
            if self.stored_point is not None:
                lat, lon = self.stored_point
                areas.vacated.append(Area(lat=lat, lon=lon))

    # The point of a place this delete removes, read before the delete scrubs it.
    deleted_point: tuple[float, float] | None = None

    async def deleting(self, row: Place) -> None:
        """Remember the point the delete is about to scrub."""
        self.deleted_point = (row.lat, row.lon)

    async def deleted(self, row: Place) -> None:
        """Unlink the recordings filed under a deleted place, then queue its point for linking.

        The unlinked recordings keep their own names. A recording that matched both this place
        and a neighbor matched neither, so each live place near the deleted one may now match it.
        """
        await unlink_place(self.session, user_id=self.user_id, place_id=row.id)
        if self.deleted_point is not None:
            lat, lon = self.deleted_point
            self._areas().vacated.append(Area(lat=lat, lon=lon))

    @classmethod
    async def settle(cls, session: AsyncSession, user_id: uuid.UUID) -> None:
        """Link earlier recordings around every point the push's place changes touched."""
        areas: _PlaceAreas | None = session.info.pop(_PLACE_AREAS, None)
        if areas is None:
            return
        await link_earlier_recordings(
            session,
            user_id=user_id,
            areas=[
                Area(lat=row.lat, lon=row.lon, place_id=row.id)
                for row in areas.placed.values()
                if row.deleted_at is None
            ]
            + areas.vacated,
        )


# Where a push's recording rules keep each parent's count of live pieces failed as replaced,
# until the recordings group ends.
_REPLACED_PIECE_COUNTS = "crosstune.replaced_piece_counts"
# Where a push's recording rules gather each recording an upsert reached, and the recording
# it was split from, until the recordings group ends.
_SPLIT_PARENTS = "crosstune.split_parents"

# Splitting is Premium, and a split's size raises the recording's upload and duration caps.
_SPLIT_COLUMNS = ("split_id", "split_size")
_TRIM_COLUMNS = ("trim_start_ms", "trim_end_ms")
# Recording columns that clients older than them leave out of every push.
_RECORDING_DETAIL_COLUMNS = ("source_name", "source_url", "key", "mode", "tunings")


def _keep_stored(data: dict[str, Any], stored: object, columns: Iterable[str]) -> None:
    """Replace the pushed values of `columns` with the stored ones, in place."""
    for column in columns:
        data[column] = getattr(stored, column)


def _keep_omitted(
    data: dict[str, Any], pushed: Mapping[str, Any], stored: object, columns: Iterable[str]
) -> None:
    """Keep the stored value of each column the push leaves out, in place.

    The schema fills an omitted field with its default, so without this a client that
    predates a column would clear it on every edit.
    """
    _keep_stored(data, stored, [column for column in columns if column not in pushed])


# Recording columns a server job fills after the client created the row, in groups that a
# push clears by leaving every column empty. The import and transcode jobs fill the recorded
# date, and the import job alone fills the rest, along with the violin entry of the tunings.
_JOB_FILLED_DATE = ("recorded_at", "recorded_precision")
_IMPORT_FILLED = (
    ("player_names", "players"),
    ("source_name", "source_url"),
    ("key", "mode"),
    ("notes",),
)


def _keep_unseen_job_fills(
    data: dict[str, Any], stored: Recording, *, base_server_seq: int | None
) -> None:
    """Keep each job-filled value that a push clears unseen, in place.

    A client that edits before it pulls the job's result pushes those columns empty, so a
    client whose last copy of the row is older than the stored version keeps the stored
    values. A client that sends no version predates the field, and its clear stands, since
    a person's clear of their own data must stick. A push can always replace the values.
    """
    if base_server_seq is None or base_server_seq >= stored.server_seq:
        return
    groups = [_JOB_FILLED_DATE]
    # The import job fills an import's details; an own recording's are the musician's.
    if stored.origin != RecordingOrigin.OWN:
        groups.extend(_IMPORT_FILLED)
        _keep_violin_tuning(data, stored)
    for group in groups:
        if not any(data[column] for column in group):
            _keep_stored(data, stored, group)


def _keep_violin_tuning(data: dict[str, Any], stored: Recording) -> None:
    """Put the stored violin tuning back into pushed tunings that have none, in place.

    Only that entry is job-filled, so the other instruments stay as pushed.
    """
    violin = Instrument.VIOLIN.value
    if violin in stored.tunings and violin not in data["tunings"]:
        data["tunings"] = {**data["tunings"], violin: stored.tunings[violin]}


def _changes_trim(stored: Recording, data: dict[str, Any]) -> bool:
    """Whether the change's clamped trim differs from the stored one."""
    return any(data[column] != getattr(stored, column) for column in _TRIM_COLUMNS)


class RecordingRules(RowRules):
    """Hold a free plan to its limit, keep a trim inside the playback file, and start work."""

    stored: Recording | None = None
    # The recording a piece this push creates was split from.
    parent: Recording | None = None
    # The stored place as it was before the upsert, which refreshes `stored` in place.
    stored_place: tuple[float | None, float | None, str | None] | None = None
    # The stored split as it was before the upsert, for the same reason.
    stored_split_id: uuid.UUID | None = None
    # Whether a piece this push creates belongs to a split its parent no longer carries.
    split_replaced: bool = False

    async def prepare(self, data: dict[str, Any]) -> str | None:
        """Refuse an addition the plan has no room for or an over-quota revive, then settle the pushed trim.

        A free plan's edit is never refused for its trim or split: the stored values replace
        what the plan does not allow, and the rest of the change still applies. Any other trim
        is clamped to the stored row's playback range. Uses the row already in the database
        rather than the pushed values, so a stale push, which the upsert's timestamp check
        rejects, never has its rewritten trim mistaken for what was actually written.
        """
        self.stored = cast("Recording | None", await self._owned(self.change.id))
        split_id = data.get("split_id")
        # A stored split is echoed back by every device that pulled it, whatever its version.
        if (
            split_id is not None
            and not is_timed_split_id(split_id)
            and (self.stored is None or split_id != self.stored.split_id)
        ):
            return SPLIT_ID_NOT_V7
        if self.stored is not None:
            self.stored_split_id = self.stored.split_id
            self.stored_place = (
                self.stored.place_lat,
                self.stored.place_lon,
                self.stored.place_name,
            )
        if self.stored is not None:
            _keep_omitted(data, self.change.data or {}, self.stored, _RECORDING_DETAIL_COLUMNS)
        self._settle_names(
            data,
            self.stored,
            text_column="players",
            list_column="player_names",
        )
        if self.stored is not None:
            _keep_unseen_job_fills(data, self.stored, base_server_seq=self.change.base_server_seq)
        # Before every check that asks whether the push brings a split, so a split that
        # loses the merge never counts as one.
        self._merge_split(data)
        if await self._revive_over_quota(data):
            return OVER_QUOTA
        # Refused before the saved location match, so a refused change does no matching work.
        if self.stored is None and await self._addition_needs_premium(data):
            return PREMIUM_REQUIRED
        await self._settle_place(data)
        if self.stored is not None and not self.access.premium and self._upsert_writes(self.stored):
            _keep_stored(data, self.stored, _SPLIT_COLUMNS)
            await self._clamp_pushed_trim(data)
            # Asked last, since it reads every recording and most edits leave the trim alone.
            if _changes_trim(self.stored, data) and not await self._free_plan_may_trim(
                self.stored, pushed_split_id=split_id
            ):
                _keep_stored(data, self.stored, _TRIM_COLUMNS)
            return None
        return await self._clamp_pushed_trim(data)

    async def _clamp_pushed_trim(self, data: dict[str, Any]) -> str | None:
        """Clamp the pushed trim to the audio it may cover, in place.

        Returns:
            str | None: Why a new piece is refused, or None once the trim is clamped.
        """
        low = (
            max(self.stored.source_offset_ms, self.stored.playback_start_ms or 0)
            if self.stored
            else 0
        )
        high = self.stored.playback_end_ms if self.stored else None
        source_end = self.stored.source_duration_ms if self.stored else None
        if self.stored is None and data.get("split_from_id") is not None:
            parent = await self._piece_parent(data)
            if not isinstance(parent, Recording):
                return parent
            # A piece's trim is a range of the parent's source, which the parent's own
            # playback file may no longer cover.
            low, high = original_range(parent)
        end = data["trim_end_ms"]
        # A null end means the source end, which a playback file cut short no longer
        # reaches, so it is clamped as that end and only stays null where it still fits.
        if end is None and source_end is not None:
            end = source_end
        start, end = clamp_trim(data["trim_start_ms"], end, low=low, high=high)
        start, end = await self._hold_split_parent(data, start, end)
        if data["trim_end_ms"] is None and end == source_end:
            end = None
        data["trim_start_ms"], data["trim_end_ms"] = start, end
        return None

    async def _addition_needs_premium(self, data: dict[str, Any]) -> bool:
        """Whether a new recording belongs to a split or passes the limit, on a free plan."""
        if self.access.premium:
            return False
        if data["split_from_id"] is not None or data["split_id"] is not None:
            return True
        return await recording_room(self.session, self.user_id, self.access) == 0

    async def _free_plan_may_trim(
        self, stored: Recording, *, pushed_split_id: uuid.UUID | None
    ) -> bool:
        """Whether a free plan's push may change the stored recording's trim.

        A trim pushed with a split other than the stored one, made before or after it, leaves
        out the audio of that split's pieces, which the server refuses, so storing it would
        hide that audio. A recording that does not play keeps its stored trim too.

        Args:
            stored: The recording the change edits.
            pushed_split_id: The split the push carried, which `_merge_split` may have
                replaced in the change's fields.
        """
        return pushed_split_id in {None, stored.split_id} and await plays(
            self.session, stored, self.access
        )

    async def _revive_over_quota(self, data: dict[str, Any]) -> bool:
        """Whether the upsert would revive a deleted recording past the account's quota.

        A split that reaches a parent its tune's cascade deleted is never refused: had it
        arrived first, the cascade would have unfiled the parent with no quota check, and
        once a piece waits on the parent its files count anyway.
        """
        stored = self.stored
        if stored is None or stored.deleted_at is None or not self._upsert_writes(stored):
            return False
        if (
            self.access.premium
            and data["split_id"] is not None
            and data["split_id"] != stored.split_id
            and await removed_by_tune_delete(self.session, stored)
        ):
            return False
        return await revive_exceeds_quota(self.session, stored, self.access.quota_bytes)

    def _merge_split(self, data: dict[str, Any]) -> None:
        """Keep the stored split unless the pushed one was made later, in place.

        A split merges apart from the row's `updated_at`: a device that has not pulled a
        split pushes the parent without it, or with an older split, in an edit stamped after
        it. The later split wins whichever push arrives first, and no push clears one.
        """
        stored = self.stored
        if stored is None or stored.split_id is None or self._brings_split(stored, data):
            return
        _keep_stored(data, stored, _SPLIT_COLUMNS)

    def _brings_split(self, stored: Recording, data: dict[str, Any]) -> bool:
        """Whether the push carries a split that gives the stored recording its first or replaces its own.

        Returns:
            bool: False for no split, the stored split, or a split made before the stored one.
        """
        pushed = data.get("split_id")
        if pushed is None or not is_timed_split_id(pushed):
            return False
        if stored.split_id is None:
            return True
        return later_split(
            pushed,
            pushed_by=self.change.updated_at,
            stored=stored.split_id,
            stored_by=stored.updated_at,
        )

    async def _hold_split_parent(
        self, data: dict[str, Any], start: int, end: int | None
    ) -> tuple[int, int | None]:
        """Keep a split parent's trim inside its stored start and its split's first piece.

        A device that has not pulled the split pushes the parent's full trim, which would
        widen the parent over its pieces' audio. Before any piece arrives the end stays as
        pushed, and `_narrow_to_piece` holds it once one does.

        Returns:
            tuple[int, int | None]: The trim, narrowed where the push widened it.
        """
        stored = self.stored
        if stored is None or stored.split_id is None or data["split_id"] != stored.split_id:
            return start, end
        first_cut = await split_first_cut(self.session, stored)
        return _held_inside_split(start, end, low=stored.trim_start_ms, high=first_cut)

    async def stale(self, row: Recording, data: dict[str, Any]) -> None:
        """Store a split that lost the row to a newer edit but was made after the stored split.

        A device that has not pulled the split edits the parent later without it, or with an
        older split. Were that edit to keep the split columns, the split's pieces would wait on
        a parent that no longer carries their split, and the parent's trim would cover their
        audio. The split columns and the held trim are written as `_hold_split_parent` holds an
        applied push, and `updated_at` stays, so the newer edit keeps every other field.
        """
        # `prepare` left the stored split in `data` unless the pushed one was made later.
        if data["split_id"] in {None, row.split_id} or not self.access.premium:
            return
        row.split_id, row.split_size = data["split_id"], data["split_size"]
        first_cut = await split_first_cut(self.session, row)
        await self._store_held_trim(row, low=data["trim_start_ms"], high=first_cut)
        await self._fail_pieces_of_other_splits(row)

    async def _narrow_to_piece(self, parent: Recording, piece: Recording) -> None:
        """Narrow a parent that reaches past the start of a new piece of its split.

        An edit from a device that has not pulled the split can leave the parent's trim over
        the pieces' audio until the first of them arrives and names where they begin.
        """
        cut, end = piece.trim_start_ms, parent.trim_end_ms
        if parent.split_id != piece.created_by_split_id or (end is not None and end <= cut):
            return
        low = parent.source_offset_ms
        # A client never cuts this close to the start. Such a piece would empty the parent's
        # trim and delete its loops.
        if cut - low < MIN_TRIM_MS:
            return
        await self._store_held_trim(parent, low=low, high=cut)

    async def _store_held_trim(self, parent: Recording, *, low: int, high: int | None) -> None:
        """Hold a stored parent's trim to `[low, high]`, and let its file and loops follow.

        `updated_at` stays, so the hold never beats an edit a device has yet to push.
        """
        parent.trim_start_ms, parent.trim_end_ms = _held_inside_split(
            parent.trim_start_ms, parent.trim_end_ms, low=low, high=high
        )
        bump_server_seq(parent)
        # The result is serialized from this row, and server_seq is still a SQL expression.
        await self.session.flush()
        await self.session.refresh(parent)
        await ensure_trim_job(self.session, parent)
        await reclamp_recording_loops(self.session, parent, parent.updated_at)

    async def _fail_pieces_of_other_splits(self, row: Recording) -> None:
        """Fail every waiting piece of a split made before the one the push left on its recording.

        The split job cuts only the recording's latest split, so those pieces would wait
        for a cut that never comes. The push fails them when a split lands on the parent,
        whether it replaced another split or the pieces arrived before any split did, and
        stores a piece of an earlier split that arrives later already failed. A piece of a
        split made later still waits, since its own split replaces this one when it lands.
        """
        # A row new to this push has no pieces yet: a piece is refused before its parent exists.
        if self.stored is None or row.split_id in {None, self.stored_split_id}:
            return
        others = await self.session.scalars(
            select(Recording).where(
                waiting_pieces(row.id),
                Recording.user_id == self.user_id,
                Recording.created_by_split_id.is_distinct_from(row.split_id),
            )
        )
        earlier = [
            piece.id
            for piece in others
            if piece.created_by_split_id is None
            or later_split(
                row.split_id,
                pushed_by=row.updated_at,
                stored=piece.created_by_split_id,
                stored_by=piece.updated_at,
            )
        ]
        if not earlier:
            return
        await fail_pieces(
            self.session, select(Recording).where(Recording.id.in_(earlier)), SPLIT_REPLACED
        )
        self._forget_replaced_counts()

    async def _revive_parent_a_tune_delete_removed(self, parent: Recording) -> bool:
        """Bring back, unfiled, a parent its tune's cascade deleted before this piece arrived.

        A tune delete unfiles a parent whose waiting piece needs its original, so a piece
        that arrives after the delete must leave the parent the same way, remembering the
        tune so its revival files the parent back. Only `deleted_at`, `tune_id`, and that
        memory change: content the delete scrubbed comes back only with a push that carries
        it. A parent deleted on its own stays deleted. The caller flushes.

        Returns:
            bool: True when the parent was revived.
        """
        tune_id = parent.tune_id
        if tune_id is None or not await removed_by_tune_delete(self.session, parent):
            return False
        remembered = stored_unfiled_values(TABLES["recordings"], "tune_id", tune_id)
        for column, value in remembered.items():
            setattr(parent, column, value)
        parent.deleted_at = None
        parent.tune_id = None
        bump_server_seq(parent)
        self._forget_replaced_counts()
        return True

    def _replaced_counts(self) -> dict[uuid.UUID, int]:
        """Return each parent's live pieces failed as replaced, as counted earlier in this push."""
        return self.session.info.setdefault(_REPLACED_PIECE_COUNTS, {})

    def _forget_replaced_counts(self) -> None:
        """Drop the counted pieces, after a write that may change how many are live or failed."""
        self.session.info.pop(_REPLACED_PIECE_COUNTS, None)

    async def _piece_parent(self, data: dict[str, Any]) -> Recording | str | None:
        """Check a new piece against the recording it was split from.

        A piece of a split made before the parent's latest is stored failed, not refused, so
        it ends the same as one stored before the newer split replaced its own. A piece of a
        split made after it waits, as one stored before its parent carried any split does.

        Returns:
            Recording | str | None: The parent recording; the reason to refuse the piece;
            or None when the parent is not one of this user's recordings, which the
            parent check refuses on its own.
        """
        created_by = data.get("created_by_split_id")
        if created_by is None:
            return SPLIT_UNNAMED
        parent = cast("Recording | None", await self._owned(data["split_from_id"]))
        if parent is None:
            return None
        if (
            parent.split_id is not None
            and created_by != parent.split_id
            and not self._made_after_parent_split(created_by, parent)
        ):
            return await self._replaced_piece_parent(parent)
        # A failed parent stores every new piece failed, so its failed pieces count too:
        # nothing else bounds them.
        counted = uncut_pieces(parent.id) if parent.state == "failed" else waiting_pieces(parent.id)
        held, uncut = (
            await self.session.execute(
                select(
                    func.count().filter(latest_split_pieces(parent.id, created_by)),
                    func.count().filter(counted),
                ).where(Recording.split_from_id == parent.id)
            )
        ).one()
        # Unknown for a split that has not reached the parent yet.
        size = parent.split_size if parent.split_id == created_by else None
        if size is not None and held >= size - 1:
            return SPLIT_FULL
        # Every piece is cut from the parent's original, so the parent's pieces waiting for
        # a cut, of every split, are held to one split's worth. This also holds a piece that
        # arrives before its parent's split. Under a parent that has not failed, failed
        # pieces never count, so a split that failed never stops the person from splitting
        # the recording again.
        if uncut >= MAX_SPLIT_PIECES - 1:
            return SPLIT_FULL
        self.parent = parent
        return parent

    def _made_after_parent_split(self, created_by: uuid.UUID, parent: Recording) -> bool:
        """Whether a new piece's split was made after the parent's, so it waits for that split.

        Its parent push replaces the parent's split when it lands, so the piece is not
        stored failed in the order where it arrives first.
        """
        return (
            parent.split_id is not None
            and is_timed_split_id(created_by)
            and later_split(
                created_by,
                pushed_by=self.change.updated_at,
                stored=parent.split_id,
                stored_by=parent.updated_at,
            )
        )

    async def _replaced_piece_parent(self, parent: Recording) -> Recording | str:
        """Accept a piece of a split the parent no longer carries, to be stored failed.

        Replaced pieces are failed, so the ceiling on waiting pieces never counts them, and a
        cap on the parent's live pieces failed as replaced bounds them instead. Pieces cut
        from earlier splits and deleted pieces never count, so splitting a recording again
        and again in normal use never reaches the cap.

        The count is read once per parent in a push, and each replaced piece stored after it
        adds one, so a batch of many such pieces reads it once.

        Returns:
            Recording | str: The parent recording, or the reason to refuse the piece.
        """
        counts = self._replaced_counts()
        replaced = counts.get(parent.id)
        if replaced is None:
            replaced = await self.session.scalar(
                select(func.count()).where(
                    Recording.split_from_id == parent.id,
                    Recording.deleted_at.is_(None),
                    Recording.error == SPLIT_REPLACED,
                )
            )
            replaced = counts[parent.id] = replaced or 0
        if replaced >= MAX_SPLIT_PIECES - 1:
            return SPLIT_FULL
        self.split_replaced = True
        self.parent = parent
        return parent

    async def _settle_place(self, data: dict[str, Any]) -> None:
        """Set the pushed place link and origin in place, and link a new fix to its place.

        A client that predates saved places omits both keys, and an omitted key keeps
        the stored value rather than writing null. A 1.0.0 client may instead echo the
        stored values it kept from an earlier pull, so an origin pushed unchanged with
        new coordinates is inferred again rather than trusted, unless it is a pick that
        links another place. A link is stored only when it names a live place of this
        user, and a link the stored row already had survives new coordinates only while
        they stay within the match radius of the place, so a stale or raced link is
        dropped instead of refusing the recording. A device or file fix at new
        coordinates is linked to the one saved place it matches, so it shows that name
        even before, or without, an Apple Maps lookup.
        """
        # Locals stay scrubbable by name or non-sensitive: error reports keep frame locals.
        stored = self.stored
        same_point = stored is not None and (data["place_lat"], data["place_lon"]) == (
            stored.place_lat,
            stored.place_lon,
        )

        if stored is not None:
            _keep_omitted(data, self.change.data or {}, stored, ("place_id",))
        _settle_repick(data, stored, same_point=same_point)
        # The server links a device or file fix without touching updated_at, so a client that has
        # not pulled that link yet pushes null for it; no client unlinks such a recording in place.
        if (
            data["place_id"] is None
            and stored is not None
            and same_point
            and stored.place_id is not None
            and data["place_origin"] in _AUTOMATIC_ORIGINS
        ):
            data["place_id"] = stored.place_id
        if data["place_lat"] is None or data["place_lon"] is None:
            data["place_id"] = None
            data["place_origin"] = None
            return

        # A pick that links another place is no echo, which repeats the link it pulled.
        relinked = (
            stored is not None
            and data["place_origin"] == PlaceOrigin.PICKED.value
            and data["place_id"] is not None
            and data["place_id"] != stored.place_id
        )
        if data["place_id"] is not None and not await self._keeps_link(
            data, stored, same_point=same_point
        ):
            data["place_id"] = None

        echoed = (
            stored is not None
            and not same_point
            and not relinked
            and data["place_origin"] == stored.place_origin
        )
        if data["place_origin"] is None or echoed:
            if data["place_accuracy_m"] is not None:
                data["place_origin"] = PlaceOrigin.DEVICE.value
            elif same_point and stored.place_origin is not None:
                data["place_origin"] = stored.place_origin
            elif data["place_name"] is None and data.get("source") == RecordingSource.UPLOAD.value:
                data["place_origin"] = PlaceOrigin.FILE.value
            else:
                data["place_origin"] = PlaceOrigin.PICKED.value

        if (
            data["place_id"] is None
            and not same_point
            and data["place_origin"] in _AUTOMATIC_ORIGINS
        ):
            data["place_id"] = await matching_place_id(
                self.session,
                user_id=self.user_id,
                lat=data["place_lat"],
                lon=data["place_lon"],
                accuracy_m=data["place_accuracy_m"],
            )

    async def _keeps_link(
        self, data: dict[str, Any], stored: Recording | None, *, same_point: bool
    ) -> bool:
        """Whether the pushed `place_id` names a live place of this user the recording may link to.

        A link the stored row already had, pushed again with new coordinates, is the stale
        echo of a client that predates saved places, unless the new point still lies within
        the match radius of the place, as a search pick of that same place does.
        """
        place = await self.session.scalar(
            select(Place).where(
                Place.id == data["place_id"],
                Place.user_id == self.user_id,
                Place.deleted_at.is_(None),
            )
        )
        if place is None:
            return False
        if stored is None or same_point or data["place_id"] != stored.place_id:
            return True
        return (
            distance_m(data["place_lat"], data["place_lon"], place.lat, place.lon) <= MATCH_RADIUS_M
        )

    def _upsert_writes(self, stored: Recording) -> bool:
        """Whether the upsert would write over the caller's `stored`, rather than report stale."""
        return stored.updated_at < self.change.updated_at

    def _place_may_need_name(self, row: Recording) -> bool:
        """Whether this push could have left the row with coordinates to name.

        `applied` also runs for a replayed or stale push, which must not spend another
        lookup on coordinates whose lookup already ran or is pending.
        """
        if self.stored_place is None:
            return True
        lat, lon, name = self.stored_place
        cleared_name = name is not None and row.place_name is None
        return (row.place_lat, row.place_lon) != (lat, lon) or cleared_name

    async def applied(self, row: Recording) -> None:
        """Queue trim and place jobs, re-clamp the loops, and start what the push created.

        The push queues split jobs once for its whole batch.
        """
        await self._fail_pieces_of_other_splits(row)
        created_piece = self.stored is None and row.split_from_id is not None
        if created_piece:
            parent = self.parent
            if parent is not None and parent.state == "failed":
                # A failed parent has nothing to cut the piece from.
                row.state, row.error = "failed", parent.error
            elif self.split_replaced:
                row.state, row.error = "failed", SPLIT_REPLACED
            else:
                row.state = "processing"
            bump_server_seq(row)
            revived = (
                parent is not None
                and row.state == "processing"
                and await self._revive_parent_a_tune_delete_removed(parent)
            )
            # The result is serialized from these rows, and server_seq is still a SQL
            # expression.
            await self.session.flush()
            await self.session.refresh(row)
            if revived and parent is not None:
                await self.session.refresh(parent)
                await reclamp_recording_loops(self.session, parent, parent.updated_at)
            if parent is not None:
                await self._narrow_to_piece(parent, row)
        # Queued from the row as committed by the upsert, in the same transaction as the push.
        await ensure_trim_job(self.session, row)
        if self._place_may_need_name(row):
            await ensure_place_job(self.session, row)
        await reclamp_recording_loops(self.session, row, self.change.updated_at)
        # Only a row this push created starts an import, so an update never queues a second
        # fetch and an existing recording can't be turned into one.
        if self.stored is None and row.source == RecordingSource.IMPORT:
            await start_import(self.session, row, self.access)
            # The result is serialized from this row, and server_seq is still a SQL expression.
            await self.session.flush()
            await self.session.refresh(row)
        counts = self._replaced_counts()
        if (
            created_piece
            and row.split_from_id in counts
            and row.deleted_at is None
            and row.error == SPLIT_REPLACED
        ):
            counts[row.split_from_id] += 1

    async def written(self, row: Recording) -> None:  # noqa: ARG002 -- the hook's signature
        """Drop the counted replaced pieces when the upsert rewrote a stored recording."""
        if self.stored is not None:
            self._forget_replaced_counts()

    async def deleting(self, row: Recording) -> None:  # noqa: ARG002 -- the hook's signature
        """Drop the counted replaced pieces, since the recording may be one of them."""
        self._forget_replaced_counts()

    def revives_unfiled(self, stored: Recording, data: dict[str, Any]) -> bool:
        """Whether the change carries a split its stored row lacks, on a plan that may split.

        A row with no audio left to cut a piece from is never brought back for a split.
        """
        # Runs before `prepare` merges the split, so a split that loses the merge is checked here.
        return self.access.premium and has_audio_to_cut(stored) and self._brings_split(stored, data)

    def stays_deleted(self, stored: Recording, data: dict[str, Any]) -> bool:
        """Whether a newer split leaves a recording its tune's cascade deleted still deleted.

        A failed recording follows the newer write like any other row and comes back
        unfiled, since the split-first order unfiles it too. A purged one stays deleted:
        the purge removed its files and no client uploads them again, so its pieces could
        never be cut, and only the delete-first order can reach a purged row.
        """
        purged = stored.state == "pending_upload"
        return purged and data.get("split_id") is not None

    def may_refuse_revive(self) -> bool:
        """Whether the change is a re-send, the only upsert `refuses_revive` refuses."""
        return self.change.resent

    def refuses_revive(self, stored: Recording) -> bool:  # noqa: ARG002 -- the hook's signature
        """Refuse every re-send over a deleted recording; `may_refuse_revive` passes no other upsert.

        A musician's delete of the recording outlasts the tune's revival.
        """
        return True

    async def answered(self, row: Any) -> None:
        """Gather the recording and the one it was split from, for the push's split jobs.

        A stale result counts too, since it can still store a split on its parent.
        """
        parents: set[uuid.UUID | None] = self.session.info.setdefault(_SPLIT_PARENTS, set())
        parents.update((row.id, row.split_from_id))

    @classmethod
    def kept_by_cascade(cls) -> ColumnElement[bool]:
        """Match a recording whose original a waiting piece still needs, so it can be cut."""
        return holds_original()

    @classmethod
    async def settle(cls, session: AsyncSession, user_id: uuid.UUID) -> None:  # noqa: ARG003 -- the hook's signature
        """Queue the split jobs the push's recordings need, and drop the counted pieces."""
        session.info.pop(_REPLACED_PIECE_COUNTS, None)
        await ensure_split_jobs(session, session.info.pop(_SPLIT_PARENTS, set()))


def has_audio_to_cut(recording: Recording) -> bool:
    """Whether a deleted recording still has audio a piece can be cut from.

    Call this before reviving a deleted recording for a split. A failed recording, or one
    the purge reset to wait for an upload, has none, as `holds_original` judges.
    """
    return recording.state not in ("failed", "pending_upload")


async def removed_by_tune_delete(session: AsyncSession, recording: Recording) -> bool:
    """Whether a tune's cascade deleted the recording while it still had audio to cut from.

    Call this before reviving a deleted recording for a split. The cascade stamps the
    tune's `deleted_at` on the recording, so equal stamps mean the latest delete of the tune
    reached it, and `deleted_with_tune` tells it from a direct delete at the same stamp.
    """
    if recording.deleted_at is None or recording.tune_id is None or not recording.deleted_with_tune:
        return False
    if not has_audio_to_cut(recording):
        return False
    tune = await session.get(Tune, recording.tune_id)
    return tune is not None and tune.deleted_at == recording.deleted_at


def _held_inside_split(
    start: int, end: int | None, *, low: int, high: int | None
) -> tuple[int, int | None]:
    """Narrow a split parent's trim to `[low, high]`, where `high` is its split's first cut.

    `high` is None while no piece of the split is stored, which leaves the end as it is.

    A null end means the source end, which lies past the first cut, so it moves to `high`.
    """
    if high is not None and (end is None or end > high):
        end = high
    return clamp_trim(start, end, low=low, high=high)


class RecordingLoopRules(RowRules):
    """Keep a pushed loop inside its recording's trim, off its other loops, and under the cap."""

    defers_overlaps = True

    async def overlaps(self, data: dict[str, Any]) -> bool:
        """Whether the loop's span, before any clamp, overlaps another of the user's live loops."""
        hit = await self.session.scalar(
            select(RecordingLoop.id)
            .where(
                RecordingLoop.recording_id == data["recording_id"],
                RecordingLoop.user_id == self.user_id,
                RecordingLoop.deleted_at.is_(None),
                RecordingLoop.id != self.change.id,
                RecordingLoop.start_ms < data["end_ms"],
                RecordingLoop.end_ms > data["start_ms"],
            )
            .limit(1)
        )
        return hit is not None

    async def prepare(self, data: dict[str, Any]) -> str | None:
        """Clamp the loop and enforce the cap in place.

        A loop that no longer fits gets `deleted_at` and the delete's scrub values set in
        `data`, so it is stored as a tombstone with no content.
        """
        if not await self._clamp(data):
            data["deleted_at"] = self.change.updated_at
            data.update(scrub_values(TABLES["recording_loops"]))
            return None
        if not await self._write_keeps_live_count(data["recording_id"]) and (
            await self.live_siblings(RecordingLoop.recording_id, data["recording_id"])
            >= MAX_LOOPS_PER_RECORDING
        ):
            return "loop limit reached"
        return None

    async def _clamp(self, data: dict[str, Any]) -> bool:
        """Keep the loop inside its recording's trim and off its other live loops, in place.

        Returns:
            bool: True when the loop fits, in which case `data` holds the longest stretch of
                the clamped span that no other live loop takes. False when too little of the
                loop remains or its recording is deleted, in which case `data` holds the
                clamped span and the loop must be stored deleted.
        """
        recording = await self.session.get(Recording, data["recording_id"])
        if recording is None:
            return True
        if recording.deleted_at is not None:
            return False
        low, high = loop_bounds(recording)
        fits = clamp_loop(data["start_ms"], data["end_ms"], low=low, high=high) is not None
        data["start_ms"], data["end_ms"] = clamp_span(
            data["start_ms"], data["end_ms"], low=low, high=high
        )
        if not fits:
            return False
        taken = await self.session.execute(
            select(RecordingLoop.start_ms, RecordingLoop.end_ms).where(
                RecordingLoop.recording_id == data["recording_id"],
                RecordingLoop.user_id == self.user_id,
                RecordingLoop.deleted_at.is_(None),
                RecordingLoop.id != self.change.id,
            )
        )
        free = largest_free_stretch(
            data["start_ms"], data["end_ms"], [(start, end) for start, end in taken]
        )
        if free is None or free[1] - free[0] < MIN_LOOP_MS:
            return False
        data["start_ms"], data["end_ms"] = free
        return True

    async def _write_keeps_live_count(self, recording_id: uuid.UUID) -> bool:
        """Whether this write cannot add a live loop to `recording_id`, so the cap does not apply.

        True when the stored loop's timestamp is not older than the change, so last-write-wins
        writes nothing, or when the stored loop is already live on that recording.
        """
        stored = await self.session.get(RecordingLoop, self.change.id)
        if stored is None or stored.user_id != self.user_id:
            return False
        if stored.updated_at >= self.change.updated_at:
            return True
        return stored.deleted_at is None and stored.recording_id == recording_id


class ScanRules(RowRules):
    """Keep a scan on its tune and under the tune's limit."""

    async def prepare(self, data: dict[str, Any]) -> str | None:
        """Refuse a scan that moves tune, passes the tune's limit, or revives past the quota."""
        stored = await self.session.get(Scan, self.change.id)
        if stored is not None and stored.user_id == self.user_id:
            if stored.tune_id != data["tune_id"]:
                return "tune_id is fixed"
            if stored.updated_at >= self.change.updated_at or stored.deleted_at is None:
                return None
            if await revive_exceeds_quota(self.session, stored, self.access.quota_bytes):
                return OVER_QUOTA
        if await self.live_siblings(Scan.tune_id, data["tune_id"]) >= MAX_SCANS_PER_TUNE:
            return "scan limit reached"
        return None


def delete_applies(delete_at: datetime | None, stored_updated_at: datetime) -> bool:
    """Whether a delete stamped `delete_at` applies to a row stamped `stored_updated_at`.

    Call this wherever a delete is judged, or predicted from the stored stamp before it
    runs, so both use the same comparison. Equal stamps apply.
    """
    return delete_at is not None and stored_updated_at <= delete_at


# Where a push's tune rules keep the caller's user tunes for the tunes group, until it ends.
_CALLER_USER_TUNES = "crosstune.caller_user_tunes"


@dataclass(frozen=True)
class _CallerUserTunes:
    """The caller's user tunes for the tunes a push changes, read once per push.

    deleted_with_tune_ids names the tunes whose user tune is still deleted by the tune's delete.
    live_edited_at maps each tune whose user tune is live to that user tune's updated_at.
    """

    deleted_with_tune_ids: frozenset[uuid.UUID] = frozenset()
    live_edited_at: Mapping[uuid.UUID, datetime] = MappingProxyType({})


def _delete_stamps(changes: Iterable[Change]) -> dict[uuid.UUID, datetime]:
    """Map each row the deletes among `changes` name to the newest of their stamps."""
    stamps: dict[uuid.UUID, datetime] = {}
    for change in changes:
        if change.op == "delete":
            stamps[change.id] = max(change.updated_at, stamps.get(change.id, change.updated_at))
    return stamps


class TuneRules(RowRules):
    """Report a tune's revival, and keep a tune whose notes were edited after its delete."""

    # Whether the stored tune was deleted before the upsert, which refreshes it in place.
    stored_deleted: bool = False

    @classmethod
    async def prepare_group(
        cls, session: AsyncSession, user_id: uuid.UUID, group: list[Change], push: list[Change]
    ) -> None:
        """Read the caller's user tunes for the group's tunes, in one query.

        A reviving push that committed without its response arriving leaves the tune live and
        the caller's user tune deleted, so a replay still reports the revival until the client
        restores it. Only a user tune the tune's delete removed counts: one the musician
        removed on its own stays removed when the tune is edited. A tune deleted earlier in
        the push is covered by the stored row's own deleted state. A live user tune edited
        after a tune's delete makes that delete stale, unless the push also deletes that user
        tune by its own id and that delete applies, as `delete_applies` judges it from the
        stamps, a re-send's earlier stamp included: it runs after the tune's, so no live user
        tune is left to keep the tune. A user tune only named in the tune delete's cascaded
        list still counts, since a client names every user tune under the tune there.
        """
        tune_ids = {change.id for change in group}
        if not tune_ids:
            return
        deleted_in_push = _delete_stamps(change for change in push if change.table == "user_tunes")
        rows = await session.execute(
            select(
                UserTune.id,
                UserTune.tune_id,
                UserTune.deleted_at,
                UserTune.deleted_with_tune,
                UserTune.updated_at,
                UserTune.resent_over_at,
            ).where(UserTune.user_id == user_id, UserTune.tune_id.in_(tune_ids))
        )
        deleted_with_tune: set[uuid.UUID] = set()
        live_edited_at: dict[uuid.UUID, datetime] = {}
        for (
            user_tune_id,
            tune_id,
            deleted_at,
            was_deleted_with_tune,
            updated_at,
            resent_over_at,
        ) in rows:
            if deleted_at is not None:
                if was_deleted_with_tune:
                    deleted_with_tune.add(tune_id)
            elif not delete_applies(
                delete_at=deleted_in_push.get(user_tune_id),
                stored_updated_at=resent_over_at or updated_at,
            ):
                live_edited_at[tune_id] = updated_at
        session.info[_CALLER_USER_TUNES] = _CallerUserTunes(
            deleted_with_tune_ids=frozenset(deleted_with_tune),
            live_edited_at=MappingProxyType(live_edited_at),
        )

    def _caller_user_tunes(self) -> _CallerUserTunes:
        return self.session.info.get(_CALLER_USER_TUNES, _CallerUserTunes())

    async def prepare(self, data: dict[str, Any]) -> str | None:
        """Remember whether the stored tune is deleted, and keep the composer text and list in step.

        The deleted state tells a revival from an edit.
        """
        stored = await self.session.get(Tune, self.change.id)
        if stored is not None and not TABLES["tunes"].row_owned_by(stored, self.user_id):
            stored = None
        self.stored_deleted = stored is not None and stored.deleted_at is not None
        self._settle_names(
            data,
            stored,
            text_column="composer",
            list_column="composer_names",
        )
        return None

    def revived(self, row: Tune, *, wrote: bool) -> bool:
        """Whether the upsert brought back a deleted tune.

        A replay counts while its user tune is still deleted with the tune.
        """
        return row.deleted_at is None and (
            (self.stored_deleted and wrote)
            or row.id in self._caller_user_tunes().deleted_with_tune_ids
        )

    def refuses_delete(self, row: Tune) -> bool:
        """Whether a live user tune of the caller was edited after the delete.

        A notes edit newer than a tune's delete keeps the tune, as it does when the edit
        arrives second and brings the tune back, so push order does not decide the outcome.
        The tune keeps its stamp too, so an edit to it stamped before the delete applies
        whichever of the two arrives first.
        """
        edited_at = self._caller_user_tunes().live_edited_at.get(row.id)
        return edited_at is not None and edited_at > self.change.updated_at

    @classmethod
    async def settle(cls, session: AsyncSession, user_id: uuid.UUID) -> None:  # noqa: ARG003 -- the hook's signature
        """Drop the caller's user tunes read for the group."""
        session.info.pop(_CALLER_USER_TUNES, None)


class UserTuneRules(RowRules):
    """Record each change of a user tune's status in its history."""

    prior_status: str | None = None

    async def prepare(self, data: dict[str, Any]) -> str | None:
        """Read the status stored before the write, and keep the learned-from text and list in step.

        The stored status goes in the history row.
        """
        # A column read, never an instance: the upsert's populate_existing would overwrite it.
        stored = (
            await self.session.execute(
                select(UserTune.status, UserTune.learned_from, UserTune.learned_from_names).where(
                    UserTune.id == self.change.id, UserTune.user_id == self.user_id
                )
            )
        ).one_or_none()
        self.prior_status = stored.status if stored is not None else None
        self._settle_names(
            data,
            stored,
            text_column="learned_from",
            list_column="learned_from_names",
        )
        return None

    def may_refuse_revive(self) -> bool:
        """Whether the change is a re-send, the only upsert `refuses_revive` refuses."""
        return self.change.resent

    def refuses_revive(self, stored: UserTune) -> bool:
        """Whether a re-send is over a user tune the musician removed, not its tune's delete.

        A revival brings back only what its tune's delete removed: the musician's own removal
        of the tune from their library outlasts it.
        """
        return not stored.deleted_with_tune

    def revivable_parent(
        self, column: str, data: dict[str, Any], parent_latest_delete_at: datetime | None
    ) -> uuid.UUID | None:
        """Name the deleted tune when the edit is newer than the tune's latest delete.

        An edit older than a repeated delete is not revivable: its tune upsert stays stale,
        so naming the tune would make the client retry on every push.
        """
        if (
            column == "tune_id"
            and parent_latest_delete_at is not None
            and self.change.updated_at > parent_latest_delete_at
        ):
            return data["tune_id"]
        return None

    async def written(self, row: UserTune) -> None:
        """Add a history row when the written user tune holds a different status than before."""
        if row.status == self.prior_status:
            return
        self.session.add(
            StatusChange(
                id=uuid.uuid4(),
                user_id=self.user_id,
                user_tune_id=self.change.id,
                from_status=self.prior_status,
                to_status=row.status,
                changed_at=self.change.updated_at,
                server_seq=next_server_seq(),
            )
        )


SETTINGS_NAMESPACE = uuid.UUID("5d1c0b8a-3e7f-4a92-9c64-2b8e1f0a7d33")
"""The namespace every client derives a settings row id from. It must match the clients'."""


def settings_id(clerk_user_id: str) -> uuid.UUID:
    """The id of a Clerk user's one settings row, as every client derives it."""
    return uuid.uuid5(SETTINGS_NAMESPACE, clerk_user_id)


_AI_PERMISSIONS = ("ai_photos_allowed", "ai_text_allowed")


class UserSettingsRules(RowRules):
    """Holds a settings row to its account's derived id and keeps stored values a push omits."""

    _saw_latest_row = False

    def result_fields(self) -> dict[str, Any]:
        """Tell the client whether it held the row that was stored before this change."""
        return {"saw_latest_row": self._saw_latest_row}

    async def prepare(self, data: dict[str, Any]) -> str | None:
        """Refuse any id but the account's derived one, and keep the stored values a push omits.

        The id is derivable from a public namespace and a Clerk user id, so without the check
        another account could store a row under it first and own it for good.

        A client that predates a setting sends every other one and not that one, which would
        otherwise write the default over what another device set.

        A yes to AI counts only from a client that held the stored row. A client that predates
        the question sends back the yes it once received with every other setting it changes,
        and a yes given offline can be older than a refusal on another device.
        """
        clerk_user_id = (
            await self.session.execute(select(User.clerk_user_id).where(User.id == self.user_id))
        ).scalar_one()
        if self.change.id != settings_id(clerk_user_id):
            return "id is not this account's settings id"
        pushed = self.change.data or {}
        stored = await self.session.scalar(
            select(UserSettings).where(
                UserSettings.id == self.change.id, UserSettings.user_id == self.user_id
            )
        )
        self._saw_latest_row = (
            stored is None or (self.change.base_server_seq or 0) >= stored.server_seq
        )
        if stored is None:
            return None
        kept = [column for column in ("tuner_a4_hz", *_AI_PERMISSIONS) if column not in pushed]
        if not self._saw_latest_row:
            kept += [column for column in _AI_PERMISSIONS if data[column]]
        _keep_stored(data, stored, kept)
        return None

    async def stale(self, row: UserSettings, data: dict[str, Any]) -> None:
        """Take back each permission to use AI that a push older than the stored row refuses.

        The newest row wins whole, so a later change of any other setting would otherwise undo
        a refusal made offline. A client sends a permission only when the person answered. A
        refusal older than a newer yes wins too: asking once more is better than sending what
        a person refused.
        """
        pushed = self.change.data or {}
        refused = [
            column
            for column in _AI_PERMISSIONS
            if column in pushed and not data[column] and getattr(row, column)
        ]
        if not refused:
            return
        for column in refused:
            setattr(row, column, False)
        bump_server_seq(row)
        # The result is serialized from this row, and server_seq is still a SQL expression.
        await self.session.flush()
        await self.session.refresh(row)


RULES: dict[TableName, type[RowRules]] = {
    "tunes": TuneRules,
    "recording_links": RecordingLinkRules,
    "places": PlaceRules,
    "recordings": RecordingRules,
    "recording_loops": RecordingLoopRules,
    "scans": ScanRules,
    "user_tunes": UserTuneRules,
    "user_settings": UserSettingsRules,
}
"""The tables with rules of their own. Every other table uses RowRules, which adds none."""
