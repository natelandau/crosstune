#!/usr/bin/env python3
"""Make the Excel files in fixtures/import/workbooks/, which both clients read in their tests.

Usage: import_workbooks.py [OUTPUT_DIR]

The files are made here and never by hand, because each one needs XML or zip details that a
spreadsheet app does not write on request. fixtures/import/workbooks.json says what each holds.
Two runs on one computer give the same bytes. Another zlib can compress the same parts differently.
"""

import io
import struct
import sys
import zipfile
from dataclasses import dataclass
from pathlib import Path
from typing import Final
from xml.sax.saxutils import escape

DEFAULT_OUTPUT_DIR: Final = (
    Path(__file__).resolve().parents[1] / "fixtures" / "import" / "workbooks"
)
USAGE: Final = "usage: import_workbooks.py [output dir]"

_XML: Final = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
_MAIN: Final = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
_RELATIONSHIPS: Final = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
_STRICT_RELATIONSHIPS: Final = "http://purl.oclc.org/ooxml/officeDocument/relationships"
_PACKAGE_RELATIONSHIPS: Final = "http://schemas.openxmlformats.org/package/2006/relationships"
_FIXED_TIME: Final = (2026, 1, 1, 0, 0, 0)
_UNIX: Final = 3
_COMPOUND_FILE_START: Final = bytes.fromhex("d0cf11e0a1b11ae1")
_SECTOR_BYTES: Final = 512
_DIRECTORY_ENTRY_BYTES: Final = 128
# Two of these pass the 50,000,000 byte limit, and one does not.
_HALF_TOO_LARGE_BYTES: Final = 26_000_000
_TOO_LARGE_BYTES: Final = 50_000_001
_FALSE_SIZE_BYTES: Final = 1_000
# Each product is at least twice a limit of 1,000,000 cells or 20,000,000 characters.
_TABS_OF_ONE_PART: Final = 100
_ROWS_OF_ONE_PART: Final = 2_500
_ROWS_WITH_A_FAR_CELL: Final = 8_000
# Below the limit of 50,000 characters in one cell, so only the total is too large.
_LONG_STRING_CHARACTERS: Final = 40_000
_CELLS_WITH_THE_LONG_STRING: Final = 1_000
_TOO_LONG_STRING_CHARACTERS: Final = 100_000
_FORMATTED_EMPTY_ROWS: Final = 20_000


class _Stream(io.RawIOBase):
    """A file that cannot seek, so zipfile writes each part's size after its bytes."""

    def __init__(self) -> None:
        super().__init__()
        self.data = bytearray()

    def writable(self) -> bool:
        return True

    def write(self, chunk: bytes) -> int:  # ty: ignore[incompatible-method-override]
        self.data += chunk
        return len(chunk)


@dataclass(frozen=True)
class _Tab:
    """One tab: its name, the XML of its rows, and how the workbook lists it."""

    name: str
    rows: str = ""
    state: str = "visible"
    kind: str = "worksheet"
    target: str | None = None
    part: bytes | None = None

    def xml(self) -> bytes:
        """Return the bytes of the tab's part."""
        if self.part is not None:
            return self.part
        return _sheet(self.rows)


def _sheet(rows: str) -> bytes:
    return f'{_XML}<worksheet xmlns="{_MAIN}"><sheetData>{rows}</sheetData></worksheet>'.encode()


def _text_row(number: int, *texts: str) -> str:
    """Return a row of inline strings, from column A."""
    cells = "".join(
        f'<c r="{chr(ord("A") + index)}{number}" t="inlineStr"><is><t>{escape(text)}</t></is></c>'
        for index, text in enumerate(texts)
    )
    return f'<row r="{number}">{cells}</row>'


def _relationships(entries: list[tuple[str, str, str]]) -> bytes:
    """Return a .rels part from entries of an ID, a type, and a target."""
    items = "".join(
        f'<Relationship Id="{rel_id}" Type="{rel_type}" Target="{target}"/>'
        for rel_id, rel_type, target in entries
    )
    return f'{_XML}<Relationships xmlns="{_PACKAGE_RELATIONSHIPS}">{items}</Relationships>'.encode()


