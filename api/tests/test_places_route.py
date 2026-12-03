"""GET /v1/places/search names places for the web client's place picker."""

from __future__ import annotations

import base64
import json
from datetime import UTC, datetime
from typing import TYPE_CHECKING
from urllib.parse import parse_qsl, urlsplit

import httpx2
import jwt
import pytest
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature
from sqlalchemy import update

from crosstune.models.user import User
from crosstune.places.maps import MAPS_URL, AppleMaps
from tests.helpers import ec_pem

if TYPE_CHECKING:
    from fastapi import FastAPI

    from tests.conftest import MockHttp

pytestmark = pytest.mark.anyio

URL = "/v1/places/search"
TOKEN_URL = f"{MAPS_URL}/v1/token"
SEARCH_URL = f"{MAPS_URL}/v1/searchAutocomplete"
REVERSE_URL = f"{MAPS_URL}/v1/reverseGeocode"
E_23RD = {
    "name": "158 E 23rd St",
    "country": "United States",
    "countryCode": "US",
    "structuredAddress": {
        "locality": "New York",
        "administrativeAreaCode": "NY",
        "fullThoroughfare": "158 E 23rd St",
    },
    "formattedAddressLines": ["158 E 23rd St", "New York, NY 10010", "United States"],
}
GALAX = {
    "displayLines": ["Galax, VA", "United States"],
    "location": {"latitude": 36.66123456, "longitude": -80.92391234},
}


@pytest.fixture
def maps(app: FastAPI, mock_http: MockHttp) -> AppleMaps:
    maps = AppleMaps(team_id="TEAM123456", key_id="KEY1234567", private_key=ec_pem())
    app.state.maps = maps
    mock_http.add(
        TOKEN_URL,
        httpx2.Response(200, json={"accessToken": "maps-access", "expiresInSeconds": 1800}),
    )
    mock_http.add(SEARCH_URL, httpx2.Response(200, json={"results": [GALAX]}))
    return maps


@pytest.mark.usefixtures("maps")
async def test_search_returns_places(client, auth_headers) -> None:
    response = await client.get(URL, params={"q": "galax"}, headers=auth_headers("user_123"))

    assert response.status_code == 200
    assert response.json() == {
        "results": [
            {
                "name": "Galax, VA",
                "lat": 36.66123456,
                "lon": -80.92391234,
                "title": "Galax, VA",
                "subtitle": "United States",
                "kind": "town",
                "address": None,
            }
        ]
    }


@pytest.mark.usefixtures("maps")
async def test_search_returns_a_venue_as_picked(client, auth_headers, mock_http) -> None:
    venue = {
        **GALAX,
        "displayLines": ["Rex Theater", "113 E Grayson St, Galax, VA  24333, United States"],
    }
    mock_http.add(SEARCH_URL, httpx2.Response(200, json={"results": [venue]}))

    response = await client.get(URL, params={"q": "rex"}, headers=auth_headers("user_123"))

    [result] = response.json()["results"]
    assert result["name"] == "Rex Theater, 113 E Grayson St, Galax, VA"
    assert result["title"] == "Rex Theater"
    assert result["subtitle"] == "113 E Grayson St, Galax, VA, United States"
    assert result["kind"] == "venue"
    assert result["address"] == "113 E Grayson St, Galax, VA"


@pytest.mark.usefixtures("maps")
async def test_search_returns_a_street_address_with_no_address_line(
    client, auth_headers, mock_http
) -> None:
    street = {**GALAX, "displayLines": ["113 E Grayson St", "Galax, VA  24333, United States"]}
    mock_http.add(SEARCH_URL, httpx2.Response(200, json={"results": [street]}))

    response = await client.get(URL, params={"q": "113 e"}, headers=auth_headers("user_123"))

    [result] = response.json()["results"]
    assert result["name"] == "113 E Grayson St, Galax, VA"
    assert result["kind"] == "address"
    assert result["address"] is None


