"""Typed errors that render as RFC 9457 problem details."""

from __future__ import annotations

import math
from enum import StrEnum
from http import HTTPStatus
from typing import TYPE_CHECKING, Any, Literal

from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field
from starlette.exceptions import HTTPException

from crosstune.error_reports import trace_id_headers
from crosstune.vocabulary import ImportReadFailure

if TYPE_CHECKING:
    from collections.abc import Mapping

    from fastapi import FastAPI, Request

PROBLEM_JSON = "application/problem+json"
ACCOUNT_DELETED_PROBLEM = "urn:crosstune:account-deleted"
UPDATE_REQUIRED_PROBLEM = "urn:crosstune:update-required"

type WithdrawalRefusal = Literal["no_web_subscription", "window_closed", "already_withdrawn"]
# A plain alias, so the contract inlines it rather than naming a schema.
LimitKind = Literal["free", "day", "month", "wait"]

# Routes whose bodies hold a user's photo, text, or links, which a refusal never sends back.
_PRIVATE_BODY_PATHS = ("/v1/import/", "/v1/public/import/", "/v1/links/resolve-batch")


class Problem(BaseModel):
    """An RFC 9457 problem details body, the shape of every error this API returns."""

    type: str = Field(
        default="about:blank",
        description=(
            "`about:blank`, or a problem a client branches on: "
            "`urn:crosstune:account-deleted` (401, the account was deleted, so the "
            "client drops its local data), `urn:crosstune:premium-required` (403, the "
            "free plan does not allow the addition), `urn:crosstune:quota-exceeded` (413), "
            "`urn:crosstune:file-too-large` (413), "
            "`urn:crosstune:billing-unavailable` (503, purchases are not configured, or "
            "Stripe or RevenueCat did not confirm), "
            "`urn:crosstune:billing-failed` (502, the billing provider did not answer), "
            "`urn:crosstune:withdrawal-refused` (409, the withdrawal is not allowed; "
            "`reason` says why), `urn:crosstune:update-required` (426, this build of the "
            "app is below the supported version, so the client asks for an update)."
        ),
    )
    title: str
    status: int
    detail: str
    errors: list[dict[str, Any]] | None = None
    reason: WithdrawalRefusal | None = Field(
        default=None,
        description="Why a `urn:crosstune:withdrawal-refused` problem refused the withdrawal.",
    )
    limit: LimitKind | None = Field(
        default=None,
        description=(
            "On a 429, what the caller ran out of: `free` reads, which never come back, the "
            "`day` or `month` allowance, or only time, so `wait` for `Retry-After` and try "
            "again. Import routes and batch link lookups name their limits, and any route "
            "answers `wait` when other requests for the account are still running. Absent "
            "for every other limit."
        ),
    )
    read_failure: ImportReadFailure | None = Field(
        default=None, description="On a failed read from an import read route, why it failed."
    )


# Every 429 this API sends names its wait. The header is optional text in the contract, so a
# generated client still decodes a 429 from a proxy that omits it or sends an HTTP date.
RETRY_AFTER_HEADER: dict[str, Any] = {
    "Retry-After": {
        "description": "Whole seconds to wait before trying again.",
        "required": False,
        "schema": {"type": "string"},
    }
}

type OpenApiResponses = dict[int | str, dict[str, Any]]

# Routes that validate input answer 422 with a problem, not FastAPI's own envelope.
VALIDATION_RESPONSE: OpenApiResponses = {422: {"model": Problem, "description": "Validation Error"}}


def problem_responses(*statuses: int) -> OpenApiResponses:
    """Document the problem details a route answers with, alongside the 422 every route has.

    Args:
        statuses: The HTTP statuses the route can fail with.

    Returns:
        OpenApiResponses: OpenAPI responses, so the generated
        client has a type for each state it must branch on.
    """
    documented: OpenApiResponses = {
        status: {"model": Problem, "description": _reason_phrase(status)} for status in statuses
    }
    if HTTPStatus.TOO_MANY_REQUESTS in documented:
        documented[HTTPStatus.TOO_MANY_REQUESTS]["headers"] = RETRY_AFTER_HEADER
    return documented | VALIDATION_RESPONSE


class AppError(Exception):
    """An error with an HTTP status and a human-readable detail."""

    def __init__(
        self,
        status: int,
        title: str,
        detail: str,
        *,
        type_: str = "about:blank",
        headers: Mapping[str, str] | None = None,
        extra: Mapping[str, Any] | None = None,
    ) -> None:
        super().__init__(detail)
        self.status = status
        self.title = title
        self.detail = detail
        self.type = type_
        self.headers = headers
        self.extra = extra


