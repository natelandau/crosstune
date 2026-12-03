import CrosstuneStore
import CrosstuneTestSupport
import Testing

private struct WireRecording: Decodable, Sendable {
    let id: String
    let createdAt: String
    let serverSeq: Int64
    let deletedAt: String?
    let state: String
    let playbackBytes: Int64?
    let splitFromID: String?

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case serverSeq = "server_seq"
        case deletedAt = "deleted_at"
        case state
        case playbackBytes = "playback_bytes"
        case splitFromID = "split_from_id"
    }

    func recording() throws -> Recording {
        Recording(
            id: id, createdAt: try #require(Timestamp(iso: createdAt), "created_at \(createdAt)"),
            deletedAt: try deletedAt.map { try #require(Timestamp(iso: $0), "deleted_at \($0)") },
            serverSeq: serverSeq, tuneID: nil, source: "microphone", state: state,
            playbackBytes: playbackBytes, splitFromID: splitFromID)
    }
}

private struct Input: Decodable, Sendable {
    let limit: Int?
    let recordings: [WireRecording]
}

private struct Expected: Decodable, Sendable {
    let playing: [String]
    let counted: Int
    let room: Int?
    let unreadPlays: Bool

    enum CodingKeys: String, CodingKey {
        case playing, counted, room
        case unreadPlays = "unread_plays"
    }
}

/// Reads fixtures/playing-recordings, which the API's limit and the web client's rule also read.
@Suite struct SharedPlayingRecordingsCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "playing-recordings", platform: .apple, minimum: 11)

    @Test(arguments: cases)
    fileprivate func playsLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) throws {
        let input = sharedCase.input
        let expected = sharedCase.expected
        let rows = try input.recordings.map { try $0.recording() }

        let playing = PlayingRecordings.from(rows, limit: input.limit)

        #expect(Set(rows.map(\.id).filter(playing.plays)) == Set(expected.playing))
        #expect(playing.counted == expected.counted)
        #expect(playing.room == expected.room)
        #expect(playing.plays("unread") == expected.unreadPlays)
        #expect(playing.limit == input.limit)
    }
}
