"""Unhandled exceptions still render as problem details, never a bare traceback."""

from __future__ import annotations

import httpx2
import pytest

from crosstune.config import Settings
from crosstune.errors import PROBLEM_JSON, ConflictError, FileTooLargeError, QuotaExceededError
from crosstune.main import create_app
from tests.helpers import unhandled_error_response

pytestmark = pytest.mark.anyio


@pytest.mark.parametrize("debug", [True, False])
async def test_unhandled_exception_renders_as_problem_details(debug: bool) -> None:  # noqa: FBT001
    response = await unhandled_error_response("/__boom__", debug=debug)

    assert response.status_code == 500
    assert response.headers["content-type"] == PROBLEM_JSON
    assert response.json() == {
        "type": "about:blank",
        "title": "Internal Server Error",
        "status": 500,
        "detail": "An unexpected error occurred",
    }


@pytest.mark.parametrize(
    ("error", "status", "type_"),
    [
        (ConflictError, 409, "about:blank"),
        (QuotaExceededError, 413, "urn:crosstune:quota-exceeded"),
        (FileTooLargeError, 413, "urn:crosstune:file-too-large"),
    ],
)
async def test_app_error_subclasses_render_their_status_and_type(
    error: type[Exception], status: int, type_: str
) -> None:
    app = create_app(Settings())

    @app.get("/__boom__")
    async def boom() -> None:
        raise error()

    transport = httpx2.ASGITransport(app=app)
    async with httpx2.AsyncClient(transport=transport, base_url="http://testclient") as client:
        response = await client.get("/__boom__")

    assert response.status_code == status
    assert response.headers["content-type"] == PROBLEM_JSON
    assert response.json()["type"] == type_


async def test_unknown_route_is_a_problem_details_404(client) -> None:
    response = await client.get("/v1/nope")
    assert response.status_code == 404
    assert response.headers["content-type"] == PROBLEM_JSON
    assert response.json()["title"] == "Not Found"


async def test_wrong_method_is_a_problem_details_405(client) -> None:
    response = await client.put("/v1/me")
    assert response.status_code == 405
    assert response.headers["content-type"] == PROBLEM_JSON
    assert response.json()["title"] == "Method Not Allowed"
    assert "Allow" in response.headers


@pytest.mark.parametrize("changes", ['"nope"', "NaN"])
async def test_validation_failure_has_a_string_detail_and_errors_member(
    client, auth_headers, changes: str
) -> None:
    response = await client.post(
        "/v1/sync/push",
        content=f'{{"changes": {changes}}}',
        headers={**auth_headers("user_a"), "Content-Type": "application/json"},
    )
    assert response.status_code == 422
    assert response.headers["content-type"] == PROBLEM_JSON
    body = response.json()
    assert body["detail"] == "Request validation failed"
    assert body["errors"][0]["loc"] == ["body", "changes"]