class UnauthorizedError(AppError):
    """Missing or invalid credentials."""

    def __init__(self, detail: str = "Missing or invalid credentials") -> None:
        super().__init__(401, "Unauthorized", detail)


class AccountDeletedError(UnauthorizedError):
    """The token belongs to a deleted account, so the client must drop its local copy."""

    def __init__(self) -> None:
        AppError.__init__(
            self, 401, "Unauthorized", "This account was deleted", type_=ACCOUNT_DELETED_PROBLEM
        )


class PremiumRequiredError(AppError):
    """The free plan does not allow the addition."""

    def __init__(self) -> None:
        super().__init__(
            403,
            "Premium required",
            "This needs Premium",
            type_="urn:crosstune:premium-required",
        )


class UpdateRequiredError(AppError):
    """The calling build is below the supported version, so the client must update."""

    def __init__(self) -> None:
        super().__init__(
            426,
            "Update required",
            "This version of Crosstune is no longer supported. Update the app to keep syncing.",
            type_=UPDATE_REQUIRED_PROBLEM,
        )


class NotFoundError(AppError):
    """The requested resource does not exist."""

    def __init__(self, detail: str = "Not found") -> None:
        super().__init__(404, "Not Found", detail)


class ConflictError(AppError):
    """The resource is not in a state that allows this."""

    def __init__(self, detail: str = "Conflict") -> None:
        super().__init__(409, "Conflict", detail)


class QuotaExceededError(AppError):
    """The upload would take the caller past their storage quota."""

    def __init__(self, detail: str = "Storage quota exceeded") -> None:
        super().__init__(413, "Content Too Large", detail, type_="urn:crosstune:quota-exceeded")


class FileTooLargeError(AppError):
    """One file is over the per-file cap."""

    def __init__(self, detail: str = "File is too large") -> None:
        super().__init__(413, "Content Too Large", detail, type_="urn:crosstune:file-too-large")


class ServiceUnavailableError(AppError):
    """A service the request depends on is down or not configured; trying later may work."""

    def __init__(self, detail: str) -> None:
        super().__init__(503, "Service Unavailable", detail)


_READ_FAILURE_STATUSES: dict[ImportReadFailure, HTTPStatus] = {
    ImportReadFailure.REFUSED: HTTPStatus.BAD_GATEWAY,
    ImportReadFailure.TIMED_OUT: HTTPStatus.GATEWAY_TIMEOUT,
    ImportReadFailure.UNREADABLE: HTTPStatus.BAD_GATEWAY,
    ImportReadFailure.UNAVAILABLE: HTTPStatus.BAD_GATEWAY,
    ImportReadFailure.NOT_CONFIGURED: HTTPStatus.SERVICE_UNAVAILABLE,
}


class ImportReadError(AppError):
    """An AI read gave no tunes; `read_failure` says why, for the client to branch on."""

    def __init__(self, failure: ImportReadFailure) -> None:
        status = _READ_FAILURE_STATUSES[failure]
        super().__init__(
            status,
            status.phrase,
            f"The list could not be read: {failure}",
            extra={"read_failure": failure},
        )


class PlaylistReadError(AppError):
    """The music service did not give a usable answer, so the playlist was not read."""

    def __init__(self) -> None:
        super().__init__(502, "Bad Gateway", "Could not read the playlist")


class PlaylistTimeoutError(AppError):
    """The music service did not answer in time, so the playlist was not read."""

    def __init__(self) -> None:
        super().__init__(504, "Gateway Timeout", "The music service did not answer in time")


class BillingUnavailableError(AppError):
    """Purchases are not configured, or Stripe or RevenueCat did not confirm; trying later may work."""

    def __init__(self, detail: str = "Purchases are unavailable") -> None:
        super().__init__(
            503, "Service Unavailable", detail, type_="urn:crosstune:billing-unavailable"
        )


class BillingFailedError(AppError):
    """The billing provider did not give a usable answer, so access was not refreshed."""

    def __init__(self, detail: str = "Could not reach the billing provider") -> None:
        super().__init__(502, "Bad Gateway", detail, type_="urn:crosstune:billing-failed")


class WithdrawalRefusedError(AppError):
    """The caller cannot withdraw from a web subscription; `reason` says why, for the client to branch on."""

    def __init__(self, reason: WithdrawalRefusal) -> None:
        super().__init__(
            409,
            "Conflict",
            f"The withdrawal was refused: {reason}",
            type_="urn:crosstune:withdrawal-refused",
            extra={"reason": reason},
        )
        self.reason: WithdrawalRefusal = reason


