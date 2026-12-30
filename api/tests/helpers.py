"""Request builders and canned payloads that more than one test module sends."""

from __future__ import annotations

import asyncio
import base64
import hashlib
import hmac
import subprocess
import time
import uuid
from contextlib import asynccontextmanager
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING

import httpx2
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from crosstune.billing.access import refresh_entitlement
from crosstune.billing.grants import PaidSubscription, grant_comp, revoke_comp
from crosstune.config import Settings
from crosstune.db.base import utc_now
from crosstune.db.locks import lock_user
from crosstune.main import create_app
from crosstune.models import User
from crosstune.places.maps import MAPS_URL
from crosstune.sync.rules import settings_id
from crosstune.vocabulary import GrantEnvironment, GrantKind, GrantPeriod, GrantSource

if TYPE_CHECKING:
    from collections.abc import AsyncIterator
    from pathlib import Path

    from sqlalchemy.ext.asyncio import AsyncEngine


MAPS_TOKEN_URL = f"{MAPS_URL}/v1/token"
MAPS_SEARCH_URL = f"{MAPS_URL}/v1/searchAutocomplete"
MAPS_REVERSE_URL = f"{MAPS_URL}/v1/reverseGeocode"
# One Apple Maps search result, as `searchAutocomplete` answers it.
GALAX_SEARCH_HIT = {
    "displayLines": ["Galax, VA", "United States"],
    "location": {"latitude": 36.66123456, "longitude": -80.92391234},
}


def ec_pem(key: ec.EllipticCurvePrivateKey | None = None) -> str:
    """Encode `key`, or a new P-256 key, as the PKCS8 PEM an Apple signing key setting holds."""
    key = key if key is not None else ec.generate_private_key(ec.SECP256R1())
    return key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    ).decode()


# For a job a test calls directly, outside a runner: only its quota sizes are read.
JOB_SETTINGS = Settings(database_url="postgresql+asyncpg://localhost/unused")

GAPPED_WEBM_GAP_MS = 59
GAPPED_WEBM_GAP_AT_S = 1.0
STEPPED_BACK_MS = 10
WEBM_START_OFFSET_S = 2.0
# Where the gapped WebM's stall begins and ends, in ms on its timestamp timeline.
GAPPED_STALL_MS = (1034, 1093)
LONG_STALL_GAP_MS = 3000
# Where the long-stalled WebM's stall begins and ends, in ms on its timestamp timeline.
LONG_STALL_MS = (1034, 4034)
DRIFT_RATIO = 0.0005

# Names whose joined text passes a 200-character name column, and the whole names that fit.
CLIPPED_NAMES = [
    f"{first} of the Long Name Society of Old Time Players Club"
    for first in ("Ada", "Ben", "Cy", "Di", "Ed")
]
CLIPPED_NAMES_TEXT = ", ".join(CLIPPED_NAMES[:3])

T0 = datetime(2026, 9, 11, 12, 0, tzinfo=UTC)
T1 = T0 + timedelta(seconds=10)
T2 = T0 + timedelta(seconds=20)

WEBHOOK_SECRET = (
    "whsec_dGVzdHNlY3JldHRlc3RzZWNyZXQ="  # gitleaks:allow -- fixture, not a real secret
)

OEMBED = {
    "title": "Angeline the Baker - Old Time Fiddle",
    "thumbnail_url": "https://i.ytimg.com/vi/x/hq.jpg",
}


# A Neon connection string as the dashboard prints it: a database off this machine.
NEON = (
    "postgresql://alex:AbC123dEf@ep-cool-darkness-a1b2c3d4.us-east-2.aws.neon.tech/neondb"  # betterleaks:allow -- fixture, not a credential
    "?sslmode=require&channel_binding=require"
)


class Clock:
    """A monotonic clock the test moves by hand."""

    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


def premium_ended(expires_at: datetime | str | None) -> bool:
    """Whether an entitlements row's reported grant has ended, so the account is free.

    A free account still names the grant it lost last, so its source alone says nothing.
    """
    if expires_at is None:
        return False
    ended = datetime.fromisoformat(expires_at) if isinstance(expires_at, str) else expires_at
    return ended <= datetime.now(UTC)


def uid() -> str:
    return str(uuid.uuid4())


async def add_user(session: AsyncSession) -> uuid.UUID:
    """Store an account with a Clerk ID of its own, and return its ID."""
    user = User(clerk_user_id=f"user_{uid()}")
    session.add(user)
    await session.flush()
    return user.id


def client_headers(platform: str, version: str) -> dict[str, str]:
    """Build the headers a client names itself with."""
    return {"X-Client-Platform": platform, "X-Client-Version": version}


