"""Shared fixtures. The database is migrated once per session and every test runs in a transaction that is rolled back."""

from __future__ import annotations

import asyncio
import json
import os
import shutil
import subprocess
import time
import uuid
from contextlib import contextmanager
from typing import TYPE_CHECKING

import asyncpg
import httpx2
import jwt
import pytest
from alembic import command
from alembic.config import Config
from botocore.exceptions import BotoCoreError, ClientError
from cryptography.hazmat.primitives.asymmetric import rsa
from hypothesis import HealthCheck
from hypothesis import settings as hypothesis_settings
from hypothesis.database import DirectoryBasedExampleDatabase
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from crosstune.auth.jwks import JwksCache
from crosstune.config import Settings
from crosstune.db.base import Base
from crosstune.db.engine import make_engine, make_sessionmaker
from crosstune.geo import NoCountryReader
from crosstune.http import public_only_client
from crosstune.main import create_app
from crosstune.ops import local_storage
from crosstune.places.maps import AppleMaps
from tests import fake_media as fake_media_module
from tests.fakes import (
    FakeAnalyticsPersons,
    FakeAppleSignIn,
    FakeClerkUsers,
    FakeMailer,
    FakeObjectStore,
    FakeRevenueCat,
    FakeRunner,
    FakeStripe,
    FakeTuneReader,
)
from tests.helpers import (
    DRIFT_RATIO,
    GALAX_SEARCH_HIT,
    GAPPED_WEBM_GAP_AT_S,
    GAPPED_WEBM_GAP_MS,
    LONG_STALL_GAP_MS,
    MAPS_SEARCH_URL,
    MAPS_TOKEN_URL,
    STEPPED_BACK_MS,
    WEBM_START_OFFSET_S,
    ec_pem,
    give_premium,
)

if TYPE_CHECKING:
    from collections.abc import AsyncIterator, Callable, Iterator
    from pathlib import Path

    from fastapi import FastAPI
    from sqlalchemy.ext.asyncio import async_sessionmaker
    from types_boto3_s3 import S3Client

# The test Postgres compose.yml starts, apart from the development one. Each run makes its
# own databases on it, so suites in separate worktrees run at once without touching each other.
POSTGRES_ADMIN_URL = "postgresql://crosstune:crosstune@localhost:5433/postgres"  # betterleaks:allow -- local test database
TEST_DATABASE_PREFIX = "crosstune_test_"

# Every example signs in as a new account through the test's one client, so a function-scoped
# fixture is shared on purpose, and an example's many requests may run slow.
_HYPOTHESIS_DEFAULTS = {
    "deadline": None,
    "suppress_health_check": [HealthCheck.function_scoped_fixture, HealthCheck.too_slow],
    "database": DirectoryBasedExampleDatabase(".cache/hypothesis"),
    "print_blob": True,
}
# A derandomized run replays the same examples every time, so Hypothesis forbids it a database.
hypothesis_settings.register_profile(
    "ci", max_examples=20, derandomize=True, **{**_HYPOTHESIS_DEFAULTS, "database": None}
)
# As many examples as CI, but random and saved, so each local run searches new cases and replays
# the failures it found. Each example is a full sync, so more would slow every run.
hypothesis_settings.register_profile("dev", max_examples=20, **_HYPOTHESIS_DEFAULTS)
hypothesis_settings.register_profile("deep", max_examples=500, **_HYPOTHESIS_DEFAULTS)
hypothesis_settings.load_profile(
    os.environ.get("HYPOTHESIS_PROFILE") or ("ci" if os.environ.get("CI") else "dev")
)

