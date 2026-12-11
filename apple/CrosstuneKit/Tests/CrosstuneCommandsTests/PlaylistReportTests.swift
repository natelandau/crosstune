import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneCommands

/// A tune with `recordings` recordings, playable or not, and `links` links, playable or not.
private func entry(
    _ tuneID: String, recordings: Int = 0, playable: Bool = true, links: Int = 0, linksPlay: Bool = true
) -> PlaylistEntry {
    let rows = (0..<recordings).map {
        Recording(id: "\(tuneID)-r\($0)", createdAt: noon, tuneID: tuneID, source: "microphone", addedAt: noon)
    }
    let linkRows = (0..<links).map {
        RecordingLink(
            id: "\(tuneID)-l\($0)", createdAt: noon, tuneID: tuneID, url: "https://example.com/\($0)",
            provider: "youtube")
    }
    return PlaylistEntry(
        userTune: UserTune(tuneID: tuneID, status: "known"), recordings: rows,
        playable: playable ? Set(rows.map(\.id)) : [], links: linkRows,
        playableLinks: linksPlay ? Set(linkRows.map(\.id)) : [], fullSongs: [])
}

private func report(_ entries: [PlaylistEntry]) -> PlaylistReport {
    playlistReport(entries: entries, playFirst: UserSettings.playFirstRecordings)
}

struct PlaylistReportTests {
    @Test func listsPlayableTunesInListOrder() {
        let result = report([entry("c", recordings: 1), entry("a", links: 1), entry("b", recordings: 2)])
        #expect(result.playable == ["c", "a", "b"])
        #expect(result.total == 3)
    }

    @Test func leavesOutTunesWithNothingThatCanPlayNow() {
        let result = report([
            entry("n1"), entry("l1", links: 1, linksPlay: false), entry("r1", recordings: 1, playable: false),
            entry("ok", recordings: 1),
        ])
        #expect(result.playable == ["ok"])
        #expect(result.total == 4)
    }

    @Test func countsAnEmptyListAsNothingToPlay() {
        #expect(report([]) == PlaylistReport(playable: [], total: 0))
    }
}
