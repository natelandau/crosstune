"""User provisioning and removal."""

from __future__ import annotations

from datetime import timedelta
from typing import TYPE_CHECKING, Literal

from sqlalchemy import delete, literal_column, or_, select, update
from sqlalchemy.dialects.postgresql import insert

from crosstune.billing.access import refresh_entitlement
from crosstune.billing.grants import claim_pending_comp, grant_comp
from crosstune.client_version import is_apple_below
from crosstune.db.base import new_uuid7, utc_now
from crosstune.db.locks import lock_clerk_user
from crosstune.errors import AccountDeletedError, UnauthorizedError
from crosstune.models import BillingNotice, DeletedAccount, Grant, User
from crosstune.vocabulary import BillingNoticeKind

if TYPE_CHECKING:
    import uuid
    from datetime import datetime

    from sqlalchemy.ext.asyncio import AsyncSession

    from crosstune.client_version import ClientVersion, Version
    from crosstune.config import Settings

# The first Apple release that offers the free plan. An older build expects every new account
# to start with Premium, so its accounts get a comp.
FIRST_FREE_PLAN_APPLE_VERSION: Version = (1, 9, 0)
OLDER_APPLE_COMP: timedelta = timedelta(days=30)
# The first Apple release that keeps local data on the account-deleted answer. An older build
# wipes the whole device on it, so it gets a plain 401, which keeps unsent work.
FIRST_APPLE_VERSION_KEEPING_DELETED_DATA: Version = (1, 9, 0)


async def get_or_create_user(
    session: AsyncSession,
    clerk_user_id: str,
    email: str | None,
    settings: Settings,
) -> User:
    """Insert-if-absent, safe under concurrent first requests from one new user.

    See `provision_user` for the arguments and errors.

    Returns:
        User: The stored row for this Clerk user.
    """
    return (await provision_user(session, clerk_user_id, email, settings))[0]


async def provision_user(
    session: AsyncSession,
    clerk_user_id: str,
    email: str | None,
    settings: Settings,
    *,
    client: ClientVersion | None = None,
    lock_wait_seconds: float | None = None,
) -> tuple[User, Literal["comp", "free"] | None]:
    """Insert-if-absent, safe under concurrent first requests from one new user.

    Args:
        session: The session to write through.
        clerk_user_id: The Clerk subject the token was issued for.
        email: The verified address the token carried, or None. A known address is never
            overwritten with nothing, since not every token carries the claim.
        settings: The plan sizes for the entitlements row.
        client: The calling client. A user this call inserts gets the pending comp for
            their email, or else a comp of `OLDER_APPLE_COMP` from an Apple build older
            than the free plan, or else no grant.
        lock_wait_seconds: How long a new user's creation waits on its Clerk id's lock
            before refusing with UserBusyError, or None to wait as long as the holder keeps it.

    Returns:
        tuple: The stored row for this Clerk user, and how this call started the
        account, "comp" or "free", or None when the user already existed.

    Raises:
        AccountDeletedError: The Clerk id belongs to a purged account, which must
            never be re-provisioned.
        UnauthorizedError: The same case for an Apple client older than
            `FIRST_APPLE_VERSION_KEEPING_DELETED_DATA`, which gets a plain 401 instead.
        UserBusyError: The Clerk id's lock is still held once `lock_wait_seconds` runs out.
    """
    now = utc_now()
    existing = await session.scalar(select(User).where(User.clerk_user_id == clerk_user_id))
    if existing is not None:
        if email is not None and existing.email != email:
            existing.email = email
            existing.updated_at = now
        return existing, None

    # Serializes against a concurrent purge_account for this id, so a purge that commits
    # its denylist row between this select and the check below can never be missed.
    await lock_clerk_user(session, clerk_user_id, wait_seconds=lock_wait_seconds)

    denylisted = await session.scalar(
        select(DeletedAccount).where(DeletedAccount.clerk_user_id == clerk_user_id)
    )
    if denylisted is not None:
        if is_apple_below(client, FIRST_APPLE_VERSION_KEEPING_DELETED_DATA):
            raise UnauthorizedError
        raise AccountDeletedError

    stmt = insert(User).values(
        id=new_uuid7(), clerk_user_id=clerk_user_id, email=email, created_at=now, updated_at=now
    )
    if email is None:
        stmt = stmt.on_conflict_do_nothing(index_elements=[User.clerk_user_id])
    else:
        stmt = stmt.on_conflict_do_update(
            index_elements=[User.clerk_user_id],
            set_={"email": email, "updated_at": now},
            where=User.email.is_distinct_from(email),
        )
    # xmax is 0 only on a freshly inserted row, so a conflict that updated an existing
    # row is not mistaken for this request creating the user.
    inserted = await session.scalar(stmt.returning(literal_column("xmax = 0")))
    user = (
        await session.execute(select(User).where(User.clerk_user_id == clerk_user_id))
    ).scalar_one()
    if not inserted:
        return user, None
    started: Literal["comp", "free"] = "free"
    if await claim_pending_comp(session, user.id, email, now):
        started = "comp"
    elif is_apple_below(client, FIRST_FREE_PLAN_APPLE_VERSION):
        await grant_comp(
            session,
            user.id,
            expires_at=now + OLDER_APPLE_COMP,
            storage_addon=False,
            granted_by="system",
            reason="signed up from an Apple build older than the free plan",
            now=now,
        )
        started = "comp"
    await refresh_entitlement(session, user.id, settings, now)
    return user, started


