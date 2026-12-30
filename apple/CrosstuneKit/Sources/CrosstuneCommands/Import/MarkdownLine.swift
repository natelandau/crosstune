import CrosstuneVocabulary

/// A line of a pasted Markdown text, ready for the package that finds the tables.
///
/// The package goes into nested marks by recursion, so one short line with many of them can end the
/// app. It gets an outline of each line, in which `x` stands for the signs of marks. What stays is
/// all that places a table: the cuts, the dividers, and the blocks of code and HTML that hide one.
struct MarkdownLine {
    /// The trimmed line, or an empty one that was put in.
    let written: ScalarText
    /// The bytes that hold the cells, with a `|` in front. Nil for a line with no cells.
    let row: [UInt8]?
    /// What the package reads, with one byte for each byte of `row`.
    let outline: [UInt8]

    /// The lines of a text, without those that would stop the package from finding a table.
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    static func lines(of text: String) throws -> [MarkdownLine] {
        var lines: [MarkdownLine] = []
        var check = CancellationCheck()
        for written in importLines(of: text).lazy.map({ $0.trimmedSpaces() }) {
            try check.step()
            guard !isLeftOut(written) else { continue }
            let line = MarkdownLine(written)
            // Without an empty line between, a list line above a table hides the table
            if let last = lines.last, !last.written.isEmpty, !written.isEmpty, (last.row == nil) != (line.row == nil) {
                lines.append(MarkdownLine([]))
            }
            lines.append(line)
        }
        return lines
    }

    private init(_ written: ScalarText) {
        self.written = written
        let hasCells = written.indices.contains {
            written[$0] == "|" && ($0 == written.startIndex || written[$0 - 1] != "\\")
        }
        if hasCells {
            let row = Self.withWideEmptyCells(
                Array(String(scalars: written.first == "|" ? written : ["|"] + written).utf8))
            self.row = row
            outline = Self.outline(ofRow: row)
            canBeDivider = Self.isDivider(outline)
        } else {
            row = nil
            outline = Self.outline(ofText: written)
            canBeDivider = false
        }
    }

    /// Whether the line is the `---` and `:-:` between the names and the rows of a table, when the line
    /// above it has as many cells.
    let canBeDivider: Bool

    private static func isDivider(_ outline: [UInt8]) -> Bool {
        let (bar, dash, colon) = (UInt8(ascii: "|"), UInt8(ascii: "-"), UInt8(ascii: ":"))
        // The spaces of the package, with the vertical tab and the form feed
        let isSpace = { (byte: UInt8) in byte == 0x20 || byte == 0x09 || byte == 0x0B || byte == 0x0C }
        guard outline.allSatisfy({ $0 == bar || $0 == dash || $0 == colon || isSpace($0) }) else { return false }
        let cells = outline.last == bar ? outline.dropFirst().dropLast() : outline.dropFirst()
        return cells.split(separator: bar, omittingEmptySubsequences: false).allSatisfy { cell in
            var dashes = cell.drop(while: isSpace)
            while let last = dashes.last, isSpace(last) { dashes.removeLast() }
            if dashes.first == colon { dashes.removeFirst() }
            if dashes.last == colon { dashes.removeLast() }
            return !dashes.isEmpty && dashes.allSatisfy { $0 == dash }
        }
    }

    /// How many cells the line has. A `|` at its end only closes the last one.
    var cellCount: Int {
        guard row != nil else { return 0 }
        let bar = UInt8(ascii: "|")
        return outline.dropLast().count { $0 == bar }
    }

    /// The bytes of each cell, without the spaces around it. An empty cell can have some left.
    var cells: [ArraySlice<UInt8>] {
        guard let row else { return [] }
        let bars = outline.indices.filter { outline[$0] == UInt8(ascii: "|") }
        return zip(bars, bars.dropFirst() + [row.count]).compactMap { start, end in
            // A `|` at the end only closes the last cell
            start + 1 < row.count ? row[(start + 1)..<end] : nil
        }
    }

    /// The row with two spaces or more in each empty cell. The package takes less than that for a
    /// cell that spans columns, and then looks through all the ones before it.
    private static func withWideEmptyCells(_ row: [UInt8]) -> [UInt8] {
        let bar = UInt8(ascii: "|")
        var wide: [UInt8] = []
        wide.reserveCapacity(row.count)
        for byte in row {
            if byte == bar {
                let isEmpty = wide.last == bar
                let hasOneSpace = wide.count >= 2 && wide[wide.count - 2] == bar && [0x20, 0x09].contains(wide.last)
                if isEmpty || hasOneSpace { wide += [0x20, 0x20] }
            }
            wide.append(byte)
        }
        return wide
    }

