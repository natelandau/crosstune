"""One player's relationship to one tune."""

from __future__ import annotations

import uuid
from datetime import (
    date,
    datetime,
)

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    Date,
    DateTime,
    ForeignKey,
    Index,
    String,
    Text,
    UniqueConstraint,
    text,
)
from sqlalchemy.dialects.postgresql import ARRAY, UUID
from sqlalchemy.orm import Mapped, mapped_column

from crosstune.db.base import Base, SyncColumns
from crosstune.models._checks import in_list
from crosstune.vocabulary import LIMITS, MAX_NAMES, TuneStatus


class UserTune(SyncColumns, Base):
    """Status, provenance, and notes. Musical facets live on Tune."""

    __tablename__ = "user_tunes"
    __table_args__ = (
        UniqueConstraint("user_id", "tune_id", name="uq_user_tunes_user_tune"),
        CheckConstraint(
            in_list("status", tuple(TuneStatus), nullable=False), name="ck_user_tunes_status"
        ),
        CheckConstraint(
            "num_nonnulls(play_recording_id, play_link_id) <= 1",
            name="ck_user_tunes_one_play_source",
        ),
        CheckConstraint(
            f"cardinality(learned_from_names) <= {MAX_NAMES}",
            name="ck_user_tunes_learned_from_names",
        ),
        Index("ix_user_tunes_user_id_server_seq", "user_id", "server_seq"),
    )

    id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), ForeignKey("users.id", ondelete="CASCADE"), nullable=False
    )
    tune_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), ForeignKey("tunes.id", ondelete="CASCADE"), nullable=False, index=True
    )
    status: Mapped[str] = mapped_column(String(20), nullable=False)
    learned_from: Mapped[str | None] = mapped_column(
        String(LIMITS["user_tunes"]["learned_from"]), nullable=True
    )
    learned_from_names: Mapped[list[str]] = mapped_column(
        ARRAY(String(LIMITS["user_tunes"]["learned_from_names"])),
        nullable=False,
        default=list,
        server_default="{}",
    )
    learned_on: Mapped[date | None] = mapped_column(Date, nullable=True)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    archived_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    # No foreign keys: clients ignore a pin whose row is missing, deleted, or under another tune.
    play_recording_id: Mapped[uuid.UUID | None] = mapped_column(UUID(as_uuid=True), nullable=True)
    play_link_id: Mapped[uuid.UUID | None] = mapped_column(UUID(as_uuid=True), nullable=True)
    # Server-only: true while the row is deleted by its tune's delete, so a later tune edit
    # brings back only a user tune the tune's delete removed, never one removed on its own.
    deleted_with_tune: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=text("false")
    )
    # Server-only: the row's updated_at from before the first re-send that wrote it, raised
    # by a stale edit, and null after an applied edit, a direct delete, or
    # a stamp move by a change that is not a re-send. A delete of the user tune by its own
    # id is judged against it, so a re-send for a tune's revival never outlasts that delete.
    resent_over_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
