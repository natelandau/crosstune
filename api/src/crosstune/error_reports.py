"""What the API's Sentry error reports may carry.

Reports keep the API's own frame locals for debugging. Everything else that could hold a
user's content, search text, coordinates, or a secret is dropped, scrubbed, or redacted.
"""

from __future__ import annotations

import re
from asyncio import Future
from collections import deque
from collections.abc import Mapping, MappingView
from contextlib import contextmanager
from dataclasses import is_dataclass
from typing import TYPE_CHECKING, Any, cast, get_args

import sentry_sdk
from pydantic import BaseModel
from sentry_sdk.consts import OP, SPANDATA
from sqlalchemy.engine import Row

from crosstune.client_version import CLIENT_PLATFORM_HEADER, CLIENT_VERSION_HEADER
from crosstune.logging import redact_error_values
from crosstune.reportable import REPORTABLE_ATTRIBUTE
from crosstune.schemas import rows

if TYPE_CHECKING:
    from collections.abc import Generator, Iterator
    from uuid import UUID

    from sentry_sdk.types import Attributes, DataCollectionUserOptions, Event, Hint, SpanJSON

IN_APP_PACKAGE = "crosstune"

_FILTERED = "[Filtered]"
# The scheme, then the host and port. The rest, a login before the host among it, is dropped
# up to the next space, since a path can hold any other character, a quote included.
_URL = re.compile(
    r"(https?://)(?:[^\s/?#]*@)?((?:\[[0-9a-f:.]+\]|[\w.-]+)(?::\d+)?)?\S*", re.IGNORECASE
)

# Railway's edge names each request with this header, the same ID its HTTP log shows.
RAILWAY_REQUEST_ID_HEADER = "x-railway-request-id"

# Every category that can hold user data is named, because an omitted one is collected.
DATA_COLLECTION: DataCollectionUserOptions = {
    "user_info": False,
    "cookies": {"mode": "off"},
    # An allowlist, because proxies name the client's address under headers of their own.
    # Terms match any part of a header's name, so each is a whole name: `x-client-` would also
    # allow `X-Client-IP`.
    "http_headers": {
        "request": {
            "mode": "allowlist",
            "terms": [
                "user-agent",
                "content-type",
                "content-length",
                CLIENT_VERSION_HEADER,
                CLIENT_PLATFORM_HEADER,
                # Matches a report to Railway's network logs.
                RAILWAY_REQUEST_ID_HEADER,
            ],
        }
    },
    "http_bodies": [],
    "url_query_params": {"mode": "off"},
    "graphql": {"document": False, "variables": False},
    "gen_ai": {"inputs": False, "outputs": False},
    "mcp": {"inputs": False, "outputs": False},
    "database_query_data": False,
    "queues": False,
    # Drops a local whose name contains a credential term such as `token`. `before_send`
    # scrubs the rest by exact name, at any depth.
    "stack_frame_variables": {"mode": "denylist"},
}

# A key that contains one of these names a credential, whatever is around it.
_CREDENTIAL_TERMS = (
    "password",
    "passwd",
    "secret",
    "token",
    "credential",
    "authorization",
    "cookie",
    "csrf",
    "xsrf",
    "api_key",
    "apikey",
    "private_key",
    "privatekey",
)


# The keys of a whole URL in breadcrumbs and spans.
_URL_KEYS = ("url", SPANDATA.URL_FULL)


def _normalized_key(key: str) -> str:
    return key.lower().replace("-", "_")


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


