"""Application settings, read from the environment with the CROSSTUNE_ prefix."""

import ipaddress
import re
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import Literal, Self
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

from cryptography.exceptions import UnsupportedAlgorithm
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.serialization import load_pem_private_key
from pydantic import (
    Field,
    NonNegativeInt,
    PositiveFloat,
    PositiveInt,
    SecretStr,
    ValidationInfo,
    field_validator,
    model_validator,
)
from pydantic_settings import BaseSettings, SettingsConfigDict

from crosstune.client_version import Version, parse_version

type ModelEffort = Literal["low", "medium", "high", "xhigh", "max"]

_LIBPQ_SCHEMES = {"postgres", "postgresql"}
PRODUCTION_BUCKET = "crosstune-recordings"
PREVIEW_BUCKET = "crosstune-recordings-preview"
DEV_BUCKET = "crosstune-recordings-dev"
LOCAL_BUCKET = "crosstune-local"
# asyncpg applies these query keys over the URL's host, port, and path, so a guard that
# reads the netloc would check one server and connect to another. A service file entry
# fills any of them the URL leaves out.
_TARGET_QUERY_KEYS = frozenset(
    {"host", "hostaddr", "port", "dbname", "database", "service", "servicefile"}
)
E2E_BUCKET = "crosstune-e2e"
# A git worktree's own database and bucket, `just api::worktree-db` names both from one slug.
WORKTREE_DATABASE_PREFIX = "crosstune_wt_"
WORKTREE_BUCKET_PREFIX = "crosstune-wt-"
# Underscores only: `worktree_bucket` maps `_` and `-` alike, so a hyphen would let two
# databases share one bucket.
WORKTREE_SLUG = re.compile(r"[a-z0-9_]+")
_HOSTED_WITHOUT_PREFIX = {"development", "production"}


def worktree_bucket(database: str) -> str:
    """The bucket that pairs with a worktree database, so neither can serve another worktree."""
    return WORKTREE_BUCKET_PREFIX + database.removeprefix(WORKTREE_DATABASE_PREFIX).replace(
        "_", "-"
    )


def is_local_database_host(host: str | None) -> bool:
    """Decide whether a database host is the Postgres compose.yml publishes on this machine.

    Any other host may hold someone's real data. No host is not local: asyncpg then reads
    PGHOST, which may name any server.
    """
    if not host:
        return False
    if host.lower() == "localhost":
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def normalize_database_url(url: str) -> str:
    """Rewrite a libpq-style Postgres URL, as hosts print it, into one asyncpg accepts.

    asyncpg spells the TLS mode `ssl` where libpq spells it `sslmode`, and it rejects
    libpq-only options such as `channel_binding` outright.

    Raises:
        ValueError: The query names the server or the database, which must come only from
            the host and path that the guards read, or the path names no database, which
            asyncpg then takes from PGDATABASE.
    """
    parts = urlsplit(url)
    if not parts.path.strip("/"):
        msg = "the database URL must name a database in its path"
        raise ValueError(msg)
    scheme = "postgresql+asyncpg" if parts.scheme in _LIBPQ_SCHEMES else parts.scheme
    pairs = parse_qsl(parts.query, keep_blank_values=True)
    overrides = sorted({key for key, _ in pairs if key.lower() in _TARGET_QUERY_KEYS})
    if overrides:
        msg = (
            f"the database URL may not set {', '.join(overrides)} in its query;"
            " name the server and database in the host and path"
        )
        raise ValueError(msg)
    query = [
        ("ssl" if key == "sslmode" else key, value)
        for key, value in pairs
        if key != "channel_binding"
    ]
    return urlunsplit((scheme, parts.netloc, parts.path, urlencode(query), parts.fragment))


@dataclass(frozen=True)
class DatabaseTarget:
    """The server and database a connection string reaches."""

    host: str | None
    name: str


