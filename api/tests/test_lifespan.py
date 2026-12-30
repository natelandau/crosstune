"""App startup builds its own engine and http client when the caller has not injected them, and tears down only what it built."""

from __future__ import annotations

import logging
from typing import TYPE_CHECKING

import httpx2
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from sqlalchemy import text
from sqlalchemy.exc import TimeoutError as PoolTimeoutError

from crosstune.config import Settings
from crosstune.db.engine import make_sessionmaker
from crosstune.imports.reader import ClaudeTuneReader
from crosstune.main import create_app
from crosstune.storage.prefixed import PrefixedStore
from crosstune.storage.r2 import R2Store
from crosstune.users.apple import AppleRestSignIn
from tests.fakes import FakeObjectStore, FakeTuneReader

if TYPE_CHECKING:
    from fastapi import FastAPI

pytestmark = pytest.mark.anyio


async def test_lifespan_builds_and_disposes_its_own_engine(database_url: str) -> None:
    """No engine injected: lifespan builds one from settings and tears it down on exit."""
    app = create_app(Settings(database_url=database_url))

    async with app.router.lifespan_context(app):
        assert app.state.engine is not None
        assert app.state.sessionmaker is not None
        pool_during_lifespan = app.state.engine.pool
        built_engine = app.state.engine

    # dispose() swaps in a fresh pool instance; a different pool proves it ran.
    assert built_engine.pool is not pool_during_lifespan


async def test_lifespan_starts_and_stops_the_pool_closer(database_url: str) -> None:
    app = create_app(Settings(database_url=database_url))
    async with app.router.lifespan_context(app):
        task = app.state.pool_closer.task
        assert not task.done()
    assert task.done()


async def test_lifespan_leaves_an_injected_engine_undisposed(database_url: str, engine) -> None:
    """An engine injected before startup outlives the lifespan, for its owner to dispose."""
    app = create_app(Settings(database_url=database_url))
    app.state.engine = engine
    app.state.sessionmaker = make_sessionmaker(engine)

    pool_before = engine.pool
    async with app.router.lifespan_context(app):
        assert app.state.pool_closer is None

    assert engine.pool is pool_before
    async with engine.connect() as conn:
        result = await conn.execute(text("select 1"))
        assert result.scalar_one() == 1


async def test_lifespan_builds_and_closes_its_own_http_client(database_url: str) -> None:
    """No http client injected: lifespan builds one and closes it on exit."""
    app = create_app(Settings(database_url=database_url))

    async with app.router.lifespan_context(app):
        assert app.state.http_client is not None
        assert app.state.jwks is not None
        built_client = app.state.http_client

    assert built_client.is_closed


async def test_lifespan_leaves_an_injected_http_client_open(database_url: str) -> None:
    """An http client injected before startup outlives the lifespan, for its owner to close."""
    app = create_app(Settings(database_url=database_url))
    client = httpx2.AsyncClient()
    app.state.http_client = client

    async with app.router.lifespan_context(app):
        pass

    assert not client.is_closed
    await client.aclose()


async def test_lifespan_builds_and_closes_its_own_tune_reader(database_url: str) -> None:
    app = create_app(Settings(database_url=database_url, anthropic_api_key="test-key"))

    async with app.router.lifespan_context(app):
        reader = app.state.tune_reader
        assert isinstance(reader, ClaudeTuneReader)
        assert not reader._client.is_closed()

    assert reader._client.is_closed()


async def test_lifespan_leaves_an_injected_tune_reader_in_place(database_url: str) -> None:
    app = create_app(Settings(database_url=database_url, anthropic_api_key="test-key"))
    # It has no `aclose`, so closing it fails the test.
    fake = FakeTuneReader()
    app.state.tune_reader = fake

    async with app.router.lifespan_context(app):
        assert app.state.tune_reader is fake


async def test_lifespan_leaves_object_store_none_without_r2_settings(database_url: str) -> None:
    """With no R2 settings configured, lifespan leaves the object store and runner unbuilt."""
    app = create_app(Settings(database_url=database_url))

    async with app.router.lifespan_context(app):
        assert app.state.object_store is None
        assert app.state.job_runner is None


async def test_lifespan_builds_an_r2_store_when_configured(database_url: str) -> None:
    """With all four R2 settings present, lifespan builds an R2Store."""
    app = create_app(
        Settings(
            database_url=database_url,
            r2_account_id="acct",
            storage_bucket="crosstune-test",
            storage_access_key_id="test-access-key",  # gitleaks:allow -- fixture, not a credential
            storage_secret_access_key="test-secret",  # gitleaks:allow -- fixture, not a credential
        )
    )

    async with app.router.lifespan_context(app):
        assert isinstance(app.state.object_store, R2Store)


