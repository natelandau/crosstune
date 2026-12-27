"""Client-editable fields per table. Ownership columns are never accepted from a client."""

from __future__ import annotations

import re
import uuid
from datetime import UTC, date, datetime, timedelta
from typing import TYPE_CHECKING, Annotated

from pydantic import (
    AfterValidator,
    BaseModel,
    ConfigDict,
    Field,
    StringConstraints,
    ValidationInfo,
    field_validator,
    model_validator,
)

from crosstune.names import tidy_names
from crosstune.vocabulary import (
    ISOLATE_HZ_MAX,
    ISOLATE_HZ_MIN,
    ISOLATE_PAN_MAX,
    ISOLATE_PAN_MIN,
    LIMITS,
    LOOP_COLOR_COUNT,
    MAX_ALTERNATE_TITLES,
    MAX_EVENT_DURATION_MS,
    MAX_LOOPS_PER_RECORDING,
    MAX_MODES,
    MAX_NAMES,
    MAX_SPLIT_PIECES,
    MIN_SPLIT_PIECES,
    PITCH_CENTS_MAX,
    PITCH_CENTS_MIN,
    PLACE_ACCURACY_M_MAX,
    SEARCHABLE_PROVIDERS,
    SPEED_PERCENT_MAX,
    SPEED_PERCENT_MIN,
    TUNER_A4_HZ_DEFAULT,
    TUNER_A4_HZ_MAX,
    TUNER_A4_HZ_MIN,
    TUNING_LENGTH,
    AudioQuality,
    GrantSource,
    Instrument,
    IsolateEffect,
    Mode,
    PlaceOrigin,
    PlayContext,
    PlayFirst,
    Provider,
    RecordingOrigin,
    RecordingPrecision,
    RecordingSource,
    RecordingState,
    ScanState,
    ScanViewContext,
    TimeSignature,
    TuneStatus,
)

if TYPE_CHECKING:
    from crosstune.vocabulary import TableName


TUNE = LIMITS["tunes"]
USER_TUNE = LIMITS["user_tunes"]
LINK = LIMITS["recording_links"]
# An RFC 3986 scheme, which is also what a browser's URL parser reads as one.
URL_SCHEME = re.compile(r"([A-Za-z][A-Za-z0-9+.-]*):")
# What a browser's URL parser drops before it reads a scheme: C0 controls and spaces at
# either end, and tabs and newlines anywhere.
URL_EDGE = "".join(chr(code) for code in range(0x21))
URL_IGNORED = str.maketrans("", "", "\t\n\r")
WEB_SCHEMES = frozenset({"http", "https"})
# How far past the server's clock a pushed recorded date may be: a device clock that runs
# ahead, or a date picked in a zone east of UTC, still saves today.
RECORDED_AT_LEEWAY = timedelta(days=1)


def _distinct(values: list[str]) -> list[str]:
    if len(set(values)) != len(values):
        msg = "must not repeat a value"
        raise ValueError(msg)
    return values


def _tidy_name_list(names: list[str]) -> list[str]:
    # Tidying splits at commas, so an entry can become several names: the cap is checked again
    # so a stored list always fits the published limit.
    tidied = tidy_names(names)
    if len(tidied) > MAX_NAMES:
        msg = f"holds {len(tidied)} names after splitting, more than {MAX_NAMES}"
        raise ValueError(msg)
    return tidied


# Lists of names, each name within its column's limit, tidied before they are stored.
_ComposerNames = Annotated[
    list[Annotated[str, Field(max_length=LIMITS["tunes"]["composer_names"])]],
    AfterValidator(_tidy_name_list),
]
_LearnedFromNames = Annotated[
    list[Annotated[str, Field(max_length=LIMITS["user_tunes"]["learned_from_names"])]],
    AfterValidator(_tidy_name_list),
]
_PlayerNames = Annotated[
    list[Annotated[str, Field(max_length=LIMITS["recordings"]["player_names"])]],
    AfterValidator(_tidy_name_list),
]


def _no_other(values: list[str]) -> list[str]:
    if Provider.OTHER in values:
        msg = "other is not a searchable provider"
        raise ValueError(msg)
    return values