@lru_cache
def database_target(url: str) -> DatabaseTarget:
    """Read the server and database the engine connects to, for a guard to check.

    The engine's own parser decides, so a guard sees the decoded path and never a netloc
    that the query overrides.

    Raises:
        ValueError: The query names the server or the database, or the engine cannot
            parse the URL.
    """
    # Deferred so the ops commands that never read the target skip loading SQLAlchemy.
    from sqlalchemy.dialects.postgresql.asyncpg import dialect  # noqa: PLC0415
    from sqlalchemy.engine import make_url  # noqa: PLC0415
    from sqlalchemy.exc import ArgumentError  # noqa: PLC0415

    try:
        parsed = make_url(normalize_database_url(url))
    except ArgumentError:
        msg = "the database URL does not parse"
        raise ValueError(msg) from None
    _, kwargs = dialect().create_connect_args(parsed)
    host = kwargs.get("host")
    return DatabaseTarget(host=str(host) if host else None, name=str(kwargs.get("database") or ""))


def _missing_member(members: dict[str, str]) -> str | None:
    """Name the first empty member of a credential set that has another member set."""
    if not any(members.values()):
        return None
    for name, value in members.items():
        if not value:
            return f"{name} is unset"
    return None


def load_apple_p256_key(pem: str) -> ec.EllipticCurvePrivateKey:
    """Parse an Apple signing key, such as the Apple Music or Sign in with Apple key.

    Apple issues each of these `.p8` keys as an EC P-256 private key.

    Args:
        pem: The PEM text of the key.

    Returns:
        ec.EllipticCurvePrivateKey: The parsed key.

    Raises:
        ValueError: If the text is not a PEM private key on the P-256 curve. The message
            never carries the key text.
    """
    try:
        key = load_pem_private_key(pem.encode(), password=None)
    except (ValueError, TypeError, UnsupportedAlgorithm):
        msg = "is not a PEM private key"
        raise ValueError(msg) from None
    if not isinstance(key, ec.EllipticCurvePrivateKey) or not isinstance(key.curve, ec.SECP256R1):
        msg = "is not an EC P-256 key"
        raise ValueError(msg)  # noqa: TRY004 -- settings validation reports every unusable key alike
    return key


def _check_apple_key(env_name: str, key: SecretStr) -> None:
    """Refuse an Apple key setting that does not parse, naming the variable but never the key.

    Raises:
        ValueError: If `key` is not a PEM EC P-256 private key.
    """
    try:
        load_apple_p256_key(key.get_secret_value())
    except ValueError as error:
        msg = f"{env_name} {error}"
        raise ValueError(msg) from None


class DatabaseSettings(BaseSettings):
    """The database URL alone, for a tool such as the migrations that serves no request.

    A migration step runs with the database URL and none of the API's other settings, so it
    must not meet the checks that refuse a hosted API without them.
    """

    model_config = SettingsConfigDict(
        env_prefix="CROSSTUNE_",
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
        # A validation error otherwise prints part of the input, which holds every secret.
        hide_input_in_errors=True,
    )

    # Hidden from repr because the URL carries the password; it stays a plain str since
    # the engine, migrations, and the e2e guard all read it as one.
    database_url: str = Field(
        default="postgresql+asyncpg://crosstune:crosstune@localhost:5432/crosstune", repr=False
    )

    @field_validator("database_url")
    @classmethod
    def _normalize_database_url(cls, value: str) -> str:
        """Hand asyncpg the URL shape it accepts, whatever shape the host printed."""
        return normalize_database_url(value)