class AccountDeletionUnavailableError(AppError):
    """Account deletion cannot reach a service it needs, so it cannot start."""

    def __init__(self, detail: str = "Account deletion is not configured") -> None:
        super().__init__(503, "Service Unavailable", detail)


class AccountDeletionFailedError(AppError):
    """A service account deletion depends on did not confirm. The purge rolls back."""

    def __init__(self, detail: str = "Could not delete the Clerk account") -> None:
        super().__init__(502, "Bad Gateway", detail)


class LimitReason(StrEnum):
    """Which limit refused a request, so the refusal's log line says what the caller used up."""

    UPLOAD_TOKEN = "upload_token"  # noqa: S105 -- a limit's name, not a secret
    RECORDING_RETRY = "recording_retry"
    PLACE_SEARCH = "place_search"
    MAPKIT_TOKEN = "mapkit_token"  # noqa: S105 -- a limit's name, not a secret
    PLACE_SNAPSHOT = "place_snapshot"
    MAPS_DAILY = "maps_daily"
    LINK_RESOLVE = "link_resolve"
    ACCOUNT_SEARCH = "account_search"
    PUBLIC_SEARCH_INSTALL = "public_search_install"
    PUBLIC_SEARCH_ALL = "public_search_all"
    ACCOUNT_STATUS = "account_status"
    BILLING_REFRESH = "billing_refresh"
    UPSTREAM_HOLD = "upstream_hold"
    ACCOUNT_BUSY = "account_busy"
    IMPORT_FREE_TOTAL = "import_free_total"
    IMPORT_ACCOUNT_DAILY = "import_account_daily"
    IMPORT_ACCOUNT_MONTHLY = "import_account_monthly"
    IMPORT_INSTALL_DAILY = "import_install_daily"
    IMPORT_WITHOUT_ACCOUNT_DAILY = "import_without_account_daily"
    IMPORT_DAILY = "import_daily"
    IMPORT_CALLER_CONCURRENCY = "import_caller_concurrency"
    IMPORT_SHARED_CONCURRENCY = "import_shared_concurrency"
    IMPORT_BODY_TIMEOUT = "import_body_timeout"
    IMPORT_PLAYLIST = "import_playlist"
    IMPORT_PLAYLIST_WITHOUT_ACCOUNT = "import_playlist_without_account"
    IMPORT_PLAYLIST_BUDGET = "import_playlist_budget"
    IMPORT_PLAYLIST_HOLD = "import_playlist_hold"
    LINK_RESOLVE_BATCH = "link_resolve_batch"
    LINK_RESOLVE_BATCH_CONCURRENCY = "link_resolve_batch_concurrency"


# The limits whose refusal names its kind, so a client can choose its message. Every limit that
# can refuse an import route or a batch link lookup is here.
_LIMIT_KINDS: dict[LimitReason, LimitKind] = {
    LimitReason.IMPORT_FREE_TOTAL: "free",
    LimitReason.IMPORT_ACCOUNT_DAILY: "day",
    LimitReason.IMPORT_ACCOUNT_MONTHLY: "month",
    LimitReason.IMPORT_INSTALL_DAILY: "day",
    LimitReason.IMPORT_WITHOUT_ACCOUNT_DAILY: "day",
    LimitReason.IMPORT_DAILY: "day",
    LimitReason.IMPORT_CALLER_CONCURRENCY: "wait",
    LimitReason.IMPORT_SHARED_CONCURRENCY: "wait",
    LimitReason.IMPORT_BODY_TIMEOUT: "wait",
    LimitReason.IMPORT_PLAYLIST: "wait",
    LimitReason.IMPORT_PLAYLIST_WITHOUT_ACCOUNT: "wait",
    LimitReason.IMPORT_PLAYLIST_BUDGET: "wait",
    # Not UPSTREAM_HOLD, which other routes answer with no kind.
    LimitReason.IMPORT_PLAYLIST_HOLD: "wait",
    LimitReason.LINK_RESOLVE_BATCH: "wait",
    LimitReason.LINK_RESOLVE_BATCH_CONCURRENCY: "wait",
    LimitReason.ACCOUNT_BUSY: "wait",
}