def _workbook_parts(
    tabs: list[_Tab],
    *,
    shared_strings: str | None = None,
    styles: str | None = None,
    date1904: bool = False,
) -> dict[str, bytes]:
    """Return the parts of a workbook by name, in the order they are written.

    Args:
        tabs: The tabs, in order.
        shared_strings: The XML of the `si` elements. Defaults to no shared strings part.
        styles: The XML of the part with the number formats. Defaults to no such part.
        date1904: Whether days count from 1904. Defaults to False.

    Returns:
        dict[str, bytes]: The bytes of each part.
    """
    targets = [
        tab.target or f"{tab.kind}s/sheet{number}.xml" for number, tab in enumerate(tabs, start=1)
    ]
    relationships = [
        (f"rId{number}", f"{_RELATIONSHIPS}/{tab.kind}", target)
        for number, (tab, target) in enumerate(zip(tabs, targets, strict=True), start=1)
    ]
    sheets = "".join(
        f'<sheet name="{escape(tab.name)}" sheetId="{number}" state="{tab.state}" r:id="rId{number}"/>'
        for number, tab in enumerate(tabs, start=1)
    )
    properties = '<workbookPr date1904="1"/>' if date1904 else "<workbookPr/>"
    parts = {
        "_rels/.rels": _relationships(
            [("rId1", f"{_RELATIONSHIPS}/officeDocument", "xl/workbook.xml")]
        ),
        "xl/workbook.xml": (
            f'{_XML}<workbook xmlns="{_MAIN}" xmlns:r="{_RELATIONSHIPS}">'
            f"{properties}<sheets>{sheets}</sheets></workbook>"
        ).encode(),
    }
    if shared_strings is not None:
        relationships.append(("rIdStrings", f"{_RELATIONSHIPS}/sharedStrings", "sharedStrings.xml"))
        parts["xl/sharedStrings.xml"] = (
            f'{_XML}<sst xmlns="{_MAIN}">{shared_strings}</sst>'.encode()
        )
    if styles is not None:
        relationships.append(("rIdStyles", f"{_RELATIONSHIPS}/styles", "styles.xml"))
        parts["xl/styles.xml"] = styles.encode()
    parts["xl/_rels/workbook.xml.rels"] = _relationships(relationships)
    for tab, target in zip(tabs, targets, strict=True):
        name = target.removeprefix("/") if target.startswith("/") else f"xl/{target}"
        parts[name] = tab.xml()
    return parts


def _zip(
    parts: dict[str, bytes], *, compression: int = zipfile.ZIP_DEFLATED, as_stream: bool = False
) -> bytes:
    """Return a zip file with a fixed time on every part, so each run gives the same bytes.

    Args:
        parts: The bytes of each part by name, in order.
        compression: A zipfile compression constant. Defaults to deflate.
        as_stream: Whether each size is written after its part. Defaults to False.

    Returns:
        bytes: The zip file.
    """
    output = _Stream() if as_stream else io.BytesIO()
    with zipfile.ZipFile(output, mode="w") as archive:
        for name, data in parts.items():
            info = zipfile.ZipInfo(filename=name, date_time=_FIXED_TIME)
            info.compress_type = compression
            info.create_system = _UNIX
            archive.writestr(info, data, compresslevel=9)
    return bytes(output.data) if isinstance(output, _Stream) else output.getvalue()


def _workbook(
    *tabs: _Tab,
    shared_strings: str | None = None,
    styles: str | None = None,
    date1904: bool = False,
    compression: int = zipfile.ZIP_DEFLATED,
    as_stream: bool = False,
) -> bytes:
    """Return the zip file of a workbook whose parts need no change.

    The arguments are those of `_workbook_parts` and `_zip`.
    """
    parts = _workbook_parts(
        list(tabs), shared_strings=shared_strings, styles=styles, date1904=date1904
    )
    return _zip(parts, compression=compression, as_stream=as_stream)


