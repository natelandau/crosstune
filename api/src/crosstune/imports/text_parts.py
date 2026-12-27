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

# One request reads about 300 tunes in 74 s and fails past about 380. Lines count as well as
# characters, since the answer for a short title is as long as for any other tune. A text up to
# both limits stays whole.
LONG_TEXT_LENGTH = 4_000
LONG_TEXT_LINES = 150
# A part ends near the first of the two. 100 tunes take about 27 s, and smaller parts would cost
# more requests and give each tune less of the list around it.
PART_LENGTH = 2_500
PART_LINES = 100
# Six parts are read at once, so this many take four turns of about 27 s, inside the 120 s for
# one read. Past it the parts grow instead.
MAX_PARTS = 24

# The headings are context for a few tunes, so they stay far shorter than a part.
_MAX_HEADING_LENGTH = 120
_MAX_HEADINGS = 12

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
# In a person's own words, what can give a status or a key.
_STATUS_WORD = re.compile(
    r"\b(?:learn\w*|know\w*|unknown|work(?:ing|ed)?|progress|practi[cs]\w*|want|wish|to-?do)\b",
    re.IGNORECASE,
)
_KEY_WORD = re.compile(
    r"\b(?:keys?|major|minor|modal|dorian|mixolydian|in [a-g][#b♯♭]?m?)(?!\w)", re.IGNORECASE
)
# With the two above and the keys, the only words of a heading that has no `#` and no `:`. Any
# other word makes the line a tune, such as `Sally Ann - key D` or `The Unknown Waltz`.
_HEADING_WORDS = frozenset(
    {
        "all",
        "already",
        "am",
        "and",
        "at",
        "been",
        "by",
        "currently",
        "for",
        "from",
        "have",
        "heart",
        "hoping",
        "i",
        "i'm",
        "i've",
        "in",
        "list",
        "more",
        "my",
        "need",
        "next",
        "not",
        "now",
        "of",
        "on",
        "ones",
        "should",
        "some",
        "songs",
        "soon",
        "still",
        "stuff",
        "the",
        "these",
        "this",
        "those",
        "to",
        "trying",
        "tunes",
        "well",
        "yet",
    }
)
# How many tunes are below a heading, as in `Learning (12)`.
_COUNT = re.compile(r" ?\([0-9]{1,4}\)$")
_LABEL = re.compile(
    rf"(?P<words>.*?)(?P<mark>[{WHITESPACE}][-\u2013\u2014][{WHITESPACE}]|[,.;:]|$)"
)


@dataclass(frozen=True, slots=True)
class TextPart:
    """Part of a pasted text, and the lines above it that may be headings for its first tunes."""

    text: str
    headings: tuple[str, ...] = ()


@dataclass(frozen=True, slots=True)
class _Heading:
    """A line that is, or may be, a heading.

    `kind` is `status`, `key`, `bare key` for a line such as `G` that may also be a title, or
    None for a heading that gives neither. `level` is its number of `#`, or 0. A heading in a
    person's own words is not `certain`, so it never ends a certain one.
    """

    text: str
    kind: str | None = None
    level: int = 0
    certain: bool = True


@dataclass(frozen=True, slots=True)
class _Line:
    """A line's place in the text. `end` is after its line break.

    `filled_before` is how many lines above it are not blank.
    `cut` is the best place to cut the text before this line: its start, or the start of what
    must stay with it, the headings directly above it or the tune that this line is the key of.
    """

    start: int
    end: int
    is_blank: bool
    filled_before: int
    heading: _Heading | None
    cut: int


