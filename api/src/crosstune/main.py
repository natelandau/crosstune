"""FastAPI application factory."""

from __future__ import annotations

import asyncio
import logging
from contextlib import asynccontextmanager
from typing import TYPE_CHECKING, Any, get_args

import sentry_sdk
from fastapi import FastAPI
from fastapi.middleware.gzip import GZipMiddleware
from sentry_sdk.integrations.anthropic import AnthropicIntegration
from sentry_sdk.integrations.logging import (
    LoggingIntegration,
    ignore_logger,
    ignore_logger_for_events,
)

from crosstune import __version__
from crosstune.analytics.posthog import PostHogPersons
from crosstune.auth.account_created import AccountCreatedHeader
from crosstune.auth.jwks import JwksCache
from crosstune.billing.clients import make_mailer, make_revenuecat, make_stripe
from crosstune.billing.router import router as billing_router
from crosstune.body import API_PREFIX, RequestBodyLimit
from crosstune.client_versions import RecordedClientVersions
from crosstune.config import Settings, get_settings
from crosstune.db.engine import IdlePoolCloser, make_engine, make_sessionmaker
from crosstune.error_reports import (
    DATA_COLLECTION,
    IN_APP_PACKAGE,
    before_send,
    before_send_span,
    redacted_repr,
)
from crosstune.errors import install_error_handlers
from crosstune.geo import load_reader
from crosstune.http import public_only_client
from crosstune.imports.allowance import ReadSlots, install_limiters
from crosstune.imports.playlists import playlist_budget
from crosstune.imports.reader import make_tune_reader
from crosstune.imports.router import public_router as public_imports_router
from crosstune.imports.router import router as imports_router
from crosstune.jobs.media import hide_from_media_tools
from crosstune.jobs.runner import JobRunner
from crosstune.links.router import public_router as public_links_router
from crosstune.links.router import router as links_router
from crosstune.links.search.backoff import Backoff
from crosstune.links.search.budget import OutboundBudget, TokenBucket
from crosstune.links.search.registry import SearchTokens
from crosstune.links.search.registry import adapters as search_adapters
from crosstune.logging import configure_logging
from crosstune.no_store import NoStore
from crosstune.places.maps import configured_maps
from crosstune.places.router import router as places_router
from crosstune.ratelimit import ConcurrencyLimiter, RateLimiter
from crosstune.recordings.router import router as recordings_router
from crosstune.region import router as region_router
from crosstune.request_log import REQUEST_LOGGER, RequestLog, install_limit_logging
from crosstune.scans.router import router as scans_router
from crosstune.schemas.common import MAX_CASCADED_ROWS
from crosstune.schemas.rows import (
    PlayEventData,
    PracticeSessionData,
    RecordingData,
    ScanViewData,
)
from crosstune.storage.prefixed import PrefixedStore
from crosstune.storage.r2 import R2Store
from crosstune.sync.router import router as sync_router
from crosstune.sync.tables import TABLE_ORDER, TABLES, CascadeAction, cascade_edges
from crosstune.trace_header import TraceIDHeader
from crosstune.users.apple import AppleRestSignIn
from crosstune.users.clerk import ClerkBackendUsers
from crosstune.users.router import router as users_router
from crosstune.users.status_router import router as account_status_router
from crosstune.version_gate import VersionGate
from crosstune.vocabulary import TOMBSTONE_URL, VIOLIN_TUNINGS, Provider

if TYPE_CHECKING:
    from collections.abc import AsyncGenerator

    from crosstune.storage.store import ObjectStore

log = logging.getLogger(__name__)


def _build_clerk_users(app: FastAPI, settings: Settings) -> None:
    """Set app.state.clerk_users when a secret key is configured and nothing built it yet."""
    if app.state.clerk_users is None and settings.clerk_secret_key.get_secret_value():
        app.state.clerk_users = ClerkBackendUsers(
            app.state.http_client, settings.clerk_secret_key.get_secret_value()
        )