    /// The bytes of a line with cells, without its marks.
    private static func outline(ofRow row: [UInt8]) -> [UInt8] {
        var outline = withoutMarks(row)
        for index in row.indices.dropFirst()
        where row[index] == UInt8(ascii: "|") && row[index - 1] == UInt8(ascii: "\\") {
            outline[index] = UInt8(ascii: "x")
        }
        return outline
    }

    /// A line with no cells, without its marks. The `x` in front keeps it from being a list or a
    /// quote, which can be nested too. Neither can hide a table below it.
    private static func outline(ofText text: ScalarText) -> [UInt8] {
        let bytes = Array(String(scalars: text).utf8)
        // These two are never read for marks
        if bytes.starts(with: "~~~".utf8) || bytes.starts(with: "<![CDATA[".utf8) { return bytes }
        // With another backtick in it, this is a line of text
        if bytes.starts(with: "```".utf8) { return withoutMarks(bytes, keeping: "`") }
        let outline = withoutMarks(bytes)
        return bytes.isEmpty || text.first == "<" ? outline : [UInt8(ascii: "x")] + outline
    }

    private static func withoutMarks(_ bytes: [UInt8], keeping kept: Unicode.Scalar? = nil) -> [UInt8] {
        let marks = (["*", "_", "~", "[", "`", "^", "\"", "\\"] as Set<Unicode.Scalar>).subtracting(
            kept.map { [$0] } ?? [])
        return withoutCostlySigns(bytes, outline: bytes.map { marks.contains(Unicode.Scalar($0)) ? x : $0 })
    }

    /// The outline without the signs that the package uses very much memory for when a line is full of
    /// them. What stays places something: a `<` or `!` that starts a block of HTML, and one of each end
    /// of such a block.
    private static func withoutCostlySigns(_ bytes: [UInt8], outline: [UInt8]) -> [UInt8] {
        let isRow = bytes.first == UInt8(ascii: "|")
        var outline = outline
        var canEndHTML = true
        // The two brackets of the first `]]>`
        var bracketsOfEnd: ClosedRange<Int>?
        for index in bytes.indices {
            switch Unicode.Scalar(bytes[index]) {
            // In a tag, a `%` is wrong wherever one of these is, and a `"` wherever a `<` is
            case "!" where index > 1 || bytes[0] != UInt8(ascii: "<"), "&": outline[index] = UInt8(ascii: "%")
            case "]":
                if bracketsOfEnd == nil, bytes[index...].starts(with: "]]>".utf8) {
                    bracketsOfEnd = index...(index + 1)
                }
                if bracketsOfEnd?.contains(index) != true { outline[index] = UInt8(ascii: "%") }
            case "<" where index > 0:
                if canEndHTML, isEndOfHTML(bytes[index...]) {
                    canEndHTML = false
                } else {
                    // A line full of `"` is slow too, and one is enough for a run
                    let isInRun = index > 1 && bytes[index - 1] == bytes[index]
                    outline[index] = isInRun ? x : UInt8(ascii: "\"")
                }
            // A row never starts a tag
            case ".", "'": if isRow { outline[index] = x }
            default: break
            }
        }
        return outline
    }

    private static let x = UInt8(ascii: "x")

    /// Whether the text starts with a tag that ends a block of HTML which goes on past an empty line.
    private static func isEndOfHTML(_ text: ArraySlice<UInt8>) -> Bool {
        let start = text.prefix(11).map { Unicode.Scalar($0) }
        return ["</script>", "</pre>", "</style>", "</textarea>"].contains { start.hasWord($0, at: 0) }
    }

    /// Whether the line is the start or end of a block of code, or holds only one `|`.
    private static func isLeftOut(_ line: ScalarText) -> Bool {
        guard let first = line.first else { return false }
        if first == "|" { return line.count == 1 }
        guard first == "`" || first == "~" else { return false }
        let afterFence = line.drop { $0 == first }
        return line.count - afterFence.count >= 3
            && afterFence.trimmedSpaces().allSatisfy { $0 != "`" && $0 != "~" && !isECMAScriptSpace($0) }
    }
}
