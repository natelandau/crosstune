import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneCommands

private let tune = "tune-1"
private let song = "https://music.apple.com/us/song/x/1"

private func rec(_ id: String, tuneID: String? = tune, deleted: Bool = false) -> Recording {
    Recording(
        id: id, createdAt: noon, deletedAt: deleted ? noon : nil, tuneID: tuneID, source: "microphone",
        addedAt: noon)
}

private func link(_ id: String, _ provider: String, url: String? = nil, tuneID: String = tune, deleted: Bool = false)
    -> RecordingLink
{
    RecordingLink(
        id: id, createdAt: noon, deletedAt: deleted ? noon : nil, tuneID: tuneID,
        url: url ?? (provider == "apple_music" ? song : "https://example.com/\(id)"), provider: provider)
}

private func userTune(recording: String? = nil, link: String? = nil) -> UserTune {
    UserTune(tuneID: tune, status: "known", playRecordingID: recording, playLinkID: link)
}

private func row(
    _ pin: UserTune = userTune(), recordings: [Recording] = [], links: [RecordingLink] = [],
    playFirst: String = UserSettings.playFirstRecordings, fullSongs: Set<String> = [],
    playing: PlayingRecordings = .unknown
) -> TuneSource? {
    rowSource(
        userTune: pin, recordings: recordings, links: links, fullSongs: fullSongs, playFirst: playFirst,
        playing: playing)
}

private func choice(
    _ pin: UserTune = userTune(), recordings: [Recording] = [], playable: Set<String>? = nil,
    playing: PlayingRecordings = .unknown
) -> TuneSource? {
    playlistSource(
        userTune: pin, recordings: recordings, playable: playable ?? Set(recordings.map(\.id)), links: [],
        playableLinks: [], fullSongs: [], playFirst: UserSettings.playFirstRecordings, playing: playing)
}

struct RowSourceTests {
    @Test func aValidRecordingPinWinsOverPlayFirst() {
        let r2 = rec("r2")
        let result = row(
            userTune(recording: "r2"), recordings: [rec("r1"), r2], links: [link("l1", "apple_music")],
            playFirst: UserSettings.playFirstAppleMusic)
        #expect(result == .recording(r2))
    }

    @Test func aValidLinkPinWinsOverPlayFirst() {
        let l2 = link("l2", "youtube")
        let result = row(userTune(link: "l2"), recordings: [rec("r1")], links: [link("l1", "apple_music"), l2])
        #expect(result == .link(l2))
    }

    @Test func ignoresAPinToADeletedRow() {
        let r1 = rec("r1")
        #expect(row(userTune(recording: "r2"), recordings: [r1, rec("r2", deleted: true)]) == .recording(r1))
    }

    @Test func ignoresAPinToARowOfAnotherTune() {
        let r1 = rec("r1")
        #expect(row(userTune(recording: "r2"), recordings: [r1, rec("r2", tuneID: "other")]) == .recording(r1))
    }

    @Test func ignoresALinkPinToADeletedLink() {
        let r1 = rec("r1")
        #expect(
            row(
                userTune(link: "l2"), recordings: [r1],
                links: [link("l1", "youtube"), link("l2", "youtube", deleted: true)])
                == .recording(r1))
    }

    @Test func ignoresALinkPinToAnotherTunesLink() {
        let l1 = link("l1", "youtube")
        #expect(row(userTune(link: "l2"), links: [l1, link("l2", "apple_music", tuneID: "other")]) == .link(l1))
    }

    @Test func ignoresAPinToAnIDNotPassedIn() {
        let r1 = rec("r1")
        #expect(row(userTune(recording: "gone", link: "gone"), recordings: [r1]) == .recording(r1))
    }

    @Test(arguments: [UserSettings.playFirstRecordings, UserSettings.playFirstAppleMusic])
    func returnsTheOneSourceWhateverPlayFirstIs(playFirst: String) {
        let r1 = rec("r1")
        let l1 = link("l1", "youtube")
        #expect(row(recordings: [r1], playFirst: playFirst) == .recording(r1))
        #expect(row(links: [l1], playFirst: playFirst) == .link(l1))
    }

    @Test func picksTheFirstRecordingWhenPlayFirstIsRecordings() {
        let r1 = rec("r1")
        #expect(row(recordings: [r1, rec("r2")], links: [link("l1", "apple_music")]) == .recording(r1))
    }

    @Test func picksTheFirstAppleMusicFullSongWhenPlayFirstIsAppleMusic() {
        let l2 = link("l2", "apple_music")
        let result = row(
            recordings: [rec("r1")], links: [link("l1", "youtube"), l2, link("l3", "apple_music")],
            playFirst: UserSettings.playFirstAppleMusic, fullSongs: ["l2", "l3"])
        #expect(result == .link(l2))
    }

    @Test func fallsBackToTheFirstRecordingWithoutAnAppleMusicLink() {
        let r1 = rec("r1")
        #expect(
            row(recordings: [r1], links: [link("l1", "youtube")], playFirst: UserSettings.playFirstAppleMusic)
                == .recording(r1))
    }

    @Test func picksAnAppleMusicLinkListedAfterAnotherLinkWithoutRecordings() {
        let l2 = link("l2", "apple_music")
        #expect(row(links: [link("l1", "youtube"), l2]) == .link(l2))
    }

    @Test func picksTheFirstLinkWhenThereAreOnlyOtherLinks() {
        let l1 = link("l1", "youtube")
        #expect(row(links: [l1, link("l2", "spotify")], playFirst: UserSettings.playFirstAppleMusic) == .link(l1))
    }

    @Test func neverCountsDeletedRows() {
        let r2 = rec("r2")
        #expect(
            row(
                recordings: [rec("r1", deleted: true), r2],
                links: [link("l1", "apple_music", deleted: true), link("l2", "youtube")],
                playFirst: UserSettings.playFirstAppleMusic) == .recording(r2))
        #expect(row(recordings: [rec("r1", deleted: true)], links: [link("l1", "youtube", deleted: true)]) == nil)
    }

    @Test func returnsNilWithNothingToPlay() {
        #expect(row() == nil)
    }

    @Test func aPinnedRecordingFallsBackToALinkWhileRecordingsCannotPlay() {
        let l1 = link("l1", "youtube")
        let result = row(userTune(recording: "r1"), recordings: [rec("r1")], links: [l1], playing: .none)
        #expect(result == .link(l1))
    }

    @Test func recordingsAloneGiveNothingWhileRecordingsCannotPlay() {
        #expect(row(recordings: [rec("r1")], playing: .none) == nil)
        #expect(
            row(recordings: [rec("r1")], links: [link("l1", "apple_music")])
                == .recording(rec("r1")))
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
