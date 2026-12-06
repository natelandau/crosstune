#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The filters page's drawing: the list from the opening page under its filter chips. The
    /// chips turn on in turn and the list narrows to the followed tune, which then grows into the
    /// card that the next pages carry.
    struct FilterIllustration: View {
        private let cardNamespace: Namespace.ID
        private let reduceMotion: Bool

        /// The step of `WalkthroughTimeline.keyAndTuning` reached. Starts at the end under Reduce
        /// Motion, so the page opens on its end state.
        @State private var step: Int
        /// Whether the chips have entered. Starts true under Reduce Motion.
        @State private var chipsShown: Bool

        @Environment(\.spacing) private var spacing

        init(cardNamespace: Namespace.ID, reduceMotion: Bool) {
            self.cardNamespace = cardNamespace
            self.reduceMotion = reduceMotion
            _step = State(initialValue: reduceMotion ? WalkthroughTimeline.keyAndTuning.steps.count : 0)
            _chipsShown = State(initialValue: reduceMotion)
        }

        private var progress: FilterProgress { FilterProgress(timelineStep: step) }

        var body: some View {
            let progress = progress
            let listed = Set(WalkthroughSample.tunes(at: progress.filter).map(\.name))
            VStack(alignment: .leading, spacing: spacing.stackGap) {
                SampleFilterChipBar(filter: progress.filter, isShown: chipsShown, reduceMotion: reduceMotion)
                SampleTuneList {
                    ForEach(WalkthroughSample.tunes, id: \.name) { tune in
                        row(tune, isListed: listed.contains(tune.name), showsCard: progress.showsCard)
                    }
                }
                .matchedGeometryEffect(id: WalkthroughGeometryID.list, in: cardNamespace)
                .animation(Motion.stateChange(phone: Motion.exit, reduceMotion: reduceMotion), value: progress.filter)
                .animation(
                    Motion.stateChange(phone: Motion.entrance, reduceMotion: reduceMotion), value: progress.showsCard)
            }
            .entersWhenLanded($chipsShown)
            .runsTimeline(.keyAndTuning, reduceMotion: reduceMotion, step: $step)
            .illustrationImage(WalkthroughCopy.keyAndTuningIllustration)
        }

        /// A row that leaves the list collapses to no height and fades, so the rows under it
        /// close the gap in the same motion.
        @ViewBuilder private func row(_ tune: SampleTune, isListed: Bool, showsCard: Bool) -> some View {
            let isFeatured = tune.name == WalkthroughSample.featured.name
            let row = SampleTuneRow(tune: tune, isCard: isFeatured && showsCard)
                .frame(height: isListed ? nil : 0, alignment: .top)
                .clipped()
                .opacity(isListed ? 1 : 0)
            if isFeatured {
                row.matchedGeometryEffect(id: WalkthroughGeometryID.card, in: cardNamespace)
            } else {
                row
            }
        }
    }
#endif