class TooManyRequestsError(AppError):
    """The caller has used up a rate limit and must wait before trying again."""

    def __init__(
        self,
        retry_after_seconds: float,
        detail: str = "Too many requests",
        *,
        reason: LimitReason,
    ) -> None:
        super().__init__(
            429,
            "Too Many Requests",
            detail,
            headers={"Retry-After": str(max(1, math.ceil(retry_after_seconds)))},
            extra={"limit": _LIMIT_KINDS[reason]} if reason in _LIMIT_KINDS else None,
        )
        self.retry_after_seconds = retry_after_seconds
        self.reason = reason


class UserBusyError(TooManyRequestsError):
    """Other requests for the same account hold its lock or its share of the API, so try again."""

    def __init__(self) -> None:
        super().__init__(
            1,
            detail="Another request for this account is still running",
            reason=LimitReason.ACCOUNT_BUSY,
        )


def _problem(
    status: int,
    title: str,
    detail: str,
    *,
    type_: str = "about:blank",
    headers: Mapping[str, str] | None = None,
    extra: Mapping[str, Any] | None = None,
) -> JSONResponse:
    content: dict[str, Any] = {"type": type_, "title": title, "status": status, "detail": detail}
    content.update(extra or {})
    return JSONResponse(
        status_code=status, content=content, media_type=PROBLEM_JSON, headers=dict(headers or {})
    )


def problem_response(error: AppError) -> JSONResponse:
    """Render an AppError as its problem document, for code that runs outside a route.

    Args:
        error: The error to render.

    Returns:
        JSONResponse: The response an exception handler would have sent.
    """
    return _problem(
        error.status,
        error.title,
        error.detail,
        type_=error.type,
        headers=error.headers,
        extra=error.extra,
    )


def _reason_phrase(status: int) -> str:
    try:
        return HTTPStatus(status).phrase
    except ValueError:
        return "Error"


def _publish_problem_media_type(app: FastAPI) -> None:
    """Document every problem response under the media type it is actually sent with.

    FastAPI takes an additional response's media type from the route's response class,
    which is JSON, and the only declaration that registers the model in `components`
    is the one that hard-codes that media type. Rewriting the generated document is
    what is left. The generator caches its result, so this runs once per app.
    """
    generate = app.openapi

    def openapi() -> dict[str, Any]:
        schema = generate()
        for path_item in schema.get("paths", {}).values():
            for operation in path_item.values():
                for response in operation.get("responses", {}).values():
                    content = response.get("content", {})
                    body = content.get("application/json", {})
                    if str(body.get("schema", {}).get("$ref", "")).endswith("/Problem"):
                        content[PROBLEM_JSON] = content.pop("application/json")
        return schema

    # Replacing the generator on the instance is FastAPI's documented extension point.
    app.openapi = openapi


def install_error_handlers(app: FastAPI) -> None:
    """Render AppError, HTTP exceptions, and request validation failures as problem details."""
    _publish_problem_media_type(app)

    @app.exception_handler(AppError)
    async def _app_error(_: Request, exc: AppError) -> JSONResponse:
        return problem_response(exc)

    @app.exception_handler(HTTPException)
    async def _http_exception(_: Request, exc: HTTPException) -> JSONResponse:
        detail = exc.detail if isinstance(exc.detail, str) else _reason_phrase(exc.status_code)
        return _problem(
            exc.status_code, _reason_phrase(exc.status_code), detail, headers=exc.headers
        )

    @app.exception_handler(RequestValidationError)
    async def _validation(request: Request, exc: RequestValidationError) -> JSONResponse:
        # RFC 9457 detail is a string; the per-field failures ride in an extension member.
        errors = exc.errors()
        if request.url.path.startswith(_PRIVATE_BODY_PATHS):
            errors = [{key: error[key] for key in ("type", "loc", "msg")} for error in errors]
        return _problem(
            422,
            "Unprocessable Content",
            "Request validation failed",
            # A body can hold NaN or Infinity, which the response's JSON cannot.
            extra={
                "errors": jsonable_encoder(
                    errors,
                    custom_encoder={
                        float: lambda number: number if math.isfinite(number) else str(number)
                    },
                )
            },
        )

    @app.exception_handler(Exception)
    async def _unhandled(_: Request, _exc: Exception) -> JSONResponse:
        # ServerErrorMiddleware sends this response, then re-raises the original
        # exception so Sentry's ASGI integration still captures it. No exception
        # detail is exposed to the caller. ServerErrorMiddleware sits outside NoStore, so
        # this response sets its own Cache-Control and trace header.
        return _problem(
            500,
            "Internal Server Error",
            "An unexpected error occurred",
            headers={"Cache-Control": "no-store", **trace_id_headers()},
        )