# Matched by name at any depth in the API's frame locals, log extras, breadcrumb data, and
# span attributes, ignoring case and treating `-` as `_`.
_SCRUBBED_KEYS = frozenset(
    _normalized_key(key)
    for key in {
        # Credentials whose names are too short or common to match as part of another.
        "auth",
        "session",
        "_session",
        "sessionid",
        "user_session",
        # The client's address.
        "x_forwarded_for",
        "x_real_ip",
        "ip_address",
        "remote_addr",
        "client_ip",
        *_synced_text_fields(),
        "email",
        # The Clerk ID, as a local and as a token's claim. Reports name an account by its internal ID.
        "clerk_user_id",
        "sub",
        # The rejected value in a validation error.
        "input",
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
        "track_title",
        "subtitle",
        "town",
        "lines",
        "raw",
        "parts",
        "part",
        "rest",
        "padded",
        "street",
        "towns",
        "regions",
        "post_code",
        "stored",
        "picked",
        # The account's country, which place search leans toward.
        "country",
        "home",
        # A photo or a list to import, and what could not be used from it.
        "jpeg_base64",
        "image_base64",
        "text",
        "not_imported",
        # The parts of a found tune while its values are checked.
        "words",
        "word",
        "word_indexes",
        "tunes_by_title",
        "unclear_urls",
        "lowered",
        "compact",
        "after_name",
        "key_text",
        "mode_notes",
        "names",
        # A long text while it is split, and the lines above a part.
        "line",
        "line_start",
        "headings",
        "above",
        "fitting",
        "label",
        "labels",
        "piece",
        "mark",
        "markers",
        "match",
        # A playlist: its tracks as the service gives them, and where a part of it starts.
        "included",
        "included_tracks",
        "playlist_entry",
        "resource",
        "track",
        "tracks",
        "track_id",
        "artists",
        "credited",
        "performer",
        "page_position",
        "start_position",
        "next_position",
        # An outbound request's query and its answer, which hold search text or a playlist.
        "params",
        "chunks",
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
        # A request's URL in breadcrumbs and spans. An outbound one can be the user's own link.
        *_URL_KEYS,
        SPANDATA.HTTP_QUERY,
        SPANDATA.HTTP_FRAGMENT,
        SPANDATA.URL_QUERY,
        SPANDATA.URL_FRAGMENT,
        # An object key starts with the account's internal ID, which spans leave out.
        SPANDATA.AWS_S3_KEY,
        SPANDATA.AWS_S3_COPY_SOURCE,
        SPANDATA.AWS_S3_DELETE,
    }
)
# Request and response bodies, synced rows, and settings are all pydantic models, and their
# fields hold user content or secrets; a selected row holds whatever its columns do. A repr
# would print those fields where no key scrubber can reach them. A finished task prints its result.
_REDACTED_TYPES = (BaseModel, Row, Future)
# A repr turns the keys inside a container into text that no key scrubber can reach. Sentry asks
# for the repr of a mapping, list, tuple, or set only past its depth limit, and of the others
# at any depth.
_CONTAINER_TYPES = (Mapping, MappingView, list, tuple, set, frozenset, deque)


def _is_redacted(value: object) -> bool:
    if isinstance(value, (*_REDACTED_TYPES, *_CONTAINER_TYPES)):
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


def _is_scrubbed_key(key: object) -> bool:
    if not isinstance(key, str):
        return False
    normalized = _normalized_key(key)
    return normalized in _SCRUBBED_KEYS or any(term in normalized for term in _CREDENTIAL_TERMS)


def _redacted_text(text: str) -> str:
    """Drop the values an error quoted, and cut each URL, which can be a user's link, to its host."""
    return _URL.sub(r"\1\2", redact_error_values(text))


def _scrubbed_item(key: object, value: object) -> object:
    """Scrub one entry of a mapping, keeping the host of a URL held under a URL's key."""
    if key in _URL_KEYS and isinstance(value, str) and _URL.fullmatch(value):
        return _redacted_text(value)
    return _FILTERED if _is_scrubbed_key(key) else _scrubbed(value)


def _scrubbed(value: object) -> object:
    """Copy a serialized value with scrubbed keys and private text replaced, at any depth."""
    if isinstance(value, dict):
        return {key: _scrubbed_item(key=key, value=item) for key, item in value.items()}
    if isinstance(value, list):
        return [_scrubbed(item) for item in value]
    return _redacted_text(value) if isinstance(value, str) else value


def _scrub_field(holder: dict[str, Any], field: str) -> None:
    if field in holder:
        holder[field] = _scrubbed(holder[field])


