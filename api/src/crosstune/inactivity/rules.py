"""The inactive-account rule, as pure functions of fixed instants.

The pass warns an inactive Free account twice and never deletes its recordings or
scans. After the second warning it does nothing more until the account syncs, turns
Premium, or holds no files, which resets the warnings. `deletion_due_at` only times
the second warning, which falls due `SECOND_NOTICE` before it.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta
from enum import StrEnum

INACTIVE_AFTER = timedelta(days=365)
FIRST_NOTICE = timedelta(days=30)
SECOND_NOTICE = timedelta(days=7)


class Step(StrEnum):
    """What the daily pass does next for one account."""

    NONE = "none"
    FIRST = "first"
    SECOND = "second"
    RESET = "reset"


@dataclass(frozen=True)
class NoticeState:
    """The stored warnings for an account, matching `InactivityNotice`."""

    active_since: datetime
    first_sent_at: datetime | None
    second_sent_at: datetime | None
    deletion_due_at: datetime | None


def next_step(
    *,
    now: datetime,
    active_since: datetime,
    premium: bool,
    holds_files: bool,
    notice: NoticeState | None,
) -> Step:
    """Return the step due for an account at `now`, which is `NONE` once both warnings are sent."""
    if notice is not None and (notice.active_since != active_since or premium or not holds_files):
        return Step.RESET
    if premium or not holds_files:
        return Step.NONE

    if notice is None or notice.first_sent_at is None:
        due_for_first = now >= active_since + INACTIVE_AFTER - FIRST_NOTICE
        return Step.FIRST if due_for_first else Step.NONE

    due = notice.deletion_due_at
    if due is None or notice.second_sent_at is not None:
        return Step.NONE
    return Step.SECOND if now >= due - SECOND_NOTICE else Step.NONE


def deletion_due(*, now: datetime, active_since: datetime, notice: NoticeState | None) -> datetime:
    """Return the due date to record with the warning sent at `now`, so the second warning has a time.

    The first warning sets it at least `FIRST_NOTICE` ahead, and the second moves it to
    at least `SECOND_NOTICE` after itself.

    Raises:
        ValueError: The first warning is recorded but the notice has no deletion date.
    """
    if notice is None or notice.first_sent_at is None:
        return max(active_since + INACTIVE_AFTER, now + FIRST_NOTICE)
    if notice.deletion_due_at is None:
        msg = "notice has a first warning but no deletion date"
        raise ValueError(msg)
    return max(notice.deletion_due_at, now + SECOND_NOTICE)
