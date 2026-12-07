"""Verify a Clerk session token."""

from __future__ import annotations

import re
from typing import TYPE_CHECKING

import jwt

from crosstune.auth.jwks import SigningKeysUnavailableError
from crosstune.errors import ServiceUnavailableError, UnauthorizedError

if TYPE_CHECKING:
    from crosstune.auth.jwks import JwksCache

CLOCK_LEEWAY_SECONDS = 5


def party_allowed(azp: object, parties: list[str], pattern: str) -> bool:
    """True when the token's authorized party is listed or matches the pattern."""
    if not isinstance(azp, str):
        return False
    if azp in parties:
        return True
    return bool(pattern) and re.fullmatch(pattern, azp) is not None


async def verify_clerk_token(
    token: str,
    jwks: JwksCache,
    issuer: str,
    authorized_parties: list[str],
    authorized_party_regex: str = "",
    *,
    verify_expiry: bool = True,
) -> dict:
    """Return the claims of a valid token or raise UnauthorizedError.

    Args:
        token: The bearer token.
        jwks: The issuer's signing keys.
        issuer: The issuer the token must name.
        authorized_parties: The allowed `azp` values.
        authorized_party_regex: A pattern an `azp` may match instead of being listed.
        verify_expiry: Off, an expired token still passes, for a caller that only needs to
            know whose token it is. Every other check stays on.

    Returns:
        dict: The token's claims.

    Raises:
        UnauthorizedError: The token is malformed or fails a check.
        ServiceUnavailableError: The issuer's signing keys cannot be fetched.
    """
    try:
        kid = jwt.get_unverified_header(token).get("kid")
    except jwt.PyJWTError as exc:
        msg = "Malformed token"
        raise UnauthorizedError(msg) from exc
    if not kid:
        msg = "Token has no kid"
        raise UnauthorizedError(msg)

    try:
        key = await jwks.get_key(kid)
    except SigningKeysUnavailableError as exc:
        # An outage on the issuer's side, not a bad token: a 401 would send clients to sign in.
        msg = "Signing keys unavailable"
        raise ServiceUnavailableError(msg) from exc
    if key is None:
        msg = "Unknown signing key"
        raise UnauthorizedError(msg)

    # sid is what sets a session token apart from a JWT template token, which Clerk signs
    # with the same keys for the same issuer and can give a far longer lifetime.
    try:
        claims = jwt.decode(
            token,
            key.key,
            algorithms=["RS256"],
            issuer=issuer,
            leeway=CLOCK_LEEWAY_SECONDS,
            options=(
                {"require": ["exp", "iat", "sub", "sid"]}
                if verify_expiry
                else {"require": ["iat", "sub", "sid"], "verify_exp": False}
            ),
        )
    except jwt.PyJWTError as exc:
        msg = "Invalid token"
        raise UnauthorizedError(msg) from exc
    # Clerk marks a session that still owes a task, such as a required password reset,
    # as pending, and its own SDKs treat that session as signed out.
    if claims.get("sts") == "pending":
        msg = "Session is pending"
        raise UnauthorizedError(msg)

    # Clerk sets azp from the browser's Origin, so a native SDK's tokens carry none. Clerk
    # checks the claim only when present, and so does this: an azp must be an allowed party.
    azp = claims.get("azp")
    if (
        azp is not None
        and (authorized_parties or authorized_party_regex)
        and not party_allowed(azp, authorized_parties, authorized_party_regex)
    ):
        msg = "Token not issued for this application"
        raise UnauthorizedError(msg)
    return claims
