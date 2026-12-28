import Foundation

/// An XML element of a workbook, by its local name.
struct WorkbookElement {
    let name: String
    /// By the name as written, with its prefix.
    let attributes: [String: String]
    /// The elements that hold this one, the outer ones first.
    let parents: [String]
    /// The namespace declarations of each open element and of this one, by their attribute name.
    fileprivate let namespaces: [[String: String]]

    /// The attribute with this local name and a prefix for a namespace with this end.
    func attribute(_ localName: String, inNamespaceEnding end: String) -> String? {
        attributes.first { name, _ in
            let parts = name.split(separator: ":")
            return parts.count == 2 && parts[1] == localName
                && namespaces.lazy.compactMap({ $0["xmlns:\(parts[0])"] }).last?.hasSuffix(end) == true
        }?.value
    }
}

/// Takes what one kind of part holds, while the part is parsed.
protocol WorkbookPartReader: AnyObject {
    func startElement(_ element: WorkbookElement) throws(WorkbookError)
    func addText(_ text: String)
    /// `parents` are the elements that hold the one that ends.
    func endElement(_ name: String, parents: [String]) throws(WorkbookError)
}

extension WorkbookPartReader {
    func addText(_ text: String) {}
    func endElement(_ name: String, parents: [String]) throws(WorkbookError) {}
}

/// More than any part of a real workbook has. The parser gets much slower, or fills the memory, with
/// each attribute of one element, each element inside another, and each namespace declaration.
private enum XMLLimits {
    /// Without the namespace declarations.
    static let attributesOfElement = 256
    /// In the whole part, without the first two of each element.
    static let namespaces = 1_000
    static let depth = 100
}

/// Parses a part and gives its elements to the reader.
func parse(_ part: Data, with reader: some WorkbookPartReader) throws(WorkbookError) {
    let xml = try plainXML(part)
    // An entity that a document type declares can fill the memory
    guard xml.range(of: Data("<!DOCTYPE".utf8)) == nil else { throw .notAWorkbook }
    var attributes = AttributeCount()
    guard xml.withUnsafeBytes({ attributes.staysInLimits($0) }) else { throw .tooLarge }

    let delegate = WorkbookPartDelegate(reader)
    let parser = XMLParser(data: xml)
    parser.delegate = delegate
    // The parser would copy the namespace, which can be very long, for each element
    parser.shouldProcessNamespaces = false
    parser.shouldResolveExternalEntities = false
    parser.externalEntityResolvingPolicy = .never
    let isWellFormed = parser.parse()
    if let error = delegate.error { throw error }
    guard isWellFormed else { throw .notAWorkbook }
}

/// The part in UTF-8, under a declaration that says so. A declaration of the part itself can name
/// any encoding, and a document type written in one that the parser knows would pass the check for
/// it.
private func plainXML(_ part: Data) throws(WorkbookError) -> Data {
    var xml = part
    if part.starts(with: [0xFF, 0xFE]) || part.starts(with: [0xFE, 0xFF]) {
        xml = Data(ImportText.decode(part).utf8)
    } else if part.starts(with: [0xEF, 0xBB, 0xBF]) {
        xml = part.dropFirst(3)
    }
    if xml.starts(with: Data("<?xml".utf8)) {
        guard let end = xml.range(of: Data("?>".utf8)) else { throw .notAWorkbook }
        xml = xml[end.upperBound...]
    }
    guard !xml.contains(0) else { throw .notAWorkbook }
    return Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>".utf8) + xml
}

/// Counts the attributes of each tag before the parser reads them, since it gets slower with each one.
private struct AttributeCount {
    /// The marks around text that is no tag, which can hold a `<` and any number of quotes.
    private static let textMarks = [("!--", "-->"), ("![CDATA[", "]]>"), ("?", "?>")].map { start, end in
        (start: Array(start.utf8), end: Array(end.utf8))
    }

    private var namespacesInPart = 0

    mutating func staysInLimits(_ xml: UnsafeRawBufferPointer) -> Bool {
        var index = 0
        while let start = xml[index...].firstIndex(of: UInt8(ascii: "<")) {
            let content = xml[(start + 1)...]
            let isTag = content.first != UInt8(ascii: "!") && content.first != UInt8(ascii: "?")
            if !isTag, let marks = Self.textMarks.first(where: { content.starts(with: $0.start) }) {
                // Without an end the parser refuses the part
                guard let end = Self.index(after: marks.end, in: content.dropFirst(marks.start.count)) else {
                    return true
                }
                index = end
            } else {
                guard let end = countTag(xml, at: start + 1) else { return false }
                index = end
            }
        }
        return true
    }

    /// Gives the index after the tag, or nil when a count is past its limit.
    private mutating func countTag(_ xml: UnsafeRawBufferPointer, at start: Int) -> Int? {
        var attributes = 0
        var namespaces = 0
        // Where the last word started, which is the name of an attribute when a quote comes
        var word = start
        var isAfterSpace = false
        var index = start
        while index < xml.count {
            let byte = xml[index]
            switch byte {
            case UInt8(ascii: ">"): return index + 1
            case UInt8(ascii: "<"): return index
            case UInt8(ascii: "\""), UInt8(ascii: "'"):
                if xml[word..<index].starts(with: "xmlns".utf8) {
                    namespaces += 1
                    if namespaces > 2 { namespacesInPart += 1 }
                } else {
                    attributes += 1
                }
                guard attributes <= XMLLimits.attributesOfElement, namespacesInPart <= XMLLimits.namespaces else {
                    return nil
                }
                index = xml[(index + 1)...].firstIndex(of: byte) ?? xml.count - 1
                word = index + 1
            case 0x20, 0x09, 0x0A, 0x0D: isAfterSpace = true
            default:
                if isAfterSpace, byte != UInt8(ascii: "=") { word = index }
                isAfterSpace = false
            }
            index += 1
        }
        return index
    }

    private static func index(after end: [UInt8], in xml: Slice<UnsafeRawBufferPointer>) -> Int? {
        var rest = xml
        while let start = rest.firstIndex(of: end[0]) {
            rest = rest[start...]
            if rest.starts(with: end) { return start + end.count }
            rest = rest.dropFirst()
        }
        return nil
    }
}

private final class WorkbookPartDelegate: NSObject, XMLParserDelegate {
    private(set) var error: WorkbookError?
    private let reader: any WorkbookPartReader
    /// The local names.
    private var openElements: [String] = []
    private var namespaces: [[String: String]] = []

    init(_ reader: any WorkbookPartReader) { self.reader = reader }

    private func forward(_ parser: XMLParser, _ step: () throws(WorkbookError) -> Void) {
        guard error == nil else { return }
        do {
            try step()
        } catch {
            self.error = error
            parser.abortParsing()
        }
    }

    private func refuse(_ parser: XMLParser) {
        forward(parser) { () throws(WorkbookError) in throw .notAWorkbook }
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        refuse(parser)
    }

    func parser(
        _ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?
    ) {
        refuse(parser)
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        namespaces.append(attributes.filter { $0.key.hasPrefix("xmlns:") })
        forward(parser) { () throws(WorkbookError) in
            guard openElements.count < XMLLimits.depth else { throw .tooLarge }
            try reader.startElement(
                WorkbookElement(
                    name: name, attributes: attributes, parents: openElements, namespaces: namespaces))
        }
        openElements.append(name)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if error == nil { reader.addText(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let name = openElements.removeLast()
        namespaces.removeLast()
        forward(parser) { () throws(WorkbookError) in
            try reader.endElement(name, parents: openElements)
        }
    }
}
