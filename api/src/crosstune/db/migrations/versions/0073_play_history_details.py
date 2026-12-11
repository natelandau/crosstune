"""play history details: untimed link plays, service, skips, replays, and practice Isolate

Revision ID: 0073
Revises: 0072
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision = "0073"
down_revision = "0072"
branch_labels = None
depends_on = None

OLD_CONTEXTS = ("row", "list", "dock", "recording_screen")
NEW_CONTEXTS = (*OLD_CONTEXTS, "tune")
PROVIDERS = (
    "youtube",
    "spotify",
    "apple_music",
    "bandcamp",
    "soundcloud",
    "tidal",
    "internet_archive",
    "slippery_hill",
    "other",
)


def _in_list(column: str, values: tuple[str, ...], *, nullable: bool) -> str:
    clause = f"{column} in ({', '.join(f"'{value}'" for value in values)})"
    return f"{column} is null or {clause}" if nullable else clause


CHECKS = {
    "ck_play_events_service": _in_list("service", PROVIDERS, nullable=True),
    "ck_play_events_untimed_link": "timed or link_id is not null",
    "ck_play_events_skipped_timed": "not skipped or timed",
    "ck_play_events_link_details": "link_id is not null or (service is null and not opened_externally)",
}


def upgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    op.add_column(
        "play_events",
        sa.Column("timed", sa.Boolean, nullable=False, server_default=sa.true()),
    )
    op.add_column("play_events", sa.Column("service", sa.String(20), nullable=True))
    for column in ("opened_externally", "skipped", "repeated"):
        op.add_column(
            "play_events",
            sa.Column(column, sa.Boolean, nullable=False, server_default=sa.false()),
        )
    for name, condition in CHECKS.items():
        op.create_check_constraint(name, "play_events", condition)
    op.drop_constraint("ck_play_events_context", "play_events", type_="check")
    op.create_check_constraint(
        "ck_play_events_context", "play_events", _in_list("context", NEW_CONTEXTS, nullable=False)
    )
    op.add_column("practice_sessions", sa.Column("isolate", sa.String(4), nullable=True))
    op.create_check_constraint(
        "ck_practice_sessions_isolate",
        "practice_sessions",
        _in_list("isolate", ("solo", "mute"), nullable=True),
    )


def downgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    op.drop_constraint("ck_practice_sessions_isolate", "practice_sessions", type_="check")
    op.drop_column("practice_sessions", "isolate")
    op.drop_constraint("ck_play_events_context", "play_events", type_="check")
    op.execute("delete from play_events where context = 'tune'")
    op.create_check_constraint(
        "ck_play_events_context", "play_events", _in_list("context", OLD_CONTEXTS, nullable=False)
    )
    for name in reversed(CHECKS):
        op.drop_constraint(name, "play_events", type_="check")
    for column in ("repeated", "skipped", "opened_externally", "service", "timed"):
        op.drop_column("play_events", column)
