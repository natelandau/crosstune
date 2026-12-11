import SwiftUI

extension View {
    /// Puts Close across the top of a column beside the page that the person can close while the
    /// page stays, such as a panel: the close glyph trailing on iPhone and iPad, and a worded Close in the
    /// Mac's pane bar, where every column keeps its controls.
    package func columnCloseBar(action: @escaping @MainActor () -> Void) -> some View {
        modifier(ColumnCloseBar(action: action))
    }
}

private struct ColumnCloseBar: ViewModifier {
    let action: @MainActor () -> Void

    #if os(macOS)
        func body(content: Content) -> some View {
            content.paneBar {
                Button(SheetCloseButton.close, action: action)
                    .buttonStyle(.macSecondary)
            }
        }
    #else
        @Environment(\.spacing) private var spacing

        func body(content: Content) -> some View {
            // A bar rather than an inset, so content scrolling under Close fades with the
            // system's scroll edge effect.
            content.safeAreaBar(edge: .top, spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    SheetCloseButton(action: action)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.icon)
                        .frame(minWidth: minimumTapTarget, minHeight: minimumTapTarget)
                }
                .padding(.horizontal, spacing.stackGap)
            }
        }
    #endif
}