class Settings(DatabaseSettings):
    """Environment settings that refuse to build when hosted auth or storage config is unsafe."""

    environment: str = "development"
    geoip_path: Path = Path("/app/geo/dbip-country-lite.mmdb")
    debug: bool = False
    testdata_enabled: bool = False
    testdata_email_domain: str = ""
    clerk_issuer: str = ""
    clerk_authorized_parties: list[str] = []
    clerk_authorized_party_regex: str = ""
    clerk_webhook_secret: SecretStr = SecretStr("")
    clerk_secret_key: SecretStr = SecretStr("")
    # Turn on once every trusted Clerk instance's session token carries `email_verified`.
    clerk_require_email_verified: bool = False
    # Sent by the web Worker and by a Cloudflare rule, to prove a request came through them.
    # Unset, the API trusts neither's IP header.
    proxy_secret: SecretStr = SecretStr("")
    resend_api_key: SecretStr = SecretStr("")
    email_from: str = "Crosstune <no-reply@mail.crosstune.app>"
    web_origin: str = "https://my.crosstune.app"
    sentry_dsn: str = ""
    posthog_api_host: str = "https://us.posthog.com"
    posthog_project_id: str = ""
    posthog_person_delete_key: SecretStr = SecretStr("")
    revenuecat_project_id: str = ""
    revenuecat_secret_key: SecretStr = SecretStr("")
    revenuecat_webhook_auth: SecretStr = SecretStr("")
    stripe_cancel_key: SecretStr = SecretStr("")
    # Off in production, so a purchase made with Stripe test money never grants Premium there.
    billing_accept_sandbox_stripe: bool = False
    # How long after an account deletion the PostHog person is deleted again: the second
    # pass catches events a client sent just before the account went, and the later ones
    # catch events a device that was offline queued and uploads once it is back.
    posthog_second_delete_seconds: float = 600.0
    posthog_third_delete_seconds: float = 86_400.0
    posthog_fourth_delete_seconds: float = 604_800.0
    link_resolve_timeout_seconds: float = 5.0
    slippery_hill_link_fill: bool = False
    link_resolves_per_minute: int = 30
    # Counted in the outbound requests one account's searches cause, not in searches:
    # a TIDAL search costs two, and a search that calls no service costs one.
    link_searches_per_minute: int = 20
    # A token bucket per music service, shared by every account's searches, since each
    # service limits the app's credential. TIDAL answers 429 past about 7 requests in 1.5 s,
    # and a bucket allows at most burst + rate * 1.5 requests in any 1.5 s. Apple Music and
    # Internet Archive publish no limit; theirs let one account spend its whole minute at once.
    tidal_search_burst: int = 4
    tidal_search_requests_per_second: float = 1.5
    # One count of every TIDAL request the app makes, search and playlists together. Search is
    # counted on it and never refused by it. A playlist read goes out only when it has a token
    # left, so no playlist read takes the app past 4 + 2.0 * 1.5 = 7 requests in 1.5 s.
    tidal_total_burst: int = 4
    tidal_total_requests_per_second: float = 2.0
    apple_music_search_burst: int = 20
    apple_music_search_requests_per_second: float = 5.0
    internet_archive_search_burst: int = 20
    internet_archive_search_requests_per_second: float = 5.0
    # The search for the Apple app with no account. Callers are anonymous, so each install
    # has its own limit and all installs share one, counted in outbound requests like the
    # account limit. Their service budgets are separate from the accounts' and a fraction
    # of them, so anonymous searches cannot starve signed-in ones.
    public_searches_per_minute_per_install: int = 10
    public_searches_per_minute: int = 120
    public_search_tidal_burst: int = 2
    public_search_tidal_requests_per_second: float = 0.5
    public_search_apple_music_burst: int = 6
    public_search_apple_music_requests_per_second: float = 1.6
    public_search_internet_archive_burst: int = 6
    public_search_internet_archive_requests_per_second: float = 1.6
    place_searches_per_minute: int = 60
    # Each MapKit JS token or signed snapshot spends the operator's Apple Maps quota.
    mapkit_tokens_per_minute: int = 10
    place_snapshots_per_minute: int = 120
    recording_retries_per_minute: int = 10
    account_status_checks_per_hour: int = 20
    # Per recording, for the upload confirm that takes a slot's token in place of sign-in.
    upload_token_confirms_per_minute: int = 30
    # Reverse geocodes the job runner makes for one account; the rest wait their turn.
    place_lookups_per_minute: int = 30
    # Apple's free daily quota is shared by every user and the per-minute limits reset when
    # the process sleeps, so each kind of Maps use also has a daily budget, kept in Postgres,
    # per account and for the whole team. The team budgets stay below Apple's daily limits.
    place_service_calls_per_user_per_day: PositiveInt = 300
    place_service_calls_per_day: PositiveInt = 20_000
    mapkit_tokens_per_user_per_day: PositiveInt = 60
    mapkit_tokens_per_day: PositiveInt = 3_000
    place_snapshots_per_user_per_day: PositiveInt = 300
    place_snapshots_per_day: PositiveInt = 20_000
    billing_refreshes_per_minute: int = 10
    # How long a request waits on its account's lock before answering 429, and how many
    # requests that wait on that lock one account may have in flight at once.
    request_lock_timeout_seconds: float = 2.0
    concurrent_locking_requests_per_user: int = 4
    # The API's database pool. A request that waits on a lock holds a connection.
    db_pool_size: PositiveInt = 5
    db_max_overflow: NonNegativeInt = 10
    db_pool_timeout_seconds: PositiveFloat = 30.0
    # How long one statement of a sync push may run, its row lock waits included, before
    # the push answers 429. The slowest statement of a full push stays far below it.
    push_statement_timeout_seconds: PositiveFloat = 10.0
    apple_team_id: str = ""
    apple_music_key_id: str = ""
    apple_music_private_key: SecretStr = SecretStr("")
    apple_maps_key_id: str = ""
    apple_maps_private_key: SecretStr = SecretStr("")
    sign_in_with_apple_key_id: str = ""
    sign_in_with_apple_private_key: SecretStr = SecretStr("")
    tidal_client_id: str = ""
    tidal_client_secret: SecretStr = SecretStr("")
    # Unset, both kinds of AI reading are unavailable.
    anthropic_api_key: SecretStr = SecretStr("")
    import_photo_model: str = "claude-sonnet-5-6"
    import_photo_effort: ModelEffort = "low"
    import_text_model: str = "claude-haiku-5-5"
    import_text_effort: ModelEffort = "medium"
    import_read_timeout_seconds: PositiveFloat = 120.0
    # What a free account or install gets in total, ever, photos and texts together. A read that
    # Claude did not answer is returned to it, and still counts toward the daily limits.
    import_free_reads: NonNegativeInt = 3
    # Daily limits reset at midnight UTC, the month's on the 1st. 0 turns that reading off. The
    # daily limit of an account is for the free plan and Premium, the monthly one for Premium. A
    # photo that Claude did not answer counts toward the daily limits, not the monthly one.
    import_photo_pages_per_account_per_day: NonNegativeInt = 40
    import_photo_pages_per_premium_account_per_month: NonNegativeInt = 100
    import_photo_pages_per_install_per_day: NonNegativeInt = 40
    import_photo_pages_without_account_per_day: NonNegativeInt = 150
    import_photo_pages_per_day: NonNegativeInt = 500
    import_texts_per_account_per_day: NonNegativeInt = 20
    import_texts_per_install_per_day: NonNegativeInt = 20
    import_texts_without_account_per_day: NonNegativeInt = 500
    import_texts_per_day: NonNegativeInt = 2000
    # The memory budget of AI reads: 560 MB, for the bodies being received and the reads that run.
    # A read holds one slot from before its body is received until its answer is ready. It keeps
    # its photo in memory as the request, the parsed text, and the request to Claude: at most
    # about 40 MB. The two shared limits below add up to 14 slots.
    # The apps send two pages at a time, so one caller has room for two devices. Anyone can
    # invent an install ID, so installs share fewer than accounts do.
    concurrent_import_reads_per_caller: PositiveInt = 4
    concurrent_import_reads_with_account: PositiveInt = 8
    concurrent_import_reads_without_account: PositiveInt = 6
    import_playlist_reads_per_minute: int = 30
    import_playlist_reads_per_minute_per_install: int = 10
    # All installs together, since a caller with no account can invent an install ID.
    import_playlist_reads_per_minute_without_account: int = 60
    # Budgets of their own, so reading a playlist never spends what search needs. Apple gives
    # 300 tracks in one request, so its rate never slows one person.
    import_playlist_apple_music_burst: int = 5
    import_playlist_apple_music_requests_per_second: float = 5.0
    public_import_playlist_apple_music_burst: int = 2
    public_import_playlist_apple_music_requests_per_second: float = 1.0
    import_playlist_tidal_burst: int = 1
    import_playlist_tidal_requests_per_second: float = 1.0
    public_import_playlist_tidal_burst: int = 1
    public_import_playlist_tidal_requests_per_second: float = 0.5
    link_resolve_batch_per_hour: int = 500
    # Lookups use the few threads that name lookups, page parsing, and storage share across the
    # whole API, so batches together may take only some of them. A batch over that limit waits.
    concurrent_link_resolve_batches_per_user: PositiveInt = 2
    concurrent_link_resolve_batch_lookups: PositiveInt = 10
    pull_page_size: int = 500
    max_request_body_bytes: int = 33_554_432
    r2_account_id: str = ""
    storage_bucket: str = ""
    storage_access_key_id: str = ""
    storage_secret_access_key: SecretStr = SecretStr("")
    storage_prefix: str = ""
    local_storage_endpoint_url: str = ""
    local_storage_browser_endpoint_url: str = ""
    premium_quota_bytes: int = 3_000_000_000
    storage_addon_bytes: int = 50_000_000_000
    free_recording_limit: int = 5
    free_quota_bytes: int = 100_000_000
    recording_max_file_bytes: int = 50_000_000
    # A split parent uploads its whole original, up to MAX_SPLIT_SOURCE_MS long: 12 h at the
    # highest capture rate either client uses (160 kbps per channel, stereo: 320 kbps) is
    # 43,200 s x 40,000 B/s = 1.728 GB, plus room for the container.
    recording_split_parent_max_file_bytes: int = 1_800_000_000
    scan_max_file_bytes: int = 5_242_880
    # Each sweep wakes the database and lists the whole bucket, so an idle app pays
    # for it; orphans are garbage, so a late sweep costs nothing.
    orphan_sweep_seconds: float = 43_200.0
    # How long a split piece may wait on the server for its parent's split to arrive before
    # the runner fails it: as long as a device offline mid-sync may take to push the rest.
    split_piece_grace_seconds: float = 604_800.0
    # Apple builds below this `major.minor.patch` get 426; empty blocks nothing.
    apple_min_version: str = ""

    @property
    def database_host(self) -> str | None:
        """The server the engine connects to, or None when the URL names no host."""
        return database_target(self.database_url).host

    @property
    def database_name(self) -> str:
        """The database the engine connects to."""
        return database_target(self.database_url).name

    @property
    def e2e_database(self) -> bool:
        """Whether this API is bound to a database the end-to-end suite owns and resets.

        The suite refuses an API that is bound to anything else, because its fixtures would
        land in a database someone else fills by hand.
        """
        return self.database_name.endswith("_e2e")

    @property
    def worktree_database(self) -> bool:
        """Whether this API is bound to the database of one git worktree, not the main checkout's."""
        return self.database_name.startswith(WORKTREE_DATABASE_PREFIX)

    @property
    def local_database(self) -> bool:
        """Whether the database runs on this machine, as every local checkout's does."""
        return is_local_database_host(self.database_host)

    @property
    def hosted(self) -> bool:
        """Whether this API may serve someone other than the developer at this machine.

        A production or pull request environment is hosted wherever its database runs,
        and any environment is hosted on a database off this machine.
        """
        named = self.environment == "production" or self.environment.startswith("pr-")
        return named or not self.local_database

    @property
    def storage_endpoint(self) -> str:
        """The S3 endpoint: the configured one, or the R2 endpoint of the account."""
        return (
            self.local_storage_endpoint_url
            or f"https://{self.r2_account_id}.r2.cloudflarestorage.com"
        )

    @property
    def storage_configured(self) -> bool:
        """Whether every storage setting is present. Without them the store stays unbuilt."""
        return bool(
            (self.r2_account_id or self.local_storage_endpoint_url)
            and self.storage_bucket
            and self.storage_access_key_id
            and self.storage_secret_access_key.get_secret_value()
        )

    @property
    def apple_music_configured(self) -> bool:
        """Whether the Apple Music developer key is complete."""
        return bool(
            self.apple_team_id
            and self.apple_music_key_id
            and self.apple_music_private_key.get_secret_value()
        )

    @property
    def apple_maps_configured(self) -> bool:
        """Whether the Apple Maps key is complete."""
        return bool(
            self.apple_team_id
            and self.apple_maps_key_id
            and self.apple_maps_private_key.get_secret_value()
        )

    @property
    def sign_in_with_apple_configured(self) -> bool:
        """Whether the Sign in with Apple key is complete."""
        return bool(
            self.apple_team_id
            and self.sign_in_with_apple_key_id
            and self.sign_in_with_apple_private_key.get_secret_value()
        )

    @property
    def tidal_configured(self) -> bool:
        """Whether the TIDAL client credentials are complete."""
        return bool(self.tidal_client_id and self.tidal_client_secret.get_secret_value())

    @property
    def posthog_configured(self) -> bool:
        """Whether the PostHog project and its person-delete key are both set."""
        return bool(self.posthog_project_id and self.posthog_person_delete_key.get_secret_value())

    @property
    def revenuecat_configured(self) -> bool:
        """Whether the RevenueCat project and its secret key are both set."""
        return bool(self.revenuecat_project_id and self.revenuecat_secret_key.get_secret_value())

    @property
    def mail_configured(self) -> bool:
        """Whether the Resend API key is set."""
        return bool(self.resend_api_key.get_secret_value())

    @property
    def stripe_configured(self) -> bool:
        """Whether the Stripe key that cancels subscriptions is set."""
        return bool(self.stripe_cancel_key.get_secret_value())

    @field_validator("clerk_authorized_party_regex")
    @classmethod
    def _validate_regex(cls, value: str, info: ValidationInfo) -> str:
        """Fail fast on a bad pattern, rather than 500 every request that reaches it."""
        if value:
            try:
                re.compile(value)
            except re.error as exc:
                msg = f"{info.field_name} is not a valid regular expression"
                raise ValueError(msg) from exc
        return value

    @field_validator("apple_min_version")
    @classmethod
    def _validate_apple_min_version(cls, value: str, info: ValidationInfo) -> str:
        """Fail at startup on a typo, rather than silently blocking nothing."""
        if value and parse_version(value) is None:
            msg = f"{info.field_name} is not a version such as 1.2.3"
            raise ValueError(msg)
        return value

    @property
    def apple_min(self) -> Version | None:
        """The Apple version floor, or None when none is set."""
        return parse_version(self.apple_min_version)

    @property
    def clerk_jwks_url(self) -> str:
        """JWKS endpoint derived from the issuer."""
        return f"{self.clerk_issuer.rstrip('/')}/.well-known/jwks.json"

    @model_validator(mode="after")
    def _require_clerk_checks(self) -> Self:
        """Refuse a hosted environment that would accept tokens without checking them fully.

        With no issuer every token is refused, and with no authorized party a token
        issued to any site on the Clerk instance is accepted. With no webhook secret
        every Clerk webhook is refused, so an account deleted in Clerk is never purged
        here. Only work that is not hosted is exempt.
        """
        if not self.hosted:
            return self
        where = (
            self.environment
            if self.local_database
            else f"{self.environment} on the database at {self.database_host or 'PGHOST'}"
        )
        if not self.clerk_issuer:
            msg = f"{where} needs CROSSTUNE_CLERK_ISSUER"
            raise ValueError(msg)
        if not self.clerk_secret_key.get_secret_value():
            msg = f"{where} needs CROSSTUNE_CLERK_SECRET_KEY"
            raise ValueError(msg)
        if not self.clerk_webhook_secret.get_secret_value():
            msg = f"{where} needs CROSSTUNE_CLERK_WEBHOOK_SECRET"
            raise ValueError(msg)
        if not (self.clerk_authorized_parties or self.clerk_authorized_party_regex):
            msg = (
                f"{where} needs CROSSTUNE_CLERK_AUTHORIZED_PARTIES "
                "or CROSSTUNE_CLERK_AUTHORIZED_PARTY_REGEX"
            )
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _leave_connections_for_other_accounts(self) -> Self:
        """Refuse a pool that one account's requests in flight could fill on their own."""
        if self.db_pool_size + self.db_max_overflow <= self.concurrent_locking_requests_per_user:
            msg = (
                "CROSSTUNE_DB_POOL_SIZE plus CROSSTUNE_DB_MAX_OVERFLOW must exceed "
                "CROSSTUNE_CONCURRENT_LOCKING_REQUESTS_PER_USER"
            )
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _confine_storage(self) -> Self:
        """Refuse to start with storage another environment's database also deletes from.

        Every sweep and purge acts on what this database says, so an API that can
        reach another environment's keys deletes that environment's audio.
        """
        problem = self._storage_problem()
        if problem:
            msg = f"unsafe storage settings: {problem}"
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _require_whole_music_credentials(self) -> Self:
        """Refuse half a credential set or an unusable key, which would fail every search."""
        problem = self._music_credentials_problem()
        if problem:
            msg = f"incomplete music service credentials: {problem}"
            raise ValueError(msg)
        if self.apple_music_configured:
            _check_apple_key(
                env_name="CROSSTUNE_APPLE_MUSIC_PRIVATE_KEY", key=self.apple_music_private_key
            )
        return self

    @model_validator(mode="after")
    def _require_whole_apple_maps_settings(self) -> Self:
        """Refuse half an Apple Maps key or an unusable one, which would fail every place lookup."""
        problem = self._apple_key_problem(
            {
                "CROSSTUNE_APPLE_MAPS_KEY_ID": self.apple_maps_key_id,
                "CROSSTUNE_APPLE_MAPS_PRIVATE_KEY": self.apple_maps_private_key.get_secret_value(),
            }
        )
        if problem:
            msg = f"incomplete Apple Maps settings: {problem}"
            raise ValueError(msg)
        if self.apple_maps_configured:
            _check_apple_key(
                env_name="CROSSTUNE_APPLE_MAPS_PRIVATE_KEY", key=self.apple_maps_private_key
            )
        return self

    @model_validator(mode="after")
    def _require_whole_sign_in_with_apple_settings(self) -> Self:
        """Refuse half a Sign in with Apple key or an unusable one, which would fail every revocation."""
        problem = self._apple_key_problem(
            {
                "CROSSTUNE_SIGN_IN_WITH_APPLE_KEY_ID": self.sign_in_with_apple_key_id,
                "CROSSTUNE_SIGN_IN_WITH_APPLE_PRIVATE_KEY": self.sign_in_with_apple_private_key.get_secret_value(),
            }
        )
        if problem:
            msg = f"incomplete Sign in with Apple settings: {problem}"
            raise ValueError(msg)
        if self.sign_in_with_apple_configured:
            _check_apple_key(
                env_name="CROSSTUNE_SIGN_IN_WITH_APPLE_PRIVATE_KEY",
                key=self.sign_in_with_apple_private_key,
            )
        return self

    @model_validator(mode="after")
    def _require_whole_posthog_settings(self) -> Self:
        """Refuse half the PostHog settings, which would leave account deletion unable to erase analytics."""
        problem = _missing_member(
            {
                "CROSSTUNE_POSTHOG_PROJECT_ID": self.posthog_project_id,
                "CROSSTUNE_POSTHOG_PERSON_DELETE_KEY": self.posthog_person_delete_key.get_secret_value(),
            }
        )
        if problem:
            msg = f"incomplete PostHog settings: {problem}"
            raise ValueError(msg)
        # The job runner, which runs the queued analytics deletions, is built only with storage.
        if self.posthog_configured and not self.storage_configured:
            msg = "PostHog settings need storage, or deleted accounts' analytics data is never deleted"
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _require_whole_billing_settings(self) -> Self:
        """Refuse half the RevenueCat settings, which would leave purchases unreadable."""
        problem = _missing_member(
            {
                "CROSSTUNE_REVENUECAT_PROJECT_ID": self.revenuecat_project_id,
                "CROSSTUNE_REVENUECAT_SECRET_KEY": self.revenuecat_secret_key.get_secret_value(),
            }
        )
        if problem:
            msg = f"incomplete RevenueCat settings: {problem}"
            raise ValueError(msg)
        return self

    def _music_credentials_problem(self) -> str | None:
        return self._apple_key_problem(
            {
                "CROSSTUNE_APPLE_MUSIC_KEY_ID": self.apple_music_key_id,
                "CROSSTUNE_APPLE_MUSIC_PRIVATE_KEY": self.apple_music_private_key.get_secret_value(),
            }
        ) or _missing_member(
            {
                "CROSSTUNE_TIDAL_CLIENT_ID": self.tidal_client_id,
                "CROSSTUNE_TIDAL_CLIENT_SECRET": self.tidal_client_secret.get_secret_value(),
            }
        )

    def _apple_key_problem(self, key: dict[str, str]) -> str | None:
        # The team ID is shared, so it may be set by itself; each key needs it.
        problem = _missing_member(key)
        if problem is None and any(key.values()) and not self.apple_team_id:
            return "CROSSTUNE_APPLE_TEAM_ID is unset"
        return problem

    def _storage_problem(self) -> str | None:
        return self._prefix_problem() or self._browser_endpoint_problem() or self._scope_problem()

    def _browser_endpoint_problem(self) -> str | None:
        if self.local_storage_browser_endpoint_url and not self.local_storage_endpoint_url:
            return "CROSSTUNE_LOCAL_STORAGE_BROWSER_ENDPOINT_URL needs CROSSTUNE_LOCAL_STORAGE_ENDPOINT_URL"
        return None

    def _prefix_problem(self) -> str | None:
        env = self.environment
        if self.storage_prefix and not self.storage_prefix.endswith("/"):
            return f"CROSSTUNE_STORAGE_PREFIX {self.storage_prefix!r} must end in /"
        if env in _HOSTED_WITHOUT_PREFIX and self.storage_prefix:
            return f"{env} owns its whole bucket and takes no CROSSTUNE_STORAGE_PREFIX"
        return None

    def _scope_problem(self) -> str | None:
        if not self.storage_configured:
            return None
        return (
            self._pr_prefix_problem()
            or self._bucket_problem()
            or self._e2e_problem()
            or self._worktree_problem()
            or self._endpoint_problem()
        )

    def _pr_prefix_problem(self) -> str | None:
        env = self.environment
        if env.startswith("pr-") and self.storage_prefix != f"{env}/":
            return f"{env} must set CROSSTUNE_STORAGE_PREFIX to {env}/"
        return None

    def _bucket_problem(self) -> str | None:
        env = self.environment
        bucket = self.storage_bucket
        if bucket == PRODUCTION_BUCKET and env != "production":
            return f"only production may use {PRODUCTION_BUCKET}"
        if env == "production" and bucket != PRODUCTION_BUCKET:
            return f"production must use {PRODUCTION_BUCKET}"
        if bucket == PREVIEW_BUCKET and not env.startswith("pr-"):
            return f"only pr-<number> environments may use {PREVIEW_BUCKET}"
        if env.startswith("pr-") and bucket != PREVIEW_BUCKET:
            return f"{env} must use {PREVIEW_BUCKET}"
        # Narrower than `hosted`: a URL with no host reaches whatever PGHOST names, often
        # this machine, so only a named remote host may use the development bucket.
        hosted_development = (
            env == "development"
            and not self.local_storage_endpoint_url
            and self.database_host is not None
            and not self.local_database
        )
        if bucket == DEV_BUCKET and not hosted_development:
            return f"only hosted development may use {DEV_BUCKET}"
        return None

    def _e2e_problem(self) -> str | None:
        if self.e2e_database and not self.local_storage_endpoint_url:
            return (
                "an e2e database may only use local storage (CROSSTUNE_LOCAL_STORAGE_ENDPOINT_URL)"
            )
        if self.e2e_database and self.storage_bucket != E2E_BUCKET:
            return f"an e2e database must use {E2E_BUCKET}"
        if self.storage_bucket == E2E_BUCKET and not self.e2e_database:
            return f"only an e2e database may use {E2E_BUCKET}"
        return None

    def _worktree_problem(self) -> str | None:
        bucket = self.storage_bucket
        if self.worktree_database:
            if not WORKTREE_SLUG.fullmatch(
                self.database_name.removeprefix(WORKTREE_DATABASE_PREFIX)
            ):
                return f"a worktree database name has only a-z, 0-9, and _ after {WORKTREE_DATABASE_PREFIX}"
            if not self.local_storage_endpoint_url:
                return "a worktree database may only use local storage (CROSSTUNE_LOCAL_STORAGE_ENDPOINT_URL)"
            expected = worktree_bucket(self.database_name)
            if bucket != expected:
                return f"the worktree database {self.database_name} must use {expected}"
        elif bucket.startswith(WORKTREE_BUCKET_PREFIX):
            return f"only a worktree database may use {bucket}"
        return None

    def _endpoint_problem(self) -> str | None:
        env = self.environment
        if self.local_storage_endpoint_url and env != "development" and not self.e2e_database:
            return f"CROSSTUNE_LOCAL_STORAGE_ENDPOINT_URL is for local work, not {env}"
        return None


@lru_cache
def get_settings() -> Settings:
    """Process-wide settings, built once."""
    return Settings()
