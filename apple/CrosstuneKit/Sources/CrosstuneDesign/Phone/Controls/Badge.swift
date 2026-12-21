import SwiftUI

/// A label that never acts: a 22pt capsule with a semibold title, in caption or, in a row,
/// footnote. It takes no target, hover, or focus. On the Mac it is a rounded rectangle at the
/// badge's own height.
package struct Badge: View {
    package enum Kind: Equatable {
        case neutral
        case brand
    }

    /// The size on iPhone and iPad. The Mac draws both the same.
    package enum Size {
        case standard
        /// In a row beside a compact ``KeyPill``, whose height and text baseline it keeps at
        /// every text size. On a selected row it is an outline in the colors of a quiet pill.
        case row
    }

    package static let height: CGFloat = 22

    private let text: String
    private let kind: Kind
    private let size: Size

    @Environment(\.backgroundProminence) private var backgroundProminence
    #if os(macOS)
        @Environment(\.macRowSelected) private var rowSelected
    #else
        @Environment(\.phoneRowSelected) private var rowSelected
    #endif
    @ScaledMetric(relativeTo: .caption) private var minHeight = Self.height
    @ScaledMetric(relativeTo: .footnote) private var rowMinHeight = Self.height

    package init(_ text: String, kind: Kind = .neutral, size: Size = .standard) {
        self.text = text
        self.kind = kind
        self.size = size
    }

    package var body: some View {
        #if os(macOS)
            Text(text)
                .contentMask()
                .font(MacStyle.secondary.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(textStyle)
                .padding(.horizontal, 6)
                .frame(height: MacStyle.badgeHeight)
                .background { background(in: .rect(cornerRadius: MacControl.innerRadius)) }
                .fixedSize()
        #else
            phoneBadge
        #endif
    }

    private var phoneBadge: some View {
        Text(text)
            .contentMask()
            .font((size == .row ? Font.footnote : .caption).weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minHeight: size == .row ? rowMinHeight : minHeight)
            .foregroundStyle(textStyle)
            .background { background(in: .capsule) }
    }

    private var isOutlined: Bool {
        size == .row && (rowSelected || backgroundProminence == .increased)
    }

    private var textStyle: AnyShapeStyle {
        if isOutlined { return .textSecondary }
        return AnyShapeStyle(kind == .brand ? Palette.onBrand : Palette.textSecondary)
    }

    @ViewBuilder private func background(in shape: some InsettableShape) -> some View {
        if isOutlined {
            shape.strokeBorder(.selectionAware(Palette.borderStrong), lineWidth: 1)
        } else {
            shape.fill(kind == .brand ? Palette.brand : Palette.field)
        }
    }
}

#Preview("Badges") {
    HStack {
        Badge("Archived")
        Badge("Save 17%", kind: .brand)
    }
    .padding()
}
