"""recording source and key, and name lists for players, learned from, and composer

Revision ID: 0074
Revises: 0073
"""

from __future__ import annotations

import re
import unicodedata

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision = "0074"
down_revision = "0073"
branch_labels = None
depends_on = None

MAX_NAMES = 50
NAME_LENGTH = 200
SLIPPERY_HILL_SOURCE_NAME = "Slippery-Hill"
BATCH_SIZE = 1000

# Each list column, its table, and the text column it is split from.
NAME_LISTS = (
    ("recordings", "player_names", "players"),
    ("user_tunes", "learned_from_names", "learned_from"),
    ("tunes", "composer_names", "composer"),
)

# A frozen copy of the name split rule, so a later change to the rule never changes what
# this migration wrote.
_WHITESPACE = (
    "\t\n\u000b\u000c\r \u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008"
    "\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff"
)
_WHITESPACE_RUN = re.compile(f"[{_WHITESPACE}]+")
_NAME_BREAK = re.compile(r"[,;\r\n]")
_NAME_JOINER = re.compile(f"[{_WHITESPACE}]+(?:and|&|\\+|/)(?=[{_WHITESPACE}])", re.IGNORECASE)


def _fold(value: str) -> str:
    decomposed = unicodedata.normalize("NFD", value.strip(_WHITESPACE))
    unmarked = "".join(char for char in decomposed if unicodedata.category(char) != "Mn")
    return unmarked.lower().replace("\u03c2", "\u03c3")


def split_name_text(text: str | None) -> list[str]:
    """Return the names in old free text, at most the list cap, first spelling kept.

    Args:
        text: The stored text, or None.

    Returns:
        The names in the order written.
    """
    if not text:
        return []
    seen: set[str] = set()
    names: list[str] = []
    for part in _NAME_BREAK.split(text):
        for piece in _NAME_JOINER.split(f" {part} "):
            name = _WHITESPACE_RUN.sub(" ", piece.strip(_WHITESPACE))
            key = _fold(name)
            if key and key not in seen:
                seen.add(key)
                names.append(name)
    return names[:MAX_NAMES]


def _backfill_names(table: str, list_column: str, text_column: str) -> None:
    connection = op.get_bind()
    select = sa.text(
        f"select id, {text_column} from {table} "  # noqa: S608 -- names are constants above
        f"where {text_column} is not null and id > :after order by id limit :limit"
    )
    update = sa.text(
        f"update {table} set {list_column} = :names, "  # noqa: S608 -- names are constants above
        "server_seq = nextval('sync_seq') where id = :id"
    ).bindparams(sa.bindparam("names", type_=postgresql.ARRAY(sa.String())))
    after = "00000000-0000-0000-0000-000000000000"
    while rows := connection.execute(select, {"after": after, "limit": BATCH_SIZE}).all():
        changes = [
            {"id": row_id, "names": names}
            for row_id, text in rows
            if (names := split_name_text(text))
        ]
        if changes:
            connection.execute(update, changes)
        after = rows[-1][0]


def upgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    for table, list_column, _ in NAME_LISTS:
        op.add_column(
            table,
            sa.Column(
                list_column,
                postgresql.ARRAY(sa.String(NAME_LENGTH)),
                nullable=False,
                server_default="{}",
            ),
        )
        op.create_check_constraint(
            f"ck_{table}_{list_column}", table, f"cardinality({list_column}) <= {MAX_NAMES}"
        )
    op.add_column("recordings", sa.Column("source_name", sa.String(200), nullable=True))
    op.add_column("recordings", sa.Column("source_url", sa.String(2048), nullable=True))
    op.add_column("recordings", sa.Column("key", sa.String(10), nullable=True))

    # A fresh server_seq makes every client pull the filled row; updated_at stays, since the
    # person made no edit.
    for table, list_column, text_column in NAME_LISTS:
        _backfill_names(table, list_column, text_column)
    # A deleted import's origin_url is already the tombstone, which the scrub keeps out of
    # source_url.
    op.execute(
        sa.text(
            "update recordings set source_name = :name, source_url = origin_url, "
            "server_seq = nextval('sync_seq') "
            "where origin = 'slippery_hill' and deleted_at is null"
        ).bindparams(name=SLIPPERY_HILL_SOURCE_NAME)
    )


def downgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    for column in ("key", "source_url", "source_name"):
        op.drop_column("recordings", column)
    for table, list_column, _ in NAME_LISTS:
        op.drop_column(table, list_column)