def _compound_file(*stream_names: str) -> bytes:
    """Return the start of an old Office file: a header and a directory that names its streams."""
    header = _COMPOUND_FILE_START.ljust(_SECTOR_BYTES, b"\0")
    directory = b"".join(
        name.encode("utf-16le").ljust(_DIRECTORY_ENTRY_BYTES, b"\0")
        for name in ("Root Entry", *stream_names)
    )
    return header + directory.ljust(_SECTOR_BYTES, b"\0")


def _large_sheet(size: int) -> bytes:
    """Return a sheet of exactly `size` bytes, nearly all of them spaces that compress to little."""
    row = _text_row(1, "Lost Girl")
    return _sheet(row + " " * (size - len(_sheet(row))))


def _declare_false_size(data: bytes, size: int) -> bytes:
    """Return the zip file with one part's unpacked size replaced by a small one.

    Args:
        data: The zip file.
        size: The part's true size, which no other part has.

    Returns:
        bytes: The zip file with the false size in its local header and central directory.

    Raises:
        ValueError: If the size is not in the file exactly twice.
    """
    packed = struct.pack("<I", size)
    found = data.count(packed)
    if found != 2:  # noqa: PLR2004 -- the local header and the central directory
        msg = f"size {size} is in the zip file {found} times: expected 2"
        raise ValueError(msg)
    return data.replace(packed, struct.pack("<I", _FALSE_SIZE_BYTES))


def _tabs_and_strings() -> dict[str, bytes]:
    """Make the files about tabs, part names, and strings."""
    prefixed = (
        f'{_XML}<x:worksheet xmlns:x="{_MAIN}"><x:sheetData>'
        '<x:row><x:c t="inlineStr"><x:is><x:t>Tune</x:t></x:is></x:c>'
        '<x:c t="inlineStr"><x:is><x:t>Key</x:t></x:is></x:c></x:row>'
        '<x:row><x:c t="inlineStr"><x:is><x:r><x:rPr><x:b/></x:rPr><x:t>Lost </x:t></x:r>'
        "<x:r><x:t>Girl</x:t></x:r></x:is></x:c>"
        '<x:c t="inlineStr"><x:is><x:t>G</x:t></x:is></x:c></x:row>'
        "</x:sheetData></x:worksheet>"
    ).encode()
    shared = (
        "<si><t>Tune</t></si><si><t>Notes</t></si>"
        '<si><r><t xml:space="preserve">Lost </t></r><r><rPr><b/></rPr><t>Girl</t></r></si>'
        "<si><t>From Rachel_x000D_\nSlow &amp; steady_x0021_</t></si>"
        '<si><t>東京</t><rPh sb="0" eb="2"><t>トウキョウ</t></rPh></si>'
        '<si><t xml:space="preserve"> Learn soon </t></si>'
        "<si><t>Old_xD83D_Hen</t></si><si><t>Soon _xD83D__xDE00_</t></si>"
    )
    shared_rows = "".join(
        f'<row r="{number}"><c r="A{number}" t="s"><v>{first}</v></c>'
        f'<c r="B{number}" t="s"><v>{second}</v></c></row>'
        for number, (first, second) in enumerate([(0, 1), (2, 3), (4, 5), (6, 7)], start=1)
    )
    other_names = {
        "_rels/.rels": _relationships(
            [
                ("a", f"{_PACKAGE_RELATIONSHIPS}/metadata/core-properties", "docProps/core.xml"),
                ("b", f"{_STRICT_RELATIONSHIPS}/officeDocument", "/Book/Main.xml"),
            ]
        ),
        "Book/Main.xml": (
            f'{_XML}<workbook xmlns="{_MAIN}" xmlns:rel="{_STRICT_RELATIONSHIPS}">'
            '<sheets><sheet name="Tunes" sheetId="7" rel:id="first"/></sheets></workbook>'
        ).encode(),
        "Book/_rels/Main.xml.rels": _relationships(
            [("first", f"{_STRICT_RELATIONSHIPS}/worksheet", "../Tabs/one.xml")]
        ),
        "tabs/One.xml": _sheet(_text_row(1, "Lost Girl", "G")),
    }
    return {
        "two-tabs.xlsx": _workbook(
            _Tab(
                name="Tunes",
                rows=_text_row(1, "Tune", "Key") + _text_row(2, "Cluck Old Hen", "A"),
            ),
            _Tab(name="Want to Learn", rows=_text_row(1, "Forked Deer"), target="/other/tab.xml"),
            _Tab(name="Blank"),
        ),
        "hidden-and-chart-tabs.xlsx": _workbook(
            _Tab(name="Hidden", state="hidden", part=b"not read"),
            _Tab(name="Very Hidden", state="veryHidden", part=b"not read"),
            _Tab(name="Chart", kind="chartsheet", part=b"not read"),
            _Tab(name="Tunes", rows=_text_row(1, "Lost Girl")),
        ),
        "only-a-chart.xlsx": _workbook(_Tab(name="Chart", kind="chartsheet", part=b"not read")),
        "other-part-names.xlsx": _zip(other_names),
        "backslash-part-names.xlsx": _zip(
            {
                name.replace("/", "\\"): data
                for name, data in _workbook_parts(
                    [_Tab(name="Tunes", rows=_text_row(1, "Lost Girl", "G"))]
                ).items()
            }
        ),
        "shared-strings.xlsx": _workbook(
            _Tab(name="Tunes", rows=shared_rows),
            shared_strings=shared,
            compression=zipfile.ZIP_STORED,
        ),
        "inline-strings.xlsx": _workbook(_Tab(name="Tunes", part=prefixed), as_stream=True),
    }


