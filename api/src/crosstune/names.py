"""The one rule for lists of names: split, tidy, join, and compare.

The web client and the Apple app apply the same rule, pinned by `fixtures/names` and
`fixtures/text`. A stored name never holds a comma, a semicolon, or a line break.
"""

import re
import unicodedata
from collections.abc import Iterable, Sequence

# The characters JavaScript's `trim()` and `\s` treat as whitespace. Python's own set differs at
# the edges (U+0085 and U+001C to U+001F count there, U+FEFF does not).
_WHITESPACE = (
    "\t\n\u000b\u000c\r \u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008"
    "\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff"
)
_WHITESPACE_RUN = re.compile(f"[{_WHITESPACE}]+")
_NAME_BREAK = re.compile(r"[,;\r\n]")
# A joining word splits only with whitespace on both sides, so "Anderson" and "AC/DC" stay whole.
# The lookahead leaves the trailing whitespace for the next match, so "Ada & & Ben" splits twice.
_NAME_JOINER = re.compile(f"[{_WHITESPACE}]+(?:and|&|\\+|/)(?=[{_WHITESPACE}])", re.IGNORECASE)
_JOINER_TEXT = ", "


def fold_text(value: str) -> str:
    """Return the key two values share when they differ only in case, accents, or outer spaces.

    Call it to decide that two names are the same.

    Args:
        value: The text to fold.

    Returns:
        The folded key. Empty when the value holds only whitespace or combining marks.
    """
    decomposed = unicodedata.normalize("NFD", value.strip(_WHITESPACE))
    unmarked = "".join(char for char in decomposed if unicodedata.category(char) != "Mn")
    return unmarked.lower().replace("\u03c2", "\u03c3")


def tidy_names(names: Iterable[str]) -> list[str]:
    """Return the names split at breaks, trimmed, collapsed, and without blanks or repeats.

    Call it on every list a client or an import supplies before it is stored.

    Args:
        names: Entries that may each hold several names.

    Returns:
        The names in order, the first spelling kept when two fold the same.
    """
    seen: set[str] = set()
    tidied: list[str] = []
    for entry in names:
        for part in _NAME_BREAK.split(entry):
            name = _WHITESPACE_RUN.sub(" ", part.strip(_WHITESPACE))
            key = fold_text(name)
            if key and key not in seen:
                seen.add(key)
                tidied.append(name)
    return tidied


def split_name_text(text: str | None) -> list[str]:
    """Return the names in free text, also breaking at `and`, `&`, `+`, and `/`.

    Call it for text written before lists existed. A name typed in an editor goes through
    `tidy_names` alone.

    Args:
        text: Free text such as "Gus & Hal, Ivy". None counts as no text.

    Returns:
        The tidied names in the order written.
    """
    if not text:
        return []
    pieces = [
        piece for part in _NAME_BREAK.split(text) for piece in _NAME_JOINER.split(f" {part} ")
    ]
    return tidy_names(pieces)


def names_text(names: Sequence[str], limit: int) -> str | None:
    """Return the names joined with a comma, stopping before the first that passes the limit.

    Call it to fill a text column that older clients read.

    Args:
        names: The names in order.
        limit: The longest text the column holds.

    Returns:
        The joined text, or None when no name fits.
    """
    text = ""
    for name in names:
        joined = f"{text}{_JOINER_TEXT}{name}" if text else name
        if len(joined) > limit:
            break
        text = joined
    return text or None
