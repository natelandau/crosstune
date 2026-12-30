"""Give the tunes that Claude read from a pasted text the links that the person wrote beside them.

Claude copies each title as it is written, in the order of the text, and says nothing about
links. So each title is looked up in the text, and a link goes to a tune only when its place
shows that it belongs there. Any other link is named in `not_imported` of the tune nearest to it.

What a link is, and which texts are only labels, follow `fixtures/import/README.md`, as the
clients do. An address is used exactly as the person wrote it, never as Claude did.

A pasted text can be one very long line, so no step here compares every link with every word.
"""

from __future__ import annotations

import re
from bisect import bisect_left, bisect_right
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from itertools import groupby, pairwise
from typing import TYPE_CHECKING

from crosstune.links.fetch import remove_unsendable
from crosstune.names import WHITESPACE
from crosstune.vocabulary import LIMITS

if TYPE_CHECKING:
    from crosstune.imports.schemas import FoundTune

_LINE_BREAK = re.compile(r"\r\n|\r|\n")
# From the `]` of a Markdown link to its end. The address can hold brackets in pairs.
_MARKDOWN_ADDRESS = re.compile(
    rf"\]\([{WHITESPACE}]*+(?P<url>https?://(?:[^{WHITESPACE}()]|\([^{WHITESPACE}()]*+\))++)"
    rf"[{WHITESPACE}]*+(?:(?:\"[^\"]*+\"|'[^']*+')[{WHITESPACE}]*+)?\)",
    re.IGNORECASE | re.ASCII,
)
_BARE_ADDRESS = re.compile(rf"https?://[^{WHITESPACE}<>\"|]+", re.IGNORECASE | re.ASCII)
_ADDRESS_ENDS = ".,;:!?'*~`"
_WORD = re.compile(r"[^\W_]+")
_LABELS = (
    r"apple music|bandcamp|internet archive|slippery hill|soundcloud|spotify|tidal|youtube music"
    r"|youtube|abc|audio|here|links?|listen|mp3|notation|pdf|recordings?|sheet music|source"
    r"|tabs?|videos?"
)
_ONLY_LABELS = re.compile(rf"(?:(?:{_LABELS})(?: |$))*+")


@dataclass(frozen=True, slots=True)
class _Word:
    """A word outside every address, folded for comparing, and its place on its line."""

    folded: str
    line_number: int
    start: int
    end: int


@dataclass(frozen=True, slots=True)
class _Link:
    """An address and its place on its line.

    A Markdown link runs from its `[` to its `)`, and its text ends at `text_end`. A bare address
    has no text, so there `text_end` is its start.
    """

    url: str
    start: int
    end: int
    text_end: int


@dataclass(frozen=True, slots=True)
class _Place:
    """Where a tune's title is written on a line. `tune` is its index in Claude's answer."""

    tune: int
    start: int
    end: int


@dataclass(slots=True)
class _Line:
    """A line of the text, and what is on it from left to right.

    `may_hide_a_tune` is whether a tune whose title was not found could be on this line.
    """

    text: str
    links: list[_Link]
    words: list[_Word]
    places: list[_Place] = field(default_factory=list)
    may_hide_a_tune: bool = False

    @property
    def tunes(self) -> list[int]:
        """The tunes on the line, each once."""
        return list(dict.fromkeys(place.tune for place in self.places))

    @property
    def has_only_links(self) -> bool:
        """Whether the line holds links, and no words but labels such as `Video`."""
        if not self.links or self.places:
            return False
        return bool(_ONLY_LABELS.fullmatch(" ".join(word.folded for word in self.words)))

    def has_words_between(self, start: int, end: int) -> bool:
        """Whether a whole word is between two places on the line."""
        index = bisect_left(self.words, start, key=lambda word: word.start)
        return index < len(self.words) and self.words[index].end <= end


