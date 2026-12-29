"""How many AI reads of tune lists each caller, and everyone together, may make.

Each read costs the operator money, so it is counted here before Claude is asked. The counts
live in Postgres, so they outlast a sleeping or restarted process. Only an install's own daily
count is in memory, because an install ID is never stored.
"""

from __future__ import annotations

import logging
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import UTC, datetime, time, timedelta
from typing import TYPE_CHECKING

from sqlalchemy import delete, func, select, update
from sqlalchemy.dialects.postgresql import insert

from crosstune.daily_use import next_day_start, report_high_use
from crosstune.db.base import utc_now
from crosstune.db.locks import lock_timeout, lock_user
from crosstune.errors import ImportReadError, LimitReason
from crosstune.imports.schemas import ReadAllowance
from crosstune.models import ImportTotal, ImportUse
from crosstune.ratelimit import ConcurrencyLimiter, RateLimiter, concurrency_slot
from crosstune.reportable import reportable
from crosstune.vocabulary import ImportReadFailure, ImportReadKind, ImportUseScope

if TYPE_CHECKING:
    import uuid
    from collections.abc import Generator, Hashable, Mapping

    from sqlalchemy.ext.asyncio import AsyncSession

    from crosstune.config import Settings

log = logging.getLogger(__name__)

# How many past days of counts the sweep keeps. More than a month, which the month limit sums.
KEPT_DAYS = 40
_DAY = timedelta(days=1)
_ALL_CALLERS = "all"
# A read holds its slot while its body is received, then for 10 to 46 seconds. The apps wait three
# times before they give up, and for no answer that asks for more than 60 seconds.
READ_SLOT_WAIT_SECONDS = 20.0
_NO_ANSWER = frozenset({ImportReadFailure.TIMED_OUT, ImportReadFailure.UNAVAILABLE})


@reportable
@dataclass(frozen=True, slots=True)
class AccountCaller:
    """An account that asks for a read, and whether it had Premium when it asked."""

    user_id: uuid.UUID
    premium: bool


@dataclass(frozen=True, slots=True)
class InstallCaller:
    """An install of the app that asks for a read with no account.

    `limiters` are the app's own from `install_limiters`, one set for every install.
    """

    install_id: uuid.UUID
    limiters: Mapping[ImportReadKind, RateLimiter]


type Caller = AccountCaller | InstallCaller


class ReadSlots:
    """How many reads may be received or run at once, for one caller and for all of one kind.

    Such a read keeps its photo in memory. Accounts and installs each need slots of their
    own, so an install ID made to equal an account's ID cannot take that account's slots.
    """

    def __init__(self, *, per_caller: int, together: int) -> None:
        self._per_caller = ConcurrencyLimiter(limit=per_caller)
        self._together = ConcurrencyLimiter(limit=together)

    @contextmanager
    def hold(self, caller_id: Hashable) -> Generator[None]:
        """Take a slot for the length of one read. Enter it before the read's body is received.

        Args:
            caller_id: Who asks for the read. Every caller with no ID shares None.

        Raises:
            TooManyRequestsError: Every slot of the caller, or of all callers, is in use.
        """
        with (
            concurrency_slot(
                self._per_caller,
                caller_id,
                reason=LimitReason.IMPORT_CALLER_CONCURRENCY,
                wait_seconds=READ_SLOT_WAIT_SECONDS,
            ),
            concurrency_slot(
                self._together,
                _ALL_CALLERS,
                reason=LimitReason.IMPORT_SHARED_CONCURRENCY,
                wait_seconds=READ_SLOT_WAIT_SECONDS,
            ),
        ):
            yield


@reportable
@dataclass(frozen=True, slots=True)
class ReadLimits:
    """How many reads of one kind are allowed. 0 allows none.

    `free_total` is a free account's reads of both kinds, ever. `per_account` is for every
    account, free or Premium, and one UTC day. `per_account_month` is for Premium accounts and
    one UTC month, where null means no limit. `per_install` is for any 24 hours, counted in
    memory. `without_account` and `everyone` are for one UTC day.
    """

    free_total: int
    per_account: int
    per_account_month: int | None
    per_install: int
    without_account: int
    everyone: int


@reportable
@dataclass(frozen=True, slots=True)
class Refusal:
    """A read that may not be made: which limit refused it, and how long until it may pass."""

    reason: LimitReason
    retry_after_seconds: float