# A validated enum is stored as its plain string, so rows and pushes carry what the
# database holds rather than enum members.
class _Data(BaseModel):
    model_config = ConfigDict(extra="forbid", use_enum_values=True)

    created_at: datetime


def _unset(value: object) -> bool:
    return value is None


def _empty(entry: InstrumentTuning | None) -> bool:
    return entry is None or not entry.model_dump()


# Unset fields and empty entries are left out of every dump, so a stored map, a pushed map,
# and the wire share one compact shape: {} when empty, {"guitar": {"capo": 3}} with no nulls.
class InstrumentTuning(BaseModel):
    """One instrument's tuning on a tune, a recording, or a recording link."""

    model_config = ConfigDict(extra="forbid")

    tuning: str | None = Field(default=None, max_length=TUNING_LENGTH, exclude_if=_unset)


class FrettedTuning(InstrumentTuning):
    """A fretted instrument's tuning, with the fret its capo sits at."""

    capo: int | None = Field(default=None, ge=1, le=12, exclude_if=_unset)


class Tunings(BaseModel):
    """The tunings of a tune, a recording, or a recording link, one optional entry per instrument."""

    model_config = ConfigDict(extra="forbid")

    violin: InstrumentTuning | None = Field(default=None, exclude_if=_empty)
    five_string_banjo: FrettedTuning | None = Field(default=None, exclude_if=_empty)
    tenor_banjo: FrettedTuning | None = Field(default=None, exclude_if=_empty)
    guitar: FrettedTuning | None = Field(default=None, exclude_if=_empty)
    mandolin: FrettedTuning | None = Field(default=None, exclude_if=_empty)
    bouzouki: FrettedTuning | None = Field(default=None, exclude_if=_empty)
    mountain_dulcimer: FrettedTuning | None = Field(default=None, exclude_if=_empty)


class TuneData(_Data):
    """Client-editable fields of a tune."""

    title: str = Field(min_length=1, max_length=TUNE["title"])
    alternate_titles: list[Annotated[str, Field(max_length=TUNE["alternate_titles"])]] = Field(
        default=[], max_length=MAX_ALTERNATE_TITLES
    )
    genre: str | None = Field(default=None, max_length=TUNE["genre"])
    tune_type: str | None = Field(default=None, max_length=TUNE["tune_type"])
    modes: list[Mode] = Field(default=[], max_length=MAX_MODES)
    composer: str | None = Field(default=None, max_length=TUNE["composer"])
    composer_names: _ComposerNames = Field(default=[], max_length=MAX_NAMES)
    lyrics: str | None = Field(default=None, max_length=TUNE["lyrics"])
    key: str | None = Field(default=None, max_length=TUNE["key"])
    tunings: Tunings = Tunings()
    part_structure: str | None = Field(default=None, max_length=TUNE["part_structure"])
    time_signature: TimeSignature | None = None
    is_crooked: bool = False


class UserTuneData(_Data):
    """Client-editable fields of a user's relationship to a tune."""

    tune_id: uuid.UUID
    status: TuneStatus
    learned_from: str | None = Field(default=None, max_length=USER_TUNE["learned_from"])
    learned_from_names: _LearnedFromNames = Field(default=[], max_length=MAX_NAMES)
    learned_on: date | None = None
    notes: str | None = Field(default=None, max_length=USER_TUNE["notes"])
    archived_at: datetime | None = None
    play_recording_id: uuid.UUID | None = None
    play_link_id: uuid.UUID | None = None

    @model_validator(mode="after")
    def _one_play_source(self) -> UserTuneData:
        if self.play_recording_id is not None and self.play_link_id is not None:
            msg = "a tune can pin a recording or a link, not both"
            raise ValueError(msg)
        return self


class _RecordingLinkFields(_Data):
    """Recording link fields. Only a push checks the url scheme, never a stored row."""

    tune_id: uuid.UUID
    url: str = Field(min_length=1, max_length=LINK["url"])
    provider: Provider
    provider_ref: str | None = Field(default=None, max_length=LINK["provider_ref"])
    title: str | None = Field(default=None, max_length=LINK["title"])
    # Only its length is checked: it holds whatever image URL the provider returned, which a
    # stricter type could refuse, failing the push of a link the resolver itself filled in.
    artwork_url: str | None = Field(default=None, max_length=LINK["artwork_url"])
    position: int = 0
    key: str | None = Field(default=None, max_length=LINK["key"])
    mode: Mode | None = None
    tunings: Tunings = Tunings()


