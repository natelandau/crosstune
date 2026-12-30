/// Reads the part that says how cells show their values, to tell a date from another number.
final class WorkbookStylesReader: WorkbookPartReader {
    /// The formats for a date that every workbook has without naming them. The ones after 22 are for
    /// East Asian languages.
    private static let dateFormats: Set<String> = Set(
        [14...17, 22...22, 27...31, 34...36, 50...54, 57...58].joined().map(String.init))

    /// The number format of each style, by the number that a cell names the style with.
    private var formats: [String] = []
    private var ownDateFormats: Set<String> = []

    /// The numbers of the styles that show a date.
    var dateStyles: Set<Int> {
        let dateFormats = Self.dateFormats.union(ownDateFormats)
        return Set(formats.indices.filter { dateFormats.contains(formats[$0]) })
    }

    func startElement(_ element: WorkbookElement) {
        switch (element.parents.last, element.name) {
        case ("cellXfs", "xf"):
            formats.append(element.attributes["numFmtId"] ?? "")
        case ("numFmts", "numFmt"):
            if let format = element.attributes["numFmtId"], let code = element.attributes["formatCode"],
                Self.showsDate(code)
            {
                ownDateFormats.insert(format)
            }
        default: break
        }
    }

    /// Whether the code of a format holds a day or a year. A month alone has the letter of a minute.
    private static func showsDate(_ code: String) -> Bool {
        var end: Unicode.Scalar?
        var isLiteral = false
        for sign in code.unicodeScalars {
            if isLiteral {
                isLiteral = false
            } else if let closing = end {
                if sign == closing { end = nil }
            } else {
                switch sign {
                case "\"": end = "\""
                case "[": end = "]"
                case "\\", "_", "*": isLiteral = true
                case "d", "D", "y", "Y": return true
                default: break
                }
            }
        }
        return false
    }
}
