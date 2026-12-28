"""Push and pull envelope types."""

from __future__ import annotations

import uuid
from datetime import UTC, datetime
from typing import Annotated, Any, Literal

from pydantic import BaseModel, Field, JsonValue, field_validator

from crosstune.schemas.rows import (
    EntitlementRow,
    ListItemRow,
    ListRow,
    PlaceRow,
    PlayEventRow,
    PracticeSessionRow,
    RecordingLinkRow,
    RecordingLoopRow,
    RecordingRow,
    ScanRow,
    ScanViewRow,
    StatusChangeRow,
    TuneRow,
    UserSettingsRow,
    UserTuneRow,
)
from crosstune.vocabulary import TableName

Op = Literal["upsert", "delete"]
Status = Literal["applied", "stale", "invalid"]

MAX_CHANGES_PER_PUSH = 500
MAX_CASCADED_ROWS = 500


class RowRef(BaseModel):
    """A synced row named by its table and id."""

    table: TableName
    id: uuid.UUID


def _drop_default(schema: dict[str, JsonValue]) -> None:
    """Publish a field without its default, which the web generator would make required.

    A reader that gets no value for the field, such as a result from an older server or a
    change from an older client, takes the default, so the field stays optional in the
    generated types.
    """
    schema.pop("default", None)


class Change(BaseModel):
    """One client change. updated_at is the client's clock and decides last-write-wins.

    cascaded names the rows the client deleted locally because it deleted this row. The
    server sends each one still live again, since a device that guessed the cascade wrong
    would otherwise keep it deleted. None comes from a client that does not name them; a
    list, even an empty one, names every row the client deleted locally. A tune delete
    with a list unfiles each recording under the tune that the list leaves out, since the
    deleting device never saw it there. A list that holds the most refs allowed counts the
    same, so a recording cut from it is unfiled, not deleted. Every other row directly
    under the tune is deleted whatever the list names.
    """

    table: TableName
    op: Op
    id: uuid.UUID
    updated_at: datetime
    data: dict[str, Any] | None = None
    cascaded: list[RowRef] | None = Field(default=None, max_length=MAX_CASCADED_ROWS)
    resent: bool = Field(
        default=False,
        description="True when the client sends its copy again because a revived tune "
        "needs its rows back, not because the musician changed the row. A re-sent "
        "recording never brings back a recording that is deleted, and a re-sent user "
        "tune brings back only a user tune that its tune's delete removed.",
        json_schema_extra=_drop_default,
    )
    base_server_seq: int | None = Field(
        default=None,
        ge=0,
        description="The server_seq of the row the client last held when it made this "
        "change: 0 for a row the client created and never received, and None from a client "
        "that does not send it. A push clears a value a server job filled only when this "
        "is None or at least the stored row's server_seq, so a client that sends it saw "
        "the value it clears.",
        json_schema_extra=_drop_default,
    )

    @field_validator("updated_at")
    @classmethod
    def _assume_utc(cls, value: datetime) -> datetime:
        """Read a timestamp without a zone as UTC, so it compares with server time."""
        return value if value.tzinfo else value.replace(tzinfo=UTC)


class _ChangeResult(BaseModel):
    """What happened to one change. row carries the current server row for stale and applied."""

    id: uuid.UUID
    status: Status
    reason: str | None = None


class TuneChangeResult(_ChangeResult):
    """The outcome of one change to a tune."""

    table: Literal["tunes"]
    row: TuneRow | None = None
    revived: bool = Field(
        default=False,
        description="True when an applied upsert leaves the tune live while its rows are "
        "still deleted by the tune's delete: the upsert brought the tune back, or replays "
        "one that did. The client then sends its copies of the tune's rows again.",
        json_schema_extra=_drop_default,
    )


class UserTuneChangeResult(_ChangeResult):
    """The outcome of one change to a user tune."""

    table: Literal["user_tunes"]
    row: UserTuneRow | None = None
    revivable_tune_id: uuid.UUID | None = Field(
        default=None,
        description="On a stale result, the deleted tune this change is newer than. The "
        "client can bring the tune back by sending it again.",
    )


class ListChangeResult(_ChangeResult):
    """The outcome of one change to a list."""

    table: Literal["lists"]
    row: ListRow | None = None


class ListItemChangeResult(_ChangeResult):
    """The outcome of one change to a list item."""

    table: Literal["list_items"]
    row: ListItemRow | None = None


class RecordingLinkChangeResult(_ChangeResult):
    """The outcome of one change to a recording link."""

    table: Literal["recording_links"]
    row: RecordingLinkRow | None = None


class PlaceChangeResult(_ChangeResult):
    """The outcome of one change to a saved place."""

    table: Literal["places"]
    row: PlaceRow | None = None


class RecordingChangeResult(_ChangeResult):
    """The outcome of one change to a recording."""

    table: Literal["recordings"]
    row: RecordingRow | None = None


class ScanChangeResult(_ChangeResult):
    """The outcome of one change to a scan."""

    table: Literal["scans"]
    row: ScanRow | None = None


class RecordingLoopChangeResult(_ChangeResult):
    """The outcome of one change to a recording loop."""

    table: Literal["recording_loops"]
    row: RecordingLoopRow | None = None


class UserSettingsChangeResult(_ChangeResult):
    """The outcome of one change to a user's settings."""

    table: Literal["user_settings"]
    row: UserSettingsRow | None = None
    saw_latest_row: bool = Field(
        default=False,
        description="True when an upsert came from a client that held the latest settings: "
        "its base_server_seq covered the row stored before this change, or no row was "
        "stored. When this is not true, the row in this result can hold an answer from "
        "another device that this client never had, such as a refusal of AI. Do not send a "
        "yes that waits over such a refusal; ask the person again.",
        json_schema_extra=_drop_default,
    )