class RecordingLinkData(_RecordingLinkFields):
    """Client-editable fields of a recording link."""

    @field_validator("url")
    @classmethod
    def _web_scheme(cls, url: str) -> str:
        # Matches the client's outboundUrl, never stricter: a pasted link it accepted offline
        # that failed here would be dropped as invalid. A scheme-less paste is read as https.
        match = URL_SCHEME.match(url.strip(URL_EDGE).translate(URL_IGNORED))
        if match and match.group(1).lower() not in WEB_SCHEMES:
            msg = "must be an http or https URL"
            raise ValueError(msg)
        return url


class ListData(_Data):
    """Client-editable fields of a list."""

    name: str = Field(min_length=1, max_length=LIMITS["lists"]["name"])
    position: int = 0


class ListItemData(_Data):
    """Client-editable fields of a list item."""

    list_id: uuid.UUID
    user_tune_id: uuid.UUID
    position: int = 0


PLACE = LIMITS["places"]


def _text(limit: int) -> StringConstraints:
    """A string trimmed before its length and emptiness are checked."""
    return StringConstraints(strip_whitespace=True, min_length=1, max_length=limit)


class PlaceData(_Data):
    """Client-editable fields of a saved place."""

    name: Annotated[str, _text(PLACE["name"])]
    lat: float = Field(ge=-90, le=90)
    lon: float = Field(ge=-180, le=180)
    address: Annotated[str, _text(PLACE["address"])] | None = None
    apple_place_id: Annotated[str, _text(PLACE["apple_place_id"])] | None = None


