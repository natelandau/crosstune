import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneSync
import CrosstuneTestSupport
import Foundation
import SwiftUI
import Testing

@testable import CrosstuneUI

private func pageRecording(_ id: String, speedPercent: Int = 100) -> Recording {
    Recording(
        id: id, tuneID: nil, source: "microphone", addedAt: noon, label: "Recording \(id)", state: "ready",
        sourceDurationMs: 60_000, speedPercent: speedPercent, pitchCents: 0)
}

/// Notes each settled write the player makes, by recording.
@MainActor
private final class PageWrites {
    private(set) var made: [(id: String, change: PlaybackSettings)] = []

    func save(_ id: String, _ change: PlaybackSettings) async throws {
        made.append((id, change))
    }
}

private let noLoopWrites = LoopWriter(
    add: { _, _ in throw CancellationError() }, update: { _, _, _ in }, remove: { _ in })

@MainActor
@Suite struct RecordingPageTests {
    private let audio = FakeAudio()
    private let writes = PageWrites()
    private let player: PlayerModel

    init() {
        player = PlayerModel(audio: audio)
        player.settleDelay = .milliseconds(20)
        audio.duration = 60
        player.saveSettings = writes.save
        player.audioSource = { id in
            RecordingAudioFile(
                url: URL(filePath: "/tmp/\(id).m4a"), file: RecordingFile(id: id, localState: .downloaded))
        }
    }

    private func playA(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        player.play(.recording(pageRecording("a"), tuneTitle: nil))
        try await eventually(sourceLocation: sourceLocation) { player.recordingAudio == .loaded }
    }

    private func practice(_ id: String) -> PracticeModel {
        PracticeModel(player: player, recording: pageRecording(id), file: nil, writer: noLoopWrites)
    }

    @Test func openingAPageLeavesPlaybackAlone() async throws {
        try await playA()
        let calls = audio.calls.count
        let place = ShellPlace()
        RecordingPageOpener.shell(place, player: player)("b", source: .recordings)
        #expect(player.item?.id == "a")
        #expect(audio.calls.count == calls)
        #expect(place.takeUnreportedOpen(of: "b")?.tab == nil)
    }

    @Test func playLoadsThePagesRecordingAtThePlayhead() async throws {
        try await playA()
        let model = practice("b")
        model.seek(toMs: 12_000)
        #expect(player.item?.id == "a")
        #expect(model.centerMs == 12_000)

        model.togglePlay()
        try await eventually { player.item?.id == "b" && player.recordingAudio == .loaded && audio.isPlaying }
        #expect(audio.elapsed == 12)
        #expect(model.isCurrent)
    }

    @Test func speedOnAnUnloadedRecordingWritesTheRowOnly() async throws {
        try await playA()
        let model = practice("b")
        model.setSpeed(70)
        #expect(model.speedPercent == 70)
        #expect(player.speedPercent == 100)
        try await eventually { !writes.made.isEmpty }
        #expect(writes.made.map(\.id) == ["b"])
        #expect(writes.made.first?.change == PlaybackSettings(speedPercent: 70))
        #expect(audio.calls.contains("setRate(70)") == false)
        #expect(player.item?.id == "a")
    }

