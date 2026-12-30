"""Tests that keep the Excel fixtures in step with the script that makes them."""

import io
import zipfile

from import_workbooks import DEFAULT_OUTPUT_DIR, workbook_files


def contents(data: bytes) -> object:
    """Return what a file holds: its bytes, or every fact of each zip part but its packed bytes.

    Another zlib can pack the same part into different bytes, so those are not compared.
    """
    if not zipfile.is_zipfile(io.BytesIO(data)):
        return data
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        return [
            (
                part.filename,
                part.date_time,
                part.compress_type,
                part.flag_bits,
                part.file_size,
                part.CRC,
            )
            for part in archive.infolist()
        ]


def test_the_script_makes_the_committed_files() -> None:
    committed = {path.name: path.read_bytes() for path in DEFAULT_OUTPUT_DIR.iterdir()}
    made = workbook_files()
    assert set(made) == set(committed)
    changed = [name for name in made if contents(made[name]) != contents(committed[name])]
    assert not changed, f"run scripts/import_workbooks.py: these files are out of date: {changed}"
