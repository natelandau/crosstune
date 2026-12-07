"""The inactivity warning emails: copy, counts, the last sync date, and idempotency keys."""

from __future__ import annotations

import re
import uuid
from datetime import UTC, datetime, timedelta, timezone

import pytest

from crosstune.inactivity.emails import idempotency_key, warning_email
from crosstune.inactivity.rules import Step

LAST_ACTIVE = datetime(2026, 10, 5, 9, 0, tzinfo=UTC)
ORIGIN = "https://app.crosstune.app"
BODY = (
    "Your Crosstune account has not synced since October 5, 2026. Storing recordings "
    "costs money, so when a Free account goes a year without syncing, Crosstune "
    "may delete its recordings and scans from our servers. "
    "That could include the 2 recordings and 1 scan in your account. Your tunes, lists, and "
    "settings stay. "
    "To keep everything, open Crosstune on any device and let it sync. That is "
    "all it takes. "
    f"To save a copy, export everything at {ORIGIN}/settings/import-export. "
    "In the Apple app, it is Settings > Import and Export > Export Data. "
    "Replies to this address are not read. For help, write to support@crosstune.app."
)
# Month-name, ISO, and numeric dates, so a stray date in any common form is caught.
ANY_DATE = re.compile(
    r"(?:January|February|March|April|May|June|July|August|September|October|November|December)"
    r" \d{1,2}, \d{4}"
    r"|\d{4}-\d{2}-\d{2}"
    r"|\d{1,2}/\d{1,2}/\d{2,4}"
)


def build(step: Step = Step.FIRST, recordings: int = 2, scans: int = 1, **overrides):
    kwargs = {
        "to": "a@example.com",
        "step": step,
        "last_active": LAST_ACTIVE,
        "recordings": recordings,
        "scans": scans,
        "web_origin": ORIGIN,
    }
    return warning_email(**{**kwargs, **overrides})


def _words(text: str) -> str:
    return " ".join(text.split())


@pytest.mark.parametrize(
    ("step", "subject", "lead"),
    [
        (Step.FIRST, "Your Crosstune recordings may be deleted", ""),
        (
            Step.SECOND,
            "Last reminder: your Crosstune recordings may be deleted",
            "This is the last reminder. ",
        ),
    ],
)
def test_subject_and_body(step: Step, subject: str, lead: str) -> None:
    message = build(step)
    assert message.to == "a@example.com"
    assert message.subject == subject
    assert _words(message.text) == lead + BODY


@pytest.mark.parametrize("step", [Step.FIRST, Step.SECOND])
def test_the_only_date_is_the_last_sync(step: Step) -> None:
    message = build(step)
    for rendered in (message.subject, message.text, message.html):
        assert set(ANY_DATE.findall(rendered)) <= {"October 5, 2026"}
    assert ANY_DATE.findall(message.text) == ["October 5, 2026"]


@pytest.mark.parametrize(
    ("recordings", "scans", "counts"),
    [(1, 0, "1 recording"), (2, 1, "2 recordings and 1 scan"), (0, 3, "3 scans")],
)
def test_counts(recordings: int, scans: int, counts: str) -> None:
    body = " ".join(build(recordings=recordings, scans=scans).text.split())
    assert f"That could include the {counts} in your account." in body


def test_an_account_without_files_gets_no_warning() -> None:
    with pytest.raises(ValueError, match="0 recordings and 0 scans"):
        build(recordings=0, scans=0)


def test_a_naive_date_is_rejected() -> None:
    with pytest.raises(ValueError, match="no timezone"):
        build(last_active=datetime(2026, 10, 5, 9, 0))  # noqa: DTZ001 -- naive on purpose


def test_idempotency_key_rejects_a_naive_date() -> None:
    with pytest.raises(ValueError, match="no timezone"):
        idempotency_key(uuid.uuid4(), datetime(2026, 1, 2), Step.FIRST)  # noqa: DTZ001 -- naive on purpose


@pytest.mark.parametrize("step", [Step.NONE, Step.RESET])
def test_other_steps_rejected(step: Step) -> None:
    with pytest.raises(ValueError, match="step"):
        build(step)


def test_dates_use_utc_without_padding() -> None:
    zone = timezone(timedelta(hours=-5))
    late = datetime(2026, 10, 4, 22, 0, tzinfo=zone)  # 03:00 UTC on Oct 5
    assert "since October 5, 2026." in build(last_active=late).text
    early = datetime(2026, 3, 1, tzinfo=UTC)
    assert "since March 1, 2026." in build(last_active=early).text


def test_html_has_one_link_and_escapes() -> None:
    message = build(web_origin='https://x.test/"><b>')
    assert message.html.count("<a ") == 1
    assert "<b>" not in message.html
    assert "<img" not in message.html
    plain = build().html
    assert "Settings &gt; Import and Export &gt; Export Data." in plain
    assert f'href="{ORIGIN}/settings/import-export"' in plain
    assert "has not synced since October 5, 2026." in plain
    assert "That could include the 2 recordings and 1 scan in your account." in plain


def test_an_origin_ending_in_a_slash_gives_one_export_link() -> None:
    message = build(web_origin="https://my.crosstune.app/")
    link = "https://my.crosstune.app/settings/import-export"
    assert link in message.text
    assert f'href="{link}"' in message.html


def test_idempotency_key() -> None:
    user = uuid.UUID("11111111-1111-1111-1111-111111111111")
    since = datetime(2026, 1, 2, 3, 4, 5, tzinfo=UTC)
    key = idempotency_key(user, since, Step.FIRST)
    assert key == f"inactivity/{user}/20260102T030405Z/first"
    assert key == idempotency_key(user, since, Step.FIRST)
    assert key != idempotency_key(user, since, Step.SECOND)
    assert key != idempotency_key(user, since + timedelta(seconds=1), Step.FIRST)
    zone = timezone(timedelta(hours=2))
    assert key == idempotency_key(user, since.astimezone(zone), Step.FIRST)
