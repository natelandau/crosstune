"""FastAPI dependency that resolves the calling user."""

from __future__ import annotations

from typing import Annotated

from fastapi import Depends, Request

from crosstune.auth.account_created import ACCOUNT_CREATED_STATE_KEY
from crosstune.auth.tokens import verify_clerk_token
from crosstune.client_version import client_version
from crosstune.client_versions import CLIENT_VERSION_USER_STATE_KEY
from crosstune.db.session import (
    DbSession,  # noqa: TC001 -- FastAPI resolves this annotation at route registration
)
from crosstune.error_reports import name_user
from crosstune.errors import UnauthorizedError
from crosstune.models import (
    User,
)
from crosstune.users.service import provision_user

# Where the request body limit middleware leaves the claims it verified, so they are not
# verified twice.
CLAIMS_STATE_KEY = "clerk_claims"


def bearer_token(request: Request) -> str | None:
    """Read the bearer token from the request's Authorization header.

    Args:
        request: The incoming request.

    Returns:
        str | None: The token, or None when the header is missing or not a bearer.
    """
    scheme, _, token = request.headers.get("Authorization", "").partition(" ")
    if scheme.lower() != "bearer" or not token:
        return None
    return token


async def verify_bearer(request: Request, *, verify_expiry: bool = True) -> dict:
    """Verify the request's bearer token against the app's Clerk settings.

    Args:
        request: The incoming request.
        verify_expiry: Whether an expired token is refused. Off only for a route that a
            signed-out device calls with the last token it held.

    Returns:
        dict: The token's claims.

    Raises:
        UnauthorizedError: The header is missing, or the token is not valid for this API.
    """
    token = bearer_token(request)
    if token is None:
        raise UnauthorizedError
    settings = request.app.state.settings
    return await verify_clerk_token(
        token,
        request.app.state.jwks,
        settings.clerk_issuer,
        settings.clerk_authorized_parties,
        settings.clerk_authorized_party_regex,
        verify_expiry=verify_expiry,
    )


def verified_email(claims: dict, *, require_claim: bool) -> str | None:
    """Return the token's email only when Clerk vouches that the address is verified.

    The address claims a pending comp and names the account to operator commands, so an
    unverified one must never reach either.

    Args:
        claims: The verified token's claims.
        require_claim: Whether a token with no `email_verified` claim counts as unverified.
            Off, such a token's email is trusted, for a session-token template that
            carries `email` but not yet `email_verified`.

    Returns:
        str | None: The email, or None when the token has none or it is not verified.
    """
    email = claims.get("email")
    if not isinstance(email, str):
        return None
    return email if claims.get("email_verified", not require_claim) is True else None


async def current_user(request: Request, session: DbSession) -> User:
    """Verify the bearer token and return the local user, creating it on first sight.

    Also name the user to `VersionGate`, which records the client version once the
    request's own transaction has ended.
    """
    claims = getattr(request.state, CLAIMS_STATE_KEY, None) or await verify_bearer(request)
    settings = request.app.state.settings
    # Bounded, since a new account has no id yet to count against its requests in flight.
    user, started = await provision_user(
        session,
        claims["sub"],
        email=verified_email(claims, require_claim=settings.clerk_require_email_verified),
        settings=settings,
        client=client_version(request.headers),
        lock_wait_seconds=settings.request_lock_timeout_seconds,
    )
    if started is not None:
        setattr(request.state, ACCOUNT_CREATED_STATE_KEY, started)
    setattr(request.state, CLIENT_VERSION_USER_STATE_KEY, user.id)
    name_user(user.id)
    return user


CurrentUser = Annotated[User, Depends(current_user)]
