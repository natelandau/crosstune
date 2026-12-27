"""What the import routes take and answer."""

from __future__ import annotations

import base64
from datetime import date
from typing import Annotated

from pydantic import BaseModel, Field, field_validator, model_validator

from crosstune.vocabulary import (
    IMPORT_IMAGE_MAX_BYTES,
    IMPORT_TEXT_MAX_BYTES,
    LIMITS,
    MAX_MODES,
    MAX_NAMES,
    PLAYLIST_POSITION_PATTERN,
    TUNING_LENGTH,
    ImportReadKind,
    Mode,
    TuneStatus,
)

__all__ = [
    "AllowanceUpdate",
    "FoundTune",
    "ImportReadKind",
    "PagePosition",
    "PlaylistRequest",
    "PlaylistResponse",
    "ReadAllowance",
    "ReadRequest",
    "ReadResponse",
]

_TUNE = LIMITS["tunes"]
_JPEG_START = b"\xff\xd8\xff"
_IMAGE_MAX_BASE64 = 4 * ((IMPORT_IMAGE_MAX_BYTES + 2) // 3)
# The most the column that counts a user's reads holds.
_MAX_COUNT = 2**31 - 1


class PagePosition(BaseModel):
    """Where a tune is written on a photo, each edge as a share of the page."""

    left: float = Field(ge=0, le=1)
    top: float = Field(ge=0, le=1)
    right: float = Field(ge=0, le=1)
    bottom: float = Field(ge=0, le=1)


class FoundTune(BaseModel):
    """A tune found in a photo, a text, or a playlist, for the person to check."""

    title: str = Field(min_length=1, max_length=_TUNE["title"])
    key: str | None = Field(max_length=_TUNE["key"])
    modes: list[Mode] = Field(max_length=MAX_MODES)
    tuning: str | None = Field(max_length=TUNING_LENGTH)
    status: TuneStatus | None
    genre: str | None = Field(max_length=_TUNE["genre"])
    tune_type: str | None = Field(max_length=_TUNE["tune_type"])
    learned_from_names: list[
        Annotated[str, Field(max_length=LIMITS["user_tunes"]["learned_from_names"])]
    ] = Field(max_length=MAX_NAMES)
    performer: str | None = Field(max_length=LIMITS["recordings"]["players"])
    url: str | None = Field(max_length=LIMITS["recording_links"]["url"])
    hard_to_read: bool
    position: PagePosition | None
    not_imported: list[str] = Field(
        description="Values that were written but could not be used, such as `Key H`."
    )


class ReadRequest(BaseModel):
    """One photo page or one pasted text to read. Exactly one of the two."""

    image_base64: str | None = Field(
        default=None,
        min_length=1,
        max_length=_IMAGE_MAX_BASE64,
        description=f"A JPEG of at most {IMPORT_IMAGE_MAX_BYTES} bytes, in base64.",
    )
    text: str | None = Field(
        default=None,
        min_length=1,
        max_length=IMPORT_TEXT_MAX_BYTES,
        description=f"At most {IMPORT_TEXT_MAX_BYTES} bytes in UTF-8.",
    )

    # No message here may quote the value: it is the person's own photo or list.
    @field_validator("image_base64")
    @classmethod
    def _jpeg(cls, value: str | None) -> str | None:
        if value is None:
            return value
        data = base64.b64decode(value, validate=True)
        if len(data) > IMPORT_IMAGE_MAX_BYTES:
            msg = f"the image is over {IMPORT_IMAGE_MAX_BYTES} bytes"
            raise ValueError(msg)
        if not data.startswith(_JPEG_START):
            msg = "the image is not a JPEG"
            raise ValueError(msg)
        return value

    @field_validator("text")
    @classmethod
    def _short_enough(cls, value: str | None) -> str | None:
        if value is not None and len(value.encode()) > IMPORT_TEXT_MAX_BYTES:
            msg = f"the text is over {IMPORT_TEXT_MAX_BYTES} bytes"
            raise ValueError(msg)
        return value

    @model_validator(mode="after")
    def _one_input(self) -> ReadRequest:
        if (self.image_base64 is None) == (self.text is None):
            msg = "send exactly one of image_base64 and text"
            raise ValueError(msg)
        return self


class ReadAllowance(BaseModel):
    """The AI reads a caller has used and may use. A null limit means Premium."""

    used: int = Field(ge=0, description="Photo pages and texts together, ever.")
    limit: int | None = Field(ge=0)
    photo_pages_this_month: int = Field(ge=0)
    photo_pages_per_month: int | None = Field(
        ge=0,
        description=(
            "Null on the free plan with an account. Without an account the API cannot see "
            "the plan, so both limits are given and the device applies the one that fits."
        ),
    )
    month_resets_on: date | None


class AllowanceUpdate(BaseModel):
    """The count of reads a device made before its person signed in."""

    used: int = Field(ge=0, le=_MAX_COUNT)


class ReadResponse(BaseModel):
    """The tunes one read found, and the allowance after it."""

    tunes: list[FoundTune]
    allowance: ReadAllowance


class PlaylistRequest(BaseModel):
    """A playlist link, and where in it to start."""

    url: str = Field(min_length=1, max_length=LIMITS["recording_links"]["url"])
    position: str | None = Field(
        default=None,
        pattern=PLAYLIST_POSITION_PATTERN,
        description="The `next_position` of the last answer. Absent for the first part.",
    )


class PlaylistResponse(BaseModel):
    """Part of a playlist. A null `next_position` means this is the last part."""

    name: str | None = Field(
        description=(
            "The playlist's name on the first part, and null when the request had a "
            "`position`. Keep the name from the first part."
        )
    )
    tracks: list[FoundTune]
    next_position: str | None
