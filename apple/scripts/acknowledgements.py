#!/usr/bin/env python3
"""List the open source packages in the shipped app, each with its license, for the app to show.

Usage: acknowledgements.py write | check

`write` starts at the products of CrosstuneKit, which the app, its widgets, and its share
extension link, and follows the dependencies that each package's manifest declares. A test
target, a macro, a build plugin, and a dependency for another platform are left out. The list
is a JSON resource of CrosstuneUI. A library inside a package is shown with that package, and a
license file there that no table below names stops the run.

`check` compares the list with the versions in `Package.resolved`. Where the package sources
are already on this computer, it also makes the list again and compares every name and license
text. It never fetches a package, so it runs offline and in CI.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING, Any, TypedDict

import source_packages

if TYPE_CHECKING:
    from collections.abc import Callable, Generator

    # A package's folder to what `swift package dump-package` prints for it
    ManifestReader = Callable[[Path], dict[str, Any]]

RESOURCE = Path("CrosstuneKit/Sources/CrosstuneUI/Resources/Acknowledgements.json")
KIT = "CrosstuneKit"
SHIPPED_PLATFORMS = {"ios", "macos"}
# Targets that run while the app builds and are not part of it
BUILD_TOOL_TYPES = {"macro", "plugin"}
LICENSE_FILE = re.compile(r"(licen[cs]e|copying)([-_.].*)?", re.IGNORECASE)
NOTICE_FILE = re.compile(r"(third[-_]?party[-_]?)?notices?([-_.].*)?", re.IGNORECASE)
# Wider than the two above, since a library inside a package names its files in its own way
INNER_LICENSE_FILE = re.compile(r".*(licen[cs]e|copying|copyright|notice|patents).*", re.IGNORECASE)
SOURCE_SUFFIXES = {".c", ".cpp", ".h", ".hpp", ".js", ".m", ".mm", ".py", ".sh", ".swift"}
# What a line of a comment starts and ends with in C, Swift, and XML
COMMENT_START = re.compile(r"\s*(/\*+|\*(?!/)|//+|<!--)? ?")
COMMENT_END = re.compile(r"\s*(\*/|-->)?\s*$")
# Words of a package identity that a capital first letter alone would spell wrong
SPELLINGS = {"cmark": "cmark", "http": "HTTP", "openapi": "OpenAPI", "urlsession": "URLSession"}


@dataclass(frozen=True)
class Pin:
    """One package in `Package.resolved`."""

    identity: str
    version: str
    folder: str


@dataclass(frozen=True)
class Dependency:
    """What one target links: a target of its own package, or a product of another."""

    name: str
    package: str | None
    platforms: frozenset[str]
    needs_trait: bool


@dataclass(frozen=True)
class Target:
    """One target of a package."""

    type: str
    dependencies: tuple[Dependency, ...]


@dataclass(frozen=True)
class Manifest:
    """The parts of a package's manifest that say what its products link."""

    name: str
    products: dict[str, list[str]]
    targets: dict[str, Target]


@dataclass(frozen=True)
class FileHeader:
    """The notice of a library in a package that has no license file, only a source file's comment.

    `package_version` is the version whose sources were read to find it. No search finds such a
    library, so another version needs another look.
    """

    library: str
    package_version: str
    file: str
    first: str
    last: str


