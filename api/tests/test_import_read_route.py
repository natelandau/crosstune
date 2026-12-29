"""The import routes that read a list with AI and tell a caller what is left."""

from __future__ import annotations

import asyncio
import json
import logging
from typing import TYPE_CHECKING

import pytest
from sqlalchemy import delete, func, select, text
from sqlalchemy.exc import OperationalError
from sqlalchemy.ext.asyncio import AsyncSession
from starlette.requests import ClientDisconnect

from crosstune.body import IMPORT_READ_MAX_BODY_BYTES
from crosstune.db.locks import lock_user
from crosstune.errors import (
    ACCOUNT_DELETED_PROBLEM,
    LimitReason,
    TooManyRequestsError,
    problem_response,
)
from crosstune.imports import router as imports_router
from crosstune.imports.allowance import ReadSlots, install_limiters
from crosstune.imports.reader import ReadFailedError
from crosstune.models import ImportUse, User
from crosstune.request_log import REQUEST_LOGGER
from crosstune.vocabulary import ImportReadFailure, ImportUseScope
from tests.helpers import (
    client_headers,
    fetch_user_id,
    install_headers,
    jpeg_base64,
    uid,
)

if TYPE_CHECKING:
    from collections.abc import AsyncIterator

    from fastapi import FastAPI
    from sqlalchemy.ext.asyncio import AsyncEngine

pytestmark = pytest.mark.anyio

READ_URL = "/v1/import/read"
ALLOWANCE_URL = "/v1/import/allowance"
PUBLIC_READ_URL = "/v1/public/import/read"
PUBLIC_ALLOWANCE_URL = "/v1/public/import/allowance"
PHOTO = {"image_base64": jpeg_base64()}
TEXT = {"text": "Sally Ann"}
JSON = {"Content-Type": "application/json"}


def _set_limits(app: FastAPI, **limits: float) -> None:
    app.state.settings = app.state.settings.model_copy(update=limits)
    app.state.import_install_limiters = install_limiters(app.state.settings)


async def _used(client, headers: dict[str, str]) -> int:
    response = await client.get(ALLOWANCE_URL, headers=headers)
    assert response.status_code == 200, response.text
    return response.json()["used"]


@pytest.mark.parametrize(
    ("body", "given", "photo_pages"),
    [
        pytest.param(PHOTO, PHOTO["image_base64"], 1, id="photo"),
        pytest.param(TEXT, "Sally Ann", 0, id="text"),
    ],
)
async def test_read_returns_tunes_and_allowance(
    client, premium_headers, tune_reader, body, given, photo_pages
) -> None:
    response = await client.post(READ_URL, json=body, headers=await premium_headers("user_a"))

    assert response.status_code == 200, response.text
    assert tune_reader.read == [given]
    answer = response.json()
    assert [tune["title"] for tune in answer["tunes"]] == ["Sally Ann"]
    assert answer["allowance"]["limit"] is None
    assert answer["allowance"]["photo_pages_this_month"] == photo_pages


@pytest.mark.usefixtures("tune_reader")
async def test_public_read_returns_tunes_and_the_limits(app: FastAPI, client) -> None:
    _set_limits(app, import_free_reads=5, import_photo_pages_per_premium_account_per_month=70)
    headers = install_headers()

    response = await client.post(PUBLIC_READ_URL, json=PHOTO, headers=headers)
    allowance = await client.get(PUBLIC_ALLOWANCE_URL, headers=headers)

    assert response.status_code == 200, response.text
    answer = response.json()
    assert [tune["title"] for tune in answer["tunes"]] == ["Sally Ann"]
    # The device keeps its own count, so nothing is used and the limits of both plans are given.
    assert (answer["allowance"]["used"], answer["allowance"]["limit"]) == (0, 5)
    assert answer["allowance"]["photo_pages_per_month"] == 70
    assert allowance.json() == answer["allowance"]


@pytest.mark.parametrize("url", [READ_URL, PUBLIC_READ_URL])
async def test_no_connection_is_held_during_the_read(
    client, auth_headers, engine: AsyncEngine, tune_reader, url
) -> None:
    held: list[int] = []

    async def count_connections() -> None:
        held.append(engine.pool.checkedout())

    tune_reader.on_read = count_connections

    response = await client.post(
        url, json=PHOTO, headers={**auth_headers("user_a"), **install_headers()}
    )

    assert response.status_code == 200, response.text
    assert held == [0]