async def test_lifespan_leaves_an_injected_object_store_in_place(database_url: str) -> None:
    """An object store injected before startup outlives the lifespan untouched."""
    app = create_app(Settings(database_url=database_url))
    fake = FakeObjectStore()
    app.state.object_store = fake

    async with app.router.lifespan_context(app):
        assert app.state.object_store is fake

    assert app.state.object_store is fake


async def test_lifespan_runs_and_stops_the_runner_with_an_injected_store(database_url: str) -> None:
    """A store present at startup gets a runner that starts before yield and stops after."""
    app = create_app(Settings(database_url=database_url))
    app.state.object_store = FakeObjectStore()
    async with app.router.lifespan_context(app):
        assert app.state.job_runner is not None
        assert not app.state.job_runner.task.done()
    assert app.state.job_runner.task.done()


async def test_lifespan_builds_an_r2_store_on_a_configured_endpoint(database_url: str) -> None:
    app = create_app(
        Settings(
            database_url=database_url,
            local_storage_endpoint_url="http://localhost:9000",
            storage_bucket="crosstune-test",
            storage_access_key_id="crosstune",  # gitleaks:allow -- fixture, not a credential
            storage_secret_access_key="crosstune-local-secret",  # gitleaks:allow -- fixture, not a credential
        )
    )

    async with app.router.lifespan_context(app):
        store = app.state.object_store
        assert isinstance(store, R2Store)
        assert store._client.meta.endpoint_url == "http://localhost:9000"


async def test_lifespan_builds_a_store_that_presigns_relative_urls(database_url: str) -> None:
    """A local endpoint plus a browser endpoint produces same-origin presigned URLs."""
    app = create_app(
        Settings(
            database_url=database_url,
            local_storage_endpoint_url="http://localhost:9000",
            storage_bucket="crosstune-test",
            storage_access_key_id="crosstune",  # gitleaks:allow -- fixture, not a credential
            storage_secret_access_key="crosstune-local-secret",  # gitleaks:allow -- fixture, not a credential
            local_storage_browser_endpoint_url="/storage",
        )
    )

    async with app.router.lifespan_context(app):
        store = app.state.object_store
        assert isinstance(store, R2Store)
        url = store.presign_get("u/r/playback.m4a", expires_in=60)
        assert url.startswith("/storage/crosstune-test/u/r/playback.m4a?")


async def test_lifespan_wraps_the_store_when_a_prefix_is_set(database_url: str) -> None:
    app = create_app(
        Settings(
            database_url=database_url,
            environment="pr-6",
            r2_account_id="acct",
            storage_bucket="crosstune-recordings-preview",
            storage_access_key_id="test-access-key",  # gitleaks:allow -- fixture, not a credential
            storage_secret_access_key="test-secret",  # gitleaks:allow -- fixture, not a credential
            storage_prefix="pr-6/",
        )
    )

    async with app.router.lifespan_context(app):
        assert isinstance(app.state.object_store, PrefixedStore)


def _pem() -> str:
    return (
        ec.generate_private_key(ec.SECP256R1())
        .private_bytes(
            serialization.Encoding.PEM,
            serialization.PrivateFormat.PKCS8,
            serialization.NoEncryption(),
        )
        .decode()
    )


async def test_lifespan_builds_the_apple_client_when_configured(database_url: str) -> None:
    app = create_app(
        Settings(
            database_url=database_url,
            apple_team_id="TEAM123456",
            sign_in_with_apple_key_id="KEY1234567",
            sign_in_with_apple_private_key=_pem(),
        )
    )

    async with app.router.lifespan_context(app):
        assert isinstance(app.state.apple_sign_in, AppleRestSignIn)


@pytest.fixture
def app_without_apple(database_url: str) -> FastAPI:
    # Built during setup: the first create_app in a process replaces the root handlers,
    # which would drop caplog's handler if it ran inside the test.
    return create_app(Settings(database_url=database_url))


async def test_lifespan_leaves_apple_unbuilt_and_says_so_without_settings(
    app_without_apple: FastAPI, caplog
) -> None:
    app = app_without_apple

    with caplog.at_level(logging.INFO):
        async with app.router.lifespan_context(app):
            assert app.state.apple_sign_in is None

    records = [
        r for r in caplog.records if "Sign in with Apple revocation is off" in r.getMessage()
    ]
    assert len(records) == 1
    assert records[0].levelno == logging.INFO


async def test_lifespan_builds_its_engine_with_the_configured_pool(database_url: str) -> None:
    settings = Settings(
        database_url=database_url,
        db_pool_size=2,
        db_max_overflow=0,
        db_pool_timeout_seconds=0.1,
        concurrent_locking_requests_per_user=1,
    )
    app = create_app(settings)
    async with app.router.lifespan_context(app):
        engine = app.state.engine
        async with engine.connect(), engine.connect():
            # Every connection is checked out, so another checkout gives up at once.
            with pytest.raises(PoolTimeoutError):
                async with engine.connect():
                    pass