# Each license file of a library inside a package, by package identity, to the library's name
INNER_LICENSES: dict[str, dict[str, str]] = {
    "posthog-ios": {
        "vendor/libwebp/COPYING": "libwebp",
        "vendor/libwebp/PATENTS": "libwebp",
        "vendor/PHPLCrashReporter/LICENSE": "PHPLCrashReporter",
    },
}
# Each license file, or folder of them, that belongs to nothing in the app, to the reason
NOT_IN_APP: dict[str, dict[str, str]] = {
    "grdb.swift": {"SQLiteCustom/": "the app uses the system's SQLite"},
    "posthog-ios": {"PostHogExampleAutocapture/": "an example app"},
    "sentry-cocoa": {"distribution/apple-binaries/LICENSE.md": "a copy of the package's license"},
}
FILE_HEADERS: dict[str, tuple[FileHeader, ...]] = {
    "grdb.swift": (
        FileHeader(
            library="Swift",
            package_version="7.12.1",
            file="GRDB/Core/Cursor.swift",
            first="Parts of this file are derived from the Swift.org",
            last="See https://swift.org/LICENSE.txt",
        ),
        FileHeader(
            library="Swift",
            package_version="7.12.1",
            file="GRDB/Record/EncodableRecord.swift",
            first="This function is part of the Swift.org",
            last="See https://swift.org/CONTRIBUTORS.txt",
        ),
    ),
    "phonenumberkit": (
        # The app holds this data as JSON, which has no room for the notice.
        FileHeader(
            library="libphonenumber",
            package_version="5.0.15",
            file="Sources/PhoneNumberKit/Resources/Original/PhoneNumberMetadata.xml",
            first="Copyright (C) 2009 The Libphonenumber Authors",
            last="limitations under the License.",
        ),
    ),
    "posthog-ios": (
        # The license of PHPLCrashReporter quotes older terms than the copy it holds.
        FileHeader(
            library="protobuf-c",
            package_version="4.5.1",
            file="vendor/PHPLCrashReporter/Source/protobuf-c.c",
            first="Copyright (c) 2008-2015, Dave Benson",
            last="OF THIS SOFTWARE, EVEN IF ADVISED",
        ),
        FileHeader(
            library="Datadog",
            package_version="4.5.1",
            file="PostHog/Replay/MethodSwizzler.swift",
            first="Unless explicitly stated otherwise all files",
            last="Copyright 2019-Present Datadog",
        ),
    ),
    "sentry-cocoa": (
        FileHeader(
            library="LLVM",
            package_version="9.36.1",
            file="Sources/Sentry/include/SentryThreadState.hpp",
            first="Part of the LLVM Project",
            last="SPDX-License-Identifier",
        ),
    ),
}


class PinnedPackage(TypedDict):
    """A package that is resolved but not in the app."""

    identity: str
    version: str


class Acknowledgement(PinnedPackage, total=False):
    """A package in the app, with the texts it asks an app to show."""

    name: str
    license: str
    notice: str


class Document(TypedDict):
    """The whole resource file."""

    packages: list[Acknowledgement]
    notShipped: list[PinnedPackage]


def display_name(*, manifest_name: str, identity: str) -> str:
    """Name a package as people write it.

    Args:
        manifest_name: The name in the package's manifest, which some packages write as a slug.
        identity: The package's identity in `Package.resolved`.

    Returns:
        str: The manifest's name when it has a capital first letter, else the identity's words.
    """
    if manifest_name[0].isupper():
        return manifest_name
    return " ".join(SPELLINGS.get(word, word.capitalize()) for word in identity.split("-"))


def read_pins(apple: Path) -> list[Pin]:
    """Read every package version that `Package.resolved` pins."""
    resolved = json.loads((apple / source_packages.RESOLVED).read_text(encoding="utf-8"))
    return [
        Pin(
            identity=pin["identity"],
            # A pin on a branch or a commit has no version.
            version=pin["state"].get("version") or pin["state"]["revision"],
            folder=pin["location"].rstrip("/").rsplit(sep="/", maxsplit=1)[-1].removesuffix(".git"),
        )
        for pin in resolved["pins"]
    ]


def dump_manifest(package: Path) -> dict[str, Any]:
    """Read a package's manifest with SwiftPM."""
    # SwiftPM writes a build folder even here, and the package sources are shared by checkouts.
    with tempfile.TemporaryDirectory() as scratch:
        output = subprocess.run(
            [
                str(source_packages.APPLE / "scripts/scrub-env.sh"),
                "swift",
                "package",
                "--package-path",
                str(package),
                "--scratch-path",
                scratch,
                "dump-package",
            ],
            check=True,
            stdout=subprocess.PIPE,
            text=True,
        ).stdout
    return json.loads(output)


