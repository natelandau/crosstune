"""Check the file limits in fixtures/file-limits, which the Apple client holds built in."""

import json
from pathlib import Path

from crosstune.config import Settings

LIMITS_FILE = Path(__file__).resolve().parents[2] / "fixtures" / "file-limits" / "limits.json"


def test_shared_limits_match_the_server_settings() -> None:
    limits = json.loads(LIMITS_FILE.read_text())
    settings = Settings()

    assert limits == {
        "recording_max_file_bytes": settings.recording_max_file_bytes,
        "scan_max_file_bytes": settings.scan_max_file_bytes,
    }
