#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The start page's list of what else Crosstune does, each an icon, a title, and a line. The
    /// rows rise in one after another once the page lands.
    struct StartFeatures: View {
        let reduceMotion: Bool

        /// Whether the rows have risen in. Starts true under Reduce Motion, so the page opens with
        /// every row in place.
        @State private var entered: Bool

        @Environment(\.spacing) private var spacing
        /// One width for every icon, so the titles line up whatever each symbol's own width.
        @ScaledMetric(relativeTo: .title3) private var iconWidth: CGFloat = 36

        init(reduceMotion: Bool) {
            self.reduceMotion = reduceMotion
            _entered = State(initialValue: reduceMotion)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: spacing(20)) {
                ForEach(WalkthroughCopy.features.enumerated(), id: \.element.title) { index, feature in
                    HStack(alignment: .firstTextBaseline, spacing: spacing(12)) {
                        Image(systemName: feature.symbol)
                            .font(.title3)
                            .foregroundStyle(Palette.accent)
                            .frame(width: iconWidth)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: spacing(2)) {
                            Text(feature.title)
                                .font(.headline)
                            Text(feature.line)
                                .font(.subheadline)
                                .foregroundStyle(.textSecondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .modifier(SampleRise(order: index, isShown: entered, reduceMotion: reduceMotion))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .entersWhenLanded($entered)
        }
    }
#endif