# How stale last_synced_at may grow before a sync rewrites it, so most syncs write nothing.
LAST_SYNCED_GRANULARITY = timedelta(hours=1)


async def touch_last_synced(
    session: AsyncSession, user_id: uuid.UUID, now: datetime, country: str | None
) -> None:
    """Record that the user synced and where from, at most once an hour.

    A sync that finds the user row locked by another transaction skips the write rather
    than waiting on it: the sync already holds the user lock, and a request holding the
    row while it waits for that lock would otherwise deadlock with it. A later sync
    records the time instead.

    Args:
        session: The request's session; the caller commits.
        user_id: The syncing user.
        now: The time to record.
        country: The request's country code, kept only when not None.
    """
    values: dict[str, object] = {"last_synced_at": now}
    if country is not None:
        values["country"] = country
    due = (
        select(User.id)
        .where(
            User.id == user_id,
            or_(
                User.last_synced_at.is_(None),
                User.last_synced_at < now - LAST_SYNCED_GRANULARITY,
            ),
        )
        # No key update: a job claim's key-share lock on the row never skips its record.
        .with_for_update(key_share=True, skip_locked=True)
    )
    await session.execute(
        update(User)
        .where(User.id.in_(due.scalar_subquery()))
        .values(**values)
        .execution_options(synchronize_session=False)
    )


async def purge_account(session: AsyncSession, clerk_user_id: str) -> uuid.UUID | None:
    """Denylist the Clerk id, then hard-delete the user.

    Foreign keys cascade to every table the user owns. The confirmation and reminder
    notices of the user's subscriptions go too; withdrawal notices stay, as the record
    of a refund.

    Args:
        session: The session to write through.
        clerk_user_id: The Clerk subject of the account.

    Returns:
        uuid.UUID | None: The id of the row this call deleted, or None when no such
        user existed. A duplicate webhook delivery racing this one gets None.
    """
    await lock_clerk_user(session, clerk_user_id)
    stmt = insert(DeletedAccount).values(clerk_user_id=clerk_user_id, deleted_at=utc_now())
    stmt = stmt.on_conflict_do_nothing(index_elements=[DeletedAccount.clerk_user_id])
    await session.execute(stmt)
    await session.execute(
        delete(BillingNotice).where(
            BillingNotice.kind.in_(
                [BillingNoticeKind.CONFIRMATION.value, BillingNoticeKind.RENEWAL_REMINDER.value]
            ),
            BillingNotice.subscription_id.in_(
                select(Grant.external_id)
                .join(User, User.id == Grant.user_id)
                .where(User.clerk_user_id == clerk_user_id, Grant.external_id.is_not(None))
            ),
        )
    )
    return await session.scalar(
        delete(User).where(User.clerk_user_id == clerk_user_id).returning(User.id)
    )
