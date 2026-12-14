"""Tests for the build number of a TestFlight upload made from a Mac."""

import pytest

import testflight_build


@pytest.mark.parametrize(
    ("runs", "attempt", "expected"),
    [
        ([{"number": 41}], 9, "41.9"),
        # A manual run from the tag after the push run failed is the later run
        ([{"number": 42}, {"number": 41}], 9, "42.9"),
        ([{"number": 41}], 10, "41.10"),
    ],
)
def test_build_number_follows_the_latest_release_run(runs, attempt, expected):
    assert testflight_build.build_number(runs=runs, tag="v1.9.0", attempt=attempt) == expected


def test_build_number_fails_without_a_release_run():
    with pytest.raises(testflight_build.NoReleaseRunError, match=r"v1\.9\.0"):
        testflight_build.build_number(runs=[], tag="v1.9.0", attempt=9)
