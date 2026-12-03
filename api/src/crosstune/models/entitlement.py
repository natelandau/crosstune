"""What a user's plan allows right now, resolved from their grants and synced to clients."""

from __future__ import annotations

import uuid
from datetime import datetime

from sqlalchemy import (
    BigInteger,
    Boolean,
    CheckConstraint,
    DateTime,
    ForeignKey,
    Integer,
    String,
    UniqueConstraint,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB, UUID
from sqlalchemy.orm import Mapped, mapped_column

from crosstune.db.base import Base, SyncColumns, new_uuid7
from crosstune.models._checks import in_list
from crosstune.vocabulary import GrantSource


class Entitlement(SyncColumns, Base):
    """One row per user. The server writes it; the notice timestamps record what a user saw."""

    __tablename__ = "entitlements"
    # One row per user, so the unique index alone serves pulls scoped by user and server_seq.
    __table_args__ = (
        UniqueConstraint("user_id", name="uq_entitlements_user_id"),
        CheckConstraint(
            in_list("premium_source", tuple(GrantSource)), name="ck_entitlements_premium_source"
        ),
    )

    id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), primary_key=True, default=new_uuid7)
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), ForeignKey("users.id", ondelete="CASCADE"), nullable=False
    )
    # The active premium grant's source, or the one lost last once none is active. Null only for
    # an account that never held premium. `premium_expires_at` says which.
    premium_source: Mapped[str | None] = mapped_column(String(20), nullable=True)
    premium_expires_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    auto_renews: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    trial_starts_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    trial_ends_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    premium_quota_bytes: Mapped[int] = mapped_column(BigInteger, nullable=False)
    # Each store's longest active paid grant, as PaidGrant.as_row writes it.
    paid_grants: Mapped[list[dict[str, object]]] = mapped_column(
        JSONB, nullable=False, server_default=text("'[]'"), default=list
    )
    # Until when the live web subscription may still be withdrawn; null when it may not.
    withdraw_until: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    # True once the account has withdrawn, which it may do once, so no surface offers it again.
    withdrawal_used: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=text("false")
    )
    # The free plan's limits, on every row so a client reads them whatever the plan.
    free_recording_limit: Mapped[int] = mapped_column(
        Integer, nullable=False, default=5, server_default=text("5")
    )
    free_quota_bytes: Mapped[int] = mapped_column(
        BigInteger, nullable=False, default=100_000_000, server_default=text("100000000")
    )
    recording_notice_seen_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    trial_reminder_seen_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    trial_end_seen_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
