"""Decide whether a version release builds the Apple app and uploads it to TestFlight.

Usage: apple_release.py BASE TAG

Prints `true` when a file under apple/ that ships in the app, or that controls how the
release is archived, changed between BASE and TAG, and `false` otherwise. Every bump
rewrites the version file, so without this every web or API release would upload an Apple
build that matches the last one.
"""

import subprocess
import sys
from collections.abc import Iterable
from pathlib import PurePosixPath

# Globs over changed paths, applied in order like a workflow's `paths` filter: the last one
# that matches decides, and `!` marks a path that never reaches the app. Anything under apple/
# that no exclusion names builds, so a new target or folder ships unless excluded on purpose.
# The release scripts come back in last, and the justfile that holds the archive and upload
# recipes is never excluded: nothing on main runs a signed archive, so a change to them must
# run at the release that carries it.
APPLE_RELEASE_GLOBS = (
    "apple/**",
    "!apple/Config/Version.xcconfig",
    "!apple/**/*.md",
    "!apple/CrosstuneKit/Tests/**",
    "!apple/CrosstuneMarketingUITests/**",
    "!apple/Marketing/**",
    "!apple/Marketing.xctestplan",
    "!apple/Crosstune.xcodeproj/xcshareddata/xcschemes/Marketing.xcscheme",
    "!apple/Tools/**",
    "!apple/scripts/**",
    "!apple/.swift-format",
    "!apple/CrosstuneKit/.periphery.yml",
    "!apple/.env.example",
    "!apple/Config/Secrets.xcconfig.example",
    "apple/scripts/archive.sh",
    "apple/scripts/xcodebuild.sh",
    "apple/scripts/scrub-env.sh",
    "apple/scripts/source_packages.py",
    "apple/scripts/acknowledgements.py",
)


def _ships_in_release(path: str) -> bool:
    posix = PurePosixPath(path)
    ships = False
    for glob in APPLE_RELEASE_GLOBS:
        if posix.full_match(glob.removeprefix("!")):
            ships = not glob.startswith("!")
    return ships


def needs_apple_build(changed_paths: Iterable[str]) -> bool:
    """Decide whether a release with these changes uploads a new Apple build.

    Args:
        changed_paths: Repository-relative paths that changed since production.

    Returns:
        bool: True when any path ships in the app or controls how its release is archived.
    """
    return any(_ships_in_release(path) for path in changed_paths)


def _git(*args: str) -> str:
    result = subprocess.run(["git", *args], capture_output=True, text=True, check=False)
    if result.returncode != 0:
        msg = f"git {' '.join(args)} failed with exit code {result.returncode}: {result.stderr.strip()}"
        raise RuntimeError(msg)
    return result.stdout


def main(argv: list[str]) -> int:
    """Print `true` or `false` for the release workflow's Apple jobs.

    Args:
        argv: The commit production points at, then the version tag being released.

    Returns:
        int: The exit status: 0 on success, 2 on a usage error.
    """
    match argv:
        case [base, tag]:
            pass
        case _:
            print("usage: apple_release.py <base> <tag>", file=sys.stderr)
            return 2
    # Rename detection lists only a renamed file's new path, so a file moved out of the app
    # would not count.
    changed = _git("diff", "--name-only", "--no-renames", base, tag).splitlines()
    build = needs_apple_build(changed)
    print(f"Apple app changed between {base} and {tag}: {build}", file=sys.stderr)
    print("true" if build else "false")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