class _RecordingFields(_Data):
    """Recording fields. Only a push checks the recorded date against the clock and its period."""

    tune_id: uuid.UUID | None = None
    label: str | None = Field(default=None, max_length=LIMITS["recordings"]["label"])
    source: RecordingSource
    origin: RecordingOrigin = Field(default=RecordingOrigin.OWN, validate_default=True)
    origin_url: str | None = Field(default=None, max_length=LIMITS["recordings"]["origin_url"])
    added_at: datetime
    # Declared before recorded_at so recorded_at's validators can read it.
    recorded_precision: RecordingPrecision | None = None
    # Validated even when left out, so a precision sent without a date is refused.
    recorded_at: datetime | None = Field(default=None, validate_default=True)
    position: int = 0
    notes: str | None = Field(default=None, max_length=LIMITS["recordings"]["notes"])
    players: str | None = Field(default=None, max_length=LIMITS["recordings"]["players"])
    player_names: _PlayerNames = Field(default=[], max_length=MAX_NAMES)
    source_name: Annotated[str, _text(LIMITS["recordings"]["source_name"])] | None = None
    # Any text: unlike a recording link, a source link is never checked as a URL.
    source_url: Annotated[str, _text(LIMITS["recordings"]["source_url"])] | None = None
    key: str | None = Field(default=None, max_length=LIMITS["recordings"]["key"])
    mode: Mode | None = None
    tunings: Tunings = Tunings()
    place_lat: float | None = Field(default=None, ge=-90, le=90)
    # Validated even when left out, so one coordinate sent alone is refused.
    place_lon: float | None = Field(default=None, ge=-180, le=180, validate_default=True)
    place_name: str | None = Field(
        default=None, max_length=LIMITS["recordings"]["place_name"], validate_default=True
    )
    place_accuracy_m: int | None = Field(
        default=None, ge=0, le=PLACE_ACCURACY_M_MAX, validate_default=True
    )
    # The saved place and how the coordinates were obtained. A client that predates places
    # omits both, which RecordingRules settles from the stored row.
    place_id: uuid.UUID | None = None
    place_origin: PlaceOrigin | None = Field(default=None, validate_default=True)
    trim_start_ms: int = Field(default=0, ge=0)
    trim_end_ms: int | None = Field(default=None, ge=0)
    speed_percent: int = Field(default=100, ge=SPEED_PERCENT_MIN, le=SPEED_PERCENT_MAX)
    pitch_cents: int = Field(default=0, ge=PITCH_CENTS_MIN, le=PITCH_CENTS_MAX)
    isolate_effect: IsolateEffect = IsolateEffect.SOLO
    isolate_pan_start: int = Field(default=ISOLATE_PAN_MIN, ge=ISOLATE_PAN_MIN, le=ISOLATE_PAN_MAX)
    isolate_pan_end: int = Field(default=ISOLATE_PAN_MAX, ge=ISOLATE_PAN_MIN, le=ISOLATE_PAN_MAX)
    isolate_low_hz: int = Field(default=ISOLATE_HZ_MIN, ge=ISOLATE_HZ_MIN, le=ISOLATE_HZ_MAX)
    isolate_high_hz: int = Field(default=ISOLATE_HZ_MAX, ge=ISOLATE_HZ_MIN, le=ISOLATE_HZ_MAX)
    is_mono: bool | None = None
    split_from_id: uuid.UUID | None = None
    created_by_split_id: uuid.UUID | None = None
    split_id: uuid.UUID | None = None
    split_size: int | None = Field(default=None, ge=MIN_SPLIT_PIECES, le=MAX_SPLIT_PIECES)

    @field_validator("place_lon")
    @classmethod
    def _coordinates_pair(cls, place_lon: float | None, info: ValidationInfo) -> float | None:
        # A latitude that failed its own validation is absent here and already refused.
        if "place_lat" in info.data and (place_lon is None) != (info.data["place_lat"] is None):
            msg = "place_lat and place_lon are set together"
            raise ValueError(msg)
        return place_lon

    @field_validator("isolate_pan_end")
    @classmethod
    def _pan_ordered(cls, pan_end: int, info: ValidationInfo) -> int:
        # A start that failed its own validation is absent here and already refused.
        if "isolate_pan_start" in info.data and info.data["isolate_pan_start"] > pan_end:
            msg = "isolate_pan_start is above isolate_pan_end"
            raise ValueError(msg)
        return pan_end

    @field_validator("isolate_high_hz")
    @classmethod
    def _hz_ordered(cls, high_hz: int, info: ValidationInfo) -> int:
        if "isolate_low_hz" in info.data and info.data["isolate_low_hz"] > high_hz:
            msg = "isolate_low_hz is above isolate_high_hz"
            raise ValueError(msg)
        return high_hz

    @field_validator("players", "place_name")
    @classmethod
    def _not_blank(cls, value: str | None, info: ValidationInfo) -> str | None:
        # A client shows a blank as nothing, so none is null, never an empty string.
        if value is not None and not value.strip():
            msg = f"{info.field_name} is blank"
            raise ValueError(msg)
        return value

    @field_validator("place_name", "place_accuracy_m", "place_origin")
    @classmethod
    def _needs_coordinates(cls, value: object, info: ValidationInfo) -> object:
        if value is not None and info.data.get("place_lat", 0) is None:
            msg = f"{info.field_name} needs coordinates"
            raise ValueError(msg)
        return value

    @field_validator("recorded_at")
    @classmethod
    def _date_matches_precision(
        cls, recorded_at: datetime | None, info: ValidationInfo
    ) -> datetime | None:
        # A precision that failed its own validation is absent here and already refused.
        if "recorded_precision" in info.data and (recorded_at is None) != (
            info.data["recorded_precision"] is None
        ):
            msg = "recorded_at is set exactly when recorded_precision is"
            raise ValueError(msg)
        return recorded_at


def _period_start(at: datetime, precision: str) -> datetime:
    """The UTC midnight that starts the year, month, or day holding `at`."""
    day = at.replace(hour=0, minute=0, second=0, microsecond=0)
    if precision == RecordingPrecision.YEAR:
        return day.replace(month=1, day=1)
    if precision == RecordingPrecision.MONTH:
        return day.replace(day=1)
    return day


