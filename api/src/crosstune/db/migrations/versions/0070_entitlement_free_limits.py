"""the free plan's recording limit and quota on the synced entitlements row

Revision ID: 0070
Revises: 0069
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "0070"
down_revision = "0069"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    op.add_column(
        "entitlements",
        sa.Column("free_recording_limit", sa.Integer(), nullable=False, server_default=sa.text("5")),
    )
    op.add_column(
        "entitlements",
        sa.Column(
            "free_quota_bytes", sa.BigInteger(), nullable=False, server_default=sa.text("100000000")
        ),
    )
    op.execute("update entitlements set server_seq = nextval('sync_seq')")


def downgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    op.drop_column("entitlements", "free_quota_bytes")
    op.drop_column("entitlements", "free_recording_limit")