FIXTURE_ENCODERS: dict[str, list[str]] = {
    "m4a": ["-c:a", "aac", "-b:a", "64k", "-f", "mp4"],
    "m4a_stereo": ["-ac", "2", "-c:a", "aac", "-b:a", "256k", "-f", "mp4"],
    "webm": ["-c:a", "libopus", "-b:a", "64k", "-f", "webm"],
    "wav": ["-c:a", "pcm_s16le", "-f", "wav"],
    "mp3": ["-c:a", "libmp3lame", "-b:a", "128k", "-f", "mp3"],
    "wav_surround": ["-ac", "6", "-c:a", "pcm_s16le", "-f", "wav"],
}


def _run_ffmpeg(argv: list[str]) -> None:
    """Run ffmpeg with a fixed argument list built by this module, never from user input.

    Args:
        argv: Arguments after the binary name.
    """
    subprocess.run(  # noqa: S603 -- fixed argv, no shell
        ["ffmpeg", *argv],  # noqa: S607 -- resolved from PATH, no shell
        check=True,
    )


@pytest.fixture(scope="session")
def media_fixtures(tmp_path_factory: pytest.TempPathFactory) -> dict[str, Path]:
    """Two seconds of a sine tone in each container the transcoder must handle.

    Args:
        tmp_path_factory: Builds one shared temp directory for the whole session.

    Returns:
        dict[str, Path]: Fixture format name mapped to its generated file.
    """
    if shutil.which("ffmpeg") is None:
        pytest.skip("ffmpeg is not installed")
    folder = tmp_path_factory.mktemp("media")
    paths: dict[str, Path] = {}
    for name, args in FIXTURE_ENCODERS.items():
        path = folder / f"tone.{name}"
        _run_ffmpeg(
            [
                "-v",
                "error",
                "-y",
                "-f",
                "lavfi",
                "-i",
                "sine=frequency=440:duration=2",
                *args,
                str(path),
            ]
        )
        paths[name] = path

    # Noise, not a sine: the native AAC encoder undershoots -b:a on a sine, which would
    # land these files back inside the passthrough range or under the stereo encode target.
    for name, args in {
        "m4a_high": ["-ac", "1", "-c:a", "aac", "-b:a", "256k", "-f", "mp4"],
        "m4a_160": ["-ac", "1", "-c:a", "aac", "-b:a", "160k", "-f", "mp4"],
        "wav_stereo": ["-ac", "2", "-c:a", "pcm_s16le", "-f", "wav"],
    }.items():
        path = folder / f"noise.{name}"
        _run_ffmpeg(
            [
                "-v",
                "error",
                "-y",
                "-f",
                "lavfi",
                "-i",
                "anoisesrc=duration=2:amplitude=0.3",
                *args,
                str(path),
            ]
        )
        paths[name] = path

    silence = folder / "silence.m4a"
    _run_ffmpeg(
        [
            "-v",
            "error",
            "-y",
            "-f",
            "lavfi",
            "-i",
            "anullsrc=duration=2",
            *FIXTURE_ENCODERS["m4a"],
            str(silence),
        ]
    )
    paths["silence"] = silence

    # lavfi's sine defaults to roughly -18 dBFS; the peaks amplitude test needs a
    # tone that actually reaches near full scale.
    full_scale = folder / "full_scale.m4a"
    _run_ffmpeg(
        [
            "-v",
            "error",
            "-y",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=440:duration=2",
            "-af",
            "volume=8",
            *FIXTURE_ENCODERS["m4a"],
            str(full_scale),
        ]
    )
    paths["full_scale"] = full_scale

    # A leading video (cover art) stream ahead of the audio stream: an mp3 muxes
    # any mapped video as an ID3 attached picture regardless of map order, so it
    # can never sort before the audio stream, but mp4 keeps track order as mapped.
    # This exercises probe() picking the audio stream by codec_type, not position.
    cover = folder / "cover.jpg"
    _run_ffmpeg(
        [
            "-v",
            "error",
            "-y",
            "-f",
            "lavfi",
            "-i",
            "color=c=black:s=64x64:d=1",
            "-frames:v",
            "1",
            str(cover),
        ]
    )
    art_path = folder / "tone_art.m4a"
    _run_ffmpeg(
        [
            "-v",
            "error",
            "-y",
            "-i",
            str(cover),
            "-i",
            str(paths["m4a"]),
            "-map",
            "0:v",
            "-map",
            "1:a",
            "-c:v",
            "mjpeg",
            "-c:a",
            "copy",
            "-f",
            "mp4",
            str(art_path),
        ]
    )
    paths["m4a_art"] = art_path
    return paths


