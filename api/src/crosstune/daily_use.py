"""What every daily limit on a paid service shares: when the day resets, and high-use reports."""

from __future__ import annotations

from datetime import UTC, datetime, time, timedelta
from typing import TYPE_CHECKING

from crosstune.error_reports import separate_issue

if TYPE_CHECKING:
    import logging
    from collections.abc import Mapping
    from datetime import date

# The shares of a daily limit that are reported when the count reaches them. Highest first, so
# a count that two shares of a small limit round up to is reported as the higher.
_REPORTED_PERCENTS = (80, 50)


def next_day_start(now: datetime) -> datetime:
    """The UTC midnight after `now`, when every daily limit opens again."""
    today = now.astimezone(UTC).date()
    return datetime.combine(today + timedelta(days=1), time.min, tzinfo=UTC)


def report_high_use(
    log: logging.Logger,
    message: str,
    *,
    issue: tuple[str, ...],
    day: date,
    count: int,
    limit: int,
    extra: Mapping[str, str],
) -> None:
    """Log an error, which Sentry reports, when `count` is the one that reaches a reported share.

    Call it with every count of the day. The count rises by one per use in every process, so
    exactly one use a day reaches each share.

    Args:
        log: The caller's logger.
        message: What to log, with one `%d` for the percent reached.
        issue: What names the limit, so each limit's reports are issues of their own.
        day: The UTC day the count is for.
        count: The day's count, this use included.
        limit: The daily limit that the count is measured against.
        extra: More fields for the log line.
    """
    for percent in _REPORTED_PERCENTS:
        # Rounded up in whole numbers, since a float product can land just above the count.
        if count == -(-limit * percent // 100):
            # An issue for each, so an alert on new issues fires for every level of every day.
            with separate_issue(*issue, str(percent), day.isoformat()):
                log.error(message, percent, extra={**extra, "count": count, "limit": limit})
            return
