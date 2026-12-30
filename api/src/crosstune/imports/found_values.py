"""The rules a tune from Claude's answer must pass before it is given to the person.

No error raised here may hold a value: the values are the person's own list.
"""

from __future__ import annotations

import re

from crosstune.imports.prompt import PhotoTune, TextTune
from crosstune.imports.schemas import FoundTune, PagePosition
from crosstune.links.fetch import remove_unsendable
from crosstune.names import WHITESPACE, WHITESPACE_RUN, tidy_names
from crosstune.vocabulary import (
    ACCIDENTAL_KEYS,
    LIMITS,
    MAX_MODES,
    MAX_NAMES,
    TUNING_LENGTH,
    VIOLIN_TUNINGS,
    Mode,
    TuneStatus,
)

_NOTE_VALUE_LENGTH = 100

_MODE_WORDS = {
    "major": Mode.MAJOR,
    "maj": Mode.MAJOR,
    "minor": Mode.MINOR,
    "min": Mode.MINOR,
    "m": Mode.MINOR,
    "mixolydian": Mode.MIXOLYDIAN,
    "mixo": Mode.MIXOLYDIAN,
    "mix": Mode.MIXOLYDIAN,
    "dorian": Mode.DORIAN,
    "dor": Mode.DORIAN,
    "modal": Mode.MODAL,
}
# A key as a heading in a list can hold it: `Bb`, `B flat`, `Em`, or `A dorian`. ASCII, because
# without it a long s matches `s` and a dotless i matches `i`, and neither is in the tables.
_KEY = re.compile(
    rf"(?P<letter>[A-G])(?:(?P<sign>[#♯b♭])|(?:[{WHITESPACE}]+|-)(?P<sign_word>sharp|flat))?"
    r"(?:(?P<short_mode>maj|min|m)"
    rf"|(?:[{WHITESPACE}]+|-)"
    r"(?P<mode>major|maj|minor|min|mixolydian|mixo|mix|dorian|dor|modal))?",
    re.IGNORECASE | re.ASCII,
)
_SIGNS = {"#": "#", "♯": "#", "sharp": "#", "b": "b", "♭": "b", "flat": "b"}

# The tunings the clients suggest, with the names of each. The clients match a tuning to an
# instrument by these letters.
_TUNING_NAMES = {
    # Each violin tuning is published as its name and then its letters, as in `Cross A (AEAE)`.
    **{
        letters.removesuffix(")"): (name,)
        for name, _, letters in (tuning.partition(" (") for tuning in VIOLIN_TUNINGS)
    },
    # `Irish` is a name that the published list does not hold.
    "GDAE": ("Standard", "Irish"),
    "gDGBD": ("Open G",),
    "gCGBD": ("Standard C",),
    "gCGCD": ("Double C",),
    "gDGCD": ("Sawmill",),
    "aDADE": ("Double D",),
    "CGDA": ("Standard",),
    "EADGBE": ("Standard",),
    "DADGAD": (),
    "DADGBE": ("Drop D",),
    "DADF#AD": ("Open D",),
    "DGDGBD": ("Open G",),
    "GDAD": (),
    "ADAD": (),
}
# Each names more than one tuning, or can mean something else, so it needs the letters too.
_UNCLEAR_TUNING_NAMES = frozenset({"Standard", "Irish", "Open G"})
# Their case tells them from words, such as `Dad`.
_THREE_STRING_TUNINGS = frozenset({"DAd", "DAA", "DAG", "DAC"})
_BRACKETS = re.compile(r"[()\[\]]")
_LETTER_GAPS = re.compile(r"[ -]+")
_LETTERS_BY_LOWERCASE = {letters.lower(): letters for letters in _TUNING_NAMES}
_LETTERS_BY_NAME = {
    name.lower(): letters
    for letters, names in _TUNING_NAMES.items()
    for name in names
    if name not in _UNCLEAR_TUNING_NAMES
}


def check_found(raw: TextTune) -> FoundTune | None:
    """Turn a tune as Claude read it into one that keeps to every limit and list of values.

    A value that cannot be used is left out and named in `not_imported`, so the person sees
    what the page said. The title is only trimmed and then cut at its limit, by the rules in
    `fixtures/import` that the clients follow too.

    Args:
        raw: The tune from Claude's answer.

    Returns:
        FoundTune | None: The checked tune, or None when it has no title.
    """
    raw = _without_unsendable(raw)
    title = raw.title.strip(WHITESPACE)[: LIMITS["tunes"]["title"]]
    if not title:
        return None
    not_imported: list[str] = []
    key, modes = _checked_key_and_modes(raw, not_imported=not_imported)
    tuning = _short_text(raw.tuning, "Tuning", limit=TUNING_LENGTH, not_imported=not_imported)
    return FoundTune(
        title=title,
        key=key,
        modes=modes,
        tuning=_tuning_letters(tuning) if tuning else None,
        status=_checked_status(raw.status, not_imported=not_imported),
        genre=_short_text(
            raw.genre, "Genre", limit=LIMITS["tunes"]["genre"], not_imported=not_imported
        ),
        tune_type=_short_text(
            raw.tune_type, "Type", limit=LIMITS["tunes"]["tune_type"], not_imported=not_imported
        ),
        learned_from_names=_checked_names(raw.learned_from, not_imported=not_imported),
        performer=None,
        url=None,
        hard_to_read=raw.hard_to_read,
        position=_position(raw),
        not_imported=not_imported,
    )


