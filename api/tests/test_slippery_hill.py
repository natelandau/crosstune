"""The Slippery-Hill tune page parser reads the title and audio file from a Drupal node."""

from __future__ import annotations

from datetime import UTC, datetime

import pytest

from crosstune.links.slippery_hill import parse_tune_page
from tests.shared_cases import FIXTURES_ROOT

# Title and file are checked against fixtures/link-metadata; these tests cover the year and
# the artist, which only the import job reads.
PAGES = FIXTURES_ROOT / "link-metadata" / "pages"


def fixture(name: str) -> str:
    return (PAGES / name).read_text(encoding="utf-8")


def field(name: str, item: str | None) -> str:
    body = f'<div class="field__item">{item}</div>' if item is not None else ""
    return (
        f'<div class="field field--name-{name} field--label-inline">'
        f'<div class="field__label">Label</div>{body}</div>'
    )


def test_reads_the_year_and_artist_of_a_real_page() -> None:
    page = parse_tune_page(fixture("bear-creek-sally-goodin.html"))
    assert (page.year, page.artist) == (1997, "Bob Holt")
    glad = parse_tune_page(fixture("what-a-glad-day.html"))
    assert (glad.year, glad.artist) == (None, "Wright Brothers Quartet")


def test_page_exposes_its_artist() -> None:
    html = (
        field("field-r-tune-title", "Tune")
        + field("field-r-source-term", "<a>Term Artist</a>")
        + field("field-r-source", "Source Artist")
    )
    assert parse_tune_page(html).artist == "Source Artist"
    assert parse_tune_page(field("field-r-tune-title", "Tune")).artist is None


def test_reads_the_year() -> None:
    html = field("field-r-tune-title", "Tune") + field("field-r-year", " 1937 ")
    assert parse_tune_page(html).year == 1937


@pytest.mark.parametrize(
    "item",
    [
        None,
        "",
        "1799",
        str(datetime.now(UTC).year + 1),
        "1930s",
        "c. 1937",
        "\u0661\u0669\u0663\u0667",
    ],
)
def test_a_missing_or_unlikely_year_is_unknown(item: str | None) -> None:
    assert parse_tune_page(field("field-r-year", item)).year is None


def test_the_oldest_and_newest_years_are_kept() -> None:
    this_year = datetime.now(UTC).year
    assert parse_tune_page(field("field-r-year", "1800")).year == 1800
    assert parse_tune_page(field("field-r-year", str(this_year))).year == this_year
