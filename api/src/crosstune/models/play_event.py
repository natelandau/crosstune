"""One play of a recording or link, kept as history."""

from __future__ import annotations

import uuid
from datetime import datetime

from sqlalchemy import (
    BigInteger,
    Boolean,
    CheckConstraint,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    String,
    false,
    true,
)
from sqlalchemy.dialects.postgresql import UUID
from sqlalchemy.orm import Mapped, mapped_column

from crosstune.db.base import Base, sync_seq
from crosstune.models._checks import in_list
from crosstune.vocabulary import PlayContext, Provider


class PlayEvent(Base):
    """Parents carry no foreign keys: a push checks them, and a row outlives a parent's removal."""

    __tablename__ = "play_events"
    __table_args__ = (
        CheckConstraint(
            "(recording_id is null) <> (link_id is null)", name="ck_play_events_one_source"
        ),
        CheckConstraint(
            in_list("context", tuple(PlayContext), nullable=False), name="ck_play_events_context"
        ),
        CheckConstraint("listened_ms >= 0", name="ck_play_events_listened_ms"),
        CheckConstraint(in_list("service", tuple(Provider)), name="ck_play_events_service"),
        CheckConstraint("timed or link_id is not null", name="ck_play_events_untimed_link"),
        CheckConstraint("not skipped or timed", name="ck_play_events_skipped_timed"),
        CheckConstraint(
            "link_id is not null or (service is null and not opened_externally)",
            name="ck_play_events_link_details",
        ),
        Index("ix_play_events_user_id_server_seq", "user_id", "server_seq"),
        Index("ix_play_events_user_id_started_at", "user_id", "started_at"),
    )

    id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), ForeignKey("users.id", ondelete="CASCADE"), nullable=False
    )
    tune_id: Mapped[uuid.UUID | None] = mapped_column(UUID(as_uuid=True), nullable=True)
    recording_id: Mapped[uuid.UUID | None] = mapped_column(UUID(as_uuid=True), nullable=True)
    link_id: Mapped[uuid.UUID | None] = mapped_column(UUID(as_uuid=True), nullable=True)
    context: Mapped[str] = mapped_column(String(20), nullable=False)
    list_id: Mapped[uuid.UUID | None] = mapped_column(UUID(as_uuid=True), nullable=True)
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    listened_ms: Mapped[int] = mapped_column(Integer, nullable=False)
    timed: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=true())
    service: Mapped[str | None] = mapped_column(String(20), nullable=True)
    opened_externally: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=false())
    skipped: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=false())
    repeated: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=false())
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    server_seq: Mapped[int] = mapped_column(
        BigInteger, sync_seq, server_default=sync_seq.next_value(), nullable=False
    )
