"""Reading a photo or a text of tunes with Claude.

The photo, the text, and the tunes in them are the person's own. None of them may reach a log,
an error report, or an exception message.
"""

from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass
from typing import TYPE_CHECKING, Protocol

import anthropic
import httpx2
from pydantic import ValidationError

from crosstune.error_reports import separate_issue
from crosstune.imports.found_values import check_found
from crosstune.imports.prompt import (
    PHOTO_REQUEST,
    PHOTO_SYSTEM,
    TEXT_PART_SYSTEM,
    TEXT_SYSTEM,
    PhotoAnswer,
    TextAnswer,
    text_request,
)
from crosstune.imports.text_links import add_links
from crosstune.imports.text_parts import split_text
from crosstune.reportable import reportable
from crosstune.vocabulary import ImportReadFailure

if TYPE_CHECKING:
    from collections.abc import Iterable

    from anthropic.types import ImageBlockParam, Message, TextBlockParam

    from crosstune.config import ModelEffort, Settings
    from crosstune.imports.schemas import FoundTune

log = logging.getLogger(__name__)

# Thinking counts toward it too. The longest page tested stays far below it.
_MAX_TOKENS = 32_000
# How many parts of one text are read at once, so one long text does not use up the rate limit
# of the Claude API for everyone.
_PARTS_AT_ONCE = 6
# Waiting does not help. The key, the account, or the request must be fixed, except that a photo
# Claude cannot open gives a 400 too, and one that is too large a 413.
_SETUP_ERROR_STATUSES = frozenset({400, 401, 402, 403, 404, 413})


@reportable
@dataclass(frozen=True, slots=True)
class _ReadSettings:
    """How Claude reads one kind of input. It holds nothing of the person's."""

    model: str
    effort: ModelEffort
    answer_type: type[PhotoAnswer | TextAnswer]


@dataclass(frozen=True, slots=True)
class _Request:
    """One request to Claude: its instructions, and the photo or text to read.

    `text` is the part of the pasted text that it holds, which gives the tunes their links. It is
    empty for a photo.
    """

    system: str
    content: list[ImageBlockParam | TextBlockParam]
    text: str = ""


class ReadFailedError(Exception):
    """Claude gave no tunes that can be used. `reason` says why.

    `TIMED_OUT` and `UNAVAILABLE` mean that Claude gave no answer at all. `http_status` is the
    status of an error from the Claude API, and None for any other failure. `error_type` is the
    class name of the exception behind the failure, if there was one. Never the exception
    itself, which can hold the list.
    """

    def __init__(
        self,
        reason: ImportReadFailure,
        *,
        http_status: int | None = None,
        error_type: str | None = None,
    ) -> None:
        super().__init__(f"Claude gave no usable answer: {reason}")
        self.reason = reason
        self.http_status = http_status
        self.error_type = error_type


