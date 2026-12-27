"""Every value the server validates and every field length it enforces, in one place.

The models build their check constraints and column widths from this module, the row
schemas validate with it, and the OpenAPI document publishes it, so the web client's
copies are generated rather than written. A change here needs a migration for the
check constraint or column it alters, and `just contract` afterwards.
"""

from __future__ import annotations

from datetime import timedelta
from enum import StrEnum
from typing import Final, Literal


class Instrument(StrEnum):
    """An instrument with a tuning. The order is the order the client lists them in."""

    VIOLIN = "violin"
    FIVE_STRING_BANJO = "five_string_banjo"
    TENOR_BANJO = "tenor_banjo"
    GUITAR = "guitar"
    MANDOLIN = "mandolin"
    BOUZOUKI = "bouzouki"
    MOUNTAIN_DULCIMER = "mountain_dulcimer"


FRETTED: Final[frozenset[Instrument]] = frozenset(Instrument) - {Instrument.VIOLIN}
"""Instruments that take a capo."""

TUNING_LENGTH: Final = 100
"""Maximum length of one instrument's tuning inside the tunings of a tune, recording, or link."""

VIOLIN_TUNINGS: Final[tuple[str, ...]] = (
    "Standard (GDAE)",
    "Cross A (AEAE)",
    "Cross G (GDGD)",
    "High Bass (ADAE)",
    "Calico (AEAC#)",
    "Dead Man (DDAD)",
)
"""The violin tunings a client offers by name, in the order it lists them.

Published as the `ViolinTunings` schema.
"""


class TuneStatus(StrEnum):
    """A player's progress with a tune."""

    KNOWN = "known"
    LEARNING = "learning"
    WANT_TO_LEARN = "want_to_learn"


class PlayContext(StrEnum):
    """Where a play was started from."""

    ROW = "row"
    LIST = "list"
    DOCK = "dock"
    RECORDING_SCREEN = "recording_screen"
    TUNE = "tune"


class ScanViewContext(StrEnum):
    """Where a look at a tune's scans was started from."""

    TUNE = "tune"
    ROW = "row"
    LIST = "list"


class Mode(StrEnum):
    """A tune's mode."""

    MAJOR = "major"
    MINOR = "minor"
    MIXOLYDIAN = "mixolydian"
    DORIAN = "dorian"
    MODAL = "modal"
    OTHER = "other"


ACCIDENTAL_KEYS: Final[frozenset[str]] = frozenset(
    {"A#", "Ab", "Bb", "C#", "D#", "Db", "Eb", "F#", "G#", "Gb"}
)
"""Every sharp and flat the clients' key pickers offer. A picker cannot show any other."""


class TimeSignature(StrEnum):
    """A tune's time signature."""

    FOUR_FOUR = "4/4"
    TWO_FOUR = "2/4"
    TWO_TWO = "2/2"
    THREE_FOUR = "3/4"
    THREE_TWO = "3/2"
    SIX_EIGHT = "6/8"
    NINE_EIGHT = "9/8"
    TWELVE_EIGHT = "12/8"
    OTHER = "other"


# One mode per part, for a tune whose parts change mode. Four covers an ABCD tune.
MAX_MODES: Final[int] = 4
# Far past any tune's real names, and low enough that one tune row stays small.
MAX_ALTERNATE_TITLES: Final[int] = 50
# The most names one Players, Learned From, or Composer list holds.
MAX_NAMES: Final[int] = 50


class Provider(StrEnum):
    """Where a recording link points."""

    YOUTUBE = "youtube"
    SPOTIFY = "spotify"
    APPLE_MUSIC = "apple_music"
    BANDCAMP = "bandcamp"
    SOUNDCLOUD = "soundcloud"
    TIDAL = "tidal"
    INTERNET_ARCHIVE = "internet_archive"
    SLIPPERY_HILL = "slippery_hill"
    OTHER = "other"


# Every provider a user can search, in the order results groups follow.
SEARCHABLE_PROVIDERS: Final[tuple[Provider, ...]] = (
    Provider.APPLE_MUSIC,
    Provider.TIDAL,
    Provider.INTERNET_ARCHIVE,
    Provider.SLIPPERY_HILL,
    Provider.YOUTUBE,
    Provider.SPOTIFY,
    Provider.BANDCAMP,
    Provider.SOUNDCLOUD,
)

# Every provider whose audio the server will fetch into a recording.
IMPORTABLE_PROVIDERS: Final[tuple[Provider, ...]] = (Provider.SLIPPERY_HILL,)
SLIPPERY_HILL_SOURCE_NAME: Final = "Slippery-Hill"
"""The Source an imported Slippery-Hill recording shows."""


class SearchStatus(StrEnum):
    """How one service answered a search."""

    RESULTS = "results"
    UNAVAILABLE = "unavailable"
    SEARCH_ONLY = "search_only"


class AudioQuality(StrEnum):
    """A capture bitrate preset."""

    LOW = "low"
    STANDARD = "standard"
    HIGH = "high"
    HIGHEST = "highest"


