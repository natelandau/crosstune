"""resent over at on recordings and user tunes, and unfiled from tune id on recordings

resent_over_at lets a row's own delete outlast a re-send for a tune's revival.
unfiled_from_tune_id names the tune whose delete unfiled a recording, so the tune's revival
files it back.

Revision ID: 0069
Revises: 0068
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import UUID

revision = "0069"
down_revision = "0068"
branch_labels = None
depends_on = None

RESENT_OVER_TABLES = ("recordings", "user_tunes")


def upgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    for table in RESENT_OVER_TABLES:
        op.add_column(
            table,
            sa.Column("resent_over_at", sa.DateTime(timezone=True), nullable=True),
        )
    op.add_column(
        "recordings", sa.Column("unfiled_from_tune_id", UUID(as_uuid=True), nullable=True)
    )
    op.create_index(
        "ix_recordings_unfiled_from_tune_id",
        "recordings",
        ["unfiled_from_tune_id"],
        postgresql_where=sa.text("unfiled_from_tune_id is not null"),
    )


def downgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    op.drop_index("ix_recordings_unfiled_from_tune_id", table_name="recordings")
    op.drop_column("recordings", "unfiled_from_tune_id")
    for table in RESENT_OVER_TABLES:
        op.drop_column(table, "resent_over_at")
