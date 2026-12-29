"""Tests for the list of open source packages the app acknowledges."""

import json
import subprocess
from pathlib import Path

import pytest

import acknowledgements
import source_packages

IOS_AND_MAC: dict[str, object] = {"platformNames": ["ios", "macos"]}


def target(name: str, *dependencies: dict[str, object], kind: str = "regular") -> dict[str, object]:
    return {"name": name, "type": kind, "dependencies": list(dependencies)}


def product(name: str, package: str, condition: dict[str, object] | None = None):
    return {"product": [name, package, None, condition]}


def by_name(name: str):
    return {"byName": [name, None]}


def manifest(name: str, *targets: dict[str, object], products: dict[str, list[str]] | None = None):
    """Build a manifest as `swift package dump-package` prints it, one product for each target."""
    names = products or {str(entry["name"]): [str(entry["name"])] for entry in targets}
    return {
        "name": name,
        "products": [{"name": key, "targets": value} for key, value in names.items()],
        "targets": list(targets),
    }


class Checkout:
    """An Apple module and its package folder, with the manifests the tool reads."""

    def __init__(self, root: Path) -> None:
        self.apple = root / "apple"
        self.cache = root / "cache"
        self.manifests: dict[str, dict[str, object]] = {}
        self.pins: list[dict[str, object]] = []
        (self.apple / "CrosstuneKit").mkdir(parents=True)
        self.app(target("App"))

    def app(self, *targets: dict[str, object]) -> None:
        self.manifests["CrosstuneKit"] = manifest(
            "CrosstuneKit", *targets, products={"App": ["App"]}
        )

    def pin(self, name: str, version: str = "1.0.0") -> None:
        self.pins = [entry for entry in self.pins if entry["identity"] != name.lower()]
        self.pins.append(
            {
                "identity": name.lower(),
                "location": f"https://example.com/{name}.git",
                "state": {"revision": "abc", "version": version},
            }
        )
        path = self.apple / source_packages.RESOLVED
        path.write_text(json.dumps({"pins": self.pins, "version": 3}))

    @property
    def packages(self) -> Path:
        return source_packages.folder(cache=self.cache, apple=self.apple)

    def fetch(self, files: dict[str, dict[str, str]]) -> None:
        """Fill the package folder, each package with its files by path."""
        for name, contents in files.items():
            root = self.packages / "checkouts" / name
            root.mkdir(parents=True, exist_ok=True)
            for file, text in contents.items():
                path = root / file
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
        (self.packages / source_packages.COMPLETE).touch()

    def read_manifest(self, package: Path) -> dict[str, object]:
        return self.manifests[package.name]

    def write(self) -> dict[str, list[dict[str, str]]]:
        acknowledgements.write(
            apple=self.apple, packages=self.packages, read_manifest=self.read_manifest
        )
        return json.loads((self.apple / acknowledgements.RESOURCE).read_text())

    def check(self) -> list[str]:
        return acknowledgements.problems(
            apple=self.apple, cache=self.cache, read_manifest=self.read_manifest
        )


@pytest.fixture
def checkout(tmp_path) -> Checkout:
    return Checkout(tmp_path)


@pytest.fixture
def written(checkout) -> Checkout:
    """A checkout whose one package is in the committed list."""
    checkout.app(target("App", product("Audio", "audio")))
    checkout.manifests["audio"] = manifest("Audio", target("Audio"))
    checkout.pin("audio")
    checkout.fetch({"audio": {"LICENSE": "MIT\n"}})
    checkout.write()
    return checkout


@pytest.mark.parametrize(
    ("files", "license_text", "notice"),
    [
        ({"LICENSE": "MIT\n"}, "MIT\n", None),
        ({"LICENSE.md": "MIT\n", "README.md": "Read me"}, "MIT\n", None),
        ({"COPYING": "BSD\n"}, "BSD\n", None),
        ({"LICENSE.txt": "Apache\n", "NOTICE.txt": "Uses NIO\n"}, "Apache\n", "Uses NIO\n"),
        (
            {"LICENSE.md": "MIT\n", "THIRD_PARTY_NOTICES.md": "Has KSCrash\n"},
            "MIT\n",
            "Has KSCrash\n",
        ),
        ({"LICENSE": "MIT\n", "LICENSE-APACHE": "Apache\n"}, "MIT\n\nApache\n", None),
        ({"LICENSE": "MIT\n", ".license_header_template": "Header"}, "MIT\n", None),
    ],
)
def test_write_keeps_each_license_and_notice_as_written(checkout, files, license_text, notice):
    checkout.app(target("App", product("Audio", "audio")))
    checkout.manifests["audio"] = manifest("Audio", target("Audio"))
    checkout.pin("audio", "2.3.4")
    checkout.fetch({"audio": files})

    expected = {
        "identity": "audio",
        "name": "Audio",
        "version": "2.3.4",
        "license": license_text,
    }
    if notice is not None:
        expected["notice"] = notice
    assert checkout.write()["packages"] == [expected]