class PlayFirst(StrEnum):
    """Which kind of source a list plays first when a tune has both and none is pinned."""

    RECORDINGS = "recordings"
    APPLE_MUSIC = "apple_music"


class RecordingSource(StrEnum):
    """How a recording's audio arrived."""

    MICROPHONE = "microphone"
    UPLOAD = "upload"
    IMPORT = "import"


class RecordingOrigin(StrEnum):
    """Whose a recording is: the user's own, or the import source it came from."""

    OWN = "own"
    SLIPPERY_HILL = "slippery_hill"


class PlaceOrigin(StrEnum):
    """How a recording's coordinates were obtained."""

    DEVICE = "device"
    FILE = "file"
    PICKED = "picked"


class RecordingPrecision(StrEnum):
    """How much of a recording's recorded date is known."""

    YEAR = "year"
    MONTH = "month"
    DAY = "day"
    TIME = "time"


class RecordingState(StrEnum):
    """Where a recording's file is in the upload and transcode pipeline."""

    PENDING_UPLOAD = "pending_upload"
    UPLOADED = "uploaded"
    PROCESSING = "processing"
    READY = "ready"
    FAILED = "failed"


class IsolateEffect(StrEnum):
    """Whether playback keeps only the isolated band or removes it."""

    SOLO = "solo"
    MUTE = "mute"


class ScanState(StrEnum):
    """Where a scan's image is in the upload pipeline."""

    PENDING_UPLOAD = "pending_upload"
    READY = "ready"


class JobKind(StrEnum):
    """What work a queued job asks the runner to do."""

    TRANSCODE = "transcode"
    TRIM = "trim"
    PEAKS = "peaks"
    IMPORT = "import"
    REENCODE = "reencode"
    PLACE = "place"
    SPLIT = "split"
    MONO = "mono"


class MapsUsageKind(StrEnum):
    """A kind of Apple Maps use that counts against the operator's daily quota."""

    # A Maps Server API request: place search, reverse lookup, or a place job's lookup.
    SERVICE_CALL = "service_call"
    # A MapKit JS token, which spends calls the API cannot count while it lasts.
    MAPKIT_TOKEN = "mapkit_token"  # noqa: S105 -- a usage kind, not a credential
    # A signed snapshot URL, counted when issued since the API never sees it fetched.
    SNAPSHOT = "snapshot"


class ImportReadKind(StrEnum):
    """What an AI read reads."""

    PHOTO = "photo"
    TEXT = "text"


class ImportReadFailure(StrEnum):
    """Why an AI read gave no tunes."""

    REFUSED = "refused"
    TIMED_OUT = "timed_out"
    UNREADABLE = "unreadable"
    UNAVAILABLE = "unavailable"
    NOT_CONFIGURED = "not_configured"


class ImportUseScope(StrEnum):
    """Whose AI reads one day's count holds."""

    ACCOUNT = "account"
    # Every install that reads with no account, together.
    WITHOUT_ACCOUNT = "without_account"
    EVERYONE = "everyone"


class GrantKind(StrEnum):
    """What a grant entitles its user to."""

    PREMIUM = "premium"
    STORAGE_ADDON = "storage_addon"


class GrantSource(StrEnum):
    """Who issued a grant."""

    # Read but never issued: a stored grant can still name it.
    TRIAL = "trial"
    APPLE = "apple"
    STRIPE = "stripe"
    COMP = "comp"


class GrantEnvironment(StrEnum):
    """Whether a grant came from live billing or a test store."""

    PRODUCTION = "production"
    SANDBOX = "sandbox"


class GrantPeriod(StrEnum):
    """How often a paid subscription bills."""

    MONTH = "month"
    YEAR = "year"


class BillingNoticeKind(StrEnum):
    """An email about a paid subscription that is sent once and recorded."""

    CONFIRMATION = "confirmation"
    RENEWAL_REMINDER = "renewal_reminder"
    WITHDRAWAL = "withdrawal"


WITHDRAWAL_WINDOW: Final[timedelta] = timedelta(days=14)
"""How long after a web subscription's first payment its buyer may withdraw for a full refund."""
YEARLY_PERIOD_THRESHOLD: Final[timedelta] = timedelta(days=40)
"""A billing period longer than this is yearly, so the API never reads product IDs."""