def install_headers(install_id: str | None = None) -> dict[str, str]:
    """Build the headers of the Apple app used with no account."""
    return {"X-Install-ID": install_id or uid(), **client_headers("ios", "1.0.0")}


def tidal_items(*tracks: tuple[str, str, str | None], cursor: str | None = None) -> dict:
    """Build TIDAL's answer for a part of a playlist, each track by one invented artist.

    Args:
        tracks: Each track's ID, title, and version, in the playlist's order.
        cursor: Where the next part starts. None for the last part.
    """
    links: dict = {"self": "/playlists/invented/relationships/items"}
    if cursor is not None:
        links |= {"next": f"{links['self']}?page[cursor]={cursor}", "meta": {"nextCursor": cursor}}
    included = [
        {
            "id": track_id,
            "type": "tracks",
            "attributes": {"title": title, **({"version": version} if version else {})},
            "relationships": {"artists": {"data": [{"id": "9", "type": "artists"}]}},
        }
        for track_id, title, version in tracks
    ]
    # TIDAL promises no order for what it includes.
    included.reverse()
    return {
        "data": [{"id": track_id, "type": "tracks"} for track_id, _, _ in tracks],
        "included": [
            *included,
            {"id": "9", "type": "artists", "attributes": {"name": "The Invented Band"}},
        ],
        "links": links,
    }


def jpeg_base64(size: int = 100) -> str:
    """Encode `size` bytes that start as a JPEG does, as an import read takes a photo."""
    return base64.b64encode(b"\xff\xd8\xff".ljust(size, b"\x00")).decode()


def uuid7_at(at: datetime, random_bits: bytes | None = None) -> uuid.UUID:
    """Build a UUIDv7 whose time is `at`, as clients stamp a split ID at the moment of the split.

    Args:
        at: The time to put in the ID's first 48 bits, to the millisecond.
        random_bits: Ten or more bytes for the random fields. Defaults to fresh random bytes.

    Returns:
        uuid.UUID: The version 7 UUID.
    """
    rand = int.from_bytes((random_bits or uuid.uuid4().bytes)[:10])
    millis = int(at.timestamp() * 1000)
    rand_a = (rand >> 68) & 0xFFF
    rand_b = rand & ((1 << 62) - 1)
    return uuid.UUID(int=(millis << 80) | (0x7 << 76) | (rand_a << 64) | (0b10 << 62) | rand_b)


def split_uid(at: datetime) -> str:
    """Return a random split ID made at `at`."""
    return str(uuid7_at(at))


def settings_uid(clerk_user_id: str) -> str:
    return str(settings_id(clerk_user_id))


USER_A_SETTINGS = settings_uid("user_a")


def change(table: str, id_: str, updated_at: datetime, op: str = "upsert", **data) -> dict:
    body = {"table": table, "op": op, "id": id_, "updated_at": updated_at.isoformat()}
    if op == "upsert":
        body["data"] = {"created_at": updated_at.isoformat(), **data}
    return body


def recording(id_: str, at=T0, **data) -> dict:
    fields = {
        "source": "microphone",
        "added_at": at.isoformat(),
        "recorded_at": at.isoformat(),
        "recorded_precision": "time",
        "position": 0,
    }
    fields.update(data)
    return change("recordings", id_, at, **fields)


async def push(client: httpx2.AsyncClient, headers: dict, *changes: dict) -> list[dict]:
    response = await client.post("/v1/sync/push", json={"changes": list(changes)}, headers=headers)
    assert response.status_code == 200, response.text
    return response.json()["results"]


def web_subscription(
    *,
    started: timedelta = timedelta(days=3),
    source: GrantSource = GrantSource.STRIPE,
    subscription_id: str = "sub_1",
) -> PaidSubscription:
    """A monthly Premium subscription as RevenueCat reports it, started `started` ago."""
    now = utc_now()
    return PaidSubscription(
        subscription_id=subscription_id,
        store_id=f"si_{subscription_id}",
        source=source,
        kind=GrantKind.PREMIUM,
        environment=GrantEnvironment.PRODUCTION,
        expires_at=now - started + timedelta(days=30),
        auto_renews=True,
        started_at=now - started,
        period=GrantPeriod.MONTH,
    )


@asynccontextmanager
async def hold_account_lock(engine: AsyncEngine, user_id: uuid.UUID) -> AsyncIterator[None]:
    """Hold the account's user lock from a session of its own until the block ends."""
    async with AsyncSession(bind=engine) as holder:
        await lock_user(holder, user_id)
        try:
            yield
        finally:
            await holder.rollback()


