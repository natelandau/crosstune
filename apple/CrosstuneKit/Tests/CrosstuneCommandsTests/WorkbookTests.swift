import Foundation
import Testing

@testable import CrosstuneCommands

private struct WorkbookCase: Decodable, CustomTestStringConvertible, Sendable {
    struct Expected: Decodable, Sendable {
        struct Tab: Decodable, Sendable {
            let name: String
            let rows: [[String]]
        }

        let tabs: [Tab]?
        let date1904: Bool?
        let error: String?
    }

    let name: String
    let file: String
    let expected: Expected

    var testDescription: String { name }
}

private let workbookCases: [WorkbookCase] = importCases("workbooks.json")

extension WorkbookError {
    fileprivate var sharedName: String {
        switch self {
        case .passwordProtected: "password_protected"
        case .notAWorkbook: "not_a_workbook"
        case .tooLarge: "too_large"
        }
    }
}

struct WorkbookTests {
    @Test(arguments: workbookCases)
    fileprivate func readsTheSharedWorkbook(_ fixture: WorkbookCase) throws {
        let data = try importFile("workbooks/\(fixture.file)")
        if let error = fixture.expected.error {
            let thrown = #expect(throws: WorkbookError.self) { try Workbook.read(data) }
            #expect(thrown?.sharedName == error)
            return
        }
        let workbook = try Workbook.read(data)
        let tabs = try #require(fixture.expected.tabs)
        #expect(workbook.tabs == tabs.map { Workbook.Tab(name: $0.name, rows: $0.rows) })
        #expect(workbook.date1904 == fixture.expected.date1904)
    }

    /// A reader that trusts these parts takes minutes, fills the memory, or expands an entity.
    @Test(arguments: HostileSheet.allCases)
    fileprivate func refusesAHostileSheet(_ sheet: HostileSheet) {
        let data = workbookFile(sheet: sheet.part, isDeflated: sheet == .cutOffCompressedPart)
        #expect(throws: sheet.error) { try Workbook.read(data) }
    }

    @Test(arguments: UnusualSheet.allCases)
    fileprivate func opensAnUnusualSheet(_ sheet: UnusualSheet) throws {
        #expect(try Workbook.read(workbookFile(sheet: Data(sheet.xml.utf8))).tabs.map(\.rows) == [[["1"]]])
    }

    /// Each part name repeats the folder, so a small file could make a reader build gigabytes of them.
    @Test func refusesVeryManyRelationshipsUnderAVeryLongFolder() {
        let data = workbookFile(
            sheet: Data(sheetXML(rows: "").utf8), folder: String(repeating: "a/", count: 29_000) + "a",
            moreRelationships: String(repeating: "<Relationship Id='c' Type='t' Target='p'/>", count: 2_000))
        #expect(throws: WorkbookError.tooLarge) { try Workbook.read(data) }
    }

    @Test(arguments: PackageLimit.allCases)
    fileprivate func refusesAPackageOnlyOverItsLimit(_ limit: PackageLimit) throws {
        #expect(try Workbook.read(limit.file(isOver: false)).tabs.map(\.rows) == [[["1"]]])
        #expect(throws: WorkbookError.tooLarge) { try Workbook.read(limit.file(isOver: true)) }
    }

    /// A reader that goes through a long name or many prefixes again for each element takes minutes.
    @Test(.timeLimit(.minutes(1)), arguments: SlowWorkbook.allCases)
    fileprivate func opensAWorkbookWithManyElements(_ workbook: SlowWorkbook) throws {
        #expect(try Workbook.read(workbook.file).tabs.isEmpty == false)
    }

    /// Strings inside each other would each give the same long text again.
    @Test func readsAStringOnlyDirectlyInTheList() {
        let nested = String(repeating: "<si>", count: 98) + "<t>\(String(repeating: " ", count: 1_000_000))a</t>"
        let data = workbookFile(
            sheet: Data(sheetXML(rows: "<row><c t='s'><v>1</v></c></row>").utf8),
            sharedStrings: nested + String(repeating: "</si>", count: 98))
        #expect(throws: WorkbookError.notAWorkbook) { try Workbook.read(data) }
    }

