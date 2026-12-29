"""How many AI reads of tune lists an account, an install, and everyone may make."""

from __future__ import annotations

import asyncio
import uuid
from dataclasses import replace
from datetime import UTC, date, datetime, timedelta
from typing import TYPE_CHECKING

import anyio
import pytest
from sqlalchemy import func, select

from crosstune.config import Settings
from crosstune.errors import LimitReason, TooManyRequestsError
from crosstune.imports.allowance import (
    KEPT_DAYS,
    AccountCaller,
    InstallCaller,
    ReadLimits,
    ReadSlots,
    Refusal,
    allowance_for,
    give_back,
    got_no_answer,
    prune,
    raise_to,
    read_limits,
    reserve,
)
from crosstune.models import ImportTotal, ImportUse
from crosstune.ratelimit import RateLimiter
from crosstune.vocabulary import ImportReadFailure, ImportReadKind
from tests.helpers import add_user, until_waiting_or_done

if TYPE_CHECKING:
    from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

    from crosstune.imports.allowance import Caller

pytestmark = pytest.mark.anyio

PHOTO, TEXT = ImportReadKind.PHOTO, ImportReadKind.TEXT
# Late on the last day of a month, so a test can step into the next day and month at once.
NOW = datetime(2026, 11, 30, 23, 59, 30, tzinfo=UTC)
NEXT_DAY = datetime(2026, 12, 1, tzinfo=UTC)
DAY_SECONDS = 86_400.0
LIMITS = ReadLimits(
    free_total=3,
    per_account=50,
    per_account_month=100,
    per_install=50,
    without_account=50,
    everyone=50,
)


async def _reserve(
    sessionmaker: async_sessionmaker[AsyncSession],
    caller: Caller,
    kind: ImportReadKind = PHOTO,
    *,
    limits: ReadLimits = LIMITS,
    now: datetime = NOW,
) -> Refusal | None:
    async with sessionmaker() as session, session.begin():
        return await reserve(session, caller=caller, kind=kind, limits=limits, now=now)


async def _reserve_at_once(
    sessionmaker: async_sessionmaker[AsyncSession],
    reads: list[tuple[Caller, ImportReadKind]],
    limits: ReadLimits,
) -> list[LimitReason | None]:
    """Reserve every read in a transaction of its own, all at the same time."""
    reasons: list[LimitReason | None] = []

    async def one(caller: Caller, kind: ImportReadKind) -> None:
        refusal = await _reserve(sessionmaker, caller, kind, limits=limits)
        reasons.append(refusal.reason if refusal else None)

    async with anyio.create_task_group() as group:
        for caller, kind in reads:
            group.start_soon(one, caller, kind)
    return reasons


async def _give_back(
    sessionmaker: async_sessionmaker[AsyncSession], caller: Caller, kind: ImportReadKind = PHOTO
) -> None:
    async with sessionmaker() as session, session.begin():
        await give_back(session, caller=caller, kind=kind, now=NOW)


async def _pages_this_month(
    sessionmaker: async_sessionmaker[AsyncSession], caller: AccountCaller
) -> int:
    async with sessionmaker() as session:
        allowance = await allowance_for(
            session, user_id=caller.user_id, premium=True, settings=Settings(), now=NOW
        )
    return allowance.photo_pages_this_month


async def _account(session: AsyncSession, *, premium: bool = False) -> AccountCaller:
    user_id = await add_user(session)
    await session.commit()
    return AccountCaller(user_id=user_id, premium=premium)


def _install(limit: int = LIMITS.per_install) -> InstallCaller:
    limiters = {
        kind: RateLimiter(limit=limit, window_seconds=DAY_SECONDS) for kind in ImportReadKind
    }
    return InstallCaller(install_id=uuid.uuid4(), limiters=limiters)


async def _set_total(
    sessionmaker: async_sessionmaker[AsyncSession], caller: AccountCaller, used: int
) -> None:
    async with sessionmaker() as session, session.begin():
        await raise_to(session, user_id=caller.user_id, used=used)