    @Test func compactListsListenFirst() throws {
        #expect(
            RecordingPageArrangement.layout(
                width: 390, allowsWide: false, tab: .details, recordingPlays: true, alwaysWide: false) == .details)
        #expect(RecordingPageTab.allCases == [.listen, .details])
        try expectMatchesWeb(
            "web/src/features/recording/recordingPageCopy.ts",
            [
                ("LISTEN", RecordingPageTab.listen.label), ("DETAILS", RecordingPageTab.details.label),
                ("LINK_TO_TUNE", RecordingPageCopy.linkToTune), ("ADD_LOCATION", RecordingPageCopy.addLocation),
            ])
    }

    /// The Mac has no compact width, so its page never shows the tabs.
    @Test(arguments: [CGFloat(0), 390, RecordingScreen.minimumWidth, 1400])
    func macIsAlwaysWide(width: CGFloat) {
        #if os(macOS)
            #expect(
                RecordingPageArrangement.layout(width: width, allowsWide: true, tab: .details, recordingPlays: false)
                    == .wide)
        #endif
    }

    /// An iPad page is wide from the practice view's narrowest width, and folds to the tabs below
    /// it or where it is pushed over a compact window.
    @Test func iPadFoldsBelowThePracticeWidth() {
        let fold = RecordingScreen.minimumWidth
        #expect(
            RecordingPageArrangement.layout(
                width: fold, allowsWide: true, tab: .listen, recordingPlays: true, alwaysWide: false) == .wide)
        let folded = RecordingPageArrangement.layout(
            width: fold - 1, allowsWide: true, tab: .listen, recordingPlays: true, alwaysWide: false)
        #expect(folded == .listen)
        #expect(RecordingPageArrangement.showsTabs(folded))
        #expect(
            RecordingPageArrangement.layout(
                width: fold - 1, allowsWide: true, tab: .details, recordingPlays: true, alwaysWide: false) == .details)
        #expect(
            RecordingPageArrangement.layout(
                width: 1000, allowsWide: false, tab: .listen, recordingPlays: true, alwaysWide: false) == .listen)
    }

    /// The practice layout follows where practice sits, never the appearance, so a switch of
    /// appearance never moves the controls.
    @Test func practiceLayoutIgnoresTheAppearance() throws {
        let text = SourceScan.withoutComments(
            try SourceScan.text(at: SourceScan.url(of: "RecordingScreen/RecordingScreen.swift")))
        #expect(text.contains("colorScheme") == false)
    }

    /// The tuner draws dark in every appearance, so it takes light bars. Practice, trim, and split
    /// draw on the page, so they leave the bars to the appearance.
    @Test func onlyTheTunerTakesLightBars() throws {
        let tuner = SourceScan.iOSCompiled(
            SourceScan.withoutComments(try SourceScan.text(at: SourceScan.url(of: "Tuner/TunerScreen.swift"))))
        #expect(tuner.contains(".darkBars("))
        let page = SourceScan.iOSCompiled(
            SourceScan.withoutComments(
                try SourceScan.text(at: SourceScan.url(of: "RecordingPage/RecordingPage.swift"))))
        #expect(page.contains(".darkBars(") == false)
        #expect(page.contains("Palette.tunerBackground") == false)
    }

    /// A pushed screen takes the stack's environment, so the tune pushed over a recording page is
    /// handed to the modifier that pushes it, and every destination that pushes pages forwards it.
    @Test func theTuneOverAPageIsHandedDownTheStack() throws {
        func text(_ path: String) throws -> String {
            SourceScan.withoutComments(try SourceScan.text(at: SourceScan.url(of: path)))
        }
        #expect((try text("RecordingPage/PushesRecordingPage.swift")).contains("@Environment(\\.stackPath)") == false)
        let catalog = try text("Catalog/CatalogScreen.swift")
        #expect(catalog.matches(of: /PushesRecordingPage\(path: stackPath/).count == 2)
        #expect(try text("Lists/ListsScreen.swift").contains(".environment(\\.stackPath, stackPath)"))
    }

    @Test func aDeletedRecordingLeavesThePage() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.database.write { db in try pageRecording("b").insert(db) }
        var left = 0
        let page = RecordingPageModel(
            recordingID: "b", parent: RecordingPageParent(showsClose: false) { left += 1 }, analytics: .noop)
        page.follow(store)
        try await eventually { page.rows?.recording.id == "b" }
        #expect(left == 0)

        try await store.database.write { db in
            var gone = pageRecording("b")
            gone.deletedAt = noon
            try gone.update(db)
        }
        try await eventually { left == 1 }
        #expect(page.rows == nil)
    }

    @MainActor @Test func waitsForASyncBeforeLeavingAMissingRecording() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let sync = HeldSync()
        var left = 0
        let page = RecordingPageModel(
            recordingID: "b", parent: RecordingPageParent(showsClose: false) { left += 1 }, analytics: .noop)
        page.follow(store, syncSinceOpen: sync.tracker())
        try await eventually { sync.started == 1 }
        #expect(left == 0)
        sync.finish(clean: true)
        try await eventually { left == 1 }
    }

    private func editingPage(_ id: String) -> RecordingPageModel {
        RecordingPageModel(recordingID: id, parent: RecordingPageParent(showsClose: false) {}, analytics: .noop)
    }

    /// A change of width hands the page, its practice, and its trim editor to the new shell's
    /// views. The practice views going and coming back keep the selection and playhead of a
    /// recording the player does not hold, loop editing, the open tool, and unsaved trim edits.
    @Test func aCarriedPageKeepsItsPracticeAndItsTrim() throws {
        let root = TemporaryRoot()
        let commands = CrosstuneCommands.Commands(store: try root.open())
        let recording = pageRecording("b")
        let row = RecordingLoop(
            id: "l1", createdAt: noon, updatedAt: noon, recordingID: "b", label: nil, startMs: 10_000,
            endMs: 20_000, color: 0)
        let rows = ScreenRows(
            recording: recording, file: nil, tuneID: nil, tuneTitle: nil, partStructure: nil, shownPlace: nil,
            loops: [row])
        let page = editingPage("b")
        let practice = PracticeModel(
            player: player, recording: recording, file: nil, writer: noLoopWrites, page: page.screen)
        page.practice = practice
        practice.followLoops(rows.loops)
        practice.toggleLoopEditing()
        practice.select("l1")
        practice.seek(toMs: 12_000)
        practice.openTool = .pitch
        let compactViews = UUID()
        practice.showPanel(in: compactViews)
        let unlimited = PlayingRecordings.from([recording], limit: nil)
        page.openTrim(rows, disabledReason: nil, playing: unlimited, commands: commands, player: player)
        page.trim?.nudge(.start, by: 500)
        let place = ShellPlace()
        place.isCompact = true
        place.pageShown(page)

        place.widened()
        practice.leave(from: compactViews)
        let carried = try #require(place.takeCarriedPage(of: "b"))
        let regularViews = UUID()
        carried.practice?.showPanel(in: regularViews)

        #expect(carried === page)
        #expect(carried.practice === practice)
        #expect(practice.ownSelectedID == "l1")
        #expect(practice.ownPositionMs == 12_000)
        #expect(practice.isEditingLoops)
        #expect(practice.openTool == .pitch)
        #expect(practice.shownIn == regularViews)
        #expect(carried.route == .trim)
        #expect(carried.trim?.isChanged == true)
        #expect(carried.trim?.hasLeft == false)
    }

    @Test(arguments: [(limit: Int?.none, opens: true), (limit: 5, opens: false)])
    func splitOpensOnlyWithoutARecordingLimit(limit: Int?, opens: Bool) throws {
        let root = TemporaryRoot()
        let recording = pageRecording("b")
        let rows = ScreenRows(
            recording: recording, file: nil, tuneID: nil, tuneTitle: nil, partStructure: nil, shownPlace: nil)
        let page = editingPage("b")
        page.openSplit(
            rows, disabledReason: nil, playing: .from([recording], limit: limit),
            commands: CrosstuneCommands.Commands(store: try root.open()), player: player)
        #expect((page.route == .split) == opens)
        #expect(player.isLoaded == opens)
    }

    @Test(arguments: [
        (route: RecordingRoute.split, limit: Int?.none, stays: true), (route: .split, limit: 5, stays: false),
        (route: .trim, limit: 5, stays: true), (route: .trim, limit: 0, stays: false),
    ])
    func anEditorClosesOnceThePlanDoesNotAllowIt(route: RecordingRoute, limit: Int?, stays: Bool) throws {
        let root = TemporaryRoot()
        let commands = CrosstuneCommands.Commands(store: try root.open())
        let recording = pageRecording("b")
        let rows = ScreenRows(
            recording: recording, file: nil, tuneID: nil, tuneTitle: nil, partStructure: nil, shownPlace: nil)
        let page = editingPage("b")
        let unlimited = PlayingRecordings.from([recording], limit: nil)
        switch route {
        case .trim:
            page.openTrim(rows, disabledReason: nil, playing: unlimited, commands: commands, player: player)
        case .split:
            page.openSplit(rows, disabledReason: nil, playing: unlimited, commands: commands, player: player)
        }
        try #require(page.route == route)

        page.leaveEditor(unlessAllowedBy: .from([recording], limit: limit))

        #expect(page.route == (stays ? route : nil))
    }

    @Test func anEditorClosedWithoutAPlayLeavesNothingLoaded() async throws {
        let page = editingPage("b")
        #expect(page.loadForEditing(.recording(pageRecording("b"), tuneTitle: nil), on: player))
        try await eventually { player.recordingAudio == .loaded }

        page.closeEditors()
        #expect(player.isLoaded == false)
    }

    @Test func anEditorClosedAfterAPlayKeepsTheRecordingLoaded() async throws {
        let page = editingPage("b")
        #expect(page.loadForEditing(.recording(pageRecording("b"), tuneTitle: nil), on: player))
        try await eventually { player.recordingAudio == .loaded }
        player.audio.play()
        try await eventually { !player.loadedUnplayed }
        player.audio.pause()

        page.closeEditors()
        #expect(player.item?.id == "b")
    }

    @Test func anEditorOnTheLoadedRecordingKeepsItLoaded() async throws {
        try await playA()
        player.audio.pause()
        let page = editingPage("a")
        #expect(page.loadForEditing(.recording(pageRecording("a"), tuneTitle: nil), on: player))

        page.closeEditors()
        #expect(player.item?.id == "a")
    }

    @Test func aPageGoneWithItsEditorUnplayedLeavesNothingLoaded() async throws {
        var page: RecordingPageModel? = editingPage("b")
        #expect(page?.loadForEditing(.recording(pageRecording("b"), tuneTitle: nil), on: player) == true)
        try await eventually { player.recordingAudio == .loaded }

        page = nil
        #expect(player.isLoaded == false)
    }

    /// A lapsed account's page offers to export the page's own recording.
    @Test func aLapsedPagesOverlayExportsThePagesRecording() {
        let rows = ScreenRows(
            recording: Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready"),
            file: nil, tuneID: nil, tuneTitle: nil, partStructure: nil, shownPlace: nil)
        let subject = PremiumSubject(recordingID: rows.recording.id)
        let context = PlanContext.make(
            reason: .recordings, hadPremium: true, playing: .from([rows.recording], limit: 0), subject: subject)
        #expect(context.action == .exportRecording(id: "r1"))
    }

    /// A narrow page the plan holds back opens on Details, since Listen cannot be used. A wide
    /// one stays wide, with the plan's overlay over practice.
    @Test func heldBackOpensOnDetails() {
        #expect(
            RecordingPageArrangement.layout(
                width: 390, allowsWide: false, tab: .listen, recordingPlays: false, alwaysWide: false) == .details)
        #expect(
            RecordingPageArrangement.layout(
                width: RecordingScreen.minimumWidth, allowsWide: true, tab: .listen, recordingPlays: false,
                alwaysWide: false) == .wide)
    }

    @Test func expandWhileALinkPlaysOpensItsTune() throws {
        var link = RecordingLink(id: "l1", tuneID: "t1", url: "https://example.com/x", provider: "youtube")
        link.providerRef = "dQw4w9WgXcQ"
        player.play(try #require(PlayerItem.link(link)))
        let place = ShellPlace()
        var tunes: [String] = []
        player.openLoaded(
            recordingPage: .shell(place, player: player), tune: IDOpener(id: 0) { tunes.append($0) }, source: .player)
        #expect(tunes == ["t1"])
        #expect(place.unreportedOpen == nil)
    }

    @Test func expandWhileARecordingPlaysOpensItsListenTab() async throws {
        try await playA()
        let place = ShellPlace()
        player.openLoaded(recordingPage: .shell(place, player: player), tune: nil, source: .player)
        #expect(place.takeUnreportedOpen(of: "a")?.tab == .listen)
    }

    @Test func aTabSwitchOrAFoldKeepsThePracticeVisit() async throws {
        let fixture = ActivityFixture()
        fixture.player.play(.recording(loggedRecording(), tuneTitle: nil), page: UUID())
        try await eventually { fixture.player.recordingAudio == .loaded }
        let practice = PracticeModel(
            player: fixture.player, recording: loggedRecording(), file: nil, writer: noLoopWrites, announce: { _ in })
        let page = RecordingPageModel(
            recordingID: "r1", parent: RecordingPageParent(showsClose: false) {}, analytics: .noop)
        page.shown(on: fixture.player, window: nil, practice: practice)
        #expect(fixture.player.activity.screenRecordingID == "r1")

        // The player showing and hiding, as Listen and Details switch or the page folds.
        practice.showPanel()
        practice.leave()
        practice.showPanel()
        practice.leave()
        #expect(fixture.player.activity.screenRecordingID == "r1")
        #expect(fixture.recorded.sessions.isEmpty)

        page.closeVisit()
        #expect(fixture.player.activity.screenRecordingID == nil)
    }

    @Test func aPageForAnUnloadedRecordingOpensNoVisit() async throws {
        try await playA()
        let page = RecordingPageModel(
            recordingID: "b", parent: RecordingPageParent(showsClose: false) {}, analytics: .noop)
        page.shown(on: player, window: nil, practice: practice("b"))
        #expect(player.activity.screenRecordingID == nil)
    }

    @Test func aPageThatHasLeftOpensNoVisitWhenThePlayerTakesItsRecording() async throws {
        let page = shownPage("b")
        let model = practice("b", on: page)
        await pageLeft(page)
        player.play(.recording(pageRecording("b"), tuneTitle: nil))
        try await eventually { model.isCurrent }
        page.openVisit(model)
        #expect(player.activity.screenRecordingID == nil)
    }

    @Test func theIsolatePanelOnAnUnloadedRecordingLeavesTheLoadedOneAlone() async throws {
        try await playA()
        let model = PracticeModel(
            player: player, recording: pageRecording("b"), file: nil, writer: noLoopWrites, openTool: .isolate)
        model.showPanel()
        #expect(audio.calls.contains("setIsolateOutlineWanted(true)") == false)

        model.togglePlay()
        try await eventually { player.item?.id == "b" && player.recordingAudio == .loaded }
        model.currentChanged()
        #expect(audio.calls.last { $0.hasPrefix("setIsolateOutlineWanted") } == "setIsolateOutlineWanted(true)")
    }

    @Test func aToolOpenedWhileThePlayerIsHiddenOpensNoPanel() async throws {
        try await playA()
        let model = PracticeModel(player: player, recording: pageRecording("a"), file: nil, writer: noLoopWrites)
        model.openTool = .isolate
        #expect(audio.calls.contains("setIsolateOutlineWanted(true)") == false)

        model.showPanel()
        #expect(audio.calls.last { $0.hasPrefix("setIsolateOutlineWanted") } == "setIsolateOutlineWanted(true)")
        model.leave()
        #expect(audio.calls.last { $0.hasPrefix("setIsolateOutlineWanted") } == "setIsolateOutlineWanted(false)")
        model.openTool = .speed
        model.openTool = .isolate
        #expect(audio.calls.last { $0.hasPrefix("setIsolateOutlineWanted") } == "setIsolateOutlineWanted(false)")
    }

    @Test func aRecordingThatCannotLoadSaysWhyAndCannotPlay() {
        let ready = pageRecording("b")
        func reason(
            _ recording: Recording = ready, file: RecordingFile?, downloading: Bool = false, offline: Bool = false
        )
            -> String?
        {
            RecordingScreenText.loadUnavailableReason(
                recording, file: file, splits: true, downloading: downloading, offline: offline)
        }
        let here = RecordingFile(id: "b", localState: .downloaded, fileName: "b.m4a")
        #expect(reason(file: here) == nil)
        #expect(reason(file: here, offline: true) == nil)
        #expect(reason(file: nil) == nil)
        #expect(reason(file: nil, offline: true) == SyncStatus.offlineLabel)
        #expect(reason(file: nil, downloading: true) == RecordingText.downloading)
        #expect(
            reason(file: RecordingFile(id: "b", localState: .capturing, fileName: "b.m4a"))
                == RecordingScreenText.trimWhileRecording)
        var elsewhere = ready
        elsewhere.state = "pending_upload"
        #expect(reason(elsewhere, file: nil) != nil)
    }

    // MARK: Playback on the page

    private let window = UUID()
    private let otherWindow = UUID()

    private func shownPage(_ id: String, in window: UUID? = nil) -> RecordingPageModel {
        let page = editingPage(id)
        page.shown(on: player, window: window ?? self.window)
        return page
    }

    private func practice(_ id: String, on page: RecordingPageModel) -> PracticeModel {
        PracticeModel(player: player, recording: pageRecording(id), file: nil, writer: noLoopWrites, page: page.screen)
    }

    /// Plays `id` from its page, as the practice transport does.
    private func playOnPage(_ id: String, sourceLocation: SourceLocation = #_sourceLocation) async throws -> (
        RecordingPageModel, PracticeModel
    ) {
        let page = shownPage(id)
        let model = practice(id, on: page)
        model.togglePlay()
        try await eventually(sourceLocation: sourceLocation) {
            player.holds(.recording, id: id) && player.recordingAudio == .loaded
        }
        return (page, model)
    }

    private func pageLeft(_ page: RecordingPageModel) async {
        page.hidden()
        await settle(player)
    }

    /// Waits out the turn after which a page with nothing on screen has left.
    private func settle(_ player: PlayerModel) async {
        await player.pageLeaving?.value
    }

    /// Pushes the trim or split screen over `page`, the editor's appear and the page's disappear
    /// arriving in `order`, in one update.
    private func pushEditor(
        over page: RecordingPageModel, on player: PlayerModel, _ order: PushOrder, practice: PracticeModel? = nil
    ) {
        switch order {
        case .pageHiddenFirst:
            page.hidden(.page)
            page.shown(.editor, on: player, window: window, practice: practice)
        case .editorShownFirst:
            page.shown(.editor, on: player, window: window, practice: practice)
            page.hidden(.page)
        }
    }

    @Test func aPlayOnThePageShowsNoDockOrPlayerBar() async throws {
        try await playA()
        let page = shownPage("b")
        #expect(PlayerBar.isShown(player, nil, in: window))

        let model = practice("b", on: page)
        model.togglePlay()
        try await eventually { player.item?.id == "b" && player.recordingAudio == .loaded }
        #expect(PlayerBar.isShown(player, nil, in: window) == false)
        #expect(PlayerBar.isShown(player, nil, in: otherWindow) == false)
        #expect(PadBottomBar.showsPlayer(player, nil, in: window) == false)
    }

    @Test func leavingThePageStopsThePlaybackStartedOnIt() async throws {
        let (page, _) = try await playOnPage("b")
        await pageLeft(page)
        #expect(player.isLoaded == false)
        #expect(PlayerBar.isShown(player, nil, in: window) == false)
    }

    @Test func aPageGoneStopsThePlaybackStartedOnIt() async throws {
        var page: RecordingPageModel? = shownPage("b")
        practice("b", on: try #require(page)).togglePlay()
        try await eventually { player.recordingAudio == .loaded }
        page = nil
        await player.pageLeaving?.value
        #expect(player.isLoaded == false)
    }

    @Test func aPageOnPlaybackFromElsewhereHidesOnlyItsWindowsDock() async throws {
        try await playA()
        let page = shownPage("a")
        #expect(PlayerBar.isShown(player, nil, in: window) == false)
        #expect(PlayerBar.isShown(player, nil, in: otherWindow))

        await pageLeft(page)
        #expect(player.item?.id == "a")
        #expect(audio.isPlaying)
        #expect(PlayerBar.isShown(player, nil, in: window))
    }

    @Test func aPauseOnThePageLeavesPlaybackFromElsewhereItsOwn() async throws {
        try await playA()
        let page = shownPage("a")
        let model = practice("a", on: page)
        model.togglePlay()
        try await eventually { !audio.isPlaying }

        await pageLeft(page)
        #expect(player.item?.id == "a")
        #expect(PlayerBar.isShown(player, nil, in: window))
    }

    @Test func aTabSwitchKeepsThePagesPlayback() async throws {
        let (page, model) = try await playOnPage("b")
        // Practice showing and hiding, as Details and Practice switch.
        model.showPanel()
        model.leave()
        model.showPanel()
        #expect(player.item?.id == "b")
        #expect(PlayerBar.isShown(player, nil, in: window) == false)

        await pageLeft(page)
        #expect(player.isLoaded == false)
    }

    /// A fold that swaps the shell makes the page again, in the same window.
    @Test func thePageMadeAgainInItsPlaceTakesItsPlaybackOver() async throws {
        let (page, _) = try await playOnPage("b")
        page.hidden()
        let again = shownPage("b")
        await settle(player)
        #expect(player.item?.id == "b")
        #expect(PlayerBar.isShown(player, nil, in: otherWindow) == false)

        await pageLeft(again)
        #expect(player.isLoaded == false)
    }

    /// An app tab switch with the trim or split screen pushed takes the editor off screen too.
    @Test func thePageLeavesOnceNeitherItNorItsEditorShows() async throws {
        try await playA()
        let page = shownPage("a")
        page.shown(.editor, on: player, window: window)
        page.hidden(.page)
        await settle(player)
        #expect(PlayerBar.isShown(player, nil, in: window) == false)

        page.hidden(.editor)
        await settle(player)
        #expect(player.item?.id == "a")
        #expect(PlayerBar.isShown(player, nil, in: window))
    }

    @Test func thePagesPlaybackStopsOnceNeitherItNorItsEditorShows() async throws {
        let (page, _) = try await playOnPage("b")
        page.shown(.editor, on: player, window: window)
        page.hidden(.page)
        await settle(player)
        #expect(player.item?.id == "b")

        page.hidden(.editor)
        await settle(player)
        #expect(player.isLoaded == false)
    }

    /// A push to the editor keeps the page on show, whichever of the page's disappear and the
    /// editor's appear comes first.
    @Test(arguments: PushOrder.allCases)
    func theEditorShownInTheSameUpdateKeepsThePagesPlayback(_ order: PushOrder) async throws {
        let (page, _) = try await playOnPage("b")
        pushEditor(over: page, on: player, order)
        await settle(player)
        #expect(player.item?.id == "b")
        #expect(PlayerBar.isShown(player, nil, in: window) == false)
    }

    /// Trim and Split take the whole window: its dock, player bar, and iPad bottom bar give way
    /// while one shows, and come back once it closes, with playback carrying on throughout.
    @Test(arguments: PushOrder.allCases)
    func anEditModeHidesItsWindowsBarsUntilItCloses(_ order: PushOrder) async throws {
        try await playA()
        let page = shownPage("a")
        #expect(PadBottomBar.isShown(showsRecord: true, player, nil, in: window))

        pushEditor(over: page, on: player, order)
        await settle(player)
        #expect(player.editsRecording(in: window))
        #expect(PadBottomBar.isShown(showsRecord: true, player, nil, in: window) == false)
        #expect(PadBottomBar.isShown(showsRecord: true, player, nil, in: otherWindow))
        #expect(audio.isPlaying)

        // Cancel and Save both pop the editor back to the page.
        page.shown(on: player, window: window)
        page.hidden(.editor)
        await settle(player)
        #expect(player.editsRecording(in: window) == false)
        #expect(PadBottomBar.isShown(showsRecord: true, player, nil, in: window))
        #expect(player.item?.id == "a")
        #expect(audio.isPlaying)
    }

    /// A page that goes with its editor still on screen gives the window its bars back.
    @Test func aPageGoneWithItsEditorShownGivesTheBarsBack() async throws {
        try await playA()
        var page: RecordingPageModel? = shownPage("a")
        pushEditor(over: try #require(page), on: player, .editorShownFirst)
        #expect(player.editsRecording(in: window))

        page = nil
        await settle(player)
        #expect(player.editsRecording(in: window) == false)
        #expect(PadBottomBar.isShown(showsRecord: true, player, nil, in: window))
    }

    /// An edit mode keeps the dock away even once something else loads, as from another window.
    @Test func anEditModeKeepsTheDockAwayFromALoadElsewhere() async throws {
        let page = shownPage("a")
        pushEditor(over: page, on: player, .editorShownFirst)
        player.play(.recording(pageRecording("b"), tuneTitle: nil))
        try await eventually { player.item?.id == "b" && player.recordingAudio == .loaded }
        #expect(PlayerBar.isShown(player, nil, in: window) == false)
        #expect(PlayerBar.isShown(player, nil, in: otherWindow))
    }

    // MARK: The practice visit across the page and its editor

    private func visitPage(_ fixture: ActivityFixture) -> (RecordingPageModel, PracticeModel) {
        let practice = PracticeModel(
            player: fixture.player, recording: loggedRecording(), file: nil, writer: noLoopWrites, announce: { _ in })
        let page = RecordingPageModel(
            recordingID: "r1", parent: RecordingPageParent(showsClose: false) {}, analytics: .noop)
        page.shown(.page, on: fixture.player, window: window, practice: practice)
        return (page, practice)
    }

    private func screenPlays(_ fixture: ActivityFixture) -> [Int64] {
        fixture.recorded.plays.filter { $0.context == "recording_screen" }.map(\.listenedMs)
    }

    /// A push to the editor and back keeps one visit, whichever of the page's disappear and the
    /// editor's appear comes first.
    @Test(arguments: PushOrder.allCases)
    func aPushToTheEditorKeepsOneVisit(_ order: PushOrder) async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        let (page, practice) = visitPage(fixture)
        #expect(fixture.player.activity.screenRecordingID == "r1")
        fixture.clock.advance(5_000)
        pushEditor(over: page, on: fixture.player, order, practice: practice)
        await settle(fixture.player)
        fixture.clock.advance(5_000)
        #expect(screenPlays(fixture).isEmpty)

        page.shown(.page, on: fixture.player, window: window, practice: practice)
        page.hidden(.editor)
        page.hidden(.page)
        await settle(fixture.player)
        #expect(screenPlays(fixture) == [10_000])
    }

    /// An app tab switch with the editor pushed takes the editor off screen, and the time away is
    /// no visit.
    @Test func theVisitClosesWhileTheEditorIsAwayAndOpensAgainOnItsReturn() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        let (page, practice) = visitPage(fixture)
        page.shown(.editor, on: fixture.player, window: window, practice: practice)
        page.hidden(.page)
        fixture.clock.advance(15_000)
        page.hidden(.editor)
        await settle(fixture.player)
        #expect(fixture.player.activity.screenRecordingID == nil)
        #expect(screenPlays(fixture) == [15_000])

        fixture.clock.advance(30_000)
        page.shown(.editor, on: fixture.player, window: window, practice: practice)
        #expect(fixture.player.activity.screenRecordingID == "r1")
        fixture.clock.advance(15_000)
        page.hidden(.editor)
        await settle(fixture.player)
        #expect(screenPlays(fixture) == [15_000, 15_000])
    }

    @Test func aPageForTheRecordingInAnotherWindowDoesNotKeepItsPlayback() async throws {
        let (page, _) = try await playOnPage("b")
        _ = shownPage("b", in: otherWindow)
        await pageLeft(page)
        #expect(player.isLoaded == false)
    }

    @Test func aLoadFromElsewhereEndsThePagesClaim() async throws {
        let (page, _) = try await playOnPage("b")
        player.play(.recording(pageRecording("a"), tuneTitle: nil))
        try await eventually { player.item?.id == "a" && player.recordingAudio == .loaded }
        #expect(PlayerBar.isShown(player, nil, in: window))

        await pageLeft(page)
        #expect(player.item?.id == "a")
    }

    @Test func aRowPlayOfThePagesRecordingEndsThePagesClaim() async throws {
        let (page, _) = try await playOnPage("b")
        player.play(.recording(pageRecording("b"), tuneTitle: nil))
        try await eventually { player.recordingAudio == .loaded }
        // The page still shows the loaded recording.
        #expect(PlayerBar.isShown(player, nil, in: window) == false)
        #expect(PlayerBar.isShown(player, nil, in: otherWindow))

        await pageLeft(page)
        #expect(player.item?.id == "b")
    }

    @Test func aQueueMovingOnEndsThePagesClaim() async throws {
        let (page, _) = try await playOnPage("b")
        player.playQueued(
            .recording(pageRecording("c"), tuneTitle: nil), nowPlaying: NowPlaying(title: "c", tuneTitle: nil),
            trigger: .autoAdvance)
        await pageLeft(page)
        #expect(player.item?.id == "c")
    }

    @Test func anEditorLoadOnThePageBelongsToThePage() async throws {
        let page = shownPage("b")
        #expect(page.loadForEditing(.recording(pageRecording("b"), tuneTitle: nil), on: player))
        try await eventually { player.recordingAudio == .loaded }
        player.audio.play()
        try await eventually { !player.loadedUnplayed }
        page.closeEditors()
        #expect(PlayerBar.isShown(player, nil, in: window) == false)

        await pageLeft(page)
        #expect(player.isLoaded == false)
    }

    /// The open is reported once per request for the page, in the layout it first showed: a
    /// page that mounts again, as after a trip to another sidebar screen, reports nothing.
    @Test func sendsRecordingPageOpenedOncePerRequest() {
        let sink = RecordingAnalyticsSink()
        let place = ShellPlace()
        func mount() -> RecordingPageModel {
            RecordingPageModel(
                recordingID: "b", parent: RecordingPageParent(showsClose: false) {}, analytics: sink.client)
        }
        // As the page does when a request may be its own.
        func report(_ page: RecordingPageModel, layout: RecordingPageLayout) {
            if let open = place.takeUnreportedOpen(of: page.recordingID) { page.reportOpen(open, layout: layout) }
        }
        let opened = RecordingAnalyticsSink.Capture(
            name: "recording_page_opened",
            properties: [
                "recording_id": .string("b"), "layout": .string("details"), "source": .string("recordings"),
            ])

        place.openRecordingPage("b", source: .recordings)
        let page = mount()
        report(page, layout: .details)
        report(page, layout: .wide)
        #expect(sink.captures == [opened])

        // Back from another screen: the page mounts again, with no new request.
        report(mount(), layout: .details)
        #expect(sink.captures == [opened])

        // A request for another recording is not this page's.
        place.openRecordingPage("c", source: .tune)
        report(page, layout: .details)
        #expect(sink.captures == [opened])

        // A fresh request for the page on show is a fresh open.
        place.openRecordingPage("b", source: .recordings)
        report(page, layout: .details)
        #expect(sink.captures == [opened, opened])
    }
}