@pytest.mark.usefixtures("maps")
async def test_search_leans_toward_the_account_country(
    client, auth_headers, mock_http, verify_session
) -> None:
    headers = auth_headers("user_123")
    first = await client.get(URL, params={"q": "galax"}, headers=headers)
    await verify_session.execute(
        update(User).where(User.clerk_user_id == "user_123").values(country="US")
    )
    await verify_session.commit()

    second = await client.get(URL, params={"q": "galax"}, headers=headers)

    searches = [call for call in mock_http.calls if str(call.url).startswith(SEARCH_URL)]
    assert "searchLocation" not in searches[0].url.params
    assert searches[1].url.params["searchLocation"] == "39.54,-97.48"
    assert "limitToCountries" not in searches[1].url.params
    assert first.json()["results"][0]["subtitle"] == "United States"
    assert second.json()["results"][0] == {
        "name": "Galax, VA",
        "lat": 36.66123456,
        "lon": -80.92391234,
        "title": "Galax, VA",
        "subtitle": None,
        "kind": "town",
        "address": None,
    }


async def _set_country(client, auth_headers, verify_session, country: str) -> None:
    # The account exists once it has made a request.
    await client.get(URL, params={"q": "galax"}, headers=auth_headers("user_123"))
    await verify_session.execute(
        update(User).where(User.clerk_user_id == "user_123").values(country=country)
    )
    await verify_session.commit()


def _searches(mock_http: MockHttp) -> list[httpx2.Request]:
    return [call for call in mock_http.calls if str(call.url).startswith(SEARCH_URL)]


@pytest.mark.usefixtures("maps")
async def test_search_leans_toward_the_given_point(
    client, auth_headers, mock_http, verify_session
) -> None:
    headers = auth_headers("user_123")
    await _set_country(client, auth_headers, verify_session, "US")

    response = await client.get(
        URL, params={"q": "globe bar", "lat": 40.7394, "lon": -73.9826}, headers=headers
    )

    assert response.status_code == 200
    assert _searches(mock_http)[-1].url.params["searchLocation"] == "40.7394,-73.9826"


@pytest.mark.usefixtures("maps")
async def test_search_without_a_point_leans_toward_the_country(
    client, auth_headers, mock_http, verify_session
) -> None:
    await _set_country(client, auth_headers, verify_session, "US")

    await client.get(URL, params={"q": "globe bar"}, headers=auth_headers("user_123"))

    assert _searches(mock_http)[-1].url.params["searchLocation"] == "39.54,-97.48"


@pytest.mark.usefixtures("maps")
@pytest.mark.parametrize("given", [{"lat": 40.7}, {"lon": -73.9}])
async def test_search_with_only_one_coordinate_is_refused(
    app, client, auth_headers, mock_http, given
) -> None:
    headers = auth_headers("user_123")
    limit = app.state.settings.place_searches_per_minute

    refused = [
        await client.get(URL, params={"q": "globe bar", **given}, headers=headers)
        for _ in range(limit + 1)
    ]
    accepted = await client.get(URL, params={"q": "galax"}, headers=headers)

    assert {r.status_code for r in refused} == {422}
    assert refused[0].headers["content-type"] == "application/problem+json"
    assert accepted.status_code == 200
    assert len(_searches(mock_http)) == 1


@pytest.mark.usefixtures("maps")
async def test_search_with_a_point_still_drops_the_home_country_name(
    client, auth_headers, mock_http, verify_session
) -> None:
    await _set_country(client, auth_headers, verify_session, "US")
    venue = {
        **GALAX,
        "displayLines": ["Rex Theater", "113 E Grayson St, Galax, VA  24333, United States"],
    }
    mock_http.add(SEARCH_URL, httpx2.Response(200, json={"results": [venue]}))

    response = await client.get(
        URL,
        params={"q": "rex", "lat": 40.7394, "lon": -73.9826},
        headers=auth_headers("user_123"),
    )

    [result] = response.json()["results"]
    assert result["subtitle"] == "113 E Grayson St, Galax, VA"
    for field in ("name", "title", "subtitle", "address"):
        assert "United States" not in result[field]


async def test_search_needs_sign_in(client) -> None:
    response = await client.get(URL, params={"q": "galax"})

    assert response.status_code == 401


async def test_search_without_maps_is_unavailable(app, client, auth_headers) -> None:
    app.state.maps = None

    response = await client.get(URL, params={"q": "galax"}, headers=auth_headers("user_123"))

    assert response.status_code == 503
    assert response.headers["content-type"] == "application/problem+json"