async def _total(sessionmaker: async_sessionmaker[AsyncSession], caller: AccountCaller) -> int:
    async with sessionmaker() as session:
        count = await session.scalar(
            select(ImportTotal.count).where(ImportTotal.user_id == caller.user_id)
        )
    return count or 0


async def _counts(sessionmaker: async_sessionmaker[AsyncSession]) -> dict[str, int]:
    """Every count in the database: the reads of each scope, and the free totals."""
    async with sessionmaker() as session:
        rows = await session.execute(
            select(ImportUse.scope, func.sum(ImportUse.count)).group_by(ImportUse.scope)
        )
        counts = {scope: int(count) for scope, count in rows}
        total = await session.scalar(select(func.sum(ImportTotal.count)))
    return {**counts, "total": int(total or 0)}


async def test_a_photo_and_a_text_at_once_share_the_last_read(sessionmaker, verify_session) -> None:
    caller = await _account(verify_session)
    await _set_total(sessionmaker, caller, used=2)

    reasons = await _reserve_at_once(sessionmaker, [(caller, PHOTO), (caller, TEXT)], LIMITS)

    assert set(reasons) == {None, LimitReason.IMPORT_FREE_TOTAL}
    assert await _counts(sessionmaker) == {"account": 1, "everyone": 1, "total": 3}


@pytest.mark.parametrize(
    ("failure", "used"),
    [
        (ImportReadFailure.TIMED_OUT, 0),
        (ImportReadFailure.UNAVAILABLE, 0),
        (ImportReadFailure.REFUSED, 1),
        (ImportReadFailure.UNREADABLE, 1),
    ],
)
async def test_only_a_read_with_no_answer_is_given_back(
    sessionmaker, verify_session, failure: ImportReadFailure, used: int
) -> None:
    caller = await _account(verify_session)
    assert await _reserve(sessionmaker, caller) is None

    if got_no_answer(failure):
        await _give_back(sessionmaker, caller)

    # A day's counts keep the read either way.
    assert await _counts(sessionmaker) == {"account": 1, "everyone": 1, "total": used}


async def test_give_back_never_goes_below_zero(sessionmaker, verify_session) -> None:
    caller = await _account(verify_session)
    assert await _reserve(sessionmaker, caller) is None

    for _ in range(2):
        await _give_back(sessionmaker, caller)

    assert await _total(sessionmaker, caller) == 0
    assert await _pages_this_month(sessionmaker, caller) == 0


async def test_photos_with_no_answer_leave_the_month_but_not_the_day(
    sessionmaker, verify_session
) -> None:
    caller = await _account(verify_session, premium=True)
    limits = replace(LIMITS, per_account=3, per_account_month=2)
    assert [await _reserve(sessionmaker, caller, limits=limits) for _ in range(2)] == [None] * 2
    monthly = await _reserve(sessionmaker, caller, limits=limits)

    # Both reads fail at the same time.
    async with anyio.create_task_group() as group:
        for _ in range(2):
            group.start_soon(_give_back, sessionmaker, caller)

    assert monthly is not None
    assert monthly.reason == LimitReason.IMPORT_ACCOUNT_MONTHLY
    assert await _pages_this_month(sessionmaker, caller) == 0
    assert await _reserve(sessionmaker, caller, limits=limits) is None
    assert await _pages_this_month(sessionmaker, caller) == 1
    daily = await _reserve(sessionmaker, caller, limits=limits)
    assert daily is not None
    assert daily.reason == LimitReason.IMPORT_ACCOUNT_DAILY
    assert await _counts(sessionmaker) == {"account": 3, "everyone": 3, "total": 0}


