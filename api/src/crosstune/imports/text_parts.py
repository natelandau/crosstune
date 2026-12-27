"""Split a long pasted text into parts that Claude can read at the same time.

One answer for a long list takes minutes and can pass the output limit. Parts are read side by
side, each with the headings above it, which can give its first tunes a key or a status.
"""

from __future__ import annotations

import re
from bisect import bisect_left, bisect_right
from dataclasses import dataclass

from crosstune.imports.found_values import parsed_key
from crosstune.names import WHITESPACE, WHITESPACE_RUN

# One request reads about 300 tunes in 74 s and fails past about 380. This many characters
# hold about 240, so a text that stays whole has time to spare.
LONG_TEXT_LENGTH = 6_000
# About 100 tunes, which take about 27 s. Shorter parts would cost more requests and give each
# tune less of the list around it.
PART_LENGTH = 2_500
# How far from that length a part may end to end at a better place.
_CUT_DISTANCE = 1_000
# A last part shorter than this joins the one before it, since a request for it saves no time.
_MIN_PART_LENGTH = 500

# The headings are context for a few tunes, so they stay far shorter than a part.
_MAX_HEADING_LENGTH = 120
_MAX_HEADINGS = 12
_MAX_POSSIBLE_HEADINGS = 6

_LINE_END = re.compile(r"\r\n|\r|\n")
_COMMA = re.compile(",")
_SPACES = re.compile(f"[{WHITESPACE}]+")
_MARKERS = re.compile(
    rf"(?:(?:[-*•◦▪☐☑✓✔]|[0-9]+[.)]|#[0-9]+|\[[ xX]?\])[{WHITESPACE}]+)+", re.IGNORECASE
)
_EMPHASIS = f"*_~`{WHITESPACE}"
_KEY_HEADING = re.compile(
    r"(?:key of|tunes in|key ?:|key) ?(?P<after>.+)|(?P<before>.+) tunes", re.IGNORECASE
)
_STATUS_FORMS = frozenset(
    {
        "known",
        "known tunes",
        "learned",
        "learned tunes",
        "tunes i know",
        "tunes i've learned",
        "learning",
        "currently learning",
        "working on",
        "currently working on",
        "tunes i'm learning",
        "tunes i am learning",
        "tunes i'm working on",
        "tunes i am working on",
        "unknown",
        "want to learn",
        "want_to_learn",
        "to learn",
        "tunes to learn",
        "i want to learn",
        "tunes i want to learn",
    }
)
# These can be titles, so they are sure to be headings only with a `#` or a `:`.
_MARKED_STATUS_FORMS = _STATUS_FORMS | {"know", "i know", "in progress"}
# A line with one of these may be a heading in words that no list of forms can hold.
_HEADING_WORD = re.compile(
    r"\b(?:keys?|tunes|songs|learn\w*|know\w*|unknown|work(?:ing|ed)?|progress|practi[cs]\w*"
    r"|want|wish|to-?do|major|minor|modal|dorian|mixolydian)\b",
    re.IGNORECASE,
)
_PIECE = re.compile(r"(?P<words>[^,.;:]*)(?P<mark>[,.;:]|$)")


@dataclass(frozen=True, slots=True)
class TextPart:
    """Part of a pasted text, and the lines above it that may be headings for its first tunes."""

    text: str
    headings: tuple[str, ...] = ()


@dataclass(frozen=True, slots=True)
class _Heading:
    """A line that is, or may be, a heading.

    `kind` is `key`, `status`, or None for a heading that names neither. `level` is its number
    of `#`, or 0. A heading that is not `certain` never ends another, since it may be a title.
    """

    text: str
    kind: str | None = None
    level: int = 0
    certain: bool = True


@dataclass(frozen=True, slots=True)
class _Line:
    """A line's place in the text. `end` is after its line break.

    `cut` is the best place to cut the text before this line: its start, or the start of the
    headings directly above it, which must stay with it.
    """

    start: int
    end: int
    is_blank: bool
    heading: _Heading | None
    cut: int


def split_text(text: str) -> list[TextPart]:
    """Split a long text near every PART_LENGTH characters, where it breaks the list least.

    The parts joined together are the text again. Read them in any order, since each has the
    headings that apply where it starts.

    Args:
        text: The text as the person pasted it.

    Returns:
        list[TextPart]: The parts in order. A text that is not long is one part.
    """
    if len(text) <= LONG_TEXT_LENGTH:
        return [TextPart(text)]
    lines = _lines(text)
    starts = [0]
    while len(text) - starts[-1] > PART_LENGTH:
        starts.append(_next_cut(text, lines, start=starts[-1]))
    if len(text) - starts[-1] < _MIN_PART_LENGTH:
        starts.pop()
    return [
        TextPart(text[start:end], _headings_above(text, lines, position=start))
        for start, end in zip(starts, [*starts[1:], len(text)], strict=True)
    ]


