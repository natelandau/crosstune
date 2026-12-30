"""Count of the AI reads of a day that were given back

Revision ID: 0078
Revises: 0077
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "0078"
down_revision = "0077"
branch_labels = None
depends_on = None


def upgrade() -> None:
    """Add the count, 0 for every stored row and for a row that names no value."""
    op.execute("set local lock_timeout = '10s'")
    op.add_column(
        table_name="import_use",
        column=sa.Column("given_back", sa.Integer(), nullable=False, server_default="0"),
    )


def downgrade() -> None:
    """Drop the count."""
    op.execute("set local lock_timeout = '10s'")
    op.drop_column(table_name="import_use", column_name="given_back")
