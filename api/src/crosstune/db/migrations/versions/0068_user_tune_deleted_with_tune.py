"""user tune deleted with tune, so a tune edit brings back only a user tune its tune's delete removed

Revision ID: 0068
Revises: 0067
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "0068"
down_revision = "0067"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "user_tunes",
        sa.Column(
            "deleted_with_tune", sa.Boolean(), nullable=False, server_default=sa.text("false")
        ),
    )
    # A tune delete stamps each user tune it removes with the tune's own deleted_at, and no
    # client before this one deleted a user tune on its own, so a matching stamp marks a cascade.
    op.execute(
        """
        update user_tunes set deleted_with_tune = true
        from tunes
        where tunes.id = user_tunes.tune_id
          and user_tunes.deleted_at is not null
          and user_tunes.deleted_at = tunes.deleted_at
        """
    )


def downgrade() -> None:
    op.drop_column("user_tunes", "deleted_with_tune")