IMPORT_IMAGE_MAX_BYTES: Final[int] = 5 * 1024 * 1024
"""The largest JPEG one AI read takes, before base64."""
IMPORT_TEXT_MAX_BYTES: Final[int] = 50_000
"""The longest text one AI read takes, in UTF-8."""
PLAYLIST_POSITION_PATTERN: Final = r"^[A-Za-z0-9_=-]{1,1000}$"
"""Where the next part of a playlist starts. It can never change the address the API calls."""
MAX_RESOLVE_BATCH_URLS: Final[int] = 50
SPEED_PERCENT_MIN: Final[int] = 50
SPEED_PERCENT_MAX: Final[int] = 150
PITCH_CENTS_MIN: Final[int] = -1200
PITCH_CENTS_MAX: Final[int] = 1200
ISOLATE_PAN_MIN: Final[int] = -100
ISOLATE_PAN_MAX: Final[int] = 100
ISOLATE_HZ_MIN: Final[int] = 40
ISOLATE_HZ_MAX: Final[int] = 16000
MIN_TRIM_MS: Final[int] = 1000
"""The shortest kept range a trim may leave; trim only narrows, never below this."""
MAX_RECORDING_MS: Final[int] = 3 * 60 * 60 * 1000
"""The longest recording kept; each piece of a split is held to it as well."""
MIN_SPLIT_PIECES: Final[int] = 2
"""The fewest recordings one split produces: one cut makes two."""
MAX_SPLIT_PIECES: Final[int] = 50
"""The most recordings one split may produce."""
MAX_SPLIT_SOURCE_MS: Final[int] = 43_200_000
"""The longest source the server accepts, and only for a recording that is split."""
MIN_LOOP_MS: Final[int] = 500
"""The shortest range a practice loop may span."""
MAX_EVENT_DURATION_MS: Final[int] = 86_400_000
"""The longest a play, practice session, or scan view may last: one day."""
MAX_LOOPS_PER_RECORDING: Final[int] = 100
MAX_SCANS_PER_TUNE: Final[int] = 20
PLACE_ACCURACY_M_MAX: Final[int] = 1_000_000
"""The widest accuracy a place keeps, in meters; a client stores a wider fix's as this."""
TUNER_A4_HZ_DEFAULT: Final[int] = 440
TUNER_A4_HZ_MIN: Final[int] = 430
TUNER_A4_HZ_MAX: Final[int] = 450
"""The tuner's reference pitch for A4, in whole hertz: its default and the bounds a user may set."""
LOOP_COLOR_COUNT: Final[int] = 6
"""How many palette colors a loop can name; a loop stores an index below this."""
TOMBSTONE_URL: Final = "https://crosstune.app/deleted"
"""The URL a delete writes over a link's or an imported recording's address.

It names no page, so a client never shows it as a link. Published as the `TombstoneUrl`
schema.
"""


TableName = Literal[
    "tunes",
    "user_tunes",
    "lists",
    "list_items",
    "recording_links",
    "places",
    "recordings",
    "scans",
    "recording_loops",
    "user_settings",
    "play_events",
    "practice_sessions",
    "scan_views",
    "entitlements",
]

SERVER_WRITTEN: Final = "server-written"
"""The push reason for a change to a table only the server writes."""
PREMIUM_REQUIRED: Final = "premium required"
"""The push reason for a new recording past the free plan's limit, or one that belongs to a split."""
SPLIT_UNNAMED: Final = "a piece with split_from_id needs created_by_split_id"
"""The push reason for a new piece that does not say which split created it."""
SPLIT_ID_NOT_V7: Final = "split_id must be a UUIDv7, whose time orders splits"
"""The push reason for a split whose ID carries no time, so it cannot be ordered against another."""
SPLIT_FULL: Final = "the split already holds all of its pieces"
"""The push reason for a new piece beyond its split's size or its parent's pieces waiting for a cut."""
SPLIT_FAILED: Final = "The piece could not be split."
"""The error a piece shows once the split job gives up on cutting it."""
SPLIT_REPLACED: Final = "The recording was split again on another device."
"""The error a piece shows when a different split of its recording replaced the one that made it."""

# Maximum lengths, by table then field. A column with a width takes it from here, the
# row schema publishes it, and the client stops input at it.
LIMITS: Final[dict[str, dict[str, int]]] = {
    "tunes": {
        "title": 200,
        "alternate_titles": 200,
        "key": 10,
        "genre": 100,
        "tune_type": 100,
        "part_structure": 100,
        "composer": 200,
        "composer_names": 200,
        "lyrics": 20_000,
    },
    "user_tunes": {
        "learned_from": 200,
        "learned_from_names": 200,
        "notes": 20_000,
    },
    "lists": {
        "name": 200,
    },
    "recording_links": {
        "url": 2048,
        "provider_ref": 200,
        "title": 300,
        "artwork_url": 2048,
        "key": 10,
    },
    "recordings": {
        "label": 200,
        "origin_url": 2048,
        "notes": 20_000,
        "players": 200,
        "player_names": 200,
        "place_name": 200,
        "source_name": 200,
        "source_url": 2048,
        "key": 10,
    },
    "recording_loops": {
        "label": 100,
    },
    "places": {
        "name": 200,
        "address": 200,
        "apple_place_id": 100,
    },
}


CONSENT_COUNTRIES: Final[frozenset[str]] = frozenset(
    {
        # European Union
        "AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE", "IT",
        "LV", "LT", "LU", "MT", "NL", "PL", "PT", "RO", "SK", "SI", "ES", "SE",
        # Rest of the European Economic Area
        "IS", "LI", "NO",
    }
)  # fmt: skip
"""Countries where analytics must start off until the person consents (EU and EEA)."""
