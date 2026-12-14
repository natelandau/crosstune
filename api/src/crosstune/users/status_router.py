"""The check a signed-out device makes to learn whether its account was deleted."""

from __future__ import annotations

from fastapi import APIRouter, Request
from pydantic import BaseModel

from crosstune.auth.deps import verify_bearer
from crosstune.body import ACCOUNT_STATUS_PATH
from crosstune.db.session import (
    DbSession,  # noqa: TC001 -- FastAPI resolves this annotation at route registration
)
from crosstune.errors import LimitReason, TooManyRequestsError, problem_responses
from crosstune.models import DeletedAccount

router = APIRouter(tags=["users"])


class AccountStatus(BaseModel):
    """Whether the account a token names was deleted."""

    deleted: bool


@router.post(
    ACCOUNT_STATUS_PATH,
    response_model=AccountStatus,
    responses=problem_responses(401, 429),
)
async def account_status(request: Request, session: DbSession) -> AccountStatus:
    """Tell a signed-out device whether its account was deleted, so it can drop its recordings.

    The token may be expired, since the device has been signed out for a while, but every
    other check on it holds. The check reads one row: it never creates an account and never
    counts as activity.
    """
    claims = await verify_bearer(request, verify_expiry=False)
    clerk_user_id: str = claims["sub"]
    # Keyed by account, never by client address: a device's address says nothing about it.
    wait = request.app.state.account_status_limiter.hit(clerk_user_id)
    if wait is not None:
        raise TooManyRequestsError(wait, reason=LimitReason.ACCOUNT_STATUS)
    deleted = await session.get(DeletedAccount, clerk_user_id)
    return AccountStatus(deleted=deleted is not None)
