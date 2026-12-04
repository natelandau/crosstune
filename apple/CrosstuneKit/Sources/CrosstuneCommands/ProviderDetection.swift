import CrosstuneVocabulary
import Foundation

// A compiled Regex is immutable once built but is not itself Sendable; these are never mutated
// after this file finishes loading, so sharing them across tasks is safe.
private nonisolated(unsafe) let youtubeIDPattern = #/^[A-Za-z0-9_-]{11}$/#
private nonisolated(unsafe) let spotifyPathPattern =
    #/^\/(?:intl-[a-z]{2}\/)?(track|album|episode|playlist)\/([A-Za-z0-9]+)/#
// listen.tidal.com nests a track under its album; the track is the recording.
private nonisolated(unsafe) let tidalPathPattern =
    #/^\/(?:browse\/)?(?:album\/\d+\/)?(track|album|playlist|video)\/([0-9A-Fa-f-]+)/#
private nonisolated(unsafe) let archivePathPattern = #/^\/details\/([A-Za-z0-9._-]+)/#
private nonisolated(unsafe) let slipperyHillRefPattern =
    #/^(?:[A-Za-z0-9_~%()!*'+,.-]+\/)*[A-Za-z0-9_~%()!*'+,.-]+\.mp3$/#.ignoresCase()

private let slipperyHillFilesPrefix = "/system/files/"

/// What a pasted URL turns out to be: a known provider and, when the link names one item, a
/// `type:id` reference into it.
public struct DetectedProvider: Equatable, Sendable {
    public let provider: String
    public let providerRef: String?

    public init(provider: String, providerRef: String?) {
        self.provider = provider
        self.providerRef = providerRef
    }
}

private func typedRef<Pattern: RegexComponent>(_ pattern: Pattern, in path: String) -> String?
where Pattern.RegexOutput == (Substring, Substring, Substring) {
    guard let match = path.firstMatch(of: pattern) else { return nil }
    return "\(match.output.1):\(match.output.2)"
}

private func firstCapture<Pattern: RegexComponent>(_ pattern: Pattern, in path: String) -> String?
where Pattern.RegexOutput == (Substring, Substring) {
    guard let match = path.firstMatch(of: pattern) else { return nil }
    return String(match.output.1)
}

/// Whether `ref` is a file path that cannot climb out of Slippery-Hill's files tree.
public func isValidSlipperyHillRef(_ ref: String) -> Bool {
    guard ref.unicodeScalars.count <= Vocabulary.Limits.Link.providerRef,
        ref.wholeMatch(of: slipperyHillRefPattern) != nil,
        let decoded = ref.removingPercentEncoding
    else { return false }
    // The ref is appended to the origin, so a dot segment or a separator, however it is
    // spelled, could climb out of the files tree. Checked once decoded, as the server reads
    // it: an encoded separator changes the segments, and a "%" left over is double encoding.
    let segments = decoded.split(separator: "/", omittingEmptySubsequences: false)
    return !ref.lowercased().contains("%2e") && !decoded.contains("%") && !decoded.contains("\\")
        && segments.count == ref.split(separator: "/", omittingEmptySubsequences: false).count
        && !segments.contains { $0 == "." || $0 == ".." }
}

/// The file ref of a Slippery-Hill `/system/files/` path, or nil when it is not a safe MP3.
func slipperyHillFileRef(_ path: String) -> String? {
    guard path.hasPrefix(slipperyHillFilesPrefix) else { return nil }
    let ref = String(path.dropFirst(slipperyHillFilesPrefix.count))
    return isValidSlipperyHillRef(ref) ? ref : nil
}

private func host(of url: URL) -> String {
    let raw = (url.host(percentEncoded: false) ?? "").lowercased()
    guard raw.hasPrefix("www.") || raw.hasPrefix("m."), let dot = raw.firstIndex(of: ".") else { return raw }
    return String(raw[raw.index(after: dot)...])
}

/// The path as pasted, without the parameters Python's `urlparse` splits from its last segment,
/// so each service's item ID is read from the same text the API reads. `URL` decodes and
/// escapes the path, which would read an ID the API does not.
private func pastedPath(_ raw: String) -> String {
    guard let path = PastedURL(raw)?.path else { return "" }
    let lastSegment = path.lastIndex(of: "/") ?? path.startIndex
    return String(path[..<(path[lastSegment...].firstIndex(of: ";") ?? path.endIndex)])
}

private func trimSlashes(_ path: String) -> String {
    var trimmed = Substring(path)
    while trimmed.hasPrefix("/") { trimmed.removeFirst() }
    while trimmed.hasSuffix("/") { trimmed.removeLast() }
    return String(trimmed)
}

private func queryItem(_ name: String, in url: URL) -> String? {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
}

