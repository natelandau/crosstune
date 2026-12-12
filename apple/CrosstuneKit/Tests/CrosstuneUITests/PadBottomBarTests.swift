import CrosstuneStore
import Foundation
import Testing

@testable import CrosstuneUI

@MainActor
struct PadBottomBarTests {
    @Test func idleShowsRecordOnly() {
        #expect(PadBottomBar.showsPlayer(PlayerModel(), nil, in: nil) == false)
    }

    @Test func playingShowsThePlayerBesideRecord() {
        let player = PlayerModel()
        player.play(PlayerItem(kind: .link, id: "l", title: "Soldier's Joy"))
        #expect(PadBottomBar.showsPlayer(player, nil, in: nil))
    }

    @Test func recordIsDisabledWhileCovered() {
        let cover = ShellCover()
        #expect(PadBottomBar.recordIsEnabled(cover: nil))
        #expect(PadBottomBar.recordIsEnabled(cover: cover))
        cover.claim()
        #expect(PadBottomBar.recordIsEnabled(cover: cover) == false)
    }

    @Test func bottomBarShowsOnlyWithSomethingInIt() {
        let player = PlayerModel()
        #expect(PadBottomBar.isShown(showsRecord: false, player, nil, in: nil) == false)
        player.play(PlayerItem(kind: .link, id: "l", title: "Soldier's Joy"))
        #expect(PadBottomBar.isShown(showsRecord: false, player, nil, in: nil))
    }

    @Test func bottomBarKeepsRecordWhenRecordIsNotATab() {
        #expect(PadBottomBar.isShown(showsRecord: true, PlayerModel(), nil, in: nil))
    }

    @Test func columnsClearTheFootOnlyWhileItShows() {
        #expect(PadStyle.bottomBarClearance(bottomBarShown: true) == PadStyle.bottomBarClearance)
        #expect(PadStyle.bottomBarClearance(bottomBarShown: false) == 0)
    }
}

/// The panel shows only where the detail page beside it keeps its least width; elsewhere the bar
/// opens the full player. `room` is the width beside the sidebar.
struct NowPlayingPanelWidthTests {
    @Test(
        arguments: [
            (320, false),  // Split View, a third
            (678, false),  // Split View, half of a 13-inch iPad
            (744, false),  // iPad mini, portrait
            (834, false),  // 11-inch iPad, portrait
            (860, false),  // 11-inch iPad, landscape, beside the sidebar
            (959, false),
            (960, true),
            (1024, true),  // 13-inch iPad, portrait
            (1180, true),  // 11-inch iPad, landscape, sidebar hidden
            (1366, true),  // 13-inch iPad, landscape, sidebar hidden
        ] as [(CGFloat, Bool)])
    func thePanelShowsOnlyWhereTheDetailPageKeepsItsWidth(room: CGFloat, fits: Bool) {
        #expect(PadStyle.nowPlayingPanelFits(room: room) == fits)
    }

    #if os(macOS)
        /// The dock's line for a link alone, a link in a list, a recording alone, and a recording
        /// in a list.
        private enum DockLine {
            static let link = PlayerDockBar.Controls(
                tracks: false, shuffleAndRepeat: false, linkOut: true, scrubber: false)
            static let listLink = PlayerDockBar.Controls(
                tracks: true, shuffleAndRepeat: true, linkOut: true, scrubber: false)
            static let recording = PlayerDockBar.Controls(
                tracks: false, shuffleAndRepeat: false, linkOut: false, scrubber: true)
            static let listRecording = PlayerDockBar.Controls(
                tracks: true, shuffleAndRepeat: true, linkOut: false, scrubber: true)
        }

        /// The Mac panel shows only where the detail column beside it keeps the dock's controls
        /// for what is loaded and the title's least width, and never less than the page's own
        /// least width: 320 for a tune page, 480 for a recording page, beside the panel at its
        /// narrowest, 280. `room` is the detail column's width with the panel's added back, the
        /// same whether the panel shows or not, so a hidden panel comes back at the same room.
        @Test(
            arguments: [
                (DockLine.link, 320, 600, true),
                (DockLine.link, 320, 599, false),
                (DockLine.listLink, 320, 664, true),
                (DockLine.listLink, 320, 663, false),
                (DockLine.listLink, 480, 760, true),
                (DockLine.listLink, 480, 759, false),
                (DockLine.recording, 320, 696, true),
                (DockLine.recording, 320, 695, false),
                (DockLine.listRecording, 480, 820, true),
                (DockLine.listRecording, 480, 819, false),
            ] as [(PlayerDockBar.Controls, CGFloat, CGFloat, Bool)])
        @MainActor func theMacPanelShowsOnlyWhereTheDockKeepsItsControls(
            dock: PlayerDockBar.Controls, pageMinWidth: CGFloat, room: CGFloat, fits: Bool
        ) {
            #expect(SplitShell.panelFits(room: room, dock: dock, pageMinWidth: pageMinWidth) == fits)
        }

        /// Dragging the panel wider stops where the dock and page beside it still fit, never
        /// past its own widest or under its narrowest, and a narrowing window shrinks the panel
        /// toward its narrowest while it still fits.
        @Test(
            arguments: [
                (DockLine.listLink, 1000, 400),
                (DockLine.listLink, 704, 320),
                (DockLine.listLink, 680, 296),
                (DockLine.listLink, 664, 280),
                (DockLine.listLink, 600, 280),
            ] as [(PlayerDockBar.Controls, CGFloat, CGFloat)])
        @MainActor func theMacPanelWidensOnlyAsFarAsItFits(dock: PlayerDockBar.Controls, room: CGFloat, widest: CGFloat)
        {
            #expect(SplitShell.panelMaxWidth(room: room, dock: dock, pageMinWidth: 320) == widest)
        }

        /// The dock's controls follow what is loaded: a recording's scrubber, a link's page.
        @Test @MainActor func theDocksControlsFollowWhatIsLoaded() {
            let player = PlayerModel()
            player.play(PlayerItem(kind: .recording, id: "r1", title: "Kitchen Girl"))
            #expect(
                PlayerDockBar.Controls(player, nil)
                    == .init(tracks: false, shuffleAndRepeat: false, linkOut: false, scrubber: true))
            let link = RecordingLink(
                id: "l1", tuneID: "t1", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", provider: "youtube",
                providerRef: "dQw4w9WgXcQ")
            guard let item = PlayerItem.link(link) else {
                Issue.record("expected a playable link")
                return
            }
            player.play(item)
            #expect(
                PlayerDockBar.Controls(player, nil)
                    == .init(tracks: false, shuffleAndRepeat: false, linkOut: true, scrubber: false))
        }
    #endif
}