def _build_apple_sign_in(app: FastAPI, settings: Settings) -> None:
    """Set app.state.apple_sign_in when the key is complete and nothing built it yet."""
    if app.state.apple_sign_in is not None:
        return
    if not settings.sign_in_with_apple_configured:
        log.info("Sign in with Apple revocation is off: no key configured")
        return
    app.state.apple_sign_in = AppleRestSignIn(
        app.state.http_client,
        team_id=settings.apple_team_id,
        key_id=settings.sign_in_with_apple_key_id,
        private_key=settings.sign_in_with_apple_private_key.get_secret_value(),
    )


def _build_maps(app: FastAPI, settings: Settings) -> None:
    """Set app.state.maps when the Apple Maps key is complete and nothing built it yet."""
    if app.state.maps is not None:
        return
    app.state.maps = configured_maps(settings)
    if app.state.maps is None:
        log.info("Place names are off: no Apple Maps key configured")


def _build_mailer(app: FastAPI, settings: Settings) -> None:
    """Set app.state.mailer when a Resend key is configured and nothing built it yet."""
    if app.state.mailer is None:
        app.state.mailer = make_mailer(app.state.http_client, settings)


def _build_billing_clients(app: FastAPI, settings: Settings) -> None:
    """Set app.state.revenuecat and app.state.stripe when configured and nothing built them yet."""
    if app.state.revenuecat is None:
        app.state.revenuecat = make_revenuecat(app.state.http_client, settings)
    if app.state.stripe is None:
        app.state.stripe = make_stripe(app.state.http_client, settings)


def _build_analytics_persons(app: FastAPI, settings: Settings) -> None:
    """Set app.state.analytics_persons when PostHog is configured and nothing built it yet."""
    if app.state.analytics_persons is None and settings.posthog_configured:
        app.state.analytics_persons = PostHogPersons(
            app.state.http_client,
            settings.posthog_project_id,
            settings.posthog_person_delete_key.get_secret_value(),
            base_url=settings.posthog_api_host,
        )


def make_object_store(settings: Settings) -> ObjectStore | None:
    """The bucket the settings name, or None when storage is not configured."""
    if not settings.storage_configured:
        return None
    store: ObjectStore = R2Store(
        endpoint_url=settings.storage_endpoint,
        bucket=settings.storage_bucket,
        access_key_id=settings.storage_access_key_id,
        secret_access_key=settings.storage_secret_access_key.get_secret_value(),
        browser_endpoint_url=settings.local_storage_browser_endpoint_url,
    )
    if settings.storage_prefix:
        store = PrefixedStore(store, settings.storage_prefix)
    return store


def _build_object_store(app: FastAPI, settings: Settings) -> None:
    """Set app.state.object_store when storage is configured and nothing built it yet."""
    if app.state.object_store is None:
        app.state.object_store = make_object_store(settings)


def _build_geo(app: FastAPI, settings: Settings) -> None:
    """Set app.state.geo from the configured database when nothing built it yet."""
    if app.state.geo is None:
        app.state.geo = load_reader(settings.geoip_path)


def _install_search(app: FastAPI, settings: Settings) -> None:
    """Build the music search state every request shares: credentials, holds, and budget."""
    app.state.search_tokens = SearchTokens.from_settings(settings)
    app.state.search_backoff = Backoff()
    app.state.tidal_total = TokenBucket(
        burst=settings.tidal_total_burst, per_second=settings.tidal_total_requests_per_second
    )
    app.state.search_budget = OutboundBudget.from_settings(
        settings, tidal_total=app.state.tidal_total
    )
    app.state.search_adapters = search_adapters(
        settings, app.state.search_tokens, app.state.search_backoff, app.state.search_budget
    )
    # The same credentials and holds, since the services limit the app's credential, but a
    # budget of its own for searches from the app with no account.
    app.state.public_search_install_limiter = RateLimiter(
        limit=settings.public_searches_per_minute_per_install, window_seconds=60.0
    )
    app.state.public_search_limiter = RateLimiter(
        limit=settings.public_searches_per_minute, window_seconds=60.0
    )
    app.state.search_budget_public = OutboundBudget.from_public_settings(
        settings, tidal_total=app.state.tidal_total
    )
    app.state.search_adapters_public = search_adapters(
        settings,
        app.state.search_tokens,
        app.state.search_backoff,
        app.state.search_budget_public,
    )


