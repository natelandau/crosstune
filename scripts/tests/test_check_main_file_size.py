"""Tests for the web main file size budget."""

from pathlib import Path

import pytest

from check_main_file_size import MAIN_FILE_BUDGET_BYTES, main

INDEX_HTML = '<html><head><script type="module" crossorigin src="/assets/index-abc.js"></script></head></html>'


def build(dist: Path, main_size: int) -> None:
    """Write a built web app whose main file is `main_size` bytes."""
    (dist / "assets").mkdir(parents=True)
    (dist / "index.html").write_text(INDEX_HTML)
    (dist / "assets" / "index-abc.js").write_bytes(b"x" * main_size)


@pytest.mark.parametrize(
    ("size", "exit_code"),
    [(MAIN_FILE_BUDGET_BYTES, 0), (MAIN_FILE_BUDGET_BYTES + 1, 1)],
)
def test_main_fails_only_over_the_budget(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], size: int, exit_code: int
) -> None:
    build(tmp_path, size)
    assert main([str(tmp_path)]) == exit_code
    assert "index-abc.js" in capsys.readouterr().out


@pytest.mark.parametrize(
    "index_html",
    [None, "<html><body></body></html>", INDEX_HTML],
    ids=["no index", "no module script", "no main file"],
)
def test_main_reports_a_missing_build_as_a_usage_error(
    tmp_path: Path, capsys: pytest.CaptureFixture[str], index_html: str | None
) -> None:
    if index_html is not None:
        (tmp_path / "index.html").write_text(index_html)
    assert main([str(tmp_path)]) == 2
    assert str(tmp_path) in capsys.readouterr().err
