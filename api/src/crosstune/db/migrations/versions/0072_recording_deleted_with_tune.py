"""recording deleted with tune, so only a tune's delete, never a direct one, holds a recording deleted

Revision ID: 0072
Revises: 0071
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "0072"
down_revision = "0071"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    op.add_column(
        "recordings",
        sa.Column(
            "deleted_with_tune", sa.Boolean(), nullable=False, server_default=sa.text("false")
        ),
    )
    # A tune delete stamps each recording it removes with the tune's own deleted_at, which is
    # how the server told them apart before this column, so a matching stamp marks a cascade.
    op.execute(
        """
        update recordings set deleted_with_tune = true
        from tunes
        where tunes.id = recordings.tune_id
          and recordings.deleted_at is not null
          and recordings.deleted_at = tunes.deleted_at
        """
    )


def downgrade() -> None:
    op.drop_column("recordings", "deleted_with_tune")