@pytest.mark.usefixtures("maps")
async def test_search_rate_limit(app, client, auth_headers) -> None:
    headers = auth_headers("user_123")
    limit = app.state.settings.place_searches_per_minute

    codes = [
        (await client.get(URL, params={"q": "galax"}, headers=headers)).status_code
        for _ in range(limit)
    ]
    refused = await client.get(URL, params={"q": "galax"}, headers=headers)

    assert codes == [200] * limit
    assert refused.status_code == 429
    assert refused.headers["content-type"] == "application/problem+json"
    assert 0 < int(refused.headers["retry-after"]) <= 60


@pytest.mark.usefixtures("maps")
async def test_busy_maps_answers_429_with_its_retry_after(client, auth_headers, mock_http) -> None:
    mock_http.add(SEARCH_URL, httpx2.Response(429, headers={"Retry-After": "17"}))

    response = await client.get(URL, params={"q": "galax"}, headers=auth_headers("user_123"))

    assert response.status_code == 429
    assert response.headers["retry-after"] == "17"


@pytest.mark.usefixtures("maps")
async def test_failing_maps_is_unavailable(client, auth_headers, mock_http) -> None:
    mock_http.add(SEARCH_URL, httpx2.Response(500))

    response = await client.get(URL, params={"q": "galax"}, headers=auth_headers("user_123"))

    assert response.status_code == 503


@pytest.mark.usefixtures("maps")
@pytest.mark.parametrize("q", ["g", "x" * 101])
async def test_search_refuses_a_query_outside_the_length_bounds(client, auth_headers, q) -> None:
    response = await client.get(URL, params={"q": q}, headers=auth_headers("user_123"))

    assert response.status_code == 422


# --- map tokens and snapshots ---

TOKEN_ROUTE = "/v1/places/mapkit-token"
SNAPSHOT_ROUTE = "/v1/places/snapshot"
SNAPSHOT_PARAMS = {
    "lat": 36.661234,
    "lon": -80.923912,
    "width": 120,
    "height": 90,
    "scheme": "dark",
}
SNAPSHOT_HOST = "https://snapshot.apple-mapkit.com"


def _keyed_maps(app: FastAPI, clock=None) -> AppleMaps:
    key = ec.generate_private_key(ec.SECP256R1())
    pem = ec_pem(key)
    maps = AppleMaps(
        team_id="TEAM123456",
        key_id="KEY1234567",
        private_key=pem,
        **({"clock": clock} if clock else {}),
    )
    maps.test_public_key = key.public_key()  # type: ignore[attr-defined]
    app.state.maps = maps
    return maps


@pytest.mark.parametrize(
    ("route", "params", "setting"),
    [
        (TOKEN_ROUTE, None, "mapkit_tokens_per_minute"),
        (SNAPSHOT_ROUTE, SNAPSHOT_PARAMS, "place_snapshots_per_minute"),
    ],
)
async def test_signed_maps_routes_refuse_past_the_user_s_limit(
    app, client, auth_headers, route: str, params: dict | None, setting: str
) -> None:
    _keyed_maps(app)
    headers = auth_headers("user_123")
    limit = getattr(app.state.settings, setting)

    codes = [
        (await client.get(route, params=params, headers=headers)).status_code for _ in range(limit)
    ]
    refused = await client.get(route, params=params, headers=headers)
    other = await client.get(route, params=params, headers=auth_headers("user_456"))

    assert codes == [200] * limit
    assert refused.status_code == 429
    assert 0 < int(refused.headers["retry-after"]) <= 60
    assert other.status_code == 200


async def test_mapkit_token_claims_and_expiry(app, client, auth_headers, settings) -> None:
    maps = _keyed_maps(app, clock=lambda: 1_800_000_000.0)

    response = await client.get(TOKEN_ROUTE, headers=auth_headers("user_123"))

    assert response.status_code == 200
    body = response.json()
    claims = jwt.decode(
        body["token"],
        maps.test_public_key,
        algorithms=["ES256"],
        options={"verify_exp": False, "verify_iat": False},
    )
    assert jwt.get_unverified_header(body["token"])["kid"] == "KEY1234567"
    assert claims == {
        "iss": "TEAM123456",
        "iat": 1_800_000_000 - 5,
        "exp": 1_800_000_000 + 1800,
        "scope": "mapkit_js",
        "origin": settings.web_origin,
    }
    assert datetime.fromisoformat(body["expires_at"]) == datetime.fromtimestamp(
        1_800_001_800, tz=UTC
    )


