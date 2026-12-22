"""Read a Slippery-Hill tune page: the Drupal site has no API and no Open Graph tags."""

from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import UTC, datetime
from html.parser import HTMLParser
from typing import TYPE_CHECKING
from urllib.parse import urljoin, urlsplit

from crosstune.links.detect import SLIPPERY_HILL_ORIGIN, slippery_hill_ref
from crosstune.places.names import whole_characters
from crosstune.vocabulary import TUNING_LENGTH, VIOLIN_TUNINGS, Instrument, Mode

if TYPE_CHECKING:
    from crosstune.models import Recording, RecordingLink

TITLE_SUFFIX = " | Slippery-Hill"
HOSTS = frozenset({"www.slippery-hill.com", "slippery-hill.com"})
TUNE_FIELD = "field--name-field-r-tune-title"
SOURCE_FIELD = "field--name-field-r-source"
# Some pages keep the artist in this taxonomy field instead of the link field.
SOURCE_TERM_FIELD = "field--name-field-r-source-term"
UPLOAD_FIELD = "field--name-field-r-uploaded-file"
YEAR_FIELD = "field--name-field-r-year"
KEY_FIELD = "field--name-field-r-key"
PLAYED_BY_FIELD = "field--name-field-r-played-by"
TUNING_FIELD = "field--name-field-r-tuning"
RELEASE_FIELD = "field--name-field-r-media-source"
COLLECTION_FIELD = "field--name-field-r-collections-reference"
FIELDS = (
    TUNE_FIELD,
    SOURCE_FIELD,
    SOURCE_TERM_FIELD,
    YEAR_FIELD,
    KEY_FIELD,
    PLAYED_BY_FIELD,
    TUNING_FIELD,
    RELEASE_FIELD,
    COLLECTION_FIELD,
)
# No recording is older than this, so an earlier year is a typo.
EARLIEST_YEAR = 1800
# Every sharp and flat the clients' key pickers offer. A picker cannot show any other.
_ACCIDENTAL_KEYS = frozenset({"A#", "Ab", "Bb", "C#", "D#", "Db", "Eb", "F#", "G#", "Gb"})
# `other` is not a mode a page names.
_NAMED_MODES = {mode.value: mode for mode in Mode if mode is not Mode.OTHER}
# Only a lowercase "m" is minor, since "M" often means major.
_KEY = re.compile(r"([A-Ga-g])([#b\u266f\u266d]?)(?:(m)|\s+([A-Za-z]+))?")
_PLAIN_ACCIDENTALS = str.maketrans({"\u266f": "#", "\u266d": "b"})
# Each offered violin tuning by the strings its name gives in parentheses, such as "aeae".
_NAMED_VIOLIN_TUNINGS = {
    name.partition("(")[2].removesuffix(")").casefold(): name for name in VIOLIN_TUNINGS
}


@dataclass(frozen=True)
class PageKey:
    """The one key a tune page names, spelled as the clients' key pickers spell it."""

    key: str
    mode: Mode | None


@dataclass(frozen=True)
class TunePage:
    """What a tune page says about its recording."""

    title: str | None = None
    ref: str | None = None
    year: int | None = None
    artist: str | None = None
    key: PageKey | None = None
    played_by: str | None = None
    tuning: str | None = None
    release: str | None = None
    collection: str | None = None
    # A challenge or error page can answer 200 and has none of the site's markup.
    is_site_page: bool = False


@dataclass(frozen=True)
class PageDetails:
    """The key and tunings a tune page gives a recording or a link."""

    key: str | None
    mode: str | None
    tunings: dict[str, dict[str, str]]


class _TunePageParser(HTMLParser):
    """Track div depth to collect the first item of each field."""

    def __init__(self) -> None:
        super().__init__()
        self.page_title: str | None = None
        self.upload_ref: str | None = None
        self.any_ref: str | None = None
        self.fields: dict[str, str] = {}
        self._in_title = False
        self._depth = 0
        self._upload_depth: int | None = None
        self._field: str | None = None
        self._field_depth = 0
        self._item_depth: int | None = None
        self._item_done = False
        self._text: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        """Start a field or item on the matching div, and read audio sources."""
        attr = dict(attrs)
        if tag == "title":
            self._in_title = True
        elif tag in {"audio", "source"}:
            ref = _file_ref(attr.get("src"))
            if self._upload_depth is not None:
                self.upload_ref = self.upload_ref or ref
            self.any_ref = self.any_ref or ref
        elif tag == "div":
            self._depth += 1
            classes = set((attr.get("class") or "").split())
            if self._upload_depth is None and UPLOAD_FIELD in classes:
                self._upload_depth = self._depth
            if self._field is None:
                for name in FIELDS:
                    if name in classes:
                        self._field = name
                        self._field_depth = self._depth
                        self._item_done = False
                        break
            elif self._item_depth is None and not self._item_done and "field__item" in classes:
                self._item_depth = self._depth
                self._text = []

    def handle_endtag(self, tag: str) -> None:
        """Close the item or field when its own div closes."""
        if tag == "title":
            self._in_title = False
        elif tag == "div":
            if self._item_depth == self._depth and self._field is not None:
                text = " ".join("".join(self._text).split())
                if text:
                    self.fields.setdefault(self._field, text)
                self._item_depth = None
                self._item_done = True
            if self._field is not None and self._field_depth == self._depth:
                self._field = None
            if self._upload_depth == self._depth:
                self._upload_depth = None
            self._depth -= 1

    def handle_data(self, data: str) -> None:
        """Accumulate the title tag and the open item's text."""
        if self._in_title:
            self.page_title = (self.page_title or "") + data
        if self._item_depth is not None:
            self._text.append(data)


