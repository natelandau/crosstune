import CrosstuneAudio
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

/// Remote commands that go nowhere, for a queue whose start is all a test reads.
@MainActor
private final class NoTrackCommands: TrackCommands {
    func enable(
        nextAvailable: Bool, previousAvailable: Bool, next: @escaping @MainActor () -> Void,
        previous: @escaping @MainActor () -> Void
    ) {}
    func setAvailable(next: Bool, previous: Bool) {}
    func disable() {}
}

@MainActor struct TuneActionButtonsTests {
    private let tune = Tune(createdAt: noon, title: "Test")
    private let suite = TemporaryDefaults("TuneActionButtonsTests")

    private var userTune: UserTune { UserTune(createdAt: noon, tuneID: tune.id, status: "learning") }

    private func recording(_ id: String = "r1", state: String = "ready", held: Bool = false) -> TuneRecording {
        TuneRecording(
            recording: Recording(id: id, createdAt: noon, tuneID: tune.id, source: "microphone", state: state),
            file: held ? RecordingFile(id: id, localState: .downloaded, fileName: "\(id).m4a") : nil)
    }

    private func video(_ id: String = "l1") -> RecordingLink {
        RecordingLink(
            id: id, tuneID: tune.id, url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", provider: "youtube",
            providerRef: "dQw4w9WgXcQ")
    }

    private func page(_ id: String = "l2") -> RecordingLink {
        RecordingLink(id: id, tuneID: tune.id, url: "https://example.com/tune", provider: "other")
    }

    private func detail(
        recordings: [TuneRecording] = [], links: [RecordingLink] = [], userTune: UserTune? = nil,
        lyrics: String? = nil
    ) -> TuneDetail {
        var tune = tune
        tune.lyrics = lyrics
        return TuneDetail(tune: tune, userTune: userTune ?? self.userTune, links: links, recordings: recordings)
    }

    private func state(
        _ detail: TuneDetail, playing: PlayingRecordings = .unknown, planRead: Bool = true, capturing: Bool = false,
        online: Bool = true, loaded: TuneActionButtons.LoadedItem? = nil
    ) -> TuneActionButtons.ButtonInputs {
        TuneActionButtons.ButtonInputs(
            detail: detail, playFirst: UserSettings.playFirstRecordings, playing: playing, planRead: planRead,
            capturing: capturing, online: online, loaded: loaded)
    }

    private func buttons(
        _ detail: TuneDetail, playing: PlayingRecordings = .unknown, planRead: Bool = true, capturing: Bool = false,
        online: Bool = true, loaded: TuneActionButtons.LoadedItem? = nil
    ) -> TuneActionButtons.Layout {
        TuneActionButtons.layout(
            for: state(
                detail, playing: playing, planRead: planRead, capturing: capturing, online: online, loaded: loaded))
    }

    private func actions(
        _ detail: TuneDetail, playing: PlayingRecordings = .unknown, capturing: Bool = false, online: Bool = true,
        loaded: TuneActionButtons.LoadedItem? = nil
    ) -> [TuneAction] {
        TuneActionButtons.actions(
            for: state(detail, playing: playing, capturing: capturing, online: online, loaded: loaded))
    }

    nonisolated private static func playing(_ id: String, kind: PlayerItem.Kind = .recording)
        -> TuneActionButtons.LoadedItem
    {
        TuneActionButtons.LoadedItem(kind: kind, id: id, isPlaying: true, pauses: kind == .recording)
    }

    nonisolated private static func paused(_ id: String, kind: PlayerItem.Kind = .recording)
        -> TuneActionButtons.LoadedItem
    {
        TuneActionButtons.LoadedItem(kind: kind, id: id, isPlaying: false, pauses: kind == .recording)
    }

