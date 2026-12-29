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
            guard let id = element.relationshipID else { throw .notAWorkbook }
            sheets.append(
                Sheet(
                    name: element.attributes["name"] ?? "",
                    isHidden: ["hidden", "veryHidden"].contains(element.attributes["state"]), relationshipID: id))
        }
    }
}

/// Reads the strings that cells name by their number.
final class SharedStringsReader: WorkbookPartReader {
    /// As many as the cells that a workbook can have.
    private static let countLimit = 1_000_000

    private(set) var strings: [String] = []
    private var string = RichText()

    func startElement(_ element: WorkbookElement) {
        if Self.isString(element.name, parents: element.parents) { string = RichText() }
        string.startElement(element.name, parents: element.parents, in: "si")
    }

    func addText(_ text: String) { string.addText(text) }

    func endElement(_ name: String, parents: [String]) throws(WorkbookError) {
        string.endElement(name)
        guard Self.isString(name, parents: parents) else { return }
        guard strings.count < Self.countLimit else { throw .tooLarge }
        // Very many cells can name one string, and none of them should look through a long blank one
        strings.append(string.text.unicodeScalars.allSatisfy(isECMAScriptSpace) ? "" : string.text)
    }

    /// Only an `si` directly in the root. One inside another would give the same long text again.
    private static func isString(_ name: String, parents: [String]) -> Bool { name == "si" && parents.count == 1 }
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

/// Reads the part that holds the cells of a tab.
final class SheetReader: WorkbookPartReader {
    /// Up to `IV`, the last column of an old Excel file.
    static let columnLimit = 256

    private(set) var rows: [[String]] = []
    private(set) var size: TableSize

    private let sharedStrings: [String]
    /// The numbers of the styles that show a date.
    private let dateStyles: Set<Int>
    private let dates: DateReader
    /// How many tabs name the part. Its cells count once for each.
    private let tabCount: Int

    private var row = Array(repeating: "", count: columnLimit)
    private var rowLength = 0
    /// More than ``rowLength`` when several cells have the same place.
    private var filledCellCount = 0
    private var isInRow = false
    private var nextColumn = 0
    private var cell: Cell?

    private struct Cell {
        let column: Int
        let kind: String
        let style: Int?
        var value = ""
        var isInValue = false
        var string = RichText()
    }

    /// `size` is the size of the parts before this one.
    init(sharedStrings: [String], dateStyles: Set<Int>, date1904: Bool, tabCount: Int, size: TableSize) {
        self.sharedStrings = sharedStrings
        self.dateStyles = dateStyles
        dates = DateReader(dayOrder: nil, date1904: date1904)
        self.tabCount = tabCount
        self.size = size
    }

    func startElement(_ element: WorkbookElement) {
        switch element.name {
        case "row" where element.parents.last == "sheetData":
            isInRow = true
            nextColumn = 0
        case "c" where isInRow && element.parents.last == "row":
            let column = element.attributes["r"].flatMap(Self.column) ?? nextColumn
            nextColumn = min(column, Self.columnLimit) + 1
            cell = Cell(
                column: column, kind: element.attributes["t"] ?? "n",
                style: element.attributes["s"].flatMap { Int($0) })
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

        size.addText(text, count: tabCount)
        guard !size.isTooLarge else { throw .tooLarge }
        row[cell.column] = text
        rowLength = max(rowLength, cell.column + 1)
        filledCellCount += 1
        // One row can hold all the cells of the part
        guard !size.isTooLarge(withCells: filledCellCount * tabCount) else { throw .tooLarge }
    }

    private func endRow() throws(WorkbookError) {
        isInRow = false
        guard rowLength > 0 else { return }
        size.addCells(max(rowLength, filledCellCount) * tabCount)
        guard !size.isTooLarge else { throw .tooLarge }
        rows.append(Array(row[..<rowLength]))
        for column in 0..<rowLength { row[column] = "" }
        rowLength = 0
        filledCellCount = 0
    }

    private func text(of cell: Cell) throws(WorkbookError) -> String {
        let trimmed = trimmedText(cell.value)
        switch cell.kind {
        case "n":
            let number = displayedNumber(trimmed)
            guard let style = cell.style, dateStyles.contains(style) else { return number }
            return dates.date(Array(number.unicodeScalars)[...]) ?? number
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
        case "d": return String(scalars: cell.value.unicodeScalars.prefix { $0 != "T" })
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
