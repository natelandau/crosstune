import SwiftUI

/// Lays its subviews out left to right, wrapping to a new line when the next one would not fit,
/// each line's items centered on the line. Holds a tune's facets in one wrapping row.
public struct FlowLayout: Layout {
    public var spacing: CGFloat
    public var lineSpacing: CGFloat
    /// The edge each line starts from.
    public var alignment: HorizontalAlignment
    /// Asks for only its widest item's width when offered no width, so a `ViewThatFits` picks it
    /// wherever every item fits whole, however many lines that takes.
    public var wrapsAtIdealWidth: Bool

    public init(
        spacing: CGFloat = 8, lineSpacing: CGFloat = 8, alignment: HorizontalAlignment = .leading,
        wrapsAtIdealWidth: Bool = false
    ) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
        self.alignment = alignment
        self.wrapsAtIdealWidth = wrapsAtIdealWidth
    }

    /// Where each item goes, relative to the layout's origin, and the size of the whole.
    /// `maxWidth` nil lays everything on one line. An item wider than `maxWidth` gets a line of
    /// its own.
    public static func arrange(
        sizes: [CGSize], maxWidth: CGFloat?, spacing: CGFloat, lineSpacing: CGFloat,
        alignment: HorizontalAlignment = .leading
    ) -> (origins: [CGPoint], size: CGSize) {
        var lines: [[Int]] = []
        var lineWidths: [CGFloat] = []
        var lineWidth: CGFloat = 0
        var width: CGFloat = 0
        for (index, size) in sizes.enumerated() {
            // One sum for the fit test and the line width: summed in another order, fractional
            // widths round differently, and placing at the reported width would wrap early.
            let extended = lineWidth + spacing + size.width
            let fits = maxWidth.map { extended <= $0 } ?? true
            if let last = lines.indices.last, fits {
                lines[last].append(index)
                lineWidth = extended
                lineWidths[last] = extended
            } else {
                lines.append([index])
                lineWidth = size.width
                lineWidths.append(size.width)
            }
            width = max(width, lineWidth)
        }

        var origins = Array(repeating: CGPoint.zero, count: sizes.count)
        var y: CGFloat = 0
        for (line, lineWidth) in zip(lines, lineWidths) {
            let height = line.map { sizes[$0].height }.max() ?? 0
            var x = alignment == .trailing ? width - lineWidth : 0
            for index in line {
                origins[index] = CGPoint(x: x, y: y + (height - sizes[index].height) / 2)
                x += sizes[index].width + spacing
            }
            y += height + lineSpacing
        }
        return (origins, CGSize(width: width, height: lines.isEmpty ? 0 : y - lineSpacing))
    }

    /// The width placing wraps at: the proposal when there is one, as measuring did, otherwise the
    /// bounds. Never past the bounds, so an infinite proposal or a narrower placement keeps items
    /// inside them.
    public static func wrapWidth(proposal: CGFloat?, bounds: CGFloat) -> CGFloat {
        min(proposal ?? bounds, bounds)
    }

    /// Each item's ideal size, narrowed to `width` so a long one truncates rather than overflowing.
    public static func itemSizes(
        count: Int, width: CGFloat?, measure: (_ index: Int, _ width: CGFloat?) -> CGSize
    ) -> [CGSize] {
        (0..<count).map { index in
            let ideal = measure(index, nil)
            guard let width, ideal.width > width else { return ideal }
            return measure(index, width)
        }
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = sizes(subviews, width: proposal.width)
        let idealWidth = wrapsAtIdealWidth ? sizes.map(\.width).max() : nil
        return Self.arrange(
            sizes: sizes, maxWidth: proposal.width ?? idealWidth, spacing: spacing, lineSpacing: lineSpacing,
            alignment: alignment
        ).size
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = Self.wrapWidth(proposal: proposal.width, bounds: bounds.width)
        let sizes = sizes(subviews, width: width)
        let origins = Self.arrange(
            sizes: sizes, maxWidth: width, spacing: spacing, lineSpacing: lineSpacing, alignment: alignment
        ).origins
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(x: bounds.minX + origins[index].x, y: bounds.minY + origins[index].y),
                proposal: ProposedViewSize(sizes[index]))
        }
    }

    private func sizes(_ subviews: Subviews, width: CGFloat?) -> [CGSize] {
        Self.itemSizes(count: subviews.count, width: width) { index, width in
            subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
    }
}

#Preview("Flow layout") {
    FlowLayout {
        KeyPill("D")
        StatusGlyph("learning").font(.subheadline)
        Text("Reel")
        Text("Old-time")
        Text("4/4")
        Text("Violin: Cross A (AEAE)")
        Text("5\u{2011}String Banjo: Sawmill (gDGCD), capo 2")
    }
    .padding()
    .frame(width: 320)
}
