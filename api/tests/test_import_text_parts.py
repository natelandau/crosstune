"""Splitting a long pasted text into parts, each with the headings that apply where it starts."""

from __future__ import annotations

import pytest

from crosstune.imports.text_parts import (
    LONG_TEXT_LENGTH,
    PART_LENGTH,
    split_text,
)

_LEARNING = "- **Tunes I\u2019m learning**"
# Lines that are surely titles, so only what a case adds can be a heading.
_TITLES = [f"Angeline {number:03}" for number in range(700)]


def _lines(count: int, end: str = "\n") -> str:
    return "".join(f"{title}{end}" for title in _TITLES[:count])


@pytest.mark.parametrize(
    ("text", "before_cut"),
    [
        pytest.param((_lines(20) + "\n") * 30, "\n\n", id="blank-line"),
        pytest.param((_lines(20, "\r\n") + "\r\n") * 30, "\r\n\r\n", id="blank-line-crlf"),
        pytest.param(_lines(600), "\n", id="line-end"),
        pytest.param(_lines(600, "\r\n"), "\r\n", id="line-end-crlf"),
        pytest.param(", ".join(_TITLES[:600]), ",", id="comma"),
        pytest.param(" ".join(_TITLES[:600]), " ", id="space"),
        pytest.param("🎻" * 9000, "🎻", id="no-separator"),
        pytest.param("x" * PART_LENGTH * 3 + "\r\n", "x", id="no-cut-inside-a-line-end"),
        pytest.param(_lines(1) + "Key of D\n" * 900, "\n", id="only-headings"),
    ],
)
def test_parts_end_at_the_best_place_and_lose_nothing(text: str, before_cut: str) -> None:
    parts = [part.text for part in split_text(text)]

    assert "".join(parts) == text
    assert len(parts) > 1
    assert all(part.endswith(before_cut) for part in parts[:-1])
    assert not any(part.startswith("\n") for part in parts)
    # None is far from the size that was measured, a small last part included.
    assert all(PART_LENGTH / 5 <= len(part) <= PART_LENGTH * 1.6 for part in parts)


def test_a_text_that_is_not_long_stays_whole() -> None:
    text = _lines(600)[:LONG_TEXT_LENGTH]

    assert [part.text for part in split_text(text)] == [text]


def test_a_heading_goes_with_the_lines_below_it() -> None:
    # Each blank line where a part could end has two headings above it.
    text = (_lines(25) + "# Festival\n\nKey of D\n\n") * 25

    parts = split_text(text)

    assert "".join(part.text for part in parts) == text
    assert len(parts) > 2
    assert all(part.text.startswith("# Festival\n") for part in parts[1:])


@pytest.mark.parametrize(
    ("above", "expected"),
    [
        pytest.param("Want to learn\n\nKey of D\n", ("Want to learn", "Key of D"), id="blank-line"),
        pytest.param("Key of D\nG tunes\n", ("G tunes",), id="same-kind"),
        pytest.param("Learning\nD tunes\nKnown\n", ("Known",), id="outer-ends-inner"),
        pytest.param("Learning\nD tunes\nKey: Em\n", ("Learning", "Key: Em"), id="inner-only"),
        pytest.param("Known\nFestival 2019:\n", ("Festival 2019:",), id="another-heading"),
        pytest.param("# Known\n## D\n## Em\n", ("# Known", "## Em"), id="levels"),
        pytest.param(f"{_LEARNING}\nKnown\n", ("Known",), id="marks"),
        pytest.param("D:\nBb:\n", ("Bb:",), id="key-alone-before-a-colon"),
        pytest.param(
            "Known\nHoping to learn these\n", ("Known", "Hoping to learn these"), id="own-words"
        ),
        pytest.param(
            "Key of D\nThe Unknown Waltz\n", ("Key of D", "The Unknown Waltz"), id="title"
        ),
        pytest.param("Known\n" + "x" * 200 + ":\n", (), id="too-long"),
        pytest.param(
            "Known\n" + "".join(f"Songs {number}\n" for number in range(50)),
            ("Known", *(f"Songs {number}" for number in range(44, 50))),
            id="too-many",
        ),
    ],
)
def test_a_part_knows_the_headings_that_still_apply(above: str, expected: tuple[str, ...]) -> None:
    parts = split_text(above + _lines(600))

    assert parts[0].headings == ()
    assert {part.headings for part in parts[1:]} == {expected}


def test_a_line_cut_inside_keeps_the_heading_at_its_start() -> None:
    parts = split_text("Known\nKey of D: " + ", ".join(_TITLES[:600]))

    assert {part.headings for part in parts[1:]} == {("Known", "Key of D:")}
