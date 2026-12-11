import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Testing

private struct Row: Decodable, Sendable {
    let id: String
    let tuneID: String
    let deletedAt: String?
    let playsNow: Bool
    let provider: String?
    let fullSong: Bool?

    enum CodingKeys: String, CodingKey {
        case id, provider
        case tuneID = "tune_id"
        case deletedAt = "deleted_at"
        case playsNow = "plays_now"
        case fullSong = "full_song"
    }

    func deleted() throws -> Timestamp? {
        try deletedAt.map { try #require(Timestamp(iso: $0), "deleted_at \($0)") }
    }
}

private struct Input: Decodable, Sendable {
    let tuneID: String
    let playRecordingID: String?
    let playLinkID: String?
    let playFirst: String
    let recordings: [Row]
    let links: [Row]

    enum CodingKeys: String, CodingKey {
        case recordings, links
        case tuneID = "tune_id"
        case playRecordingID = "play_recording_id"
        case playLinkID = "play_link_id"
        case playFirst = "play_first"
    }
}

private struct Source: Decodable, Equatable, Sendable {
    let kind: String
    let id: String
}

private struct Expected: Decodable, Sendable {
    let source: Source?
}

/// Reads fixtures/list-source, which the web client's list rule also reads.
@Suite struct SharedListSourceCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "list-source", platform: .apple, minimum: 19)

    @Test(arguments: cases)
    fileprivate func choosesLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) throws {
        let input = sharedCase.input
        let recordings = try input.recordings.map {
            Recording(
                id: $0.id, createdAt: noon, deletedAt: try $0.deleted(), tuneID: $0.tuneID, source: "microphone",
                addedAt: noon)
        }
        let links = try input.links.map {
            RecordingLink(
                id: $0.id, createdAt: noon, deletedAt: try $0.deleted(), tuneID: $0.tuneID, url: "",
                provider: try #require($0.provider, "link \($0.id) has a provider"))
        }
        let userTune = UserTune(
            tuneID: input.tuneID, status: "known", playRecordingID: input.playRecordingID,
            playLinkID: input.playLinkID)

        let source = playlistSource(
            userTune: userTune, recordings: recordings,
            playable: Set(input.recordings.filter(\.playsNow).map(\.id)), links: links,
            playableLinks: Set(input.links.filter(\.playsNow).map(\.id)),
            fullSongs: Set(input.links.filter { $0.fullSong == true }.map(\.id)), playFirst: input.playFirst,
            playing: .unknown)

        let chosen: Source? =
            switch source {
            case .recording(let recording)?: Source(kind: "recording", id: recording.id)
            case .link(let link)?: Source(kind: "link", id: link.id)
            case nil: nil
            }
        #expect(chosen == sharedCase.expected.source)
    }
}
