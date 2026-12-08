"""Tests for the choice of whether a version release builds the Apple app."""

from pathlib import Path

import pytest
import yaml

from apple_release import APPLE_RELEASE_GLOBS, needs_apple_build

ROOT = Path(__file__).resolve().parents[2]


@pytest.mark.parametrize(
    ("paths", "expected"),
    [
        pytest.param([], False, id="nothing changed"),
        pytest.param(["web/src/App.tsx", "api/openapi.json"], False, id="outside apple"),
        pytest.param(["apple/Config/Version.xcconfig"], False, id="version bump"),
        pytest.param(
            ["apple/CLAUDE.md", "apple/Share/AGENTS.md", "apple/README.md"], False, id="docs"
        ),
        pytest.param(["apple/CrosstuneKit/Tests/SyncTests/PullTests.swift"], False, id="tests"),
        pytest.param(
            [
                "apple/CrosstuneMarketingUITests/HeroCaptures.swift",
                "apple/Marketing/store.json",
                "apple/Marketing.xctestplan",
                "apple/Crosstune.xcodeproj/xcshareddata/xcschemes/Marketing.xcscheme",
            ],
            False,
            id="screenshot captures",
        ),
        pytest.param(
            [
                "apple/Tools/Sources/GenerateVocabulary/main.swift",
                "apple/justfile",
                "apple/scripts/ios-shots.sh",
            ],
            False,
            id="developer tooling",
        ),
        pytest.param(
            ["apple/.swift-format", "apple/CrosstuneKit/.periphery.yml"], False, id="lint settings"
        ),
        pytest.param(
            ["apple/.env.example", "apple/Config/Secrets.xcconfig.example"],
            False,
            id="setup templates",
        ),
        pytest.param(
            ["apple/CrosstuneKit/Sources/CrosstuneUI/TuneRow.swift"], True, id="app source"
        ),
        pytest.param(["apple/Widgets/ListWidget.swift"], True, id="widget"),
        pytest.param(["apple/Config/Release.xcconfig"], True, id="build settings"),
        pytest.param(["apple/Crosstune.xcodeproj/project.pbxproj"], True, id="project"),
        pytest.param(["apple/CrosstuneKit/Package.resolved"], True, id="package versions"),
        pytest.param(["apple/scripts/archive.sh"], True, id="archive script"),
        pytest.param(["apple/scripts/source_packages.py"], True, id="package source script"),
        pytest.param(["apple/Config/ExportOptions.plist"], True, id="export options"),
        pytest.param(
            ["apple/Crosstune.xcodeproj/xcshareddata/xcschemes/Crosstune.xcscheme"],
            True,
            id="app scheme",
        ),
        pytest.param(["apple/NewExtension/Main.swift"], True, id="new folder"),
        pytest.param(["apple/CLAUDE.md", "apple/Widgets/ListWidget.swift"], True, id="mixed"),
    ],
)
def test_needs_apple_build(paths: list[str], *, expected: bool) -> None:
    assert needs_apple_build(paths) is expected


def test_release_builds_for_every_script_the_apple_checks_read() -> None:
    workflow = yaml.safe_load((ROOT / ".github/workflows/apple.yml").read_text())
    # PyYAML reads the `on` key as True.
    paths = workflow[True]["pull_request"]["paths"]
    scripts = [path for path in paths if path.startswith("apple/scripts/") and "*" not in path]
    assert scripts
    assert [path for path in scripts if path not in APPLE_RELEASE_GLOBS] == []
