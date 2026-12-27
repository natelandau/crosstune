"""Splitting a long pasted text into parts, each with the headings that apply where it starts."""

from __future__ import annotations

import pytest

from crosstune.imports.text_parts import (
    LONG_TEXT_LENGTH,
    LONG_TEXT_LINES,
    MAX_PARTS,
    PART_LENGTH,
    PART_LINES,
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
        pytest.param("Jig\n" * 600, "\n", id="very-short-lines"),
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
    sizes = [max(len(p) / PART_LENGTH, len(p.split("\n")) / PART_LINES) for p in parts]
    assert all(0.2 <= size <= 1.65 for size in sizes)


@pytest.mark.parametrize(
    ("text", "parts"),
    [
        pytest.param(_lines(LONG_TEXT_LINES) + "\n" * 50, 1, id="lines-at-the-limit"),
        pytest.param(_lines(LONG_TEXT_LINES + 1), 2, id="lines-over-the-limit"),
        pytest.param("x" * LONG_TEXT_LENGTH, 1, id="length-at-the-limit"),
        pytest.param("x" * (LONG_TEXT_LENGTH + 1), 2, id="length-over-the-limit"),
    ],
)
def test_only_a_long_text_is_split(text: str, parts: int) -> None:
    assert len(split_text(text)) == parts


def test_parts_of_a_very_long_list_grow_evenly_and_not_in_number() -> None:
    text = _lines(700) * 5

    parts = [part.text for part in split_text(text)]

    assert "".join(parts) == text
    assert len(parts) == MAX_PARTS
    lengths = [len(part) for part in parts]
    assert max(lengths) < min(lengths) * 1.2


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
        pytest.param("Key of D\nThe Unknown Waltz\n", ("Key of D",), id="title"),
        pytest.param(
            "Want to learn\nSongs in D:\n", ("Want to learn", "Songs in D:"), id="own-key"
        ),
        pytest.param(
            "Key of D\nStill learning:\n", ("Key of D", "Still learning:"), id="own-status"
        ),
        pytest.param("Songs in D\nSongs in G\n", ("Songs in G",), id="own-words-same-kind"),
        pytest.param("Songs in D\nA\nG\n", ("Songs in D", "G"), id="key-that-may-be-a-title"),
        pytest.param("Known\nKey of D: Sally Ann, Old Joe\n", ("Known",), id="label-of-one-line"),
        pytest.param(
            "Learning (12)\nKey of D (30)\n", ("Learning (12)", "Key of D (30)"), id="count"
        ),
        pytest.param("Sally Ann\n\nD\n", ("D",), id="bare-key-below-a-blank-line"),
        pytest.param("Known\nSally Ann\nD\n", ("Known",), id="bare-key-of-the-tune-above"),
        pytest.param("Known\n" + "x" * 200 + ":\n", (), id="too-long"),
    ],
)
def test_a_part_knows_the_headings_that_still_apply(above: str, expected: tuple[str, ...]) -> None:
    parts = split_text(above + _lines(600))

    assert parts[0].headings == ()
    assert {part.headings for part in parts[1:]} == {expected}


def test_a_tune_stays_with_the_key_below_it() -> None:
    text = "".join(f"{title}\n{'DGA'[i % 3]}\n" for i, title in enumerate(_TITLES))

    parts = split_text(text)

    assert "".join(part.text for part in parts) == text
    assert len(parts) > 2
    assert all(part.text.startswith("Angeline") for part in parts)
    assert {part.headings for part in parts} == {()}


def test_a_note_between_dashes_in_a_cut_line_is_no_heading() -> None:
    notes = ["D - AEAE", "known - Bob"]
    line = ", ".join(f"{title} - {notes[i % 2]}" for i, title in enumerate(_TITLES[:400]))

    assert {part.headings for part in split_text(line)} == {()}


@pytest.mark.parametrize(
    "heading",
    ["Songs in D", "Tunes in the key of D", "D major", "Still learning", "Practicing"],
)
def test_notes_on_tunes_never_push_out_a_heading(heading: str) -> None:
    notes = ["(learned from Bob)", "- key D", "(work on B part)", "learning this", "in D minor"]
    tunes = "".join(f"{title} {notes[i % 5]}\n" for i, title in enumerate(_TITLES[:400]))

    parts = split_text(f"{heading}\n{tunes}")

    assert {part.headings for part in parts[1:]} == {(heading,)}


@pytest.mark.parametrize(
    ("label", "expected"),
    [
        ("Key of D: ", "Key of D:"),
        ("- D: ", "D:"),
        ("- D - ", "D"),
        ("Key of D - ", "Key of D"),
        ("1. Still learning: ", "Still learning:"),
    ],
)
def test_a_line_cut_inside_keeps_the_heading_at_its_start(label: str, expected: str) -> None:
    parts = split_text(f"Known\n{label}" + ", ".join(_TITLES[:600]))

    assert {part.headings for part in parts[1:]} == {("Known", expected)}
