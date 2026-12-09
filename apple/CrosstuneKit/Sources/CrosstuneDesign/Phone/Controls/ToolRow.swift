import SwiftUI

/// The player's row of tool buttons. It never scrolls sideways, so every tool is in view at once.
/// On iPhone and iPad it spreads them evenly across its width; on the Mac each button keeps one
/// width, so the row stays centered under the transport.
package struct ToolRow<Content: View>: View {
    private let content: Content

    package init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    package var body: some View {
        // The gap keeps captions that shrink to fill their share of the width from running into
        // each other and reading as one word.
        HStack(alignment: .top, spacing: 8) {
            content
        }
        .frame(maxWidth: .infinity)
    }
}