@pytest.fixture
def fake_media(
    monkeypatch: pytest.MonkeyPatch, tmp_path_factory: pytest.TempPathFactory
) -> dict[str, Path]:
    """Fake every ffprobe and ffmpeg call the jobs make, for a test of what the jobs decide.

    Args:
        monkeypatch: Undoes the fakes after the test.
        tmp_path_factory: Holds the fake sources apart from the test's own `tmp_path`.

    Returns:
        dict[str, Path]: Fake sources named as in `media_fixtures`.
    """
    return fake_media_module.install(monkeypatch, tmp_path_factory.mktemp("fake_media"))


@pytest.fixture(scope="session")
def long_m4a(tmp_path_factory: pytest.TempPathFactory) -> Path:
    """A one-hour tone, built once, only for the tests that ask for it.

    Args:
        tmp_path_factory: Builds one shared temp directory for the whole session.

    Returns:
        Path: The generated file.
    """
    if shutil.which("ffmpeg") is None:
        pytest.skip("ffmpeg is not installed")
    folder = tmp_path_factory.mktemp("media-long")
    # Encoding an hour of AAC takes seconds; looping one encoded minute with stream copy
    # takes a fraction of one. ADTS has no container edit list, so the copies join cleanly.
    seed = folder / "minute.aac"
    _run_ffmpeg(
        [
            "-v",
            "error",
            "-y",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=440:duration=60",
            "-c:a",
            "aac",
            "-b:a",
            "64k",
            "-f",
            "adts",
            str(seed),
        ]
    )
    path = folder / "long.m4a"
    _run_ffmpeg(
        [
            "-v",
            "error",
            "-y",
            "-stream_loop",
            "-1",
            "-i",
            str(seed),
            "-t",
            "3600",
            "-c",
            "copy",
            "-f",
            "mp4",
            str(path),
        ]
    )
    return path


@pytest.fixture(scope="session")
def four_hour_m4a(tmp_path_factory: pytest.TempPathFactory, long_m4a: Path) -> Path:
    """A four-hour tone, built once by looping the one-hour file with stream copy.

    Args:
        tmp_path_factory: Builds one shared temp directory for the whole session.
        long_m4a: The one-hour file to loop.

    Returns:
        Path: The generated file.
    """
    path = tmp_path_factory.mktemp("media-four-hour") / "four-hour.m4a"
    _run_ffmpeg(
        [
            "-v",
            "error",
            "-y",
            "-stream_loop",
            "3",
            "-i",
            str(long_m4a),
            "-c",
            "copy",
            "-f",
            "mp4",
            str(path),
        ]
    )
    return path


@pytest.fixture(scope="session", autouse=True)
def _ignore_env_file() -> Iterator[None]:
    """Keep a developer's api/.env out of the suite. Every test states the settings it needs."""
    original = Settings.model_config.get("env_file")
    Settings.model_config["env_file"] = None
    yield
    Settings.model_config["env_file"] = original


@pytest.fixture(scope="session")
def anyio_backend() -> str:
    return "asyncio"


@pytest.fixture(scope="session")
def worker_id(request: pytest.FixtureRequest) -> str:
    if hasattr(request.config, "workerinput"):
        return request.config.workerinput["workerid"]
    return "master"


def _run_pid() -> int:
    """The pid of the pytest process that owns this run, shared by all of its xdist workers."""
    return os.getppid() if os.environ.get("PYTEST_XDIST_WORKER") else os.getpid()


