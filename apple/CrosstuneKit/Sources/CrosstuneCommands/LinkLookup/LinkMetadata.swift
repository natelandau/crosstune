import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// What a lookup found at a pasted link: its service, the form it is stored in, the item ID,
/// title, and artwork its service gives, and the key and tunings a Slippery-Hill page names.
public struct ResolvedLink: Hashable, Sendable {
    public var provider: String
    public var url: String
    public var providerRef: String?
    /// What the link is called, which can hold the performer too.
    public var title: String?
    /// The name of a track, only when the service gives it apart from the performer.
    public var trackTitle: String?
    /// Who performs a track, only when the service gives it apart from the name.
    public var performer: String?
    public var artworkURL: String?
    public var key: String?
    public var mode: String?
    public var tunings: JSONObject

    public init(
        provider: String, url: String, providerRef: String? = nil, title: String? = nil, trackTitle: String? = nil,
        performer: String? = nil, artworkURL: String? = nil, key: String? = nil, mode: String? = nil,
        tunings: JSONObject = [:]
    ) {
        self.provider = provider
        self.url = url
        self.providerRef = providerRef
        self.title = title
        self.trackTitle = trackTitle
        self.performer = performer
        self.artworkURL = artworkURL
        self.key = key
        self.mode = mode
        self.tunings = tunings
    }
}

/// The one request a link's lookup sends.
public struct MetadataRequest: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case json, html
    }

    /// The endpoint, without its query.
    public let url: URL
    public let params: [String: String]
    public let kind: Kind
}

/// A service's answer to a ``MetadataRequest``.
public enum MetadataBody: Sendable {
    /// The parsed answer to a JSON request.
    case json(JSONValue)
    /// The text of a page.
    case page(String)
}

/// An answer that is not the shape its service sends.
public struct UnreadableMetadata: Error, CustomStringConvertible {
    public let description: String
}

private let oembedEndpoints = [
    "youtube": "https://www.youtube.com/oembed",
    "spotify": "https://open.spotify.com/oembed",
    "soundcloud": "https://soundcloud.com/oembed",
]
let itunesLookupHost = "itunes.apple.com"
private let itunesLookup = "https://\(itunesLookupHost)/lookup"

/// A pasted link with nothing fetched: its service, item ID, and stored form.
public func unresolvedLink(_ raw: String) -> ResolvedLink {
    let detected = detectProvider(raw)
    return ResolvedLink(
        provider: detected.provider,
        url: normalizeURL(raw, provider: detected.provider, providerRef: detected.providerRef),
        providerRef: detected.providerRef)
}

/// The request that fetches `link`'s title, artwork, and item ID, or nil when the link needs no
/// fetch, as a Slippery-Hill file link, whose item ID is in its address. Matches the API's
/// `metadata_request`, checked against `fixtures/link-metadata`.
public func metadataRequest(for link: ResolvedLink) -> MetadataRequest? {
    func json(_ endpoint: String, _ params: [String: String]) -> MetadataRequest? {
        URL(string: endpoint).map { MetadataRequest(url: $0, params: params, kind: .json) }
    }
    if let endpoint = oembedEndpoints[link.provider] {
        return json(endpoint, ["url": link.url, "format": "json"])
    }
    if link.provider == "apple_music", let ref = link.providerRef, !ref.isEmpty {
        return json(itunesLookup, ["id": ref])
    }
    if link.provider == "internet_archive", let ref = link.providerRef, !ref.isEmpty {
        return json("https://archive.org/metadata/\(ref)/metadata", [:])
    }
    if link.provider == "slippery_hill", link.providerRef != nil { return nil }
    return URL(string: link.url).map { MetadataRequest(url: $0, params: [:], kind: .html) }
}

