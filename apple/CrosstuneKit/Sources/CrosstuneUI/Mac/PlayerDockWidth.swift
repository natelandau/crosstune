import CrosstuneDesign

#if os(macOS)
    import SwiftUI

    extension PlayerDockBar {
        /// What the dock's line shows for the loaded item, which sets the least width it needs.
        nonisolated struct Controls: Equatable, Sendable {
            /// Previous and next beside play, while a list or tune page plays.
            var tracks: Bool
            var shuffleAndRepeat: Bool
            /// Open in the provider, for a link with a page there.
            var linkOut: Bool
            /// A recording's scrubber, or its status in the scrubber's place.
            var scrubber: Bool
        }

        /// The least width the line needs beside the Now Playing panel: its controls for what is
        /// loaded, the panel's button and Close among them, a recording's scrubber at its least
        /// width, and the title at its least width.
        static func leastWidth(_ controls: Controls) -> CGFloat {
            let transport = Transport<EmptyView>.macMetrics(.inline)
            let play = transport.play + (controls.tracks ? 2 * (transport.side + transport.spacing) : 0)
            let buttonCount = 2 + (controls.shuffleAndRepeat ? 2 : 0) + (controls.linkOut ? 1 : 0)
            let scrubber = controls.scrubber ? PlayerBar.scrubberMinWidth + 2 * scrubberInset + gap : 0
            return 2 * MacStyle.dockInset + play + gap + PlayerBar.titleMinWidth + gap + scrubber
                + CGFloat(buttonCount) * minimumTapTarget
        }
    }

    extension PlayerDockBar.Controls {
        /// The controls the dock shows for what `player` holds, as `playback` plays it.
        @MainActor init(_ player: PlayerModel, _ playback: PlaybackQueue?) {
            self.init(
                tracks: PlayerBar.previousItem(playback) != nil,
                shuffleAndRepeat: PlayerBar.offersShuffleAndRepeat(playback),
                linkOut: player.item?.link?.providerURL != nil,
                scrubber: player.item?.kind == .recording)
        }
    }
#endif