private func youtubeRef(_ url: URL, path: String) -> String? {
    var candidate: String?
    if path == "/watch" {
        candidate = queryItem("v", in: url)
    } else if ["/shorts/", "/embed/", "/live/"].contains(where: { path.hasPrefix($0) }) {
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        candidate = segments.count > 2 ? String(segments[2]) : nil
    }
    guard let candidate, candidate.wholeMatch(of: youtubeIDPattern) != nil else { return nil }
    return candidate
}

private func appleRef(_ url: URL, path: String) -> String? {
    if let item = queryItem("i", in: url), !item.isEmpty { return item }
    var trimmed = Substring(path)
    while trimmed.hasSuffix("/") { trimmed.removeLast() }
    let last = trimmed.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
    return !last.isEmpty && last.allSatisfy({ $0.isASCII && $0.isNumber }) ? last : nil
}

/// What an Apple Music link plays: one song, or an album from its first track.
public enum AppleMusicKind: Hashable, Sendable {
    case song(id: String)
    case album(id: String)
}

/// What the Apple Music link `raw` plays, or nil for a video, playlist, artist, or any other
/// URL. The ID is always the one ``detectProvider(_:)`` stores as the link's reference.
public func appleMusicKind(_ raw: String) -> AppleMusicKind? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let path = pastedPath(trimmed)
    guard let url = URL(string: trimmed), url.scheme != nil, host(of: url) == "music.apple.com",
        let id = appleRef(url, path: path)
    else { return nil }
    if queryItem("i", in: url)?.isEmpty == false { return .song(id: id) }
    // music.apple.com/{storefront}/{kind}/{slug}/{id}, where some links leave out the storefront.
    switch path.split(separator: "/").prefix(2).first(where: { $0 == "song" || $0 == "album" }) {
    case "song": return .song(id: id)
    case "album": return .album(id: id)
    default: return nil
    }
}

/// What `raw` points to: a known provider's site, with a `type:id` reference where the link
/// names one track, album, or item, or `other` for anything else, including text that does not
/// parse as an absolute URL.
public func detectProvider(_ raw: String) -> DetectedProvider {
    let detected = detectedProvider(raw)
    // A ref longer than its column is dropped, as the API drops it.
    guard let ref = detected.providerRef, ref.unicodeScalars.count > Vocabulary.Limits.Link.providerRef else {
        return detected
    }
    return DetectedProvider(provider: detected.provider, providerRef: nil)
}

private func detectedProvider(_ raw: String) -> DetectedProvider {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed), url.scheme != nil else {
        return DetectedProvider(provider: "other", providerRef: nil)
    }
    let host = host(of: url)
    let path = pastedPath(trimmed)
    if host == "youtube.com" || host == "youtube-nocookie.com" || host == "music.youtube.com" {
        return DetectedProvider(provider: "youtube", providerRef: youtubeRef(url, path: path))
    }
    if host == "youtu.be" {
        let id = trimSlashes(path)
        return DetectedProvider(provider: "youtube", providerRef: id.wholeMatch(of: youtubeIDPattern) != nil ? id : nil)
    }
    if host == "open.spotify.com" {
        return DetectedProvider(provider: "spotify", providerRef: typedRef(spotifyPathPattern, in: path))
    }
    if host == "music.apple.com" {
        return DetectedProvider(provider: "apple_music", providerRef: appleRef(url, path: path))
    }
    if host == "bandcamp.com" || host.hasSuffix(".bandcamp.com") {
        return DetectedProvider(provider: "bandcamp", providerRef: nil)
    }
    if host == "soundcloud.com" {
        return DetectedProvider(provider: "soundcloud", providerRef: nil)
    }
    if host == "tidal.com" || host == "listen.tidal.com" {
        return DetectedProvider(provider: "tidal", providerRef: typedRef(tidalPathPattern, in: path))
    }
    if host == "archive.org" {
        return DetectedProvider(
            provider: "internet_archive", providerRef: firstCapture(archivePathPattern, in: path))
    }
    if host == "slippery-hill.com" {
        return DetectedProvider(provider: "slippery_hill", providerRef: slipperyHillFileRef(path))
    }
    return DetectedProvider(provider: "other", providerRef: nil)
}

/// The id a YouTube link's player embeds, or nil for any other provider or an unrecognized
/// reference.
public func youtubeID(provider: String, providerRef: String?) -> String? {
    guard provider == "youtube", let providerRef, providerRef.wholeMatch(of: youtubeIDPattern) != nil else {
        return nil
    }
    return providerRef
}

private let trackingParameters: Set<String> = [
    "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "si", "feature",
]
private nonisolated(unsafe) let slipperyHillPagePattern = #/\/content\/([A-Za-z0-9-]+)\/?/#
private let slipperyHillOrigin = "https://www.slippery-hill.com"

