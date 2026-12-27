import Foundation

/// The cells of an Excel file. The rules for reading one are in `fixtures/import/README.md`, which
/// the web client follows too.
public struct Workbook: Equatable, Sendable {
    /// One visible sheet of the file.
    public struct Tab: Equatable, Sendable {
        public let name: String
        /// The text of each cell. A row ends at its last cell with text, and a row with none is left
        /// out.
        public let rows: [[String]]

        public init(name: String, rows: [[String]]) {
            self.name = name
            self.rows = rows
        }
    }

    public let tabs: [Tab]
    /// Whether a number of days counts from 1904, which ``ImportTable`` needs to read a date.
    public let date1904: Bool

    public init(tabs: [Tab], date1904: Bool) {
        self.tabs = tabs
        self.date1904 = date1904
    }
}

/// Why an Excel file was refused. No case holds anything from the file.
public enum WorkbookError: Error, Equatable, Sendable {
    case passwordProtected
    /// Not an `.xlsx` file, or a damaged one.
    case notAWorkbook
    /// It unpacks to too many bytes, or has too many cells or too much text.
    case tooLarge
}

extension Workbook {
    private static let compoundFileStart = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
    private static let encryptedPackageName = Data("EncryptedPackage".utf16.flatMap { [UInt8($0 & 0xFF), 0] })

    /// Reads the bytes of an Excel file. A file from a stranger can be made to fill the memory, so
    /// the bytes, cells, and text are counted while they are read, and never taken from the file.
    ///
    /// - Throws: ``WorkbookError`` when the file is not a workbook that can be read, or is too large.
    public static func read(_ data: Data) throws(WorkbookError) -> Workbook {
        if data.starts(with: compoundFileStart) {
            throw data.range(of: encryptedPackageName) == nil ? .notAWorkbook : .passwordProtected
        }
        var package = try WorkbookPackage(data)
        let packageRelationships = try package.relationships(of: "")
        guard let workbookName = packageRelationships.first(where: { $0.isType("officeDocument") })?.target else {
            throw .notAWorkbook
        }
        let index = WorkbookIndexReader()
        try package.unpack(workbookName, with: index)
        let relationships = try package.relationships(of: workbookName)

        var relationshipsByID: [String: WorkbookRelationship] = [:]
        for relationship in relationships where relationshipsByID[relationship.id] == nil {
            relationshipsByID[relationship.id] = relationship
        }
        var sheets: [(name: String, part: String)] = []
        for sheet in index.sheets where !sheet.isHidden {
            guard let relationship = relationshipsByID[sheet.relationshipID] else { throw .notAWorkbook }
            if relationship.isType("worksheet") { sheets.append((sheet.name, relationship.target)) }
        }
        guard !sheets.isEmpty else { throw .notAWorkbook }

        let strings = SharedStringsReader()
        if let part = relationships.first(where: { $0.isType("sharedStrings") })?.target {
            try package.unpack(part, with: strings)
        }

        let tabCounts = Dictionary(sheets.map { ($0.part, 1) }, uniquingKeysWith: +)
        var usage = CellUsage()
        var rowsByPart: [String: [[String]]] = [:]
        try package.unpack(Set(tabCounts.keys)) { name, part throws(WorkbookError) in
            let reader = SheetReader(sharedStrings: strings.strings, tabCount: tabCounts[name] ?? 1, usage: usage)
            try parse(part, with: reader)
            usage = reader.usage
            rowsByPart[name] = reader.rows
        }
        return Workbook(
            tabs: sheets.map { Tab(name: $0.name, rows: rowsByPart[$0.part] ?? []) }, date1904: index.date1904)
    }
}