def _pid_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


async def _admin() -> asyncpg.Connection:
    try:
        return await asyncpg.connect(POSTGRES_ADMIN_URL)
    except OSError as exc:
        pytest.fail(
            f"no Postgres on localhost:5433 ({exc}); start it with `docker compose up -d postgres-test`"
        )


async def _drop_dead_runs(conn: asyncpg.Connection) -> None:
    """Drop the databases of runs whose pytest process is gone, since a killed run never drops its own."""
    rows = await conn.fetch(
        "select datname from pg_database where starts_with(datname, $1)", TEST_DATABASE_PREFIX
    )
    for row in rows:
        pid = row["datname"].removeprefix(TEST_DATABASE_PREFIX).split("_", 1)[0]
        if pid.isdigit() and not _pid_alive(int(pid)):
            await conn.execute(f'drop database if exists "{row["datname"]}" with (force)')


@pytest.hookimpl(wrapper=True)
def pytest_runtest_makereport(item: pytest.Item, call: pytest.CallInfo[None]):
    """Keep the test body's report on the item, so a fixture's teardown can read whether it passed."""
    report = yield
    if report.when == "call":
        item.call_report = report  # ty: ignore[unresolved-attribute]
    return report


def pytest_sessionstart(session: pytest.Session) -> None:
    """Sweep dead runs' databases once, in the controller, so no two workers race to drop one."""
    if hasattr(session.config, "workerinput"):
        return

    async def sweep() -> None:
        try:
            conn = await asyncpg.connect(POSTGRES_ADMIN_URL)
        except OSError:
            # A run that never needs Postgres may run without it; the database_url fixture
            # reports a missing server to any test that does.
            return
        try:
            await _drop_dead_runs(conn)
        finally:
            await conn.close()

    asyncio.run(sweep())


def _template_name() -> str:
    """The run's migrated database, which every worker's database is cloned from."""
    return f"{TEST_DATABASE_PREFIX}{_run_pid()}_template"


def _async_url(db_name: str) -> str:
    return (
        POSTGRES_ADMIN_URL.replace("postgresql://", "postgresql+asyncpg://").removesuffix(
            "/postgres"
        )
        + f"/{db_name}"
    )


def _migrate(url: str) -> None:
    cfg = Config("alembic.ini")
    cfg.set_main_option("sqlalchemy.url", url)
    command.upgrade(cfg, "head")


def pytest_sessionfinish(session: pytest.Session) -> None:
    """Drop the run's template once, in the controller, after every worker has cloned it."""
    if hasattr(session.config, "workerinput"):
        return

    async def drop() -> None:
        try:
            conn = await asyncpg.connect(POSTGRES_ADMIN_URL)
        except OSError:
            return
        try:
            await conn.execute(f'drop database if exists "{_template_name()}" with (force)')
        finally:
            await conn.close()

    asyncio.run(drop())


@pytest.fixture(scope="session")
def template_database() -> str:
    """The name of the run's migrated database, to clone rather than migrate another.

    The first worker to ask migrates it, which is far faster than each worker running the
    migrations itself. Its name and every clone's carry the run's pid, so concurrent runs
    never share a database and a later run can tell which leftovers belong to a run that no
    longer exists.
    """
    template = _template_name()

    async def create() -> None:
        conn = await _admin()
        try:
            # Workers race here; the lock makes the rest wait while the first migrates.
            await conn.execute("select pg_advisory_lock(hashtext($1))", template)
            try:
                exists = await conn.fetchval(
                    "select 1 from pg_database where datname = $1", template
                )
                if not exists:
                    await conn.execute(f'create database "{template}"')
                    try:
                        await asyncio.to_thread(_migrate, _async_url(template))
                    except BaseException:
                        # A half-migrated template would hand every later worker a broken schema.
                        await conn.execute(f'drop database if exists "{template}" with (force)')
                        raise
            finally:
                await conn.execute("select pg_advisory_unlock(hashtext($1))", template)
        finally:
            await conn.close()

    asyncio.run(create())
    return template


