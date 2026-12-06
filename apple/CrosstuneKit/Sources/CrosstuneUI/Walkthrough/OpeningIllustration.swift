#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The opening page's drawing: the sample tune list filling in row by row. The list carries
    /// on to the filters page as it is.
    struct OpeningIllustration: View {
        private let cardNamespace: Namespace.ID
        private let reduceMotion: Bool

        /// Whether the rows have entered. Starts true under Reduce Motion, so the list shows at once.
        @State private var filled: Bool

        init(cardNamespace: Namespace.ID, reduceMotion: Bool) {
            self.cardNamespace = cardNamespace
            self.reduceMotion = reduceMotion
            _filled = State(initialValue: reduceMotion)
        }

        var body: some View {
            SampleTuneList {
                ForEach(WalkthroughSample.tunes.enumerated(), id: \.element.name) { index, tune in
                    SampleTuneRow(tune: tune)
                        .modifier(
                            SampleRise(
                                order: index, distance: -Motion.entranceOffset, isShown: filled,
                                reduceMotion: reduceMotion))
                }
            }
            .matchedGeometryEffect(id: WalkthroughGeometryID.list, in: cardNamespace)
            .entersWhenLanded($filled)
            .illustrationImage(WalkthroughCopy.openingIllustration)
        }
    }
#endif
