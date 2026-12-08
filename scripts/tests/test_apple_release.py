"""Tests for the choice of whether a version release builds the Apple app."""

import subprocess
from pathlib import Path

import pytest
import yaml

from apple_release import APPLE_RELEASE_GLOBS, main, needs_apple_build

ROOT = Path(__file__).resolve().parents[2]


def git(cwd: Path, *args: str) -> None:
    subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True)


@pytest.fixture
def repository(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    config = tmp_path / "gitconfig"
    config.write_text(
        "[user]\n\tname = Test\n\temail = test@example.com\n"
        "[commit]\n\tgpgSign = false\n[tag]\n\tgpgSign = false\n"
    )
    monkeypatch.setenv("GIT_CONFIG_GLOBAL", str(config))
    monkeypatch.setenv("GIT_CONFIG_NOSYSTEM", "1")
    # A git hook that runs these tests sets these, and they would point every command here
    # at the outer repository.
    for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR"):
        monkeypatch.delenv(name, raising=False)
    checkout = tmp_path / "repository"
    checkout.mkdir()
    git(checkout, "init", "-q")
    monkeypatch.chdir(checkout)
    return checkout


def commit(checkout: Path, path: str, text: str, *, tag: str) -> None:
    file = checkout / path
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(text)
    git(checkout, "add", "--all")
    git(checkout, "commit", "-q", "-m", f"change {path}")
    git(checkout, "tag", "-a", tag, "-m", tag)


def test_release_counts_a_file_moved_out_of_the_app(
    repository: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    commit(repository, "apple/Crosstune/Tuner.swift", "struct Tuner {}\n", tag="v1.0.0")
    (repository / "apple/Crosstune/Tuner.swift").unlink()
    commit(repository, "apple/Tools/Tuner.swift", "struct Tuner {}\n", tag="v1.0.1")

    assert main(["v1.0.1"]) == 0
    assert capsys.readouterr().out == "true\n"


def test_release_compares_with_the_nearest_tag_not_the_highest_version(
    repository: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    commit(repository, "web/src/App.tsx", "1\n", tag="v2.0.0a0")
    commit(repository, "apple/Crosstune/Tuner.swift", "struct Tuner {}\n", tag="v2.0.0")
    commit(repository, "web/src/App.tsx", "2\n", tag="v2.0.1")

    assert main(["v2.0.1"]) == 0
    assert capsys.readouterr().out == "false\n"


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
