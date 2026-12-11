#if os(iOS)
    import SwiftUI

    /// The player over an iOS shell: in the full player while it shows in full, and a link's embed
    /// kept offscreen while only the bar shows, so it plays on without a reload as the full player
    /// opens and closes. Pulling the full player down leaves the bar playing.
    struct PlayerPresentations: ViewModifier {
        let player: PlayerModel
        let stage: EmbedStage
        /// Where the bar's item is the source the full player zooms out of; nil slides it up.
        var zoom: Namespace.ID?

        @Environment(\.playerWindow) private var window
        @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
        @Environment(\.nowPlayingPanel) private var panel

        func body(content: Content) -> some View {
            content
                .modifier(OffscreenEmbed(player: player, stage: stage))
                .sheet(isPresented: expanded) {
                    FullPlayer(player: player, stage: stage, zoom: zoom)
                }
        }

        private var expanded: Binding<Bool> {
            Binding {
                // A queue between items has nothing loaded for a moment; the player stays up for
                // the next.
                // Where the Now Playing panel fits, it answers the request instead.
                panel == nil && player.showsExpanded(in: window)
                    && (player.isLoaded || playback?.isActive == true)
            } set: {
                player.isExpanded = $0
            }
        }
    }
#endif
