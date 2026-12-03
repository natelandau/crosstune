"""Check place naming against fixtures/place-names, which the Apple app also reads."""

from collections.abc import Mapping

import pytest

from crosstune.places.names import automatic_name, reverse_address, reverse_name
from tests.shared_cases import SharedCase, load_shared_cases

CASES = load_shared_cases("place-names", "api")


def test_finds_the_shared_cases() -> None:
    assert len(CASES) >= 28


@pytest.mark.parametrize("case", CASES, ids=[case.name for case in CASES])
def test_names_a_place_like_the_shared_case(case: SharedCase) -> None:
    place = case.input["place"]
    assert isinstance(place, Mapping)
    accuracy = case.input["accuracy_m"]
    home = case.input["home_country_code"]
    address = reverse_address(place, home_country_code=home)

    assert {
        "recording_name": automatic_name(place, accuracy),
        "pin_address": address,
        "pin_name": reverse_name(place, address),
    } == case.expected