def _without_unsendable(raw: TextTune) -> TextTune:
    texts = {name: remove_unsendable(value) for name, value in raw if isinstance(value, str)}
    modes = [remove_unsendable(mode) for mode in raw.modes]
    return raw.model_copy(update={**texts, "modes": modes})


def _note(label: str, text: str) -> str:
    text = WHITESPACE_RUN.sub(" ", text.strip(WHITESPACE))
    if len(text) > _NOTE_VALUE_LENGTH:
        text = text[: _NOTE_VALUE_LENGTH - 1] + "…"
    return f"{label} {text}"


def _short_text(text: str | None, label: str, *, limit: int, not_imported: list[str]) -> str | None:
    text = (text or "").strip(WHITESPACE)
    if len(text) > limit:
        not_imported.append(_note(label, text))
        return None
    return text or None


def _checked_key_and_modes(
    raw: TextTune, *, not_imported: list[str]
) -> tuple[str | None, list[Mode]]:
    """Read the key and the modes. Modes given on their own win over one written in the key."""
    modes: list[Mode] = []
    mode_notes: list[str] = []
    for text in raw.modes:
        word = text.strip(WHITESPACE).lower()
        if word in Mode and len(modes) < MAX_MODES:
            modes.append(Mode(word))
        elif word:
            mode_notes.append(_note("Mode", text))

    key = None
    key_text = (raw.key or "").strip(WHITESPACE)
    if key_text:
        key, key_mode = parsed_key(key_text)
        if key_mode and not modes:
            modes = [key_mode]
        if key is None or (key_mode and modes != [key_mode]):
            not_imported.append(_note("Key", key_text))
    not_imported.extend(mode_notes)
    return key, modes


def parsed_key(text: str) -> tuple[str | None, Mode | None]:
    """Read a whole text as a key and its mode, such as `Bb`, `B flat`, or `A dorian`.

    Returns:
        tuple[str | None, Mode | None]: The key as the clients spell it, and the mode written
            with it. No key when the text is anything else.
    """
    match = _KEY.fullmatch(text)
    if match is None:
        return None, None
    sign = match["sign"] or match["sign_word"]
    key = match["letter"].upper() + (_SIGNS[sign.lower()] if sign else "")
    if sign and key not in ACCIDENTAL_KEYS:
        return None, None
    mode = match["short_mode"] or match["mode"]
    return key, _MODE_WORDS[mode.lower()] if mode else None


def _tuning_letters(text: str) -> str:
    """Return a tuning the clients suggest as its letters, and any other text as written.

    The letters can have spaces and hyphens between them. A name cannot, so `Doubled` is not
    `Double D`.
    """
    words = WHITESPACE_RUN.sub(" ", _BRACKETS.sub(" ", text)).strip(" ")
    compact = _compact_letters(words)
    if compact in _THREE_STRING_TUNINGS:
        return compact
    if letters := _LETTERS_BY_LOWERCASE.get(compact.lower()):
        return letters
    lowered = words.lower()
    if letters := _LETTERS_BY_NAME.get(lowered):
        return letters
    for letters, names in _TUNING_NAMES.items():
        for name in names:
            after_name = lowered.removeprefix(f"{name.lower()} ")
            if after_name != lowered and _compact_letters(after_name) == letters.lower():
                return letters
    return text


def _compact_letters(text: str) -> str:
    return _LETTER_GAPS.sub("", text).replace("♯", "#")


def _checked_status(text: str | None, *, not_imported: list[str]) -> TuneStatus | None:
    text = (text or "").strip(WHITESPACE)
    if text.lower() in TuneStatus:
        return TuneStatus(text.lower())
    if text:
        not_imported.append(_note("Status", text))
    return None


def _checked_names(text: str | None, *, not_imported: list[str]) -> list[str]:
    names: list[str] = []
    for name in tidy_names([text or ""]):
        if len(name) <= LIMITS["user_tunes"]["learned_from_names"] and len(names) < MAX_NAMES:
            names.append(name)
        else:
            not_imported.append(_note("Learned From", name))
    return names


def _position(raw: TextTune) -> PagePosition | None:
    """Return where the tune is on the page, or None when the edges make no box inside it."""
    if not isinstance(raw, PhotoTune):
        return None
    left, top, right, bottom = raw.left, raw.top, raw.right, raw.bottom
    if left is None or top is None or right is None or bottom is None:
        return None
    if not (0 <= left < right <= 1 and 0 <= top < bottom <= 1):
        return None
    return PagePosition(left=left, top=top, right=right, bottom=bottom)
