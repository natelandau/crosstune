"""Check how service answers are read against fixtures/link-metadata, which the Apple app also reads."""

from dataclasses import asdict

import pytest

from crosstune.links.resolve import metadata_request, read_metadata, unresolved_link
from tests.shared_cases import FIXTURES_ROOT, SharedCase, load_shared_cases

CASES = load_shared_cases("link-metadata", "api")
PAGES = FIXTURES_ROOT / "link-metadata" / "pages"


def _body(case: SharedCase) -> object:
    if "body_file" in case.input:
        return (PAGES / str(case.input["body_file"])).read_text(encoding="utf-8")
    return case.input["body"]


def test_finds_the_shared_cases() -> None:
    assert len(CASES) >= 40


@pytest.mark.parametrize("case", CASES, ids=[case.name for case in CASES])
def test_reads_like_the_shared_case(case: SharedCase) -> None:
    link = unresolved_link(str(case.input["url"]))
    request = metadata_request(link)
    body = _body(case)
    try:
        read = read_metadata(link, body) if body is not None else link
    except ValueError:
        read = link

    assert {
        "request": asdict(request) if request else None,
        "title": read.title,
        "track_title": read.track_title,
        "performer": read.performer,
        "artwork_url": read.artwork_url,
        "provider_ref": read.provider_ref,
        "key": read.key,
        "mode": read.mode,
        "tunings": read.tunings,
    } == {
        "track_title": None,
        "performer": None,
        "key": None,
        "mode": None,
        "tunings": {},
        **case.expected,
    }