class TuneReader(Protocol):
    """What the import routes need to read a list, held on `app.state` so tests can fake it."""

    async def read_photo(self, jpeg_base64: str) -> list[FoundTune]:
        """Read the tunes on one photo of a page, a JPEG in base64.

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

    async def read_photo(self, jpeg_base64: str) -> list[FoundTune]:
        """Read the tunes on one photo of a page, each with its position.

        Args:
            jpeg_base64: The page as a JPEG in base64, upright, since positions are read off it
                as it is.

        Returns:
            list[FoundTune]: The tunes in page order. Empty when the page has none.

        Raises:
            ReadFailedError: Claude gave no usable answer.
        """
        return await self._read(
            read_settings=_ReadSettings(
                model=self._settings.import_photo_model,
                effort=self._settings.import_photo_effort,
                answer_type=PhotoAnswer,
            ),
            requests=[
                _Request(
                    system=PHOTO_SYSTEM,
                    content=[
                        {
                            "type": "image",
                            "source": {
                                "type": "base64",
                                "media_type": "image/jpeg",
                                "data": jpeg_base64,
                            },
                        },
                        {"type": "text", "text": PHOTO_REQUEST},
                    ],
                )
            ],
        )

    async def read_text(self, text: str) -> list[FoundTune]:
        """Read the tunes in one pasted text, a long one in parts at the same time.

        Args:
            text: The text as the person pasted it.

        Returns:
            list[FoundTune]: The tunes in the order of the text. Empty when it names none.

        Raises:
            ReadFailedError: Claude gave no usable answer.
        """
        return await self._read(
            read_settings=_ReadSettings(
                model=self._settings.import_text_model,
                effort=self._settings.import_text_effort,
                answer_type=TextAnswer,
            ),
            requests=[
                _Request(
                    system=TEXT_PART_SYSTEM if part.headings else TEXT_SYSTEM,
                    content=[{"type": "text", "text": text_request(part.text, part.headings)}],
                    text=part.text,
                )
                for part in split_text(text)
            ],
        )

    async def _read(
        self, *, read_settings: _ReadSettings, requests: list[_Request]
    ) -> list[FoundTune]:
        """Send every request as one read, and join the tunes in the order of the requests."""
        started = time.perf_counter()
        # Filled as they arrive, so the log of a failed read has the tokens of the answers that
        # came. Those of a request that was cancelled are not known, and it can cost money too.
        messages: list[Message] = []
        tunes: list[FoundTune] = []
        http_status: int | None = None
        error_type: str | None = None
        try:
            tunes = await self._read_all(
                read_settings=read_settings, requests=requests, messages=messages
            )
        except ReadFailedError as error:
            http_status = error.http_status
            error_type = error.error_type
            raise
        except BaseException as error:
            error_type = type(error).__name__
            raise
        finally:
            facts = {
                "model": read_settings.model,
                "duration_ms": round((time.perf_counter() - started) * 1000),
                "input_tokens": _total(message.usage.input_tokens for message in messages),
                "output_tokens": _total(message.usage.output_tokens for message in messages),
                "stop_reason": _stop_reason(messages),
                "http_status": http_status,
                "error_type": error_type,
                "tunes": len(tunes),
                "part_count": len(requests),
            }
            if http_status in _SETUP_ERROR_STATUSES:
                # Sentry reports an ERROR record. An issue for each status, so a photo that
                # Claude cannot open never hides a refused key. No exc_info: the frames hold
                # the list.
                with separate_issue("import-read", str(http_status)):
                    log.error("import read by Claude", extra=facts)
            else:
                log.info("import read by Claude", extra=facts)
        return tunes

    async def _read_all(
        self, *, read_settings: _ReadSettings, requests: list[_Request], messages: list[Message]
    ) -> list[FoundTune]:
        turns = asyncio.Semaphore(_PARTS_AT_ONCE)

        async def read_one(request: _Request) -> list[FoundTune]:
            async with turns:
                message = await self._ask(read_settings=read_settings, request=request)
            messages.append(message)
            return add_links(
                _found_tunes(message, answer_type=read_settings.answer_type), request.text
            )

        failure: BaseException
        try:
            # The SDK's own timeout limits each wait for data, never the whole answer.
            async with asyncio.timeout(self._settings.import_read_timeout_seconds):
                if len(requests) == 1:
                    return await read_one(requests[0])
                async with asyncio.TaskGroup() as group:
                    reads = [group.create_task(read_one(request)) for request in requests]
            return [tune for read in reads for tune in read.result()]
        except TimeoutError as error:
            failure = ReadFailedError(ImportReadFailure.TIMED_OUT, error_type=type(error).__name__)
        except BaseExceptionGroup as failures:
            # In the order that they failed. The group cancelled every other request.
            failure = failures.exceptions[0]
        # Outside the handlers, so it holds no reference to the group or the timeout.
        raise failure

    async def _ask(self, *, read_settings: _ReadSettings, request: _Request) -> Message:
        try:
            async with self._client.messages.stream(
                model=read_settings.model,
                max_tokens=_MAX_TOKENS,
                system=request.system,
                output_config={
                    "effort": read_settings.effort,
                    "format": {
                        "type": "json_schema",
                        "schema": anthropic.transform_schema(read_settings.answer_type),
                    },
                },
                messages=[{"role": "user", "content": request.content}],
            ) as stream:
                return await stream.get_final_message()
        # `from None` throughout: the SDK's errors hold the request and quote the answer.
        except anthropic.APITimeoutError as error:
            raise ReadFailedError(
                ImportReadFailure.TIMED_OUT, error_type=type(error).__name__
            ) from None
        except anthropic.APIStatusError as error:
            raise ReadFailedError(
                ImportReadFailure.UNAVAILABLE,
                http_status=error.status_code,
                error_type=type(error).__name__,
            ) from None
        # The SDK lets a broken stream through as a ValueError, and one that ends before the
        # message starts as an AssertionError.
        except (anthropic.APIError, httpx2.RequestError, ValueError, AssertionError) as error:
            raise ReadFailedError(
                ImportReadFailure.UNAVAILABLE, error_type=type(error).__name__
            ) from None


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


def _total(counts: Iterable[int]) -> int | None:
    """Add up the tokens of every answer, or None when there was no answer."""
    added = list(counts)
    return sum(added) if added else None


def _stop_reason(messages: list[Message]) -> str | None:
    """Return why the answers stopped: the first unusual reason, or else the usual one."""
    reasons = [message.stop_reason for message in messages]
    return next(
        (reason for reason in reasons if reason != "end_turn"), "end_turn" if reasons else None
    )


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
    except ValidationError as error:
        # Its message quotes the answer.
        raise ReadFailedError(
            ImportReadFailure.UNREADABLE, error_type=type(error).__name__
        ) from None
    return [found for raw in answer.tunes if (found := check_found(raw)) is not None]
