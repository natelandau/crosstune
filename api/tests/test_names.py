"""Check the name rule against fixtures/names and the fold against fixtures/text, which the clients also read."""

import json

import pytest

from crosstune.names import fold_text, names_text, split_name_text, tidy_names
from tests.shared_cases import FIXTURES_ROOT, SharedCase, load_shared_cases

CASES = load_shared_cases("names", "api")
FOLD_CASES: list[dict[str, str]] = json.loads((FIXTURES_ROOT / "text" / "fold.json").read_text())


def _names_for(case: SharedCase) -> dict[str, object]:
    op = case.input["op"]
    value = case.input["value"]
    if op == "tidy":
        assert isinstance(value, list)
        return {"names": tidy_names(value)}
    if op == "split":
        assert isinstance(value, str)
        return {"names": split_name_text(value)}
    assert op == "text", f"{case.name}: unknown op {op!r}, expected tidy, split, or text"
    assert isinstance(value, list)
    limit = case.input["limit"]
    assert isinstance(limit, int)
    return {"text": names_text(value, limit)}


@pytest.mark.parametrize("case", CASES, ids=[case.name for case in CASES])
def test_applies_the_shared_name_rule(case: SharedCase) -> None:
    assert _names_for(case) == case.expected


@pytest.mark.parametrize("case", FOLD_CASES, ids=[str(i) for i in range(len(FOLD_CASES))])
def test_folds_like_the_shared_fold(case: dict[str, str]) -> None:
    assert fold_text(case["input"]) == case["key"]