def _cells() -> dict[str, bytes]:
    """Make the files about rows, gaps, and the kinds of cells."""
    dates = (
        _text_row(1, "Tune", "Learned On")
        + '<row r="2"><c r="A2" t="inlineStr"><is><t>Lost Girl</t></is></c>'
        '<c r="B2" s="1"><v>43586</v></c></row>'
        '<row r="3"><c r="A3" t="inlineStr"><is><t>Lost John</t></is></c>'
        '<c r="B3"><v>2019</v></c></row>'
    )
    empty_first_row = (
        '<row r="1"/><row r="2"><c r="A2" s="1"/><c r="B2" t="inlineStr"><is><t> </t></is></c></row>'
        + _text_row(3, "Tune", "Key")
        + '<row r="4" hidden="1"><c r="B4" t="inlineStr"><is><t>G</t></is></c></row>'
    )
    numbers = [
        "5", "5.0", "0.30000000000000004", "1E-3", "1.5E+3", "-0", "-2.50", "123456789012345678",
        "0.1234567890123455", "five",
    ]  # fmt: skip
    kinds = (
        '<row r="1"><c r="A1" t="b"><v>1</v></c><c r="C1" t="b"><v>0</v></c>'
        '<c r="D1" t="e"><v>#REF!</v></c><c r="E1" t="str"><f>A1&amp;"!"</f><v>Lost_x0020_Girl</v></c>'
        '<c r="F1"><f>1+1</f><v>2</v></c><c r="G1"><f>1+1</f></c>'
        '<c r="H1" t="d"><v>2019-05-01T00:00:00</v></c><c t="n"><v>7</v></c></row>'
        '<row r="2"><c r="B2" t="e"><v>#N/A</v></c></row>'
        '<row r="3"><c r="AB3"><v>1</v></c><c r="IV3"><v>2</v></c><c r="IW3"><v>3</v></c></row>'
    )
    words = ["true", "FALSE", "True", "0", "2", "yes", ""]
    true_or_false = "".join(f'<c t="b"><v>{word}</v></c>' for word in words)
    no_string_number = (
        '<row><c t="s"><v>0</v></c><c t="s"><v/></c><c t="s"/><c t="s"><v> </v></c>'
        '<c t="s"><v>1</v></c></row>'
    )
    spaces = (
        '<row><c><v> 5 </v></c><c t="n"><v>\n7.0</v></c><c t="s"><v>1 </v></c>'
        '<c t="b"><v> 1</v></c><c t="b"><v> false </v></c><c t="str"><v> Lost John </v></c></row>'
    )
    strings = "<si><t>Lost Girl</t></si><si><t>G</t></si>"
    return {
        "shared-string-cells-with-no-number.xlsx": _workbook(
            _Tab(name="Tunes", rows=no_string_number), shared_strings=strings
        ),
        "spaces-around-values.xlsx": _workbook(
            _Tab(name="Cells", rows=spaces), shared_strings=strings
        ),
        "words-for-true-and-false.xlsx": _workbook(
            _Tab(name="Cells", rows=f"<row>{true_or_false}<c><v>7</v></c></row>")
        ),
        "learned-on-date.xlsx": _workbook(_Tab(name="Tunes", rows=dates)),
        "learned-on-date-1904.xlsx": _workbook(_Tab(name="Tunes", rows=dates), date1904=True),
        "empty-first-row.xlsx": _workbook(_Tab(name="Tunes", rows=empty_first_row)),
        "numbers.xlsx": _workbook(
            _Tab(
                name="Numbers",
                rows="".join(f"<row><c><v>{number}</v></c></row>" for number in numbers),
            )
        ),
        "kinds-of-cells.xlsx": _workbook(_Tab(name="Cells", rows=kinds)),
    }