@pytest.mark.parametrize("files", [{"README.md": "Read me"}, {"LICENSE": " \n"}])
def test_write_fails_when_a_package_has_no_license_text(checkout, files):
    checkout.app(target("App", product("Audio", "audio")))
    checkout.manifests["audio"] = manifest("Audio", target("Audio"))
    checkout.pin("audio")
    checkout.fetch({"audio": files})

    with pytest.raises(ValueError, match=r"audio.*license"):
        checkout.write()


CODEC_SOURCE = """/*
 * Relocated from upstream.
 */
/*
 * Copyright 2008 Codec authors.
 *
 *     * Keep this notice.
 * Provided as is. */
int codec;
"""
CODEC_HEADER = acknowledgements.FileHeader(
    library="Codec",
    package_version="1.0.0",
    file="Sources/codec.c",
    first="Copyright 2008",
    last="Provided as is.",
)
INNER_FILES = {
    "LICENSE": "MIT\n",
    "NOTICE": "Uses webp\n",
    "vendor/webp/COPYING": "BSD\n",
    "vendor/webp/PATENTS": "Grant\n",
    "Example/art/LICENSE.txt": "CC\n",
    "Sources/codec.c": CODEC_SOURCE,
    "Sources/LicenseView.swift": "struct LicenseView {}",
    ".build/copy/LICENSE": "MIT\n",
}


@pytest.fixture
def with_inner_libraries(checkout, monkeypatch) -> Checkout:
    """A checkout whose one package has two shown libraries and one example app."""
    monkeypatch.setattr(
        acknowledgements,
        "INNER_LICENSES",
        {"audio": {"vendor/webp/COPYING": "webp", "vendor/webp/PATENTS": "webp"}},
    )
    monkeypatch.setattr(acknowledgements, "FILE_HEADERS", {"audio": (CODEC_HEADER,)})
    monkeypatch.setattr(
        acknowledgements, "NOT_IN_APP", {"audio": {"Example/": "an example app of the package"}}
    )
    checkout.app(target("App", product("Audio", "audio")))
    checkout.manifests["audio"] = manifest("Audio", target("Audio"))
    checkout.pin("audio")
    checkout.fetch({"audio": INNER_FILES})
    return checkout


def test_a_library_inside_a_package_is_shown_after_the_notice(with_inner_libraries):
    (package,) = with_inner_libraries.write()["packages"]

    assert package["license"] == "MIT\n"
    assert package["notice"] == (
        "Uses webp\n\n"
        "webp\n\nBSD\n\nGrant\n\n"
        "Codec\n\nCopyright 2008 Codec authors.\n\n    * Keep this notice.\nProvided as is.\n"
    )


@pytest.mark.parametrize(
    "file",
    ["vendor/zip/LICENSE", "Sources/zip/zip-license.md", "vendor/zip/NOTICE.txt", "zip/Copyright"],
)
def test_write_fails_on_a_license_inside_a_package_that_is_not_listed(with_inner_libraries, file):
    with_inner_libraries.fetch({"audio": {file: "Zlib\n"}})

    with pytest.raises(ValueError, match=rf"audio 1\.0\.0: {file} is not listed"):
        with_inner_libraries.write()


@pytest.mark.parametrize("file", ["vendor/webp/COPYING", "Example/art/LICENSE.txt"])
def test_write_fails_on_a_listed_license_that_is_gone(with_inner_libraries, file):
    (with_inner_libraries.packages / "checkouts/audio" / file).unlink()

    with pytest.raises(ValueError, match=r"audio 1\.0\.0: .* is listed and has no license file"):
        with_inner_libraries.write()


@pytest.mark.parametrize(
    ("version", "source", "problem"),
    [
        ("1.1.0", CODEC_SOURCE, r"audio 1\.1\.0: .*Codec.* read at 1\.0\.0"),
        ("1.0.0", "int codec;\n", r"audio 1\.0\.0: .*codec\.c.*Copyright 2008"),
    ],
)
def test_write_fails_when_a_file_header_needs_another_look(
    with_inner_libraries, version, source, problem
):
    with_inner_libraries.pin("audio", version)
    # The package folder is named for the pins, so a new version has a new one.
    with_inner_libraries.fetch({"audio": {**INNER_FILES, "Sources/codec.c": source}})

    with pytest.raises(ValueError, match=problem):
        with_inner_libraries.write()


