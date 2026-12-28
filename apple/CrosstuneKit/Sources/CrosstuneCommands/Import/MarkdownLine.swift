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
    static func lines(of text: String) -> [MarkdownLine] {
        var lines: [MarkdownLine] = []
        for written in importLines(of: text).map({ $0.trimmedSpaces() }) where !isLeftOut(written) {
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
        } else {
            row = nil
            outline = Self.outline(ofText: written)
        }
    }

    /// Whether the line can be the `---` and `:-:` between the names and the rows of a table.
    var canBeDivider: Bool {
        row != nil && outline.contains(UInt8(ascii: "-"))
            && outline.allSatisfy { ["|", "-", ":", " ", "\t"].contains(Unicode.Scalar($0)) }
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
        if bytes.isEmpty || text.first == "<" { return withoutMarks(bytes) }
        // The package uses very much memory for a `<` or `&`. Only a `>` can end a block of HTML.
        return [UInt8(ascii: "x")] + (bytes.contains(UInt8(ascii: ">")) ? withoutMarks(bytes) : [])
    }

    private static func withoutMarks(_ bytes: [UInt8], keeping kept: Unicode.Scalar? = nil) -> [UInt8] {
        let marks = (["*", "_", "~", "[", "`", "^", "\"", "\\"] as Set<Unicode.Scalar>).subtracting(
            kept.map { [$0] } ?? [])
        return bytes.map { marks.contains(Unicode.Scalar($0)) ? UInt8(ascii: "x") : $0 }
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