def _parse_dependency(entry: dict[str, list[Any]]) -> Dependency:
    """Read one of a target's dependencies: `byName`, `target`, or `product`."""
    ((kind, values),) = entry.items()
    condition = values[-1] or {}
    return Dependency(
        name=values[0],
        package=values[1].lower() if kind == "product" and values[1] else None,
        platforms=frozenset(condition.get("platformNames") or ()),
        needs_trait=bool(condition.get("traits")),
    )


def parse_manifest(dump: dict[str, Any]) -> Manifest:
    """Read what `swift package dump-package` prints."""
    return Manifest(
        name=dump["name"],
        products={product["name"]: product["targets"] for product in dump["products"]},
        targets={
            target["name"]: Target(
                type=target["type"],
                dependencies=tuple(_parse_dependency(entry) for entry in target["dependencies"]),
            )
            for target in dump["targets"]
        },
    )


def shipped(*, kit: Manifest, packages: dict[str, Manifest]) -> set[str]:
    """Find the packages that the products of the app's own package link.

    Args:
        kit: The app's own package.
        packages: Every resolved package, by identity.

    Returns:
        set[str]: The identity of each package that is in the app.

    Raises:
        ValueError: If a linked product is in no resolved package.
    """
    manifests = {KIT: kit, **packages}
    pending = [(KIT, target) for targets in kit.products.values() for target in targets]
    visited: set[tuple[str, str]] = set()
    while pending:
        owner, name = pending.pop()
        target = manifests[owner].targets[name]
        if (owner, name) in visited or target.type in BUILD_TOOL_TYPES:
            continue
        visited.add((owner, name))
        for dependency in target.dependencies:
            if dependency.platforms and not dependency.platforms & SHIPPED_PLATFORMS:
                continue
            if dependency.package is None and dependency.name in manifests[owner].targets:
                pending.append((owner, dependency.name))
                continue
            source = dependency.package or next(
                (key for key, value in packages.items() if dependency.name in value.products), None
            )
            if source in packages and dependency.name in packages[source].products:
                pending += [(source, item) for item in packages[source].products[dependency.name]]
            # SwiftPM does not resolve a package that only a disabled trait needs.
            elif not dependency.needs_trait:
                msg = (
                    f"{owner} target {name} links {dependency.name} from "
                    f"{source or 'an unnamed package'}: expected a product of a package in "
                    f"{source_packages.RESOLVED}"
                )
                raise ValueError(msg)
    return {owner for owner, _ in visited if owner != KIT}


def _read_texts(*, package: Path, pattern: re.Pattern[str]) -> str:
    """Join the files at a package's root whose names match, a blank line between two."""
    files = sorted(
        path for path in package.iterdir() if path.is_file() and pattern.fullmatch(path.name)
    )
    return "\n".join(path.read_text(encoding="utf-8") for path in files)


def _find_inner_licenses(package: Path) -> list[str]:
    """Find the license files in a package's folders, as paths from its root.

    The whole package is searched, not only the folders of its shipped targets, since a
    library's license can be in a folder above its sources.
    """
    files = (
        path.relative_to(package)
        for path in package.rglob("*")
        if INNER_LICENSE_FILE.fullmatch(path.name)
        and path.suffix.lower() not in SOURCE_SUFFIXES
        and path.is_file()
    )
    return sorted(
        file.as_posix()
        for file in files
        if len(file.parts) > 1 and not any(part.startswith(".") for part in file.parts)
    )