def _install_ai_reads(app: FastAPI, settings: Settings) -> None:
    """Build the limits of AI reads that live in memory: each install's day, and reads at once."""
    app.state.import_install_limiters = install_limiters(settings)
    app.state.import_account_read_slots = ReadSlots(
        per_caller=settings.concurrent_import_reads_per_caller,
        together=settings.concurrent_import_reads_with_account,
    )
    app.state.import_install_read_slots = ReadSlots(
        per_caller=settings.concurrent_import_reads_per_caller,
        together=settings.concurrent_import_reads_without_account,
    )


def _install_link_batches(app: FastAPI, settings: Settings) -> None:
    """Build the limits of batch link lookups, per account and for all batches together."""
    app.state.link_resolve_batch_limiter = RateLimiter(
        limit=settings.link_resolve_batch_per_hour, window_seconds=3600.0
    )
    app.state.link_resolve_batch_slots = ConcurrencyLimiter(
        limit=settings.concurrent_link_resolve_batches_per_user
    )
    app.state.link_resolve_batch_lookup_slots = asyncio.Semaphore(
        settings.concurrent_link_resolve_batch_lookups
    )


def _install_playlist_reads(app: FastAPI, settings: Settings) -> None:
    """Build the limits, holds, and budgets of playlist reads, after the search's.

    They share the search's credentials and its count of all TIDAL requests.
    """
    # Apart from the search's holds, so a limited import never stops search.
    app.state.import_playlist_backoff = Backoff()
    app.state.import_playlist_limiter = RateLimiter(
        limit=settings.import_playlist_reads_per_minute, window_seconds=60.0
    )
    app.state.import_playlist_install_limiter = RateLimiter(
        limit=settings.import_playlist_reads_per_minute_per_install, window_seconds=60.0
    )
    # Every install shares it, since a caller can invent a new install ID for each request.
    app.state.import_playlist_public_limiter = RateLimiter(
        limit=settings.import_playlist_reads_per_minute_without_account, window_seconds=60.0
    )
    app.state.import_playlist_budget = playlist_budget(
        {
            Provider.APPLE_MUSIC: TokenBucket(
                burst=settings.import_playlist_apple_music_burst,
                per_second=settings.import_playlist_apple_music_requests_per_second,
            ),
            Provider.TIDAL: TokenBucket(
                burst=settings.import_playlist_tidal_burst,
                per_second=settings.import_playlist_tidal_requests_per_second,
            ),
        },
        tidal_total=app.state.tidal_total,
    )
    app.state.import_playlist_budget_public = playlist_budget(
        {
            Provider.APPLE_MUSIC: TokenBucket(
                burst=settings.public_import_playlist_apple_music_burst,
                per_second=settings.public_import_playlist_apple_music_requests_per_second,
            ),
            Provider.TIDAL: TokenBucket(
                burst=settings.public_import_playlist_tidal_burst,
                per_second=settings.public_import_playlist_tidal_requests_per_second,
            ),
        },
        tidal_total=app.state.tidal_total,
    )


def _publish_push_data_schemas(app: FastAPI) -> None:
    """Add the push-side data types to the document under their own names.

    A push's `data` field is typed as a plain object because each table validates its
    own shape by hand, so FastAPI's route walk never reaches these models on its own;
    the client generators still need them named and published. RecordingData carries the
    speed and pitch ranges vocabulary.py declares; the event data types are what a client
    writes for a play or a practice session.
    """
    generate = app.openapi

    def openapi() -> dict[str, Any]:
        first_build = app.openapi_schema is None
        schema = generate()
        if first_build:
            schemas = schema["components"]["schemas"]
            for model in (RecordingData, PlayEventData, PracticeSessionData, ScanViewData):
                model_schema = model.model_json_schema(ref_template="#/components/schemas/{model}")
                # setdefault, never overwrite: a data model's own schema is built in
                # validation mode, which shapes an optional nested field differently than
                # the serialization mode a route's response model uses, so filling in a
                # $def the document already has would reshape a schema other rows share.
                for name, definition in model_schema.pop("$defs", {}).items():
                    schemas.setdefault(name, definition)
                schemas[model.__name__] = model_schema
        return schema

    # Replacing the generator on the instance is FastAPI's documented extension point.
    app.openapi = openapi


