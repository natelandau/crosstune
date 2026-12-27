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
        #expect(throws: WorkbookError.notAWorkbook) { try Workbook.read(data) }
    }
}

private enum HostileSheet: CaseIterable {
    case cutOffCompressedPart, documentTypeInUTF16, documentTypeInADeclaredEncoding, deepElements, manyAttributes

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
        case .deepElements:
            return Data((String(repeating: "<a>", count: 5_000) + String(repeating: "</a>", count: 5_000)).utf8)
        case .manyAttributes:
            let attributes = (0..<20_000).map { "a\($0)='1'" }.joined(separator: " ")
            return Data(sheetXML(rows: "<row \(attributes)/>").utf8)
        }
    }
}
