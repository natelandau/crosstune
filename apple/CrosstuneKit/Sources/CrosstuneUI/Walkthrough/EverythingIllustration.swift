#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The everything page's drawing: the followed tune's card at full size, filling with what a
    /// tune keeps. The links fly in from the trailing edge, the recording from the leading edge,
    /// and the scan and lyrics tiles rise from the bottom corners, each in turn.
    struct EverythingIllustration: View {
        private let cardNamespace: Namespace.ID
        private let reduceMotion: Bool

        /// Whether the card's pieces have flown in. Starts true under Reduce Motion, so the page
        /// opens on its end state.
        @State private var arrived: Bool

        @Environment(\.spacing) private var spacing

        init(cardNamespace: Namespace.ID, reduceMotion: Bool) {
            self.cardNamespace = cardNamespace
            self.reduceMotion = reduceMotion
            _arrived = State(initialValue: reduceMotion)
        }

        var body: some View {
            WalkthroughCardStage(cardNamespace: cardNamespace) { contents }
                .entersWhenLanded($arrived)
                .illustrationImage(WalkthroughCopy.everythingIllustration)
        }

        /// Everything on the card but its fill, at the card's own size.
        private var contents: some View {
            let links = WalkthroughSample.links
            return VStack(alignment: .leading, spacing: spacing(10)) {
                header
                VStack(spacing: 0) {
                    ForEach(links.enumerated(), id: \.element.title) { index, link in
                        SampleMediaRow(title: link.title, detail: link.service, length: link.length)
                            .padding(.vertical, spacing(9))
                            .overlay(alignment: .bottom) {
                                if index < links.count - 1 {
                                    Rectangle().fill(Palette.border).frame(height: 1)
                                }
                            }
                            .modifier(flyIn(from: .trailing, order: index))
                    }
                }
                .padding(.horizontal, spacing(12))
                .padding(.vertical, spacing(2))
                .background { SampleCardPanel() }
                SampleMediaRow(
                    title: WalkthroughSample.recording.title, detail: WalkthroughSample.recording.meta,
                    length: WalkthroughSample.recording.length, isFilled: true
                )
                .padding(.vertical, spacing(10))
                .padding(.horizontal, spacing(12))
                .background { SampleCardPanel() }
                .modifier(flyIn(from: .leading, order: links.count))
                HStack(alignment: .top, spacing: spacing(10)) {
                    SampleCardTile(title: WalkthroughCopy.scan, detail: WalkthroughCopy.scanDetail) {
                        SampleScanSheet()
                    }
                    .modifier(flyIn(from: .bottomLeading, order: links.count + 1))
                    SampleCardTile(title: WalkthroughCopy.lyrics, detail: WalkthroughCopy.lyricsDetail) {
                        SampleLyricLines()
                    }
                    .modifier(flyIn(from: .bottomTrailing, order: links.count + 2))
                }
            }
            .padding(.vertical, spacing(18))
            .padding(.horizontal, spacing(16))
        }

        /// The tune's status, name, details, and key, as the card on the filters page ends.
        private var header: some View {
            let tune = WalkthroughSample.featured
            return HStack(alignment: .center, spacing: spacing(12)) {
                StatusGlyph(tune.status)
                VStack(alignment: .leading, spacing: spacing.rowLineGap) {
                    Text(tune.name)
                        .contentMask()
                        .font(.title2.bold())
                        .lineLimit(1)
                    Text(WalkthroughSample.featuredDetails)
                        .font(.subheadline)
                        .foregroundStyle(.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let key = KeyModeText(key: tune.key, modes: [tune.mode]) {
                    KeyPill(key.key, suffix: key.suffix, size: .compact)
                        .fixedSize()
                }
            }
            .padding(.horizontal, spacing(4))
            .padding(.bottom, spacing(4))
        }

        private func flyIn(from origin: WalkthroughFlyInOrigin, order: Int) -> WalkthroughFlyIn {
            WalkthroughFlyIn(origin: origin, order: order, arrived: arrived, reduceMotion: reduceMotion)
        }
    }
#endif
