import SwiftUI

extension View {
    /// The look of a button that shows a glyph alone over a map: a glass circle of touch size on
    /// iPhone and iPad. On the Mac it belongs in the map's pane bar, which draws it.
    @ViewBuilder package func mapGlyphButton() -> some View {
        #if os(macOS)
            self
        #else
            buttonStyle(.icon)
                .frame(width: minimumTapTarget, height: minimumTapTarget)
                .modifier(GlassCapsule())
        #endif
    }

    /// The look of a button with words over a map: a glass capsule on iPhone and iPad, and a
    /// filled button on the Mac.
    @ViewBuilder package func mapTextButton() -> some View {
        #if os(macOS)
            buttonStyle(.mac(.neutral))
                // The style's own fill lets the map's names show through the words.
                .background(Palette.pageBackground, in: .rect(cornerRadius: MacControl.radius))
        #else
            buttonStyle(.labelOnly)
                .modifier(GlassCapsule())
        #endif
    }

    /// The type and room of the label in a ``mapTextButton()``.
    @ViewBuilder package func mapTextButtonLabel() -> some View {
        #if os(macOS)
            self
        #else
            font(PageStyle.secondary.weight(.medium))
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(minHeight: PageStyle.lineButtonHeight)
                .contentShape(.rect)
        #endif
    }
}
