#if os(iOS)
    import CrosstuneAudio
    import CrosstuneDesign
    import SwiftUI

    /// The iPhone's and compact iPad's full player: where playback comes from, what plays, its
    /// transport, and Open Recording and AirPlay. It plays as recorded, so it holds no practice
    /// tools. Swiping it down or the chevron leaves the bar, still playing; Close Player stops
    /// everything and closes it with the bar.
    struct FullPlayer: View {
        let player: PlayerModel
        let stage: EmbedStage
        /// Where the bar's item marks itself as the source the player zooms out of; nil slides
        /// the player up.
        let zoom: Namespace.ID?

        @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
        @Environment(\.verticalSizeClass) private var verticalSizeClass
        @Environment(\.spacing) private var spacing
        @State private var showsUpNext = false

        var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(spacing: spacing.sectionGap) {
                        if let playback, let source = playback.source {
                            QueuePlaceLink(playback: playback, queueSource: source)
                        }
                        PlayingItemTitle(player: player, playback: playback)
                        PlayingItemStage(
                            player: player, stage: stage,
                            waveformHeight: PracticeLayout.waveformHeight(
                                spare: nil, isCompactHeight: verticalSizeClass == .compact))
                        FullPlayerControls(
                            player: player, playback: playback, transport: FullPlayerTransport.of(player, playback))
                        bottomRow
                    }
                    .padding(.horizontal)
                    .padding(.bottom, spacing.sectionGap)
                }
                .scrollBounceBehavior(.basedOnSize)
                .pageBackground()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(FullPlayerText.hidePlayer, systemImage: "chevron.down", action: hidePlayer)
                    }
                    // Unloading the item lowers this sheet with the bar, so Close needs no
                    // dismiss of its own.
                    ToolbarItem(placement: .topBarTrailing) {
                        PlayerCloseButton(player: player)
                    }
                }
            }
            // On the stack rather than the Up Next button, which leaves once one item is left,
            // so the sheet never comes back by itself.
            .sheet(isPresented: $showsUpNext) {
                if let playback {
                    UpNextSheet(playback: playback) { showsUpNext = false }
                }
            }
            .onChange(of: playback?.offersUpNext ?? false) { _, offersUpNext in
                if !offersUpNext { showsUpNext = false }
            }
            .shellSheet()
            .presentationDragIndicator(.visible)
            .zooms(from: PlayerBar.zoomSourceID, in: zoom)
        }

        private func hidePlayer() {
            player.isExpanded = false
        }

        @ViewBuilder private var bottomRow: some View {
            PlayingItemOpenRow(player: player, openButtonSize: .small) {
                AudioRouteButton()
                if let playback, playback.offersUpNext {
                    Button(UpNextText.upNext, systemImage: "list.bullet") {
                        showsUpNext = true
                        playback.reportUpNextOpened()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.icon())
                }
            }
        }
    }

    /// The transport under what plays, with shuffle and repeat either side of it for a list.
    private struct FullPlayerControls: View {
        let player: PlayerModel
        let playback: PlaybackQueue?
        let transport: FullPlayerTransport

        var body: some View {
            HStack(spacing: 0) {
                if transport == .list, let playback {
                    ShuffleToggle(playback: playback)
                    Spacer(minLength: 0)
                }
                let play = PlayerPlayState(player)
                Transport(
                    isPlaying: play.isPlaying, stopsInsteadOfPausing: play.stopsInsteadOfPausing, size: .feature,
                    sides: sides, onPlayPause: play.toggle, onBack: skipBack, onForward: skipForward,
                    onPrevious: previous, onNext: next,
                    canGoPrevious: playback?.canGoPrevious ?? false, canGoNext: playback?.canGoNext ?? false)
                if transport == .list, let playback {
                    Spacer(minLength: 0)
                    RepeatToggle(playback: playback)
                }
            }
            .frame(maxWidth: .infinity)
        }

        private func skipBack() {
            player.transport?.skip(by: -AudioPlayer.skipInterval)
        }

        private func skipForward() {
            player.transport?.skip(by: AudioPlayer.skipInterval)
        }

        private var sides: TransportSides {
            transport == .single(skips: true) ? .skip15 : .hidden
        }

        /// Whether the transport moves through a list's or tune page's items.
        private var movesThroughItems: Bool {
            if case .single = transport { false } else { true }
        }

        private var previous: (() -> Void)? {
            guard movesThroughItems, let playback else { return nil }
            return { playback.previous() }
        }

        private var next: (() -> Void)? {
            guard movesThroughItems, let playback else { return nil }
            return { playback.next() }
        }
    }

#endif