class _RefusedError(Exception):
    """Leaves the savepoint of a refused read, which undoes the counts made before it."""

    def __init__(self, reason: LimitReason, wait: timedelta) -> None:
        super().__init__(reason.value)
        self.refusal = Refusal(reason=reason, retry_after_seconds=wait.total_seconds())


def read_limits(settings: Settings, *, kind: ImportReadKind) -> ReadLimits:
    """Read the configured limits for one kind of read.

    Returns:
        ReadLimits: The limits that `reserve` checks for `kind`.
    """
    match kind:
        case ImportReadKind.PHOTO:
            return ReadLimits(
                free_total=settings.import_free_reads,
                per_account=settings.import_photo_pages_per_account_per_day,
                per_account_month=settings.import_photo_pages_per_premium_account_per_month,
                per_install=settings.import_photo_pages_per_install_per_day,
                without_account=settings.import_photo_pages_without_account_per_day,
                everyone=settings.import_photo_pages_per_day,
            )
        case ImportReadKind.TEXT:
            return ReadLimits(
                free_total=settings.import_free_reads,
                per_account=settings.import_texts_per_account_per_day,
                per_account_month=None,
                per_install=settings.import_texts_per_install_per_day,
                without_account=settings.import_texts_without_account_per_day,
                everyone=settings.import_texts_per_day,
            )


def install_limiters(settings: Settings) -> dict[ImportReadKind, RateLimiter]:
    """Build the daily counts of every install, for the app to keep while it runs."""
    return {
        kind: RateLimiter(
            limit=read_limits(settings, kind=kind).per_install,
            window_seconds=_DAY.total_seconds(),
        )
        for kind in ImportReadKind
    }


def got_no_answer(failure: ImportReadFailure) -> bool:
    """Whether a read failed because Claude never answered, so `give_back` should follow."""
    return failure in _NO_ANSWER


def _month_start(now: datetime) -> datetime:
    return datetime.combine(now.astimezone(UTC).date().replace(day=1), time.min, tzinfo=UTC)


def _next_month_start(now: datetime) -> datetime:
    # 32 days after the 1st is always in the next month.
    return _month_start(_month_start(now) + timedelta(days=32))


async def _count_free_read(session: AsyncSession, *, user_id: uuid.UUID, limit: int) -> None:
    statement = (
        insert(ImportTotal)
        .values(user_id=user_id, count=1)
        .on_conflict_do_update(
            index_elements=[ImportTotal.user_id],
            set_={"count": ImportTotal.count + 1},
            where=ImportTotal.count < limit,
        )
        .returning(ImportTotal.count)
    )
    # The insert of a first read checks no limit.
    if limit == 0 or await session.scalar(statement) is None:
        # A used total never comes back, but a 429 must name a wait. A day keeps a client that
        # only follows the wait from asking often, and finds Premium if it was bought since.
        raise _RefusedError(LimitReason.IMPORT_FREE_TOTAL, wait=_DAY)


async def _count_day(
    session: AsyncSession,
    *,
    scope: ImportUseScope,
    user_id: uuid.UUID | None = None,
    kind: ImportReadKind,
    now: datetime,
    limit: int,
    reason: LimitReason,
) -> int:
    """Count one read in a scope's day, holding the row's lock until the caller commits.

    Returns:
        int: The day's count, this read included.

    Raises:
        _RefusedError: When the day's count is at `limit`.
    """
    # Each has its own partial unique index, since a null user_id never conflicts.
    if user_id is None:
        key, rows = ImportUse.scope, ImportUse.user_id.is_(None)
    else:
        key, rows = ImportUse.user_id, ImportUse.user_id.is_not(None)
    statement = (
        insert(ImportUse)
        .values(
            scope=scope.value,
            user_id=user_id,
            kind=kind.value,
            day=now.astimezone(UTC).date(),
            count=1,
        )
        .on_conflict_do_update(
            index_elements=[key, ImportUse.kind, ImportUse.day],
            index_where=rows,
            set_={"count": ImportUse.count + 1},
            where=ImportUse.count < limit,
        )
        .returning(ImportUse.count)
    )
    # The insert of a day's first read checks no limit.
    count = None if limit == 0 else await session.scalar(statement)
    if count is None:
        raise _RefusedError(reason, wait=next_day_start(now) - now)
    return count


