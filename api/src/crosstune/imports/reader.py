"""Reading a photo or a text of tunes with Claude.

The photo, the text, and the tunes in them are the person's own. None of them may reach a log,
an error report, or an exception message.
"""

from __future__ import annotations

import asyncio
import base64
import logging
import re
import time
from typing import TYPE_CHECKING, Protocol

import anthropic
import httpx2
from pydantic import ValidationError

from crosstune.imports.prompt import (
    PHOTO_REQUEST,
    PHOTO_SYSTEM,
    TEXT_SYSTEM,
    PhotoAnswer,
    PhotoTune,
    TextAnswer,
    TextTune,
    text_request,
)
from crosstune.imports.schemas import FoundTune, PagePosition
from crosstune.names import tidy_names
from crosstune.vocabulary import (
    ACCIDENTAL_KEYS,
    LIMITS,
    MAX_MODES,
    MAX_NAMES,
    TUNING_LENGTH,
    ImportReadFailure,
    Mode,
    TuneStatus,
)

if TYPE_CHECKING:
    from anthropic.types import ImageBlockParam, Message, TextBlockParam

    from crosstune.config import ModelEffort, Settings

log = logging.getLogger(__name__)

# Thinking counts toward it too. The longest page tested stays far below it.
_MAX_TOKENS = 32_000
_NOTE_VALUE_LENGTH = 100
# The key, the account, or the request is wrong. Waiting does not help: someone must fix it.
_SETUP_ERROR_STATUSES = frozenset({400, 401, 402, 403, 404, 413})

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
# A key as a heading in a list can hold it: `Bb`, `B flat`, `Em`, or `A dorian`.
_KEY = re.compile(
    r"(?P<letter>[A-G])(?:(?P<sign>[#♯b♭])|(?:\s+|-)(?P<sign_word>sharp|flat))?"
    r"(?:(?P<short_mode>maj|min|m)"
    r"|(?:\s+|-)(?P<mode>major|maj|minor|min|mixolydian|mixo|mix|dorian|dor|modal))?",
    re.IGNORECASE,
)
_SIGNS = {"#": "#", "♯": "#", "sharp": "#", "b": "b", "♭": "b", "flat": "b"}