@pytest.mark.parametrize(
    ("method", "url"), [("POST", PUBLIC_READ_URL), ("GET", PUBLIC_ALLOWANCE_URL)]
)
@pytest.mark.parametrize(
    ("headers", "status"),
    [
        pytest.param({"X-Install-ID": uid()}, 404, id="no-platform"),
        pytest.param({"X-Install-ID": uid(), **client_headers("web", "1.0.0")}, 404, id="web"),
        pytest.param(client_headers("ios", "1.0.0"), 422, id="no-install-id"),
        pytest.param(install_headers("not-a-uuid"), 422, id="bad-install-id"),
    ],
)
async def test_public_read_needs_an_apple_client_and_install_id(
    client, tune_reader, method, url, headers, status
) -> None:
    body = TEXT if method == "POST" else None

    response = await client.request(method, url, json=body, headers=headers)

    assert response.status_code == status
    assert tune_reader.read == []


@pytest.mark.parametrize(
    "headers",
    [
        pytest.param({"X-Install-ID": "not-a-uuid"}, id="no-platform"),
        pytest.param(client_headers("ios", "1.0.0"), id="no-install-id"),
        pytest.param(install_headers("not-a-uuid"), id="bad-install-id"),
    ],
)
async def test_a_public_read_with_bad_headers_is_refused_before_it_is_received(
    app: FastAPI, client, headers
) -> None:
    received: list[bytes] = []

    async def upload() -> AsyncIterator[bytes]:
        received.append(b"{")
        yield b"{"

    _set_slots(app, per_caller=1, together=1)
    with app.state.import_install_read_slots.hold(None):
        response = await client.post(PUBLIC_READ_URL, content=upload(), headers={**JSON, **headers})

    # FastAPI checks the same headers for the allowance.
    allowance = await client.get(PUBLIC_ALLOWANCE_URL, headers=headers)
    assert (response.status_code, response.json()) == (allowance.status_code, allowance.json())
    assert received == []


@pytest.mark.parametrize("url", [READ_URL, PUBLIC_READ_URL])
@pytest.mark.usefixtures("tune_reader")
async def test_a_body_leaves_memory_with_its_slot(client, auth_headers, mocker, url) -> None:
    # Sentry's integration keeps each request until its answer is sent, as this spy does.
    kept = mocker.spy(imports_router, "_receive_body")

    response = await client.post(
        url, json=TEXT, headers={**auth_headers("user_a"), **install_headers()}
    )

    assert response.status_code == 200, response.text
    [request] = kept.call_args.args
    assert "Sally Ann" not in repr(vars(request))


@pytest.mark.parametrize("url", [READ_URL, PUBLIC_READ_URL])
async def test_without_a_key_answers_503(client, auth_headers, url) -> None:
    headers = auth_headers("user_a")

    response = await client.post(url, json=TEXT, headers={**headers, **install_headers()})

    assert response.status_code == 503
    assert response.json()["read_failure"] == "not_configured"
    assert await _used(client, headers) == 0


@pytest.mark.parametrize(
    ("setting", "caller", "limit"),
    [
        ("import_free_reads", "free", "free"),
        ("import_photo_pages_per_account_per_day", "premium", "day"),
        ("import_photo_pages_per_premium_account_per_month", "premium", "month"),
        ("import_photo_pages_per_install_per_day", "install", "day"),
        ("import_photo_pages_without_account_per_day", "install", "day"),
        ("import_photo_pages_per_day", "free", "day"),
        ("import_photo_pages_per_day", "install", "day"),
    ],
)
@pytest.mark.usefixtures("tune_reader")
async def test_each_limit_says_which_one_it_is(
    app: FastAPI, client, auth_headers, premium_headers, setting, caller, limit
) -> None:
    _set_limits(app, **{setting: 1})
    if caller == "install":
        url, headers = PUBLIC_READ_URL, install_headers()
    else:
        url = READ_URL
        headers = await premium_headers("user_a") if caller == "premium" else auth_headers("user_a")
    assert (await client.post(url, json=PHOTO, headers=headers)).status_code == 200

    response = await client.post(url, json=PHOTO, headers=headers)

    assert response.status_code == 429
    assert response.json()["limit"] == limit
    assert int(response.headers["Retry-After"]) >= 1
    assert len(app.state.tune_reader.read) == 1