async def _photo_pages_this_month(
    session: AsyncSession, *, user_id: uuid.UUID, now: datetime
) -> int:
    pages = await session.scalar(
        select(func.coalesce(func.sum(ImportUse.count - ImportUse.given_back), 0)).where(
            ImportUse.user_id == user_id,
            ImportUse.kind == ImportReadKind.PHOTO.value,
            ImportUse.day >= _month_start(now).date(),
            ImportUse.day < _next_month_start(now).date(),
        )
    )
    return int(pages or 0)


async def _count_for_account(
    session: AsyncSession,
    *,
    caller: AccountCaller,
    kind: ImportReadKind,
    limits: ReadLimits,
    now: datetime,
) -> None:
    if not caller.premium:
        await _count_free_read(session, user_id=caller.user_id, limit=limits.free_total)
    elif limits.per_account_month is not None:
        pages = await _photo_pages_this_month(session, user_id=caller.user_id, now=now)
        if pages >= limits.per_account_month:
            raise _RefusedError(
                LimitReason.IMPORT_ACCOUNT_MONTHLY, wait=_next_month_start(now) - now
            )
    await _count_day(
        session,
        scope=ImportUseScope.ACCOUNT,
        user_id=caller.user_id,
        kind=kind,
        now=now,
        # Counts the reads that are given back too. Without this limit, one account's failing
        # reads could use up everyone's day.
        limit=limits.per_account,
        reason=LimitReason.IMPORT_ACCOUNT_DAILY,
    )


def _refuse_install(wait_seconds: float | None) -> None:
    if wait_seconds is not None:
        raise _RefusedError(LimitReason.IMPORT_INSTALL_DAILY, wait=timedelta(seconds=wait_seconds))


def _is_turned_off(*, caller: Caller, limits: ReadLimits) -> bool:
    """Whether a limit that every caller of this kind falls under is 0.

    No wait helps then, so the read is not refused as one past a limit is.
    """
    if limits.everyone == 0:
        return True
    return isinstance(caller, InstallCaller) and 0 in (limits.per_install, limits.without_account)


async def reserve(
    session: AsyncSession,
    *,
    caller: Caller,
    kind: ImportReadKind,
    limits: ReadLimits,
    now: datetime,
    lock_wait_seconds: float | None = None,
) -> Refusal | None:
    """Count one read against every limit it falls under, before Claude is asked.

    Commit before the call to Claude, which frees the locks. A refused read changes no count.

    Every caller takes its locks in one order, so two reads never wait on each other in a
    cycle: the account, then the count of all installs, then the count of everyone.

    Args:
        session: The transaction that counts the read.
        caller: Who asks. Pass the same one to `give_back`.
        kind: What is read.
        limits: The limits for `kind`.
        now: The instant that decides the day and the month.
        lock_wait_seconds: Seconds to wait for the account's lock before refusing with
            UserBusyError, or None to wait as long as another holder keeps it.

    Returns:
        Refusal | None: None when the read is counted, else what refused it.

    Raises:
        ImportReadError: A limit of 0 turns this reading off for every caller of this kind.
    """
    if _is_turned_off(caller=caller, limits=limits):
        raise ImportReadError(ImportReadFailure.NOT_CONFIGURED)
    if isinstance(caller, AccountCaller):
        # The month is a sum of rows, so no single row's lock keeps two reads from passing it.
        await lock_user(session, caller.user_id, wait_seconds=lock_wait_seconds)
    shared: list[tuple[ImportUseScope, int, int]] = []
    try:
        async with session.begin_nested():
            if isinstance(caller, AccountCaller):
                await _count_for_account(session, caller=caller, kind=kind, limits=limits, now=now)
            else:
                _refuse_install(caller.limiters[kind].wait(caller.install_id))
                count = await _count_day(
                    session,
                    scope=ImportUseScope.WITHOUT_ACCOUNT,
                    kind=kind,
                    now=now,
                    limit=limits.without_account,
                    reason=LimitReason.IMPORT_WITHOUT_ACCOUNT_DAILY,
                )
                shared.append((ImportUseScope.WITHOUT_ACCOUNT, count, limits.without_account))
            count = await _count_day(
                session,
                scope=ImportUseScope.EVERYONE,
                kind=kind,
                now=now,
                limit=limits.everyone,
                reason=LimitReason.IMPORT_DAILY,
            )
            shared.append((ImportUseScope.EVERYONE, count, limits.everyone))
            if isinstance(caller, InstallCaller):
                # Last, since memory has no savepoint. It checks again, because another read of
                # this install may have been counted during the waits above.
                _refuse_install(caller.limiters[kind].hit(caller.install_id))
    except _RefusedError as refused:
        return refused.refusal
    for scope, count, limit in shared:
        report_high_use(
            log,
            "AI reads of tune lists passed %d%% of the daily limit",
            issue=("import-use", scope.value, kind.value),
            day=now.astimezone(UTC).date(),
            count=count,
            limit=limit,
            # Not named `scope`, which error reports filter out.
            extra={"callers": scope.value, "kind": kind.value},
        )
    return None