def _token_origin_claim(maps, token: str) -> str:
    return jwt.decode(
        token,
        maps.test_public_key,
        algorithms=["ES256"],
        options={"verify_exp": False, "verify_iat": False},
    )["origin"]


PR_PREVIEW_REGEX = r"https://pr-\d+\.example\.dev"


@pytest.mark.parametrize(
    ("origin", "extra_party", "regex", "trusted"),
    [
        ("http://localhost:5173", "http://localhost:5173", "", True),
        ("https://pr-7.example.dev", None, PR_PREVIEW_REGEX, True),
        ("https://evil.example", "http://localhost:5173", PR_PREVIEW_REGEX, False),
        (None, "http://localhost:5173", "", False),
    ],
)
async def test_mapkit_token_origin_follows_trusted_request_origin(
    app, client, auth_headers, origin, extra_party, regex, trusted
) -> None:
    maps = _keyed_maps(app)
    settings = app.state.settings
    app.state.settings = settings.model_copy(
        update={
            "clerk_authorized_parties": [
                *settings.clerk_authorized_parties,
                *filter(None, [extra_party]),
            ],
            "clerk_authorized_party_regex": regex,
        }
    )
    headers = auth_headers("user_123")
    if origin is not None:
        headers = {**headers, "Origin": origin}

    response = await client.get(TOKEN_ROUTE, headers=headers)

    assert response.status_code == 200
    assert _token_origin_claim(maps, response.json()["token"]) == (
        origin if trusted else settings.web_origin
    )


async def _query_origin_claim(
    app, client, auth_headers, *, origin, headers=None, **overrides
) -> str:
    maps = _keyed_maps(app)
    settings = app.state.settings
    parties = overrides["clerk_authorized_parties"]
    if parties:
        # Keep the parties the test token's own origin needs to sign in.
        overrides["clerk_authorized_parties"] = [*settings.clerk_authorized_parties, *parties]
    app.state.settings = settings.model_copy(update=overrides)
    params = {} if origin is None else {"origin": origin}
    response = await client.get(
        TOKEN_ROUTE, params=params, headers={**auth_headers("user_123"), **(headers or {})}
    )
    assert response.status_code == 200
    return _token_origin_claim(maps, response.json()["token"])


async def test_mapkit_token_query_origin_trusted_by_list(app, client, auth_headers) -> None:
    claim = await _query_origin_claim(
        app,
        client,
        auth_headers,
        origin="http://localhost:5173",
        clerk_authorized_parties=["http://localhost:5173"],
        clerk_authorized_party_regex="",
    )
    assert claim == "http://localhost:5173"


async def test_mapkit_token_query_origin_trusted_by_regex(app, client, auth_headers) -> None:
    claim = await _query_origin_claim(
        app,
        client,
        auth_headers,
        origin="https://pr-7.example.dev",
        clerk_authorized_parties=["http://localhost:5173"],
        clerk_authorized_party_regex=PR_PREVIEW_REGEX,
    )
    assert claim == "https://pr-7.example.dev"


async def test_mapkit_token_untrusted_query_origin_falls_back(app, client, auth_headers) -> None:
    claim = await _query_origin_claim(
        app,
        client,
        auth_headers,
        origin="https://evil.example",
        clerk_authorized_parties=["http://localhost:5173"],
        clerk_authorized_party_regex=PR_PREVIEW_REGEX,
    )
    assert claim == app.state.settings.web_origin


@pytest.mark.parametrize(
    "origin",
    [
        "localhost:5173",
        "ftp://localhost",
        "http://localhost:5173/path",
        "http://localhost:5173/",
        "http://user@localhost:5173",
        "http://localhost:99999",
        "http://",
        "not an origin",
    ],
)
async def test_mapkit_token_malformed_query_origin_falls_back(
    app, client, auth_headers, origin
) -> None:
    claim = await _query_origin_claim(
        app,
        client,
        auth_headers,
        origin=origin,
        clerk_authorized_parties=[],
        clerk_authorized_party_regex="",
    )
    assert claim == app.state.settings.web_origin


async def test_mapkit_token_any_origin_when_no_parties_configured(
    app, client, auth_headers
) -> None:
    claim = await _query_origin_claim(
        app,
        client,
        auth_headers,
        origin="http://192.168.1.20:5173",
        clerk_authorized_parties=[],
        clerk_authorized_party_regex="",
    )
    assert claim == "http://192.168.1.20:5173"