def _date_formats() -> dict[str, bytes]:
    """Make the files about the number formats that show a date."""
    own_formats = {
        "164": "[$-409]d\\-mmm\\-yy;@",
        "165": "YYYY\\-MM\\-DD",
        "166": '0.0 "days"',
        "167": "[Red]0.0\\d_y*d",
        "168": "h:mm:ss",
        "169": "mmmm",
    }
    formats = "".join(
        f'<numFmt numFmtId="{number}" formatCode="{escape(data=code, entities={'"': "&quot;"})}"/>'
        for number, code in own_formats.items()
    )
    # Dates, then a time, General, a format that no part has, and the workbook's own that are none.
    built_in = ["14", "17", "22", "27", "36", "50", "58", "164", "165"]
    not_dates = ["18", "0", "200", "166", "167", "168", "169"]
    used = "".join(f'<xf numFmtId="{number}"/>' for number in built_in + not_dates)
    styles = (
        f'{_XML}<styleSheet xmlns="{_MAIN}"><numFmts>{formats}</numFmts>'
        '<cellStyleXfs><xf numFmtId="14"/></cellStyleXfs>'
        f"<cellXfs>{used}</cellXfs>"
        '<dxfs><dxf><numFmt numFmtId="200" formatCode="yyyy"/></dxf></dxfs></styleSheet>'
    )
    date_cells = "".join(f'<c s="{style}"><v>44960.5</v></c>' for style in range(len(built_in)))
    number_cells = "".join(
        f'<c s="{style}"><v>44960.5</v></c>'
        for style in range(len(built_in), len(built_in) + len(not_dates))
    )
    # No style, a style that no part has, a year, a day after 2099, and a text.
    others = (
        '<c><v>44960.5</v></c><c s="99"><v>44960.5</v></c><c s="0"><v>2019</v></c>'
        '<c s="0"><v>99999</v></c><c s="0" t="str"><v>44960</v></c>'
    )
    rows = f"<row>{date_cells}</row><row>{number_cells}</row><row>{others}</row>"
    one_date = _Tab(name="Tunes", rows='<row><c s="0"><v>43586</v></c></row>')
    return {
        "date-formats.xlsx": _workbook(_Tab(name="Tunes", rows=rows), styles=styles),
        "date-formats-1904.xlsx": _workbook(one_date, styles=styles, date1904=True),
        "broken-formats.xlsx": _workbook(one_date, styles="<styleSheet>"),
    }