/// `link` with the title, artwork, item ID, key, and tunings that `body` gives, within the column
/// limits.
/// Matches the API's `read_metadata`, checked against `fixtures/link-metadata`.
///
/// - Throws: ``UnreadableMetadata`` when the answer is not the shape its service sends.
public func readMetadata(_ link: ResolvedLink, body: MetadataBody) throws -> ResolvedLink {
    var read = try answered(link, body)
    for name in [\ResolvedLink.title, \.trackTitle, \.performer] {
        read[keyPath: name] = read[keyPath: name]?.cappedCodePoints(Vocabulary.Limits.Link.title)
    }
    // A ref or artwork address cut short would point somewhere else, so one that outgrows its
    // column is dropped instead.
    read.artworkURL = read.artworkURL.flatMap {
        $0.unicodeScalars.count <= Vocabulary.Limits.Link.artworkUrl ? $0 : nil
    }
    read.providerRef = read.providerRef.flatMap {
        $0.unicodeScalars.count <= Vocabulary.Limits.Link.providerRef ? $0 : nil
    }
    return read
}

/// `link` with what `body` says about it, before the column limits apply.
private func answered(_ link: ResolvedLink, _ body: MetadataBody) throws -> ResolvedLink {
    var read = link
    if oembedEndpoints[link.provider] != nil {
        let answer = try object(body)
        (read.title, read.artworkURL) = (text(answer["title"]), text(answer["thumbnail_url"]))
        // Only Spotify names a track alone. YouTube gives a video's title, and SoundCloud joins the
        // uploader into its title.
        if link.provider == "spotify", link.providerRef?.hasPrefix("track:") == true { read.trackTitle = read.title }
        return read
    }
    if link.provider == "apple_music", let ref = link.providerRef, !ref.isEmpty {
        readITunes(try object(body), into: &read)
        return read
    }
    if link.provider == "internet_archive", let ref = link.providerRef, !ref.isEmpty {
        (read.title, read.artworkURL) = internetArchive(try object(body), identifier: ref)
        return read
    }
    guard case .page(let html) = body else { throw UnreadableMetadata(description: "expected page text") }
    let tokens = htmlTokens(html)
    if link.provider == "slippery_hill" {
        let page = SlipperyHillPage(tokens)
        (read.title, read.artworkURL, read.providerRef) = (page.title, nil, page.ref)
        (read.trackTitle, read.performer) = (page.tune, page.artist)
        (read.key, read.mode) = (page.key?.key, page.key?.mode)
        read.tunings = setTuning([:], instrument: "violin", tuning: page.violinTuning, capo: nil)
        return read
    }
    let page = OpenGraphPage(tokens)
    (read.title, read.artworkURL) = (page.title, page.image)
    if link.provider == "bandcamp" { read.providerRef = page.bandcampRef }
    return read
}

private func object(_ body: MetadataBody) throws -> JSONObject {
    guard case .json(.object(let answer)) = body else {
        throw UnreadableMetadata(description: "expected a JSON object")
    }
    return answer
}

private func text(_ value: JSONValue?) -> String? {
    guard case .string(let string)? = value, !string.isEmpty else { return nil }
    return string
}

private func joined(_ name: String?, _ by: String?) -> String? {
    if let name, let by { return "\(name) - \(by)" }
    return name ?? by
}

private func readITunes(_ answer: JSONObject, into read: inout ResolvedLink) {
    guard case .array(let results)? = answer["results"], case .object(let item)? = results.first else { return }
    let artist = text(item["artistName"])
    read.trackTitle = text(item["trackName"])
    // An album names no track, so its artist performs none.
    read.performer = read.trackTitle == nil ? nil : artist
    read.title = joined(read.trackTitle ?? text(item["collectionName"]), artist)
    read.artworkURL = text(item["artworkUrl100"])
}

private func internetArchive(_ answer: JSONObject, identifier: String) -> (String?, String?) {
    // The item page's og:title carries a site suffix; the metadata API has clean fields.
    // An unknown identifier still answers, with an error message and no result.
    guard case .object(let meta)? = answer["result"], !meta.isEmpty else { return (nil, nil) }
    func first(_ value: JSONValue?) -> String? {
        if case .array(let values)? = value { return text(values.first) }
        return text(value)
    }
    return (
        joined(first(meta["title"]), first(meta["creator"])),
        "https://archive.org/services/img/\(identifier)"
    )
}