def add_links(tunes: list[FoundTune], text: str) -> list[FoundTune]:
    """Add to each tune the link that the text gives it.

    A tune holds one link. Its other links, a link over the length limit, and a link that is not
    clearly one tune's are named in `not_imported`, so no link is lost with no sign.

    Args:
        tunes: The tunes in the order of the text, as Claude read them.
        text: The text as the person pasted it.

    Returns:
        list[FoundTune]: The same tunes, with their links.
    """
    lines = _read_lines(remove_unsendable(text))
    if not tunes or not any(line.links for line in lines):
        return tunes
    _place_tunes(tunes, lines)
    urls: dict[int, list[str]] = defaultdict(list)
    unclear_urls: dict[int, list[str]] = defaultdict(list)
    # Until the first line with a tune, the nearest one is below.
    nearest = next((line.places[0].tune for line in lines if line.places), 0)
    owners_of_link_lines = _owners_of_link_lines(lines)
    for line_number, line in enumerate(lines):
        if line.places:
            nearest = line.places[-1].tune
        owner = owners_of_link_lines.get(line_number)
        owners = [[owner]] * len(line.links) if owner is not None else _owners_on_line(line)
        for link, link_owners in zip(line.links, owners, strict=True):
            for index in link_owners:
                urls[index].append(link.url)
            if not link_owners:
                unclear_urls[nearest].append(link.url)
    return [
        _with_links(track, urls=urls[index], unclear_urls=unclear_urls[index])
        for index, track in enumerate(tunes)
    ]


def _with_links(track: FoundTune, *, urls: list[str], unclear_urls: list[str]) -> FoundTune:
    # The clients check the address again as they store it, where it can be longer.
    first = next((url for url in urls if len(url) <= LIMITS["recording_links"]["url"]), None)
    # The whole address, as the clients name a link they refuse, so the person can still copy it.
    not_imported = [f"Link {url}" for url in dict.fromkeys([*urls, *unclear_urls]) if url != first]
    if first is None and not not_imported:
        return track
    return track.model_copy(
        update={"url": first, "not_imported": [*track.not_imported, *not_imported]}
    )


def _read_lines(text: str) -> list[_Line]:
    lines: list[_Line] = []
    for line_number, line in enumerate(_LINE_BREAK.split(text)):
        links = _read_links(line)
        # Spaces in place of each address, so the places of the words stay as they are.
        parts: list[str] = []
        end = 0
        for link in links:
            if link.end > end:
                parts += [line[end : link.text_end], " " * (link.end - max(end, link.text_end))]
                end = link.end
        words = [
            _Word(match[0].casefold(), line_number, match.start(), match.end())
            for match in _WORD.finditer("".join([*parts, line[end:]]))
        ]
        lines.append(_Line(text=line, links=links, words=words))
    return lines


def _read_links(line: str) -> list[_Link]:
    links: list[_Link] = []
    end = bracket_after = 0
    for match in _MARKDOWN_ADDRESS.finditer(line):
        text_end = match.start()
        start = _opening_bracket(line, after=bracket_after, closing=text_end)
        # Any `[` before here is closed, so no later link can start there.
        bracket_after = text_end
        if start is None:
            continue
        links += _bare_links(line, start=end, end=start)
        # An address in the text of the link comes first here, as it ends before the link does.
        inner = _bare_links(line, start=start, end=text_end)
        links += [link for link in inner if link.url != match["url"]]
        links.append(_Link(match["url"], start, match.end(), text_end))
        end = bracket_after = match.end()
    return links + _bare_links(line, start=end, end=len(line))


def _opening_bracket(line: str, *, after: int, closing: int) -> int | None:
    """Find the `[` that the `]` at `closing` closes, or None when there is none from `after` on."""
    depth = 0
    for index in range(closing - 1, after - 1, -1):
        if line[index] == "]":
            depth += 1
        elif line[index] == "[":
            if depth == 0:
                return index
            depth -= 1
    return None


def _bare_links(line: str, *, start: int, end: int) -> list[_Link]:
    links: list[_Link] = []
    for match in _BARE_ADDRESS.finditer(line, start, end):
        if match.start() > start and (line[match.start() - 1].isalnum()):
            continue
        url = _without_ending(match[0])
        if not url.endswith("://"):
            link_start = match.start()
            links.append(_Link(url, link_start, link_start + len(url), text_end=link_start))
    return links


def _without_ending(url: str) -> str:
    """Drop the punctuation after an address, and a closing bracket that nothing in it opens."""
    brackets = Counter(re.findall(r"[()\[\]]", url))
    end = len(url)
    while end:
        opening = {")": "(", "]": "["}.get(url[end - 1])
        is_unpaired = opening is not None and brackets[url[end - 1]] > brackets[opening]
        if url[end - 1] not in _ADDRESS_ENDS and not is_unpaired:
            break
        brackets[url[end - 1]] -= 1
        end -= 1
    return url[:end]


