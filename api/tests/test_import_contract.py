"""What the import routes accept, and what a refusal gives back."""

from __future__ import annotations

import base64

import pytest

from tests.helpers import install_headers, jpeg_base64

pytestmark = pytest.mark.anyio

READ_URL = "/v1/import/read"
PUBLIC_READ_URL = "/v1/public/import/read"
FIVE_MIB = 5 * 1024 * 1024


@pytest.mark.parametrize(
    ("body", "status"),
    [
        pytest.param({}, 422, id="neither"),
        pytest.param({"image_base64": jpeg_base64(100), "text": "Sally Ann"}, 422, id="both"),
        pytest.param({"text": ""}, 422, id="empty-text"),
        pytest.param({"text": "a" * 50_000}, 503, id="largest-text"),
        pytest.param({"text": "a" * 50_001}, 422, id="text-too-long"),
        pytest.param({"text": "é" * 25_001}, 422, id="text-too-many-bytes"),
        pytest.param({"image_base64": jpeg_base64(FIVE_MIB)}, 503, id="largest-image"),
        pytest.param({"image_base64": jpeg_base64(FIVE_MIB + 1)}, 422, id="image-too-large"),
        pytest.param({"image_base64": "not base64!"}, 422, id="not-base64"),
        pytest.param(
            {"image_base64": base64.b64encode(b"\x89PNG\r\n").decode()}, 422, id="not-a-jpeg"
        ),
    ],
)
async def test_read_request_needs_exactly_one_input(client, auth_headers, body, status) -> None:
    response = await client.post(READ_URL, json=body, headers=auth_headers("user_a"))

    assert response.status_code == status
    if status == 503:
        assert response.json()["read_failure"] == "not_configured"


PRIVATE = "private-words"


@pytest.mark.parametrize(
    ("url", "body"),
    [
        pytest.param(READ_URL, {"image_base64": PRIVATE}, id="bad-image"),
        pytest.param(READ_URL, {"image_base64": PRIVATE, "text": PRIVATE}, id="both-inputs"),
        pytest.param(PUBLIC_READ_URL, {"text": [PRIVATE]}, id="public-read"),
        pytest.param("/v1/import/playlist", {"url": PRIVATE, "position": "a b"}, id="playlist"),
        pytest.param("/v1/links/resolve-batch", {"urls": PRIVATE}, id="resolve-batch"),
    ],
)
async def test_refused_body_is_not_echoed(client, auth_headers, url, body) -> None:
    headers = {
        **auth_headers("user_a"),
        **install_headers(),
    }

    response = await client.post(url, json=body, headers=headers)

    assert response.status_code == 422
    assert PRIVATE not in response.text