class RecordingData(_RecordingFields):
    """Client-editable fields of a recording. The file columns are server-owned."""

    @field_validator("recorded_at")
    @classmethod
    def _plausible_date(cls, recorded_at: datetime | None, info: ValidationInfo) -> datetime | None:
        if recorded_at is None:
            return None
        utc = (recorded_at if recorded_at.tzinfo else recorded_at.replace(tzinfo=UTC)).astimezone(
            UTC
        )
        precision = info.data.get("recorded_precision")
        # A time is a capture, so a device clock running fast must still sync. Only a date
        # typed in by a person (partial precision) can be wrong about the future.
        if (
            precision not in (None, RecordingPrecision.TIME)
            and utc > datetime.now(UTC) + RECORDED_AT_LEEWAY
        ):
            msg = "recorded_at must not be in the future"
            raise ValueError(msg)
        # Every client formats a partial date in UTC, so one stored off its period's UTC
        # start would show the neighboring day, month, or year.
        if precision not in (None, RecordingPrecision.TIME) and utc != _period_start(
            utc, precision
        ):
            msg = "a partial recorded_at must be UTC midnight at the start of its period"
            raise ValueError(msg)
        return recorded_at


class ScanData(_Data):
    """Client-editable fields of a scan. The file columns are server-owned."""

    tune_id: uuid.UUID
    position: int = 0
    width: int = Field(gt=0)
    height: int = Field(gt=0)


class _RecordingLoopFields(_Data):
    """Loop fields shared by what a client pushes and what the server returns."""

    recording_id: uuid.UUID
    label: str | None = Field(default=None, max_length=LIMITS["recording_loops"]["label"])
    start_ms: int = Field(ge=0)
    end_ms: int = Field(ge=0)
    color: int = Field(ge=0, le=LOOP_COLOR_COUNT - 1)


class RecordingLoopData(_RecordingLoopFields):
    """Client-editable fields of a practice loop. Positions are source-timeline milliseconds."""

    @model_validator(mode="after")
    def _end_after_start(self) -> RecordingLoopData:
        if self.end_ms <= self.start_ms:
            msg = "end_ms must be greater than start_ms"
            raise ValueError(msg)
        return self


class UserSettingsData(_Data):
    """Client-editable fields of a user's settings."""

    instruments: Annotated[list[Instrument], AfterValidator(_distinct)] = []
    # The default is validated too, so it is stored as a plain string like a sent value.
    audio_quality: AudioQuality = Field(default=AudioQuality.HIGHEST, validate_default=True)
    play_first: PlayFirst = Field(default=PlayFirst.RECORDINGS, validate_default=True)
    new_tune_genre: str | None = Field(default=None, min_length=1, max_length=TUNE["genre"])
    new_tune_status: TuneStatus = Field(default=TuneStatus.WANT_TO_LEARN, validate_default=True)
    search_providers: Annotated[
        list[Provider], AfterValidator(_distinct), AfterValidator(_no_other)
    ] = Field(default_factory=lambda: list(SEARCHABLE_PROVIDERS))
    tuner_a4_hz: int = Field(
        default=TUNER_A4_HZ_DEFAULT, ge=TUNER_A4_HZ_MIN, le=TUNER_A4_HZ_MAX, validate_default=True
    )
    # Whether the person has agreed to send that kind of content to be read with AI.
    ai_photos_allowed: bool = False
    ai_text_allowed: bool = False


class _PlayEventFields(_Data):
    """Play fields shared by what a client pushes and what the server returns."""

    tune_id: uuid.UUID | None = None
    recording_id: uuid.UUID | None = None
    link_id: uuid.UUID | None = None
    context: PlayContext
    list_id: uuid.UUID | None = None
    started_at: datetime
    listened_ms: int = Field(ge=0, le=MAX_EVENT_DURATION_MS)
    # False only for a play the app cannot time: a link in an embed, or opened in its own
    # app. Its listened_ms is 0.
    timed: bool = True
    # Stored on the row because a play outlives its link.
    service: Provider | None = None
    opened_externally: bool = False
    skipped: bool = False
    repeated: bool = False


