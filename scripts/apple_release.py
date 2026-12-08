"""Decide whether a version release builds the Apple app and uploads it to TestFlight.

Usage: apple_release.py TAG

Prints `true` when a file under apple/ that ships in the app, or that controls how the
release is archived, changed since the previous version tag, and `false` otherwise. Every
bump rewrites the version file, so without this every web or API release would upload an
Apple build that matches the last one.
"""

import subprocess
import sys
from collections.abc import Iterable
from pathlib import PurePosixPath

USAGE = "usage: apple_release.py <tag>"

# Paths under apple/ that never reach the app. Anything not listed builds, so a new
# target or folder ships unless it is added here on purpose. The release scripts,
# export options, and app scheme stay out of this list: nothing on main runs a signed
# archive, so a change to them must run at the release that carries it.
DEVELOPER_ONLY = (
    "apple/Config/Version.xcconfig",
    "apple/**/*.md",
    "apple/CrosstuneKit/Tests/**",
    "apple/CrosstuneMarketingUITests/**",
    "apple/Marketing/**",
    "apple/Marketing.xctestplan",
    "apple/Crosstune.xcodeproj/xcshareddata/xcschemes/Marketing.xcscheme",
    "apple/Tools/**",
    "apple/justfile",
    "apple/.swift-format",
    "apple/CrosstuneKit/.periphery.yml",
    "apple/.env.example",
    "apple/Config/Secrets.xcconfig.example",
)
DEVELOPER_SCRIPTS = "apple/scripts/**"
RELEASE_SCRIPTS = (
    "apple/scripts/archive.sh",
    "apple/scripts/xcodebuild.sh",
    "apple/scripts/scrub-env.sh",
    "apple/scripts/source_packages.py",
)


def _ships_in_release(path: str) -> bool:
    if not path.startswith("apple/"):
        return False
    if path in RELEASE_SCRIPTS:
        return True
    posix = PurePosixPath(path)
    if posix.full_match(DEVELOPER_SCRIPTS):
        return False
    return not any(posix.full_match(pattern) for pattern in DEVELOPER_ONLY)


def needs_apple_build(changed_paths: Iterable[str]) -> bool:
    """Decide whether a release with these changes uploads a new Apple build.

    Args:
        changed_paths: Repository-relative paths that changed since the previous release.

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


def _previous_version_tag(tag: str) -> str | None:
    earlier = _git("tag", "--merged", f"{tag}^", "--list", "v*", "--sort=-v:refname").split()
    return earlier[0] if earlier else None


def main(argv: list[str]) -> int:
    """Print `true` or `false` for the release workflow's Apple jobs.

    Args:
        argv: The version tag being released, as the only argument.

    Returns:
        int: The exit status: 0 on success, 2 on a usage error.
    """
    if len(argv) != 1:
        print(USAGE, file=sys.stderr)
        return 2
    tag = argv[0]
    previous = _previous_version_tag(tag)
    if previous is None:
        print(f"no version tag before {tag}: building the Apple app", file=sys.stderr)
        print("true")
        return 0
    changed = _git("diff", "--name-only", previous, tag).splitlines()
    build = needs_apple_build(changed)
    print(f"Apple app changed since {previous}: {build}", file=sys.stderr)
    print("true" if build else "false")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