def _drop_request_query(request: dict[str, Any]) -> None:
    request.pop("query_string", None)
    url = request.get("url")
    if isinstance(url, str):
        request["url"] = url.split("?", maxsplit=1)[0]


def _frames(event: dict[str, Any]) -> Iterator[dict[str, Any]]:
    """Yield every stack frame of an event: its exceptions', its threads', and its own."""
    holders = [event]
    for section in ("exception", "threads"):
        holders += (event.get(section) or {}).get("values") or []
    for holder in holders:
        yield from (holder.get("stacktrace") or {}).get("frames") or []


def before_send(event: Event, _hint: Hint) -> Event:
    """Scrub an error report, so it carries no user content, search text, place, or secret.

    Framework and driver frames hold the raw request body and bound statement values under
    names no list can predict, so their locals are dropped whole. A driver or pydantic error
    message quotes the input it rejected, so quoted values are redacted.

    The SDK drops the report if this raises.
    """
    # The SDK types its sections loosely and unevenly; this reads them all as plain JSON.
    report = cast("dict[str, Any]", event)
    request = report.get("request")
    if request:
        _drop_request_query(request)
        for field in ("headers", "cookies", "data"):
            _scrub_field(holder=request, field=field)
    for field in ("extra", "user", "logentry"):
        _scrub_field(holder=report, field=field)
    for breadcrumb in (report.get("breadcrumbs") or {}).get("values") or []:
        for field in ("message", "data"):
            _scrub_field(holder=breadcrumb, field=field)
    for frame in _frames(report):
        if frame.get("in_app"):
            _scrub_field(holder=frame, field="vars")
        else:
            frame.pop("vars", None)
    for exception in (report.get("exception") or {}).get("values") or []:
        value = exception.get("value")
        if isinstance(value, str):
            exception["value"] = _redacted_text(value)
    return event


def before_send_span(span: SpanJSON, _hint: Hint) -> SpanJSON:
    """Scrub a span's attributes, and the path of the URL an outbound request's span names.

    Resolving a pushed link fetches the user's own link, and the span is named for it.

    The SDK sends the span unscrubbed if this raises, so it must handle any input.
    """
    span["name"] = _redacted_text(span["name"])
    attributes = span.get("attributes") or {}
    if attributes.get(SPANDATA.SENTRY_OP) == OP.HTTP_CLIENT:
        # The one URL attribute that no scrubbed key covers, as the API's own paths are kept.
        attributes = {k: v for k, v in attributes.items() if k != SPANDATA.URL_PATH}
    span["attributes"] = cast("Attributes", _scrubbed(attributes))
    return span


def name_user(user_id: UUID) -> None:
    """Put the account's internal ID on later error reports, to count the accounts affected.

    Never the Clerk ID, email, or name. Spans leave it out, as `user_info` is off.

    Args:
        user_id: The `users` row's ID.
    """
    sentry_sdk.set_user({"id": str(user_id)})


@contextmanager
def account_scope(user_id: UUID) -> Generator[None]:
    """Name an account on the error reports of one piece of background work, and no later ones.

    Log the work's errors inside it. An error that leaves it is reported here, and Sentry drops
    the caller's report of the same exception, which would name no account. A request already
    has a scope of its own.

    Args:
        user_id: The `users` row's ID.
    """
    with sentry_sdk.isolation_scope():
        name_user(user_id)
        try:
            yield
        except Exception:
            sentry_sdk.capture_exception()
            raise


@contextmanager
def separate_issue(*fingerprint: str) -> Generator[None]:
    """Group the error reports made inside it by `fingerprint` alone, not by their message.

    Sentry puts every report of one log message in one issue, and an alert on new issues fires
    only for the first. Use it when some reports of one message each need an alert.

    Args:
        *fingerprint: What tells the issue apart. Sent unscrubbed, so never user content.
    """
    with sentry_sdk.new_scope() as scope:
        scope.fingerprint = list(fingerprint)
        yield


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
