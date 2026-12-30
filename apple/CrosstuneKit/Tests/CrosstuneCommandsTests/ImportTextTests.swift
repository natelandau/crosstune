import Foundation
import Testing

@testable import CrosstuneCommands

private struct TextFileCase: Decodable, CustomTestStringConvertible, Sendable {
    let name: String
    let bytes: Data
    let text: String

    var testDescription: String { name }
}

private let textFileCases: [TextFileCase] = importCases("text-files.json")

struct ImportTextTests {
    @Test(arguments: textFileCases)
    fileprivate func decodesTheSharedFile(_ fixture: TextFileCase) {
        #expect(Array(ImportText.decode(fixture.bytes).unicodeScalars) == Array(fixture.text.unicodeScalars))
    }

    /// One replacement character for all that is left at the end, as the web client's decoder gives.
    @Test(
        arguments: [
            ([0xFF, 0xFE, 0x41, 0x00, 0x42], "A\u{FFFD}"),
            ([0xFE, 0xFF, 0x00, 0x41, 0x42], "A\u{FFFD}"),
            ([0xFF, 0xFE, 0x41, 0x00, 0x3D, 0xD8, 0x42], "A\u{FFFD}"),
        ] as [([UInt8], String)])
    func endsAnOddLengthUTF16FileWithAReplacementCharacter(_ bytes: [UInt8], _ text: String) {
        #expect(ImportText.decode(Data(bytes)) == text)
    }
}
