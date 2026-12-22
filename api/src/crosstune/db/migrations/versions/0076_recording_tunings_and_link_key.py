"""tunings on recordings, and key, mode, and tunings on recording links

Revision ID: 0076
Revises: 0075
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB

revision = "0076"
down_revision = "0075"
branch_labels = None
depends_on = None

# A frozen copy of the tune modes, so a later vocabulary change never changes this migration.
MODES = ("major", "minor", "mixolydian", "dorian", "modal", "other")
TABLES = ("recordings", "recording_links")


def upgrade() -> None:
    """Add the columns, their checks, and an index of unread links. Server defaults fill the rows already stored."""
    op.execute("set local lock_timeout = '10s'")
    for table in TABLES:
        op.add_column(
            table_name=table,
            column=sa.Column(
                "tunings", JSONB, nullable=False, server_default=sa.text("'{}'::jsonb")
            ),
        )
        op.create_check_constraint(
            constraint_name=f"ck_{table}_tunings",
            table_name=table,
            condition="jsonb_typeof(tunings) = 'object'",
        )
    for column in (
        sa.Column("key", sa.String(10), nullable=True),
        sa.Column("mode", sa.String(20), nullable=True),
        sa.Column("page_read_at", sa.DateTime(timezone=True), nullable=True),
    ):
        op.add_column(table_name="recording_links", column=column)
    allowed = ", ".join(f"'{mode}'" for mode in MODES)
    op.create_check_constraint(
        constraint_name="ck_recording_links_mode",
        table_name="recording_links",
        condition=f"mode is null or mode in ({allowed})",
    )
    op.create_index(
        index_name="ix_recording_links_unread_pages",
        table_name="recording_links",
        columns=["id"],
        postgresql_where=sa.text(
            "provider = 'slippery_hill' and page_read_at is null and deleted_at is null"
        ),
    )


def downgrade() -> None:
    """Drop the index and the added columns, and their checks with them."""
    op.execute("set local lock_timeout = '10s'")
    op.drop_index(index_name="ix_recording_links_unread_pages", table_name="recording_links")
    for column in ("page_read_at", "mode", "key"):
        op.drop_column(table_name="recording_links", column_name=column)
    for table in TABLES:
        op.drop_column(table_name=table, column_name="tunings")
