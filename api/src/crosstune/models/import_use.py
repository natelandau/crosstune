"""How many AI reads of tune lists have been made. Server-owned and never synced."""

from __future__ import annotations

import uuid
from datetime import date

from sqlalchemy import BigInteger, CheckConstraint, Date, ForeignKey, Index, Integer, String, text
from sqlalchemy.dialects.postgresql import UUID
from sqlalchemy.orm import Mapped, mapped_column

from crosstune.db.base import Base
from crosstune.models._checks import in_list
from crosstune.vocabulary import ImportReadKind, ImportUseScope


class ImportTotal(Base):
    """The reads an account has made in total, which the free plan is limited by."""

    __tablename__ = "import_totals"

    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    count: Mapped[int] = mapped_column(Integer, nullable=False)


class ImportUse(Base):
    """One day's count of one kind of read, for an account or for a group of callers.

    `given_back` is how many of an account's photos in `count` got no answer. They use a place in
    the day but not in the month.
    """

    __tablename__ = "import_use"
    __table_args__ = (
        CheckConstraint(
            in_list("scope", tuple(ImportUseScope), nullable=False), name="ck_import_use_scope"
        ),
        CheckConstraint(
            in_list("kind", tuple(ImportReadKind), nullable=False), name="ck_import_use_kind"
        ),
        CheckConstraint(
            "(scope = 'account') = (user_id is not null)", name="ck_import_use_account"
        ),
        Index(
            "ux_import_use_user_kind_day",
            "user_id",
            "kind",
            "day",
            unique=True,
            postgresql_where=text("user_id is not null"),
        ),
        Index(
            "ux_import_use_scope_kind_day",
            "scope",
            "kind",
            "day",
            unique=True,
            postgresql_where=text("user_id is null"),
        ),
        Index("ix_import_use_day", "day"),
    )

    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    scope: Mapped[str] = mapped_column(String(20), nullable=False)
    user_id: Mapped[uuid.UUID | None] = mapped_column(
        UUID(as_uuid=True), ForeignKey("users.id", ondelete="CASCADE"), nullable=True
    )
    kind: Mapped[str] = mapped_column(String(10), nullable=False)
    day: Mapped[date] = mapped_column(Date, nullable=False)
    count: Mapped[int] = mapped_column(Integer, nullable=False)
    given_back: Mapped[int] = mapped_column(Integer, nullable=False, default=0, server_default="0")