/// The form a link is stored in. YouTube, TIDAL, Internet Archive, and Slippery-Hill links
/// collapse to one URL per recording; every other link drops its tracking parameters and its
/// fragment, and `http` becomes `https`. Text that does not split into a URL is kept as pasted.
/// Ported from the API's `normalize_url` and checked against `fixtures/link-detection`.
public func normalizeURL(_ raw: String, provider: String, providerRef: String?) -> String {
    if let providerRef {
        switch provider {
        case "youtube": return "https://www.youtube.com/watch?v=\(providerRef)"
        case "tidal":
            let parts = providerRef.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            return "https://tidal.com/\(parts[0])/\(parts.count > 1 ? parts[1] : "")"
        case "internet_archive": return "https://archive.org/details/\(providerRef)"
        default: break
        }
    }
    guard let parts = PastedURL(raw) else { return raw }
    if provider == "slippery_hill" {
        if let providerRef { return "\(slipperyHillOrigin)\(slipperyHillFilesPrefix)\(providerRef)" }
        if let page = parts.path.wholeMatch(of: slipperyHillPagePattern) {
            return "\(slipperyHillOrigin)/content/\(page.output.1)"
        }
    }
    let scheme = parts.scheme == "http" ? "https" : parts.scheme
    return parts.joined(scheme: scheme, query: cleanedQuery(parts.query))
}

/// A URL split the way Python's `urlparse` splits it, keeping each part's text as pasted.
private struct PastedURL {
    let scheme: String
    let authority: String?
    let path: String
    let query: String

    init?(_ raw: String) {
        var rest = Substring(raw)
        if let hash = rest.firstIndex(of: "#") { rest = rest[..<hash] }
        var query = Substring("")
        if let mark = rest.firstIndex(of: "?") {
            query = rest[rest.index(after: mark)...]
            rest = rest[..<mark]
        }
        var scheme = ""
        if let colon = rest.firstIndex(of: ":"), colon != rest.startIndex,
            rest[..<colon].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }),
            rest[rest.startIndex].isLetter
        {
            scheme = rest[..<colon].lowercased()
            rest = rest[rest.index(after: colon)...]
        }
        var authority: String?
        if rest.hasPrefix("//") {
            rest = rest.dropFirst(2)
            let end = rest.firstIndex(of: "/") ?? rest.endIndex
            authority = String(rest[..<end])
            rest = rest[end...]
            // Python's parser refuses an unbalanced IPv6 bracket.
            if let authority, authority.contains("[") != authority.contains("]") { return nil }
        }
        self.scheme = scheme
        self.authority = authority
        self.path = String(rest)
        self.query = String(query)
    }

    func joined(scheme: String, query: String) -> String {
        var text = scheme.isEmpty ? "" : "\(scheme):"
        if let authority { text += "//\(authority)" }
        text += path
        if !query.isEmpty { text += "?\(query)" }
        return text
    }
}

/// The query without tracking parameters, keeping the first value of each key in the order
/// keys first appear, re-encoded as Python's `urlencode` encodes them.
private func cleanedQuery(_ query: String) -> String {
    var order: [String] = []
    var values: [String: String] = [:]
    for field in query.split(separator: "&") where !field.isEmpty {
        let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let name = formDecoded(pair[0])
        let value = pair.count > 1 ? formDecoded(pair[1]) : ""
        if values[name] == nil {
            order.append(name)
            values[name] = value
        }
    }
    return order.filter { !trackingParameters.contains($0) }
        .map { "\(formEncoded($0))=\(formEncoded(values[$0] ?? ""))" }
        .joined(separator: "&")
}

/// Python's `unquote_plus`: a `%` that starts no escape stays as text, and bytes that are not
/// UTF-8 become the replacement character, so the rest of the value survives.
private func formDecoded(_ text: Substring) -> String {
    let scalars = Array(text.unicodeScalars)
    var bytes: [UInt8] = []
    var index = 0
    while index < scalars.count {
        let scalar = scalars[index]
        if scalar == "%", index + 2 < scalars.count, let high = hexValue(scalars[index + 1]),
            let low = hexValue(scalars[index + 2])
        {
            bytes.append(high * 16 + low)
            index += 3
            continue
        }
        bytes.append(contentsOf: String(scalar == "+" ? " " : Character(scalar)).utf8)
        index += 1
    }
    return String(decoding: bytes, as: UTF8.self)
}

private func hexValue(_ scalar: Unicode.Scalar) -> UInt8? {
    guard scalar.isASCII, let digit = Character(scalar).hexDigitValue else { return nil }
    return UInt8(digit)
}

// Python's `quote_plus` keeps only ASCII letters, digits, and `_.-~`, and turns a space into `+`.
private let formUnreserved = CharacterSet(
    charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-~ ")

private func formEncoded(_ text: String) -> String {
    (text.addingPercentEncoding(withAllowedCharacters: formUnreserved) ?? text)
        .replacing(" ", with: "+")
}