class PlayEventChangeResult(_ChangeResult):
    """The outcome of pushing one play."""

    table: Literal["play_events"]
    row: PlayEventRow | None = None


class PracticeSessionChangeResult(_ChangeResult):
    """The outcome of pushing one practice session."""

    table: Literal["practice_sessions"]
    row: PracticeSessionRow | None = None


class ScanViewChangeResult(_ChangeResult):
    """The outcome of pushing one scan view."""

    table: Literal["scan_views"]
    row: ScanViewRow | None = None


class EntitlementChangeResult(_ChangeResult):
    """The outcome of a change to the entitlements row, which a push never applies."""

    table: Literal["entitlements"]
    row: EntitlementRow | None = None


ChangeResult = Annotated[
    TuneChangeResult
    | UserTuneChangeResult
    | ListChangeResult
    | ListItemChangeResult
    | RecordingLinkChangeResult
    | PlaceChangeResult
    | RecordingChangeResult
    | ScanChangeResult
    | RecordingLoopChangeResult
    | UserSettingsChangeResult
    | PlayEventChangeResult
    | PracticeSessionChangeResult
    | ScanViewChangeResult
    | EntitlementChangeResult,
    Field(discriminator="table"),
]

CHANGE_RESULTS: dict[TableName, type[_ChangeResult]] = {
    "tunes": TuneChangeResult,
    "user_tunes": UserTuneChangeResult,
    "lists": ListChangeResult,
    "list_items": ListItemChangeResult,
    "recording_links": RecordingLinkChangeResult,
    "places": PlaceChangeResult,
    "recordings": RecordingChangeResult,
    "scans": ScanChangeResult,
    "recording_loops": RecordingLoopChangeResult,
    "user_settings": UserSettingsChangeResult,
    "play_events": PlayEventChangeResult,
    "practice_sessions": PracticeSessionChangeResult,
    "scan_views": ScanViewChangeResult,
    "entitlements": EntitlementChangeResult,
}


class TunePullRow(BaseModel):
    """A tune row in a pull page."""

    table: Literal["tunes"]
    row: TuneRow


class UserTunePullRow(BaseModel):
    """A user tune row in a pull page."""

    table: Literal["user_tunes"]
    row: UserTuneRow


class ListPullRow(BaseModel):
    """A list row in a pull page."""

    table: Literal["lists"]
    row: ListRow


class ListItemPullRow(BaseModel):
    """A list item row in a pull page."""

    table: Literal["list_items"]
    row: ListItemRow


class RecordingLinkPullRow(BaseModel):
    """A recording link row in a pull page."""

    table: Literal["recording_links"]
    row: RecordingLinkRow


class PlacePullRow(BaseModel):
    """A saved place row in a pull page."""

    table: Literal["places"]
    row: PlaceRow


class RecordingPullRow(BaseModel):
    """A recording row in a pull page."""

    table: Literal["recordings"]
    row: RecordingRow


class ScanPullRow(BaseModel):
    """A scan row in a pull page."""

    table: Literal["scans"]
    row: ScanRow


class RecordingLoopPullRow(BaseModel):
    """A recording loop row in a pull page."""

    table: Literal["recording_loops"]
    row: RecordingLoopRow


class UserSettingsPullRow(BaseModel):
    """A settings row in a pull page."""

    table: Literal["user_settings"]
    row: UserSettingsRow


class EntitlementPullRow(BaseModel):
    """An entitlements row in a pull page."""

    table: Literal["entitlements"]
    row: EntitlementRow


PullRow = Annotated[
    TunePullRow
    | UserTunePullRow
    | ListPullRow
    | ListItemPullRow
    | RecordingLinkPullRow
    | PlacePullRow
    | RecordingPullRow
    | ScanPullRow
    | RecordingLoopPullRow
    | UserSettingsPullRow
    | EntitlementPullRow,
    Field(discriminator="table"),
]

PULL_ROWS: dict[TableName, type[BaseModel]] = {
    "tunes": TunePullRow,
    "user_tunes": UserTunePullRow,
    "lists": ListPullRow,
    "list_items": ListItemPullRow,
    "recording_links": RecordingLinkPullRow,
    "places": PlacePullRow,
    "recordings": RecordingPullRow,
    "scans": ScanPullRow,
    "recording_loops": RecordingLoopPullRow,
    "user_settings": UserSettingsPullRow,
    "entitlements": EntitlementPullRow,
}


class PushRequest(BaseModel):
    """A batch of client changes to apply."""

    changes: list[Change] = Field(max_length=MAX_CHANGES_PER_PUSH)


class PushResponse(BaseModel):
    """One result per change, same order as the request."""

    results: list[ChangeResult]


class PullResponse(BaseModel):
    """A page of rows changed since the given cursor."""

    rows: list[PullRow]
    next_since: int
    has_more: bool


class PlayEventPullRow(BaseModel):
    """A play row in an events page."""

    table: Literal["play_events"]
    row: PlayEventRow


class PracticeSessionPullRow(BaseModel):
    """A practice session row in an events page."""

    table: Literal["practice_sessions"]
    row: PracticeSessionRow


class ScanViewPullRow(BaseModel):
    """A scan view row in an events page."""

    table: Literal["scan_views"]
    row: ScanViewRow


class StatusChangePullRow(BaseModel):
    """A status change row in an events page."""

    table: Literal["status_changes"]
    row: StatusChangeRow


EventRow = Annotated[
    PlayEventPullRow | PracticeSessionPullRow | ScanViewPullRow | StatusChangePullRow,
    Field(discriminator="table"),
]


class EventsResponse(BaseModel):
    """A page of history rows after the given cursor."""

    rows: list[EventRow]
    next_since: int
    has_more: bool
