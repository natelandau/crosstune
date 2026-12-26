"""Tests for which Apple job results stop a release."""

import json
from pathlib import Path

import pytest
import yaml

from apple_job_failures import APPLE_JOB_PREFIXES, main

ROOT = Path(__file__).resolve().parents[2]
RUNNER = "GitHub Actions 1"


def lines(archive: tuple[str | None, str | None], *others: tuple[str, str, str]) -> list[str]:
    jobs = [
        ("Apple / Apple lint and tests", "success", RUNNER),
        ("Archive the Apple app (macos)", "success", RUNNER),
        ("Archive the Apple app (ios)", *archive),
        *others,
    ]
    return [json.dumps({"name": n, "conclusion": c, "runner_name": r}) for n, c, r in jobs]


@pytest.mark.parametrize(
    ("conclusion", "runner", "expected"),
    [
        ("success", RUNNER, 0),
        ("skipped", None, 0),
        # GitHub reports a runner that never came as an empty name or as none.
        ("cancelled", "", 0),
        ("cancelled", None, 0),
        ("cancelled", RUNNER, 1),
        ("failure", RUNNER, 1),
        ("timed_out", RUNNER, 1),
        (None, RUNNER, 1),
    ],
)
def test_apple_result_decides_the_release(conclusion, runner, expected):
    assert main(lines((conclusion, runner))) == expected


def test_other_jobs_do_not_count():
    assert main(lines(("success", RUNNER), ("Web / Web test", "failure", RUNNER))) == 0


@pytest.mark.parametrize("prefix", APPLE_JOB_PREFIXES)
def test_a_list_without_the_apple_jobs_stops_the_release(prefix):
    assert main([line for line in lines(("success", RUNNER)) if prefix not in line]) == 1


def test_prefixes_match_the_release_workflow():
    jobs = yaml.safe_load((ROOT / ".github/workflows/release.yml").read_text())["jobs"]
    called, archive = APPLE_JOB_PREFIXES
    assert called == f"{jobs['apple']['name']} / "
    assert jobs["archive"]["name"].startswith(archive)
