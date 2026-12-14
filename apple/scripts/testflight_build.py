#!/usr/bin/env python3
"""Choose the build number for a TestFlight upload made from a Mac.

Usage: gh run list --workflow release.yml --branch TAG --json number | testflight_build.py TAG ATTEMPT

The release workflow numbers its builds `<run number>.<run attempt>`. App Store Connect refuses
a build number it has seen, and a Mac build whose number is not higher than every earlier one.
A build from the tag's latest Release run with an attempt that CI never reaches sits above
every CI build of this release and below the first build of the next one.
"""

from __future__ import annotations

import argparse
import json
import sys

# Higher than any attempt a re-run of the release workflow reaches
DEFAULT_ATTEMPT = 9


class NoReleaseRunError(Exception):
    """Raised when the tag has no Release workflow run to number the build after."""


def build_number(runs: list[dict[str, object]], tag: str, attempt: int) -> str:
    """Number a Mac upload of a tag after the tag's latest Release workflow run.

    Args:
        runs: Release workflow runs for the tag, as `gh run list --json number` prints them.
        tag: The version tag, for the error message.
        attempt: The attempt part of the build number.

    Returns:
        str: The build number, `<latest run number>.<attempt>`.

    Raises:
        NoReleaseRunError: If `runs` holds no run.
    """
    numbers: list[int] = [number for run in runs if isinstance(number := run.get("number"), int)]
    if not numbers:
        msg = f"no Release workflow run for {tag}; push the tag or run the Release workflow from it first"
        raise NoReleaseRunError(msg)
    return f"{max(numbers)}.{attempt}"


def main(argv: list[str] | None = None) -> int:
    """Print the build number for the runs that `gh run list` writes to stdin.

    Args:
        argv: Command-line arguments without the program name. Defaults to sys.argv.

    Returns:
        int: The exit status.
    """
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("tag")
    parser.add_argument("attempt", type=int, nargs="?", default=DEFAULT_ATTEMPT)
    args = parser.parse_args(argv)
    try:
        print(build_number(runs=json.load(sys.stdin), tag=args.tag, attempt=args.attempt))
    except NoReleaseRunError as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
