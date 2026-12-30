import CrosstuneVocabulary
import Foundation
import ZIPFoundation

/// The parts of the zip file that an Excel file is.
struct WorkbookPackage {
    private static let byteLimit = 50_000_000
    private static let chunkSize = 64 * 1024

    private let directory: ZipDirectory
    private var unpackedBytes = 0

    init(_ data: Data) throws(WorkbookError) {
        directory = try ZipDirectory(data)
    }

    /// The name in the form that two are compared in. Some apps write `\` between folders.
    static func comparableName(_ name: String) -> TextKey {
        TextKey(String(scalars: name.unicodeScalars.map { $0 == "\\" ? "/" : $0.asciiLowercased }))
    }

    /// Unpacks the parts with these comparable names, each one once, in the order of the zip file.
    ///
    /// - Throws: ``WorkbookError``, what `read` throws, or `CancellationError` once the task is
    ///   cancelled.
    mutating func unpack(_ names: Set<TextKey>, _ read: (_ name: TextKey, _ part: Data) throws -> Void) throws {
        guard names.allSatisfy({ $0.text.utf8.count <= ZipDirectory.nameLimit }) else {
            throw WorkbookError.tooLarge
        }
        let found = directory.found(names)
        let archive: Archive
        do {
            archive = try Archive(data: directory.file(with: found), accessMode: .read)
        } catch {
            throw WorkbookError.notAWorkbook
        }
        var unpackedCount = 0
        for (name, entry) in zip(found, archive) {
            try read(name, bytes(of: entry, in: archive))
            unpackedCount += 1
        }
        // A part that is missing, or whose header the archive cannot read
        guard unpackedCount == names.count else { throw WorkbookError.notAWorkbook }
    }

    mutating func unpack(_ name: TextKey, with reader: some WorkbookPartReader) throws {
        try unpack([name]) { _, part in try parse(part, with: reader) }
    }

    private mutating func bytes(of entry: Entry, in archive: Archive) throws -> Data {
        var part = Data()
        do {
            // The checksum is not compared, so a file opens here when it opens in the web client
            _ = try archive.extract(entry, bufferSize: Self.chunkSize, skipCRC32: true) { chunk in
                unpackedBytes += chunk.count
                guard unpackedBytes <= Self.byteLimit else { throw WorkbookError.tooLarge }
                try CancellationCheck.checkNow()
                part.append(chunk)
            }
        } catch let error as WorkbookError {
            throw error
        } catch let error as CancellationError {
            throw error
        } catch {
            throw WorkbookError.notAWorkbook
        }
        return part
    }

    /// The relationships of a part, or of the whole package for an empty name.
    mutating func relationships(of name: TextKey) throws -> [WorkbookRelationship] {
        var folder = name.text.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0) }
        let file = folder.popLast() ?? ""
        let reader = RelationshipsReader(folder: folder)
        try unpack(TextKey((folder + ["_rels", "\(file).rels"]).joined(separator: "/")), with: reader)
        return reader.relationships
    }
}

/// What a part of a workbook names in another part.
struct WorkbookRelationship {
    let id: String
    /// What the type ends with, after its last `/`. There are two forms of what comes before it. Nil
    /// for an end that is longer than any that a reader looks for.
    fileprivate let kind: String?
    fileprivate let target: String
    /// The folder that the target counts from.
    fileprivate let folder: [String]

    func isType(_ name: String) -> Bool { kind == name }

    /// Builds the comparable name of the other part. A file can hold very many relationships, so call
    /// this only for one that is needed.
    func partName() -> TextKey {
        var path = target.utf8.first == UInt8(ascii: "/") ? [] : folder
        for step in target.unicodeScalars.split(separator: "/").map({ TextKey(String($0)) }) where step != "." {
            if step == ".." { _ = path.popLast() } else { path.append(step.text) }
        }
        return WorkbookPackage.comparableName(path.joined(separator: "/"))
    }
}

private final class RelationshipsReader: WorkbookPartReader {
    private let folder: [String]
    private(set) var relationships: [WorkbookRelationship] = []

    init(folder: [String]) { self.folder = folder }

    func startElement(_ element: WorkbookElement) {
        guard element.name == "Relationship", let id = element.attributes["Id"], let type = element.attributes["Type"],
            let target = element.attributes["Target"]
        else { return }
        relationships.append(
            WorkbookRelationship(id: id, kind: Self.kind(ofType: type), target: target, folder: folder))
    }

    private static func kind(ofType type: String) -> String? {
        let end = type.utf8.suffix(32)
        guard let slash = end.lastIndex(of: UInt8(ascii: "/")) else { return nil }
        return String(decoding: end[end.index(after: slash)...], as: UTF8.self)
    }
}