    /// The actions under the title: Play when something can play, Pause or Stop in its place while
    /// its audio plays, and Practice only for a recording this device holds that the plan plays.
    /// Lyrics and Edit are never actions.
    @Test(
        arguments: [
            ("a new tune", [], [], nil, .unknown, nil, []),
            ("links only", [], ["video"], nil, .unknown, nil, [.play]),
            ("lyrics only", [], [], "Grasshopper sitting on a sweet potato vine", .unknown, nil, []),
            ("one recording on this device", ["held"], [], nil, .unknown, nil, [.play, .practice]),
            ("a recording only on the server", ["server"], [], nil, .unknown, nil, [.play]),
            ("a recording over the plan limit", ["held"], ["video"], nil, PlayingRecordings.none, nil, [.play]),
            ("a recording that can pause, playing", ["held"], [], nil, .unknown, playing("r1"), [.pause, .practice]),
            ("a recording that can pause, paused", ["held"], [], nil, .unknown, paused("r1"), [.play, .practice]),
            ("an embed that cannot pause, playing", [], ["video"], nil, .unknown, playing("l1", kind: .link), [.stop]),
            ("an embed stopped", [], ["video"], nil, .unknown, paused("l1", kind: .link), [.play]),
            ("a page link that opens outside", [], ["page"], nil, .unknown, nil, [.open]),
        ] as [(String, [String], [String], String?, PlayingRecordings, TuneActionButtons.LoadedItem?, [TuneAction])])
    func offersTheActionsTheTuneCanTakeNow(
        _ name: String, _ recordings: [String], _ links: [String], _ lyrics: String?, _ playing: PlayingRecordings,
        _ loaded: TuneActionButtons.LoadedItem?, _ expected: [TuneAction]
    ) {
        let rows = recordings.map { recording(held: $0 == "held") }
        let linkRows = links.map { $0 == "page" ? page() : video() }
        let detail = detail(recordings: rows, links: linkRows, lyrics: lyrics)
        #expect(actions(detail, playing: playing, loaded: loaded) == expected, "\(name)")
    }

    @Test func showsNoRowWithOnlyRecordingsThePlanHoldsBack() {
        #expect(buttons(detail(recordings: [recording(held: true)]), playing: .none) == .buttons([]))
    }

    @Test func playsAndPracticesTheRecordingWithinTheLimit() throws {
        let recordings = [recording("r2", held: true), recording("r1", held: true)]
        let playing = PlayingRecordings.from(recordings.map(\.recording), limit: 1)
        let layout = buttons(detail(recordings: recordings), playing: playing)
        let first = PlayerItem.recording(recordings[1].recording, tuneTitle: tune.title)
        #expect(practiceID(layout) == first.id)
        #expect(primaryItemID(layout) == first.id)
    }

    @Test(arguments: [(0, true), (1, false), (2, false)])
    func foldsTheRecordingsOnlyWhenNoneOfThemPlays(limit: Int, folds: Bool) {
        let recordings = [recording("r1"), recording("r2")]
        let playing = PlayingRecordings.from(recordings.map(\.recording), limit: limit)
        #expect(TuneMediaRows.collapses(recordings, playing: playing) == folds)
        #expect(TuneMediaRows.collapses([], playing: playing) == false)
        let gone = PlayingRecordings.from(recordings.map { deleted($0.recording) }, limit: limit)
        #expect(TuneMediaRows.collapses(recordings, playing: gone) == false)
    }

    @Test func dropsPlayAndPracticeWhileARecordingIsUnderWay() {
        #expect(buttons(detail(recordings: [recording(held: true)]), capturing: true) == .buttons([]))
        #expect(actions(detail(links: [page()]), capturing: true) == [.open])
    }

    @Test func passesOverARecordingWithNoAudioAnywhereToTheNextSource() {
        let pinned = UserTune(createdAt: noon, tuneID: tune.id, status: "learning", playRecordingID: "r1")
        let layout = buttons(detail(recordings: [recording(state: "uploaded")], links: [video()], userTune: pinned))
        #expect(primaryItemID(layout) == "l1")
        #expect(buttons(detail(recordings: [recording(state: "failed")])) == .buttons([]))
    }

    @Test func pressingPlayStartsTheTuneQueueAtTheSourcePlayPicks() throws {
        // The pin is second in page order, so the queue starts there and has one before it.
        let pinned = UserTune(createdAt: noon, tuneID: tune.id, status: "learning", playRecordingID: "r2")
        let page = detail(
            recordings: [recording("r1", held: true), recording("r2", held: true)], links: [video()],
            userTune: pinned)
        guard case .buttons(let items) = buttons(page), case .primary(let primary)? = items.first,
            case .play(let item) = TuneActionButtons.press(primary, links: page.links)
        else {
            Issue.record("expected Play to play an item")
            return
        }
        let queue = PlaybackQueue(
            player: PlayerModel(audio: FakeAudio(), appleMusic: nil), commands: NoTrackCommands(),
            defaults: suite.defaults)
        queue.playTunePage(page, from: item)
        #expect(queue.source == .tune(id: tune.id))
        #expect(queue.currentKey == "recording:r2")
        #expect(queue.position == 2)
        #expect(queue.count == 3)
    }

    @Test func passesOverARecordingOnlyOnTheServerWhileOffline() {
        #expect(primaryItemID(buttons(detail(recordings: [recording()], links: [video()]), online: false)) == "l1")
        #expect(buttons(detail(recordings: [recording()]), online: false) == .buttons([]))
    }