@pytest.mark.parametrize(
    ("setting", "url"),
    [
        ("import_photo_pages_per_day", READ_URL),
        ("import_photo_pages_per_day", PUBLIC_READ_URL),
        ("import_photo_pages_without_account_per_day", PUBLIC_READ_URL),
        ("import_photo_pages_per_install_per_day", PUBLIC_READ_URL),
        ("import_texts_per_day", READ_URL),
        ("import_texts_per_day", PUBLIC_READ_URL),
        ("import_texts_without_account_per_day", PUBLIC_READ_URL),
        ("import_texts_per_install_per_day", PUBLIC_READ_URL),
    ],
)
async def test_reading_turned_off_by_a_limit_of_zero_answers_as_without_a_key(
    app: FastAPI, client, auth_headers, verify_session, tune_reader, setting, url
) -> None:
    body = PHOTO if "photo" in setting else TEXT
    # With no free reads either, the answer still says that reading is off, not that they are used.
    _set_limits(app, **{setting: 0, "import_free_reads": 0})
    headers = auth_headers("user_a")

    response = await client.post(url, json=body, headers={**headers, **install_headers()})

    assert response.status_code == 503
    assert response.json()["read_failure"] == "not_configured"
    assert tune_reader.read == []
    assert await _used(client, headers) == 0
    assert await verify_session.scalar(select(func.count()).select_from(ImportUse)) == 0


def _set_slots(app: FastAPI, *, per_caller: int, together: int) -> None:
    """Give accounts and installs new slots, so one test covers both routes."""
    app.state.import_account_read_slots = ReadSlots(per_caller=per_caller, together=together)
    app.state.import_install_read_slots = ReadSlots(per_caller=per_caller, together=together)


async def _counted_reads(session: AsyncSession) -> int | None:
    return await session.scalar(
        select(ImportUse.count).where(ImportUse.scope == ImportUseScope.EVERYONE.value)
    )


@pytest.mark.parametrize("same_caller", [True, False], ids=["one-caller", "all-together"])
@pytest.mark.parametrize("is_uploading", [True, False], ids=["during-upload", "during-read"])
@pytest.mark.parametrize("url", [READ_URL, PUBLIC_READ_URL])
@pytest.mark.usefixtures("tune_reader")
async def test_a_read_past_the_limit_at_once_is_refused_and_not_counted(
    app: FastAPI, client, auth_headers, verify_session, url, is_uploading, same_caller
) -> None:
    _set_slots(app, per_caller=1 if same_caller else 5, together=5 if same_caller else 1)
    first = {**auth_headers("user_a"), **install_headers()}
    second = {**auth_headers("user_b"), **install_headers()}
    refused_caller = first if same_caller else second
    has_slot, may_end = asyncio.Event(), asyncio.Event()

    async def wait() -> None:
        has_slot.set()
        await may_end.wait()

    async def upload() -> AsyncIterator[bytes]:
        photo = json.dumps(PHOTO).encode()
        yield photo[:-1]
        if is_uploading:
            await wait()
        yield photo[-1:]

    if not is_uploading:
        app.state.tune_reader.on_read = wait
    running = asyncio.create_task(client.post(url, content=upload(), headers={**JSON, **first}))
    async with asyncio.timeout(5):
        await has_slot.wait()
        refused = await client.post(url, json=PHOTO, headers=refused_caller)
        may_end.set()
        assert (await running).status_code == 200

    assert refused.status_code == 429
    assert refused.json()["limit"] == "wait"
    # Even a fast read holds its slot for 10 seconds, and the apps wait only a few times.
    assert int(refused.headers["Retry-After"]) >= 10
    assert (await client.post(url, json=PHOTO, headers=refused_caller)).status_code == 200
    assert await _counted_reads(verify_session) == 2


async def _endless_upload() -> AsyncIterator[bytes]:
    yield b"{"
    await asyncio.Event().wait()


async def _lost_upload() -> AsyncIterator[bytes]:
    yield b"{"
    raise ClientDisconnect


async def _large_upload() -> AsyncIterator[bytes]:
    yield b" " * (IMPORT_READ_MAX_BODY_BYTES + 1)


@pytest.mark.parametrize("url", [READ_URL, PUBLIC_READ_URL])
@pytest.mark.parametrize(
    ("upload", "status"),
    [
        pytest.param(_endless_upload, 429, id="too-slow"),
        pytest.param(_lost_upload, 400, id="disconnected"),
        pytest.param(_large_upload, 413, id="too-large"),
    ],
)
@pytest.mark.usefixtures("tune_reader")
async def test_an_upload_that_fails_frees_its_slot_and_is_not_counted(
    app: FastAPI, client, auth_headers, verify_session, url, upload, status
) -> None:
    _set_slots(app, per_caller=1, together=1)
    headers = {**auth_headers("user_a"), **install_headers()}

    with pytest.MonkeyPatch.context() as patch:
        if status == 429:
            patch.setattr(imports_router, "READ_BODY_TIMEOUT_SECONDS", 0.01)
        async with asyncio.timeout(5):
            response = await client.post(url, content=upload(), headers={**JSON, **headers})

    assert response.status_code == status
    # A slow upload answers as a busy API does, which the apps know how to wait for.
    assert response.json().get("limit") == ("wait" if status == 429 else None)
    assert app.state.tune_reader.read == []
    assert await _counted_reads(verify_session) is None
    assert (await client.post(url, json=PHOTO, headers=headers)).status_code == 200