@contextmanager
def cloned_database(template: str, suffix: str) -> Iterator[str]:
    """Clone the run's template into a database of its own, dropped on exit.

    Args:
        template: The database to clone.
        suffix: Sets the clone apart from the run's other databases.

    Yields:
        str: The clone's URL.
    """
    db_name = f"{TEST_DATABASE_PREFIX}{_run_pid()}_{suffix}"

    async def run(*statements: str) -> None:
        conn = await _admin()
        try:
            for statement in statements:
                await conn.execute(statement)
        finally:
            await conn.close()

    drop = f'drop database if exists "{db_name}" with (force)'
    asyncio.run(run(drop, f'create database "{db_name}" template "{template}"'))
    try:
        yield _async_url(db_name)
    finally:
        asyncio.run(run(drop))


@pytest.fixture(scope="session")
def database_url(template_database: str, worker_id: str) -> Iterator[str]:
    """One migrated database per xdist worker per run, dropped when the run ends."""
    with cloned_database(template_database, worker_id) as url:
        yield url


@pytest.fixture
def settings(database_url: str) -> Settings:
    return Settings(database_url=database_url)


@pytest.fixture
async def engine(settings: Settings):
    engine = make_engine(settings)
    yield engine
    await engine.dispose()


@pytest.fixture
def sessionmaker(engine) -> async_sessionmaker[AsyncSession]:
    return make_sessionmaker(engine)


@pytest.fixture
async def session(engine) -> AsyncIterator[AsyncSession]:
    """A session whose work is discarded after the test."""
    async with engine.connect() as conn:
        trans = await conn.begin()
        async with AsyncSession(
            bind=conn, expire_on_commit=False, join_transaction_mode="create_savepoint"
        ) as s:
            yield s
        await trans.rollback()


@pytest.fixture(scope="session")
def rsa_keypair():
    """One RSA key for the whole session. The public half is served as a JWKS."""
    private = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    return private, private.public_key()


@pytest.fixture(scope="session")
def jwks_document(rsa_keypair) -> dict:
    _, public = rsa_keypair
    jwk = json.loads(jwt.algorithms.RSAAlgorithm.to_jwk(public))
    jwk["kid"] = "test-kid"
    jwk["use"] = "sig"
    jwk["alg"] = "RS256"
    return {"keys": [jwk]}


class MockHttp:
    """Routes outbound requests to canned responses by URL prefix."""

    def __init__(self) -> None:
        self.routes: dict[str, httpx2.Response] = {}
        self.calls: list[httpx2.Request] = []

    def add(self, url_prefix: str, response: httpx2.Response) -> None:
        self.routes[url_prefix] = response

    def handler(self, request: httpx2.Request) -> httpx2.Response:
        self.calls.append(request)
        for prefix, response in self.routes.items():
            if str(request.url).startswith(prefix):
                return response
        return httpx2.Response(404, text="no mock route")

    def client(self) -> httpx2.AsyncClient:
        # follow_redirects matches the production client, so a hop a resolver takes in
        # production is a hop these tests take too.
        return httpx2.AsyncClient(
            transport=httpx2.MockTransport(self.handler), follow_redirects=True
        )


@pytest.fixture
def mock_http(settings: Settings, jwks_document: dict) -> MockHttp:
    http = MockHttp()
    http.add(settings.clerk_jwks_url, httpx2.Response(200, json=jwks_document))
    return http