    @Test func keepsPauseForTheLoadedRecordingThoughItCanNoLongerPlay() {
        let layout = buttons(
            detail(recordings: [recording(state: "uploaded")], links: [video()]), loaded: Self.playing("r1"))
        #expect(TuneActionButtons.actions(for: layout) == [.pause])
        #expect(primaryItemID(layout) == "r1")
    }

    @Test func holdsTheRowWhileThePlanIsUnread() {
        #expect(buttons(detail(links: [video()]), planRead: false) == .holding)
        #expect(buttons(detail(recordings: [recording()]), planRead: false) == .holding)
    }

    @Test func holdsNoRowForATuneNoButtonCouldActOn() {
        #expect(buttons(detail(), planRead: false) == .buttons([]))
        #expect(buttons(detail(lyrics: "Grasshopper sitting"), planRead: false) == .buttons([]))
    }

    /// A press acts on what the button shows: Pause and Stop on the loaded item, Play on a loaded
    /// item resumes it in place, and Play on anything else starts it.
    @Test func pressingTheMainButtonActsOnWhatItShows() throws {
        let held = detail(recordings: [recording(held: true)])
        let item = PlayerItem.recording(held.recordings[0].recording, tuneTitle: tune.title)
        let embed = detail(links: [video()])
        #expect(press(held) == .play(item))
        #expect(press(held, loaded: Self.playing("r1")) == .pause)
        #expect(press(held, loaded: Self.paused("r1")) == .resume(item))
        #expect(press(embed, loaded: Self.playing("l1", kind: .link)) == .stop)
    }

    @Test func pressingOpenReportsTheLinkItOpens() throws {
        let link = page()
        let url = try #require(LinkText.outboundURL(link.url))
        #expect(
            TuneActionButtons.press(primary(.open(url, linkTitle: "Tune")), links: [video(), link])
                == .open(url, link: link))
        let elsewhere = try #require(URL(string: "https://example.org/other"))
        #expect(
            TuneActionButtons.press(primary(.open(elsewhere, linkTitle: "Other")), links: [link])
                == .open(elsewhere, link: nil))
    }

    @Test func pressingAButtonWithNothingToDoDoesNothing() {
        #expect(TuneActionButtons.press(primary(.downloading), links: []) == .nothing)
        #expect(TuneActionButtons.press(primary(.inert), links: []) == .nothing)
    }

    @Test func offersPlayWhileTheRecordingDownloads() {
        let downloading = TuneRecording(
            recording: Recording(id: "r1", tuneID: tune.id, source: "microphone", state: "ready"),
            file: RecordingFile(id: "r1", localState: .downloading))
        #expect(actions(detail(recordings: [downloading])) == [.play])
    }

    @Test func offersPracticeOnlyForARecordingOnTheDevice() {
        #expect(actions(detail(recordings: [recording(state: "pending_upload")])) == [])
        let held = detail(recordings: [recording(state: "pending_upload", held: true)])
        #expect(actions(held).contains(.practice))
    }

    @Test func practicesThePinnedRecordingOnTheDeviceElseTheFirstOnTheDevice() {
        let first = recording("a")
        let second = recording("b", held: true)
        let third = recording("c", held: true)
        #expect(practiceID(buttons(detail(recordings: [first, second, third]))) == "b")
        let pinned = UserTune(createdAt: noon, tuneID: tune.id, status: "learning", playRecordingID: "c")
        #expect(practiceID(buttons(detail(recordings: [first, second, third], userTune: pinned))) == "c")
        let pinnedAway = UserTune(createdAt: noon, tuneID: tune.id, status: "learning", playRecordingID: "a")
        #expect(practiceID(buttons(detail(recordings: [first, second, third], userTune: pinnedAway))) == "b")
    }

    private func primary(_ action: ListRowPlay.Action) -> TuneActionButtons.Primary {
        TuneActionButtons.Primary(kind: .play, action: action, isLoaded: false)
    }

    private func press(
        _ detail: TuneDetail, links: [RecordingLink] = [], loaded: TuneActionButtons.LoadedItem? = nil
    ) -> TuneActionButtons.Press? {
        guard case .buttons(let items) = buttons(detail, loaded: loaded), case .primary(let primary)? = items.first
        else { return nil }
        return TuneActionButtons.press(primary, links: links.isEmpty ? detail.links : links)
    }

    private func primaryItemID(_ layout: TuneActionButtons.Layout) -> String? {
        guard case .buttons(let items) = layout else { return nil }
        for case .primary(let primary) in items {
            if case .play(let item) = primary.action { return item.id }
        }
        return nil
    }

    private func practiceID(_ layout: TuneActionButtons.Layout) -> String? {
        guard case .buttons(let items) = layout else { return nil }
        for case .practice(let item) in items { return item.id }
        return nil
    }
}