@pytest.mark.parametrize("url", [READ_URL, PUBLIC_READ_URL])
@pytest.mark.parametrize("is_uploading", [True, False], ids=["during-upload", "during-read"])
async def test_a_cancelled_request_frees_its_slot(
    app: FastAPI, client, auth_headers, tune_reader, url, is_uploading
) -> None:
    _set_slots(app, per_caller=1, together=1)
    headers = {**auth_headers("user_a"), **install_headers()}
    has_slot = asyncio.Event()

    async def wait() -> None:
        has_slot.set()
        await asyncio.Event().wait()

    async def upload() -> AsyncIterator[bytes]:
        if is_uploading:
            await wait()
        yield json.dumps(PHOTO).encode()

    tune_reader.on_read = wait
    request = asyncio.create_task(client.post(url, content=upload(), headers={**JSON, **headers}))
    async with asyncio.timeout(5):
        await has_slot.wait()
    request.cancel()
    with pytest.raises(asyncio.CancelledError):
        await request

    tune_reader.on_read = None
    assert (await client.post(url, json=PHOTO, headers=headers)).status_code == 200


@pytest.mark.parametrize(
    ("reason", "limit"),
    [
        (LimitReason.IMPORT_PLAYLIST, b'"limit":"wait"'),
        (LimitReason.LINK_RESOLVE_BATCH, b'"limit":"wait"'),
        (LimitReason.LINK_RESOLVE, None),
    ],
)
def test_a_limit_that_only_needs_time_says_wait(reason: LimitReason, limit: bytes | None) -> None:
    body = bytes(problem_response(TooManyRequestsError(5, reason=reason)).body)

    assert limit in body if limit else b'"limit"' not in body


@pytest.mark.parametrize(
    ("failure", "status", "used"),
    [
        (ImportReadFailure.REFUSED, 502, 1),
        (ImportReadFailure.UNREADABLE, 502, 1),
        (ImportReadFailure.UNAVAILABLE, 502, 0),
        (ImportReadFailure.TIMED_OUT, 504, 0),
    ],
)
async def test_a_failed_read_says_why(
    client, auth_headers, tune_reader, failure: ImportReadFailure, status, used
) -> None:
    tune_reader.error = ReadFailedError(failure)
    headers = auth_headers("user_a")

    response = await client.post(READ_URL, json=TEXT, headers=headers)
    public = await client.post(PUBLIC_READ_URL, json=TEXT, headers=install_headers())

    for answer in (response, public):
        assert answer.status_code == status
        assert answer.json()["read_failure"] == failure
    # Only a read that Claude answered uses a free one.
    assert await _used(client, headers) == used


@pytest.mark.parametrize(
    ("failure", "photo_pages"),
    [(ImportReadFailure.UNREADABLE, 1), (ImportReadFailure.TIMED_OUT, 0)],
)
async def test_a_premium_photo_with_no_answer_is_given_back_to_the_month(
    client, premium_headers, tune_reader, failure: ImportReadFailure, photo_pages
) -> None:
    tune_reader.error = ReadFailedError(failure)
    headers = await premium_headers("user_a")

    await client.post(READ_URL, json=PHOTO, headers=headers)

    allowance = await client.get(ALLOWANCE_URL, headers=headers)
    assert allowance.json()["photo_pages_this_month"] == photo_pages


@pytest.mark.parametrize("stopped", [True, False], ids=["cancelled", "fault"])
async def test_a_read_that_never_finished_is_given_back(
    client, auth_headers, tune_reader, stopped
) -> None:
    headers = auth_headers("user_a")
    reading = asyncio.Event()
    used_during_read: list[int] = []

    async def stop() -> None:
        used_during_read.append(await _used(client, headers))
        reading.set()
        if stopped:
            await asyncio.Event().wait()
        raise RuntimeError

    tune_reader.on_read = stop
    request = asyncio.create_task(client.post(READ_URL, json=TEXT, headers=headers))
    async with asyncio.timeout(5):
        await reading.wait()
    if stopped:
        request.cancel()

    with pytest.raises(asyncio.CancelledError if stopped else RuntimeError):
        await request

    assert used_during_read == [1]
    assert await _used(client, headers) == 0


