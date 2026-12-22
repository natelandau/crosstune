"""A pointer to a recording hosted elsewhere."""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import Any

from sqlalchemy import (
    CheckConstraint,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB, UUID
from sqlalchemy.orm import Mapped, mapped_column

from crosstune.db.base import Base, SyncColumns
from crosstune.models._checks import in_list
from crosstune.vocabulary import LIMITS, Mode, Provider

LINK = LIMITS["recording_links"]


class RecordingLink(SyncColumns, Base):
    """Attached to the tune, with the user who added it, so links become shared value later."""

    __tablename__ = "recording_links"
    __table_args__ = (
        CheckConstraint(
            in_list("provider", tuple(Provider), nullable=False), name="ck_recording_links_provider"
        ),
        CheckConstraint(in_list("mode", tuple(Mode)), name="ck_recording_links_mode"),
        CheckConstraint("jsonb_typeof(tunings) = 'object'", name="ck_recording_links_tunings"),
        Index("ix_recording_links_added_by_user_id_server_seq", "added_by_user_id", "server_seq"),
        # The link page fill reads the unread links across every user. The key is the id, since
        # a stored url can be longer than an index row may be.
        Index(
            "ix_recording_links_unread_pages",
            "id",
            postgresql_where=text(
                "provider = 'slippery_hill' and page_read_at is null and deleted_at is null"
            ),
        ),
    )

    id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), primary_key=True)
    tune_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), ForeignKey("tunes.id", ondelete="CASCADE"), nullable=False, index=True
    )
    added_by_user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), ForeignKey("users.id", ondelete="CASCADE"), nullable=False
    )
    url: Mapped[str] = mapped_column(Text, nullable=False)
    provider: Mapped[str] = mapped_column(String(20), nullable=False)
    provider_ref: Mapped[str | None] = mapped_column(String(LINK["provider_ref"]), nullable=True)
    title: Mapped[str | None] = mapped_column(String(LINK["title"]), nullable=True)
    artwork_url: Mapped[str | None] = mapped_column(Text, nullable=True)
    position: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    key: Mapped[str | None] = mapped_column(String(LINK["key"]), nullable=True)
    mode: Mapped[str | None] = mapped_column(String(20), nullable=True)
    tunings: Mapped[dict[str, Any]] = mapped_column(
        JSONB, nullable=False, default=dict, server_default=text("'{}'::jsonb")
    )
    # Server-only: when the server last read the link's page for its key and tunings.
    page_read_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