class GuardedHttp:
    """Canned responses behind the real outbound address policy, over a fixed name table.

    Routes are keyed by the URL a caller asks for, while `calls` holds the requests as the
    guard rewrote them, so a test can assert on both the name and the pinned address.
    """

    def __init__(self) -> None:
        self.routes: dict[str, httpx2.Response] = {}
        self.calls: list[httpx2.Request] = []

    def add(self, url_prefix: str, response: httpx2.Response) -> None:
        self.routes[url_prefix] = response

    def handler(self, request: httpx2.Request) -> httpx2.Response:
        self.calls.append(request)
        asked_for = f"{request.url.scheme}://{request.headers['Host']}{request.url.path}"
        for prefix, response in self.routes.items():
            if asked_for.startswith(prefix):
                return response
        return httpx2.Response(404, text="no mock route")

    def client(self, hosts: dict[str, list[str]]) -> httpx2.AsyncClient:
        async def resolve(host: str) -> list[str]:
            try:
                return hosts[host]
            except KeyError:
                raise OSError(host) from None

        return public_only_client(5.0, inner=httpx2.MockTransport(self.handler), resolve=resolve)


@pytest.fixture
def guarded_http() -> GuardedHttp:
    return GuardedHttp()


@pytest.fixture
def make_token(rsa_keypair, settings: Settings):
    private, _ = rsa_keypair

    def _make(clerk_user_id: str, kid: str = "test-kid", **overrides) -> str:
        now = int(time.time())
        claims = {
            "sub": clerk_user_id,
            "iss": settings.clerk_issuer,
            "azp": settings.clerk_authorized_parties[0],
            "iat": now,
            "nbf": now - 5,
            "exp": now + 60,
            "sid": "sess_test",
        }
        claims.update(overrides)
        # An override of None leaves the claim out, as Clerk omits one it does not set.
        claims = {name: value for name, value in claims.items() if value is not None}
        return jwt.encode(claims, private, algorithm="RS256", headers={"kid": kid})

    return _make


@pytest.fixture
def auth_headers(make_token):
    def _headers(clerk_user_id: str) -> dict[str, str]:
        return {"Authorization": f"Bearer {make_token(clerk_user_id)}"}

    return _headers


@pytest.fixture
def premium_headers(client, auth_headers, verify_session, settings):
    """Like `auth_headers`, for an account that Premium lets split and pass the recording limit."""

    async def _headers(clerk_user_id: str) -> dict[str, str]:
        headers = auth_headers(clerk_user_id)
        await give_premium(client, headers, verify_session, settings)
        return headers

    return _headers


@pytest.fixture
async def verify_session(engine, truncate_all: None) -> AsyncIterator[AsyncSession]:
    """A committed-view session for asserting what the API wrote.

    Depends on truncate_all so that verify_session is torn down before
    truncate_all runs: pytest finalizes fixtures in reverse of setup order, and
    an open read transaction on this session would otherwise block the truncate.
    """
    async with AsyncSession(bind=engine, expire_on_commit=False) as s:
        yield s


@pytest.fixture
async def truncate_all(engine) -> AsyncIterator[None]:
    """Wipe every table after each test so API writes never leak between tests."""
    yield
    tables = ", ".join(table.name for table in Base.metadata.sorted_tables)
    async with engine.begin() as conn:
        await conn.execute(text(f"truncate {tables} cascade"))


@pytest.fixture
def object_store() -> FakeObjectStore:
    return FakeObjectStore()


@pytest.fixture
def app(settings: Settings, engine, mock_http: MockHttp, object_store: FakeObjectStore) -> FastAPI:
    app = create_app(settings)
    app.state.engine = engine
    app.state.sessionmaker = make_sessionmaker(engine)
    app.state.http_client = mock_http.client()
    app.state.jwks = JwksCache(settings.clerk_jwks_url, app.state.http_client)
    app.state.clerk_users = FakeClerkUsers()
    app.state.apple_sign_in = FakeAppleSignIn()
    app.state.mailer = FakeMailer()
    app.state.revenuecat = FakeRevenueCat()
    app.state.stripe = FakeStripe()
    app.state.analytics_persons = FakeAnalyticsPersons()
    app.state.object_store = object_store
    app.state.geo = NoCountryReader()
    return app