/// What a page's head says about the recording it hosts. Ported from the API's `opengraph.py`.
private struct OpenGraphPage {
    var title: String?
    var image: String?
    var bandcampRef: String?

    init(_ tokens: [HTMLToken]) {
        var ogTitle: String?
        var titleTag: String?
        var inTitle = false
        for token in tokens {
            switch token {
            case .start("title", _):
                inTitle = true
            case .start("meta", let attributes):
                let property =
                    value("property", in: attributes).flatMap { $0.isEmpty ? nil : $0 }
                    ?? value("name", in: attributes)
                guard let content = value("content", in: attributes), !content.isEmpty else { continue }
                if property == "og:title", ogTitle == nil {
                    ogTitle = content.trimmingCharacters(in: .whitespacesAndNewlines)
                } else if property == "og:image", image == nil {
                    image = content.trimmingCharacters(in: .whitespacesAndNewlines)
                } else if property == "bc-page-properties", bandcampRef == nil {
                    bandcampRef = Self.bandcampRef(content)
                }
            case .end("title"):
                inTitle = false
            case .text(let text) where inTitle:
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { titleTag = (titleTag ?? "") + trimmed }
            default:
                break
            }
        }
        title = ogTitle.flatMap { $0.isEmpty ? nil : $0 } ?? titleTag
    }

    private static func bandcampRef(_ content: String) -> String? {
        guard let data = content.data(using: .utf8),
            case .object(let properties)? = try? JSONDecoder().decode(JSONValue.self, from: data),
            case .string(let type)? = properties["item_type"],
            case .integer(let id)? = properties["item_id"],
            // The decoder reads `1.0` as an integer; the API takes only a number written as one.
            let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let written = raw["item_id"] as? NSNumber, !CFNumberIsFloatType(written)
        else { return nil }
        switch type {
        case "a": return "album:\(id)"
        case "t": return "track:\(id)"
        default: return nil
        }
    }
}

private func value(_ name: String, in attributes: [HTMLAttribute]) -> String? {
    // Python's dict of the attributes keeps the last of a repeated name.
    attributes.last { $0.name == name }?.value
}

private let slipperyHillTitleSuffix = " | Slippery-Hill"
private let slipperyHillHosts: Set<String> = ["www.slippery-hill.com", "slippery-hill.com"]
private let tuneField = "field--name-field-r-tune-title"
private let sourceField = "field--name-field-r-source"
private let sourceTermField = "field--name-field-r-source-term"
private let uploadField = "field--name-field-r-uploaded-file"
private let yearField = "field--name-field-r-year"
private let keyField = "field--name-field-r-key"
private let tuningField = "field--name-field-r-tuning"
private let fieldsRead = [tuneField, sourceField, sourceTermField, yearField, keyField, tuningField]

/// The one key a tune page names, spelled as the key pickers spell it.
private struct PageKey {
    let key: String
    let mode: String?
}

/// Every sharp and flat the key pickers offer. A picker cannot show any other.
private let accidentalKeys = Set(Vocabulary.allKeys.filter { $0.count > 1 })