def _publish_constants(app: FastAPI) -> None:
    """Add the fixed values a client compares against to the document, one schema each.

    No route's model carries these, so the client generators would otherwise have no
    source for them and each client would keep a hand copy.
    """
    generate = app.openapi

    def openapi() -> dict[str, Any]:
        first_build = app.openapi_schema is None
        schema = generate()
        if first_build:
            schemas = schema["components"]["schemas"]
            schemas["TombstoneUrl"] = {
                "type": "string",
                "const": TOMBSTONE_URL,
                "title": "TombstoneUrl",
                "description": "The URL a delete writes over a link's or an imported "
                "recording's address. It names no page.",
            }
            schemas["ViolinTunings"] = {
                "type": "array",
                "items": {"type": "string"},
                "const": list(VIOLIN_TUNINGS),
                "title": "ViolinTunings",
                "description": "The violin tunings a client offers by name, in the order it "
                "lists them.",
            }
            schemas["MaxCascadedRows"] = {
                "type": "integer",
                "const": MAX_CASCADED_ROWS,
                "title": "MaxCascadedRows",
                "description": "The most rows one change may name in `cascaded`. A push that "
                "holds a change over it is refused whole.",
            }
            schemas["CascadingTables"] = {
                "type": "array",
                "items": {"type": "string"},
                "const": [table for table in TABLE_ORDER if TABLES[table].children],
                "title": "CascadingTables",
                "description": "The tables whose deletes cascade to rows of other tables. "
                "A delete of one of their rows names the rows it deleted locally in "
                "`cascaded`, an empty list when none.",
            }
            schemas["CascadeEdge"] = {
                "type": "object",
                "properties": {
                    "parent": {"type": "string", "title": "Parent"},
                    "child": {"type": "string", "title": "Child"},
                    "column": {"type": "string", "title": "Column"},
                    "action": {
                        "type": "string",
                        "enum": list(get_args(CascadeAction)),
                        "title": "Action",
                    },
                },
                "required": ["parent", "child", "column", "action"],
                "title": "CascadeEdge",
                "description": "One step a client's delete walks: the rows of `child` whose "
                "`column` names the deleted `parent` row are deleted in turn, or, for "
                "`unfile`, kept with `column` cleared and no change queued.",
            }
            schemas["CascadeEdges"] = {
                "type": "array",
                "items": {"$ref": "#/components/schemas/CascadeEdge"},
                "const": cascade_edges(),
                "title": "CascadeEdges",
                "description": "Every step a client's delete walks, parents first. A client "
                "cascades its deletes from this list and never from a copy of its own.",
            }
        return schema

    app.openapi = openapi


# The share of requests whose timings go to Sentry: sync's, and every other API route's.
SYNC_TRACES_SAMPLE_RATE = 0.05
API_TRACES_SAMPLE_RATE = 0.01
_SYNC_PREFIX = f"{sync_router.prefix}/"


def traces_sampler(sampling_context: dict[str, Any]) -> float:
    """Pick which requests send their timings to Sentry, so API speed is seen in production.

    Args:
        sampling_context: Sentry's sampling context; a request's carries its ASGI scope.

    Returns:
        float: `SYNC_TRACES_SAMPLE_RATE` for a sync request, `API_TRACES_SAMPLE_RATE` for any
            other API request, and 0 for anything else, such as a health check.
    """
    scope = sampling_context.get("asgi_scope") or {}
    path = scope.get("path", "") if scope.get("type") == "http" else ""
    if path.startswith(_SYNC_PREFIX):
        return SYNC_TRACES_SAMPLE_RATE
    return API_TRACES_SAMPLE_RATE if path.startswith(API_PREFIX) else 0.0