@pytest.fixture
def maps(app: FastAPI, mock_http: MockHttp) -> AppleMaps:
    """Apple Maps with signing keys, answering token and search requests from canned responses."""
    maps = AppleMaps(team_id="TEAM123456", key_id="KEY1234567", private_key=ec_pem())
    app.state.maps = maps
    mock_http.add(
        MAPS_TOKEN_URL,
        httpx2.Response(200, json={"accessToken": "maps-access", "expiresInSeconds": 1800}),
    )
    mock_http.add(MAPS_SEARCH_URL, httpx2.Response(200, json={"results": [GALAX_SEARCH_HIT]}))
    return maps


@pytest.fixture
def tune_reader(app: FastAPI) -> FakeTuneReader:
    app.state.tune_reader = FakeTuneReader()
    return app.state.tune_reader


@pytest.fixture
def fake_runner(app: FastAPI) -> FakeRunner:
    app.state.job_runner = FakeRunner()
    return app.state.job_runner


@pytest.fixture
async def client(app: FastAPI, truncate_all: None) -> AsyncIterator[httpx2.AsyncClient]:
    """The only fixture that writes committed rows, so it is the one that must clean up."""
    async with httpx2.AsyncClient(
        transport=httpx2.ASGITransport(app=app), base_url="http://testclient"
    ) as c:
        yield c


@pytest.fixture(scope="session")
def rustfs() -> S3Client:
    """A client for the RustFS that compose.yml starts, or a skip when none answers.

    CI starts RustFS for every run, so in CI a missing server fails instead of skipping.
    """
    client = local_storage.client()
    try:
        local_storage.wait_until_ready(client, timeout=2)
    except (BotoCoreError, ClientError):
        if os.environ.get("CI"):
            pytest.fail("RustFS is not answering on localhost:9000")
        pytest.skip("RustFS is not running; start it with `docker compose up -d`")
    return client


@pytest.fixture
def make_rustfs_bucket(rustfs: S3Client) -> Iterator[Callable[[str], str]]:
    """Make fresh buckets with the local CORS rules, every one removed after the test."""
    made: list[str] = []

    def _make(prefix: str = "crosstune-test") -> str:
        bucket = f"{prefix}-{uuid.uuid4().hex[:12]}"
        local_storage.ensure_bucket(rustfs, bucket)
        made.append(bucket)
        return bucket

    yield _make
    for bucket in made:
        local_storage.empty_bucket(rustfs, bucket)
        rustfs.delete_bucket(Bucket=bucket)


@pytest.fixture
def rustfs_bucket(make_rustfs_bucket: Callable[[str], str]) -> str:
    """A fresh bucket with the local CORS rules, removed after the test."""
    return make_rustfs_bucket()


@pytest.fixture
def local_storage_buckets(
    rustfs: S3Client, monkeypatch: pytest.MonkeyPatch
) -> Iterator[tuple[str, str]]:
    """Point the local_storage CLI at two disposable buckets instead of the developer's real ones.

    Without this, the CLI tests act on crosstune-local and crosstune-e2e directly, so an API
    test run can empty the e2e bucket a concurrent `just e2e` run is still using.
    """
    local, e2e = (
        f"crosstune-test-local-{uuid.uuid4().hex[:12]}",
        f"crosstune-test-e2e-{uuid.uuid4().hex[:12]}",
    )
    monkeypatch.setattr(local_storage, "LOCAL_BUCKET", local)
    monkeypatch.setattr(local_storage, "E2E_BUCKET", e2e)
    monkeypatch.setattr(local_storage, "BUCKETS", (local, e2e))
    yield local, e2e
    for bucket in (local, e2e):
        try:
            local_storage.empty_bucket(rustfs, bucket)
        except ClientError:
            continue
        rustfs.delete_bucket(Bucket=bucket)