class PlayEventData(_PlayEventFields):
    """Client-written fields of one play of a recording or a link."""

    @model_validator(mode="after")
    def _one_source_and_list_context(self) -> PlayEventData:
        if (self.recording_id is None) == (self.link_id is None):
            msg = "a play needs exactly one of recording_id and link_id"
            raise ValueError(msg)
        if self.list_id is not None and self.context != PlayContext.LIST:
            msg = "list_id is only set on a play from a list"
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _play_history_matches_source(self) -> PlayEventData:
        if self.link_id is None:
            if not self.timed:
                msg = "timed is only false on a play of a link"
                raise ValueError(msg)
            if self.service is not None:
                msg = "service is only set on a play of a link"
                raise ValueError(msg)
            if self.opened_externally:
                msg = "opened_externally is only set on a play of a link"
                raise ValueError(msg)
        if self.skipped and not self.timed:
            msg = "skipped is only true on a timed play"
            raise ValueError(msg)
        return self


class PracticeSessionData(_Data):
    """Client-written fields of one practice session on a recording."""

    recording_id: uuid.UUID
    tune_id: uuid.UUID | None = None
    started_at: datetime
    duration_ms: int = Field(ge=0, le=MAX_EVENT_DURATION_MS)
    loop_ids: list[uuid.UUID] = Field(default=[], max_length=MAX_LOOPS_PER_RECORDING)
    speed_percent: int = Field(ge=SPEED_PERCENT_MIN, le=SPEED_PERCENT_MAX)
    pitch_cents: int = Field(ge=PITCH_CENTS_MIN, le=PITCH_CENTS_MAX)
    isolate: IsolateEffect | None = None


class ScanViewData(_Data):
    """Client-written fields of one look at a tune's scans."""

    tune_id: uuid.UUID
    context: ScanViewContext
    list_id: uuid.UUID | None = None
    started_at: datetime
    viewed_ms: int = Field(ge=0, le=MAX_EVENT_DURATION_MS)

    @model_validator(mode="after")
    def _list_context(self) -> ScanViewData:
        if self.list_id is not None and self.context != ScanViewContext.LIST:
            msg = "list_id is only set on a view from a list"
            raise ValueError(msg)
        return self


class PaidGrantRow(BaseModel):
    """One store still billing the account, judged by clients as the reported grant is."""

    model_config = ConfigDict(extra="ignore", use_enum_values=True)

    source: GrantSource
    expires_at: datetime | None
    auto_renews: bool


class EntitlementData(_Data):
    """No client-editable fields: the server writes every entitlements column."""


class _Row(BaseModel):
    """Bookkeeping columns every stored row carries back out.

    Output rows are built from ORM rows rather than client input, so unknown columns are
    dropped instead of rejected.
    """

    model_config = ConfigDict(extra="ignore", use_enum_values=True)

    id: uuid.UUID
    updated_at: datetime
    deleted_at: datetime | None
    server_seq: int


class TuneRow(TuneData, _Row):
    """A stored tune, as push and pull return it."""

    model_config = ConfigDict(extra="ignore")

    owner_user_id: uuid.UUID | None
    # No default, so the contract promises the lists on every row the client reads.
    modes: list[Mode] = Field(max_length=MAX_MODES)
    composer_names: _ComposerNames = Field(max_length=MAX_NAMES)


class UserTuneRow(UserTuneData, _Row):
    """A stored user tune, as push and pull return it."""

    model_config = ConfigDict(extra="ignore")

    user_id: uuid.UUID
    # No default, so the contract promises the list on every row the client reads.
    learned_from_names: _LearnedFromNames = Field(max_length=MAX_NAMES)


class RecordingLinkRow(_RecordingLinkFields, _Row):
    """A stored recording link, as push and pull return it."""

    model_config = ConfigDict(extra="ignore")

    added_by_user_id: uuid.UUID
    # No default, so the contract promises these on every row the client reads.
    key: str | None = Field(max_length=LINK["key"])
    mode: Mode | None
    tunings: Tunings


class ListRow(ListData, _Row):
    """A stored list, as push and pull return it."""

    model_config = ConfigDict(extra="ignore")

    user_id: uuid.UUID


class ListItemRow(ListItemData, _Row):
    """A stored list item, as push and pull return it. Ownership comes from its list."""

    model_config = ConfigDict(extra="ignore")