# The tunings the clients suggest, with the names of each. The clients match a tuning to an
# instrument by these letters.
_TUNING_NAMES = {
    "GDAE": ("Standard", "Irish"),
    "AEAE": ("Cross A",),
    "GDGD": ("Cross G",),
    "ADAE": ("High Bass",),
    "AEAC#": ("Calico",),
    "DDAD": ("Dead Man",),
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
_TUNING_MARKS = re.compile(r"[\s()\[\]-]+")


def _compact_tuning(text: str) -> str:
    return _TUNING_MARKS.sub("", text).replace("♯", "#")


_TUNING_LETTERS = {
    _compact_tuning(form).lower(): letters
    for letters, names in _TUNING_NAMES.items()
    for form in (
        letters,
        *(f"{name} {letters}" for name in names),
        *(name for name in names if name not in _UNCLEAR_TUNING_NAMES),
    )
}


class ReadFailedError(Exception):
    """Claude gave no tunes that can be used. `reason` says why.

    `TIMED_OUT` and `UNAVAILABLE` mean that Claude gave no answer at all. `http_status` is the
    status of an error from the Claude API, and None for any other failure.
    """

    def __init__(self, reason: ImportReadFailure, *, http_status: int | None = None) -> None:
        super().__init__(f"Claude gave no usable answer: {reason}")
        self.reason = reason
        self.http_status = http_status


class TuneReader(Protocol):
    """What the import routes need to read a list, held on `app.state` so tests can fake it."""

    async def read_photo(self, jpeg: bytes) -> list[FoundTune]:
        """Read the tunes on one photo of a page.

        Raises:
            ReadFailedError: Claude gave no usable answer.
        """
        ...

    async def read_text(self, text: str) -> list[FoundTune]:
        """Read the tunes in one pasted text.

        Raises:
            ReadFailedError: Claude gave no usable answer.
        """
        ...


class ClaudeTuneReader:
    """Reads photos and texts through the Claude API, each kind with its own model."""

    def __init__(
        self, settings: Settings, *, http_client: httpx2.AsyncClient | None = None
    ) -> None:
        # At DEBUG the SDK logs whole requests, and so the photo or the text. Set here, after
        # the import, because ANTHROPIC_LOG sets the level when the SDK is imported.
        logging.getLogger("anthropic").setLevel(logging.INFO)
        self._settings = settings
        self._client = anthropic.AsyncAnthropic(
            api_key=settings.anthropic_api_key.get_secret_value(),
            max_retries=0,
            http_client=http_client,
            # An environment variable can otherwise make the SDK's spans carry the content.
            open_telemetry=False,
        )

    async def aclose(self) -> None:
        """Release the connections to the Claude API."""
        await self._client.close()

    async def read_photo(self, jpeg: bytes) -> list[FoundTune]:
        """Read the tunes on one photo of a page, each with its position.

        Args:
            jpeg: The page as a JPEG, upright, since positions are read off it as it is.

        Returns:
            list[FoundTune]: The tunes in page order. Empty when the page has none.

        Raises:
            ReadFailedError: Claude gave no usable answer.
        """
        return await self._read(
            model=self._settings.import_photo_model,
            effort=self._settings.import_photo_effort,
            system=PHOTO_SYSTEM,
            content=[
                {
                    "type": "image",
                    "source": {
                        "type": "base64",
                        "media_type": "image/jpeg",
                        "data": base64.b64encode(jpeg).decode("ascii"),
                    },
                },
                {"type": "text", "text": PHOTO_REQUEST},
            ],
            answer_type=PhotoAnswer,
        )

    async def read_text(self, text: str) -> list[FoundTune]:
        """Read the tunes in one pasted text.

        Args:
            text: The text as the person pasted it.

        Returns:
            list[FoundTune]: The tunes in the order of the text. Empty when it names none.

        Raises:
            ReadFailedError: Claude gave no usable answer.
        """
        return await self._read(
            model=self._settings.import_text_model,
            effort=self._settings.import_text_effort,
            system=TEXT_SYSTEM,
            content=[{"type": "text", "text": text_request(text)}],
            answer_type=TextAnswer,
        )

    async def _read(
        self,
        *,
        model: str,
        effort: ModelEffort,
        system: str,
        content: list[ImageBlockParam | TextBlockParam],
        answer_type: type[PhotoAnswer | TextAnswer],
    ) -> list[FoundTune]:
        started = time.perf_counter()
        message: Message | None = None
        tunes: list[FoundTune] = []
        http_status: int | None = None
        try:
            message = await self._ask(
                model=model,
                effort=effort,
                system=system,
                content=content,
                answer_type=answer_type,
            )
            tunes = _found_tunes(message, answer_type=answer_type)
        except ReadFailedError as error:
            http_status = error.http_status
            raise
        finally:
            # An ERROR record is what Sentry reports. No exc_info: the frames hold the list.
            log.log(
                logging.ERROR if http_status in _SETUP_ERROR_STATUSES else logging.INFO,
                "import read by Claude",
                extra={
                    "model": model,
                    "duration_ms": round((time.perf_counter() - started) * 1000),
                    "input_tokens": message.usage.input_tokens if message else None,
                    "output_tokens": message.usage.output_tokens if message else None,
                    "stop_reason": message.stop_reason if message else None,
                    "http_status": http_status,
                    "tunes": len(tunes),
                },
            )
        return tunes

    async def _ask(
        self,
        *,
        model: str,
        effort: ModelEffort,
        system: str,
        content: list[ImageBlockParam | TextBlockParam],
        answer_type: type[PhotoAnswer | TextAnswer],
    ) -> Message:
        try:
            # The SDK's own timeout limits each wait for data, never the whole answer.
            async with (
                asyncio.timeout(self._settings.import_read_timeout_seconds),
                self._client.messages.stream(
                    model=model,
                    max_tokens=_MAX_TOKENS,
                    system=system,
                    output_config={
                        "effort": effort,
                        "format": {
                            "type": "json_schema",
                            "schema": anthropic.transform_schema(answer_type),
                        },
                    },
                    messages=[{"role": "user", "content": content}],
                ) as stream,
            ):
                return await stream.get_final_message()
        # `from None` throughout: the SDK's errors hold the request and quote the answer.
        except (TimeoutError, anthropic.APITimeoutError):
            raise ReadFailedError(ImportReadFailure.TIMED_OUT) from None
        except anthropic.APIStatusError as error:
            raise ReadFailedError(
                ImportReadFailure.UNAVAILABLE, http_status=error.status_code
            ) from None
        # The SDK lets a broken stream through as a ValueError, and one that ends before the
        # message starts as an AssertionError.
        except (anthropic.APIError, httpx2.TransportError, ValueError, AssertionError):
            raise ReadFailedError(ImportReadFailure.UNAVAILABLE) from None


def make_tune_reader(settings: Settings) -> ClaudeTuneReader | None:
    """Build the reader, or None when no key is set, so AI reading reports as unavailable.

    The caller closes the reader with `aclose`.

    Args:
        settings: Holds the key, and the model and effort for each kind.

    Returns:
        ClaudeTuneReader | None: The reader, or None with no key.
    """
    if not settings.anthropic_api_key.get_secret_value():
        return None
    return ClaudeTuneReader(settings)


def _found_tunes(
    message: Message, *, answer_type: type[PhotoAnswer | TextAnswer]
) -> list[FoundTune]:
    if message.stop_reason is None:
        # The stream ended before the answer did.
        raise ReadFailedError(ImportReadFailure.UNAVAILABLE)
    if message.stop_reason == "refusal":
        raise ReadFailedError(ImportReadFailure.REFUSED)
    if message.stop_reason != "end_turn":
        raise ReadFailedError(ImportReadFailure.UNREADABLE)
    text = "".join(block.text for block in message.content if block.type == "text")
    try:
        answer = answer_type.model_validate_json(text)
    except ValidationError:
        # Its message quotes the answer.
        raise ReadFailedError(ImportReadFailure.UNREADABLE) from None
    return [found for raw in answer.tunes if (found := check_found(raw)) is not None]


def check_found(raw: TextTune) -> FoundTune | None:
    """Turn a tune as Claude read it into one that keeps to every limit and list of values.

    A value that cannot be used is left out and named in `not_imported`, so the person sees
    what the page said. The title is only trimmed, and cut at its limit.

    Args:
        raw: The tune from Claude's answer.

    Returns:
        FoundTune | None: The checked tune, or None when it has no title.
    """
    title = raw.title.strip()[: LIMITS["tunes"]["title"]].rstrip()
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


def _note(label: str, text: str) -> str:
    value = " ".join(text.split())
    if len(value) > _NOTE_VALUE_LENGTH:
        value = value[: _NOTE_VALUE_LENGTH - 1] + "…"
    return f"{label} {value}"


def _short_text(text: str | None, label: str, *, limit: int, not_imported: list[str]) -> str | None:
    text = (text or "").strip()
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
        word = text.strip().lower()
        if word in Mode and len(modes) < MAX_MODES:
            modes.append(Mode(word))
        elif word:
            mode_notes.append(_note("Mode", text))

    key = None
    key_text = (raw.key or "").strip()
    if key_text:
        key, key_mode = _parsed_key(key_text)
        if key_mode and not modes:
            modes = [key_mode]
        if key is None or (key_mode and modes != [key_mode]):
            not_imported.append(_note("Key", key_text))
    not_imported.extend(mode_notes)
    return key, modes


def _parsed_key(text: str) -> tuple[str | None, Mode | None]:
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
    """Return a tuning the clients suggest as its letters, and any other text as written."""
    compact = _compact_tuning(text)
    if compact in _THREE_STRING_TUNINGS:
        return compact
    return _TUNING_LETTERS.get(compact.lower(), text)


def _checked_status(text: str | None, *, not_imported: list[str]) -> TuneStatus | None:
    text = (text or "").strip()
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