def _place_tunes(tunes: list[FoundTune], lines: list[_Line]) -> None:
    """Find where each title is written, and mark the lines that can hold one that was not found."""
    words = [word for line in lines for word in line.words]
    word_indexes: dict[str, list[int]] = defaultdict(list)
    for index, word in enumerate(words):
        word_indexes[word.folded].append(index)
    tunes_by_title: dict[tuple[str, ...], list[int]] = defaultdict(list)
    for index, track in enumerate(tunes):
        title = tuple(word.casefold() for word in _WORD.findall(track.title))
        tunes_by_title[title].append(index)

    line_of_tune: dict[int, int] = {}
    used = [False] * len(words)
    # The longest first, so `Cuckoo` is never found inside `Cuckoo's Nest`.
    for title in sorted(filter(None, tunes_by_title), key=len, reverse=True):
        found: list[list[_Word]] = []
        for index in word_indexes[title[0]]:
            if used[index]:
                continue
            span = slice(index, index + len(title))
            written = words[span]
            if (
                tuple(word.folded for word in written) == title
                and written[0].line_number == written[-1].line_number
                and not any(used[span])
            ):
                used[span] = [True] * len(title)
                found.append(written)
        for index, written in _matched(tunes_by_title[title], found, lines=lines):
            line_number = written[0].line_number
            line_of_tune[index] = line_number
            lines[line_number].places.append(_Place(index, written[0].start, written[-1].end))

    for line in lines:
        line.places.sort(key=lambda place: place.start)
    _mark_lines_that_may_hide_a_tune(lines, line_of_tune, tune_count=len(tunes))


def _matched(
    tunes: list[int], found: list[list[_Word]], *, lines: list[_Line]
) -> list[tuple[int, list[_Word]]]:
    """Match the tunes with one title to the places where it is written.

    A title can also be in a comment. When there are more places than tunes, only a whole
    Markdown link, and then only the start of a line, counts. Tunes that still do not match
    stay with no place.
    """

    def is_whole_link(written: list[_Word]) -> bool:
        line = lines[written[0].line_number]
        # The links are in the order of their ends, and so of the ends of their texts.
        index = bisect_left(line.links, written[-1].end, key=lambda link: link.text_end)
        if index == len(line.links):
            return False
        link = line.links[index]
        return (
            link.start < written[0].start
            and not line.has_words_between(link.start, written[0].start)
            and not line.has_words_between(written[-1].end, link.text_end)
        )

    def starts_line(written: list[_Word]) -> bool:
        line = lines[written[0].line_number]
        # A number at the start is the tune's number in the list.
        first = next((word for word in line.words if not word.folded.isdigit()), written[0])
        return first.start >= written[0].start

    for places in (found, [*filter(is_whole_link, found)], [*filter(starts_line, found)]):
        if len(places) == len(tunes):
            return list(zip(tunes, places, strict=True))
        # One tune that a single line names again, as with a link to each of two recordings.
        if len(tunes) == 1 and len({written[0].line_number for written in places}) == 1:
            return [(tunes[0], written) for written in places]
    return []


def _mark_lines_that_may_hide_a_tune(
    lines: list[_Line], line_of_tune: dict[int, int], *, tune_count: int
) -> None:
    """Mark the lines from the tune before a missing one to the tune after it."""
    for before, after in pairwise([-1, *sorted(line_of_tune), tune_count]):
        if after - before == 1:
            continue
        first, last = sorted((line_of_tune.get(before, 0), line_of_tune.get(after, len(lines) - 1)))
        for line in lines[first : last + 1]:
            line.may_hide_a_tune = True


def _owners_on_line(line: _Line) -> list[list[int]]:
    """Find the tunes that each link of a line belongs to, with none when that is not clear."""
    if not line.links or not line.places:
        return [[] for _ in line.links]
    tunes = line.tunes
    owners = [_tunes_in_text(link, line) for link in line.links]
    others = [index for index, own in enumerate(owners) if not own]
    if len(tunes) == 1:
        for index in others:
            owners[index] = tunes if _is_beside(line.links[index], line.places, line) else []
        return owners
    if len(line.links) == len(others) == 1 and _is_medley_beside(line.links[0], line):
        return [tunes]
    for index, tune in _owners_by_order(others, line, linked=set().union(*owners)).items():
        owners[index] = [tune]
    return owners