def _lines(text: str) -> list[_Line]:
    ends = [match.end() for match in _LINE_END.finditer(text)]
    if not ends or ends[-1] < len(text):
        ends.append(len(text))
    lines: list[_Line] = []
    start = 0
    headings_start: int | None = None
    for end in ends:
        words = text[start:end].strip(WHITESPACE)
        heading = _heading(words)
        cut = start if headings_start is None else headings_start
        lines.append(_Line(start, end, is_blank=not words, heading=heading, cut=cut))
        if heading is not None:
            headings_start = cut
        elif words:
            headings_start = None
        start = end
    return lines


def _next_cut(text: str, lines: list[_Line], *, start: int) -> int:
    """Find where the part from `start` ends: always after it, and before the text's end."""
    target = start + PART_LENGTH
    low, high = target - _CUT_DISTANCE, min(target + _CUT_DISTANCE, len(text) - 1)
    first = bisect_left(lines, low, key=lambda line: line.start)
    last = bisect_right(lines, high, key=lambda line: line.start)
    line_cuts: list[int] = []
    blank_line_cuts: list[int] = []
    for index in range(first, last):
        line = lines[index]
        # A long run of headings is cut inside, or the part would be nearly empty.
        cut = line.cut if line.cut - start >= _MIN_PART_LENGTH else line.start
        line_cuts.append(cut)
        if lines[index - 1].is_blank and not line.is_blank:
            blank_line_cuts.append(cut)
    cuts = blank_line_cuts or line_cuts
    for separator in (_COMMA, _SPACES):
        cuts = cuts or [match.end() for match in separator.finditer(text, low, high)]
    return min(cuts, key=lambda cut: abs(cut - target), default=min(target, high))


def _headings_above(text: str, lines: list[_Line], *, position: int) -> tuple[str, ...]:
    """Collect the headings that still apply at `position`, in order.

    A heading ends the ones that it replaces, by the rules for headings in
    `fixtures/import/README.md`.
    """
    in_force: list[_Heading] = []
    for line in lines:
        if line.end > position:
            in_force = _limited(in_force + _labels(text[line.start : position]))
            break
        if line.heading is not None:
            in_force = _limited([*_still_in_force(in_force, line.heading), line.heading])
    fitting = [h.text for h in in_force if len(h.text) <= _MAX_HEADING_LENGTH]
    return tuple(fitting[-_MAX_HEADINGS:])


def _limited(headings: list[_Heading]) -> list[_Heading]:
    """Drop the oldest of the lines that only may be headings, so they never push out a real one."""
    extra = sum(not heading.certain for heading in headings) - _MAX_POSSIBLE_HEADINGS
    kept: list[_Heading] = []
    for heading in headings:
        if extra > 0 and not heading.certain:
            extra -= 1
        else:
            kept.append(heading)
    return kept


def _still_in_force(headings: list[_Heading], new: _Heading) -> list[_Heading]:
    if not new.certain:
        return headings
    if new.level:
        return [heading for heading in headings if 0 < heading.level < new.level]
    if new.kind is None:
        return []
    for index, heading in enumerate(headings):
        if heading.certain and heading.kind == new.kind:
            return headings[:index]
    return headings


def _heading(line: str) -> _Heading | None:
    """Read a trimmed line as a heading, or None for a line that is surely none."""
    markers = _MARKERS.match(line)
    words = line[markers.end() :] if markers else line
    words = words.strip(_EMPHASIS)
    level = len(words) - len(words.lstrip("#"))
    words = words.strip("#").strip(_EMPHASIS)
    marked = level > 0 or words.endswith(":")
    if len(line) > _MAX_HEADING_LENGTH:
        return _Heading(line, level=level) if marked else None
    words = WHITESPACE_RUN.sub(" ", words.removesuffix(":").strip(_EMPHASIS)).replace("\u2019", "'")
    kind = _heading_kind(words, marked=marked)
    if kind is not None or marked:
        return _Heading(line, kind=kind, level=level)
    return _Heading(line, certain=False) if _may_be_heading(words) else None


def _heading_kind(words: str, *, marked: bool) -> str | None:
    if words.lower() in (_MARKED_STATUS_FORMS if marked else _STATUS_FORMS):
        return "status"
    if marked and parsed_key(words)[0]:
        return "key"
    match = _KEY_HEADING.fullmatch(words)
    if match and parsed_key(match["after"] or match["before"])[0]:
        return "key"
    return None


def _may_be_heading(words: str) -> bool:
    return bool(_HEADING_WORD.search(words) or parsed_key(words)[0])


def _labels(line_start: str) -> list[_Heading]:
    """Find what may be headings inside a line that is cut, as in `Key of D: Sally Ann, ...`."""
    labels = (
        piece["words"].strip(_EMPHASIS)
        for piece in _PIECE.finditer(line_start)
        if piece["mark"] == ":"
    )
    return [_Heading(f"{label}:", certain=False) for label in labels if _may_be_heading(label)]
