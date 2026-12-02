"""What the API's Sentry error reports may carry.

Reports keep the API's own frame locals for debugging. Everything else that could hold a
user's content, search text, coordinates, or a secret is dropped, scrubbed, or redacted.
"""

from __future__ import annotations

from dataclasses import is_dataclass
from typing import TYPE_CHECKING, Any, get_args
from urllib.parse import urlsplit

import sentry_sdk
from pydantic import BaseModel
from sentry_sdk.consts import OP
from sentry_sdk.scrubber import DEFAULT_DENYLIST
from sentry_sdk.utils import iter_event_frames
from sqlalchemy.engine import Row

from crosstune.logging import redact_error_values
from crosstune.reportable import REPORTABLE_ATTRIBUTE
from crosstune.schemas import rows

if TYPE_CHECKING:
    from sentry_sdk.types import Event, Hint

IN_APP_PACKAGE = "crosstune"


def _holds_text(annotation: Any) -> bool:
    return annotation is str or any(_holds_text(arg) for arg in get_args(annotation))


def _synced_text_fields() -> set[str]:
    """Every text field of a synced row, so a new text column is scrubbed without a list edit."""
    return {
        name
        for model in vars(rows).values()
        if isinstance(model, type) and issubclass(model, BaseModel)
        for name, field in model.model_fields.items()
        if _holds_text(field.annotation)
    }


# Matched by name at any depth in the API's frame locals and breadcrumb data, ignoring case.
SCRUBBED_KEYS = sorted(
    {
        *DEFAULT_DENYLIST,
        *_synced_text_fields(),
        "email",
        "apple_authorization_code",
        # An upload slot's confirm token: the header, the route's parameter, and the grant.
        "x-upload-token",
        "x_upload_token",
        "confirm_token",
        # A Starlette request and the ASGI scope serialize as mappings whose headers carry
        # the bearer token and whose query string carries search text.
        "scope",
        "request",
        "headers",
        "query_string",
        "raw_path",
        "body",
        # A place's name, and any other name, whichever schema it comes from.
        "name",
        # Search text and coordinates.
        "q",
        "query",
        "lat",
        "lon",
        "loc",
        "location",
        "com.apple.quicktime.location.iso6709",
        # A media tool's output, which holds the upload's tags, its location among them.
        "stdout",
        "chunk",
        "place_lat",
        "place_lon",
        "place_accuracy_m",
        # Apple Maps place fields: the point, and the street address reverse geocoding names.
        "coordinate",
        "latitude",
        "longitude",
        "address",
        "structuredaddress",
        "formattedaddresslines",
        "locality",
        # A search result's display lines, and the parts a picked name is built from.
        "displaylines",
        "title",
        "subtitle",
        "town",
        "lines",
        "raw",
        "parts",
        "stored",
        "picked",
        # The account's country, which place search leans toward.
        "country",
        "home",
        # A pushed row's fields, as push validates and writes them.
        "data",
        "values",
        # A pasted link: the URLs a push's resolved links are keyed by, and the provider's
        # ref and artwork address that resolving it finds.
        "resolved",
        "resolved_links",
        "urls",
        "ref",
        "artwork",
        # Outbound request breadcrumbs keep their query here.
        "http.query",
        "http.fragment",
    }
)
# Request and response bodies, synced rows, and settings are all pydantic models, and their
# fields hold user content or secrets; a selected row holds whatever its columns do. A repr
# would print those fields where no key scrubber can reach them.
_REDACTED_TYPES = (BaseModel, Row)


def _is_redacted(value: object) -> bool:
    if isinstance(value, _REDACTED_TYPES):
        return True
    # The API's own dataclasses are redacted unless marked `reportable`, so a new one that
    # carries an address, a link, or a place stays out of reports by default. The mark is
    # read off the class itself, so a subclass must carry its own.
    kind = type(value)
    return (
        is_dataclass(kind)
        and kind.__module__.startswith(f"{IN_APP_PACKAGE}.")
        and not vars(kind).get(REPORTABLE_ATTRIBUTE, False)
    )


def redacted_repr(value: object) -> str | None:
    """Name a redacted object by its type alone, and leave every other value to Sentry."""
    if _is_redacted(value):
        return f"<{type(value).__name__} redacted>"
    return None


def _drop_request_query(event: Event) -> None:
    request = event.get("request")
    if request:
        request.pop("query_string", None)
        url = request.get("url")
        if isinstance(url, str):
            request["url"] = url.split("?", maxsplit=1)[0]


def before_send(event: Event, _hint: Hint) -> Event:
    """Drop the request's query string, library frames' locals, and quoted input values.

    Framework and driver frames hold the raw request body and bound statement values under
    names no denylist can predict, and a driver or pydantic error message quotes the input
    it rejected.
    """
    _drop_request_query(event)
    for frame in iter_event_frames(event):
        if not frame.get("in_app"):
            frame.pop("vars", None)
    for exception in (event.get("exception") or {}).get("values") or []:
        value = exception.get("value")
        if isinstance(value, str):
            exception["value"] = redact_error_values(value)
    return event


def before_send_transaction(event: Event, _hint: Hint) -> Event:
    """Drop the request's query string and the path of every outbound request's URL.

    An outbound request's span is named for the URL it fetched, which no key scrubber
    reaches, and resolving a pushed link fetches the user's own link.
    """
    _drop_request_query(event)
    spans = event.get("spans")
    for span in spans if isinstance(spans, list) else []:
        if span.get("op") == OP.HTTP_CLIENT:
            method, _, url = str(span.get("description") or "").partition(" ")
            origin = urlsplit(url)
            span["description"] = f"{method} {origin.scheme}://{origin.netloc}"
    return event


TRACE_ID_HEADER = "X-Trace-ID"


def trace_id_headers() -> dict[str, str]:
    """Return the header naming the current request's Sentry trace, for a response to carry.

    Empty when Sentry is not configured, so local runs and tests send no trace.

    Returns:
        dict[str, str]: `X-Trace-ID` and the 32-hex trace ID, or nothing.
    """
    # `is_initialized` also holds for a client started with no DSN, which reports nowhere.
    if not sentry_sdk.get_client().options.get("dsn"):
        return {}
    traceparent = sentry_sdk.get_traceparent()
    return {TRACE_ID_HEADER: traceparent.split("-", maxsplit=1)[0]} if traceparent else {}
