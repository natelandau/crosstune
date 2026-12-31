import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneCommands

private let tune = "tune-1"

private func rec(_ id: String) -> Recording {
    Recording(id: id, createdAt: noon, tuneID: tune, source: "microphone", addedAt: noon)
}

private func link(_ id: String, _ provider: String) -> RecordingLink {
    RecordingLink(id: id, createdAt: noon, tuneID: tune, url: "https://example.com/\(id)", provider: provider)
}

private func userTune(recording: String? = nil) -> UserTune {
    UserTune(tuneID: tune, status: "known", playRecordingID: recording)
}

private func row(
    _ pin: UserTune = userTune(), recordings: [Recording] = [], links: [RecordingLink] = [],
    playFirst: String = UserSettings.playFirstRecordings, playing: PlayingRecordings = .unknown
) -> TuneSource? {
    rowSource(
        userTune: pin, recordings: recordings, links: links, fullSongs: [], playFirst: playFirst, playing: playing)
}

private func choice(
    _ pin: UserTune = userTune(), recordings: [Recording], playing: PlayingRecordings
) -> TuneSource? {
    playlistSource(
        userTune: pin, recordings: recordings, playable: Set(recordings.map(\.id)), links: [], playableLinks: [],
        fullSongs: [], playFirst: UserSettings.playFirstRecordings, playing: playing)
}

struct RowSourceTests {
    @Test func picksTheFirstLinkWhenThereAreOnlyOtherLinks() {
        let l1 = link("l1", "youtube")
        #expect(row(links: [l1, link("l2", "spotify")], playFirst: UserSettings.playFirstAppleMusic) == .link(l1))
    }

    @Test func aPinnedRecordingFallsBackToALinkWhileRecordingsCannotPlay() {
        let l1 = link("l1", "youtube")
        let result = row(userTune(recording: "r1"), recordings: [rec("r1")], links: [l1], playing: .none)
        #expect(result == .link(l1))
    }
}

/// The order a list chooses in, and which sources can play now, are the shared cases in
/// fixtures/list-source. These cover how the plan's limit joins them.
struct PlaylistSourceTests {
    @Test func aPinToARecordingPastTheLimitPassesOverToOneThatPlays() {
        let r1 = rec("r1")
        let r2 = rec("r2")
        let playing = PlayingRecordings.from([r1, r2], limit: 1)
        #expect(choice(userTune(recording: "r2"), recordings: [r2, r1], playing: playing) == .recording(r1))
        #expect(row(userTune(recording: "r2"), recordings: [r2, r1], playing: playing) == .recording(r1))
    }

    @Test func skipsARecordingThePlanDoesNotPlayEvenWithAudioHere() {
        #expect(choice(recordings: [rec("r1")], playing: .none) == nil)
    }
}