def _add_middleware(app: FastAPI) -> None:
    """Add the middleware stack. The last one added runs first."""
    app.add_middleware(AccountCreatedHeader)
    app.add_middleware(RequestBodyLimit)
    # Outside RequestBodyLimit: a blocked request is answered before its body is checked.
    app.add_middleware(VersionGate)
    # Outside VersionGate and RequestBodyLimit, so the problems they answer with carry it too.
    # Starlette's ServerErrorMiddleware still wraps it.
    app.add_middleware(NoStore)
    app.add_middleware(TraceIDHeader)
    # Outside every other app middleware, so a request that one of them answers is logged too.
    app.add_middleware(RequestLog)
    # Railway's edge passes the API's bodies through as sent, and a first pull is several
    # pages of JSON. Level 6 keeps nearly all of level 9's savings for far less CPU.
    app.add_middleware(GZipMiddleware, compresslevel=6)


@asynccontextmanager
async def _tune_reader(app: FastAPI, settings: Settings) -> AsyncGenerator[None]:
    """Set app.state.tune_reader for the block when a key is configured and nothing built it yet."""
    if app.state.tune_reader is not None:
        yield
        return
    reader = make_tune_reader(settings)
    app.state.tune_reader = reader
    if reader is None:
        log.info("AI reading of tune lists is off: no Anthropic key configured")
        yield
        return
    try:
        yield
    finally:
        await reader.aclose()


@asynccontextmanager
async def _lifespan(app: FastAPI) -> AsyncGenerator[None]:
    settings: Settings = app.state.settings
    # Tests inject these before startup; only build (and later tear down) what is absent,
    # so an injected resource outlives the lifespan under whoever owns it.
    built_engine = app.state.engine is None
    if built_engine:
        app.state.engine = make_engine(settings)
        app.state.sessionmaker = make_sessionmaker(app.state.engine)
        app.state.pool_closer = IdlePoolCloser(app.state.engine)
    built_http_client = app.state.http_client is None
    if built_http_client:
        app.state.http_client = public_only_client(settings.link_resolve_timeout_seconds)
    if app.state.jwks is None:
        app.state.jwks = JwksCache(settings.clerk_jwks_url, app.state.http_client)
    _build_clerk_users(app, settings)
    _build_apple_sign_in(app, settings)
    _build_maps(app, settings)
    _build_mailer(app, settings)
    _build_billing_clients(app, settings)
    _build_analytics_persons(app, settings)
    _build_object_store(app, settings)
    _build_geo(app, settings)
    built_runner = app.state.job_runner is None and app.state.object_store is not None
    if built_runner:
        hide_from_media_tools()
        app.state.job_runner = JobRunner(
            app.state.sessionmaker,
            app.state.object_store,
            orphan_sweep_seconds=settings.orphan_sweep_seconds,
            http_client=app.state.http_client,
            maps=app.state.maps,
            analytics_persons=app.state.analytics_persons,
            mailer=app.state.mailer,
            clerk_users=app.state.clerk_users,
            stripe=app.state.stripe,
            revenuecat=app.state.revenuecat,
            settings=settings,
        )
        app.state.job_runner.start()
    if built_engine:
        app.state.pool_closer.start()
    try:
        async with _tune_reader(app, settings):
            yield
    finally:
        # An exception raised into this generator (a startup failure elsewhere,
        # a test tearing down early), or out of one teardown step, must still
        # release everything else that was built above.
        try:
            if built_runner:
                await app.state.job_runner.stop()
        finally:
            try:
                if built_http_client:
                    await app.state.http_client.aclose()
            finally:
                if built_engine:
                    try:
                        await app.state.pool_closer.stop()
                    finally:
                        await app.state.engine.dispose()


