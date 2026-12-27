import CrosstuneCommands
import Testing

private struct PlaylistLinkCase: Decodable, Sendable, CustomTestStringConvertible {
    struct Expected: Decodable {
        let provider: String
    }

    let name: String
    let input: String
    let expected: Expected?

    var testDescription: String { name }
}

@Suite struct PlaylistLinkTests {
    /// The shared cases know only the services that can be read, so a Spotify playlist is none.
    @Test(arguments: importCases("playlist-links.json") as [PlaylistLinkCase])
    private func findsThePlaylistsThatCanBeRead(shared: PlaylistLinkCase) {
        let provider: String? =
            switch playlistLink(in: shared.input) {
            case .appleMusic: "apple_music"
            case .tidal: "tidal"
            case .spotify, nil: nil
            }

        #expect(provider == shared.expected?.provider)
    }

    @Test(arguments: [
        ("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M", PlaylistLink.spotify),
        (" HTTPS://Open.Spotify.com/intl-de/playlist/37i9dQZF1DXcBWIGoYBM5M/?si=1 ", .spotify),
        ("https://open.spotify.com/track/3n3Ppam7vgaVa1iaRUc9Lp", nil),
        ("https://open.spotify.com/playlist/", nil),
        ("open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M", nil),
    ])
    func tellsASpotifyPlaylistApart(link: String, expected: PlaylistLink?) {
        #expect(playlistLink(in: link) == expected)
    }
}