/// The order in which a push's two halves reach a recording page in one update.
enum PushOrder: CaseIterable {
    case pageHiddenFirst
    case editorShownFirst
}

#if os(macOS)
    import AppKit

    @MainActor
    @Suite(.enabled(if: CGSessionCopyCurrentDictionary() != nil, "Needs a window server"))
    struct RecordingPageOverlayTests {
        private nonisolated static func entitlement(premium: Bool, freeRecordingLimit: Int64 = 0) -> Entitlement {
            Entitlement(
                id: "entitlement-1", createdAt: noon, premiumSource: premium ? "stripe" : nil,
                premiumExpiresAt: premium ? Timestamp(noon.date.addingTimeInterval(200 * 86_400)) : nil,
                autoRenews: premium, premiumQuotaBytes: 10_000, freeRecordingLimit: freeRecordingLimit)
        }

        /// The page on a recording, which notes the plans it has drawn with.
        private struct PageHost: View {
            let recordingID: String
            let plan: PlanModel
            let drawn: DrawnPlans

            var body: some View {
                RecordingPage(recordingID: recordingID, parent: RecordingPageParent(showsClose: false, leave: {}))
                    // Runs after the update that redraws the page for the plan, so the page has
                    // dropped or added its overlay by then.
                    .onChange(of: plan.plan.kind, initial: true) { _, kind in drawn.kinds.append(kind) }
                    .onChange(of: plan.playing, initial: true) { _, playing in drawn.playing = playing }
            }
        }

        @MainActor private struct Hosted {
            // periphery:ignore - holds the folder, which its deinit removes, while the page runs
            let root: TemporaryRoot
            let store: CrosstuneStore
            let plan: PlanModel
            let sink: RecordingAnalyticsSink
            let presenter: PremiumPresenter
            let player: PlayerModel
            let hosting: NSHostingView<AnyView>
            let window: NSWindow
            let drawn: DrawnPlans

            var overlayShowings: Int {
                sink.captures.count { $0.name == "premium_offer_shown" }
            }

            func show(_ recordingID: String) {
                hosting.rootView = AnyView(
                    PageHost(recordingID: recordingID, plan: plan, drawn: drawn)
                        .environment(\.store, store)
                        .environment(\.plan, plan)
                        .environment(\.premium, presenter)
                        .environment(\.analytics, sink.client)
                        .environment(player))
            }
        }

        @MainActor private final class DrawnPlans {
            var kinds: [PlanKind] = []
            var playing: PlayingRecordings?
        }

        /// Hosts a page on `r1`, with `r2` also in the store, on a lapsed account. The plan reads
        /// `planStore`, or the page's own store without one.
        private func host(planStore: CrosstuneStore? = nil) async throws -> Hosted {
            let root = TemporaryRoot()
            let store = try root.open()
            try await store.write { writer in
                for id in ["r1", "r2"] {
                    try Recording(id: id, tuneID: nil, source: "microphone", recordedAt: noon).insert(writer.db)
                }
                try Self.entitlement(premium: false).upsert(writer.db)
            }
            let plan = PlanModel(store: planStore ?? store, now: { noon.date })
            try await eventually { plan.isLoaded && plan.plan.kind == .free }
            let window = hiddenWindow(
                size: CGSize(width: 1000, height: 800), styleMask: [.borderless], appearance: .aqua)
            let hosting = NSHostingView(rootView: AnyView(EmptyView()))
            window.contentView = hosting
            window.orderFrontRegardless()
            let sink = RecordingAnalyticsSink()
            let hosted = Hosted(
                root: root, store: store, plan: plan, sink: sink,
                presenter: PremiumPresenter(plan: plan, analytics: sink.client),
                player: PlayerModel(audio: FakeAudio()), hosting: hosting, window: window, drawn: DrawnPlans())
            hosted.show("r1")
            return hosted
        }

        /// A purchase takes the overlay off the page and a lapse puts it back, with no reload. The
        /// overlay that comes back is a new showing.
        @Test func thePlanPutsTheOverlayOnThePageAndTakesItOff() async throws {
            let hosted = try await host()
            defer { hosted.window.close() }
            try await eventually { hosted.overlayShowings == 1 }

            try await hosted.store.write { writer in try Self.entitlement(premium: true).upsert(writer.db) }
            try await eventually { hosted.drawn.kinds.last == .premium }

            try await hosted.store.write { writer in try Self.entitlement(premium: false).upsert(writer.db) }
            try await eventually { hosted.overlayShowings == 2 }
        }

        /// The plan can read a delete before the page's own rows do. A plan over another store holds
        /// that moment still. The overlay that comes back is a new showing, so it had gone.
        @Test func aDeletedRecordingShowsNoOverlayWhileItsPageIsStillOpen() async throws {
            let planRoot = TemporaryRoot()
            let planStore = try planRoot.open()
            let recording = Recording(id: "r1", tuneID: nil, source: "microphone")
            try await planStore.write { writer in
                try recording.insert(writer.db)
                try Self.entitlement(premium: false).upsert(writer.db)
            }
            let hosted = try await host(planStore: planStore)
            defer { hosted.window.close() }
            try await eventually { hosted.overlayShowings == 1 }

            try await planStore.write { writer in try deleted(recording).upsert(writer.db) }
            try await eventually { hosted.drawn.playing?.counted == 0 }

            try await planStore.write { writer in try recording.upsert(writer.db) }
            try await eventually { hosted.overlayShowings == 2 }
        }

        /// The overlay stands for the whole lock, since the page takes its practice away with it. It
        /// shows first here, so the page is known to have drawn before the recording loads.
        @Test func aLoadedRecordingKeepsItsPageWhenASyncMovesItPastTheLimit() async throws {
            let planRoot = TemporaryRoot()
            let planStore = try planRoot.open()
            let older = Recording(
                id: "r0", createdAt: Timestamp(noon.date.addingTimeInterval(-10)), serverSeq: 2, tuneID: nil,
                source: "microphone")
            try await planStore.write { writer in
                try Recording(id: "r1", createdAt: noon, serverSeq: 1, tuneID: nil, source: "microphone")
                    .insert(writer.db)
                try older.insert(writer.db)
                try Self.entitlement(premium: false, freeRecordingLimit: 1).upsert(writer.db)
            }
            let hosted = try await host(planStore: planStore)
            defer { hosted.window.close() }
            hosted.player.plan = hosted.plan
            try await eventually { hosted.overlayShowings == 1 }

            try await planStore.write { writer in try deleted(older).upsert(writer.db) }
            try await eventually { hosted.drawn.playing?.plays("r1") == true }
            #expect(hosted.player.play(PlayerItem(kind: .recording, id: "r1", title: "Kitchen Girl")))

            try await planStore.write { writer in try older.upsert(writer.db) }
            try await eventually { hosted.drawn.playing?.holdsBack("r1") == true }
            #expect(hosted.overlayShowings == 1)
            #expect(hosted.player.holds(.recording, id: "r1"))

            hosted.player.close()
            try await eventually { hosted.overlayShowings == 2 }
        }

        @Test func aLoadedRecordingThatLosesItsPlaceClosesItsTrimEditor() async throws {
            let root = TemporaryRoot()
            let store = try root.open()
            let recording = Recording(
                id: "r1", createdAt: noon, serverSeq: 1, tuneID: nil, source: "microphone", state: "ready",
                sourceDurationMs: 60_000)
            let older = Recording(
                id: "r0", createdAt: Timestamp(noon.date.addingTimeInterval(-10)), serverSeq: 2, tuneID: nil,
                source: "microphone")
            try await store.write { writer in
                try recording.insert(writer.db)
                try Self.entitlement(premium: false, freeRecordingLimit: 1).upsert(writer.db)
            }
            let plan = PlanModel(store: store, now: { noon.date })
            try await eventually { plan.isLoaded && plan.playing.limit == 1 }
            let player = PlayerModel(audio: FakeAudio())
            player.plan = plan
            #expect(player.play(.recording(recording, tuneTitle: nil)))

            let model = RecordingPageModel(
                recordingID: "r1", parent: RecordingPageParent(showsClose: false, leave: {}),
                analytics: RecordingAnalyticsSink().client)
            model.follow(store)
            try await eventually { model.rows != nil }
            let rows = try #require(model.rows)
            let window = hiddenWindow(
                size: CGSize(width: 1000, height: 800), styleMask: [.borderless], appearance: .aqua)
            defer { window.close() }
            window.contentView = NSHostingView(
                rootView: NavigationStack { RecordingPageBody(model: model, rows: rows, player: player) }
                    .environment(\.store, store)
                    .environment(\.plan, plan)
                    .environment(player))
            window.orderFrontRegardless()
            // The page has drawn once it shows itself to the player.
            try await eventually { player.shownPages[model.screen] != nil }
            model.openTrim(
                rows, disabledReason: nil, playing: plan.playing, commands: CrosstuneCommands.Commands(store: store),
                player: player)
            try #require(model.route == .trim)

            try await store.write { writer in try older.insert(writer.db) }
            try await eventually { model.route == nil }
            #expect(player.holds(.recording, id: "r1"))
        }

        /// A live page moved to another recording shows that recording's overlay as a new showing.
        @Test func aLivePageReportsEachRecordingItShows() async throws {
            let hosted = try await host()
            defer { hosted.window.close() }
            try await eventually { hosted.overlayShowings == 1 }

            hosted.show("r2")
            try await eventually { hosted.overlayShowings == 2 }

            hosted.show("r1")
            try await eventually { hosted.overlayShowings == 3 }
        }
    }
#endif