def _browser_webm(folder_name: str, tmp_path_factory, duration: int, retime: str) -> Path:
    """Build mono 48 kHz noise as Opus in WebM, its packet timestamps rewritten by `retime`."""
    if shutil.which("ffmpeg") is None:
        pytest.skip("ffmpeg is not installed")
    path = tmp_path_factory.mktemp(folder_name) / "browser.webm"
    _run_ffmpeg(
        [
            "-v",
            "error",
            "-y",
            "-f",
            "lavfi",
            "-i",
            f"anoisesrc=duration={duration}:amplitude=0.3:sample_rate=48000:seed=1",
            "-af",
            f"asetpts='{retime}'",
            "-ac",
            "1",
            "-c:a",
            "libopus",
            "-b:a",
            "64k",
            "-f",
            "webm",
            str(path),
        ]
    )
    return path


@pytest.fixture(scope="session")
def gapped_webm(tmp_path_factory: pytest.TempPathFactory) -> Path:
    """Six seconds of noise as Opus in WebM with a 59 ms stall in its timestamps at 1 s.

    A browser stamps each packet with the clock at capture, so a stall leaves a hole in
    the timestamps that holds no audio: the container runs 59 ms longer than the samples.
    """
    shift = GAPPED_WEBM_GAP_MS / 1000
    return _browser_webm(
        "media-gapped",
        tmp_path_factory,
        6,
        f"if(gt(PTS*TB,{GAPPED_WEBM_GAP_AT_S}),PTS+{shift}/TB,PTS)",
    )


@pytest.fixture(scope="session")
def long_stalled_webm(tmp_path_factory: pytest.TempPathFactory) -> Path:
    """Six seconds of noise as Opus in WebM with a 3 s stall in its timestamps at 1 s."""
    shift = LONG_STALL_GAP_MS / 1000
    return _browser_webm(
        "media-long-stall",
        tmp_path_factory,
        6,
        f"if(gt(PTS*TB,{GAPPED_WEBM_GAP_AT_S}),PTS+{shift}/TB,PTS)",
    )


@pytest.fixture(scope="session")
def offset_gapped_webm(tmp_path_factory: pytest.TempPathFactory) -> Path:
    """The gapped WebM, its timestamps starting 2 s in, as a recording that did not start at 0."""
    shift = GAPPED_WEBM_GAP_MS / 1000
    return _browser_webm(
        "media-offset",
        tmp_path_factory,
        6,
        f"PTS+{WEBM_START_OFFSET_S}/TB+if(gt(PTS*TB,{GAPPED_WEBM_GAP_AT_S}),{shift}/TB,0)",
    )


@pytest.fixture(scope="session")
def stepped_back_webm(tmp_path_factory: pytest.TempPathFactory) -> Path:
    """Six seconds of noise as Opus in WebM whose timestamps step back 10 ms at 1 s."""
    return _browser_webm(
        "media-stepped",
        tmp_path_factory,
        6,
        f"if(gt(PTS*TB,{GAPPED_WEBM_GAP_AT_S}),PTS-{STEPPED_BACK_MS / 1000}/TB,PTS)",
    )


@pytest.fixture(scope="session", params=["slow", "fast"])
def drifting_webm(request, tmp_path_factory: pytest.TempPathFactory) -> Path:
    """A minute of noise as Opus in WebM whose timestamps run 0.05% slow or fast."""
    scale = 1 + DRIFT_RATIO if request.param == "slow" else 1 - DRIFT_RATIO
    return _browser_webm(f"media-drift-{request.param}", tmp_path_factory, 60, f"PTS*{scale}")


@pytest.fixture(scope="session")
def plain_webm(tmp_path_factory: pytest.TempPathFactory) -> Path:
    """Six seconds of noise as Opus in WebM with clean timestamps."""
    return _browser_webm("media-plain-webm", tmp_path_factory, 6, "PTS")