async def test_a_failed_give_back_keeps_the_reason_of_the_read(
    client, auth_headers, tune_reader, mocker, caplog: pytest.LogCaptureFixture
) -> None:
    tune_reader.error = ReadFailedError(ImportReadFailure.TIMED_OUT)
    mocker.patch.object(
        AsyncSession, "commit", side_effect=[None, OperationalError("update", {}, Exception())]
    )

    response = await client.post(READ_URL, json=TEXT, headers=auth_headers("user_a"))

    assert response.status_code == 504
    assert response.json()["read_failure"] == "timed_out"
    [record] = [r for r in caplog.records if r.name == "crosstune.imports.router"]
    assert record.levelno == logging.ERROR


@pytest.mark.parametrize(
    "deleting", [pytest.param(False, id="sync-push"), pytest.param(True, id="account-deletion")]
)
async def test_only_a_held_row_stops_a_give_back(
    app, client, auth_headers, engine: AsyncEngine, tune_reader, caplog, deleting
) -> None:
    _set_limits(app, request_lock_timeout_seconds=0.05)
    headers = auth_headers("user_a")
    user_id = await fetch_user_id(client, headers)
    tune_reader.error = ReadFailedError(ImportReadFailure.TIMED_OUT)
    async with AsyncSession(bind=engine) as other:

        async def hold() -> None:
            await lock_user(other, user_id)
            if deleting:
                await other.execute(delete(User).where(User.id == user_id))

        tune_reader.on_read = hold
        async with asyncio.timeout(5):
            response = await client.post(READ_URL, json=TEXT, headers=headers)
        await other.rollback()

    assert response.status_code == 504
    assert response.json()["read_failure"] == "timed_out"
    logged = [r.levelno for r in caplog.records if r.name == "crosstune.imports.router"]
    assert logged == ([logging.ERROR] if deleting else [])
    assert await _used(client, headers) == (1 if deleting else 0)


async def test_a_device_count_raises_the_accounts(client, auth_headers) -> None:
    headers = auth_headers("user_a")

    response = await client.put(ALLOWANCE_URL, json={"used": 2}, headers=headers)

    assert response.status_code == 200, response.text
    assert response.json()["used"] == 2
    assert await _used(client, headers) == 2


async def _until_waiting_on_a_lock(engine: AsyncEngine) -> None:
    query = text(
        "select count(*) from pg_stat_activity"
        " where datname = current_database() and wait_event_type = 'Lock'"
    )
    while True:
        async with engine.connect() as conn:
            if await conn.scalar(query):
                return
        await asyncio.sleep(0.01)


@pytest.mark.parametrize(
    ("method", "url", "body"),
    [("POST", READ_URL, TEXT), ("PUT", ALLOWANCE_URL, {"used": 1})],
    ids=["read", "allowance"],
)
async def test_an_account_deleted_meanwhile_answers_as_deleted(
    client, auth_headers, engine: AsyncEngine, tune_reader, method, url, body
) -> None:
    headers = auth_headers("user_a")
    user_id = await fetch_user_id(client, headers)
    async with AsyncSession(bind=engine) as deletion:
        await lock_user(deletion, user_id)
        await deletion.execute(delete(User).where(User.id == user_id))
        request = asyncio.create_task(client.request(method, url, json=body, headers=headers))
        async with asyncio.timeout(5):
            await _until_waiting_on_a_lock(engine)
        await deletion.commit()

    response = await request

    assert response.status_code == 401, response.text
    assert response.json()["type"] == ACCOUNT_DELETED_PROBLEM
    assert tune_reader.read == []


@pytest.mark.parametrize(
    ("method", "url"), [("POST", PUBLIC_READ_URL), ("GET", PUBLIC_ALLOWANCE_URL)]
)
async def test_a_public_request_logs_its_install_and_no_text(
    client, caplog: pytest.LogCaptureFixture, method, url
) -> None:
    caplog.set_level(logging.INFO)
    install_id = uid()

    # With no key, the read is refused, and its line still names the install.
    await client.request(
        method, url, json={"text": "privatewords"}, headers=install_headers(install_id)
    )

    [record] = [record for record in caplog.records if record.name == REQUEST_LOGGER]
    assert record.install_id == install_id
    assert not any("privatewords" in f"{r.getMessage()} {vars(r)}" for r in caplog.records)
