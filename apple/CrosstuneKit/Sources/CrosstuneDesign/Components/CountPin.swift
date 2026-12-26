import SwiftUI

/// A map pin that shows a count: the label of a button on a map. Its circle grows with `size`.
/// Each state has a shape of its own: a soft ring for a group, a dashed edge for a point known
/// only roughly, and a solid ring for the chosen pin. No state draws past `width`.
package struct CountPin: View {
    private let count: String
    private let size: Double
    private let width: CGFloat
    private let isGroup: Bool
    private let isApproximate: Bool
    private let isChosen: Bool

    /// The space around the circle for a ring, which every pin keeps so one circle compares with
    /// another.
    private static let ringWidth: CGFloat = 4
    /// Keeps the smallest circle smaller than the largest at the largest text sizes.
    private static let smallestCircleLimit: CGFloat = 30

    @ScaledMetric(relativeTo: .caption) private var smallestCircle: CGFloat = 26
    @Environment(\.colorScheme) private var scheme

    /// `size` is how large the circle is, from 0 for the smallest to 1 for the largest.
    package init(
        count: String, size: Double, width: CGFloat, isGroup: Bool, isApproximate: Bool, isChosen: Bool
    ) {
        self.count = count
        self.size = size
        self.width = width
        self.isGroup = isGroup
        self.isApproximate = isApproximate
        self.isChosen = isChosen
    }

    private var circle: CGFloat {
        let smallest = min(smallestCircle, Self.smallestCircleLimit)
        return smallest + (width - 2 * Self.ringWidth - smallest) * size
    }

    package var body: some View {
        Text(count)
            .font(.platform(.caption).weight(.semibold))
            .monospacedDigit()
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .foregroundStyle(textColor)
            .padding(.horizontal, 3)
            .frame(width: circle, height: circle)
            .background(fill, in: .circle)
            .overlay { edge }
            .background { ring }
            .elevation(.control)
            .frame(width: width, height: width)
    }

    // The chosen pin is dark on a light map and light on a dark one, so it stands out on both.
    private var fill: Color {
        if isChosen { return Palette.inverseSurface }
        return isApproximate ? Palette.pageBackground : Palette.accentFill
    }

    private var textColor: Color {
        if isChosen { return Palette.onInverseSurface }
        return isApproximate ? Palette.accent : Palette.onAccentFill
    }

    @ViewBuilder private var edge: some View {
        if isApproximate {
            Circle().inset(by: 1).stroke(textColor, style: PageStyle.dashedOutline)
        } else {
            Circle().strokeBorder(Palette.pageBackground, lineWidth: 1.5)
        }
    }

    @ViewBuilder private var ring: some View {
        if isGroup {
            Circle().fill(Palette.tintStrong(scheme)).padding(-Self.ringWidth)
        }
        if isChosen {
            Circle().strokeBorder(Palette.inverseSurface, lineWidth: 2).padding(-Self.ringWidth)
        }
    }
}