def _owners_by_order(others: list[int], line: _Line, *, linked: set[int]) -> dict[int, int]:
    """Find the tunes of a line's `others`, its links with no title in their text, by their order.

    `linked` holds the tunes that are the text of a link. A link with no clear tune is left out.
    """
    on_line: list[_Place | int] = sorted(
        [*line.places, *others],
        key=lambda item: item.start if isinstance(item, _Place) else line.links[item].start,
    )
    if isinstance(on_line[0], _Place):
        # Titles first: a link belongs to the title before it, when each title has a link.
        if any(
            isinstance(item, _Place) and item.tune not in linked and not isinstance(following, int)
            for item, following in pairwise([*on_line, None])
        ):
            return {}
    else:
        # Links first: they and the titles must take turns to the end of the line, and each
        # belongs to the title after it. From right to left, that title comes first.
        kinds = [isinstance(item, int) for item in on_line]
        if linked or kinds != [True, False] * (len(kinds) // 2):
            return {}
        on_line.reverse()
    owners: dict[int, int] = {}
    previous: _Place | None = None
    for item in on_line:
        if isinstance(item, _Place):
            previous = item
        elif previous is not None and _is_beside(line.links[item], [previous], line):
            owners[item] = previous.tune
    return owners


def _tunes_in_text(link: _Link, line: _Line) -> list[int]:
    """The tunes in the text of a Markdown link. A linked medley has several."""
    first = bisect_right(line.places, link.start, key=lambda place: place.end)
    last = bisect_left(line.places, link.text_end, key=lambda place: place.start)
    return list(dict.fromkeys(place.tune for place in line.places[first:last]))


def _is_beside(link: _Link, places: list[_Place], line: _Line) -> bool:
    """Whether no tune that was not found can be between a link and the title it would go to."""
    if not line.may_hide_a_tune:
        return True
    # Only the nearest title on each side can have no words between it and the link.
    after = bisect_left(places, link.start, key=lambda place: place.start)
    return any(
        not line.has_words_between(place.end, link.text_end)
        and not line.has_words_between(link.start, place.start)
        for place in places[max(after - 1, 0) : after + 1]
    )


def _is_medley_beside(link: _Link, line: _Line) -> bool:
    """Whether the link is before or after a medley, whose titles have ` / ` between them."""
    is_outside = link.end <= line.places[0].start or link.start >= line.places[-1].end
    return (
        is_outside
        and not line.may_hide_a_tune
        and all(" / " in line.text[one.end : two.start] for one, two in pairwise(line.places))
    )


def _line_kind(line: _Line) -> str | None:
    if line.has_only_links:
        return "links"
    return "title" if line.places else None


def _owners_of_link_lines(lines: list[_Line]) -> dict[int, int]:
    """Find the tune of each line that holds only links, among the lines with no blank between.

    When a title comes first, links go to the title above them. When a link comes first, links
    and titles must take turns, and links go to the title below them.
    """
    owners: dict[int, int] = {}
    numbers = range(len(lines))
    for is_blank, block in groupby(
        numbers, key=lambda number: not lines[number].text.strip(WHITESPACE)
    ):
        if is_blank:
            continue
        runs = [
            (kind, list(run))
            for kind, run in groupby(block, key=lambda number: _line_kind(lines[number]))
        ]
        # A heading above the first title or link changes nothing.
        if runs[0][0] is None:
            runs = runs[1:]
        kinds = [kind for kind, _ in runs]
        if "links" not in kinds:
            continue
        pairs = list(pairwise(runs))
        if kinds[0] == "title":
            # One link below a whole list can be the source of the list.
            if kinds == ["title", "links"] and len(runs[0][1]) > 1:
                continue
            title_and_links = [
                (above[-1], run) for (_, above), (kind, run) in pairs if kind == "links"
            ]
        elif kinds == ["links", "title"] * (len(kinds) // 2) and all(
            len(run) == 1 and not lines[run[0]].links for kind, run in runs if kind == "title"
        ):
            title_and_links = [(below[0], run) for (kind, run), (_, below) in pairs[::2]]
        else:
            continue
        for title_line, run in title_and_links:
            tune = _only_tune(lines[title_line])
            if tune is not None:
                owners |= dict.fromkeys(run, tune)
    return owners


def _only_tune(line: _Line) -> int | None:
    """The tune of a line that surely names one tune, or None for any other line."""
    if len(line.tunes) != 1:
        return None
    has_other_words = line.has_words_between(0, line.places[0].start) or line.has_words_between(
        line.places[-1].end, len(line.text)
    )
    return None if line.may_hide_a_tune and has_other_words else line.tunes[0]