def _many_cells() -> dict[str, bytes]:
    """Make small files that name a very large number of cells."""
    ten_cells = f"<row>{'<c><v>1</v></c>' * 10}</row>"
    far_cell = '<row><c r="IV1"><v>1</v></c></row>'
    formatted_row = '<row><c r="A1" s="1"/><c r="IV1" s="1"/></row>'
    long_string = "a" * _LONG_STRING_CHARACTERS
    return {
        "too-many-cells-in-tabs-of-one-part.xlsx": _workbook(
            *(
                _Tab(
                    name=f"Tab {number}",
                    rows=ten_cells * _ROWS_OF_ONE_PART,
                    target="worksheets/sheet.xml",
                )
                for number in range(1, _TABS_OF_ONE_PART + 1)
            )
        ),
        "too-many-cells-before-far-cells.xlsx": _workbook(
            _Tab(name="Tunes", rows=far_cell * _ROWS_WITH_A_FAR_CELL)
        ),
        "too-much-text-in-one-cell.xlsx": _workbook(
            _Tab(name="Tunes", rows=_text_row(1, "a" * _TOO_LONG_STRING_CHARACTERS))
        ),
        "too-much-text-in-shared-strings.xlsx": _workbook(
            _Tab(
                name="Tunes",
                rows='<row><c t="s"><v>0</v></c></row>' * _CELLS_WITH_THE_LONG_STRING,
            ),
            shared_strings=f"<si><t>{long_string}</t></si>",
        ),
        "formatted-empty-rows.xlsx": _workbook(
            _Tab(
                name="Tunes",
                rows=_text_row(1, "Tune", "Key")
                + formatted_row * _FORMATTED_EMPTY_ROWS
                + _text_row(2, "Lost Girl", "G"),
            )
        ),
    }


def _refused() -> dict[str, bytes]:
    """Make the files that a reader refuses."""
    tunes = _Tab(name="Tunes", rows=_text_row(1, "Lost Girl"))
    whole = _workbook_parts([tunes])
    other_document = whole | {"xl/workbook.xml": f"{_XML}<document/>".encode()}
    missing_part = {name: data for name, data in whole.items() if "sheet1" not in name}
    entity = _XML.encode() + b'<!DOCTYPE worksheet [<!ENTITY tune "Lost Girl">]>'
    with_doctype = _Tab(
        name="Tunes", part=entity + _sheet(_text_row(1, "Tune")).removeprefix(_XML.encode())
    )
    missing_string = _Tab(name="Tunes", rows='<row><c t="s"><v>1</v></c></row>')
    return {
        "not-a-workbook.xlsx": b"Tune,Key\nLost Girl,G\n",
        "other-document.xlsx": _zip(other_document),
        "cut-off.xlsx": _zip(whole, compression=zipfile.ZIP_STORED)[:-40],
        "missing-part.xlsx": _zip(missing_part),
        "broken-xml.xlsx": _workbook(_Tab(name="Tunes", part=b"<worksheet>")),
        "doctype.xlsx": _workbook(with_doctype),
        "missing-shared-string.xlsx": _workbook(
            missing_string, shared_strings="<si><t>Tune</t></si>"
        ),
        "other-compression.xlsx": _zip(whole, compression=zipfile.ZIP_BZIP2),
        "password-protected.xlsx": _compound_file("EncryptionInfo", "EncryptedPackage"),
        "old-excel-file.xls": _compound_file("Workbook"),
        "too-large-in-total.xlsx": _workbook(
            *(
                _Tab(name=name, part=_large_sheet(_HALF_TOO_LARGE_BYTES))
                for name in ("Tunes", "More Tunes")
            )
        ),
        "too-large-with-a-false-size.xlsx": _declare_false_size(
            _workbook(_Tab(name="Tunes", part=_large_sheet(_TOO_LARGE_BYTES))),
            _TOO_LARGE_BYTES,
        ),
    }


def workbook_files() -> dict[str, bytes]:
    """Make every file, so the test can compare them to the committed ones.

    Returns:
        dict[str, bytes]: The bytes of each file by name.
    """
    return _tabs_and_strings() | _cells() | _date_formats() | _many_cells() | _refused()


def main(argv: list[str]) -> int:
    """Write every file, after a change here or to the rules for reading a workbook.

    Args:
        argv: The output folder, or nothing for the fixtures folder.

    Returns:
        int: 0 when the files are written, 2 for a usage error.
    """
    if len(argv) > 1:
        print(USAGE, file=sys.stderr)
        return 2
    output_dir = Path(argv[0]) if argv else DEFAULT_OUTPUT_DIR
    output_dir.mkdir(parents=True, exist_ok=True)
    for name, data in workbook_files().items():
        (output_dir / name).write_bytes(data)
        print(f"{name}: {len(data):,} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