    @Test func countsEachCellWithAValueInOnePlace() {
        let cells = String(repeating: "<c r='A1'><v>1</v></c>", count: 1_001)
        let data = workbookFile(sheet: Data(sheetXML(rows: "<row>\(cells)</row>").utf8), tabCount: 1_000)
        #expect(throws: WorkbookError.tooLarge) { try Workbook.read(data) }
    }

    @Test func opensASheetWithVeryManyFormattedCellsThatAreEmpty() throws {
        let row = "<row>\(String(repeating: "<c s='1'/>", count: 200))</row>"
        let tunes = ["Lost Girl", "Red Bird"]
        let rows = tunes.map { "<row><c t='str'><v>\($0)</v></c></row>" } + repeatElement(row, count: 5_001)
        let workbook = try Workbook.read(workbookFile(sheet: Data(sheetXML(rows: rows.joined()).utf8)))
        #expect(workbook.tabs.map(\.rows) == [tunes.map { [$0] }])
    }

    /// No sheet can use more strings than this.
    @Test func refusesMoreSharedStringsThanCells() {
        let data = workbookFile(
            sheet: Data(sheetXML(rows: "").utf8), sharedStrings: String(repeating: "<si/>", count: 1_000_001))
        #expect(throws: WorkbookError.tooLarge) { try Workbook.read(data) }
    }

    /// Each cell that names a long blank string is empty, and must not cost a look through it.
    @Test(.timeLimit(.minutes(1))) func readsManyCellsWithOneLongBlankString() throws {
        let cells = String(repeating: "<c t='s'><v>0</v></c>", count: 200)
        let data = workbookFile(
            sheet: Data(sheetXML(rows: String(repeating: "<row>\(cells)</row>", count: 50)).utf8),
            sharedStrings: "<si><t>\(String(repeating: " ", count: 1_000_000))</t></si>")
        #expect(try Workbook.read(data).tabs.map(\.rows) == [[]])
    }

    /// `styles` as the part with the formats has them, each used by one cell with the same number.
    private func workbook(number: String, formats: [String], custom: String = "", isFrom1904: Bool = false) -> Data {
        let cells = formats.indices.map { "<c s='\($0)'><v>\(number)</v></c>" }.joined()
        let used = formats.map { "<xf numFmtId='\($0)'/>" }.joined()
        let types = relationshipsNamespace
        return workbookFile(
            sheet: Data(sheetXML(rows: "<row>\(cells)</row>").utf8),
            moreRelationships: "<Relationship Id='c' Type='\(types)/styles' Target='styles.xml'/>",
            workbook: "<workbook xmlns:r='\(types)'><workbookPr date1904='\(isFrom1904 ? 1 : 0)'/>"
                + "<sheets><sheet name='Tunes' r:id='a'/></sheets></workbook>",
            styles: """
                <styleSheet><numFmts>\(custom)</numFmts><cellStyleXfs><xf numFmtId='14'/></cellStyleXfs>
                <cellXfs>\(used)</cellXfs><dxfs><dxf><numFmt numFmtId='200' formatCode='yyyy'/></dxf></dxfs></styleSheet>
                """)
    }