async def wait_for_finished[T](
    tasks: set[asyncio.Task[T]], count: int
) -> tuple[set[asyncio.Task[T]], set[asyncio.Task[T]]]:
    """Wait until at least `count` of the tasks finish, for a test that holds the rest open.

    Returns:
        tuple[set[asyncio.Task[T]], set[asyncio.Task[T]]]: The finished tasks, then the rest.
    """
    done: set[asyncio.Task[T]] = set()
    pending = set(tasks)
    while len(done) < count:
        finished, pending = await asyncio.wait(pending, return_when=asyncio.FIRST_COMPLETED)
        done |= finished
    return done, pending


async def until_waiting_or_done(engine: AsyncEngine, task: asyncio.Task) -> None:
    """Return once some request waits on an advisory lock, or `task` has finished."""
    # pg_locks spans the cluster, and other workers' databases share it.
    query = text(
        "select count(*) from pg_locks where locktype = 'advisory' and not granted"
        " and database = (select oid from pg_database where datname = current_database())"
    )
    while not task.done():
        async with engine.connect() as conn:
            if await conn.scalar(query):
                return
        await asyncio.sleep(0.01)


async def pull(client: httpx2.AsyncClient, headers: dict, since: int = 0) -> dict:
    response = await client.get(f"/v1/sync/pull?since={since}", headers=headers)
    assert response.status_code == 200, response.text
    return response.json()


def sign(
    body: bytes, secret: str = WEBHOOK_SECRET, msg_id: str = "msg_1", ts: int | None = None
) -> dict[str, str]:
    ts = ts or int(time.time())
    key = base64.b64decode(secret.removeprefix("whsec_"))
    signed = f"{msg_id}.{ts}.".encode() + body
    sig = base64.b64encode(hmac.new(key, signed, hashlib.sha256).digest()).decode()
    return {"svix-id": msg_id, "svix-timestamp": str(ts), "svix-signature": f"v1,{sig}"}


def slippery_hill_field(name: str, item: str | None) -> str:
    """Build one field of a Slippery-Hill tune page, with no item in it when `item` is None."""
    body = f'<div class="field__item">{item}</div>' if item is not None else ""
    return (
        f'<div class="field field--name-{name} field--label-inline">'
        f'<div class="field__label">Label</div>{body}</div>'
    )


def og_html(title: str) -> str:
    return f'<html><head><meta property="og:title" content="{title}" /></head></html>'


def make_tone(path: Path, seconds: int) -> None:
    """Encode a sine tone of `seconds` to an AAC M4A at `path`, for a test that needs real audio."""
    subprocess.run(  # noqa: S603 -- fixed argv, no shell
        [  # noqa: S607 -- resolved from PATH, no shell
            "ffmpeg",
            "-v",
            "error",
            "-y",
            "-f",
            "lavfi",
            "-i",
            f"sine=frequency=440:duration={seconds}",
            "-c:a",
            "aac",
            "-f",
            "mp4",
            str(path),
        ],
        check=True,
    )


async def unhandled_error_response(path: str, *, debug: bool = False) -> httpx2.Response:
    """Answer a request whose route raises, as a client of the deployed API would see it.

    The `client` fixture re-raises app exceptions, so it never sees the 500 the API sends.
    """
    app = create_app(Settings(debug=debug))

    @app.get(path)
    async def boom() -> None:
        msg = "kaboom"
        raise RuntimeError(msg)

    transport = httpx2.ASGITransport(app=app, raise_app_exceptions=False)
    async with httpx2.AsyncClient(transport=transport, base_url="http://testclient") as client:
        return await client.get(path)


async def fetch_user_id(client: httpx2.AsyncClient, headers: dict) -> uuid.UUID:
    """Return the signed-in account's user id, for a test that writes to its rows directly."""
    response = await client.get("/v1/me", headers=headers)
    assert response.status_code == 200, response.text
    return uuid.UUID(response.json()["id"])


async def give_premium(
    client: httpx2.AsyncClient, headers: dict, verify_session: AsyncSession, settings: Settings
) -> uuid.UUID:
    """Comp the signed-in account with no end, for a test of what the free plan does not allow.

    Returns:
        uuid.UUID: The account's user id.
    """
    user_id = await fetch_user_id(client, headers)
    now = utc_now()
    await grant_comp(
        verify_session,
        user_id,
        expires_at=None,
        storage_addon=False,
        granted_by="test",
        reason="test",
        now=now,
    )
    await refresh_entitlement(verify_session, user_id, settings, now)
    await verify_session.commit()
    return user_id


async def end_premium(
    client: httpx2.AsyncClient, headers: dict, verify_session: AsyncSession, settings: Settings
) -> None:
    """End the comp `give_premium` gave, so a test sees what a free account may push."""
    user_id = await fetch_user_id(client, headers)
    now = utc_now()
    assert await revoke_comp(verify_session, user_id, now), f"{user_id} has no active comp"
    await refresh_entitlement(verify_session, user_id, settings, now)
    await verify_session.commit()
