"""Check link detection and URL cleanup against fixtures/link-detection, which the clients also read."""

import pytest

from crosstune.links.detect import detect_provider, normalize_url
from tests.shared_cases import SharedCase, load_shared_cases

CASES = load_shared_cases("link-detection", "api")


def test_finds_the_shared_cases() -> None:
    assert len(CASES) >= 50


@pytest.mark.parametrize("case", CASES, ids=[case.name for case in CASES])
def test_detects_and_cleans_up_like_the_shared_case(case: SharedCase) -> None:
    url = str(case.input["url"])
    provider, ref = detect_provider(url)

    assert {
        "provider": provider,
        "provider_ref": ref,
        "url": normalize_url(url, provider, ref),
    } == (case.expected)