async def test_mapkit_token_header_origin_without_query(app, client, auth_headers) -> None:
    claim = await _query_origin_claim(
        app,
        client,
        auth_headers,
        origin=None,
        headers={"Origin": "http://localhost:3000"},
        clerk_authorized_parties=[],
        clerk_authorized_party_regex="",
    )
    assert claim == "http://localhost:3000"


async def test_mapkit_token_needs_sign_in(app, client) -> None:
    _keyed_maps(app)

    response = await client.get(TOKEN_ROUTE)

    assert response.status_code == 401


async def test_mapkit_token_503_without_maps_key(app, client, auth_headers) -> None:
    app.state.maps = None

    response = await client.get(TOKEN_ROUTE, headers=auth_headers("user_123"))

    assert response.status_code == 503


async def _snapshot(client, auth_headers, **override) -> str:
    response = await client.get(
        SNAPSHOT_ROUTE, params={**SNAPSHOT_PARAMS, **override}, headers=auth_headers("user_123")
    )
    assert response.status_code == 200
    return response.json()["url"]


async def test_snapshot_url_is_signed_with_signature_last(app, client, auth_headers) -> None:
    maps = _keyed_maps(app)

    url = await _snapshot(client, auth_headers)

    parts = urlsplit(url)
    assert f"{parts.scheme}://{parts.netloc}{parts.path}" == f"{SNAPSHOT_HOST}/api/v1/snapshot"
    query = dict(parse_qsl(parts.query))
    assert query["teamId"] == "TEAM123456"
    assert query["keyId"] == "KEY1234567"
    assert query["size"] == "120x90"
    assert query["colorScheme"] == "dark"
    signed, _, signature = url.removeprefix(SNAPSHOT_HOST).rpartition("&signature=")
    assert "&" not in signature
    assert "=" not in signature
    raw = base64.urlsafe_b64decode(signature + "=" * (-len(signature) % 4))
    assert len(raw) == 64
    der = encode_dss_signature(int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big"))
    maps.test_public_key.verify(der, signed.encode(), ec.ECDSA(hashes.SHA256()))  # type: ignore[attr-defined]


async def test_snapshot_rounds_coordinates(app, client, auth_headers) -> None:
    _keyed_maps(app)

    url = await _snapshot(client, auth_headers)

    query = dict(parse_qsl(urlsplit(url).query))
    [pin] = json.loads(query["annotations"])
    assert pin["point"] == "36.6612,-80.9239"
    assert "overlays" not in query


async def test_snapshot_draws_a_circle_for_a_loose_fix(app, client, auth_headers) -> None:
    _keyed_maps(app)

    url = await _snapshot(client, auth_headers, accuracy_m=400)

    query = dict(parse_qsl(urlsplit(url).query))
    [circle] = json.loads(query["overlays"])
    assert circle["type"] == "circle"
    assert circle["center"] == "36.6612,-80.9239"
    assert circle["radius"] == 400
    assert "annotations" not in query


@pytest.mark.parametrize(
    "override",
    [{"width": 49}, {"width": 641}, {"height": 49}, {"height": 641}, {"scheme": "sepia"}],
)
async def test_snapshot_rejects_sizes_out_of_range(app, client, auth_headers, override) -> None:
    _keyed_maps(app)

    response = await client.get(
        SNAPSHOT_ROUTE, params={**SNAPSHOT_PARAMS, **override}, headers=auth_headers("user_123")
    )

    assert response.status_code == 422


async def test_snapshot_keeps_rounded_coordinates_inside_apples_open_ranges(
    app, client, auth_headers
) -> None:
    _keyed_maps(app)

    url = await _snapshot(client, auth_headers, lat=89.99996, lon=-179.99996)

    [pin] = json.loads(dict(parse_qsl(urlsplit(url).query))["annotations"])
    assert pin["point"] == "89.9999,-179.9999"


@pytest.mark.parametrize("override", [{"lat": 90}, {"lat": -90}, {"lon": 180}, {"lon": -180}])
async def test_snapshot_accepts_the_poles_and_antimeridian(
    app, client, auth_headers, override
) -> None:
    _keyed_maps(app)

    response = await client.get(
        SNAPSHOT_ROUTE, params={**SNAPSHOT_PARAMS, **override}, headers=auth_headers("user_123")
    )

    assert response.status_code == 200


REVERSE = "/v1/places/reverse"
POINT = {"lat": 40.7399, "lon": -73.9853}


@pytest.mark.usefixtures("maps")
async def test_reverse_names_a_point_by_its_street_address(client, auth_headers, mock_http) -> None:
    mock_http.add(REVERSE_URL, httpx2.Response(200, json={"results": [E_23RD]}))

    response = await client.get(REVERSE, params=POINT, headers=auth_headers("user_123"))

    assert response.status_code == 200
    assert response.json() == {
        "name": "158 E 23rd St, New York, NY",
        "address": "158 E 23rd St, New York, NY",
        **POINT,
    }


@pytest.mark.usefixtures("maps")
@pytest.mark.parametrize("edge", [{"lat": 90, "lon": 180}, {"lat": -90, "lon": -180}])
async def test_reverse_and_search_accept_coordinates_on_the_edges(
    client, auth_headers, mock_http, edge
) -> None:
    mock_http.add(REVERSE_URL, httpx2.Response(200, json={"results": [E_23RD]}))
    headers = auth_headers("user_123")

    reverse = await client.get(REVERSE, params=edge, headers=headers)
    search = await client.get(URL, params={"q": "globe bar", **edge}, headers=headers)

    assert reverse.status_code == 200
    assert search.status_code == 200


@pytest.mark.usefixtures("maps")
async def test_reverse_with_no_result_is_404(client, auth_headers, mock_http) -> None:
    mock_http.add(REVERSE_URL, httpx2.Response(200, json={"results": []}))

    response = await client.get(REVERSE, params=POINT, headers=auth_headers("user_123"))

    assert response.status_code == 404
    assert response.headers["content-type"] == "application/problem+json"


@pytest.mark.usefixtures("maps")
async def test_reverse_names_a_point_with_only_an_address_by_its_address(
    client, auth_headers, mock_http
) -> None:
    lines = {
        "countryCode": "US",
        "formattedAddressLines": ["Mile Marker 12", "Coconino County, AZ", "United States"],
    }
    mock_http.add(REVERSE_URL, httpx2.Response(200, json={"results": [lines]}))

    response = await client.get(REVERSE, params=POINT, headers=auth_headers("user_123"))

    assert response.status_code == 200
    assert response.json() == {
        "name": "Mile Marker 12, Coconino County, AZ",
        "address": "Mile Marker 12, Coconino County, AZ",
        **POINT,
    }


@pytest.mark.usefixtures("maps")
async def test_reverse_with_no_name_and_no_address_is_404(client, auth_headers, mock_http) -> None:
    mock_http.add(REVERSE_URL, httpx2.Response(200, json={"results": [{"country": "Nowhere"}]}))

    response = await client.get(REVERSE, params=POINT, headers=auth_headers("user_123"))

    assert response.status_code == 404


@pytest.mark.usefixtures("maps")
async def test_reverse_answers_429_with_busy_maps_retry_after(
    client, auth_headers, mock_http
) -> None:
    mock_http.add(REVERSE_URL, httpx2.Response(429, headers={"Retry-After": "17"}))

    response = await client.get(REVERSE, params=POINT, headers=auth_headers("user_123"))

    assert response.status_code == 429
    assert response.headers["retry-after"] == "17"


@pytest.mark.usefixtures("maps")
async def test_reverse_with_failing_maps_is_503(client, auth_headers, mock_http) -> None:
    mock_http.add(REVERSE_URL, httpx2.Response(500))

    response = await client.get(REVERSE, params=POINT, headers=auth_headers("user_123"))

    assert response.status_code == 503


@pytest.mark.usefixtures("maps")
async def test_reverse_shares_the_place_search_limit(app, client, auth_headers, mock_http) -> None:
    mock_http.add(REVERSE_URL, httpx2.Response(200, json={"results": [E_23RD]}))
    headers = auth_headers("user_123")
    limit = app.state.settings.place_searches_per_minute

    codes = [
        (await client.get(URL, params={"q": "galax"}, headers=headers)).status_code
        for _ in range(limit)
    ]
    refused = await client.get(REVERSE, params=POINT, headers=headers)

    assert codes == [200] * limit
    assert refused.status_code == 429


async def test_reverse_without_maps_is_503(app, client, auth_headers) -> None:
    app.state.maps = None

    response = await client.get(REVERSE, params=POINT, headers=auth_headers("user_123"))

    assert response.status_code == 503


@pytest.mark.usefixtures("maps")
async def test_reverse_leaves_the_account_country_out_of_the_address(
    client, auth_headers, mock_http, verify_session
) -> None:
    await _set_country(client, auth_headers, verify_session, "DE")
    berlin = {
        "name": "Hauptstrasse 5",
        "country": "Germany",
        "countryCode": "DE",
        "structuredAddress": {
            "locality": "Berlin",
            "fullThoroughfare": "Hauptstrasse 5",
            "postCode": "10115",
        },
        "formattedAddressLines": ["Hauptstrasse 5", "10115 Berlin", "Germany"],
    }
    mock_http.add(REVERSE_URL, httpx2.Response(200, json={"results": [berlin]}))

    response = await client.get(REVERSE, params=POINT, headers=auth_headers("user_123"))

    assert response.json()["address"] == "Hauptstrasse 5, Berlin"


# --- daily budgets ---

# Search and reverse answer unavailable, since a wait until the next day is no wait to retry.
# A token or snapshot says how long to wait, which no client shows.
_DAILY_ROUTES = [
    pytest.param(URL, {"q": "galax"}, "place_service_calls_per_user_per_day", 503, id="search"),
    pytest.param(REVERSE, POINT, "place_service_calls_per_user_per_day", 503, id="reverse"),
    pytest.param(TOKEN_ROUTE, None, "mapkit_tokens_per_user_per_day", 429, id="mapkit-token"),
    pytest.param(
        SNAPSHOT_ROUTE, SNAPSHOT_PARAMS, "place_snapshots_per_user_per_day", 429, id="snapshot"
    ),
]


def _daily(app: FastAPI, **limits: int) -> None:
    app.state.settings = app.state.settings.model_copy(update=limits)


def _apple_lookups(mock_http: MockHttp) -> int:
    return sum(
        1
        for call in mock_http.calls
        if str(call.url).startswith(MAPS_URL) and not str(call.url).startswith(TOKEN_URL)
    )


@pytest.mark.usefixtures("maps")
@pytest.mark.parametrize(("route", "params", "setting", "refusal"), _DAILY_ROUTES)
async def test_an_account_past_its_daily_budget_is_refused_until_midnight(  # noqa: PLR0913, PLR0917
    app,
    client,
    auth_headers,
    mock_http,
    route: str,
    params: dict | None,
    setting: str,
    refusal: int,
) -> None:
    mock_http.add(REVERSE_URL, httpx2.Response(200, json={"results": [E_23RD]}))
    _daily(app, **{setting: 2})
    headers = auth_headers("user_123")

    codes = [(await client.get(route, params=params, headers=headers)).status_code for _ in "ab"]
    lookups = _apple_lookups(mock_http)
    refused = await client.get(route, params=params, headers=headers)
    other = await client.get(route, params=params, headers=auth_headers("user_456"))

    assert codes == [200, 200]
    assert refused.status_code == refusal
    assert refused.headers["content-type"] == "application/problem+json"
    if refusal == 429:
        # The wait runs to the next UTC midnight, never past it.
        assert 0 < int(refused.headers["retry-after"]) <= 86_400
    assert other.status_code == 200
    # The refused request made no Apple call; the other account's made its own.
    assert _apple_lookups(mock_http) == lookups + (1 if route in {URL, REVERSE} else 0)


@pytest.mark.usefixtures("maps")
async def test_the_team_s_daily_budget_refuses_every_account(
    app, client, auth_headers, mock_http
) -> None:
    _daily(app, place_service_calls_per_day=2)

    first = await client.get(URL, params={"q": "galax"}, headers=auth_headers("user_1"))
    second = await client.get(URL, params={"q": "galax"}, headers=auth_headers("user_2"))
    refused = [
        await client.get(URL, params={"q": "galax"}, headers=auth_headers(user))
        for user in ("user_1", "user_3")
    ]

    assert (first.status_code, second.status_code) == (200, 200)
    assert [response.status_code for response in refused] == [503, 503]
    assert len(_searches(mock_http)) == 2