class RecordingRow(_RecordingFields, _Row):
    """A stored recording, as push and pull return it. Storage keys stay on the server."""

    model_config = ConfigDict(extra="ignore")

    user_id: uuid.UUID
    # No default, so the contract promises these on every row the client reads.
    player_names: _PlayerNames = Field(max_length=MAX_NAMES)
    tunings: Tunings
    state: RecordingState
    duration_ms: int | None
    playback_mime: str | None
    playback_bytes: int | None
    error: str | None
    source_duration_ms: int | None
    playback_start_ms: int | None
    playback_end_ms: int | None
    playback_rev: str | None
    peaks_rev: str | None
    split_completed_id: uuid.UUID | None


class PlaceRow(PlaceData, _Row):
    """A stored saved place, as push and pull return it."""

    model_config = ConfigDict(extra="ignore")

    user_id: uuid.UUID


class ScanRow(ScanData, _Row):
    """A stored scan, as push and pull return it. The storage key stays on the server."""

    model_config = ConfigDict(extra="ignore")

    user_id: uuid.UUID
    state: ScanState
    file_bytes: int | None


class RecordingLoopRow(_RecordingLoopFields, _Row):
    """A stored practice loop, as push and pull return it."""

    model_config = ConfigDict(extra="ignore")

    user_id: uuid.UUID


class UserSettingsRow(UserSettingsData, _Row):
    """A stored settings row, as push and pull return it."""

    model_config = ConfigDict(extra="ignore")

    user_id: uuid.UUID


class EntitlementRow(EntitlementData, _Row):
    """What a user's plan allows, as pull returns it. Clients read it and never push it."""

    model_config = ConfigDict(extra="ignore")

    user_id: uuid.UUID
    premium_source: GrantSource | None
    premium_expires_at: datetime | None
    auto_renews: bool
    trial_starts_at: datetime | None
    trial_ends_at: datetime | None
    premium_quota_bytes: int
    paid_grants: list[PaidGrantRow]
    withdraw_until: datetime | None
    withdrawal_used: bool
    free_recording_limit: int
    free_quota_bytes: int
    recording_notice_seen_at: datetime | None
    trial_reminder_seen_at: datetime | None
    trial_end_seen_at: datetime | None


class _EventRow(BaseModel):
    """Bookkeeping columns an event row carries back out; never edited, so no timestamps."""

    model_config = ConfigDict(extra="ignore", use_enum_values=True)

    id: uuid.UUID
    server_seq: int


class PlayEventRow(_PlayEventFields, _EventRow):
    """A stored play, as push returns it."""

    model_config = ConfigDict(extra="ignore")


class PracticeSessionRow(PracticeSessionData, _EventRow):
    """A stored practice session, as push returns it."""

    model_config = ConfigDict(extra="ignore")


class ScanViewRow(ScanViewData, _EventRow):
    """A stored scan view, as push returns it."""

    model_config = ConfigDict(extra="ignore")


class StatusChangeRow(_EventRow):
    """A stored status change. The server writes these; no client pushes one."""

    user_tune_id: uuid.UUID
    from_status: TuneStatus | None
    to_status: TuneStatus
    changed_at: datetime


DATA_SCHEMAS: dict[TableName, type[_Data]] = {
    "tunes": TuneData,
    "user_tunes": UserTuneData,
    "lists": ListData,
    "list_items": ListItemData,
    "recording_links": RecordingLinkData,
    "places": PlaceData,
    "recordings": RecordingData,
    "scans": ScanData,
    "recording_loops": RecordingLoopData,
    "user_settings": UserSettingsData,
    "play_events": PlayEventData,
    "practice_sessions": PracticeSessionData,
    "scan_views": ScanViewData,
    "entitlements": EntitlementData,
}

ROW_SCHEMAS: dict[TableName, type[BaseModel]] = {
    "tunes": TuneRow,
    "user_tunes": UserTuneRow,
    "lists": ListRow,
    "list_items": ListItemRow,
    "recording_links": RecordingLinkRow,
    "places": PlaceRow,
    "recordings": RecordingRow,
    "scans": ScanRow,
    "recording_loops": RecordingLoopRow,
    "user_settings": UserSettingsRow,
    "play_events": PlayEventRow,
    "practice_sessions": PracticeSessionRow,
    "scan_views": ScanViewRow,
    "entitlements": EntitlementRow,
}