@pytest.mark.parametrize(
    ("manifest_name", "identity", "expected"),
    [
        ("RevenueCat", "purchases-ios-spm", "RevenueCat"),
        ("cmark-gfm", "swift-cmark", "Swift cmark"),
        ("swift-http-types", "swift-http-types", "Swift HTTP Types"),
        ("swift-openapi-urlsession", "swift-openapi-urlsession", "Swift OpenAPI URLSession"),
    ],
)
def test_a_name_without_capitals_is_spelled_from_the_package_identity(
    manifest_name, identity, expected
):
    assert acknowledgements.display_name(manifest_name=manifest_name, identity=identity) == expected


def test_only_packages_the_app_links_are_listed(checkout):
    checkout.app(
        target(
            "App",
            by_name("Core"),
            product("Linux", "linux", {"platformNames": ["linux"]}),
            product("Optional", "optional", {"platformNames": [], "traits": ["Extra"]}),
        ),
        target("Core", product("Direct", "Direct", IOS_AND_MAC), by_name("Tool")),
        target("Tool", product("Build", "build"), kind="macro"),
        target("AppTests", product("Testing", "testing"), kind="test"),
    )
    checkout.manifests |= {
        "Direct": manifest(
            "Direct",
            target("Direct", by_name("Inner")),
            target("Extra", product("Unused", "unused")),
        ),
        "inner": manifest("Inner", target("Inner")),
        **{
            name: manifest(name.title(), target(name.title()))
            for name in ("linux", "build", "testing", "unused")
        },
    }
    names = ["Direct", "inner", "linux", "build", "testing", "unused"]
    for name in names:
        checkout.pin(name)
    checkout.fetch({name: {"LICENSE": "MIT\n"} for name in names})

    document = checkout.write()

    assert [entry["identity"] for entry in document["packages"]] == ["direct", "inner"]
    assert [entry["identity"] for entry in document["notShipped"]] == [
        "build",
        "linux",
        "testing",
        "unused",
    ]
    assert checkout.check() == []


def test_write_fails_when_a_linked_package_is_not_resolved(checkout):
    checkout.app(target("App", product("Audio", "audio")))
    checkout.pin("other")
    checkout.manifests["other"] = manifest("Other", target("Other"))
    checkout.fetch({"other": {"LICENSE": "MIT\n"}})

    with pytest.raises(ValueError, match="audio"):
        checkout.write()


@pytest.mark.parametrize(
    "error",
    [
        subprocess.CalledProcessError(returncode=1, cmd=["swift", "package"]),
        FileNotFoundError(2, "No such file or directory", "swift"),
    ],
)
def test_write_names_the_package_whose_manifest_cannot_be_read(written, error):
    def read_manifest(package: Path) -> dict[str, object]:
        if package.name == "audio":
            raise error
        return written.read_manifest(package)

    with pytest.raises(ValueError, match=r"audio: .*manifest.*swift"):
        acknowledgements.write(
            apple=written.apple, packages=written.packages, read_manifest=read_manifest
        )


def test_write_names_the_package_whose_file_header_is_gone(with_inner_libraries):
    (with_inner_libraries.packages / "checkouts/audio/Sources/codec.c").unlink()

    with pytest.raises(ValueError, match=r"audio 1\.0\.0: .*Sources/codec\.c"):
        with_inner_libraries.write()


def test_check_passes_on_the_list_that_write_made(written):
    assert written.check() == []


@pytest.mark.parametrize(
    ("name", "version", "problem"),
    [
        ("audio", "1.1.0", "audio is 1.0.0 in the list and 1.1.0 in Package.resolved"),
        ("video", "1.0.0", "video 1.0.0 is not in the list"),
    ],
)
def test_check_compares_versions_without_the_package_folder(written, name, version, problem):
    # The new pin names a package folder that was never fetched.
    written.pin(name, version)

    assert written.check() == [problem]


def test_check_reports_a_package_that_is_no_longer_resolved(written):
    written.pins = []
    written.pin("video")

    assert "audio is in the list and not in Package.resolved" in written.check()


def test_check_reports_a_license_that_changed(written):
    written.fetch({"audio": {"LICENSE": "Apache\n"}})

    assert written.check() == ["the packages' names or license texts differ from the list"]


def test_check_reports_a_missing_list(written):
    (written.apple / acknowledgements.RESOURCE).unlink()

    assert written.check() == [f"{acknowledgements.RESOURCE} is missing"]
