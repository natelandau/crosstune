import Foundation

/// An XML element of a workbook, by its local name.
struct WorkbookElement {
    let name: String
    /// By the name as written, with its prefix.
    let attributes: [String: String]
    /// The elements that hold this one, the outer ones first.
    let parents: [String]
    /// The namespaces of each prefix, the one in force last.
    fileprivate let namespaces: [String: [String]]

    /// The attribute with this local name and a prefix for a namespace with this end.
    func attribute(_ localName: String, inNamespaceEnding end: String) -> String? {
        attributes.first { name, _ in
            let parts = name.split(separator: ":")
            return parts.count == 2 && parts[1] == localName
                && namespaces[String(parts[0])]?.last?.hasSuffix(end) == true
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
/// each attribute of one element, each element inside another, and each prefix in force.
private enum XMLLimits {
    static let quotesInTag = 1_000
    static let prefixes = 1_000
    static let depth = 100
}

/// Parses a part and gives its elements to the reader.
func parse(_ part: Data, with reader: some WorkbookPartReader) throws(WorkbookError) {
    let xml = try plainXML(part)
    // An entity that a document type declares can fill the memory
    guard xml.range(of: Data("<!DOCTYPE".utf8)) == nil else { throw .notAWorkbook }

    let delegate = WorkbookPartDelegate(reader)
    let parser = XMLParser(data: xml)
    parser.delegate = delegate
    parser.shouldProcessNamespaces = true
    parser.shouldReportNamespacePrefixes = true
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
    guard !hasZeroByteOrHugeTag(xml) else { throw .notAWorkbook }
    return Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>".utf8) + xml
}

private func hasZeroByteOrHugeTag(_ xml: Data) -> Bool {
    xml.withUnsafeBytes { bytes in
        var quotes = 0
        // The quote that is around the value at this place. A `>` in a value does not end the tag.
        var openQuote: UInt8?
        var isInTag = false
        var isAfterLessThan = false
        for byte in bytes {
            if byte == 0 { return true }
            if byte == UInt8(ascii: "<") {
                // Never inside a tag, also not in a value
                (quotes, openQuote, isInTag, isAfterLessThan) = (0, nil, true, true)
                continue
            }
            if isAfterLessThan {
                // The text of a comment or of CDATA is no tag
                isInTag = byte != UInt8(ascii: "!")
                isAfterLessThan = false
            }
            guard isInTag else { continue }
            switch byte {
            case UInt8(ascii: ">") where openQuote == nil: isInTag = false
            case UInt8(ascii: "\""), UInt8(ascii: "'"):
                quotes += 1
                if quotes > XMLLimits.quotesInTag { return true }
                if openQuote == nil { openQuote = byte } else if openQuote == byte { openQuote = nil }
            default: break
            }
        }
        return false
    }
}

private final class WorkbookPartDelegate: NSObject, XMLParserDelegate {
    private(set) var error: WorkbookError?
    private let reader: any WorkbookPartReader
    private var openElements: [String] = []
    private var namespaces: [String: [String]] = [:]
    private var prefixCount = 0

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

    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
        namespaces[prefix, default: []].append(namespaceURI)
        prefixCount += 1
        if prefixCount > XMLLimits.prefixes { refuse(parser) }
    }

    func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
        _ = namespaces[prefix]?.popLast()
        prefixCount -= 1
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
        forward(parser) { () throws(WorkbookError) in
            guard openElements.count < XMLLimits.depth else { throw .notAWorkbook }
            try reader.startElement(
                WorkbookElement(
                    name: elementName, attributes: attributes, parents: openElements,
                    namespaces: namespaces))
        }
        openElements.append(elementName)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if error == nil { reader.addText(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        openElements.removeLast()
        forward(parser) { () throws(WorkbookError) in
            try reader.endElement(elementName, parents: openElements)
        }
    }
}
