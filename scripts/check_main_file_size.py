"""Fail when the web app's main JavaScript file passes its size budget.

Usage: check_main_file_size.py DIST_DIR

The service worker caches no file over 2 MiB for offline use, and the build fails when one
is. The budget sits below that limit, so a growing main file fails here while there is still
room to ship an urgent release by raising the budget.
"""

import re
import sys
from pathlib import Path

MAIN_FILE_BUDGET_BYTES = 1_960_000
USAGE = "usage: check_main_file_size.py <dist dir>"

_MODULE_SCRIPT = re.compile(r'<script\b[^>]*\btype="module"[^>]*\bsrc="/([^"]+)"')


def _find_main_file(dist_dir: Path) -> Path:
    """Find the main JavaScript file of a web build, the one the page loads first.

    Args:
        dist_dir: The build's output folder, holding `index.html`.

    Returns:
        Path: The file that `index.html` loads as its module script.

    Raises:
        ValueError: If `index.html` is missing or names no module script.
    """
    index = dist_dir / "index.html"
    if not index.is_file():
        msg = f"{index} not found: expected a web build in {dist_dir}"
        raise ValueError(msg)
    match = _MODULE_SCRIPT.search(index.read_text(encoding="utf-8"))
    if match is None:
        msg = f"{index} names no module script: expected a web build in {dist_dir}"
        raise ValueError(msg)
    return dist_dir / match.group(1)


def main(argv: list[str]) -> int:
    """Compare a build's main file to the budget, so CI and pre-push catch growth early.

    Args:
        argv: The build's output folder, as the only argument.

    Returns:
        int: 0 at or under the budget, 1 over it, 2 for a usage error or a missing build.
    """
    if len(argv) != 1:
        print(USAGE, file=sys.stderr)
        return 2
    try:
        main_file = _find_main_file(Path(argv[0]))
        size = main_file.stat().st_size
    except (ValueError, FileNotFoundError) as error:
        print(error, file=sys.stderr)
        return 2
    left = MAIN_FILE_BUDGET_BYTES - size
    print(
        f"main file {main_file.name}: {size:,} bytes, budget {MAIN_FILE_BUDGET_BYTES:,} bytes, "
        f"{left:,} left"
    )
    if left >= 0:
        return 0
    print(
        "The main file is over its budget. Load a screen on demand, as the app's routes do. "
        "Raise MAIN_FILE_BUDGET_BYTES in scripts/check_main_file_size.py only to unblock an "
        "urgent release.",
        file=sys.stderr,
    )
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