async def give_back(
    session: AsyncSession,
    *,
    caller: Caller,
    kind: ImportReadKind,
    now: datetime,
    lock_wait_seconds: float | None = None,
) -> None:
    """Return the read of an account that Claude gave no answer, as `got_no_answer` tells.

    A free read goes back to the free total, and a photo page to the month. The day's limits keep
    the read, so reads that fail again and again stay within them. An install's device keeps its
    own total.

    Args:
        session: The transaction that returns the read.
        caller: Who asked, as passed to `reserve`.
        kind: What was read, as passed to `reserve`.
        now: The instant passed to `reserve`, which names the day that holds the read.
        lock_wait_seconds: Seconds to wait for a count's row, which a deletion of the account
            holds, before refusing with UserBusyError, or None to wait as long as it is held.
    """
    if isinstance(caller, InstallCaller):
        return
    # Without the account's lock, which a sync push can hold for longer than this may wait. Each
    # statement is safe on its own, and takes its row in the order that `reserve` does.
    async with lock_timeout(session, lock_wait_seconds):
        if not caller.premium:
            await session.execute(
                update(ImportTotal)
                .where(ImportTotal.user_id == caller.user_id, ImportTotal.count > 0)
                .values(count=ImportTotal.count - 1)
            )
        # On the free plan too, since Premium bought later counts the photos of its whole month.
        if kind == ImportReadKind.PHOTO:
            await session.execute(
                update(ImportUse)
                .where(
                    ImportUse.user_id == caller.user_id,
                    ImportUse.kind == kind.value,
                    ImportUse.day == now.astimezone(UTC).date(),
                    ImportUse.given_back < ImportUse.count,
                )
                .values(given_back=ImportUse.given_back + 1)
            )


async def raise_to(session: AsyncSession, *, user_id: uuid.UUID, used: int) -> None:
    """Count the free reads a device made before sign-in. The higher count stays."""
    statement = insert(ImportTotal).values(user_id=user_id, count=used)
    await session.execute(
        statement.on_conflict_do_update(
            index_elements=[ImportTotal.user_id],
            set_={"count": func.greatest(ImportTotal.count, statement.excluded.count)},
        )
    )


async def allowance_for(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    premium: bool,
    settings: Settings,
    now: datetime | None = None,
) -> ReadAllowance:
    """Read what an account has used, and the limits of its plan."""
    now = now or utc_now()
    used = await session.scalar(select(ImportTotal.count).where(ImportTotal.user_id == user_id))
    return ReadAllowance(
        used=used or 0,
        limit=None if premium else settings.import_free_reads,
        photo_pages_this_month=await _photo_pages_this_month(session, user_id=user_id, now=now),
        photo_pages_per_month=(
            settings.import_photo_pages_per_premium_account_per_month if premium else None
        ),
        month_resets_on=_next_month_start(now).date() if premium else None,
    )


def allowance_without_account(settings: Settings, *, now: datetime) -> ReadAllowance:
    """The limits of both plans with nothing used, for a device that keeps its own count."""
    return ReadAllowance(
        used=0,
        limit=settings.import_free_reads,
        photo_pages_this_month=0,
        photo_pages_per_month=settings.import_photo_pages_per_premium_account_per_month,
        month_resets_on=_next_month_start(now).date(),
    )


async def prune(session: AsyncSession, *, now: datetime) -> None:
    """Delete the counts of days older than KEPT_DAYS. The free totals stay."""
    oldest = now.astimezone(UTC).date() - timedelta(days=KEPT_DAYS)
    await session.execute(delete(ImportUse).where(ImportUse.day < oldest))
