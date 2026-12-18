"""recording mode, read with the recording's key

Revision ID: 0075
Revises: 0074
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "0075"
down_revision = "0074"
branch_labels = None
depends_on = None

# A frozen copy of the tune modes, so a later vocabulary change never changes this migration.
MODES = ("major", "minor", "mixolydian", "dorian", "modal", "other")


def upgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    op.add_column("recordings", sa.Column("mode", sa.String(20), nullable=True))
    allowed = ", ".join(f"'{mode}'" for mode in MODES)
    op.create_check_constraint(
        "ck_recordings_mode", "recordings", f"mode is null or mode in ({allowed})"
    )


def downgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    op.drop_column("recordings", "mode")