def _check_inner_licenses(*, pin: Pin, package: Path) -> None:
    """Fail when a license file inside a package is not listed, or a listed one is gone."""
    found = _find_inner_licenses(package)
    listed = [*INNER_LICENSES.get(pin.identity, {}), *NOT_IN_APP.get(pin.identity, {})]

    def covers(entry: str, file: str) -> bool:
        return file.startswith(entry) if entry.endswith("/") else file == entry

    differences = [
        f"{pin.identity} {pin.version}: {file} is not listed; add it to INNER_LICENSES to show "
        "it, or to NOT_IN_APP with a reason"
        for file in found
        if not any(covers(entry, file) for entry in listed)
    ] + [
        f"{pin.identity} {pin.version}: {entry} is listed and has no license file"
        for entry in listed
        if not any(covers(entry, file) for file in found)
    ]
    if differences:
        raise ValueError("\n".join(differences))


def _read_header(*, pin: Pin, header: FileHeader, package: Path) -> str:
    """Read a library's notice out of a source file's comment, without the comment marks."""
    if header.package_version != pin.version:
        msg = (
            f"{pin.identity} {pin.version}: the notice of {header.library} was read at "
            f"{header.package_version}; look for copyright lines in the new sources, then "
            "update FILE_HEADERS"
        )
        raise ValueError(msg)
    lines = (package / header.file).read_text(encoding="utf-8").splitlines()
    start = next((index for index, line in enumerate(lines) if header.first in line), None)
    end = next(
        (
            index
            for index, line in enumerate(lines)
            if header.last in line and index >= (start or 0)
        ),
        None,
    )
    if start is None or end is None:
        msg = (
            f"{pin.identity} {pin.version}: expected {header.file} to hold a comment from "
            f"{header.first!r} to {header.last!r}"
        )
        raise ValueError(msg)
    return "".join(
        COMMENT_END.sub("", COMMENT_START.sub("", line, count=1), count=1) + "\n"
        for line in lines[start : end + 1]
    )


def _read_inner_libraries(*, pin: Pin, package: Path) -> list[str]:
    """Read the texts of the libraries inside a package, each library's name before its own."""
    _check_inner_licenses(pin=pin, package=package)
    texts: dict[str, list[str]] = {}
    for file, library in INNER_LICENSES.get(pin.identity, {}).items():
        texts.setdefault(library, []).append((package / file).read_text(encoding="utf-8"))
    for header in FILE_HEADERS.get(pin.identity, ()):
        text = _read_header(pin=pin, header=header, package=package)
        texts.setdefault(header.library, []).append(text)
    return ["\n".join([f"{library}\n", *parts]) for library, parts in texts.items()]


def _acknowledge(*, pin: Pin, manifest: Manifest, package: Path) -> Acknowledgement:
    """Build a shipped package's entry, or fail when it has no license text."""
    with _naming(f"{pin.identity} {pin.version}"):
        license_text = _read_texts(package=package, pattern=LICENSE_FILE)
        notices = [
            _read_texts(package=package, pattern=NOTICE_FILE),
            *_read_inner_libraries(pin=pin, package=package),
        ]
    if not license_text.strip():
        msg = f"{pin.identity} {pin.version}: expected a license file with text in {package}"
        raise ValueError(msg)
    entry: Acknowledgement = {
        "identity": pin.identity,
        "name": display_name(manifest_name=manifest.name, identity=pin.identity),
        "version": pin.version,
        "license": license_text,
    }
    if notice := "\n".join(text for text in notices if text):
        entry["notice"] = notice
    return entry


@contextmanager
def _naming(package: str) -> Generator[None]:
    """Name the package in the error when one of its files, or the tool that reads it, fails."""
    try:
        yield
    except (subprocess.CalledProcessError, FileNotFoundError) as error:
        msg = f"{package}: {error}"
        raise ValueError(msg) from error


def _read_manifest(*, identity: str, folder: Path, read_manifest: ManifestReader) -> Manifest:
    """Read a package's manifest, or fail with the package's name."""
    with _naming(f"{identity}: could not read the manifest"):
        return parse_manifest(read_manifest(folder))


