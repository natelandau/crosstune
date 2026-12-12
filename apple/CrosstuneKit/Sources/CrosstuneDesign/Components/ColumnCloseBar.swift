import SwiftUI

extension View {
    /// Puts a bar across the top of a column beside the page that the person can close while the
    /// page stays, such as a panel: the glyph control named `label` that closes the column, and
    /// the column's own `controls` after it, each showing its glyph alone. On iPhone and iPad the
    /// close control leads and the controls trail. On the Mac both sit in the pane bar, where
    /// every column keeps its controls.
    package func columnCloseBar(
        _ label: String, systemImage: String, action: @escaping @MainActor () -> Void,
        @ViewBuilder controls: () -> some View
    ) -> some View {
        modifier(ColumnCloseBar(label: label, systemImage: systemImage, action: action, controls: controls()))
    }
}

private struct ColumnCloseBar<Controls: View>: ViewModifier {
    let label: String
    let systemImage: String
    let action: @MainActor () -> Void
    let controls: Controls

    private var closeButton: some View {
        Button(label, systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .help(label)
    }

    #if os(macOS)
        func body(content: Content) -> some View {
            content.paneBar {
                closeButton
                controls.labelStyle(.iconOnly)
            }
        }
    #else
        @Environment(\.spacing) private var spacing

        func body(content: Content) -> some View {
            // A bar rather than an inset, so content scrolling under the controls fades with
            // the system's scroll edge effect.
            content.safeAreaBar(edge: .top, spacing: 0) {
                // The icon button gives each control its own tap target.
                HStack {
                    closeButton
                    Spacer(minLength: 0)
                    controls.labelStyle(.iconOnly)
                }
                .buttonStyle(.icon)
                .padding(.horizontal, spacing.stackGap)
            }
        }
    #endif
}
