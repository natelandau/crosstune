import Foundation

let relationshipsNamespace = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

/// The XML of a sheet with these `row` elements.
func sheetXML(rows: String) -> String { "<worksheet><sheetData>\(rows)</sheetData></worksheet>" }

/// The bytes of a workbook with this part as the sheet of its one tab, `Tunes`, or of each of several
/// tabs. `isDeflated` says that the bytes of the sheet are already compressed. `sharedStrings` holds
/// the `si` elements, and `moreRelationships` is added to the relationships of the workbook part.
/// `workbook` takes the place of the XML with the tabs. `moreEntries` are names of empty parts, and
/// `styles` is the XML of the part with the formats of the cells.
func workbookFile(
    sheet: Data, isDeflated: Bool = false, sharedStrings: String = "", tabCount: Int = 1, folder: String = "xl",
    sheetName: String = "sheet.xml", moreRelationships: String = "", workbook: String? = nil,
    moreEntries: [String] = [], styles: String? = nil
) -> Data {
    let types = relationshipsNamespace
    func relationships(_ targets: KeyValuePairs<String, String>, more: String = "") -> Data {
        let elements = zip(["a", "b"], targets).map { id, relationship in
            "<Relationship Id='\(id)' Type='\(types)/\(relationship.key)' Target='\(relationship.value)'/>"
        }
        return Data("<Relationships>\(elements.joined())\(more)</Relationships>".utf8)
    }
    let tabs = String(repeating: "<sheet name='Tunes' r:id='a'/>", count: tabCount)
    let workbook =
        workbook ?? "<workbook xmlns:r='\(types)'><sheets>\(tabs)</sheets></workbook>"
    return zipFile(
        [
            ZipPart(name: "_rels/.rels", bytes: relationships(["officeDocument": "\(folder)/workbook.xml"])),
            ZipPart(name: "\(folder)/workbook.xml", bytes: Data(workbook.utf8)),
            ZipPart(
                name: "\(folder)/_rels/workbook.xml.rels",
                bytes: relationships(["worksheet": sheetName, "sharedStrings": "strings.xml"], more: moreRelationships)),
            ZipPart(name: "\(folder)/strings.xml", bytes: Data("<sst>\(sharedStrings)</sst>".utf8)),
            ZipPart(name: "\(folder)/\(sheetName)", bytes: sheet, isDeflated: isDeflated),
        ] + moreEntries.map { ZipPart(name: $0, bytes: Data()) }
            + [styles].compactMap(\.self).map { ZipPart(name: "\(folder)/styles.xml", bytes: Data($0.utf8)) })
}

private struct ZipPart {
    let name: String
    let bytes: Data
    var isDeflated = false
}

private func zipFile(_ parts: [ZipPart]) -> Data {
    func little(_ values: [(value: Int, bytes: Int)]) -> Data {
        Data(values.flatMap { value, bytes in (0..<bytes).map { UInt8(value >> (8 * $0) & 0xFF) } })
    }
    var file = Data()
    var directory = Data()
    for part in parts {
        let sizes = [(0, 4), (part.bytes.count, 4), (part.bytes.count, 4), (part.name.utf8.count, 2), (0, 2)]
        let common = [(20, 2), (0, 2), (part.isDeflated ? 8 : 0, 2), (0, 4)] + sizes
        directory += little([(0x0201_4B50, 4), (20, 2)] + common + [(0, 2), (0, 2), (0, 2), (0, 4), (file.count, 4)])
        directory += Data(part.name.utf8)
        file += little([(0x0403_4B50, 4)] + common) + Data(part.name.utf8) + part.bytes
    }
    let end = little([
        (0x0605_4B50, 4), (0, 4), (parts.count, 2), (parts.count, 2), (directory.count, 4), (file.count, 4), (0, 2),
    ])
    return file + directory + end
}

/// A cell of a sheet, stored as Excel stores it.
enum SheetCell: ExpressibleByStringLiteral {
    case text(String)
    /// A number, or a date as the number of days.
    case number(Int)

    init(stringLiteral value: String) { self = .text(value) }

    fileprivate var xml: String {
        switch self {
        case .text(let text):
            "<c t='inlineStr'><is><t>\(text.replacing("&", with: "&amp;"))</t></is></c>"
        case .number(let number): "<c><v>\(number)</v></c>"
        }
    }
}

/// The bytes of a workbook with one tab that holds these cells.
func workbookFile(cells: [[SheetCell]]) -> Data {
    let rows = cells.map { "<row>\($0.map(\.xml).joined())</row>" }.joined()
    return workbookFile(sheet: Data(sheetXML(rows: rows).utf8))
}
