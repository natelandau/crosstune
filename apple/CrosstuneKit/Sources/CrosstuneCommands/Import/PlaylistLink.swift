/// The service of a link to a playlist.
public enum PlaylistLink: Equatable, Sendable {
    case appleMusic
    case tidal
    /// Crosstune cannot read these playlists, so the person gets a text of its own.
    case spotify
}

/// The kind of playlist that a pasted link opens, or nil when the text is no such link. Every
/// screen that takes a link asks this, so they all agree. Only an Apple Music or TIDAL playlist
/// can be read.
public func playlistLink(in text: String) -> PlaylistLink? {
    let link = Array(text.unicodeScalars)[...].trimmedSpaces()
    let address = link.prefix { $0 != "?" && $0 != "#" }
    guard let scheme = ["https://", "http://"].first(where: { address.hasWord($0, at: address.startIndex) })
    else { return nil }

    // A URL parser accepts links that the shared rules refuse, such as one with a tab in it
    var parts = address.dropFirst(scheme.unicodeScalars.count).split(separator: "/", omittingEmptySubsequences: false)
    let host = String(scalars: parts.removeFirst().lazy.map(\.asciiLowercased))
    if parts.last?.isEmpty == true { parts.removeLast() }

    switch host {
    case "music.apple.com", "www.music.apple.com", "m.music.apple.com":
        return isAppleMusicPlaylist(parts[...]) ? .appleMusic : nil
    case "tidal.com", "www.tidal.com", "m.tidal.com", "listen.tidal.com", "www.listen.tidal.com", "m.listen.tidal.com":
        return isTidalPlaylist(parts[...]) ? .tidal : nil
    case "open.spotify.com":
        return isSpotifyPlaylist(parts[...]) ? .spotify : nil
    default:
        return nil
    }
}

private typealias PathParts = ArraySlice<ScalarText>

/// An optional storefront, `playlist`, an optional name, and an ID.
private func isAppleMusicPlaylist(_ parts: PathParts) -> Bool {
    var parts = parts
    if let storefront = parts.first, storefront.count == 2, storefront.allSatisfy(isASCIILetter) { parts.removeFirst() }
    guard parts.first.map(isPlaylistWord) == true, let id = parts.last else { return false }
    let name = parts.dropFirst().dropLast()
    guard parts.count >= 2, name.count <= 1, name.allSatisfy({ !$0.isEmpty }) else { return false }
    let start = "pl.".unicodeScalars
    return id.starts(with: start) && id.count > start.count
        && id.dropFirst(start.count).allSatisfy { isASCIILetter($0) || $0.isASCIIDigit || $0 == "-" }
}

/// An optional `browse`, `playlist`, and a UUID.
private func isTidalPlaylist(_ parts: PathParts) -> Bool {
    let parts = parts.first?.elementsEqual("browse".unicodeScalars) == true ? parts.dropFirst() : parts
    guard parts.count == 2, parts.first.map(isPlaylistWord) == true, let id = parts.last else { return false }
    let groups = id.split(separator: "-", omittingEmptySubsequences: false)
    return groups.map(\.count) == [8, 4, 4, 4, 12]
        && groups.joined().allSatisfy(\.properties.isASCIIHexDigit)
}

/// An optional language, such as `intl-de`, `playlist`, and an ID.
private func isSpotifyPlaylist(_ parts: PathParts) -> Bool {
    let parts = parts.first?.starts(with: "intl-".unicodeScalars) == true ? parts.dropFirst() : parts
    guard parts.count == 2, parts.first.map(isPlaylistWord) == true, let id = parts.last else { return false }
    return !id.isEmpty && id.allSatisfy { isASCIILetter($0) || $0.isASCIIDigit }
}

private func isPlaylistWord(_ part: ScalarText) -> Bool { part.elementsEqual("playlist".unicodeScalars) }

private func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool { ("a"..."z").contains(scalar.asciiLowercased) }