def create_app(settings: Settings | None = None) -> FastAPI:
    """Build the application. Tests pass explicit settings and inject state."""
    settings = settings or get_settings()
    configure_logging(debug=settings.debug)
    if settings.sentry_dsn:
        # Its request lines name the whole URL, which can be a user's pasted link. The SDK
        # records each request as a breadcrumb of its own, which is scrubbed.
        ignore_logger_for_events("httpx2")
        # Its lines start with the client's address.
        ignore_logger_for_events("uvicorn.access")
        # Each line names the caller's IP address, which never reaches Sentry, not even as a
        # breadcrumb.
        ignore_logger(REQUEST_LOGGER)
        sentry_sdk.init(
            dsn=settings.sentry_dsn,
            release=__version__,
            environment=settings.environment,
            traces_sampler=traces_sampler,
            max_request_body_size="never",
            data_collection=DATA_COLLECTION,
            before_send=before_send,
            before_send_span=before_send_span,
            # An ERROR record is an event and INFO ones are its breadcrumbs. `level=None` sends
            # no log lines to Sentry's own log store.
            integrations=[LoggingIntegration(level=None, event_level=logging.ERROR)],
            # It turns itself on when `anthropic` is installed, and reports the SDK's errors
            # itself, which hold the photo or the list.
            disabled_integrations=[AnthropicIntegration],
            # A record logged without its exception leaves it out on purpose, and the logging
            # frame's locals would hold it.
            attach_stacktrace=False,
            # Outbound requests reach third parties, the sites of pasted links among them, and
            # none of them reports to this Sentry organization.
            trace_propagation_targets=[],
            custom_repr=redacted_repr,
            in_app_include=[IN_APP_PACKAGE],
        )

    # The committed contract is generated from app.openapi(), which needs none of these routes.
    docs = not settings.hosted
    app = FastAPI(
        title="Crosstune API",
        version=__version__,
        lifespan=_lifespan,
        docs_url="/docs" if docs else None,
        redoc_url="/redoc" if docs else None,
        openapi_url="/openapi.json" if docs else None,
    )
    app.state.settings = settings
    app.state.engine = None
    app.state.sessionmaker = None
    app.state.http_client = None
    app.state.jwks = None
    app.state.clerk_users = None
    app.state.apple_sign_in = None
    app.state.mailer = None
    app.state.maps = None
    app.state.revenuecat = None
    app.state.stripe = None
    app.state.analytics_persons = None
    app.state.object_store = None
    app.state.geo = None
    app.state.tune_reader = None
    app.state.job_runner = None
    app.state.pool_closer = None
    app.state.link_resolve_limiter = RateLimiter(
        limit=settings.link_resolves_per_minute, window_seconds=60.0
    )
    app.state.link_search_limiter = RateLimiter(
        limit=settings.link_searches_per_minute, window_seconds=60.0
    )
    app.state.place_search_limiter = RateLimiter(
        limit=settings.place_searches_per_minute, window_seconds=60.0
    )
    app.state.mapkit_token_limiter = RateLimiter(
        limit=settings.mapkit_tokens_per_minute, window_seconds=60.0
    )
    app.state.place_snapshot_limiter = RateLimiter(
        limit=settings.place_snapshots_per_minute, window_seconds=60.0
    )
    app.state.recording_retry_limiter = RateLimiter(
        limit=settings.recording_retries_per_minute, window_seconds=60.0
    )
    app.state.upload_token_limiter = RateLimiter(
        limit=settings.upload_token_confirms_per_minute, window_seconds=60.0
    )
    app.state.billing_refresh_limiter = RateLimiter(
        limit=settings.billing_refreshes_per_minute, window_seconds=60.0
    )
    app.state.account_status_limiter = RateLimiter(
        limit=settings.account_status_checks_per_hour, window_seconds=3600.0
    )
    app.state.locking_request_limiter = ConcurrencyLimiter(
        limit=settings.concurrent_locking_requests_per_user
    )
    app.state.recorded_client_versions = RecordedClientVersions()
    _install_search(app, settings)
    _install_link_batches(app, settings)
    _install_ai_reads(app, settings)
    _install_playlist_reads(app, settings)

    install_error_handlers(app)
    install_limit_logging(app)
    _add_middleware(app)
    for router in (
        users_router,
        account_status_router,
        billing_router,
        sync_router,
        links_router,
        public_links_router,
        imports_router,
        public_imports_router,
        places_router,
        recordings_router,
        scans_router,
        region_router,
    ):
        app.include_router(router)
    _publish_push_data_schemas(app)
    _publish_constants(app)

    @app.get("/healthz", include_in_schema=False)
    async def healthz() -> dict[str, str]:
        # A database the end-to-end suite owns names itself, so `just web::e2e` can tell
        # which database the API it reached is bound to. Every other database is never named.
        if settings.e2e_database:
            return {"status": "ok", "database": settings.database_name}
        return {"status": "ok"}

    return app


app = create_app()