    @Test func givesADateWhereExcelShowsOne() throws {
        let custom = """
            <numFmt numFmtId='164' formatCode='[$-409]d\\-mmm\\-yy;@'/>
            <numFmt numFmtId='165' formatCode='0.0 "days"'/>
            <numFmt numFmtId='166' formatCode='[Red]0.0'/>
            <numFmt numFmtId='167' formatCode='YYYY\\-MM\\-DD'/>
            """
        // The last three are a time, a format that no part has, and General.
        let data = workbook(
            number: "44960.5", formats: ["14", "22", "164", "167", "165", "166", "200", "20", "0"], custom: custom)
        let date = "2023-02-03"
        let number = "44960.5"
        #expect(
            try Workbook.read(data).tabs.map(\.rows)
                == [[[date, date, date, date, number, number, number, number, number]]])
    }

    @Test(arguments: [
        (number: "43586", isFrom1904: true, text: "2023-05-02"), (number: "2019", isFrom1904: false, text: "2019"),
    ])
    func readsTheNumberOfADateCellAsADateColumnDoes(number: String, isFrom1904: Bool, text: String) throws {
        let data = workbook(number: number, formats: ["14"], isFrom1904: isFrom1904)
        #expect(try Workbook.read(data).tabs.map(\.rows) == [[[text]]])
    }

    /// The formats only change how a number shows.
    @Test(arguments: [String?.none, "<styleSheet>"])
    func opensAWorkbookWhosePartWithFormatsCannotBeRead(styles: String?) throws {
        let data = workbookFile(
            sheet: Data(sheetXML(rows: "<row><c s='0'><v>1</v></c></row>").utf8),
            moreRelationships: "<Relationship Id='c' Type='\(relationshipsNamespace)/styles' Target='styles.xml'/>",
            styles: styles)
        #expect(try Workbook.read(data).tabs.map(\.rows) == [[["1"]]])
    }

    @Test(arguments: [
        (
            "a text with very many quotes", String(repeating: "'\"", count: 10_000),
            String(repeating: "'\"", count: 10_000)
        ),
        ("a null character", "Lost_x0000_Girl", "Lost\u{FFFD}Girl"),
    ])
    func readsTheTextOfACell(_ name: String, _ written: String, _ expected: String) throws {
        let workbook = try Workbook.read(workbookFile(cells: [[.text(written)]]))
        #expect(workbook.tabs.map(\.rows) == [[[expected]]])
    }
}

private enum HostileSheet: CaseIterable {
    case cutOffCompressedPart, documentTypeInUTF16, documentTypeInADeclaredEncoding, documentTypeAfterTwoDeclarations
    case deepElements, manyAttributes, manyNamespaces

    var error: WorkbookError {
        switch self {
        case .deepElements, .manyAttributes, .manyNamespaces: .tooLarge
        default: .notAWorkbook
        }
    }

    var part: Data {
        let documentType = "<!DOCTYPE worksheet [<!ENTITY tune 'Lost Girl'>]>\(sheetXML(rows: "<row/>"))"
        switch self {
        case .cutOffCompressedPart:
            // One stored block that says it has 65,535 bytes
            return Data([0x01, 0xFF, 0xFF, 0x00, 0x00]) + Data("<worksheet>".utf8)
        case .documentTypeInUTF16:
            return Data("<?xml version='1.0'?>\(documentType)".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        case .documentTypeInADeclaredEncoding:
            let written = documentType.replacing("!", with: "+ACE-")
            return Data("<?xml version='1.0' encoding='UTF-7'?>\(written)".utf8)
        case .documentTypeAfterTwoDeclarations:
            let written = documentType.replacing("!", with: "+ACE-")
            return Data("<?xml version='1.0'?><?xml version='1.0' encoding='UTF-7'?>\(written)".utf8)
        case .deepElements:
            return Data((String(repeating: "<a>", count: 5_000) + String(repeating: "</a>", count: 5_000)).utf8)
        case .manyNamespaces:
            let namespaces = (0..<400).map { "xmlns:n\($0)='u'" }.joined(separator: " ")
            let nested = String(repeating: "<a \(namespaces)>", count: 50)
            return Data((nested + String(repeating: "<b/>", count: 50_000) + String(repeating: "</a>", count: 50)).utf8)
        case .manyAttributes:
            let attributes = (0..<20_000).map { "a\($0)='1'" }.joined(separator: " ")
            return Data(sheetXML(rows: "<row \(attributes)/>").utf8)
        }
    }
}

/// Sheets with one cell, `1`, that few apps write but a reader must allow. The first ones are at a limit.
private enum UnusualSheet: CaseIterable {
    case attributes, namespaces, depth, quotesInAValue, accentInAPrefix

