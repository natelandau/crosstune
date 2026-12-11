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
}
