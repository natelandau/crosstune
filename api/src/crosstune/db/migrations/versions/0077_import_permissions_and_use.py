"""AI reading permissions on user settings, and the counts of AI reads

Revision ID: 0077
Revises: 0076
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision = "0077"
down_revision = "0076"
branch_labels = None
depends_on = None

PERMISSIONS = ("ai_photos_allowed", "ai_text_allowed")


def _user_column(*, primary_key: bool = False) -> sa.Column:
    return sa.Column(
        "user_id",
        postgresql.UUID(as_uuid=True),
        sa.ForeignKey("users.id", ondelete="CASCADE"),
        primary_key=primary_key,
        nullable=not primary_key,
    )


def upgrade() -> None:
    """Add the permissions, off for every stored row, and the two count tables."""
    op.execute("set local lock_timeout = '10s'")
    for column in PERMISSIONS:
        op.add_column(
            table_name="user_settings",
            column=sa.Column(column, sa.Boolean(), nullable=False, server_default=sa.false()),
        )
    op.create_table(
        "import_totals",
        _user_column(primary_key=True),
        sa.Column("count", sa.Integer(), nullable=False),
    )
    op.create_table(
        "import_use",
        sa.Column("id", sa.BigInteger(), primary_key=True, autoincrement=True),
        sa.Column("scope", sa.String(20), nullable=False),
        _user_column(),
        sa.Column("kind", sa.String(10), nullable=False),
        sa.Column("day", sa.Date(), nullable=False),
        sa.Column("count", sa.Integer(), nullable=False),
        sa.CheckConstraint(
            "scope in ('account', 'without_account', 'everyone')", name="ck_import_use_scope"
        ),
        sa.CheckConstraint("kind in ('photo', 'text')", name="ck_import_use_kind"),
        sa.CheckConstraint(
            "(scope = 'account') = (user_id is not null)", name="ck_import_use_account"
        ),
    )
    op.create_index(
        "ux_import_use_user_kind_day",
        "import_use",
        ["user_id", "kind", "day"],
        unique=True,
        postgresql_where=sa.text("user_id is not null"),
    )
    op.create_index(
        "ux_import_use_scope_kind_day",
        "import_use",
        ["scope", "kind", "day"],
        unique=True,
        postgresql_where=sa.text("user_id is null"),
    )
    op.create_index("ix_import_use_day", "import_use", ["day"])


def downgrade() -> None:
    """Drop the count tables and the permissions."""
    op.execute("set local lock_timeout = '10s'")
    op.drop_table("import_use")
    op.drop_table("import_totals")
    for column in PERMISSIONS:
        op.drop_column(table_name="user_settings", column_name=column)