/// A key only when the text is one clear key, so a lookup never guesses. Two keys, for one, give
/// nil.
private func parseKey(_ text: String) -> PageKey? {
    // Only a lowercase "m" is minor, since "M" often means major.
    let pattern = /([A-Ga-g])([#b♯♭]?)(?:(m)|\s+([A-Za-z]+))?/.matchingSemantics(.unicodeScalar)
    guard let match = text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: pattern) else { return nil }
    let (_, letter, accidental, minor, modeText) = match.output
    let key = letter.uppercased() + plainAccidentals(String(accidental))
    if !accidental.isEmpty, !accidentalKeys.contains(key) { return nil }
    if minor != nil { return PageKey(key: key, mode: "minor") }
    guard let modeText else { return PageKey(key: key, mode: nil) }
    // `other` is not a mode a page names.
    let mode = modeText.lowercased()
    guard mode != "other", Vocabulary.modes.contains(mode) else { return nil }
    return PageKey(key: key, mode: mode)
}

private func plainAccidentals(_ text: String) -> String {
    text.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
}

/// The offered violin tuning whose strings `text` names, however it spaces or cases them, else
/// the text as written within the tuning limit. Nil for blank text.
private func violinTuningName(_ text: String) -> String? {
    let strings = plainAccidentals(text.filter { !$0.isWhitespace }).lowercased()
    let offered = Vocabulary.violinTunings.first { name in
        guard let open = name.firstIndex(of: "("), let close = name.lastIndex(of: ")") else { return false }
        return name[name.index(after: open)..<close].lowercased() == strings
    }
    if let offered { return offered }
    let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return written.isEmpty ? nil : written.cappedCodePoints(Vocabulary.Limits.Tune.tuning)
}

/// A Slippery-Hill tune page's title, audio file, key, and violin tuning. The site has no API and
/// no Open Graph tags. Ported from the API's `slippery_hill.py`, which also reads the details its
/// import job keeps.
private struct SlipperyHillPage {
    var title: String?
    var tune: String?
    var artist: String?
    var ref: String?
    var key: PageKey?
    var violinTuning: String?

    init(_ tokens: [HTMLToken]) {
        var pageTitle: String?
        var inTitle = false
        var uploadRef: String?
        var anyRef: String?
        var fields: [String: String] = [:]
        var depth = 0
        var uploadDepth: Int?
        var field: String?
        var fieldDepth = 0
        var itemDepth: Int?
        var itemDone = false
        var itemText = ""
        for token in tokens {
            switch token {
            case .start("title", _):
                inTitle = true
            case .start(let name, let attributes) where name == "audio" || name == "source":
                let ref = Self.fileRef(value("src", in: attributes))
                if uploadDepth != nil { uploadRef = uploadRef ?? ref }
                anyRef = anyRef ?? ref
            case .start("div", let attributes):
                depth += 1
                let classes = Set(
                    (value("class", in: attributes) ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
                if uploadDepth == nil, classes.contains(uploadField) { uploadDepth = depth }
                if field == nil {
                    if let name = fieldsRead.first(where: classes.contains) {
                        field = name
                        fieldDepth = depth
                        itemDone = false
                    }
                } else if itemDepth == nil, !itemDone, classes.contains("field__item") {
                    itemDepth = depth
                    itemText = ""
                }
            case .end("title"):
                inTitle = false
            case .end("div"):
                if itemDepth == depth, let open = field {
                    let collapsed = itemText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    if !collapsed.isEmpty, fields[open] == nil { fields[open] = collapsed }
                    itemDepth = nil
                    itemDone = true
                }
                if field != nil, fieldDepth == depth { field = nil }
                if uploadDepth == depth { uploadDepth = nil }
                depth -= 1
            case .text(let text):
                if inTitle { pageTitle = (pageTitle ?? "") + text }
                if itemDepth != nil { itemText += text }
            default:
                break
            }
        }
        tune = fields[tuneField]
        artist = fields[sourceField] ?? fields[sourceTermField]
        // No field is kept empty
        let parts = [tune, artist].compactMap(\.self)
        if !parts.isEmpty {
            title = parts.joined(separator: " - ")
        } else if let pageTitle {
            var trimmed = pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasSuffix(slipperyHillTitleSuffix) { trimmed.removeLast(slipperyHillTitleSuffix.count) }
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
            title = trimmed.isEmpty ? nil : trimmed
        }
        ref = uploadRef ?? anyRef
        key = fields[keyField].flatMap(parseKey)
        violinTuning = fields[tuningField].flatMap(violinTuningName)
    }

    /// The file an audio element plays, on the site's own host only.
    private static func fileRef(_ src: String?) -> String? {
        // `URL` escapes characters the API reads as written, which would turn a refused path into
        // a different, accepted file.
        guard let src, !src.isEmpty, URL(string: src, encodingInvalidCharacters: false) != nil,
            let url = URL(string: src, relativeTo: URL(string: "https://www.slippery-hill.com")),
            let host = url.absoluteURL.host(percentEncoded: false)?.lowercased(), slipperyHillHosts.contains(host)
        else { return nil }
        return slipperyHillFileRef(url.absoluteURL.path(percentEncoded: true))
    }
}
