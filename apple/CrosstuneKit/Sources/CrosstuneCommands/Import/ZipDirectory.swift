import CrosstuneVocabulary
import Foundation

/// The list of entries near the end of a zip file.
///
/// The package that unpacks an entry can list them too, but it reads the header of each one with it.
/// Very many entries can share one long header, so a small file would take minutes or fill the memory.
struct ZipDirectory {
    /// The most bytes that the name of a part can have. No app writes more.
    static let nameLimit = 255
    private static let entryLimit = 10_000

    private let file: [UInt8]
    /// Where the record of each entry is in the file, by comparable name. Of two with one name, the
    /// first counts. An entry with a name past the limit is left out.
    private var records: [TextKey: Range<Int>] = [:]

    init(_ data: Data) throws(WorkbookError) {
        file = [UInt8](data)
        guard let place = place() else { throw .notAWorkbook }
        var start = place.start
        for index in 0..<max(0, place.count) {
            // A damaged file can have fewer entries than it says
            guard let record = record(at: start) else { break }
            guard index < Self.entryLimit else { throw .tooLarge }
            let name = file[(start + 46)..<record.upperBound].prefix(number(at: start + 28, bytes: 2))
            if name.count <= Self.nameLimit {
                let comparable = WorkbookPackage.comparableName(String(decoding: name, as: UTF8.self))
                if records[comparable] == nil { records[comparable] = record }
            }
            start = record.upperBound
        }
    }

    /// The names that have an entry, in the order of the entries.
    func found(_ names: Set<TextKey>) -> [TextKey] {
        names.compactMap { name in records[name].map { (name, $0.lowerBound) } }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// The zip file with only these entries in its directory.
    func file(with names: [TextKey]) -> Data {
        let directory = names.compactMap { records[$0] }.flatMap { file[$0] }
        var end: [UInt8] = []
        func append(_ number: Int, bytes: Int) { end += (0..<bytes).map { UInt8(number >> (8 * $0) & 0xFF) } }
        append(0x0605_4B50, bytes: 4)
        append(0, bytes: 4)
        append(names.count, bytes: 2)
        append(names.count, bytes: 2)
        append(directory.count, bytes: 4)
        append(file.count, bytes: 4)
        append(0, bytes: 2)
        // Without the space, the end of the last record could pass for the locator of a large zip file
        return Data(file + directory + [UInt8](repeating: 0, count: 20) + end)
    }

    /// Where the directory starts, and how many entries it says it has.
    private func place() -> (start: Int, count: Int)? {
        var end = file.count - 22
        while end >= 0, file[end] != UInt8(ascii: "P") || number(at: end, bytes: 4) != 0x0605_4B50 { end -= 1 }
        guard end >= 0 else { return nil }
        // A large zip file has a second record before this one, with longer numbers
        let (large, locator) = (end - 76, end - 20)
        if large >= 0, number(at: large, bytes: 4) == 0x0606_4B50, number(at: locator, bytes: 4) == 0x0706_4B50 {
            return (number(at: large + 48, bytes: 8), number(at: large + 32, bytes: 8))
        }
        return (number(at: end + 16, bytes: 4), number(at: end + 10, bytes: 2))
    }

    private func record(at start: Int) -> Range<Int>? {
        guard start >= 0, start <= file.count - 46, number(at: start, bytes: 4) == 0x0201_4B50 else { return nil }
        let end = start + 46 + [28, 30, 32].reduce(0) { $0 + number(at: start + $1, bytes: 2) }
        return end <= file.count ? start..<end : nil
    }

    private func number(at start: Int, bytes: Int) -> Int {
        file[start..<(start + bytes)].reversed().reduce(0) { $0 << 8 | Int($1) }
    }
}
