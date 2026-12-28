import Foundation
import ZIPFoundation

/// The parts of the zip file that an Excel file is.
struct WorkbookPackage {
    private static let byteLimit = 50_000_000
    private static let chunkSize = 64 * 1024

    private let archive: Archive
    private var unpackedBytes = 0

    init(_ data: Data) throws(WorkbookError) {
        do {
            archive = try Archive(data: data, accessMode: .read)
        } catch {
            throw .notAWorkbook
        }
    }

    /// The name in the form that two are compared in. Some apps write `\` between folders.
    static func comparableName(_ name: String) -> String {
        String(scalars: name.unicodeScalars.map { $0 == "\\" ? "/" : $0.asciiLowercased })
    }

    /// Unpacks the parts with these comparable names, each one once, in the order of the zip file.
    ///
    /// No entry of the zip file is kept. Many entries can share one long header, and a small file
    /// would then fill the memory.
    mutating func unpack(
        _ names: Set<String>, _ read: (_ name: String, _ part: Data) throws(WorkbookError) -> Void
    ) throws(WorkbookError) {
        var missing = names
        for entry in archive {
            if let name = missing.remove(Self.comparableName(entry.path)) { try read(name, bytes(of: entry)) }
            if missing.isEmpty { return }
        }
        throw .notAWorkbook
    }

    mutating func unpack(_ name: String, with reader: some WorkbookPartReader) throws(WorkbookError) {
        try unpack([name]) { _, part throws(WorkbookError) in try parse(part, with: reader) }
    }

    private mutating func bytes(of entry: Entry) throws(WorkbookError) -> Data {
        var part = Data()
        do {
            // The checksum is not compared, so a file opens here when it opens in the web client
            _ = try archive.extract(entry, bufferSize: Self.chunkSize, skipCRC32: true) { chunk in
                unpackedBytes += chunk.count
                guard unpackedBytes <= Self.byteLimit else { throw WorkbookError.tooLarge }
                part.append(chunk)
            }
        } catch let error as WorkbookError {
            throw error
        } catch {
            throw .notAWorkbook
        }
        return part
    }

    /// The relationships of a part, or of the whole package for an empty name.
    mutating func relationships(of name: String) throws(WorkbookError) -> [WorkbookRelationship] {
        var folder = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let file = folder.popLast() ?? ""
        let reader = RelationshipsReader(folder: folder)
        try unpack((folder + ["_rels", "\(file).rels"]).joined(separator: "/"), with: reader)
        return reader.relationships
    }
}

/// What a part of a workbook names in another part.
struct WorkbookRelationship {
    let id: String
    fileprivate let type: String
    fileprivate let target: String
    /// The folder that the target counts from.
    fileprivate let folder: [String]

    /// Compares only the end, because there are two forms of what comes before it.
    func isType(_ name: String) -> Bool { type.hasSuffix("/\(name)") }

    /// Builds the comparable name of the other part. A file can hold very many relationships, so call
    /// this only for one that is needed.
    func partName() throws(WorkbookError) -> String {
        var path = target.hasPrefix("/") ? [] : folder
        for step in target.split(separator: "/") where step != "." {
            if step == ".." { _ = path.popLast() } else { path.append(String(step)) }
        }
        let name = path.joined(separator: "/")
        guard name.utf8.count <= Self.partNameLimit else { throw .tooLarge }
        return WorkbookPackage.comparableName(name)
    }

    /// More than any app writes. The folder is a part of each name in it, and very many sheets can be
    /// in one folder.
    private static let partNameLimit = 255
}

private final class RelationshipsReader: WorkbookPartReader {
    private let folder: [String]
    private(set) var relationships: [WorkbookRelationship] = []

    init(folder: [String]) { self.folder = folder }

    func startElement(_ element: WorkbookElement) {
        guard element.name == "Relationship", let id = element.attributes["Id"], let type = element.attributes["Type"],
            let target = element.attributes["Target"]
        else { return }
        relationships.append(WorkbookRelationship(id: id, type: type, target: target, folder: folder))
    }
}
