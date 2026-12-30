"""Which client build is calling, and whether it is below the supported floor."""

import re
from collections.abc import Mapping
from dataclasses import dataclass
from typing import Annotated

from fastapi import Header, HTTPException

from crosstune.reportable import reportable

CLIENT_VERSION_HEADER = "X-Client-Version"
CLIENT_PLATFORM_HEADER = "X-Client-Platform"
APPLE_PLATFORMS: frozenset[str] = frozenset({"macos", "ios"})
KNOWN_PLATFORMS: frozenset[str] = APPLE_PLATFORMS | {"web"}

type Version = tuple[int, int, int]

# ASCII digits only: `\d` would also accept digits from other scripts. Nine digits a part
# keeps `int()` cheap and the text within the `client_versions` column.
_VERSION = re.compile(r"[0-9]{1,9}(\.[0-9]{1,9}){0,2}")


@reportable
@dataclass(frozen=True)
class ClientVersion:
    """A client's platform and version."""

    platform: str
    version: Version

    @property
    def text(self) -> str:
        """The version as `major.minor.patch`, so equal versions always record the same text."""
        return format_version(self.version)


def parse_version(text: str | None) -> Version | None:
    """Parse one to three dot-separated integers, padded with zeros.

    Args:
        text: The version string, such as `1.10` or `2.0.1`.

    Returns:
        The `(major, minor, patch)` tuple, or None when the text is not a version.
    """
    if text is None or not _VERSION.fullmatch(text):
        return None
    major, minor, patch = [*map(int, text.split(".")), 0, 0][:3]
    return (major, minor, patch)


def format_version(version: Version) -> str:
    """Write a version as `major.minor.patch`, the one text form every equal version shares."""
    return ".".join(map(str, version))


def client_version(headers: Mapping[str, str]) -> ClientVersion | None:
    """Read the calling client from the request headers.

    Args:
        headers: The request headers.

    Returns:
        The client, or None unless it names a known platform and a version that parses.
    """
    platform = headers.get(CLIENT_PLATFORM_HEADER)
    text = headers.get(CLIENT_VERSION_HEADER, "")
    version = parse_version(text)
    if platform not in KNOWN_PLATFORMS or version is None:
        return None
    return ClientVersion(platform=platform, version=version)


def is_apple_below(client: ClientVersion | None, version: Version) -> bool:
    """Whether the caller is an Apple build older than a given release.

    Call it to treat Apple builds from before a behavior change the way they expect.

    Args:
        client: The calling client, if it identified itself.
        version: The first Apple release with the behavior.

    Returns:
        True only for an Apple client whose version is below `version`.
    """
    return client is not None and client.platform in APPLE_PLATFORMS and client.version < version


def is_blocked(client: ClientVersion | None, apple_min: Version | None) -> bool:
    """Whether an Apple client is below the minimum supported version.

    Args:
        client: The calling client, if it identified itself.
        apple_min: The Apple floor, or None when no floor is set.

    Returns:
        True only for an Apple client whose version is below the floor.
    """
    return apple_min is not None and is_apple_below(client, apple_min)


def require_apple_platform(
    platform: Annotated[str | None, Header(alias=CLIENT_PLATFORM_HEADER)] = None,
) -> None:
    """Hide a route that exists for the Apple app alone from every other caller.

    Raises:
        HTTPException: 404, when the request does not name an Apple platform.
    """
    # An HTTPException, since `errors` imports this module by way of `error_reports`.
    if platform not in APPLE_PLATFORMS:
        raise HTTPException(404, "Not found")
