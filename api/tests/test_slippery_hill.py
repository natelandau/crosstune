"""The Slippery-Hill tune page parser reads the title and audio file from a Drupal node."""

from __future__ import annotations

from datetime import UTC, datetime

import pytest

from crosstune.links.slippery_hill import PageKey, parse_key, parse_tune_page
from crosstune.vocabulary import Mode
from tests.helpers import slippery_hill_field as field
from tests.shared_cases import FIXTURES_ROOT

# Title and file are checked against fixtures/link-metadata; these tests cover the details
# that only the import job reads.
PAGES = FIXTURES_ROOT / "link-metadata" / "pages"


def fixture(name: str) -> str:
    return (PAGES / name).read_text(encoding="utf-8")


def test_reads_the_year_and_artist_of_a_real_page() -> None:
    page = parse_tune_page(fixture("bear-creek-sally-goodin.html"))
    assert (page.year, page.artist) == (1997, "Bob Holt")
    glad = parse_tune_page(fixture("what-a-glad-day.html"))
    assert (glad.year, glad.artist) == (None, "Wright Brothers Quartet")


@pytest.mark.parametrize(
    ("html", "expected"),
    [
        (fixture("bear-creek-sally-goodin.html"), True),
        (fixture("what-a-glad-day.html"), True),
        (field("field-r-tune-title", "Tune"), True),
        ("<title>Sally Ann | Slippery-Hill</title>", True),
        ("<title>Just a moment...</title>", False),
    ],
    ids=["saved-page", "second-saved-page", "tune-field", "site-title", "challenge"],
)
def test_only_a_page_of_the_site_counts_as_one(
    html: str,
    expected: bool,  # noqa: FBT001 -- parametrized value
) -> None:
    assert parse_tune_page(html).is_site_page is expected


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


def test_reads_the_key_players_and_provenance() -> None:
    html = (
        field("field-r-key", "G")
        + field("field-r-tuning", "GDAD")
        + field("field-r-media-source", "Brunswick 556 78 rpm")
        + field("field-r-played-by", "Lowe Stokes with the Swamp Rooters")
        + field("field-r-collections-reference", "<a>Milliner-Koken Collection</a>")
    )
    page = parse_tune_page(html)
    assert page.key == PageKey("G", None)
    assert page.tuning == "GDAD"
    assert page.release == "Brunswick 556 78 rpm"
    assert page.played_by == "Lowe Stokes with the Swamp Rooters"
    assert page.collection == "Milliner-Koken Collection"


@pytest.mark.parametrize(
    ("text", "expected"),
    [
        ("G", PageKey("G", None)),
        ("bb", PageKey("Bb", None)),
        ("F\u266f", PageKey("F#", None)),
        ("Am", PageKey("A", Mode.MINOR)),
        ("bm", PageKey("B", Mode.MINOR)),
        ("A modal", PageKey("A", Mode.MODAL)),
        ("D MIXOLYDIAN", PageKey("D", Mode.MIXOLYDIAN)),
        (None, None),
        ("", None),
        ("H", None),
        ("D/A", None),
        ("G (capo 2)", None),
    ],
)
def test_only_one_clear_key_is_read(text: str | None, expected: PageKey | None) -> None:
    assert parse_key(text) == expected