async def test_a_text_given_back_leaves_the_photos_of_the_month(
    sessionmaker, verify_session
) -> None:
    caller = await _account(verify_session, premium=True)
    for kind in (PHOTO, TEXT):
        assert await _reserve(sessionmaker, caller, kind) is None

    await _give_back(sessionmaker, caller, TEXT)

    assert await _pages_this_month(sessionmaker, caller) == 1


async def test_premium_has_no_total(sessionmaker, verify_session) -> None:
    caller = await _account(verify_session, premium=True)
    await _set_total(sessionmaker, caller, used=2)

    results = [await _reserve(sessionmaker, caller, kind) for kind in (PHOTO, TEXT) * 2]
    await _give_back(sessionmaker, caller)

    assert results == [None] * 4
    # The free read that was left is there again if Premium ends.
    assert await _total(sessionmaker, caller) == 2


async def test_premium_month_limit_holds_for_two_pages_at_once_and_resets_on_the_1st(
    engine, sessionmaker, verify_session
) -> None:
    caller = await _account(verify_session, premium=True)
    limits = replace(LIMITS, per_account_month=3)
    # The last day of the month before does not count. The first day of this one does.
    for day in (date(2026, 10, 31), date(2026, 11, 1), date(2026, 11, 15)):
        noon = datetime(day.year, day.month, day.day, 12, tzinfo=UTC)
        assert await _reserve(sessionmaker, caller, limits=limits, now=noon) is None

    # On either side of a midnight, the two pages share no day's count, only the month.
    async with sessionmaker() as session, session.begin():
        first = await reserve(
            session, caller=caller, kind=PHOTO, limits=limits, now=NOW - timedelta(days=1)
        )
        second = asyncio.create_task(_reserve(sessionmaker, caller, limits=limits))
        await until_waiting_or_done(engine, second)

    assert first is None
    assert await second == Refusal(
        reason=LimitReason.IMPORT_ACCOUNT_MONTHLY, retry_after_seconds=30
    )
    mid_month = datetime(2026, 11, 20, tzinfo=UTC)
    assert await _reserve(sessionmaker, caller, limits=limits, now=mid_month) == Refusal(
        reason=LimitReason.IMPORT_ACCOUNT_MONTHLY,
        retry_after_seconds=(NEXT_DAY - mid_month).total_seconds(),
    )
    assert await _reserve(sessionmaker, caller, limits=limits, now=NEXT_DAY) is None


@pytest.mark.parametrize("kind", list(ImportReadKind))
async def test_premium_daily_limit_resets_at_midnight(
    sessionmaker, verify_session, kind: ImportReadKind
) -> None:
    caller = await _account(verify_session, premium=True)
    limits = replace(LIMITS, per_account=1)
    assert await _reserve(sessionmaker, caller, kind, limits=limits) is None
    before = await _counts(sessionmaker)

    refusal = await _reserve(sessionmaker, caller, kind, limits=limits)

    assert refusal == Refusal(reason=LimitReason.IMPORT_ACCOUNT_DAILY, retry_after_seconds=30)
    assert await _counts(sessionmaker) == before
    assert await _reserve(sessionmaker, caller, kind, limits=limits, now=NEXT_DAY) is None


async def test_a_free_account_whose_reads_all_fail_stops_at_its_daily_limit(
    sessionmaker, verify_session
) -> None:
    caller = await _account(verify_session)
    # More than the free total, which never fills, since every read is given back.
    limits = replace(LIMITS, free_total=1, per_account=2)

    refusals = []
    for _ in range(4):
        refusals.append(await _reserve(sessionmaker, caller, limits=limits))
        if refusals[-1] is None:
            await _give_back(sessionmaker, caller)

    refused = Refusal(reason=LimitReason.IMPORT_ACCOUNT_DAILY, retry_after_seconds=30)
    assert refusals == [None, None, refused, refused]
    assert await _counts(sessionmaker) == {"account": 2, "everyone": 2, "total": 0}