def render(*, apple: Path, packages: Path, read_manifest: ManifestReader = dump_manifest) -> str:
    """Make the resource file's text from the package sources.

    Args:
        apple: The checkout's Apple module.
        packages: The folder that holds the resolved packages.
        read_manifest: Reads the manifest of the package in a folder.

    Returns:
        str: The JSON text.
    """
    pins = sorted(read_pins(apple), key=lambda pin: pin.identity)
    folders = {pin.identity: packages / "checkouts" / pin.folder for pin in pins}
    with ThreadPoolExecutor() as pool:
        kit, *others = pool.map(
            lambda item: _read_manifest(
                identity=item[0], folder=item[1], read_manifest=read_manifest
            ),
            [(KIT, apple / KIT), *folders.items()],
        )
    manifests = dict(zip(folders, others, strict=True))
    in_app = shipped(kit=kit, packages=manifests)
    entries = [
        _acknowledge(pin=pin, manifest=manifests[pin.identity], package=folders[pin.identity])
        for pin in pins
        if pin.identity in in_app
    ]
    document: Document = {
        "packages": sorted(entries, key=lambda entry: entry["name"].casefold()),
        "notShipped": [
            {"identity": pin.identity, "version": pin.version}
            for pin in pins
            if pin.identity not in in_app
        ],
    }
    return json.dumps(document, ensure_ascii=False, indent=2) + "\n"


def write(*, apple: Path, packages: Path, read_manifest: ManifestReader = dump_manifest) -> None:
    """Write the resource file. Takes the same arguments as `render`."""
    path = apple / RESOURCE
    text = render(apple=apple, packages=packages, read_manifest=read_manifest)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def problems(
    *, apple: Path, cache: Path, read_manifest: ManifestReader = dump_manifest
) -> list[str]:
    """Say how the committed list differs from the packages the app is built with.

    Args:
        apple: The checkout's Apple module.
        cache: The folder that holds every checkout's package folder.
        read_manifest: Reads the manifest of the package in a folder.

    Returns:
        list[str]: One message per difference, empty when the list is right.
    """
    path = apple / RESOURCE
    if not path.is_file():
        return [f"{RESOURCE} is missing"]
    text = path.read_text(encoding="utf-8")
    document: Document = json.loads(text)
    listed = {
        entry["identity"]: entry["version"]
        for entry in [*document["packages"], *document["notShipped"]]
    }
    pinned = {pin.identity: pin.version for pin in read_pins(apple)}
    found: list[str] = []
    for identity in sorted(listed.keys() | pinned.keys()):
        if identity not in listed:
            found.append(f"{identity} {pinned[identity]} is not in the list")
        elif identity not in pinned:
            found.append(f"{identity} is in the list and not in Package.resolved")
        elif listed[identity] != pinned[identity]:
            found.append(
                f"{identity} is {listed[identity]} in the list and {pinned[identity]} in "
                "Package.resolved"
            )
    packages = source_packages.folder(cache=cache, apple=apple)
    if (
        not found
        and (packages / source_packages.COMPLETE).is_file()
        and render(apple=apple, packages=packages, read_manifest=read_manifest) != text
    ):
        found.append("the packages' names or license texts differ from the list")
    return found


def main(argv: list[str] | None = None) -> int:
    """Run the subcommand the arguments name.

    Args:
        argv: The arguments, without the program name. Defaults to the process arguments.

    Returns:
        int: The exit status.
    """
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("write", help="make the list from the resolved packages")
    commands.add_parser("check", help="fail when the committed list is out of date")
    arguments = parser.parse_args(argv)
    apple = source_packages.APPLE
    try:
        if arguments.command == "write":
            packages = source_packages.resolve(cache=source_packages.CACHE, apple=apple)
            write(apple=apple, packages=packages)
            return 0
        found = problems(apple=apple, cache=source_packages.CACHE)
    # The last two come from the fetch of the packages, which names what failed.
    except (ValueError, subprocess.CalledProcessError, FileNotFoundError) as error:
        print(error, file=sys.stderr)
        return 1
    for problem in found:
        print(problem, file=sys.stderr)
    if found:
        print("the acknowledgements are out of date; run just acknowledgements", file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
