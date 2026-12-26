"""Stop a release when one of its Apple jobs failed.

Usage: gh api .../actions/runs/RUN/attempts/ATTEMPT/jobs --jq '.jobs[]' | apple_job_failures.py

Reads the run's jobs, one JSON object per line. Exits 1 and names each Apple job that failed,
timed out, or was cancelled after it started. A job that never got a macOS runner says nothing
about the app, so it prints a warning and does not stop the release.
"""

import json
import sys
from collections.abc import Iterable
from dataclasses import dataclass

# The start of every Apple job's name in the Release workflow: the called workflow's jobs, and
# the release builds.
APPLE_JOB_PREFIXES = ("Apple / ", "Archive the Apple app")


@dataclass(frozen=True)
class Job:
    """One job of a workflow run, as GitHub's API reports it."""

    name: str
    conclusion: str | None
    runner_name: str | None

    @property
    def never_started(self) -> bool:
        """Tell a job that waited for a runner in vain from one cancelled while it ran."""
        return self.conclusion == "cancelled" and not self.runner_name

    @property
    def failed(self) -> bool:
        """Hold the release for any result that is not known to be harmless."""
        return self.conclusion not in ("success", "skipped") and not self.never_started


def parse_jobs(lines: Iterable[str]) -> list[Job]:
    """Read the jobs from GitHub's API output, one JSON object per line."""
    records = (json.loads(line) for line in lines if line.strip())
    return [Job(job["name"], job["conclusion"], job["runner_name"]) for job in records]


def main(lines: Iterable[str]) -> int:
    """Report the Apple jobs and return the exit code for the release."""
    jobs = parse_jobs(lines)
    for prefix in APPLE_JOB_PREFIXES:
        # An empty or renamed list must not pass for a list with no failures.
        if not any(job.name.startswith(prefix) for job in jobs):
            print(f"::error::expected a job named '{prefix}...', found none in {len(jobs)} jobs")
            return 1
    apple = [job for job in jobs if job.name.startswith(APPLE_JOB_PREFIXES)]
    for job in apple:
        if job.never_started:
            print(f"::warning::{job.name} never got a runner; the release goes on without it")
    failed = [job for job in apple if job.failed]
    for job in failed:
        print(f"::error::{job.name} ended as {job.conclusion}, expected success")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.stdin))
