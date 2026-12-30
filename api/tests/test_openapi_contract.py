"""Every route answers generated requests in the shape `openapi.json` states.

The Apple client is generated from `openapi.json` and decodes strictly, so a response that
leaves the contract is a decode failure in a shipped build. Two kinds of failure, read
differently:

- "Server error" or "Response violates schema": a bug in the route or the contract.
- "never returned a success status": this file's setup no longer reaches the route's
  success response, so the run checked only its error responses.
"""

from __future__ import annotations

import json
import uuid
from dataclasses import dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING

import httpx2
import pytest
import schemathesis
from schemathesis.checks import not_a_server_error, response_schema_conformance

from crosstune.client_version import CLIENT_PLATFORM_HEADER, CLIENT_VERSION_HEADER
from crosstune.imports.playlists import TIDAL_PLAYLIST_URL
from crosstune.links.search.budget import UNLIMITED
from crosstune.links.search.tokens import TIDAL_TOKEN_URL, TidalToken
from tests.helpers import MAPS_REVERSE_URL, push, recording, tidal_items, uid
from tests.test_scans_sync import scan, tune_change

if TYPE_CHECKING:
    from collections.abc import Callable, Iterator

    from fastapi import FastAPI

    from tests.conftest import MockHttp

pytestmark = pytest.mark.anyio

CONTRACT = Path(__file__).parent.parent / "openapi.json"
SCHEMA = schemathesis.openapi.from_dict(json.loads(CONTRACT.read_text()))

# Routes whose success response this file cannot reach, and why. Every other route must
# return a success status at least once per run.
ERROR_RESPONSES_ONLY: dict[str, str] = {
    "POST /v1/me/billing/withdraw": "needs a paid web subscription",
    "GET /v1/recordings/{recording_id}/download": "needs a transcoded recording",
    "GET /v1/recordings/{recording_id}/peaks": "needs a transcoded recording",
    "POST /v1/recordings/{recording_id}/retry": "needs a failed recording",
    "POST /v1/recordings/{recording_id}/uploaded": "needs a file put under an open slot",
    "POST /v1/recordings/{recording_id}/uploaded-with-token": "needs a slot's confirm token",
    "GET /v1/scans/{scan_id}/download": "needs a confirmed scan",
    "POST /v1/scans/{scan_id}/uploaded": "needs an image put under an open slot",
}

PLAYLIST_ID = "748d84d2-37dc-4900-9bc5-68d8ac89d354"

# The Apple app names itself on every request; the account-free routes answer 404 without it.
APPLE_CLIENT = {CLIENT_PLATFORM_HEADER: "ios", CLIENT_VERSION_HEADER: "1.0.0"}

REVERSE_HIT = {
    "name": "158 E 23rd St",
    "country": "United States",
    "countryCode": "US",
    "structuredAddress": {"locality": "New York", "administrativeAreaCode": "NY"},
    "formattedAddressLines": ["158 E 23rd St", "New York, NY 10010", "United States"],
}


@dataclass
class RouteStatuses:
    """The statuses one route returned across a run's examples."""

    route: str = ""
    statuses: list[int] = field(default_factory=list)


@pytest.fixture
def route_statuses(request: pytest.FixtureRequest) -> Iterator[RouteStatuses]:
    """Fail a route that never reached its success response, once its examples pass."""
    seen = RouteStatuses()
    yield seen
    report = getattr(request.node, "call_report", None)
    if report is None or not report.passed or seen.route in ERROR_RESPONSES_ONLY:
        return
    if not any(status < 400 for status in seen.statuses):
        pytest.fail(
            f"{seen.route} never returned a success status (got {sorted(set(seen.statuses))}). "
            "The test setup does not reach this route's success response; fix the setup, "
            "or list the route in ERROR_RESPONSES_ONLY with the reason."
        )


@pytest.fixture
def reverse_geocoding(mock_http: MockHttp) -> None:
    mock_http.add(MAPS_REVERSE_URL, httpx2.Response(200, json={"results": [REVERSE_HIT]}))


@pytest.fixture
def tidal_playlists(app: FastAPI, mock_http: MockHttp) -> None:
    app.state.search_tokens.tidal = TidalToken(client_id="id", client_secret="secret")
    for budget in ("import_playlist_budget", "import_playlist_budget_public"):
        setattr(app.state, budget, UNLIMITED)
    mock_http.add(
        TIDAL_TOKEN_URL, httpx2.Response(200, json={"access_token": "access", "expires_in": 86_400})
    )
    mock_http.add(
        f"{TIDAL_PLAYLIST_URL.format(id=PLAYLIST_ID)}/relationships",
        httpx2.Response(200, json=tidal_items(("1", "Sally Ann", None), cursor="next")),
    )
    mock_http.add(
        TIDAL_PLAYLIST_URL.format(id=PLAYLIST_ID),
        httpx2.Response(200, json={"data": {"attributes": {"name": "Kitchen Tunes"}}}),
    )


async def _seed_owned_ids(client: httpx2.AsyncClient, headers: dict[str, str]) -> dict[str, str]:
    """Create a recording and a scan waiting for upload, so a path ID can name a real row."""
    recording_id, tune_id, scan_id = uid(), uid(), uid()
    await push(
        client, headers, recording(recording_id), tune_change(tune_id), scan(scan_id, tune_id)
    )
    return {"recording_id": recording_id, "scan_id": scan_id}


def test_every_listed_route_is_in_the_contract() -> None:
    routes = {result.ok().label for result in SCHEMA.get_all_operations()}
    assert set(ERROR_RESPONSES_ONLY) <= routes, set(ERROR_RESPONSES_ONLY) - routes


@SCHEMA.parametrize()
@pytest.mark.usefixtures("maps", "reverse_geocoding", "tune_reader", "tidal_playlists")
async def test_every_response_matches_the_contract(
    case: schemathesis.Case,
    client: httpx2.AsyncClient,
    auth_headers: Callable[[str], dict[str, str]],
    route_statuses: RouteStatuses,
) -> None:
    # A new account per example, so no example sees another's rows.
    headers = {**auth_headers(f"user_{uuid.uuid4().hex}"), **APPLE_CLIENT}
    path_parameters = case.path_parameters or {}
    # Every other example names rows that exist, so a route gets past its 404.
    if path_parameters and len(route_statuses.statuses) % 2 == 0:
        owned = await _seed_owned_ids(client, headers)
        case.path_parameters = {
            name: owned.get(name, value) for name, value in path_parameters.items()
        }
    # Every other example names a playlist that exists, for the same reason.
    if (
        case.operation.path.endswith("/import/playlist")
        and isinstance(case.body, dict)
        and len(route_statuses.statuses) % 2 == 0
    ):
        case.body = {**case.body, "url": f"https://tidal.com/playlist/{PLAYLIST_ID}"}
    request = case.as_transport_kwargs(base_url=str(client.base_url), headers=headers)
    cookies = request.pop("cookies", None)
    if isinstance(request.get("data"), bytes | str):
        request["content"] = request.pop("data")
    response = await client.request(**request, cookies=cookies)
    route_statuses.route = case.operation.label
    route_statuses.statuses.append(response.status_code)
    # A documented 5xx, such as 503 when a provider is not configured, is part of the contract.
    documented = str(response.status_code) in case.operation.definition.raw["responses"]
    checks = (
        [response_schema_conformance]
        if documented
        else [not_a_server_error, response_schema_conformance]
    )
    case.validate_response(response, checks=checks, headers=headers)
