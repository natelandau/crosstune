import CrosstuneVocabulary

/// Reads the part that lists the sheets of a workbook.
final class WorkbookIndexReader: WorkbookPartReader {
    struct Sheet {
        let name: String
        let isHidden: Bool
        let relationshipID: String
    }

    private(set) var sheets: [Sheet] = []
    private(set) var date1904 = false

    func startElement(_ element: WorkbookElement) throws(WorkbookError) {
        if element.parents.isEmpty, element.name != "workbook" { throw .notAWorkbook }
        if element.name == "workbookPr" {
            date1904 = ["1", "true"].contains(element.attributes["date1904"])
        } else if element.name == "sheet", element.parents.last == "sheets" {
            guard let id = element.attribute("id", inNamespaceEnding: "/relationships") else { throw .notAWorkbook }
            sheets.append(
                Sheet(
                    name: element.attributes["name"] ?? "",
                    isHidden: ["hidden", "veryHidden"].contains(element.attributes["state"]), relationshipID: id))
        }
    }
}

/// Reads the strings that cells name by their number.
final class SharedStringsReader: WorkbookPartReader {
    private(set) var strings: [String] = []
    private var string = RichText()

    func startElement(_ element: WorkbookElement) {
        if element.name == "si" { string = RichText() }
        string.startElement(element.name, parents: element.parents, in: "si")
    }

    func addText(_ text: String) { string.addText(text) }

    func endElement(_ name: String, parents: [String]) {
        string.endElement(name)
        if name == "si" { strings.append(string.text) }
    }
}

/// The text of an `si` or `is` element: its own `t` elements and those of its runs, and not the
/// reading aid that Japanese text can have.
private struct RichText {
    private(set) var text = ""
    private var openText: String?

    mutating func startElement(_ name: String, parents: [String], in container: String) {
        guard name == "t" else { return }
        let holder = parents.last == "r" ? parents.dropLast().last : parents.last
        if holder == container { openText = "" }
    }

    mutating func addText(_ text: String) { openText?.append(text) }

    mutating func endElement(_ name: String) {
        guard name == "t", let written = openText else { return }
        text += withoutEscapes(written)
        openText = nil
    }
}

/// How many cells and characters were read, counted for all tabs together.
struct CellUsage {
    private static let cellLimit = 1_000_000
    private static let characterLimit = 20_000_000

    private var cells = 0
    private var characters = 0

    mutating func add(cells: Int = 0, characters: Int = 0) throws(WorkbookError) {
        self.cells += cells
        self.characters += characters
        guard self.cells <= Self.cellLimit, self.characters <= Self.characterLimit else { throw .tooLarge }
    }
}

/// Reads the part that holds the cells of a tab.
final class SheetReader: WorkbookPartReader {
    private static let characterLimitOfCell = 50_000
    /// Up to `IV`, the last column of an old Excel file.
    private static let columnLimit = 256

    private(set) var rows: [[String]] = []
    private(set) var usage: CellUsage

    private let sharedStrings: [String]
    /// How many tabs name the part. Its cells count once for each.
    private let tabCount: Int

    private var row = Array(repeating: "", count: columnLimit)
    private var rowLength = 0
    private var isInRow = false
    private var nextColumn = 0
    private var cell: Cell?

    private struct Cell {
        let column: Int
        let kind: String
        var value = ""
        var isInValue = false
        var string = RichText()
    }

    /// `usage` is what the parts before this one used.
    init(sharedStrings: [String], tabCount: Int, usage: CellUsage) {
        self.sharedStrings = sharedStrings
        self.tabCount = tabCount
        self.usage = usage
    }

    func startElement(_ element: WorkbookElement) {
        switch element.name {
        case "row" where element.parents.last == "sheetData":
            isInRow = true
            nextColumn = 0
        case "c" where isInRow && element.parents.last == "row":
            let column = element.attributes["r"].flatMap(Self.column) ?? nextColumn
            nextColumn = min(column, Self.columnLimit) + 1
            cell = Cell(column: column, kind: element.attributes["t"] ?? "n")
        case "v" where element.parents.last == "c":
            cell?.isInValue = true
        default:
            cell?.string.startElement(element.name, parents: element.parents, in: "is")
        }
    }

    func addText(_ text: String) {
        if cell?.isInValue == true { cell?.value += text } else { cell?.string.addText(text) }
    }

    func endElement(_ name: String, parents: [String]) throws(WorkbookError) {
        switch name {
        case "v": cell?.isInValue = false
        case "c" where parents.last == "row": try endCell()
        case "row" where parents.last == "sheetData": try endRow()
        default: cell?.string.endElement(name)
        }
    }

    private func endCell() throws(WorkbookError) {
        guard let cell else { return }
        self.cell = nil
        guard cell.column < Self.columnLimit else { return }
        let text = try text(of: cell)
        guard text.unicodeScalars.contains(where: { !isECMAScriptSpace($0) }) else { return }

        let characters = text.utf16.count
        guard characters <= Self.characterLimitOfCell else { throw .tooLarge }
        try usage.add(characters: characters * tabCount)
        row[cell.column] = text
        rowLength = max(rowLength, cell.column + 1)
    }

    private func endRow() throws(WorkbookError) {
        isInRow = false
        guard rowLength > 0 else { return }
        try usage.add(cells: rowLength * tabCount)
        rows.append(Array(row[..<rowLength]))
        for column in 0..<rowLength { row[column] = "" }
        rowLength = 0
    }

    private func text(of cell: Cell) throws(WorkbookError) -> String {
        let trimmed = trimmedText(cell.value)
        switch cell.kind {
        case "n": return displayedNumber(trimmed)
        case "s":
            if trimmed.isEmpty { return "" }
            guard trimmed.unicodeScalars.allSatisfy(\.isASCIIDigit), let number = Int(trimmed),
                sharedStrings.indices.contains(number)
            else { throw .notAWorkbook }
            return sharedStrings[number]
        case "inlineStr": return cell.string.text
        case "str": return withoutEscapes(cell.value)
        case "b":
            switch String(scalars: trimmed.unicodeScalars.map(\.asciiLowercased)) {
            case "1", "true": return "TRUE"
            case "0", "false": return "FALSE"
            default: return ""
            }
        case "d": return String(cell.value.prefix { $0 != "T" })
        case "e": return ""
        default: throw .notAWorkbook
        }
    }

    /// The number of the column that the letters of a reference such as `AB3` name. The first is 0.
    private static func column(_ reference: String) -> Int? {
        var column = 0
        for letter in reference.utf8 {
            let uppercased = letter & 0xDF
            guard (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(uppercased) else { break }
            column = min(column * 26 + Int(uppercased - UInt8(ascii: "A")) + 1, columnLimit + 1)
        }
        return column > 0 ? column - 1 : nil
    }
}