def _file_ref(src: str | None) -> str | None:
    if not src:
        return None
    parts = urlsplit(urljoin(SLIPPERY_HILL_ORIGIN, src))
    if parts.hostname not in HOSTS:
        return None
    return slippery_hill_ref(parts.path)


def _year(text: str | None) -> int | None:
    if text is None or not (text.isascii() and text.isdigit()):
        return None
    year = int(text)
    return year if EARLIEST_YEAR <= year <= datetime.now(UTC).year else None


def parse_key(text: str | None) -> PageKey | None:
    """Read a key only when the text is one clear key, so an import never guesses.

    Args:
        text: The key as a page writes it, such as "G", "Bb major", or "Am".

    Returns:
        PageKey | None: The key and its mode when given, or None for any other text, such
            as two keys.
    """
    match = _KEY.fullmatch(text.strip()) if text else None
    if match is None:
        return None
    letter, accidental, minor, mode_text = match.groups()
    key = letter.upper() + accidental.translate(_PLAIN_ACCIDENTALS)
    if accidental and key not in _ACCIDENTAL_KEYS:
        return None
    if minor:
        return PageKey(key, Mode.MINOR)
    if mode_text is None:
        return PageKey(key, None)
    mode = _NAMED_MODES.get(mode_text.lower())
    return PageKey(key, mode) if mode else None


def violin_tuning(text: str | None) -> str | None:
    """Read a page's tuning as the offered violin tuning it spells, so a picker selects it.

    Args:
        text: The tuning as a page writes it, such as "AEAE" or "A E A C#".

    Returns:
        str | None: The offered tuning's name, else the text itself cut to the longest
            tuning a row stores, or None for blank text.
    """
    text = (text or "").strip()
    if not text:
        return None
    strings = "".join(text.split()).translate(_PLAIN_ACCIDENTALS).casefold()
    return _NAMED_VIOLIN_TUNINGS.get(strings) or whole_characters(text, TUNING_LENGTH).rstrip()


def page_details(page: TunePage) -> PageDetails:
    """Give the key and tunings to store from `page`, the same however it is read.

    Args:
        page: The parsed tune page.

    Returns:
        PageDetails: The page's key, mode, and violin tuning, each empty when the page
            does not give it.
    """
    tuning = violin_tuning(page.tuning)
    return PageDetails(
        key=page.key.key if page.key else None,
        mode=page.key.mode if page.key else None,
        tunings={Instrument.VIOLIN.value: {"tuning": tuning}} if tuning else {},
    )


def fill_empty_details(row: Recording | RecordingLink, details: PageDetails) -> bool:
    """Give a recording or a link the page details it lacks, so a person's own values stay.

    Args:
        row: The row to fill in place.
        details: The page's key, mode, and tunings.

    Returns:
        bool: Whether any value a client sees changed.
    """
    changed = False
    # The mode belongs to the key, so a row keeps both or takes both.
    if details.key and not row.key and not row.mode:
        row.key, row.mode = details.key, details.mode
        changed = True
    if details.tunings.keys() - row.tunings.keys():
        # A new map, since SQLAlchemy does not see a change made inside the stored one.
        row.tunings = {**details.tunings, **row.tunings}
        changed = True
    return changed


def parse_tune_page(html: str) -> TunePage:
    """Read a tune's title, audio file ref, and recording details from its page.

    The title joins the tune and artist fields, falls back to the `<title>` tag
    without its site suffix, and the ref is the audio source in the uploaded-file field,
    else the first one anywhere, on the site's own host. The year is the year field's
    value, or None when it is missing or not a plausible year.
    The artist is the source field's text, else the source term's.
    """
    parser = _TunePageParser()
    parser.feed(html)
    # Without close, Python 3.13.6 and later hold back text after the last tag.
    parser.close()
    artist = parser.fields.get(SOURCE_FIELD) or parser.fields.get(SOURCE_TERM_FIELD)
    parts = [text for text in (parser.fields.get(TUNE_FIELD), artist) if text]
    title: str | None = " - ".join(parts) or None
    page_title = (parser.page_title or "").strip()
    if title is None:
        title = page_title.removesuffix(TITLE_SUFFIX).strip() or None
    return TunePage(
        title=title,
        ref=parser.upload_ref or parser.any_ref,
        year=_year(parser.fields.get(YEAR_FIELD)),
        artist=artist or None,
        key=parse_key(parser.fields.get(KEY_FIELD)),
        played_by=parser.fields.get(PLAYED_BY_FIELD),
        tuning=parser.fields.get(TUNING_FIELD),
        release=parser.fields.get(RELEASE_FIELD),
        collection=parser.fields.get(COLLECTION_FIELD),
        is_site_page=TUNE_FIELD in parser.fields or page_title.endswith(TITLE_SUFFIX),
    )
