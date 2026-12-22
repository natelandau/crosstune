"""A recording the user made or uploaded, stored as an object in R2."""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import Any

from sqlalchemy import (
    BigInteger,
    Boolean,
    CheckConstraint,
    DateTime,
    Double,
    ForeignKey,
    Index,
    Integer,
    SmallInteger,
    String,
    Text,
    func,
    text,
)
from sqlalchemy.dialects.postgresql import ARRAY, JSONB, UUID
from sqlalchemy.orm import Mapped, mapped_column

from crosstune.db.base import Base, SyncColumns
from crosstune.models._checks import between, in_list
from crosstune.vocabulary import (
    ISOLATE_HZ_MAX,
    ISOLATE_HZ_MIN,
    ISOLATE_PAN_MAX,
    ISOLATE_PAN_MIN,
    LIMITS,
    MAX_NAMES,
    MAX_SPLIT_PIECES,
    MIN_SPLIT_PIECES,
    PITCH_CENTS_MAX,
    PITCH_CENTS_MIN,
    SPEED_PERCENT_MAX,
    SPEED_PERCENT_MIN,
    IsolateEffect,
    Mode,
    PlaceOrigin,
    RecordingOrigin,
    RecordingPrecision,
    RecordingSource,
    RecordingState,
)


class Recording(SyncColumns, Base):
    """One audio file. The client owns the descriptive columns; the server owns the file columns.

    A push writes only the client's columns, so state and keys survive any client upsert.
    """

    __tablename__ = "recordings"
    __table_args__ = (
        CheckConstraint(
            in_list("source", tuple(RecordingSource), nullable=False), name="ck_recordings_source"
        ),
        CheckConstraint(
            in_list("origin", tuple(RecordingOrigin), nullable=False), name="ck_recordings_origin"
        ),
        CheckConstraint("(origin = 'own') = (origin_url is null)", name="ck_recordings_origin_url"),
        CheckConstraint(
            "(source = 'import') = (origin <> 'own')", name="ck_recordings_import_origin"
        ),
        CheckConstraint(
            in_list("recorded_precision", tuple(RecordingPrecision), nullable=True),
            name="ck_recordings_recorded_precision",
        ),
        CheckConstraint(
            "(recorded_at is null) = (recorded_precision is null)",
            name="ck_recordings_recorded_date",
        ),
        CheckConstraint(
            "(place_lat is null) = (place_lon is null)", name="ck_recordings_place_coordinates"
        ),
        CheckConstraint(
            "place_name is null or place_lat is not null", name="ck_recordings_place_name"
        ),
        CheckConstraint(
            "place_accuracy_m is null or (place_lat is not null and place_accuracy_m >= 0)",
            name="ck_recordings_place_accuracy",
        ),
        CheckConstraint(
            "place_lat is null or (place_lat between -90 and 90 and place_lon between -180 and 180)",
            name="ck_recordings_place_range",
        ),
        CheckConstraint(
            in_list("place_origin", tuple(PlaceOrigin), nullable=True),
            name="ck_recordings_place_origin",
        ),
        CheckConstraint(
            "(place_origin is null) = (place_lat is null)",
            name="ck_recordings_place_origin_coordinates",
        ),
        CheckConstraint(
            in_list("state", tuple(RecordingState), nullable=False), name="ck_recordings_state"
        ),
        CheckConstraint("trim_start_ms >= 0", name="ck_recordings_trim_start_ms"),
        CheckConstraint(
            between("speed_percent", SPEED_PERCENT_MIN, SPEED_PERCENT_MAX),
            name="ck_recordings_speed_percent",
        ),
        CheckConstraint(
            between("pitch_cents", PITCH_CENTS_MIN, PITCH_CENTS_MAX),
            name="ck_recordings_pitch_cents",
        ),
        CheckConstraint(
            in_list("isolate_effect", tuple(IsolateEffect), nullable=False),
            name="ck_recordings_isolate_effect",
        ),
        CheckConstraint(
            between("isolate_pan_start", ISOLATE_PAN_MIN, ISOLATE_PAN_MAX),
            name="ck_recordings_isolate_pan_start",
        ),
        CheckConstraint(
            between("isolate_pan_end", ISOLATE_PAN_MIN, ISOLATE_PAN_MAX),
            name="ck_recordings_isolate_pan_end",
        ),
        CheckConstraint(
            "isolate_pan_start <= isolate_pan_end", name="ck_recordings_isolate_pan_order"
        ),
        CheckConstraint(
            between("isolate_low_hz", ISOLATE_HZ_MIN, ISOLATE_HZ_MAX),
            name="ck_recordings_isolate_low_hz",
        ),
        CheckConstraint(
            between("isolate_high_hz", ISOLATE_HZ_MIN, ISOLATE_HZ_MAX),
            name="ck_recordings_isolate_high_hz",
        ),
        CheckConstraint("isolate_low_hz <= isolate_high_hz", name="ck_recordings_isolate_hz_order"),
        CheckConstraint(
            between("split_size", MIN_SPLIT_PIECES, MAX_SPLIT_PIECES),
            name="ck_recordings_split_size",
        ),
        CheckConstraint(
            "(split_id is null) = (split_size is null)", name="ck_recordings_split_pair"
        ),
        CheckConstraint("source_offset_ms >= 0", name="ck_recordings_source_offset_ms"),
        CheckConstraint(
            f"cardinality(player_names) <= {MAX_NAMES}", name="ck_recordings_player_names"
        ),
        CheckConstraint(in_list("mode", tuple(Mode)), name="ck_recordings_mode"),
        CheckConstraint("jsonb_typeof(tunings) = 'object'", name="ck_recordings_tunings"),
        Index("ix_recordings_user_id_server_seq", "user_id", "server_seq"),
        # The purge sweep reads tombstones on every runner pass, across every user.
        Index("ix_recordings_tombstones", "id", postgresql_where=text("deleted_at is not null")),
        # The stranded piece sweep reads waiting pieces on every runner pass, across every user.
        Index(
            "ix_recordings_waiting_pieces",
            "received_at",
            postgresql_where=text("state = 'processing' and split_from_id is not null"),
        ),
        # A push that brings a tune back reads the recordings its delete unfiled.
        Index(
            "ix_recordings_unfiled_from_tune_id",
            "unfiled_from_tune_id",
            postgresql_where=text("unfiled_from_tune_id is not null"),
        ),
    )

    id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), ForeignKey("users.id", ondelete="CASCADE"), nullable=False
    )
    # Null while the recording is unfiled; the save sheet attaches it later, and a
    # hard delete of the tune unfiles the recording rather than destroying the audio.
    tune_id: Mapped[uuid.UUID | None] = mapped_column(
        UUID(as_uuid=True), ForeignKey("tunes.id", ondelete="SET NULL"), nullable=True, index=True
    )
    label: Mapped[str | None] = mapped_column(String(LIMITS["recordings"]["label"]), nullable=True)
    source: Mapped[str] = mapped_column(String(20), nullable=False)
    # Client-owned provenance: "own" for the user's recordings, else the import source and
    # the page it came from. Only an import has a source of "import".
    origin: Mapped[str] = mapped_column(
        String(20), nullable=False, default=RecordingOrigin.OWN.value, server_default="own"
    )
    origin_url: Mapped[str | None] = mapped_column(
        String(LIMITS["recordings"]["origin_url"]), nullable=True
    )
    added_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    # When the music was played, if known. A partial date is stored as UTC midnight at the
    # start of its year, month, or day.
    recorded_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    recorded_precision: Mapped[str | None] = mapped_column(String(10), nullable=True)
    position: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    players: Mapped[str | None] = mapped_column(
        String(LIMITS["recordings"]["players"]), nullable=True
    )
    player_names: Mapped[list[str]] = mapped_column(
        ARRAY(String(LIMITS["recordings"]["player_names"])),
        nullable=False,
        default=list,
        server_default="{}",
    )
    # Where the music came from, as the person names it, and an optional page for it. The
    # link is any text: it is never checked as a URL.
    source_name: Mapped[str | None] = mapped_column(
        String(LIMITS["recordings"]["source_name"]), nullable=True
    )
    source_url: Mapped[str | None] = mapped_column(
        String(LIMITS["recordings"]["source_url"]), nullable=True
    )
    key: Mapped[str | None] = mapped_column(String(LIMITS["recordings"]["key"]), nullable=True)
    mode: Mapped[str | None] = mapped_column(String(20), nullable=True)
    tunings: Mapped[dict[str, Any]] = mapped_column(
        JSONB, nullable=False, default=dict, server_default=text("'{}'::jsonb")
    )
    # Coordinates are both set or both null, and a name or accuracy needs them. Stored at
    # full precision; accuracy is the reported radius in whole meters, null for a picked place.
    place_lat: Mapped[float | None] = mapped_column(Double, nullable=True)
    place_lon: Mapped[float | None] = mapped_column(Double, nullable=True)
    place_name: Mapped[str | None] = mapped_column(
        String(LIMITS["recordings"]["place_name"]), nullable=True
    )
    place_accuracy_m: Mapped[int | None] = mapped_column(Integer, nullable=True)
    # The saved place this recording is filed under, if any. The recording keeps its own
    # coordinates, so a deleted place leaves it where it was. The origin is set exactly when
    # coordinates are.
    place_id: Mapped[uuid.UUID | None] = mapped_column(
        UUID(as_uuid=True), ForeignKey("places.id", ondelete="SET NULL"), nullable=True, index=True
    )
    place_origin: Mapped[str | None] = mapped_column(String(10), nullable=True)

    state: Mapped[str] = mapped_column(
        String(20), nullable=False, default=RecordingState.PENDING_UPLOAD.value
    )
    duration_ms: Mapped[int | None] = mapped_column(Integer, nullable=True)
    playback_key: Mapped[str | None] = mapped_column(Text, nullable=True)
    playback_mime: Mapped[str | None] = mapped_column(String(100), nullable=True)
    playback_bytes: Mapped[int | None] = mapped_column(BigInteger, nullable=True)
    original_key: Mapped[str | None] = mapped_column(Text, nullable=True)
    original_bytes: Mapped[int | None] = mapped_column(BigInteger, nullable=True)
    error: Mapped[str | None] = mapped_column(String(500), nullable=True)

    # Client-owned trim and playback settings. trim_end_ms of null means the source end,
    # and a trim only narrows an existing range, never widens it.
    trim_start_ms: Mapped[int] = mapped_column(
        Integer, nullable=False, default=0, server_default="0"
    )
    trim_end_ms: Mapped[int | None] = mapped_column(Integer, nullable=True)
    speed_percent: Mapped[int] = mapped_column(
        SmallInteger, nullable=False, default=100, server_default="100"
    )
    pitch_cents: Mapped[int] = mapped_column(
        SmallInteger, nullable=False, default=0, server_default="0"
    )
    isolate_effect: Mapped[str] = mapped_column(
        String(4), nullable=False, default=IsolateEffect.SOLO, server_default="solo"
    )
    isolate_pan_start: Mapped[int] = mapped_column(
        SmallInteger, nullable=False, default=ISOLATE_PAN_MIN, server_default="-100"
    )
    isolate_pan_end: Mapped[int] = mapped_column(
        SmallInteger, nullable=False, default=ISOLATE_PAN_MAX, server_default="100"
    )
    isolate_low_hz: Mapped[int] = mapped_column(
        SmallInteger, nullable=False, default=ISOLATE_HZ_MIN, server_default="40"
    )
    isolate_high_hz: Mapped[int] = mapped_column(
        SmallInteger, nullable=False, default=ISOLATE_HZ_MAX, server_default="16000"
    )
    # Null until a device measures the file; a push that leaves it null keeps the stored value.
    is_mono: Mapped[bool | None] = mapped_column(Boolean, nullable=True)

    # Set on a piece of a split: the parent recording it came from (null once that is
    # deleted) and the split that created it.
    split_from_id: Mapped[uuid.UUID | None] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("recordings.id", ondelete="SET NULL"),
        nullable=True,
        index=True,
    )
    created_by_split_id: Mapped[uuid.UUID | None] = mapped_column(UUID(as_uuid=True), nullable=True)
    # Server-owned and never synced: when the server first stored the row. created_at is the
    # client's clock, so no server deadline is measured from it.
    received_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now()
    )
    # Server-only: the row's updated_at from before the first re-send that wrote it, raised
    # by a stale edit, and null after an applied edit, a direct delete, or
    # a stamp move by a change that is not a re-send. A delete of the recording by its own
    # id is judged against it, so a re-send for a tune's revival never outlasts that delete.
    resent_over_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    # Server-only: true while the row is deleted by its tune's delete. A direct delete can
    # share the tune delete's stamp, so only this tells a recording the tune's delete removed
    # from one deleted on its own.
    deleted_with_tune: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=text("false")
    )
    # Server-only: the tune whose delete unfiled the recording, or a tune the server did not
    # hold when the recording was pushed. Set until any other write or a delete, so the tune's
    # revival or arrival files the recording under it in every push order.
    unfiled_from_tune_id: Mapped[uuid.UUID | None] = mapped_column(
        UUID(as_uuid=True), nullable=True
    )
    # Set on a parent recording only: the latest split it is the parent of, how many
    # recordings that split made, itself included, and, server-owned, the split whose
    # pieces have all been cut.
    split_id: Mapped[uuid.UUID | None] = mapped_column(UUID(as_uuid=True), nullable=True)
    split_size: Mapped[int | None] = mapped_column(SmallInteger, nullable=True)
    split_completed_id: Mapped[uuid.UUID | None] = mapped_column(UUID(as_uuid=True), nullable=True)
    # Where the row's original starts on its source timeline.
    source_offset_ms: Mapped[int] = mapped_column(
        Integer, nullable=False, default=0, server_default="0"
    )

    # Server-owned playback file bookkeeping, rebuilt whenever a trim changes.
    source_duration_ms: Mapped[int | None] = mapped_column(Integer, nullable=True)
    playback_start_ms: Mapped[int | None] = mapped_column(Integer, nullable=True)
    playback_end_ms: Mapped[int | None] = mapped_column(Integer, nullable=True)
    playback_rev: Mapped[str | None] = mapped_column(String(8), nullable=True)
    peaks_key: Mapped[str | None] = mapped_column(Text, nullable=True)
    peaks_rev: Mapped[str | None] = mapped_column(String(8), nullable=True)
    peaks_bytes: Mapped[int | None] = mapped_column(BigInteger, nullable=True)