async def test_install_daily_limit_holds_for_two_pages_at_once(
    sessionmaker, verify_session
) -> None:
    install, other = _install(limit=1), _install(limit=1)

    reasons = await _reserve_at_once(sessionmaker, [(install, PHOTO)] * 2, LIMITS)

    assert set(reasons) == {None, LimitReason.IMPORT_INSTALL_DAILY}
    assert await _counts(sessionmaker) == {"without_account": 1, "everyone": 1, "total": 0}
    # Each kind and each install has a count of its own.
    assert await _reserve(sessionmaker, install, TEXT) is None
    assert await _reserve(sessionmaker, other) is None


async def test_the_limit_of_all_installs_leaves_accounts_alone(
    sessionmaker, verify_session
) -> None:
    limits = replace(LIMITS, without_account=1)
    refused = _install(limit=1)
    assert await _reserve(sessionmaker, _install(), limits=limits) is None

    refusal = await _reserve(sessionmaker, refused, limits=limits)

    assert refusal == Refusal(
        reason=LimitReason.IMPORT_WITHOUT_ACCOUNT_DAILY, retry_after_seconds=30
    )
    assert await _reserve(sessionmaker, await _account(verify_session), limits=limits) is None
    # The refused read did not use the install's only one.
    assert await _reserve(sessionmaker, refused, limits=limits, now=NEXT_DAY) is None


async def test_everyone_limit_refuses_all_callers(sessionmaker, verify_session) -> None:
    limits = replace(LIMITS, everyone=5)
    callers: list[Caller] = [
        await _account(verify_session),
        await _account(verify_session),
        await _account(verify_session, premium=True),
        _install(),
        _install(),
    ]

    reasons = await _reserve_at_once(
        sessionmaker, [(caller, PHOTO) for caller in callers * 2], limits
    )

    assert reasons.count(None) == 5
    assert reasons.count(LimitReason.IMPORT_DAILY) == 5
    # Every counted read is in one other scope, so a refused read left nothing behind.
    counts = await _counts(sessionmaker)
    assert counts["everyone"] == counts.get("account", 0) + counts.get("without_account", 0) == 5
    for caller in callers:
        refusal = await _reserve(sessionmaker, caller, limits=limits)
        assert refusal == Refusal(reason=LimitReason.IMPORT_DAILY, retry_after_seconds=30)
    assert await _counts(sessionmaker) == counts


@pytest.mark.parametrize(
    ("limits", "refused", "reason"),
    [
        (replace(LIMITS, free_total=0), "free", LimitReason.IMPORT_FREE_TOTAL),
        (replace(LIMITS, per_account=0), "premium", LimitReason.IMPORT_ACCOUNT_DAILY),
        (replace(LIMITS, per_account_month=0), "premium", LimitReason.IMPORT_ACCOUNT_MONTHLY),
    ],
)
async def test_an_account_limit_of_zero_allows_no_read(
    sessionmaker, verify_session, limits: ReadLimits, refused: str, reason: LimitReason
) -> None:
    caller = await _account(verify_session, premium=refused == "premium")

    refusal = await _reserve(sessionmaker, caller, limits=limits)

    assert refusal is not None
    assert refusal.reason is reason
    assert await _counts(sessionmaker) == {"total": 0}


def test_a_read_slot_is_free_again_after_every_way_out() -> None:
    slots = ReadSlots(per_caller=1, together=1)
    caller, other = uuid.uuid4(), uuid.uuid4()
    for error in (RuntimeError, asyncio.CancelledError):
        with pytest.raises(error), slots.hold(caller):
            raise error

    with slots.hold(caller), pytest.raises(TooManyRequestsError), slots.hold(other):
        pass

    # The refusal by the shared limit gave back the other caller's own slot.
    with slots.hold(other):
        pass


async def test_device_count_only_raises(sessionmaker, verify_session) -> None:
    caller = await _account(verify_session)
    totals = []

    for used in (1, 3, 2):
        await _set_total(sessionmaker, caller, used=used)
        totals.append(await _total(sessionmaker, caller))

    assert totals == [1, 3, 3]