def split_text(text: str) -> list[TextPart]:
    """Split a long text into parts of a good size to read, where it breaks the list least.

    The parts joined together are the text again. Read them in any order, since each has the
    headings that apply where it starts.

    Args:
        text: The text as the person pasted it.

    Returns:
        list[TextPart]: At most MAX_PARTS parts, in order. A text that is not long is one part.
    """
    lines = _lines(text)
    filled = sum(not line.is_blank for line in lines)
    if len(text) <= LONG_TEXT_LENGTH and filled <= LONG_TEXT_LINES:
        return [TextPart(text)]
    starts = [0]
    length_left, lines_left = len(text), filled
    while len(starts) < MAX_PARTS and (length_left > PART_LENGTH or lines_left > PART_LINES):
        parts_left = MAX_PARTS - len(starts) + 1
        by_length = starts[-1] + max(PART_LENGTH, length_left // parts_left)
        # The first line that has that many of the lines left above it.
        lines_above = filled - lines_left + max(PART_LINES, lines_left // parts_left)
        index = bisect_left(lines, lines_above, key=lambda line: line.filled_before)
        by_lines = lines[index].start if index < len(lines) else len(text)
        cut = _next_cut(text, lines, start=starts[-1], target=min(by_length, by_lines))
        starts.append(cut)
        length_left = len(text) - cut
        lines_left = filled - _line_at(lines, cut).filled_before
    if length_left < PART_LENGTH // 5 and lines_left < PART_LINES // 5:
        # Too small to be worth a request.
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
    start = filled = 0
    headings_start: int | None = None
    for end in ends:
        words = text[start:end].strip(WHITESPACE)
        heading = _heading(words)
        cut = start if headings_start is None else headings_start
        above = lines[-1] if lines else None
        if (
            heading is not None
            and heading.kind == "bare key"
            and above is not None
            and not above.is_blank
            and above.heading is None
        ):
            # The key of the tune directly above it, so the two stay together.
            heading, cut = None, above.cut
        lines.append(
            _Line(start, end, is_blank=not words, filled_before=filled, heading=heading, cut=cut)
        )
        if heading is not None:
            headings_start = cut
        elif words:
            headings_start = None
        filled += bool(words)
        start = end
    return lines


def _line_at(lines: list[_Line], position: int) -> _Line:
    return lines[bisect_right(lines, position, key=lambda line: line.start) - 1]


def _next_cut(text: str, lines: list[_Line], *, start: int, target: int) -> int:
    """Find the best place near `target`: always after `start`, and before the text's end."""
    size = target - start
    low, high = target - size * 2 // 5, min(target + size * 2 // 5, len(text) - 1)
    first = bisect_left(lines, low, key=lambda line: line.start)
    last = bisect_right(lines, high, key=lambda line: line.start)
    line_cuts: list[int] = []
    blank_line_cuts: list[int] = []
    for index in range(first, last):
        line = lines[index]
        # A long run of headings is cut inside, or the part would be nearly empty.
        cut = line.cut if line.cut - start >= size // 5 else line.start
        line_cuts.append(cut)
        if lines[index - 1].is_blank and not line.is_blank:
            blank_line_cuts.append(cut)
    cuts = blank_line_cuts or line_cuts
    for separator in (_COMMA, _SPACES):
        cuts = cuts or [match.end() for match in separator.finditer(text, low, high)]
    return min(cuts, key=lambda cut: abs(cut - target), default=min(target, high))


def _headings_above(text: str, lines: list[_Line], *, position: int) -> tuple[str, ...]:
    """Collect the headings that still apply at `position`, in order.

    A heading in one of the forms in `fixtures/import/README.md` ends others by the rules there.
    One in a person's own words ends only an earlier one like it, and Claude decides what it
    means for the rest.
    """
    in_force: list[_Heading] = []
    for line in lines:
        if line.end > position:
            for label in _labels(text[line.start : position]):
                in_force = [*_still_in_force(in_force, label), label]
            break
        if line.heading is not None:
            in_force = [*_still_in_force(in_force, line.heading), line.heading]
    fitting = [h.text for h in in_force if len(h.text) <= _MAX_HEADING_LENGTH]
    return tuple(fitting[-_MAX_HEADINGS:])


def _still_in_force(headings: list[_Heading], new: _Heading) -> list[_Heading]:
    if not new.certain:
        # Claude decides what it means for the certain ones, which stay above it.
        return [heading for heading in headings if heading.certain or heading.kind != new.kind]
    if new.level:
        return [heading for heading in headings if 0 < heading.level < new.level]
    if new.kind is None:
        return []
    for index, heading in enumerate(headings):
        if heading.kind == new.kind:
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
    words = _COUNT.sub("", words)
    kind = _heading_kind(words, marked=marked)
    if kind is not None or level:
        return _Heading(line, kind=kind, level=level)
    kind = _kind_in_own_words(words)
    if kind is None:
        return _Heading(line) if marked else None
    if marked or kind == "bare key" or _has_only_heading_words(words):
        return _Heading(line, kind=kind, certain=False)
    return None


def _heading_kind(words: str, *, marked: bool) -> str | None:
    if words.lower() in (_MARKED_STATUS_FORMS if marked else _STATUS_FORMS):
        return "status"
    if marked and parsed_key(words)[0]:
        return "key"
    match = _KEY_HEADING.fullmatch(words)
    if match and parsed_key(match["after"] or match["before"])[0]:
        return "key"
    return None


def _kind_in_own_words(words: str) -> str | None:
    if _STATUS_WORD.search(words):
        return "status"
    if _KEY_WORD.search(words):
        return "key"
    return "bare key" if parsed_key(words)[0] else None


def _has_only_heading_words(words: str) -> bool:
    return all(
        word in _HEADING_WORDS
        or _STATUS_WORD.fullmatch(word)
        or _KEY_WORD.fullmatch(word)
        or parsed_key(word)[0]
        for word in words.lower().split(" ")
    )


def _labels(line_start: str) -> list[_Heading]:
    """Find the headings inside a line that is cut, as in `Key of D: Sally Ann, ...`.

    They are for the rest of that line only, never for the lines below it. A dash ends one only
    at the start of the line, since further on it sets off a note on a tune.
    """
    line_start = line_start.lstrip(WHITESPACE)
    markers = _MARKERS.match(line_start)
    if markers:
        line_start = line_start[markers.end() :]
    labels: list[_Heading] = []
    for piece in _LABEL.finditer(line_start):
        words, mark = piece["words"].strip(WHITESPACE), piece["mark"].strip(WHITESPACE)
        if mark == ":" or (mark in {"-", "\u2013", "\u2014"} and piece.start() == 0):
            heading = _heading(f"{words}:" if mark == ":" else words)
            if heading is not None and heading.kind is not None:
                labels.append(heading)
    return labels
