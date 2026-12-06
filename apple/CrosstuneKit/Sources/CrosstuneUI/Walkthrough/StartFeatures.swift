import CrosstuneDesign
import SwiftUI

/// The start page's list of what else Crosstune does, each an icon, a title, and a line. On the
/// Mac the features fill a grid of three columns, each symbol in a tinted tile. The features
/// rise in one after another once the page lands.
struct StartFeatures: View {
    let reduceMotion: Bool

    /// Whether the features have risen in. Starts true under Reduce Motion, so the page opens
    /// with every feature in place.
    @State private var entered: Bool

    @Environment(\.spacing) private var spacing
    #if os(iOS)
        /// One width for every icon, so the titles line up whatever each symbol's own width.
        @ScaledMetric(relativeTo: .title3) private var iconWidth: CGFloat = 36
    #endif

    init(reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        _entered = State(initialValue: reduceMotion)
    }

    var body: some View {
        #if os(macOS)
            grid
                .entersWhenLanded($entered)
        #else
            VStack(alignment: .leading, spacing: spacing(20)) {
                ForEach(WalkthroughCopy.features.enumerated(), id: \.element.title) { index, feature in
                    featureCell(feature, order: index)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .entersWhenLanded($entered)
        #endif
    }

    /// One feature, read as one element, rising in at `order`.
    private func featureCell(_ feature: WalkthroughCopy.Feature, order: Int) -> some View {
        Group {
            #if os(macOS)
                VStack(alignment: .leading, spacing: spacing(12)) {
                    FeatureTile(
                        symbol: feature.symbol, side: WalkthroughLayout.macFeatureTileSize,
                        font: .platform(.title3), fill: .tint,
                        cornerRadius: WalkthroughLayout.macFeatureTileCornerRadius)
                    featureText(feature)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            #else
                HStack(alignment: .firstTextBaseline, spacing: spacing(12)) {
                    Image(systemName: feature.symbol)
                        .font(.platform(.title3))
                        .foregroundStyle(Palette.accent)
                        .frame(width: iconWidth)
                        .accessibilityHidden(true)
                    featureText(feature)
                }
            #endif
        }
        .accessibilityElement(children: .combine)
        .modifier(SampleRise(order: order, isShown: entered, reduceMotion: reduceMotion))
    }

    private func featureText(_ feature: WalkthroughCopy.Feature) -> some View {
        VStack(alignment: .leading, spacing: spacing(2)) {
            Text(feature.title)
                .font(.platform(.headline).weight(.semibold))
            Text(feature.line)
                .font(.platform(.subheadline))
                .foregroundStyle(.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    #if os(macOS)
        private static let columnCount = 3

        /// The features in rows of ``columnCount``, each row's columns sharing one width.
        private var grid: some View {
            let features = Array(WalkthroughCopy.features.enumerated())
            let rows = stride(from: 0, to: features.count, by: Self.columnCount).map {
                features[$0..<min($0 + Self.columnCount, features.count)]
            }
            return Grid(
                alignment: .topLeading, horizontalSpacing: WalkthroughLayout.macFeatureColumnGap,
                verticalSpacing: WalkthroughLayout.macFeatureRowGap
            ) {
                ForEach(rows, id: \.startIndex) { row in
                    GridRow {
                        ForEach(row, id: \.element.title) { index, feature in
                            featureCell(feature, order: index)
                        }
                    }
                }
            }
        }
    #endif
}