async def test_total_never_resets_on_a_later_day(sessionmaker, verify_session) -> None:
    caller = await _account(verify_session)
    for days in range(LIMITS.free_total):
        assert await _reserve(sessionmaker, caller, now=NOW + timedelta(days=days)) is None

    refusal = await _reserve(sessionmaker, caller, now=NOW + timedelta(days=400))

    assert refusal is not None
    assert refusal.reason is LimitReason.IMPORT_FREE_TOTAL
    assert refusal.retry_after_seconds > 0


async def test_allowance_shows_the_limits_of_the_plan(sessionmaker, verify_session) -> None:
    caller = await _account(verify_session)
    settings = Settings(import_free_reads=3, import_photo_pages_per_premium_account_per_month=100)
    # A photo of the month before, then a photo and a text of this month.
    for kind, now in ((PHOTO, NOW), (PHOTO, NEXT_DAY), (TEXT, NEXT_DAY)):
        assert await _reserve(sessionmaker, caller, kind, now=now) is None

    async with sessionmaker() as session:
        free, premium = [
            await allowance_for(
                session, user_id=caller.user_id, premium=premium, settings=settings, now=NEXT_DAY
            )
            for premium in (False, True)
        ]

    assert free.model_dump() == {
        "used": 3,
        "limit": 3,
        "photo_pages_this_month": 1,
        "photo_pages_per_month": None,
        "month_resets_on": None,
    }
    # Bought after those reads, Premium starts from the photo page already read this month.
    assert premium.model_dump() == {
        "used": 3,
        "limit": None,
        "photo_pages_this_month": 1,
        "photo_pages_per_month": 100,
        "month_resets_on": date(2027, 1, 1),
    }


async def test_a_month_leaves_out_the_pages_of_the_next(sessionmaker, verify_session) -> None:
    caller = await _account(verify_session, premium=True)
    # A read that began before midnight can be answered after another one began past it.
    for now in (NOW, NEXT_DAY):
        assert await _reserve(sessionmaker, caller, now=now) is None

    async with sessionmaker() as session:
        allowance = await allowance_for(
            session, user_id=caller.user_id, premium=True, settings=Settings(), now=NOW
        )

    assert allowance.photo_pages_this_month == 1


def test_each_kind_reads_its_own_settings() -> None:
    settings = Settings(
        import_free_reads=1,
        import_photo_pages_per_account_per_day=2,
        import_photo_pages_per_premium_account_per_month=3,
        import_photo_pages_per_install_per_day=4,
        import_photo_pages_without_account_per_day=5,
        import_photo_pages_per_day=6,
        import_texts_per_account_per_day=7,
        import_texts_per_install_per_day=8,
        import_texts_without_account_per_day=9,
        import_texts_per_day=10,
    )

    assert read_limits(settings, kind=PHOTO) == ReadLimits(
        free_total=1,
        per_account=2,
        per_account_month=3,
        per_install=4,
        without_account=5,
        everyone=6,
    )
    assert read_limits(settings, kind=TEXT) == ReadLimits(
        free_total=1,
        per_account=7,
        per_account_month=None,
        per_install=8,
        without_account=9,
        everyone=10,
    )


async def test_prune_keeps_recent_days_and_every_total(sessionmaker, verify_session) -> None:
    caller = await _account(verify_session)
    for days_ago in (KEPT_DAYS + 1, KEPT_DAYS, 0):
        assert await _reserve(sessionmaker, caller, now=NOW - timedelta(days=days_ago)) is None

    async with sessionmaker() as session, session.begin():
        await prune(session, now=NOW)

    days = await verify_session.scalars(select(ImportUse.day).distinct().order_by(ImportUse.day))
    assert list(days) == [(NOW - timedelta(days=d)).date() for d in (KEPT_DAYS, 0)]
    assert await _total(sessionmaker, caller) == 3