    var xml: String {
        let row = "<row><c><v>1</v></c></row>"
        let sheet = sheetXML(rows: row)
        func numbered(_ name: String, _ count: Int) -> String {
            (0..<count).map { " \(name)\($0)='u'" }.joined()
        }
        return switch self {
        case .attributes:
            sheet.replacing("<row>", with: "<row\(numbered("xmlns:n", 2))\(numbered("a", 256))>")
        case .namespaces:
            // The first two of each element do not count
            sheet.replacing("<worksheet>", with: "<worksheet\(numbered("xmlns:n", 1_002))>")
                .replacing("<sheetData>", with: "<sheetData\(numbered("xmlns:m", 2))>")
        case .depth:
            sheet.replacing(
                "<sheetData>",
                with: String(repeating: "<a>", count: 99) + String(repeating: "</a>", count: 99) + "<sheetData>")
        case .quotesInAValue:
            sheet.replacing("<row>", with: "<row a=\"\(String(repeating: "'", count: 10_000))\">")
        case .accentInAPrefix:
            "<é:worksheet xmlns:é='u'><é:sheetData><é:row><é:c><é:v>1</é:v></é:c></é:row></é:sheetData></é:worksheet>"
        }
    }
}

/// Workbooks with one cell, `1`, at a limit of the package and just over it.
private enum PackageLimit: CaseIterable {
    case entries, bytesInAPartName

    func file(isOver: Bool) -> Data {
        let extra = isOver ? 1 : 0
        let sheet = Data(sheetXML(rows: "<row><c><v>1</v></c></row>").utf8)
        switch self {
        case .entries:
            // The workbook has five entries of its own
            return workbookFile(sheet: sheet, moreEntries: (0..<9_995 + extra).map { "\($0)" })
        case .bytesInAPartName:
            // Only the names of parts to read count
            let unused = String(repeating: "a", count: 300)
            return workbookFile(
                sheet: sheet, sheetName: String(repeating: "\u{E9}", count: 126) + String(repeating: "a", count: extra),
                moreRelationships: "<Relationship Id='c' Type='t' Target='\(unused)'/>", moreEntries: ["xl/\(unused)"])
        }
    }
}

/// Small files that hold something long and very many elements that a reader compares with it.
private enum SlowWorkbook: CaseIterable {
    case manyPrefixes, typeThatEndsInMarks, elementNameThatEndsInMarks, namespaceThatEndsInMarks
    case textInManyPieces

    var file: Data {
        let sheet = Data(sheetXML(rows: "").utf8)
        func marks(_ count: Int) -> String { String(repeating: "\u{301}", count: count) }
        func workbook(_ namespaces: String, _ tabs: String) -> String {
            "<workbook xmlns:r='\(relationshipsNamespace)' \(namespaces)><sheets>\(tabs)</sheets></workbook>"
        }
        func repeated(_ text: String, _ count: Int) -> String { String(repeating: text, count: count) }
        switch self {
        case .manyPrefixes:
            let prefixes = (0..<250).map { "xmlns:p\($0)='u'" }.joined(separator: " ")
            let ids = (0..<250).map { "p\($0):id='a'" }.joined(separator: " ")
            let nested = repeated("<a xmlns:q='u'>", 96) + "<sheets>" + repeated("<sheet r:id='a' \(ids)/>", 2_000)
            return workbookFile(
                sheet: sheet,
                workbook: "<workbook xmlns:r='\(relationshipsNamespace)' \(prefixes)>\(nested)</sheets>"
                    + repeated("</a>", 96) + "</workbook>")
        case .typeThatEndsInMarks:
            return workbookFile(
                sheet: sheet,
                moreRelationships: "<Relationship Id='c' Type='t/worksheet\(marks(2_000_000))' Target='p'/>",
                workbook: workbook("", "<sheet r:id='a'/>" + repeated("<sheet r:id='c'/>", 1_000)))
        case .elementNameThatEndsInMarks:
            let name = "sheetData\(marks(20_000))"
            return workbookFile(
                sheet: Data("<worksheet><\(name)>\(repeated("<row/>", 100_000))</\(name)></worksheet>".utf8))
        case .namespaceThatEndsInMarks:
            return workbookFile(
                sheet: sheet,
                workbook: workbook(
                    "xmlns:z='u/relationships\(marks(2_000_000))'", repeated("<sheet z:id='a' r:id='a'/>", 1_000)))
        case .textInManyPieces:
            // The parser gives the text on each side of a comment on its own
            let text = repeated("<!---->\u{301}", 49_000)
            return workbookFile(
                sheet: Data(sheetXML(rows: repeated("<row><c t='str'><v>\(text)</v></c></row>", 20)).utf8))
        }
    }
}
